// Host-local filesystem ops backing the editor side-panel. Each request names
// its absolute target directly; none of these operations consult the engine
// or derive a path from a conversation id.

///|
/// A selection artifact is intentionally generous enough for a whole search
/// page, while still preventing one browser request from creating an
/// unbounded hidden workspace file. Refuse rather than truncate: a partial
/// selection must never look authoritative to an agent.
const MaxSemanticSelectionArtifactUnits : Int32 = 8_000_000

///|
fn semantic_selection_artifact_id_is_safe(id : String) -> Bool {
  !id.is_empty() &&
  !id.contains("/") &&
  !id.contains("\\") &&
  !id.contains("..") &&
  !id.contains(":")
}

///|
pub async fn materialize_semantic_selection(
  payload : @protocol.MaterializeSemanticSelectionPayload,
) -> @protocol.MaterializeSemanticSelectionReply {
  guard semantic_selection_artifact_id_is_safe(payload.artifact_id) else {
    raise InvalidRequest("invalid semantic selection artifact id")
  }
  let mut source_units = 0
  let files : Set[String] = Set([])
  for match_ in payload.matches {
    source_units += match_.matched_source.length() + match_.file.length()
    files.insert(match_.file)
  }
  guard source_units <= MaxSemanticSelectionArtifactUnits else {
    raise InvalidRequest("semantic selection is too large to materialize")
  }
  let root = @pathx.Absolute::parse_resource_path(payload.root)
  let relative_dir = ".openseek/agent-context/semantic-search"
  let dir = root.join(relative_dir)
  @fs.mkdir(dir.to_string(), recursive=true) catch {
    // `recursive=true` only creates missing parents; an existing artifact
    // directory is the normal steady state. A file squatting on this path
    // surfaces as the write below failing.
    @os_error.OsError(AlreadyExists, ..) => ()
    error => raise error
  }
  let header : Json = {
    "version": Json(1),
    "kind": Json("semantic-search-selection"),
    "root": Json(payload.root),
    "patterns": Json(payload.patterns),
    "include": Json(payload.include_glob),
    "exclude": Json(payload.exclude_glob),
    "selected_matches": Json(payload.matches.length()),
    "selected_files": Json(files.length()),
    "instructions": Json(
      "This is an immutable semantic-search selection snapshot. Filter its JSONL match records before reading broadly; the working-tree files are the current source of truth.",
    ),
  }
  let lines : Array[String] = [header.stringify()]
  for match_ in payload.matches {
    let record : Json = {
      "kind": Json("match"),
      "rule_id": Json(match_.rule_id),
      "description": Json(match_.description),
      "file": Json(match_.file),
      "start_line": Json(match_.start_line),
      "start_column": Json(match_.start_column),
      "end_line": Json(match_.end_line),
      "end_column": Json(match_.end_column),
      "matched_source": Json(match_.matched_source),
    }
    lines.push(record.stringify())
  }
  let content = lines.join("\n") + "\n"
  // The frontend's id is unique during one page lifetime, but deliberately
  // is not a persistent identity. A restart can therefore ask for the same
  // id while an earlier Agent still has the old snapshot open. Never replace
  // an existing artifact: choose a suffixed path and create a new immutable
  // snapshot instead. CreateNew arbitrates the final path itself, so a second
  // window cannot win the existence-check/write race and overwrite a reader's
  // snapshot.
  for index = 0; ; index = index + 1 {
    let suffix = if index == 0 { "" } else { "-\{index}" }
    let relative_path = "\{relative_dir}/\{payload.artifact_id}\{suffix}.jsonl"
    let target = root.join(relative_path)
    @fs.write_text(target.to_string(), content, create_mode=CreateNew) catch {
      @os_error.OsError(AlreadyExists, ..) => continue
      // Do not remove the path on an unknown write error: another process
      // may own it, and preserving an old snapshot is more important than
      // cleaning an unreferenced partial file. A later retry will choose a
      // suffix if this path remains present.
      error => raise error
    }
    return {
      path: relative_path,
      match_count: payload.matches.length(),
      file_count: files.length(),
    }
  }
}

///|
pub async fn read_directory(
  payload : @protocol.ReadDirPayload,
) -> @protocol.ReadDirReply {
  let dir = @pathx.Absolute::parse_resource_path(payload.path)
  // A requested root can be created lazily by the engine. Treat a missing
  // directory as empty so the panel can keep its ordinary loading behavior.
  if !@fs.exists(dir.to_string()) {
    return { entries: [], }
  }
  let names = @fs.readdir(dir.to_string())
  // Plain lexicographic order, not `readdir(sort=true)`: that sorts with
  // String's `Compare`, which is shortlex — length before content — and
  // reads wrong in a file listing ("z.mbt" before "main.mbt").
  names.sort_by((a, b) => a.lexical_compare(b))
  let entries : Array[@protocol.DirEntry] = []
  for name in names {
    let child = dir.join((name : @pathx.Relative)).to_string()
    let is_dir = (@fs.kind(child) catch { _ => Unknown }) is Directory
    entries.push({ name, is_dir, })
  }
  // Directories first, then files; the sort above already orders each
  // group by name, and the partition preserves that order.
  let dirs = entries.filter(entry => entry.is_dir)
  let files = entries.filter(entry => !entry.is_dir)
  { entries: dirs + files, }
}

///|
/// Read at most `limit` bytes from an open file without trusting `size()` alone.
/// Returns `None` if the stream yields more than `limit` bytes.
async fn read_bounded(source : @fs.File, limit : Int32) -> Bytes? {
  let input = source.at(0)
  let cap = limit.to_int64()
  let buffer = @buffer.Buffer()
  let chunk = FixedArray::make(65536, b'\x00')
  let mut total = 0L
  for ;; {
    let remaining = cap - total
    let chunk_limit = Int64::min(chunk.length().to_int64(), remaining + 1L).to_int()
    let read = input.read_into(chunk.mut_view(end=chunk_limit))
    guard read > 0 else { break }
    if read.to_int64() > remaining {
      return None
    }
    total += read.to_int64()
    buffer.write_bytesview(Bytes::from_array(chunk[:read]))
  }
  Some(buffer.to_bytes())
}

///|
async fn file_handle_stamp(source : @fs.File) -> String {
  file_stamp(source.mtime(), source.ctime(), source.size())
}

///|
// An in-place write can change the bytes behind an open handle. Retry the
// whole read once before publishing a PDF revision for editing or undo.
async fn read_pdf_snapshot(
  source : @fs.File,
  limit : Int32,
  before : String,
) -> (Bytes, String)? {
  if source.size() > limit.to_int64() {
    return None
  }
  for attempt = 0, sig = before {
    guard read_bounded(source, limit) is Some(bytes) else { return None }
    let after = file_handle_stamp(source)
    if after == sig {
      return Some((bytes, sig))
    }
    if attempt == 1 {
      raise InvalidRequest("PDF changed repeatedly while reading.")
    }
    continue attempt + 1, after
  }
}

///|
pub async fn read_file(
  payload : @protocol.ReadFilePayload,
) -> @protocol.ReadFileReply {
  let file = if payload.root is Some(root) {
    resolve_wire_path(@pathx.Absolute::parse_resource_path(root), payload.path)
  } else {
    @pathx.Absolute::parse_resource_path(payload.path)
  }
  guard @fs.kind(file.to_string()) is Regular else {
    raise InvalidRequest("Only regular files can be read.")
  }
  let source = @fs.open(file.to_string(), mode=ReadOnly)
  defer source.close()
  guard source.kind() is Regular else {
    raise InvalidRequest("Only regular files can be read.")
  }
  let office_media_type = match office_media_type(file.to_string()) {
    Some(media_type) => Some(media_type)
    None => {
      // Retain signature-based PDF routing even for a file with no .pdf
      // suffix. Only the small header is read before the allocation limit.
      let size = source.size()
      let header = source
        .at(0)
        .read_exactly(if size < 12 { size.to_int() } else { 12 })
      if @filekind.classify(header) is Pdf {
        Some("application/pdf")
      } else {
        None
      }
    }
  }
  // Check the size before reading the body so a large build artifact produces
  // the notice without a host-sized allocation.
  let default_limit = match office_media_type {
    Some(_) => MaxOfficeFileBytes
    None => MaxEditorFileBytes
  }
  let size_limit = payload.max_bytes.unwrap_or(default_limit)
  guard size_limit > 0 && size_limit <= MaxOfficeFileBytes else {
    raise InvalidRequest(
      "max_bytes must be between 1 and \{MaxOfficeFileBytes}",
    )
  }
  let (bytes, sig) = if office_media_type == Some("application/pdf") {
    guard read_pdf_snapshot(source, size_limit, file_handle_stamp(source))
      is Some(snapshot) else {
      return Oversized
    }
    snapshot
  } else {
    guard source.size() <= size_limit.to_int64() &&
      read_bounded(source, size_limit) is Some(bytes) else {
      return Oversized
    }
    (bytes, file_handle_stamp(source))
  }
  // Classify the bytes already read from this handle. The shared policy trusts
  // raster signatures rather than extensions and returns decoded text without
  // making callers perform a second UTF-8 pass.
  match office_media_type {
    Some(media_type) => {
      if media_type == "application/pdf" {
        let canonical = @fs.realpath(file.to_string()) catch {
          _ => file.to_string()
        }
        record_pdf_digest(canonical, sig, @crypto.sha256(bytes))
      }
      BinaryContent(data_base64=@base64.encode(bytes), media_type~, sig~)
    }
    None =>
      match @filekind.classify(bytes) {
        Image(media_type~) =>
          BinaryContent(data_base64=@base64.encode(bytes), media_type~, sig~)
        Utf8Text(content) => {
          let absolute = file.resource_path()
          Content(content~, absolute~, sig~)
        }
        Pdf | UnknownBinary => Binary
      }
  }
}

///|
/// Office packages are ZIP-based and intentionally classified as generic
/// binary by the shared text/image policy. The extension is the host's only
/// format signal here; the viewer performs the structural parse after the
/// bytes arrive in the JS frontend.
fn office_media_type(path : String) -> String? {
  let lower = path.to_lower()
  if lower.has_suffix(".docx") {
    Some(
      "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    )
  } else if lower.has_suffix(".pptx") {
    Some(
      "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    )
  } else if lower.has_suffix(".xlsx") {
    Some("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
  } else if lower.has_suffix(".pdf") {
    Some("application/pdf")
  } else {
    None
  }
}

///|
/// The filesystem signatures of the open tabs' files (see `StatFilesPayload`).
/// Each path answers for itself: one file the host cannot inspect neither
/// fails the whole reply nor reads as deleted — it is reported as exactly
/// that.
pub async fn stat_files(
  payload : @protocol.StatFilesPayload,
) -> @protocol.StatFilesReply {
  let stats : Array[@protocol.FileStat] = []
  for path in payload.paths {
    let file = @pathx.Absolute::parse_resource_path(path)
    stats.push({ path, signature: file_signature(file.to_string()), })
  }
  { stats, }
}

///|
/// Include mtime, ctime and size so timestamp-preserving replacements and
/// writes are observable to every viewer. `Missing` is the path
/// no longer resolving to a file — deleted, or an ancestor that stopped being
/// a directory — by far the common failure. Every other stat error is
/// `Failed` with the OS message: the panel then re-reads the file so the
/// read's own error (or the content) replaces the guess, and the log keeps
/// the stat's.
async fn file_signature(absolute : String) -> @protocol.FileSignature {
  let sig = try {
    // file_size uses lstat in the async library. Resolve first so all three
    // attributes describe the same target as read_file's open handle.
    let target = @fs.realpath(absolute)
    file_stamp(@fs.mtime(target), @fs.ctime(target), @fs.file_size(target))
  } catch {
    @os_error.OsError(NotFound | NotDirectory, ..) => return Missing
    error => {
      if @xlog.warn(category="filesystem") is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field("event", "stat_failed")
        ..write_object_field("path", absolute)
        ..write_object_field("error", "\{error}")
        .write_object_end()
      }
      return Failed("\{error}")
    }
  }
  Present(sig)
}

///|
fn file_stamp(
  mtime : @fs.Timestamp,
  ctime : @fs.Timestamp,
  size : Int64,
) -> String {
  "\{mtime.sec()}:\{mtime.subsec_nanos()}:\{ctime.sec()}:\{ctime.subsec_nanos()}:\{size}"
}

///|
/// Capture source bytes within the workspace boundary and share size limit.
pub async fn capture(payload : @protocol.ReadFilePayload) -> (String, Bytes) {
  guard payload.root is Some(root) else {
    raise InvalidRequest("Sharing requires a workspace root.")
  }
  let root = @pathx.Absolute::parse_resource_path(root)
  let file = resolve_wire_path(root, payload.path)
  guard root.contains(file) else {
    raise InvalidRequest("The file is outside the workspace.")
  }
  let real_root = @pathx.Path(@fs.realpath(root.to_string())).resolve()
  let real_file = @pathx.Path(@fs.realpath(file.to_string())).resolve()
  guard real_file.relative_to(root=real_root) is Some(_) else {
    raise InvalidRequest("The file is outside the workspace.")
  }
  guard @fs.kind(real_file.to_string()) is Regular else {
    raise InvalidRequest("Only files can be shared.")
  }
  let source = @fs.open(real_file.to_string(), mode=ReadOnly)
  defer source.close()
  guard source.kind() is Regular else {
    raise InvalidRequest("Only files can be shared.")
  }
  guard source.size() <= MaxShareFileBytes.to_int64() else {
    raise InvalidRequest("The file exceeds the share size limit.")
  }
  guard read_bounded(source, MaxShareFileBytes) is Some(bytes) else {
    raise InvalidRequest("The file exceeds the share size limit.")
  }
  (file.to_path().basename().to_owned(), bytes)
}

///|
/// Read a bounded regular UTF-8 text file beneath `root` for export bundling,
/// returning `(Some(content), bytes_read)` when the file fits `max_bytes` and
/// is valid NUL-free UTF-8, or `(None, bytes_read)` with the exact byte count
/// read when oversized, non-regular, or binary.
pub async fn read_utf8_capped(
  root : String,
  path : String,
  max_bytes : Int32,
) -> (String?, Int64) {
  guard max_bytes > 0 else { return (None, 0L) }
  let root = @pathx.Absolute::parse_resource_path(root)
  let file = resolve_wire_path(root, path)
  guard root.contains(file) else { return (None, 0L) }
  let real_root = @pathx.Path(@fs.realpath(root.to_string())).resolve()
  let real_file = @pathx.Path(@fs.realpath(file.to_string())).resolve()
  guard real_file.relative_to(root=real_root) is Some(_) else {
    return (None, 0L)
  }
  guard @fs.kind(real_file.to_string()) is Regular else { return (None, 0L) }
  let source = @fs.open(real_file.to_string(), mode=ReadOnly)
  defer source.close()
  guard source.kind() is Regular else { return (None, 0L) }
  let limit = max_bytes.to_int64()
  if source.size() > limit {
    return (None, 0L)
  }
  let buffer = @buffer.Buffer()
  let chunk = FixedArray::make(65536, b'\x00')
  let mut bytes_read = 0L
  for ;; {
    let remaining = limit - bytes_read
    let chunk_limit = Int64::min(chunk.length().to_int64(), remaining + 1L).to_int()
    let read = source.read_into(chunk.mut_view(end=chunk_limit))
    guard read > 0 else { break }
    bytes_read += read.to_int64()
    if read.to_int64() > remaining {
      return (None, bytes_read)
    }
    buffer.write_bytesview(Bytes::from_array(chunk[:read]))
  }
  match @filekind.classify(buffer.to_bytes()) {
    Utf8Text(content) if !content.contains_char('\u{0}') =>
      (Some(content), bytes_read)
    _ => (None, bytes_read)
  }
}
