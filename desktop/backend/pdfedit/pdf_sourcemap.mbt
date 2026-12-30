///|
const TypstEmbeddedSourcemapName : String = "typst.sourcemap.json"

///|
priv struct TypstSourceFile {
  path : String
  mut sha256 : String
}

///|
priv struct TypstSourceSpan {
  file : Int32
  mut start : Int32
  mut end : Int32
}

///|
priv struct TypstSourceRegion {
  source : Int32
  mut x : Double
  mut y : Double
  mut width : Double
  mut height : Double
}

///|
priv struct TypstSourcePage {
  width : Double
  height : Double
  regions : Array[TypstSourceRegion]
}

///|
priv struct TypstSourceMap {
  version : Int32
  files : Array[TypstSourceFile]
  sources : Array[TypstSourceSpan]
  pages : Array[TypstSourcePage]
}

///|
pub(all) struct WorkspaceFile {
  path : String
  sig : String
  bytes : Bytes
}

///|
priv struct ResolvedWorkspaceTypstFile {
  file : WorkspaceFile
  resource_path : String
  source_file : String
}

///|
priv struct MatchedTypstSpanEdit {
  file_index : Int32
  start : Int32
  end : Int32
  before : String
  after : String
  source_ids : Array[Int32]
  region_ids : Array[Int32]
  new_bounds : (Double, Double, Double, Double)?
}

///|
pub struct FileWrite {
  before : WorkspaceFile
  after_bytes : Bytes
  priv patch : @protocol.PdfTypstFilePatch
}

///|
priv enum PreparedTypstSync {
  NoWorkspaceTypst
  FallbackOnly(Array[String])
  ReadyToSync(
    writes~ : Array[FileWrite],
    sourcemap_bytes~ : Bytes,
    fallback_sources~ : Array[String],
  )
}

///|
fn pdf_sha256_hex(bytes : Bytes) -> String {
  @crypto.bytes_to_hex_string(@crypto.sha256(bytes))
}

///|
fn sourcemap_exact_int(
  object : @json_object.JsonObject,
  key : String,
) -> Int32 raise @json.JsonDecodeError {
  let raw = object.required_json(key)
  let path = object.path.add_key(key)
  let decoded : Int32 = @json.from_json(raw, path~)
  guard raw is Number(number, ..) &&
    number.is_finite() &&
    number == decoded.to_double() else {
    raise JsonDecodeError((path, "expected an exact integer"))
  }
  decoded
}

///|
fn sourcemap_finite_double(
  object : @json_object.JsonObject,
  key : String,
) -> Double raise @json.JsonDecodeError {
  let raw = object.required_json(key)
  let path = object.path.add_key(key)
  guard raw is Number(value, ..) && value.is_finite() else {
    raise JsonDecodeError((path, "expected a finite number"))
  }
  value
}

///|
impl ToJson for TypstSourceFile with fn to_json(self) {
  { "path": Json(self.path), "sha256": Json(self.sha256) }
}

///|
impl FromJson for TypstSourceFile with fn from_json(json, path) {
  let o = @json_object.JsonObject::decode(json, path, "TypstSourceFile")
  let file_path = o.required_string("path")
  let sha256 = o.required_string("sha256")
  guard !file_path.is_empty() && !sha256.is_empty() else {
    raise JsonDecodeError((path, "expected non-empty Typst path and sha256"))
  }
  { path: file_path, sha256: sha256.to_lower(), }
}

///|
impl ToJson for TypstSourceSpan with fn to_json(self) {
  { "file": Json(self.file), "start": Json(self.start), "end": Json(self.end) }
}

///|
impl FromJson for TypstSourceSpan with fn from_json(json, path) {
  let o = @json_object.JsonObject::decode(json, path, "TypstSourceSpan")
  let file = sourcemap_exact_int(o, "file")
  let start = sourcemap_exact_int(o, "start")
  let end = sourcemap_exact_int(o, "end")
  guard file >= 0 && start >= 0 && end >= start else {
    raise JsonDecodeError((path, "invalid Typst source span"))
  }
  { file, start, end, }
}

///|
impl ToJson for TypstSourceRegion with fn to_json(self) {
  {
    "source": Json(self.source),
    "x": Json(self.x),
    "y": Json(self.y),
    "width": Json(self.width),
    "height": Json(self.height),
  }
}

///|
impl FromJson for TypstSourceRegion with fn from_json(json, path) {
  let o = @json_object.JsonObject::decode(json, path, "TypstSourceRegion")
  let source = sourcemap_exact_int(o, "source")
  let x = sourcemap_finite_double(o, "x")
  let y = sourcemap_finite_double(o, "y")
  let width = sourcemap_finite_double(o, "width")
  let height = sourcemap_finite_double(o, "height")
  guard source >= 0 && width >= 0.0 && height >= 0.0 else {
    raise JsonDecodeError((path, "invalid Typst source region"))
  }
  { source, x, y, width, height, }
}

///|
impl ToJson for TypstSourcePage with fn to_json(self) {
  {
    "width": Json(self.width),
    "height": Json(self.height),
    "regions": Json(self.regions),
  }
}

///|
impl FromJson for TypstSourcePage with fn from_json(json, path) {
  let o = @json_object.JsonObject::decode(json, path, "TypstSourcePage")
  let width = sourcemap_finite_double(o, "width")
  let height = sourcemap_finite_double(o, "height")
  let regions : Array[TypstSourceRegion] = o.required_array_of("regions")
  guard width > 0.0 && height > 0.0 else {
    raise JsonDecodeError((path, "invalid Typst source page dimensions"))
  }
  { width, height, regions, }
}

///|
impl ToJson for TypstSourceMap with fn to_json(self) {
  {
    "version": Json(self.version),
    "files": Json(self.files),
    "sources": Json(self.sources),
    "pages": Json(self.pages),
  }
}

///|
impl FromJson for TypstSourceMap with fn from_json(json, path) {
  let o = @json_object.JsonObject::decode(json, path, "TypstSourceMap")
  let version = sourcemap_exact_int(o, "version")
  guard version == 1 else {
    raise JsonDecodeError(
      (path.add_key("version"), "unsupported Typst source map version"),
    )
  }
  let files : Array[TypstSourceFile] = o.required_array_of("files")
  guard !files.is_empty() else {
    raise JsonDecodeError(
      (path.add_key("files"), "expected Typst source files"),
    )
  }
  let sources : Array[TypstSourceSpan] = o.required_array_of("sources")
  for i, span in sources {
    guard span.file < files.length() else {
      raise JsonDecodeError(
        (
          path.add_key("sources").add_index(i).add_key("file"),
          "Typst source file index out of bounds",
        ),
      )
    }
  }
  let pages : Array[TypstSourcePage] = o.required_array_of("pages")
  for p_idx, page in pages {
    for r_idx, reg in page.regions {
      guard reg.source < sources.length() else {
        raise JsonDecodeError(
          (
            path
            .add_key("pages")
            .add_index(p_idx)
            .add_key("regions")
            .add_index(r_idx)
            .add_key("source"),
            "Typst source span index out of bounds",
          ),
        )
      }
    }
  }
  { version, files, sources, pages, }
}

///|
fn parse_typst_sourcemap(bytes : Bytes) -> TypstSourceMap? {
  let text = @utf8.decode(bytes) catch { _ => return None }
  let root = @json.parse(text) catch { _ => return None }
  Some(@json.from_json(root)) catch {
    _ => None
  }
}

///|
fn TypstSourceMap::encode_bytes(self : TypstSourceMap) -> Bytes {
  @utf8.encode(ToJson::to_json(self).stringify())
}

///|
fn read_embedded_typst_sourcemap(doc : @pdf.PdfDocument) -> TypstSourceMap? {
  let attachments = doc.list_attached_files() catch { _ => return None }
  for att in attachments {
    if att.pagenumber == 0 &&
      att.name == TypstEmbeddedSourcemapName &&
      att.data is Some(bytes) {
      return parse_typst_sourcemap(bytes)
    }
  }
  None
}

///|
fn replace_embedded_typst_sourcemap(
  doc : @pdf.PdfDocument,
  sourcemap_bytes : Bytes,
) -> @pdf.PdfDocument? {
  let attachments = doc.list_attached_files() catch { _ => return None }
  let mut cleaned = doc.remove_attached_files() catch { _ => return None }
  let mut replaced = false
  for att in attachments {
    let data = if att.pagenumber == 0 && att.name == TypstEmbeddedSourcemapName {
      replaced = true
      sourcemap_bytes
    } else {
      match att.data {
        Some(existing) => existing
        None => continue
      }
    }
    let page_number = if att.pagenumber > 0 {
      Some(att.pagenumber)
    } else {
      None
    }
    cleaned = cleaned.attach_file(
      att.name,
      data,
      keep_version=true,
      page_number~,
      relationship=att.relationship,
      description=att.description,
    ) catch {
      _ => return None
    }
  }
  if !replaced {
    return None
  }
  Some(cleaned)
}

///|
/// Resolve source-map `.typ` paths directly against the PDF's directory (and
/// the workspace root when different) without recursive directory traversal.
async fn resolve_workspace_typst_files(
  payload : @protocol.EditPdfTextPayload,
  workspace : String?,
  sm : TypstSourceMap,
  read : async (String, String) -> WorkspaceFile?,
) -> (Map[Int32, ResolvedWorkspaceTypstFile], Array[String]) {
  let by_index : Map[Int32, ResolvedWorkspaceTypstFile] = Map([])
  let fallback_sources : Array[String] = []
  guard workspace is Some(root) && root.has_prefix("/") else {
    return (by_index, fallback_sources)
  }
  let prefix = if root.has_suffix("/") { root } else { root + "/" }
  let directory = match payload.path.strip_prefix(prefix) {
    Some(pdf) =>
      match pdf.rev_split_once("/") {
        Some((dir, _)) => dir.to_owned() + "/"
        None => ""
      }
    None => return (by_index, fallback_sources)
  }
  let cache : Map[String, WorkspaceFile?] = Map([])
  // Only fetch sources referenced by this page, once per candidate path.
  guard sm.pages.get(payload.page - 1) is Some(page) else {
    return (by_index, fallback_sources)
  }
  let indices : Set[Int32] = Set([])
  for region in page.regions {
    indices.insert(sm.sources[region.source].file)
  }
  for i in indices {
    let entry = sm.files[i]
    guard entry.path.has_suffix(".typ") && !entry.path.has_prefix("/") else {
      continue
    }
    for base in [directory, ""] {
      let relative = @pathx.Relative(base + entry.path).normalize()
      guard @pathx.Relative::root().contains(relative) else { continue }
      let resource_path = prefix + relative.0
      if !cache.contains(resource_path) {
        cache[resource_path] = read(root, resource_path)
      }
      guard cache[resource_path] is Some(file) else { continue }
      let source_file = relative.to_string()
      by_index[i] = { file, resource_path, source_file, }
      if !fallback_sources.contains(source_file) {
        fallback_sources.push(source_file)
      }
      break
    }
  }
  (by_index, fallback_sources)
}

///|
fn is_typst_line_start(bytes : Bytes, byte_start : Int32) -> Bool {
  let mut idx = byte_start - 1
  while idx >= 0 {
    let b = bytes[idx]
    if b == b'\n' || b == b'\r' {
      return true
    }
    if b != b' ' && b != b'\t' {
      return false
    }
    idx -= 1
  }
  true
}

///|
fn typst_markup_special(c : Char) -> Bool {
  match c {
    '#' | '$' | '*' | '_' | '`' | '\\' | '[' | ']' | '<' | '>' | '@' | '~' =>
      true
    '"' | '\'' => true // Prevent smart quotes.
    _ => false
  }
}

///|
/// Decode only the literal escapes we write. Other backslash sequences
/// may be Typst syntax, such as a line break or another Unicode escape.
fn unescape_typst_literal(source : String) -> String? {
  if !source.contains("\\") {
    return Some(source)
  }
  let out = StringBuilder()
  let chars = source.iter()
  while chars.next() is Some(c) {
    if c == '\\' {
      match chars.next() {
        Some('u') => {
          for ch in "{20}" {
            guard chars.next() == Some(ch) else { return None }
          }
          out.write_char(' ')
        }
        Some(next) if typst_markup_special(next) => out.write_char(next)
        _ => return None
      }
    } else {
      out.write_char(c)
    }
  }
  Some(out.to_string())
}

///|
/// Keep falling back on comments, shorthand and block-level constructs.
fn escape_typst_literal(text : String, at_line_start~ : Bool) -> String? {
  if text.contains("\n") ||
    text.contains("\r") ||
    text.contains("//") ||
    text.contains("/*") ||
    text.contains("*/") ||
    text.contains("--") {
    return None
  }
  if at_line_start {
    let trimmed = text.trim_start()
    if trimmed.has_prefix("=") ||
      trimmed.has_prefix("-") ||
      trimmed.has_prefix("+") ||
      trimmed.has_prefix("/") {
      return None
    }
    // Numbered list marker at line start such as `1. item`.
    let mut saw_digit = false
    for i, ch in trimmed {
      if ch >= '0' && ch <= '9' {
        saw_digit = true
      } else {
        if saw_digit && ch == '.' && i + 1 < trimmed.length() {
          return None
        }
        break
      }
    }
  }
  let out = StringBuilder()
  // Typst collapses ordinary spaces. Keep only the first space between words.
  let body = text.trim_end(chars=" ")
  let mut after_space = true
  for c in body {
    if c == ' ' && after_space {
      out.write_string("\\u{20}")
      continue
    }
    after_space = c == ' '
    if typst_markup_special(c) {
      out.write_char('\\')
    }
    out.write_char(c)
  }
  for _ in body.length()..<text.length() {
    out.write_string("\\u{20}")
  }
  Some(out.to_string())
}

///|
fn typst_source_ref_counts(sm : TypstSourceMap) -> FixedArray[Int32] {
  let counts = FixedArray::make(sm.sources.length(), 0)
  for page in sm.pages {
    for region in page.regions {
      if region.source >= 0 && region.source < counts.length() {
        counts[region.source] += 1
      }
    }
  }
  counts
}

///|
/// Find unique-reference leaf Typst source spans overlapping `bounds` (in PDF
/// user space) whose contiguous markup literal renders as `expected_text`.
fn match_typst_literal_range(
  sm : TypstSourceMap,
  page_number : Int32,
  bounds : (Double, Double, Double, Double),
  expected_text : String,
  after_text : String,
  new_bounds : (Double, Double, Double, Double)?,
  ref_counts : FixedArray[Int32],
  loaded_files : Map[Int32, Bytes],
) -> MatchedTypstSpanEdit? {
  guard page_number >= 1 && page_number <= sm.pages.length() else {
    return None
  }
  let sm_page = sm.pages[page_number - 1]
  let (sx0, sy0, sx1, sy1) = bounds
  let sh = sy1 - sy0
  if sh <= 0.0 {
    return None
  }
  let candidates : Array[(Int32, Int32, TypstSourceSpan)] = []
  for r_idx, reg in sm_page.regions {
    let rx0 = reg.x
    let rx1 = reg.x + reg.width
    let ry0 = sm_page.height - (reg.y + reg.height)
    let ry1 = sm_page.height - reg.y
    let rh = ry1 - ry0
    let rw = rx1 - rx0
    if rh <= 0.0 {
      continue
    }
    let ov_y = ry1.min(sy1) - ry0.max(sy0)
    if ov_y <= 0.0 || ov_y < 0.45 * rh.min(sh) {
      continue
    }
    let horiz_ok = if rw > 0.5 {
      let ov_x = rx1.min(sx1) - rx0.max(sx0)
      ov_x >= 0.5 * rw
    } else {
      let cx = (rx0 + rx1) * 0.5
      cx >= sx0 - 1.0 && cx <= sx1 + 1.0
    }
    if !horiz_ok {
      continue
    }
    candidates.push((r_idx, reg.source, sm.sources[reg.source]))
  }
  if candidates.is_empty() {
    return None
  }
  // Drop enclosing container spans (such as `rect[...]`) that strictly wrap a
  // leaf text span in the same file.
  let leaves : Array[(Int32, Int32, TypstSourceSpan)] = []
  for cand in candidates {
    let (_, src_a, a) = cand
    let encloses_inner = candidates.any(other => {
      let (_, src_b, b) = other
      src_a != src_b &&
      a.file == b.file &&
      a.start <= b.start &&
      b.end <= a.end &&
      (a.start < b.start || b.end < a.end)
    })
    if !encloses_inner {
      leaves.push(cand)
    }
  }
  if leaves.is_empty() {
    return None
  }
  let file_index = leaves[0].2.file
  guard loaded_files.get(file_index) is Some(file_bytes) else { return None }
  for leaf in leaves {
    let (_, source_id, span) = leaf
    if span.file != file_index || ref_counts[source_id] != 1 {
      return None
    }
  }
  leaves.sort_by((a, b) => a.2.start.compare(b.2.start))
  for i in 1..<leaves.length() {
    if leaves[i - 1].2.end != leaves[i].2.start {
      return None
    }
  }
  let start = leaves[0].2.start
  let end = leaves[leaves.length() - 1].2.end
  guard start >= 0 && end >= start && end <= file_bytes.length() else {
    return None
  }
  let slice_text = @utf8.decode(file_bytes[start:end]) catch {
    _ => return None
  }
  guard unescape_typst_literal(slice_text) == Some(expected_text) else {
    return None
  }
  let at_line_start = is_typst_line_start(file_bytes, start)
  guard escape_typst_literal(after_text, at_line_start~) is Some(escaped) else {
    return None
  }
  Some({
    file_index,
    start,
    end,
    // Patch offsets, undo and redo all operate on the original source bytes.
    before: slice_text,
    after: escaped,
    source_ids: leaves.map(item => item.1),
    region_ids: leaves.map(item => item.0),
    new_bounds,
  })
}

///|
/// Plan a direct `.typ` write and embedded source-map update for a saved PDF
/// replacement. Any unmet safety invariant falls back cleanly without failing
/// the PDF edit.
async fn prepare_typst_sync_for_replace(
  read : async (String, String) -> WorkspaceFile?,
  workspace : String?,
  source_doc : @pdf.PdfDocument,
  original : PdfBlock,
  payload : @protocol.EditPdfTextPayload,
  updated : Source,
) -> PreparedTypstSync {
  guard read_embedded_typst_sourcemap(source_doc) is Some(sm) else {
    return NoWorkspaceTypst
  }
  let (resolved_files, fallback_sources) = resolve_workspace_typst_files(
    payload, workspace, sm, read,
  )
  if fallback_sources.is_empty() {
    return NoWorkspaceTypst
  }
  let combined_after = payload.segments.join("")
  // Deleting an entire block could leave dangling markup markers (`= `, `- `).
  if combined_after.is_blank() {
    return FallbackOnly(fallback_sources)
  }
  // Load and verify SHA-256 of resolved workspace `.typ` files against the source map.
  let loaded_files : Map[Int32, Bytes] = Map([])
  for idx, resolved in resolved_files {
    let bytes = resolved.file.bytes
    if pdf_sha256_hex(bytes) == sm.files[idx].sha256 {
      loaded_files[idx] = bytes
    }
  }
  if loaded_files.is_empty() {
    return FallbackOnly(fallback_sources)
  }
  let ref_counts = typst_source_ref_counts(sm)
  let updated_block = updated.find_updated(original, combined_after)
  // Strategy 1: per-span literal matching (preserves untouched sibling styled
  // runs such as `plain *bold* plain` when only one run changes).
  let span_edits : Array[MatchedTypstSpanEdit] = []
  let mut per_span_ok = true
  let same_span_count = match updated_block {
    Some(ub) => ub.raw.spans.length() == original.raw.spans.length()
    None => false
  }
  for i, orig_span in original.raw.spans {
    let after_seg = payload.segments[i]
    if after_seg == orig_span.text {
      continue
    }
    let new_span_bounds = match (updated_block, same_span_count) {
      (Some(ub), true) => {
        let b = ub.raw.spans[i].bbox
        Some((b.min_x, b.min_y, b.max_x, b.max_y))
      }
      (Some(ub), false) => Some(ub.line.bounds)
      (None, _) => None
    }
    let b = orig_span.bbox
    match
      match_typst_literal_range(
        sm,
        payload.page,
        (b.min_x, b.min_y, b.max_x, b.max_y),
        orig_span.text,
        after_seg,
        new_span_bounds,
        ref_counts,
        loaded_files,
      ) {
      Some(matched) => span_edits.push(matched)
      None => {
        per_span_ok = false
        break
      }
    }
  }
  let chosen_edits : Array[MatchedTypstSpanEdit] = if per_span_ok &&
    !span_edits.is_empty() {
    span_edits
  } else {
    // Strategy 2: whole-block contiguous literal matching (covers wrapped
    // plain paragraphs whose lines belong to one contiguous Markup literal).
    let new_block_bounds = updated_block.map(ub => ub.line.bounds)
    match
      match_typst_literal_range(
        sm,
        payload.page,
        original.line.bounds,
        original.line.text,
        combined_after,
        new_block_bounds,
        ref_counts,
        loaded_files,
      ) {
      Some(block_edit) => [block_edit]
      None => return FallbackOnly(fallback_sources)
    }
  }
  // Group edits by `.typ` file and verify non-overlapping byte ranges.
  let edits_by_file : Map[Int32, Array[MatchedTypstSpanEdit]] = Map([])
  for edit in chosen_edits {
    let list = edits_by_file.get(edit.file_index).unwrap_or([])
    list.push(edit)
    edits_by_file[edit.file_index] = list
  }
  let writes : Array[FileWrite] = []
  let sm_page = sm.pages[payload.page - 1]
  for file_index, list in edits_by_file {
    guard resolved_files.get(file_index) is Some(resolved) &&
      loaded_files.get(file_index) is Some(before_bytes) else {
      return FallbackOnly(fallback_sources)
    }
    list.sort_by((a, b) => a.start.compare(b.start))
    for i in 1..<list.length() {
      if list[i - 1].end > list[i].start {
        return FallbackOnly(fallback_sources)
      }
    }
    let buf = Buffer(capacity=before_bytes.length() + 64)
    let hunks : Array[@protocol.PdfTypstHunk] = []
    let mut cursor = 0
    let mut cumulative_delta = 0
    for item in list {
      buf.write_bytesview(before_bytes[cursor:item.start])
      let after_bytes_part = @utf8.encode(item.after)
      let after_start = item.start + cumulative_delta
      buf.write_bytesview(after_bytes_part)
      let old_len = item.end - item.start
      let new_len = after_bytes_part.length()
      let delta = new_len - old_len
      hunks.push({
        before_start: item.start,
        after_start,
        before: item.before,
        after: item.after,
      })
      // Shift source spans in `sm.sources` for this file using pre-shift positions.
      // Apply sequentially by shifting against the already-shifted coordinates
      // (`shifted_start = item.start + cumulative_delta`, `shifted_end = item.end + cumulative_delta`).
      let shifted_start = after_start
      let shifted_end = item.end + cumulative_delta
      for s_idx, span in sm.sources {
        if span.file != file_index {
          continue
        }
        if item.source_ids.contains(s_idx) {
          if s_idx == item.source_ids[0] {
            span.start = shifted_start
            span.end = shifted_start + new_len
          } else {
            span.start = shifted_start + new_len
            span.end = shifted_start + new_len
          }
        } else if span.start >= shifted_end {
          span.start += delta
          span.end += delta
        } else if span.start <= shifted_start &&
          span.end >= shifted_end &&
          (span.start < shifted_start || span.end > shifted_end) {
          // Enclosing container span (such as `rect[...]`, `block[...]`, or
          // `slide[...]`): keep `start` anchored and adjust `end` by `delta`.
          span.end += delta
        } else if span.end > shifted_start {
          // Unexpected partial or inner overlap with an unrelated source span; abort sync safely.
          return FallbackOnly(fallback_sources)
        }
      }
      if item.new_bounds is Some((nx0, ny0, nx1, ny1)) {
        for k, r_idx in item.region_ids {
          let reg = sm_page.regions[r_idx]
          if k == 0 {
            reg.x = nx0
            reg.y = (sm_page.height - ny1).max(0.0)
            reg.width = (nx1 - nx0).max(0.0)
            reg.height = (ny1 - ny0).max(0.0)
          } else {
            reg.x = nx1
            reg.y = (sm_page.height - ny1).max(0.0)
            reg.width = 0.0
            reg.height = 0.0
          }
        }
      }
      cumulative_delta += delta
      cursor = item.end
    }
    buf.write_bytesview(before_bytes[cursor:])
    let after_bytes = buf.to_bytes()
    let before_sha256 = sm.files[file_index].sha256
    let after_sha256 = pdf_sha256_hex(after_bytes)
    sm.files[file_index].sha256 = after_sha256
    writes.push({
      before: resolved.file,
      after_bytes,
      patch: {
        path: resolved.resource_path,
        source_file: resolved.source_file,
        before_sha256,
        after_sha256,
        hunks,
      },
    })
  }
  ReadyToSync(writes~, sourcemap_bytes=sm.encode_bytes(), fallback_sources~)
}

///|
fn replay_typst_patch_bytes(
  current : Bytes,
  patch : @protocol.PdfTypstFilePatch,
  direction : @protocol.PdfTypstRestoreDirection,
) -> Bytes? {
  let (expected_sha, target_sha) = match direction {
    TypstUndo => (patch.after_sha256.to_lower(), patch.before_sha256.to_lower())
    TypstRedo => (patch.before_sha256.to_lower(), patch.after_sha256.to_lower())
  }
  guard pdf_sha256_hex(current) == expected_sha else { return None }
  let ordered = patch.hunks.copy()
  match direction {
    TypstUndo => ordered.sort_by((a, b) => a.after_start.compare(b.after_start))
    TypstRedo =>
      ordered.sort_by((a, b) => a.before_start.compare(b.before_start))
  }
  let buf = Buffer(capacity=current.length() + 64)
  let mut cursor = 0
  for hunk in ordered {
    let (start, from_str, to_str) = match direction {
      TypstUndo => (hunk.after_start, hunk.after, hunk.before)
      TypstRedo => (hunk.before_start, hunk.before, hunk.after)
    }
    let from_bytes = @utf8.encode(from_str)
    let end = start + from_bytes.length()
    guard start >= cursor &&
      end <= current.length() &&
      current[start:end] == from_bytes else {
      return None
    }
    buf.write_bytesview(current[cursor:start])
    buf.write_bytesview(@utf8.encode(to_str))
    cursor = end
  }
  buf.write_bytesview(current[cursor:])
  let rebuilt = buf.to_bytes()
  guard pdf_sha256_hex(rebuilt) == target_sha else { return None }
  Some(rebuilt)
}

///|
async fn restore_workspace_typst_patches(
  workspace : String?,
  restore : @protocol.PdfTypstRestore,
  read : async (String, String) -> WorkspaceFile?,
) -> Array[FileWrite]? {
  guard workspace is Some(root) else { return None }
  let planned = []
  for patch in restore.patches {
    guard patch.path.has_suffix(".typ") &&
      read(root, patch.path) is Some(before) &&
      replay_typst_patch_bytes(before.bytes, patch, restore.direction)
      is Some(after_bytes) else {
      return None
    }
    planned.push(FileWrite::{ before, after_bytes, patch, })
  }
  Some(planned)
}
