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
  let root_exists = @fsx.is_dir(root.to_path()) catch {
    error =>
      raise InvalidRequest("could not inspect workspace root \{root}: \{error}")
  }
  guard root_exists else {
    raise InvalidRequest("workspace root \{root} does not exist")
  }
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
async test "semantic selections materialize as bounded JSONL below the checkout" {
  let dir = @fs.tmpdir(prefix="openseek-semantic-selection-")
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(@fs.realpath(dir))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  let reply = materialize_semantic_selection({
    root,
    artifact_id: "semantic-search-8-3",
    patterns: ["inspect($(x:arg))"],
    include_glob: "src/**",
    exclude_glob: "generated/**",
    matches: [
      {
        rule_id: "inspect",
        description: Some("inspection"),
        file: "src/main.mbt",
        start_line: 4,
        start_column: 1,
        end_line: 4,
        end_column: 12,
        matched_source: "inspect(value)",
      },
    ],
  })
  assert_eq(
    reply.path,
    ".openseek/agent-context/semantic-search/semantic-search-8-3.jsonl",
  )
  assert_eq(reply.match_count, 1)
  assert_eq(reply.file_count, 1)
  let written = @fs.read_text(@pathx.Path(dir).join(reply.path).to_string())
  assert_true(written.contains("\"kind\":\"semantic-search-selection\""))
  assert_true(written.contains("inspect(value)"))
}

///|
async test "semantic selection accepts an existing artifact directory" {
  let dir = @fs.tmpdir(prefix="openseek-semantic-selection-existing-")
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(@fs.realpath(dir))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  let artifact_dir = @pathx.Path(dir).join(
    ".openseek/agent-context/semantic-search",
  )
  @fs.mkdir(artifact_dir.to_string(), recursive=true)
  @fs.write_text(
    artifact_dir.join("previous.jsonl").to_string(),
    "old snapshot\n",
    create_mode=CreateNew,
  )
  let reply = materialize_semantic_selection({
    root,
    artifact_id: "semantic-search-existing",
    patterns: ["inspect($(x:arg))"],
    include_glob: "",
    exclude_glob: "",
    matches: [],
  })
  assert_true(reply.path.contains("semantic-search-existing"))
  assert_true(@fs.exists(@pathx.Path(dir).join(reply.path).to_string()))
  assert_eq(
    @fs.read_text(artifact_dir.join("previous.jsonl").to_string()),
    "old snapshot\n",
  )
}

///|
async test "semantic selection materialization rejects path-shaped ids" {
  let dir = @fs.tmpdir(prefix="openseek-semantic-selection-invalid-")
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(@fs.realpath(dir))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  let mut rejected = false
  ignore(
    materialize_semantic_selection({
      root,
      artifact_id: "../escape",
      patterns: [],
      include_glob: "",
      exclude_glob: "",
      matches: [],
    }),
  ) catch {
    InvalidRequest(_) => rejected = true
    error => raise error
  }
  assert_true(rejected)
}

///|
async test "semantic selection materialization never replaces an old snapshot" {
  let dir = @fs.tmpdir(prefix="openseek-semantic-selection-retry-")
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(@fs.realpath(dir))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  let payload : @protocol.MaterializeSemanticSelectionPayload = {
    root,
    artifact_id: "semantic-search-1-1",
    patterns: ["inspect($(x:arg))"],
    include_glob: "",
    exclude_glob: "",
    matches: [
      {
        rule_id: "inspect",
        description: Some("first"),
        file: "src/first.mbt",
        start_line: 1,
        start_column: 1,
        end_line: 1,
        end_column: 12,
        matched_source: "inspect(first)",
      },
    ],
  }
  let first = materialize_semantic_selection(payload)
  let first_path = @pathx.Path(dir).join(first.path).to_string()
  let first_content = @fs.read_text(first_path)
  let second = materialize_semantic_selection({
    ..payload,
    matches: [
      {
        ..payload.matches[0],
        description: Some("second"),
        matched_source: "inspect(second)",
      },
    ],
  })
  assert_true(second.path != first.path)
  assert_eq(@fs.read_text(first_path), first_content)
  let second_path = @pathx.Path(dir).join(second.path).to_string()
  assert_true(@fs.read_text(second_path).contains("inspect(second)"))
}

///|
async test "semantic selection materialization refuses a deleted workspace root without recreating it" {
  let dir = @fs.tmpdir(prefix="openseek-semantic-selection-missing-")
  defer @fs.remove(dir, recursive=true)
  let project = @pathx.Path(@fs.realpath(dir))
    .to_absolute()
    .unwrap()
    .join("project")
  @fsx.ensure_dir(project.to_path())
  let root = project.to_uri_path().unwrap()
  @fs.remove(project.0, recursive=true)
  let outcome = Ok(
    materialize_semantic_selection({
      root,
      artifact_id: "semantic-search-missing",
      patterns: [],
      include_glob: "",
      exclude_glob: "",
      matches: [],
    }),
  ) catch {
    error => Err(error)
  }
  assert_true(
    outcome is Err(InvalidRequest(message)) &&
    message.contains("does not exist"),
  )
  assert_false(@fs.exists(project.0))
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
  let office_media_type = match @protocol.office_media_type(file.to_string()) {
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
async test "PDF reads preserve bytes and use the document limit with or without an extension" {
  let dir = @fs.tmpdir(prefix="openseek-read-pdf-")
  defer @fs.remove(dir, recursive=true)
  let bytes = @utf8.encode("%PDF-1.7\n" + "x".repeat(MaxEditorFileBytes + 1))
  for name in ["report.PDF", "report-without-extension"] {
    let file = "\{dir}/\{name}"
    @fs.write_binary(file, bytes, create_mode=CreateOrTruncate)
    let absolute = @pathx.Path(@fs.realpath(file))
      .to_absolute()
      .unwrap()
      .to_uri_path()
      .unwrap()
    match read_file({ max_bytes: None, path: absolute, root: None, }) {
      BinaryContent(data_base64~, media_type~, sig~) => {
        assert_eq(media_type, "application/pdf")
        assert_eq(@base64.decode(data_base64), bytes)
        assert_true(!sig.is_empty())
      }
      _ => fail("PDF reads must retain the original binary payload")
    }
    @fs.write_text(
      file,
      "%PDF-1.7\n" + "x".repeat(MaxOfficeFileBytes),
      create_mode=TruncateExisting,
    )
    assert_eq(
      read_file({ max_bytes: None, path: absolute, root: None, }),
      Oversized,
    )
  }
}

///|
async test "binary file reads expose only recognized raster signatures" {
  let dir = "_build/host-read-file-image-test"
  if @fs.exists(dir) {
    @fs.remove(dir, recursive=true)
  }
  @fs.mkdir(dir, recursive=true)
  let image = "\{dir}/image.png"
  @fs.write_binary(
    image,
    b"\x89PNG\r\n\x1a\nsmall",
    create_mode=CreateOrTruncate,
  )
  let absolute = @pathx.Path(@fs.realpath(image))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  assert_true(
    read_file({ max_bytes: None, path: absolute, root: None, })
    is BinaryContent(
      data_base64="iVBORw0KGgpzbWFsbA==",
      media_type="image/png",
      sig=_,
    ),
  )
  let root = @pathx.Path(@fs.realpath(dir))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  assert_true(
    read_file({ max_bytes: None, path: "image.png", root: Some(root), })
    is BinaryContent(
      data_base64="iVBORw0KGgpzbWFsbA==",
      media_type="image/png",
      sig=_,
    ),
  )
  let disguised = "\{dir}/not-an-image.png"
  @fs.write_binary(disguised, b"\xffnot an image", create_mode=CreateOrTruncate)
  let disguised_absolute = @pathx.Path(@fs.realpath(disguised))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  assert_eq(
    read_file({ max_bytes: None, path: disguised_absolute, root: None, }),
    Binary,
  )
  @fs.remove(dir, recursive=true)
}

///|
async test "Office file reads return original package bytes and media type" {
  let dir = "_build/host-read-file-office-test"
  if @fs.exists(dir) {
    @fs.remove(dir, recursive=true)
  }
  @fs.mkdir(dir, recursive=true)
  let xlsx = "\{dir}/example.xlsx"
  let package_bytes = b"PK\x03\x04office fixture"
  @fs.write_binary(xlsx, package_bytes, create_mode=CreateOrTruncate)
  let absolute = @pathx.Path(@fs.realpath(xlsx))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  match read_file({ max_bytes: None, path: absolute, root: None, }) {
    BinaryContent(data_base64~, media_type~, sig~) => {
      assert_eq(
        media_type, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      )
      assert_eq(data_base64, @base64.encode(package_bytes))
      assert_true(!sig.is_empty())
    }
    _ => fail("an .xlsx read must preserve its original package bytes")
  }
  @fs.remove(dir, recursive=true)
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

///|
#cfg(not(platform="windows"))
async test "read_utf8_capped rejects escaping symlinks and enforces exact read limits" {
  let outer = @fs.tmpdir(prefix="openseek-read-capped-")
  defer @fs.remove(outer, recursive=true)
  let secret = "\{outer}/secret.txt"
  @fs.write_text(secret, "top-secret", create_mode=CreateOrTruncate)
  let workspace = "\{outer}/workspace"
  @fs.mkdir(workspace, recursive=true)
  @fs.symlink(target=secret, "\{workspace}/escape.html")
  @fs.write_text(
    "\{workspace}/ok.html",
    "<h1>ok</h1>",
    create_mode=CreateOrTruncate,
  )
  @fs.write_binary(
    "\{workspace}/bin.html",
    b"\xff\xfe\x00bad",
    create_mode=CreateOrTruncate,
  )
  let root = @pathx.Path(workspace).resolve().resource_path()
  assert_eq(read_utf8_capped(root, "escape.html", 1024), (None, 0L))
  assert_eq(read_utf8_capped(root, "ok.html", 11), (Some("<h1>ok</h1>"), 11L))
  assert_eq(read_utf8_capped(root, "ok.html", 10), (None, 0L))
  assert_eq(read_utf8_capped(root, "bin.html", 1024), (None, 6L))
}
