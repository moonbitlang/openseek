///|
/// The fence language for referencing an existing file.
pub const FenceLanguage : String = "openseek-file"

///|
/// Explicitly render the referenced HTML/SVG as an interactive answer.
pub const ArtifactFenceLanguage : String = "openseek-file artifact"

///|
/// A coarse presentation category derived from the referenced item's final
/// extension. The category is a rendering hint; opening still goes through
/// the host's ordinary path resolver.
#derive(Eq, Debug)
pub enum FileKind {
  Spreadsheet
  Document
  Presentation
  Image
  Pdf
  Archive
  Code
  Text
  Generic
}

///|
/// A relative file path and its presentation hint extracted from a fenced
/// block. Path resolution and file reads belong to the owning host.
#derive(Eq, Debug)
pub struct WorkspaceFileRef {
  path : String
  name : String
  extension : String?
  kind : FileKind
  artifact : Bool
}

///|
/// A Markdown source split into ordinary text and recognized workspace-file
/// fences. Invalid or unfinished fences remain ordinary text so a renderer
/// never loses model output while it is streaming.
#derive(Eq, Debug)
pub enum MarkdownPart {
  Text(String)
  File(WorkspaceFileRef)
  Excerpt(FileExcerptRef)
}

///|
/// Return the 16x16 filled SVG path used for a file-kind icon. The renderers
/// own the SVG element so the pure package stays independent of Rabbita while
/// both desktop and exported views share the same geometry.
pub fn file_icon_path(kind : FileKind) -> String {
  match kind {
    Spreadsheet =>
      "M1 1H15V2H1V1ZM1 14H15V15H1V14ZM1 1H2V15H1V1ZM14 1H15V15H14V1ZM5 1H6V15H5V1ZM10 1H11V15H10V1ZM1 5H15V6H1V5ZM1 10H15V11H1V10Z"
    Document | Pdf | Text | Generic =>
      "M5 1C3.89543 1 3 1.89543 3 3V13C3 14.1046 3.89543 15 5 15H11C12.1046 15 13 14.1046 13 13V5.41421C13 5.01639 12.842 4.63486 12.5607 4.35355L9.64645 1.43934C9.36514 1.15804 8.98379 1 8.58579 1H5ZM4 3C4 2.44772 4.44772 2 5 2H8V4.5C8 5.32843 8.67157 6 9.5 6H12V13C12 13.5523 11.5523 14 11 14H5C4.44772 14 4 13.5523 4 13V3ZM11.7929 5H9.5C9.22386 5 9 4.77614 9 4.5V2.20711L11.7929 5Z"
    Presentation =>
      "M1 1H15V2H1V1ZM1 9H15V10H1V9ZM1 1H2V10H1V1ZM14 1H15V10H14V1ZM7 10H9V13H7V10ZM4 13H12V15H4V13Z"
    Image =>
      "M6 1C4.89543 1 4 1.89543 4 3V6H5V3C5 2.44772 5.44772 2 6 2H9V4.5C9 5.32843 9.67157 6 10.5 6H13V13C13 13.5523 12.5523 14 12 14H10.9646C10.9141 14.3531 10.8109 14.6891 10.6632 15H12C13.1046 15 14 14.1046 14 13V5.41421C14 5.01639 13.842 4.63486 13.5607 4.35355L10.6464 1.43934C10.3651 1.15804 9.98361 1 9.58579 1H6ZM12.7929 5H10.5C10.2239 5 10 4.77614 10 4.5V2.20711L12.7929 5ZM1 9.5C1 8.11929 2.11929 7 3.5 7H7.5C8.88071 7 10 8.11929 10 9.5V13.5C10 14.0095 9.84756 14.4835 9.5858 14.8787L6.56066 11.8536C5.97487 11.2678 5.02513 11.2678 4.43934 11.8536L1.4142 14.8787C1.15244 14.4835 1 14.0095 1 13.5V9.5ZM8 9.75C8 9.33579 7.66421 9 7.25 9C6.83579 9 6.5 9.33579 6.5 9.75C6.5 10.1642 6.83579 10.5 7.25 10.5C7.66421 10.5 8 10.1642 8 9.75ZM2.12131 15.5858C2.51652 15.8476 2.99046 16 3.5 16H7.5C8.00954 16 8.48348 15.8476 8.87869 15.5858L5.85355 12.5607C5.65829 12.3654 5.34171 12.3654 5.14645 12.5607L2.12131 15.5858Z"
    Archive =>
      "M6.5 8C6.22386 8 6 8.22386 6 8.5C6 8.77614 6.22386 9 6.5 9H9.5C9.77614 9 10 8.77614 10 8.5C10 8.22386 9.77614 8 9.5 8H6.5ZM1 3.5C1 2.67157 1.67157 2 2.5 2H13.5C14.3284 2 15 2.67157 15 3.5V4.5C15 5.15311 14.5826 5.70873 14 5.91465V11.5C14 12.8807 12.8807 14 11.5 14H4.5C3.11929 14 2 12.8807 2 11.5V5.91465C1.4174 5.70873 1 5.15311 1 4.5V3.5ZM2.5 3C2.22386 3 2 3.22386 2 3.5V4.5C2 4.77614 2.22386 5 2.5 5H13.5C13.7761 5 14 4.77614 14 4.5V3.5C14 3.22386 13.7761 3 13.5 3H2.5ZM3 6V11.5C3 12.3284 3.67157 13 4.5 13H11.5C12.3284 13 13 12.3284 13 11.5V6H3Z"
    Code =>
      "M5 4L1 8L5 12L6.41421 10.5858L3.82843 8L6.41421 5.41421L5 4ZM11 4L9.58579 5.41421L12.1716 8L9.58579 10.5858L11 12L15 8L11 4ZM8.5 2L7.5 2L7.5 14L8.5 14L8.5 2Z"
  }
}

///|
/// Maximum UTF-8 byte length for a flat session artifact filename (`artifact/<name>`).
pub const MaxFlatArtifactNameBytes : Int32 = 128

///|
const MaxLegacyArtifactDepth : Int32 = 8

///|
const MaxLegacySegmentBytes : Int32 = 255

///|
/// Decode one already-parsed fenced code block.
///
/// `closed` must be true for a renderer to replace the source with a card.
/// The path grammar intentionally accepts only one non-empty line and rejects
/// absolute paths and parent traversal, keeping exported references portable
/// and preventing a model response from naming an arbitrary local file.
pub fn parse(
  language : String,
  source : String,
  closed~ : Bool,
) -> WorkspaceFileRef? {
  let info = language.trim()
  let artifact = info == ArtifactFenceLanguage
  guard closed && (info == FenceLanguage || artifact) else { return None }
  let path = source.trim().to_owned()
  guard !path.is_empty() && !path.contains("\n") && !path.contains("\r") else {
    return None
  }
  guard !path.contains_char('\u{0}') && !path.contains_char('\t') else {
    return None
  }
  guard !is_absolute_or_uri(path) && !path.contains("://") else { return None }
  let normalized = path.replace_all(old="\\", new="/")
  guard !normalized.has_suffix("/") else { return None }
  guard normalize_segments(normalized) is Some(segments) else { return None }
  let name = segments[segments.length() - 1]
  let extension = extension_of(name)
  let kind = file_kind(name)
  Some({ path, name, extension, kind, artifact, })
}

///|
/// Return the canonical POSIX relative path with `\` converted to `/` and
/// redundant empty or `.` segments removed.
pub fn WorkspaceFileRef::normalized_path(self : WorkspaceFileRef) -> String {
  let replaced = self.path.replace_all(old="\\", new="/")
  match normalize_segments(replaced) {
    Some(segments) => segments.join("/")
    None => replaced
  }
}

///|
/// Storage location of a session-scoped artifact reference.
#derive(Eq, Debug)
pub(all) enum ArtifactLocation {
  /// New canonical flat session artifact (`artifact/<name>`).
  SessionArtifact(String)
  /// Legacy compatibility path inside session scratch (`scratch/artifact/<rel>`).
  LegacyScratchArtifact(String)
}

///|
/// Three-way classification of an exported or referenced artifact path:
/// - `SessionArtifact(loc)`: valid portable session artifact (archived & restored)
/// - `InvalidSessionArtifact`: malformed path or invalid session artifact path
///   (skipped on export, rejected on import, never falls back to workspace)
/// - `WorkspacePath`: valid workspace-relative path (including nested
///   `artifact/sub/...` and safe dotfiles like `artifact/.hidden.html`)
#derive(Eq, Debug)
pub(all) enum ExportArtifactClass {
  SessionArtifact(ArtifactLocation)
  InvalidSessionArtifact
  WorkspacePath
}

///|
fn utf8_byte_length(value : String) -> Int32 {
  let mut bytes = 0
  for ch in value {
    let code = ch.to_int()
    if code < 0x80 {
      bytes += 1
    } else if code < 0x800 {
      bytes += 2
    } else if code < 0x10000 {
      bytes += 3
    } else {
      bytes += 4
    }
  }
  bytes
}

///|
/// Return whether `segment` contains control characters (`< 0x20` or `0x7f`),
/// path separators or Windows-illegal filename characters, or ends with `.` or `' '`.
pub fn has_unsafe_filename_chars(segment : String) -> Bool {
  if segment.has_suffix(".") || segment.has_suffix(" ") {
    return true
  }
  for ch in segment {
    let code = ch.to_int()
    if code < 0x20 ||
      code == 0x7f ||
      ch is ('/' | '\\' | ':' | '<' | '>' | '"' | '|' | '?' | '*' | '\u{0}') {
      return true
    }
  }
  false
}

///|
/// Return whether `segment`'s stem (before the first `.`, with trailing spaces
/// stripped) matches a Windows reserved device name (case-insensitively).
pub fn is_windows_reserved_name(segment : String) -> Bool {
  let raw_stem = match segment.find(".") {
    Some(index) => segment.exact_view(end=index).to_owned()
    None => segment
  }
  let mut end = raw_stem.length()
  while end > 0 && raw_stem[end - 1] == ' ' {
    end -= 1
  }
  let stem = raw_stem.exact_view(end~).to_owned()
  let upper = StringBuilder()
  for ch in stem {
    if ch >= 'a' && ch <= 'z' {
      upper.write_char((ch.to_int() - 32).unsafe_to_char())
    } else {
      upper.write_char(ch)
    }
  }
  upper.to_string()
  is ("CON"
  | "PRN"
  | "AUX"
  | "NUL"
  | "CONIN$"
  | "CONOUT$"
  | "COM1"
  | "COM2"
  | "COM3"
  | "COM4"
  | "COM5"
  | "COM6"
  | "COM7"
  | "COM8"
  | "COM9"
  | "COM¹"
  | "COM²"
  | "COM³"
  | "LPT1"
  | "LPT2"
  | "LPT3"
  | "LPT4"
  | "LPT5"
  | "LPT6"
  | "LPT7"
  | "LPT8"
  | "LPT9"
  | "LPT¹"
  | "LPT²"
  | "LPT³")
}

///|
/// Return whether `name` is a valid flat session artifact filename under
/// `artifact/<name>` (1..=128 UTF-8 bytes, no leading/trailing whitespace, no
/// leading `.`, no unsafe filename characters, and not a Windows reserved name).
pub fn is_valid_flat_artifact_name(name : String) -> Bool {
  guard !name.is_empty() &&
    name.trim().length() == name.length() &&
    !name.has_prefix(".") &&
    !has_unsafe_filename_chars(name) &&
    utf8_byte_length(name) <= MaxFlatArtifactNameBytes &&
    !is_windows_reserved_name(name) else {
    return false
  }
  true
}

///|
/// Canonicalize a portable relative path: rejects empty strings, NUL, tabs,
/// newlines, URI schemes, absolute or Windows drive paths, trailing slashes,
/// and `..`; converts `\` to `/` and folds redundant empty and `.` segments.
pub fn normalize_relative_path(raw : String) -> String? {
  guard !raw.is_empty() &&
    !raw.contains_char('\u{0}') &&
    !raw.contains_char('\t') &&
    !raw.contains_char('\n') &&
    !raw.contains_char('\r') &&
    !raw.contains("://") &&
    !is_absolute_or_uri(raw) else {
    return None
  }
  let replaced = raw.replace_all(old="\\", new="/")
  guard !replaced.has_suffix("/") else { return None }
  normalize_segments(replaced).map(segments => segments.join("/"))
}

///|
fn is_valid_legacy_segment(segment : String) -> Bool {
  !segment.is_empty() &&
  !segment.has_prefix(".") &&
  utf8_byte_length(segment) <= MaxLegacySegmentBytes &&
  !has_unsafe_filename_chars(segment) &&
  !is_windows_reserved_name(segment) &&
  !(segment is ("_build" | "target" | "node_modules"))
}

///|
/// Classify a raw artifact or workspace reference path into a valid session
/// artifact, an invalid/unsafe path, or a safe workspace-relative path.
pub fn classify_export_artifact_path(raw : String) -> ExportArtifactClass {
  guard normalize_relative_path(raw) is Some(canonical) else {
    return InvalidSessionArtifact
  }
  if canonical.strip_prefix("artifact/") is Some(rest) {
    let name = rest.to_owned()
    if name.contains("/") {
      return WorkspacePath
    }
    if name.has_prefix(".") {
      if has_unsafe_filename_chars(name) || is_windows_reserved_name(name) {
        return InvalidSessionArtifact
      }
      return WorkspacePath
    }
    if is_valid_flat_artifact_name(name) {
      return SessionArtifact(SessionArtifact(name))
    }
    return InvalidSessionArtifact
  }
  if canonical.strip_prefix("scratch/artifact/") is Some(rest) {
    let rel = rest.to_owned()
    if rel.is_empty() {
      return InvalidSessionArtifact
    }
    let rel_parts = rel.split("/").collect()
    if rel_parts.is_empty() || rel_parts.length() > MaxLegacyArtifactDepth + 1 {
      return InvalidSessionArtifact
    }
    for part in rel_parts {
      if !is_valid_legacy_segment(part.to_owned()) {
        return InvalidSessionArtifact
      }
    }
    return SessionArtifact(LegacyScratchArtifact(rel))
  }
  WorkspacePath
}

///|
/// Format a session artifact's relative path for user-facing labels and
/// follow-up references: flat valid names use the canonical `artifact/<name>`
/// form while legacy nested names retain `scratch/artifact/<rel>`.
pub fn artifact_display_path(relative : String) -> String {
  if is_valid_flat_artifact_name(relative) {
    "artifact/\{relative}"
  } else {
    "scratch/artifact/\{relative}"
  }
}

///|
/// Decode whether this reference targets a session-scoped artifact and whether
/// it uses the canonical `artifact/<name>` namespace or the legacy
/// `scratch/artifact/<rel>` prefix.
pub fn WorkspaceFileRef::artifact_location(
  self : WorkspaceFileRef,
) -> ArtifactLocation? {
  match classify_export_artifact_path(self.normalized_path()) {
    SessionArtifact(location) => Some(location)
    InvalidSessionArtifact | WorkspacePath => None
  }
}

///|
/// Decode the session-relative path for either a canonical `artifact/<name>`
/// reference or a legacy `scratch/artifact/<rel>` reference.
/// The presentation flag is independent of this storage location.
pub fn WorkspaceFileRef::artifact_path(self : WorkspaceFileRef) -> String? {
  match self.artifact_location() {
    Some(SessionArtifact(name)) => Some(name)
    Some(LegacyScratchArtifact(relative)) => Some(relative)
    None => None
  }
}

///|
/// Split assistant text while retaining every non-file line verbatim. This is
/// deliberately a small fence scanner for the export viewer: the desktop
/// renderer already has the full cmark AST, while the viewer only needs to
/// project this one additional block type without changing its existing plain
/// text presentation for other Markdown.
pub fn markdown_parts(source : String) -> Array[MarkdownPart] {
  let lines = source.split("\n").map(line => line.to_owned()).collect()
  let parts : Array[MarkdownPart] = []
  let mut pending : Array[String] = []
  let mut index = 0
  while index < lines.length() {
    if opening_fence(lines[index]) is Some((fence_char, fence_length, info)) {
      // Consume the whole block, including ordinary Markdown examples, so
      // file fences inside a code sample never become export references.
      let end = closing_fence(lines, index + 1, fence_char, fence_length).unwrap_or(
        lines.length(),
      )
      if end < lines.length() &&
        (info == FenceLanguage || info == ArtifactFenceLanguage) &&
        parse(info, lines[index + 1:end].join("\n"), closed=true)
        is Some(reference) {
        flush_text(parts, pending)
        pending = []
        parts.push(File(reference))
      } else if end < lines.length() &&
        info == ViewFenceLanguage &&
        parse_view(info, lines[index + 1:end].join("\n"), closed=true)
        is Some(excerpt) {
        flush_text(parts, pending)
        pending = []
        parts.push(Excerpt(excerpt))
      } else {
        for line in lines[index:end + 1] {
          pending.push(line)
        }
      }
      index = end + 1
      continue
    }
    pending.push(lines[index])
    index += 1
  }
  flush_text(parts, pending)
  parts
}

///|
fn flush_text(parts : Array[MarkdownPart], pending : Array[String]) -> Unit {
  guard !pending.is_empty() else { return }
  let text = pending.join("\n")
  guard !text.is_empty() else { return }
  parts.push(Text(text))
}

///|
/// Return the opening fence character (` or ~), its count, and the info string.
fn opening_fence(line : String) -> (UInt16, Int32, String)? {
  let candidate = line.trim_start()
  guard candidate.length() >= 3 else { return None }
  let fence_char = candidate[0]
  guard fence_char == '`' || fence_char == '~' else { return None }
  let mut count = 0
  while count < candidate.length() && candidate[count] == fence_char {
    count += 1
  }
  guard count >= 3 else { return None }
  let info = candidate[count:].trim()
  guard fence_char != '`' || !info.contains("`") else { return None }
  Some((fence_char, count, info.to_owned()))
}

///|
fn closing_fence(
  lines : Array[String],
  start : Int32,
  fence_char : UInt16,
  minimum : Int32,
) -> Int32? {
  for index in start..<lines.length() {
    let candidate = lines[index].trim()
    if candidate.length() >= minimum && candidate[0] == fence_char {
      let mut count = 0
      while count < candidate.length() && candidate[count] == fence_char {
        count += 1
      }
      if count >= minimum && candidate[count:].is_blank() {
        return Some(index)
      }
    }
  }
  None
}

///|
fn is_ascii_alpha(unit : UInt16) -> Bool {
  (unit >= 'a' && unit <= 'z') || (unit >= 'A' && unit <= 'Z')
}

///|
fn normalize_segments(normalized : String) -> Array[String]? {
  let segments : Array[String] = []
  for part in normalized.split("/") {
    let segment = part.to_owned()
    if segment == ".." {
      return None
    }
    if segment.is_empty() || segment == "." {
      continue
    }
    segments.push(segment)
  }
  guard !segments.is_empty() else { return None }
  Some(segments)
}

///|
fn is_absolute_or_uri(path : String) -> Bool {
  path.has_prefix("/") ||
  path.has_prefix("\\") ||
  path == "~" ||
  path.has_prefix("~/") ||
  path.has_prefix("~\\") ||
  has_ascii_prefix_ignore_case(path, "file:") ||
  (path.length() >= 2 && is_ascii_alpha(path[0]) && path[1] == ':')
}

///|
fn extension_of(name : String) -> String? {
  match name.rev_split_once(".") {
    Some((stem, extension)) if !stem.is_empty() && !extension.is_empty() =>
      Some(extension.to_lower().to_owned())
    _ => None
  }
}

///|
/// Return the icon category for a workspace entry name. This is a rendering
/// hint shared by the transcript cards, exported viewer, and file tree; it
/// never checks whether the named entry exists.
pub fn file_kind(name : String) -> FileKind {
  guard extension_of(name) is Some(extension) else { return Generic }
  match extension {
    "xls" | "xlsx" | "csv" | "tsv" | "ods" => Spreadsheet
    "doc" | "docx" | "odt" | "rtf" => Document
    "ppt" | "pptx" | "odp" => Presentation
    "png" | "jpg" | "jpeg" | "gif" | "webp" | "svg" => Image
    "pdf" => Pdf
    "zip" | "tar" | "gz" | "tgz" | "bz2" | "7z" | "rar" => Archive
    "mbt"
    | "mbti"
    | "mbtx"
    | "js"
    | "ts"
    | "jsx"
    | "tsx"
    | "py"
    | "rs"
    | "go"
    | "java"
    | "kt"
    | "rb"
    | "php"
    | "swift"
    | "cs"
    | "lua"
    | "sh"
    | "css"
    | "scss"
    | "html"
    | "htm"
    | "sql"
    | "xml" => Code
    "txt"
    | "md"
    | "markdown"
    | "json"
    | "yaml"
    | "yml"
    | "toml"
    | "ini"
    | "cfg"
    | "conf"
    | "log" => Text
    _ => Generic
  }
}

///|
test "workspace file references accept portable relative paths" {
  let reference = parse(FenceLanguage, "reports\\matrix.xlsx", closed=true).unwrap()
  assert_eq(reference.path, "reports\\matrix.xlsx")
  assert_eq(reference.name, "matrix.xlsx")
  assert_eq(reference.extension, Some("xlsx"))
  assert_eq(reference.kind, Spreadsheet)
  assert_false(reference.artifact)
}

///|
test "file presentation is explicit and independent of its path" {
  let path = "scratch/artifact/charts/revenue.html"
  let card = parse(FenceLanguage, path, closed=true).unwrap()
  let inline = parse(ArtifactFenceLanguage, path, closed=true).unwrap()
  assert_false(card.artifact)
  assert_true(inline.artifact)
  assert_eq(card.path, inline.path)
  assert_eq(inline.artifact_path(), Some("charts/revenue.html"))
  assert_true(
    parse(ArtifactFenceLanguage, "reports/page.html", closed=true).unwrap().artifact,
  )
  assert_true(parse(ArtifactFenceLanguage, path, closed=false) is None)
  let parts = markdown_parts(
    "```openseek-file artifact\nscratch/artifact/page.html\n```",
  )
  assert_true(
    parts is [File({ artifact: true, path: "scratch/artifact/page.html", .. })],
  )
  let canonical = parse(
    ArtifactFenceLanguage,
    "artifact/dashboard-v1.html",
    closed=true,
  ).unwrap()
  assert_eq(
    canonical.artifact_location(),
    Some(SessionArtifact("dashboard-v1.html")),
  )
  assert_eq(canonical.artifact_path(), Some("dashboard-v1.html"))
  let deck = parse(FenceLanguage, "artifact/deck-v1.pptx", closed=true).unwrap()
  assert_false(deck.artifact)
  assert_eq(deck.artifact_location(), Some(SessionArtifact("deck-v1.pptx")))
  assert_eq(deck.artifact_path(), Some("deck-v1.pptx"))
  // Nested paths under `artifact/` or hidden names are NOT session artifacts.
  let nested = parse(FenceLanguage, "artifact/sub/page.html", closed=true).unwrap()
  assert_eq(nested.artifact_location(), None)
  assert_eq(nested.artifact_path(), None)
  let hidden = parse(FenceLanguage, "artifact/.hidden.html", closed=true).unwrap()
  assert_eq(hidden.artifact_location(), None)
  // Legacy scratch/artifact/ stays recognized as LegacyScratchArtifact.
  assert_eq(
    inline.artifact_location(),
    Some(LegacyScratchArtifact("charts/revenue.html")),
  )
}

///|
test "file kinds provide icon paths" {
  let paths = [
    file_icon_path(Spreadsheet),
    file_icon_path(Document),
    file_icon_path(Presentation),
    file_icon_path(Image),
    file_icon_path(Pdf),
    file_icon_path(Archive),
    file_icon_path(Code),
    file_icon_path(Text),
    file_icon_path(Generic),
  ]
  for path in paths {
    assert_true(!path.is_empty())
  }
  assert_true(file_icon_path(Spreadsheet) != file_icon_path(Document))
  assert_true(file_icon_path(Presentation) != file_icon_path(Image))
}

///|
test "file kinds are shared by compact file views" {
  assert_eq(file_kind("matrix.xlsx"), Spreadsheet)
  assert_eq(file_kind("notes.md"), Text)
  assert_eq(file_kind("src/main.mbt"), Code)
  assert_eq(file_kind("README"), Generic)
}

///|
test "workspace file references reject unsafe and incomplete paths" {
  for
    path in [
      "", "../secret.txt", "reports/../../secret.txt", "/tmp/secret.txt", "C:\\secret.txt",
      "file:///tmp/secret.txt", "reports/", "reports/a.txt\nother.txt",
    ] {
    assert_true(parse(FenceLanguage, path, closed=true) is None)
  }
  assert_true(parse(FenceLanguage, "reports/a.txt", closed=false) is None)
  assert_true(parse("text", "reports/a.txt", closed=true) is None)
}

///|
test "markdown parts replace only closed valid file fences" {
  let parts = markdown_parts(
    "intro\n\n```openseek-file\nreports/matrix.xlsx\n```\n\noutro",
  )
  assert_eq(parts.length(), 3)
  assert_true(parts[0] is Text(text) && text.has_prefix("intro"))
  assert_true(parts[1] is File(reference) && reference.name == "matrix.xlsx")
  assert_true(parts[2] is Text(text) && text.has_suffix("outro"))
  let example = "~~~~markdown\n```openseek-file artifact\nartifact/private.html\n```\n~~~~"
  assert_eq(markdown_parts(example), [Text(example)])
  let nested = "````\n```openseek-file artifact\nartifact/private.html\n```\n````"
  assert_eq(markdown_parts(nested), [Text(nested)])
  let unfinished = markdown_parts("```openseek-file\nreports/a.txt")
  assert_eq(unfinished.length(), 1)
  assert_true(unfinished[0] is Text(text) && text.contains("openseek-file"))
}

///|
test "workspace file references canonicalize dot, slash, backslash, and unicode colon paths" {
  for
    case in [
      ("artifact//a.html", "artifact/a.html", Some("a.html")),
      ("artifact/./a.html", "artifact/a.html", Some("a.html")),
      ("./artifact/a.html", "artifact/a.html", Some("a.html")),
      ("artifact\\a.html", "artifact/a.html", Some("a.html")),
      ("artifact/sub/a.html", "artifact/sub/a.html", None),
      ("scratch/artifact//a.html", "scratch/artifact/a.html", Some("a.html")),
      ("scratch/artifact/./a.html", "scratch/artifact/a.html", Some("a.html")),
      ("./scratch/artifact/a.html", "scratch/artifact/a.html", Some("a.html")),
      (
        "scratch\\artifact\\sub\\a.html",
        "scratch/artifact/sub/a.html",
        Some("sub/a.html"),
      ),
      (
        "./scratch/artifact/./nested//view.html",
        "scratch/artifact/nested/view.html",
        Some("nested/view.html"),
      ),
      ("中:chart.html", "中:chart.html", None),
      ("reports/./sub//中:chart.html", "reports/sub/中:chart.html", None),
    ] {
    let (raw, expected_norm, expected_artifact) = case
    let reference = parse(ArtifactFenceLanguage, raw, closed=true).unwrap()
    assert_eq(reference.path, raw)
    assert_eq(reference.normalized_path(), expected_norm)
    assert_eq(reference.artifact_path(), expected_artifact)
  }
  assert_eq(
    artifact_display_path("dashboard-v1.html"),
    "artifact/dashboard-v1.html",
  )
  assert_eq(artifact_display_path("deck-v1.pptx"), "artifact/deck-v1.pptx")
  assert_eq(
    artifact_display_path("sub/chart.svg"),
    "scratch/artifact/sub/chart.svg",
  )
  assert_eq(
    artifact_display_path(".hidden.html"),
    "scratch/artifact/.hidden.html",
  )
  assert_eq(artifact_display_path("NUL .html"), "scratch/artifact/NUL .html")

  // Bare dotfiles have no extension so they are never treated as HTML/SVG inline artifacts.
  let dotfile = parse(ArtifactFenceLanguage, ".html", closed=true).unwrap()
  assert_eq(dotfile.name, ".html")
  assert_eq(dotfile.extension, None)

  // ASCII drive prefixes and case-insensitive file: URIs remain rejected.
  for
    rejected in [
      "C:\\secret.txt", "c:/secret.txt", "FILE:secret.html", "file:secret.html",
      ".", "./.", "./..", "scratch/artifact/../escape.html",
    ] {
    assert_true(parse(FenceLanguage, rejected, closed=true) is None)
  }

  // Repeated opening fences within a malformed block stay literal.
  let repeated = "```openseek-file artifact\n".repeat(2000) +
    "scratch/artifact/real.html\n```"
  let parts = markdown_parts(repeated)
  assert_true(parts[:] is [Text(_)])

  // Tilde fences match CommonMark; mismatched backtick/tilde fences stay text;
  // repeated unclosed tilde fences remain linear.
  let tilde_parts = markdown_parts(
    "~~~openseek-file artifact\nscratch/artifact/tilde.html\n~~~\n\n" +
    "~~~openseek-file artifact\nscratch/artifact/mismatch.html\n```\n\n" +
    "```openseek-file artifact\nscratch/artifact/mismatch2.html\n~~~\n\n" +
    "~~~~openseek-file artifact\n".repeat(2000) +
    "scratch/artifact/final.svg\n~~~~",
  )
  let tilde_files = tilde_parts
    .iter()
    .filter_map(part => {
      match part {
        File(file) => Some(file.path)
        Text(_) | Excerpt(_) => None
      }
    })
    .collect()
  assert_eq(tilde_files, ["scratch/artifact/tilde.html"])
}

///|
test "SSOT artifact validators and three-way classifier enforce portable rules" {
  // Valid flat names, including names that would be skipped only in legacy trees.
  for
    valid in [
      "dashboard-v1.html",
      "deck.pptx",
      "target",
      "target.html",
      "node_modules",
      "a".repeat(128),
      "中".repeat(42),
    ] {
    assert_true(is_valid_flat_artifact_name(valid))
    assert_eq(
      classify_export_artifact_path("artifact/" + valid),
      SessionArtifact(SessionArtifact(valid)),
    )
  }

  // Invalid flat names: empty, whitespace, dotfiles, unsafe chars, DEL, UTF-8 > 128, Windows devices.
  for
    invalid in [
      "",
      " ",
      " a.html",
      "a.html ",
      ".hidden.html",
      "a.html.",
      "sub/a.html",
      "a\\b.html",
      "a:b.html",
      "a<b.html",
      "a>b.html",
      "a\"b.html",
      "a|b.html",
      "a?b.html",
      "a*b.html",
      "bad\u{7f}.html",
      "bad\u{01}.html",
      "a".repeat(129),
      "中".repeat(43),
      "CON",
      "con.html",
      "NUL .html",
      "CONIN$.txt",
      "CONOUT$.html",
      "COM1.svg",
      "COM¹.html",
      "LPT9.pdf",
      "LPT³.html",
    ] {
    assert_false(is_valid_flat_artifact_name(invalid))
  }

  // Three-way classification distinguishes invalid session artifacts from safe workspace paths.
  assert_eq(
    classify_export_artifact_path("artifact/sub/page.html"),
    WorkspacePath,
  )
  assert_eq(
    classify_export_artifact_path("artifact/.hidden.html"),
    WorkspacePath,
  )
  assert_eq(
    classify_export_artifact_path("artifact/.bad\u{7f}.html"),
    InvalidSessionArtifact,
  )
  assert_eq(
    classify_export_artifact_path("artifact/.bad<>.html"),
    InvalidSessionArtifact,
  )
  assert_eq(
    classify_export_artifact_path("artifact/NUL.html"),
    InvalidSessionArtifact,
  )
  assert_eq(
    classify_export_artifact_path("artifact/NUL .html"),
    InvalidSessionArtifact,
  )
  assert_eq(
    classify_export_artifact_path("artifact/ a.html"),
    InvalidSessionArtifact,
  )
  assert_eq(
    classify_export_artifact_path("artifact/" + "中".repeat(43)),
    InvalidSessionArtifact,
  )
  assert_eq(
    classify_export_artifact_path("artifact/bad\u{7f}.html"),
    InvalidSessionArtifact,
  )
  assert_eq(
    classify_export_artifact_path("../escape.html"),
    InvalidSessionArtifact,
  )
  assert_eq(classify_export_artifact_path("reports/page.html"), WorkspacePath)

  // Legacy scratch/artifact/<rel> rules: 1..=9 segments, no leading `.`, no unsafe/Windows/skipped dirs.
  assert_eq(
    classify_export_artifact_path("scratch/artifact/charts/revenue.html"),
    SessionArtifact(LegacyScratchArtifact("charts/revenue.html")),
  )
  assert_eq(
    classify_export_artifact_path("scratch/artifact/a/b/c/d/e/f/g/h/i.html"),
    SessionArtifact(LegacyScratchArtifact("a/b/c/d/e/f/g/h/i.html")),
  )
  assert_eq(
    classify_export_artifact_path("scratch/artifact/a/b/c/d/e/f/g/h/i/j.html"),
    InvalidSessionArtifact,
  )
  for
    bad_legacy in [
      "scratch/artifact/.chart.html",
      "scratch/artifact/sub/.hidden.html",
      "scratch/artifact/.git/config",
      "scratch/artifact/target/out.html",
      "scratch/artifact/_build/out.html",
      "scratch/artifact/node_modules/a.html",
      "scratch/artifact/bad\u{7f}.html",
      "scratch/artifact/CONIN$.html",
      "scratch/artifact/" + "a".repeat(256),
    ] {
    assert_eq(classify_export_artifact_path(bad_legacy), InvalidSessionArtifact)
  }
}
