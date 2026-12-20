///|
/// Render a bounded, AST-addressed inline partial excerpt of a session artifact
/// or workspace file directly in assistant prose. Distinct from ordinary
/// citations (`[^n]`) and full interactive HTML/SVG embeds (`openseek-file artifact`).
pub const ViewFenceLanguage : String = "openseek-file view"

///|
/// Maximum character length accepted for an excerpt anchor field (`start`/`end`).
const MaxExcerptAnchorChars : Int32 = 240

///|
/// Maximum character length accepted for a `focus` phrase or span expression.
const MaxExcerptFocusChars : Int32 = 320

///|
/// Maximum character length accepted for an optional excerpt `caption`.
const MaxExcerptCaptionChars : Int32 = 160

///|
/// Maximum surrounding context blocks/lines requested in an inline excerpt.
pub const MaxExcerptContext : Int32 = 4

///|
/// Coarse sub-block highlight target inside an inline file excerpt.
/// When the focus phrase or span does not match inside the targeted AST node(s),
/// renderers fall back cleanly to highlighting the whole target node(s).
#derive(Eq, Debug)
pub(all) enum FocusSpec {
  /// Highlight the first occurrence of a single phrase.
  Exact(String)
  /// Highlight from `start` through `end` (inclusive), parsed from `start .. end`.
  Span(start~ : String, end~ : String)
}

///|
/// Structured specification parsed from an `openseek-file view` fenced block.
#derive(Eq, Debug)
pub struct FileExcerptRef {
  file : WorkspaceFileRef
  start : String?
  end : String?
  focus : FocusSpec?
  context : Int32?
  caption : String?
}

///|
fn has_excerpt_control_chars(value : String) -> Bool {
  for ch in value {
    let code = ch.to_int()
    if code < 0x20 || code == 0x7f {
      return true
    }
  }
  false
}

///|
/// Parse a coarse `focus` expression: `start .. end` becomes `Span`, otherwise
/// a single non-empty phrase becomes `Exact`.
pub fn parse_focus_spec(raw : String) -> FocusSpec? {
  let trimmed = raw.trim().to_owned()
  guard !trimmed.is_empty() &&
    trimmed.length() <= MaxExcerptFocusChars &&
    !has_excerpt_control_chars(trimmed) else {
    return None
  }
  match trimmed.split_once(" .. ") {
    Some((left, right)) => {
      let start = left.trim().to_owned()
      let end = right.trim().to_owned()
      if !start.is_empty() && !end.is_empty() {
        Some(Span(start~, end~))
      } else {
        Some(Exact(trimmed))
      }
    }
    None => Some(Exact(trimmed))
  }
}

///|
/// Format a `FocusSpec` back into its canonical text representation.
pub fn FocusSpec::to_text(self : FocusSpec) -> String {
  match self {
    Exact(phrase) => phrase
    Span(start~, end~) => "\{start} .. \{end}"
  }
}

///|
fn parse_non_negative_context(raw : String) -> Int32? {
  let trimmed = raw.trim()
  guard !trimmed.is_empty() && trimmed.length() <= 3 else { return None }
  for ch in trimmed {
    if ch < '0' || ch > '9' {
      return None
    }
  }
  let parsed = @string.parse_int(trimmed, radix=10) catch { _ => return None }
  if parsed < 0 {
    None
  } else if parsed > MaxExcerptContext {
    Some(MaxExcerptContext)
  } else {
    Some(parsed)
  }
}

///|
/// Decode one already-parsed `openseek-file view` fenced code block.
///
/// The block uses flat `key: value` lines with a required relative `path`
/// (validated by the same portable-path rules as `openseek-file`) plus optional
/// `start`, `end`, `focus`, `context`, and `caption` (or `title`) fields.
/// Malformed, incomplete, duplicate-key, or unknown-key blocks return `None`.
pub fn parse_view(
  language : String,
  source : String,
  closed~ : Bool,
) -> FileExcerptRef? {
  guard closed && language.trim() == ViewFenceLanguage else { return None }
  let mut raw_path : String? = None
  let mut start : String? = None
  let mut end : String? = None
  let mut focus : FocusSpec? = None
  let mut context : Int32? = None
  let mut caption : String? = None
  for raw_line in source.split("\n") {
    let line = raw_line.trim_end(chars="\r").trim().to_owned()
    if line.is_empty() {
      continue
    }
    guard line.split_once(":") is Some((raw_key, raw_value)) else {
      return None
    }
    let key = raw_key.trim().to_lower().to_owned()
    let value = raw_value.trim().to_owned()
    guard !value.is_empty() && !has_excerpt_control_chars(value) else {
      return None
    }
    match key {
      "path" => {
        guard raw_path is None else { return None }
        raw_path = Some(value)
      }
      "start" => {
        guard start is None && value.length() <= MaxExcerptAnchorChars else {
          return None
        }
        start = Some(value)
      }
      "end" => {
        guard end is None && value.length() <= MaxExcerptAnchorChars else {
          return None
        }
        end = Some(value)
      }
      "focus" => {
        guard focus is None && parse_focus_spec(value) is Some(parsed) else {
          return None
        }
        focus = Some(parsed)
      }
      "context" => {
        guard context is None && parse_non_negative_context(value) is Some(n) else {
          return None
        }
        context = Some(n)
      }
      "caption" | "title" => {
        guard caption is None && value.length() <= MaxExcerptCaptionChars else {
          return None
        }
        caption = Some(value)
      }
      _ => return None
    }
  }
  guard raw_path is Some(path_value) else { return None }
  if end is Some(_) && start is None {
    return None
  }
  guard parse(FenceLanguage, path_value, closed=true) is Some(file) else {
    return None
  }
  Some({ file, start, end, focus, context, caption, })
}

///|
/// Serialize this excerpt specification to JSON for transport across DOM
/// attributes and transcript state without re-parsing custom fence text.
pub fn FileExcerptRef::to_json(self : FileExcerptRef) -> Json {
  let fields : Map[String, Json] = Map([("path", Json::string(self.file.path))])
  if self.start is Some(value) {
    fields["start"] = Json::string(value)
  }
  if self.end is Some(value) {
    fields["end"] = Json::string(value)
  }
  if self.focus is Some(spec) {
    fields["focus"] = match spec {
      Exact(phrase) => Json::object(Map([("exact", Json::string(phrase))]))
      Span(start~, end~) =>
        Json::object(
          Map([("start", Json::string(start)), ("end", Json::string(end))]),
        )
    }
  }
  if self.context is Some(value) {
    fields["context"] = Json::number(value.to_double())
  }
  if self.caption is Some(value) {
    fields["caption"] = Json::string(value)
  }
  Json::object(fields)
}

///|
/// Deserialize a `FileExcerptRef` previously encoded by `FileExcerptRef::to_json`.
pub fn FileExcerptRef::from_json(json : Json) -> FileExcerptRef? {
  guard json is Object(fields) else { return None }
  guard fields.get("path") is Some(String(path_value)) &&
    parse(FenceLanguage, path_value, closed=true) is Some(file) else {
    return None
  }
  let start = match fields.get("start") {
    None => None
    Some(String(value)) if !value.is_empty() &&
      value.length() <= MaxExcerptAnchorChars &&
      !has_excerpt_control_chars(value) => Some(value)
    _ => return None
  }
  let end = match fields.get("end") {
    None => None
    Some(String(value)) if start is Some(_) &&
      !value.is_empty() &&
      value.length() <= MaxExcerptAnchorChars &&
      !has_excerpt_control_chars(value) => Some(value)
    _ => return None
  }
  let focus = match fields.get("focus") {
    None => None
    Some(Object(obj)) =>
      match (obj.get("exact"), obj.get("start"), obj.get("end")) {
        (Some(String(phrase)), None, None) if !phrase.is_empty() &&
          phrase.length() <= MaxExcerptFocusChars &&
          !has_excerpt_control_chars(phrase) => Some(Exact(phrase))
        (None, Some(String(s)), Some(String(e))) if !s.is_empty() &&
          !e.is_empty() &&
          s.length() + e.length() <= MaxExcerptFocusChars &&
          !has_excerpt_control_chars(s) &&
          !has_excerpt_control_chars(e) => Some(Span(start=s, end=e))
        _ => return None
      }
    _ => return None
  }
  let context = match fields.get("context") {
    None => None
    Some(Number(n, ..)) if !n.is_nan() &&
      !n.is_inf() &&
      n >= 0.0 &&
      n <= MaxExcerptContext.to_double() &&
      n == n.to_int().to_double() => Some(n.to_int())
    _ => return None
  }
  let caption = match fields.get("caption") {
    None => None
    Some(String(value)) if !value.is_empty() &&
      value.length() <= MaxExcerptCaptionChars &&
      !has_excerpt_control_chars(value) => Some(value)
    _ => return None
  }
  Some({ file, start, end, focus, context, caption, })
}

///|
/// Parse a serialized `FileExcerptRef` JSON string.
pub fn parse_view_json(raw : String) -> FileExcerptRef? {
  let json = @json.parse(raw) catch { _ => return None }
  FileExcerptRef::from_json(json)
}

///|
fn parse_positive_int(raw : StringView) -> Int32? {
  guard !raw.is_empty() && raw.length() <= 9 else { return None }
  for ch in raw {
    if ch < '0' || ch > '9' {
      return None
    }
  }
  let value = @string.parse_int(raw, radix=10) catch { _ => return None }
  if value > 0 {
    Some(value)
  } else {
    None
  }
}

///|
fn strip_docx_body_prefix(anchor : String) -> String {
  match anchor.strip_prefix("/docx/body/") {
    Some(rest) => rest.to_owned()
    None => anchor
  }
}

///|
fn parse_bracket_index(raw : StringView, prefix : String) -> Int32? {
  guard raw.strip_prefix(prefix) is Some(rest) &&
    rest.strip_prefix("[") is Some(after_open) &&
    after_open.strip_suffix("]") is Some(digits) else {
    return None
  }
  parse_positive_int(digits)
}

///|
fn parse_line_number_prefix(anchor : String) -> Int32? {
  let trimmed = anchor.trim()
  let first = match trimmed.split_once("-") {
    Some((left, _)) => left.trim()
    None =>
      match trimmed.split_once("..") {
        Some((left, _)) => left.trim()
        None => trimmed
      }
  }
  let digits = match first.strip_prefix("L") {
    Some(rest) => rest
    None =>
      match first.strip_prefix("l") {
        Some(rest) => rest
        None => first
      }
  }
  parse_positive_int(digits)
}

///|
fn parse_slide_number(anchor : String) -> Int32? {
  let trimmed = anchor.trim()
  let head = match trimmed.split_once("/") {
    Some((left, _)) => left.trim()
    None => trimmed
  }
  if parse_bracket_index(head, "slide") is Some(n) {
    return Some(n)
  }
  if parse_bracket_index(head, "s") is Some(n) {
    return Some(n)
  }
  if head.strip_prefix("slide:") is Some(rest) {
    return parse_positive_int(rest.trim())
  }
  if head.strip_prefix("slide=") is Some(rest) {
    return parse_positive_int(rest.trim())
  }
  None
}

///|
fn parse_pdf_page_number(anchor : String) -> Int32? {
  let trimmed = anchor.trim()
  let head = match trimmed.split_once("/") {
    Some((left, _)) => left.trim()
    None => trimmed
  }
  if parse_bracket_index(head, "page") is Some(n) {
    return Some(n)
  }
  if head.strip_prefix("page:") is Some(rest) {
    return parse_positive_int(rest.trim())
  }
  if head.strip_prefix("page=") is Some(rest) {
    return parse_positive_int(rest.trim())
  }
  if head.strip_prefix("p") is Some(rest) && !rest.has_prefix("[") {
    return parse_positive_int(rest)
  }
  None
}

///|
fn is_excel_cell_ref(raw : StringView) -> Bool {
  let mut letters = 0
  let mut idx = 0
  let chars = raw.to_array()
  while idx < chars.length() && chars[idx] >= 'A' && chars[idx] <= 'Z' {
    letters += 1
    idx += 1
  }
  guard letters >= 1 && letters <= 3 && idx < chars.length() else {
    return false
  }
  if chars[idx] == '0' {
    return false
  }
  let mut digits = 0
  while idx < chars.length() && chars[idx] >= '0' && chars[idx] <= '9' {
    digits += 1
    idx += 1
  }
  digits >= 1 && digits <= 7 && idx == chars.length()
}

///|
fn is_excel_range_ref(raw : StringView) -> Bool {
  match raw.split_once(":") {
    Some((left, right)) => is_excel_cell_ref(left) && is_excel_cell_ref(right)
    None => is_excel_cell_ref(raw)
  }
}

///|
fn unquote_excel_sheet(raw : StringView) -> String {
  let trimmed = raw.trim()
  if trimmed.strip_prefix("'") is Some(rest) &&
    rest.strip_suffix("'") is Some(inner) {
    inner.to_owned().replace_all(old="''", new="'")
  } else {
    trimmed.to_owned()
  }
}

///|
fn parse_excel_sheet_range(start : String, end : String?) -> (String, String)? {
  let trimmed = start.trim().to_owned()
  if trimmed.has_prefix("sheet=") && trimmed.contains("&range=") {
    if trimmed.strip_prefix("sheet=") is Some(rest) &&
      rest.split_once("&range=") is Some((sheet, range)) {
      let s = sheet.trim().to_owned()
      let r = range.trim().to_upper().to_owned()
      if !s.is_empty() && is_excel_range_ref(r) {
        return Some((s, r))
      }
    }
    return None
  }
  guard trimmed.rev_split_once("!") is Some((raw_sheet, raw_range)) else {
    return None
  }
  let sheet = unquote_excel_sheet(raw_sheet)
  guard !sheet.is_empty() else { return None }
  let start_range = raw_range.trim().to_upper().to_owned()
  guard is_excel_range_ref(start_range) else { return None }
  let combined = match end {
    Some(raw_end) if !start_range.contains(":") => {
      let end_cell = match raw_end.rev_split_once("!") {
        Some((_, c)) => c.trim().to_upper().to_owned()
        None => raw_end.trim().to_upper().to_owned()
      }
      if is_excel_cell_ref(end_cell) {
        "\{start_range}:\{end_cell}"
      } else {
        start_range
      }
    }
    _ => start_range
  }
  Some((sheet, combined))
}

///|
fn percent_encode_component(value : String) -> String {
  let hex = "0123456789ABCDEF"
  let out = StringBuilder()
  for ch in value {
    let code = ch.to_int()
    if (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') ||
      (ch >= '0' && ch <= '9') ||
      ch is ('-' | '_' | '.' | '~') {
      out.write_char(ch)
    } else if code < 0x80 {
      out.write_char('%')
      out.write_char(
        hex.code_unit_at((code >> 4) & 0xF).to_int().unsafe_to_char(),
      )
      out.write_char(hex.code_unit_at(code & 0xF).to_int().unsafe_to_char())
    } else if code < 0x800 {
      let b0 = 0xC0 | (code >> 6)
      let b1 = 0x80 | (code & 0x3F)
      for b in [b0, b1] {
        out.write_char('%')
        out.write_char(
          hex.code_unit_at((b >> 4) & 0xF).to_int().unsafe_to_char(),
        )
        out.write_char(hex.code_unit_at(b & 0xF).to_int().unsafe_to_char())
      }
    } else if code < 0x10000 {
      let b0 = 0xE0 | (code >> 12)
      let b1 = 0x80 | ((code >> 6) & 0x3F)
      let b2 = 0x80 | (code & 0x3F)
      for b in [b0, b1, b2] {
        out.write_char('%')
        out.write_char(
          hex.code_unit_at((b >> 4) & 0xF).to_int().unsafe_to_char(),
        )
        out.write_char(hex.code_unit_at(b & 0xF).to_int().unsafe_to_char())
      }
    } else {
      let b0 = 0xF0 | (code >> 18)
      let b1 = 0x80 | ((code >> 12) & 0x3F)
      let b2 = 0x80 | ((code >> 6) & 0x3F)
      let b3 = 0x80 | (code & 0x3F)
      for b in [b0, b1, b2, b3] {
        out.write_char('%')
        out.write_char(
          hex.code_unit_at((b >> 4) & 0xF).to_int().unsafe_to_char(),
        )
        out.write_char(hex.code_unit_at(b & 0xF).to_int().unsafe_to_char())
      }
    }
  }
  out.to_string()
}

///|
/// Construct the host/frontend open target string (including line suffix or
/// Office navigation fragment when resolvable) so clicking the excerpt header
/// jumps directly to the excerpted location in the full viewer or editor.
pub fn FileExcerptRef::open_target(self : FileExcerptRef) -> String {
  let base = self.file.path
  guard self.start is Some(start) else { return base }
  let ext = self.file.extension.unwrap_or("")
  match ext {
    "docx" => {
      let stripped = strip_docx_body_prefix(start)
      if parse_bracket_index(stripped, "p") is Some(n) {
        let encoded = percent_encode_component("/docx/body/p[\{n}]")
        "\{base}#paragraph=\{encoded}"
      } else if start.strip_prefix("heading:") is Some(heading) {
        let h = heading.trim().to_owned()
        if h.is_empty() {
          base
        } else {
          "\{base}#heading=\{percent_encode_component(h)}"
        }
      } else {
        base
      }
    }
    "xlsx" =>
      match parse_excel_sheet_range(start, self.end) {
        Some((sheet, range)) =>
          "\{base}#sheet=\{percent_encode_component(sheet)}&range=\{range}"
        None => base
      }
    "pptx" =>
      match parse_slide_number(start) {
        Some(slide) => "\{base}#slide=\{slide}"
        None => base
      }
    "pdf" =>
      match parse_pdf_page_number(start) {
        Some(page) => "\{base}#page=\{page}"
        None => base
      }
    _ =>
      match parse_line_number_prefix(start) {
        Some(line) => "\{base}#L\{line}"
        None => base
      }
  }
}

///|
/// Format a compact human-readable location label for the excerpt card header.
pub fn FileExcerptRef::location_label(self : FileExcerptRef) -> String? {
  guard self.start is Some(raw_start) else { return None }
  let ext = self.file.extension.unwrap_or("")
  let clean_part = (value : String) => {
    let stripped = strip_docx_body_prefix(value)
    if stripped.strip_prefix("heading:") is Some(h) {
      h.trim().to_owned()
    } else if stripped.strip_prefix("h:") is Some(h) {
      h.trim().to_owned()
    } else {
      stripped
    }
  }
  if ext == "xlsx" &&
    parse_excel_sheet_range(raw_start, self.end) is Some((sheet, range)) {
    return Some("\{sheet}!\{range}")
  }
  if ext == "pptx" && parse_slide_number(raw_start) is Some(slide) {
    let shape_part = match raw_start.split_once("/") {
      Some((_, tail)) => Some(tail.trim().to_owned())
      None => None
    }
    let end_part = match self.end {
      Some(raw_end) =>
        match raw_end.split_once("/") {
          Some((_, tail)) => Some(tail.trim().to_owned())
          None => Some(raw_end.trim().to_owned())
        }
      None => None
    }
    return match (shape_part, end_part) {
      (Some(s), Some(e)) => Some("Slide \{slide} · \{s}–\{e}")
      (Some(s), None) => Some("Slide \{slide} · \{s}")
      (None, _) => Some("Slide \{slide}")
    }
  }
  if ext == "pdf" && parse_pdf_page_number(raw_start) is Some(page) {
    let block_part = match raw_start.split_once("/") {
      Some((_, tail)) => Some(tail.trim().to_owned())
      None => None
    }
    let end_part = match self.end {
      Some(raw_end) =>
        match raw_end.split_once("/") {
          Some((_, tail)) => Some(tail.trim().to_owned())
          None => Some(raw_end.trim().to_owned())
        }
      None => None
    }
    return match (block_part, end_part) {
      (Some(b), Some(e)) => Some("p. \{page} · \{b}–\{e}")
      (Some(b), None) => Some("p. \{page} · \{b}")
      (None, _) => Some("p. \{page}")
    }
  }
  let start_label = clean_part(raw_start)
  match self.end {
    Some(raw_end) => Some("\{start_label}–\{clean_part(raw_end)}")
    None => Some(start_label)
  }
}
