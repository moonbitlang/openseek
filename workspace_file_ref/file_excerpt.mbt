///|
/// Fence language that turns a closed fenced block into an inline AST-addressed
/// partial file excerpt (`openseek-file view`).
pub const ViewFenceLanguage : String = "openseek-file view"

///|
/// Maximum surrounding context window (blocks, lines, or rows) on each side.
pub const MaxExcerptContext : Int32 = 4

///|
/// Option B coarse in-block highlight specification: either an exact phrase
/// (`focus: phrase`) or a start/end phrase span (`focus: start .. end`).
#derive(Eq, Debug)
pub(all) enum FocusSpec {
  Exact(String)
  Span(start~ : String, end~ : String)
}

///|
/// Parsed `openseek-file view` fence referencing a bounded partial slice of a
/// workspace file or session artifact (`artifact/<name>`).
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
fn has_control_chars(value : String) -> Bool {
  for ch in value {
    let code = ch.to_int()
    if code < 0x20 || code == 0x7F {
      return true
    }
  }
  false
}

///|
/// Parse an Option B focus expression (`phrase` or `start_phrase .. end_phrase`).
pub fn parse_focus_spec(raw : String) -> FocusSpec? {
  let trimmed = raw.trim().to_owned()
  guard !trimmed.is_empty() && !has_control_chars(trimmed) else { return None }
  match trimmed.split_once(" .. ") {
    Some((left, right)) => {
      let s = left.trim().to_owned()
      let e = right.trim().to_owned()
      if s.is_empty() || e.is_empty() {
        None
      } else {
        Some(Span(start=s, end=e))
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
/// Parse a closed `openseek-file view` fenced block with flat `key: value` lines.
pub fn parse_view(
  info_string : String,
  body : String,
  closed~ : Bool,
) -> FileExcerptRef? {
  guard closed && info_string.trim().to_owned() == ViewFenceLanguage else {
    return None
  }
  let mut path : String? = None
  let mut start : String? = None
  let mut end : String? = None
  let mut focus : FocusSpec? = None
  let mut context : Int32? = None
  let mut caption : String? = None
  for raw_line in body.split("\n") {
    let line = raw_line.trim().to_owned()
    if line.is_empty() {
      continue
    }
    guard line.split_once(":") is Some((raw_key, raw_value)) else {
      return None
    }
    let key = raw_key.trim().to_owned().to_lower()
    let value = raw_value.trim().to_owned()
    guard !value.is_empty() && !has_control_chars(value) else { return None }
    match key {
      "path" => {
        guard path is None else { return None }
        path = Some(value)
      }
      "start" => {
        guard start is None else { return None }
        start = Some(value)
      }
      "end" => {
        guard end is None else { return None }
        end = Some(value)
      }
      "focus" => {
        guard focus is None && parse_focus_spec(value) is Some(spec) else {
          return None
        }
        focus = Some(spec)
      }
      "context" => {
        guard context is None else { return None }
        for ch in value {
          if ch < '0' || ch > '9' {
            return None
          }
        }
        let n = @string.parse_int(value) catch { _ => return None }
        guard n >= 0 else { return None }
        context = Some(
          if n > MaxExcerptContext {
            MaxExcerptContext
          } else {
            n
          },
        )
      }
      "caption" => {
        guard caption is None else { return None }
        caption = Some(value)
      }
      _ => return None
    }
  }
  guard path is Some(raw_path) &&
    parse(FenceLanguage, raw_path, closed=true) is Some(file) else {
    return None
  }
  Some({ file, start, end, focus, context, caption, })
}

///|
/// Deterministic structural key identifying this excerpt card for caching and
/// viewport observation without serializing JSON into DOM attributes.
pub fn FileExcerptRef::cache_key(self : FileExcerptRef) -> String {
  let f = self.focus.map(FocusSpec::to_text).unwrap_or("")
  let c = self.context.map(n => n.to_string()).unwrap_or("")
  "\{self.file.path}\u{0}\{self.start.unwrap_or("")}\u{0}\{self.end.unwrap_or("")}\u{0}\{f}\u{0}\{c}\u{0}\{self.caption.unwrap_or("")}"
}

///|
/// Structured AST / structural anchor parsed from `FileExcerptRef::{start, end}`.
/// Shared across both the live desktop excerpt extractor and static export cards.
#derive(Eq, Debug)
pub(all) enum ExcerptAnchor {
  DocxParagraph(start~ : Int32, end~ : Int32)
  DocxTable(table~ : Int32, row~ : Int32?, col~ : Int32?)
  HeadingAnchor(String)
  SheetRange(
    sheet~ : String?,
    r1~ : Int32,
    c1~ : Int32,
    r2~ : Int32,
    c2~ : Int32,
    range_ref~ : String,
  )
  Slide(slide~ : Int32, shape_start~ : Int32?, shape_end~ : Int32?)
  PdfPage(page~ : Int32, block_start~ : Int32?, block_end~ : Int32?)
  Lines(start~ : Int32, end~ : Int32)
  BlockRange(start~ : Int32, end~ : Int32)
}

///|
fn strip_prefix_ascii_ci(s : StringView, prefix : String) -> StringView? {
  guard s.length() >= prefix.length() else { return None }
  if s[0:prefix.length()].to_owned().to_lower() == prefix {
    Some(s[prefix.length():s.length()])
  } else {
    None
  }
}

///|
fn parse_excerpt_pos_int_strict(raw : StringView) -> Int32? {
  guard !raw.is_empty() else { return None }
  for ch in raw {
    if ch < '0' || ch > '9' {
      return None
    }
  }
  let n = @string.parse_int(raw) catch { _ => return None }
  if n > 0 {
    Some(n)
  } else {
    None
  }
}

///|
fn parse_excerpt_pos_int(raw : StringView) -> Int32? {
  parse_excerpt_pos_int_strict(raw.trim())
}

///|
fn parse_excerpt_idx(raw : StringView, prefix : String) -> Int32? {
  let low = raw.trim().to_owned().to_lower()
  guard low.strip_prefix("\{prefix}[") is Some(rest) &&
    rest.strip_suffix("]") is Some(inner) else {
    return None
  }
  parse_excerpt_pos_int(inner)
}

///|
fn parse_excerpt_line_num(raw : StringView) -> Int32? {
  let t = raw.trim()
  let d = strip_prefix_ascii_ci(t, "l").unwrap_or(t)
  parse_excerpt_pos_int(d)
}

///|
fn parse_excerpt_lines(start : String, end : String?) -> ExcerptAnchor? {
  let s = start.trim()
  let (l1, l2) = match s.split_once("-") {
    Some((a, b)) => {
      guard end is None else { return None }
      match (parse_excerpt_line_num(a), parse_excerpt_line_num(b)) {
        (Some(n1), Some(n2)) if n2 >= n1 => (n1, n2)
        _ => return None
      }
    }
    None =>
      match parse_excerpt_line_num(s) {
        Some(n1) =>
          match end {
            None => (n1, n1)
            Some(e) =>
              match parse_excerpt_line_num(e.clamped_view()) {
                Some(n2) if n2 >= n1 => (n1, n2)
                _ => return None
              }
          }
        None => return None
      }
  }
  Some(Lines(start=l1, end=l2))
}

///|
/// Split optional `Sheet!` or `'Sheet Name'!` prefix. Returns `None` on
/// malformed prefixes (`!A1`, `''!A1`, unquoted `!` / `:` / `'`, or unescaped
/// single quotes inside quoted names).
fn parse_excerpt_sheet_prefix(raw : String) -> (String?, String)? {
  match raw.rev_split_once("!") {
    Some((raw_sheet, r)) => {
      let t = raw_sheet.trim()
      guard !t.is_empty() else { return None }
      if t.has_prefix("'") {
        guard t.length() >= 3 && t.has_suffix("'") else { return None }
        let inner = t[1:t.length() - 1]
        let len = inner.length()
        let mut i = 0
        while i < len {
          if inner.code_unit_at(i) == '\'' {
            guard i + 1 < len && inner.code_unit_at(i + 1) == '\'' else {
              return None
            }
            i += 2
          } else {
            i += 1
          }
        }
        let name = inner.to_owned().replace_all(old="''", new="'")
        guard !name.is_empty() else { return None }
        Some((Some(name), r.trim().to_owned()))
      } else {
        let s = t.to_owned()
        guard !s.contains("!") && !s.contains(":") && !s.contains("'") else {
          return None
        }
        Some((Some(s), r.trim().to_owned()))
      }
    }
    None => Some((None, raw.trim().to_owned()))
  }
}

///|
/// Parse an Excel cell reference (with optional `$` absolute markers) without
/// allowing interior whitespace, returning `(col, row, canonical_ref)`.
fn parse_excerpt_cell_ref(raw : String) -> (Int32, Int32, String)? {
  let s = raw.trim().to_owned().to_upper()
  let len = s.length()
  guard len > 0 else { return None }
  let mut idx = 0
  if s.code_unit_at(idx) == '$' {
    idx += 1
  }
  let col_start = idx
  let mut col = 0
  let mut letters = 0
  while idx < len {
    let ch = s.code_unit_at(idx).to_int()
    if ch >= 'A'.to_int() && ch <= 'Z'.to_int() {
      letters += 1
      guard letters <= 3 else { return None }
      col = col * 26 + (ch - 'A'.to_int() + 1)
      idx += 1
    } else {
      break
    }
  }
  guard letters > 0 && col <= 16384 && idx < len else { return None }
  let col_letters = s[col_start:idx].to_owned()
  if s.code_unit_at(idx) == '$' {
    idx += 1
  }
  guard idx < len else { return None }
  let row_str = s[idx:len]
  guard parse_excerpt_pos_int_strict(row_str) is Some(row) && row <= 1_048_576 else {
    return None
  }
  Some((col, row, "\{col_letters}\{row}"))
}

///|
fn parse_excerpt_sheet(
  start : String,
  end : String?,
  allow_sheet_name~ : Bool,
) -> ExcerptAnchor? {
  guard parse_excerpt_sheet_prefix(start) is Some((sheet, ref_part)) else {
    return None
  }
  guard allow_sheet_name || sheet is None else { return None }
  let (a, b) = match ref_part.split_once(":") {
    Some((l, r)) => {
      guard end is None else { return None }
      (l.trim().to_owned(), r.trim().to_owned())
    }
    None =>
      match end {
        Some(e) => {
          guard parse_excerpt_sheet_prefix(e) is Some((end_sheet, end_ref)) else {
            return None
          }
          guard allow_sheet_name || end_sheet is None else { return None }
          if end_sheet is Some(es) {
            match sheet {
              Some(ss) if ss.to_lower() == es.to_lower() => ()
              _ => return None
            }
          }
          (ref_part, end_ref)
        }
        None => (ref_part, ref_part)
      }
  }
  guard parse_excerpt_cell_ref(a) is Some((c1, r1, u1)) &&
    parse_excerpt_cell_ref(b) is Some((c2, r2, u2)) &&
    r1 <= r2 &&
    c1 <= c2 else {
    return None
  }
  Some(
    SheetRange(
      sheet~,
      r1~,
      c1~,
      r2~,
      c2~,
      range_ref=if u1 == u2 { u1 } else { "\{u1}:\{u2}" },
    ),
  )
}

///|
fn parse_excerpt_slide_num(sp : StringView) -> Int32? {
  let t = sp.trim()
  match parse_excerpt_idx(t, "slide") {
    Some(n) => Some(n)
    None =>
      match strip_prefix_ascii_ci(t, "slide:").bind(parse_excerpt_pos_int) {
        Some(n) => Some(n)
        None => strip_prefix_ascii_ci(t, "slide=").bind(parse_excerpt_pos_int)
      }
  }
}

///|
fn parse_excerpt_pdf_page_num(pp : StringView) -> Int32? {
  let t = pp.trim()
  match parse_excerpt_idx(t, "page") {
    Some(n) => Some(n)
    None =>
      match strip_prefix_ascii_ci(t, "page:").bind(parse_excerpt_pos_int) {
        Some(n) => Some(n)
        None =>
          match strip_prefix_ascii_ci(t, "page=").bind(parse_excerpt_pos_int) {
            Some(n) => Some(n)
            None =>
              match strip_prefix_ascii_ci(t, "p") {
                Some(r) if !r.has_prefix("[") => parse_excerpt_pos_int(r)
                _ => None
              }
          }
      }
  }
}

///|
/// Parse the structured excerpt anchor (`start` / `end`) for this file ref.
pub fn FileExcerptRef::parse_anchor(self : FileExcerptRef) -> ExcerptAnchor? {
  guard self.start is Some(raw) else { return None }
  let ext = self.file.extension.unwrap_or("").to_lower()
  if ext is ("png" | "jpg" | "jpeg" | "webp" | "gif") {
    return None
  }
  if ext == "docx" {
    let clean = (s : String) => {
      let t = s.trim()
      strip_prefix_ascii_ci(t, "/docx/body/").unwrap_or(t)
    }
    let s = clean(raw)
    if strip_prefix_ascii_ci(s, "heading:") is Some(h) && !h.trim().is_empty() {
      guard self.end is None else { return None }
      return Some(HeadingAnchor(h.trim().to_owned()))
    }
    if parse_excerpt_idx(s, "p") is Some(p1) {
      let p2 = match self.end {
        None => p1
        Some(e) =>
          match parse_excerpt_idx(clean(e), "p") {
            Some(n) if n >= p1 => n
            _ => return None
          }
      }
      return Some(DocxParagraph(start=p1, end=p2))
    }
    if parse_excerpt_idx(s, "b") is Some(b1) {
      let b2 = match self.end {
        None => b1
        Some(e) =>
          match parse_excerpt_idx(clean(e), "b") {
            Some(n) if n >= b1 => n
            _ => return None
          }
      }
      return Some(BlockRange(start=b1, end=b2))
    }
    guard self.end is None else { return None }
    let segs = s.split("/").map(v => v.trim().to_owned()).collect()
    guard !segs.is_empty() &&
      segs.length() <= 3 &&
      parse_excerpt_idx(segs[0], "t") is Some(table) else {
      return None
    }
    let row = if segs.length() >= 2 {
      guard parse_excerpt_idx(segs[1], "r") is Some(r) else { return None }
      Some(r)
    } else {
      None
    }
    let col = if segs.length() == 3 {
      guard parse_excerpt_idx(segs[2], "c") is Some(c) else { return None }
      Some(c)
    } else {
      None
    }
    return Some(DocxTable(table~, row~, col~))
  }
  if ext == "xlsx" {
    return parse_excerpt_sheet(raw, self.end, allow_sheet_name=true)
  }
  if ext is ("csv" | "tsv") {
    return match parse_excerpt_lines(raw, self.end) {
      Some(_) as lines => lines
      None => parse_excerpt_sheet(raw, self.end, allow_sheet_name=false)
    }
  }
  if ext == "pptx" {
    let (sp, sh) = match raw.split_once("/") {
      Some((a, b)) => (a.trim(), Some(b.trim()))
      None => (raw.trim(), None)
    }
    guard parse_excerpt_slide_num(sp) is Some(n) else { return None }
    let parse_shape = (t : StringView) => {
      match parse_excerpt_idx(t, "shape") {
        Some(k) => Some(k)
        None => parse_excerpt_idx(t, "s")
      }
    }
    let shape_start = match sh {
      None => None
      Some(s) =>
        match parse_shape(s) {
          Some(k) => Some(k)
          None => return None
        }
    }
    let shape_end = match self.end {
      None => None
      Some(e) => {
        let tail = match e.trim().split_once("/") {
          Some((ep, es)) => {
            guard parse_excerpt_slide_num(ep.trim()) == Some(n) else {
              return None
            }
            es.trim()
          }
          None => e.trim()
        }
        guard shape_start is Some(s) && parse_shape(tail) is Some(k) && k >= s else {
          return None
        }
        Some(k)
      }
    }
    return Some(Slide(slide=n, shape_start~, shape_end~))
  }
  if ext == "pdf" {
    let (pp, bp) = match raw.split_once("/") {
      Some((a, b)) => (a.trim(), Some(b.trim()))
      None => (raw.trim(), None)
    }
    guard parse_excerpt_pdf_page_num(pp) is Some(n) else { return None }
    let parse_block = (t : StringView) => {
      match parse_excerpt_idx(t, "b") {
        Some(k) => Some(k)
        None =>
          match parse_excerpt_idx(t, "block") {
            Some(k) => Some(k)
            None => parse_excerpt_idx(t, "p")
          }
      }
    }
    let block_start = match bp {
      None => None
      Some(b) =>
        match parse_block(b) {
          Some(k) => Some(k)
          None => return None
        }
    }
    let block_end = match self.end {
      None => None
      Some(e) => {
        let tail = match e.trim().split_once("/") {
          Some((ep, eb)) => {
            guard parse_excerpt_pdf_page_num(ep.trim()) == Some(n) else {
              return None
            }
            eb.trim()
          }
          None => e.trim()
        }
        guard block_start is Some(s) && parse_block(tail) is Some(k) && k >= s else {
          return None
        }
        Some(k)
      }
    }
    return Some(PdfPage(page=n, block_start~, block_end~))
  }
  if ext is ("md" | "markdown" | "mdx") {
    let t = raw.trim()
    if strip_prefix_ascii_ci(t, "heading:") is Some(h) && !h.trim().is_empty() {
      guard self.end is None else { return None }
      return Some(HeadingAnchor(h.trim().to_owned()))
    }
    let b_idx = match parse_excerpt_idx(t, "p") {
      Some(k) => Some(k)
      None => parse_excerpt_idx(t, "b")
    }
    match b_idx {
      Some(b1) => {
        let b2 = match self.end {
          None => b1
          Some(e) => {
            let e_idx = match parse_excerpt_idx(e, "p") {
              Some(k) => Some(k)
              None => parse_excerpt_idx(e, "b")
            }
            match e_idx {
              Some(n) if n >= b1 => n
              _ => return None
            }
          }
        }
        return Some(BlockRange(start=b1, end=b2))
      }
      None => return parse_excerpt_lines(raw, self.end)
    }
  }
  parse_excerpt_lines(raw, self.end)
}

///|
/// Concise human-readable location label for static/export cards (no raw AST
/// paths like `/docx/body/p[2]` or raw spreadsheet `!` syntax).
pub fn FileExcerptRef::location_summary(self : FileExcerptRef) -> String? {
  match self.parse_anchor() {
    Some(HeadingAnchor(title)) => Some(title)
    Some(SheetRange(sheet=Some(s), range_ref~, ..)) => Some("\{s} \{range_ref}")
    Some(SheetRange(sheet=None, range_ref~, ..)) => Some(range_ref)
    Some(Slide(slide~, ..)) => Some("Slide \{slide}")
    Some(PdfPage(page~, ..)) => Some("Page \{page}")
    Some(Lines(start~, end~)) =>
      Some(if end > start { "L\{start}–L\{end}" } else { "L\{start}" })
    Some(DocxParagraph(..) | DocxTable(..) | BlockRange(..)) | None => None
  }
}
