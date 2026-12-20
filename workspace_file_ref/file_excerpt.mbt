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
/// Single parsed structural anchor shared by deep-link generation (`open_target`),
/// header breadcrumbs (`location_label`), and the excerpt extractors.
#derive(Eq, Debug)
pub(all) enum ExcerptAnchor {
  DocxParagraph(start~ : Int32, end~ : Int32)
  DocxTable(table~ : Int32, row~ : Int32?, col~ : Int32?)
  Heading(String)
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
fn parse_pos_int(raw : StringView) -> Int32? {
  let trimmed = raw.trim()
  guard !trimmed.is_empty() else { return None }
  for ch in trimmed {
    if ch < '0' || ch > '9' {
      return None
    }
  }
  let n = @string.parse_int(trimmed) catch { _ => return None }
  if n > 0 {
    Some(n)
  } else {
    None
  }
}

///|
fn parse_indexed(raw : StringView, prefix : String) -> Int32? {
  let lower = raw.trim().to_owned().to_lower()
  guard lower.strip_prefix("\{prefix}[") is Some(rest) &&
    rest.strip_suffix("]") is Some(inner) else {
    return None
  }
  parse_pos_int(inner)
}

///|
fn parse_line_num(raw : StringView) -> Int32? {
  let trimmed = raw.trim()
  let digits = match trimmed.strip_prefix("L") {
    Some(r) => r
    None =>
      match trimmed.strip_prefix("l") {
        Some(r) => r
        None => trimmed
      }
  }
  parse_pos_int(digits)
}

///|
fn parse_excel_cell(raw : StringView) -> (Int32, Int32, String)? {
  let upper = raw.trim().to_owned().to_upper()
  guard !upper.is_empty() else { return None }
  let mut col = 0
  let mut letters = 0
  let mut idx = 0
  for ch in upper {
    if ch >= 'A' && ch <= 'Z' {
      col = col * 26 + (ch.to_int() - 'A'.to_int() + 1)
      letters += 1
      idx += 1
    } else {
      break
    }
  }
  guard letters >= 1 && letters <= 3 && col <= 16384 && idx < upper.length() else {
    return None
  }
  guard parse_pos_int(upper[idx:]) is Some(row) && row <= 1048576 else {
    return None
  }
  Some((row, col, upper))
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
fn parse_docx_anchor(start : String, end : String?) -> ExcerptAnchor? {
  let clean = (s : String) => {
    s.trim().strip_prefix("/docx/body/").unwrap_or(s.trim()).to_owned()
  }
  let s = clean(start)
  if s.strip_prefix("heading:") is Some(title) && !title.trim().is_empty() {
    return Some(Heading(title.trim().to_owned()))
  }
  if parse_indexed(s, "p") is Some(p1) {
    let p2 = match end.bind(e => parse_indexed(clean(e), "p")) {
      Some(n) if n >= p1 => n
      _ => p1
    }
    return Some(DocxParagraph(start=p1, end=p2))
  }
  if parse_indexed(s, "b") is Some(b1) {
    let b2 = match end.bind(e => parse_indexed(clean(e), "b")) {
      Some(n) if n >= b1 => n
      _ => b1
    }
    return Some(BlockRange(start=b1, end=b2))
  }
  let segs = s.split("/").map(v => v.trim().to_owned()).collect()
  guard !segs.is_empty() && parse_indexed(segs[0], "t") is Some(table) else {
    return None
  }
  let row = if segs.length() >= 2 { parse_indexed(segs[1], "r") } else { None }
  let col = if segs.length() >= 3 { parse_indexed(segs[2], "c") } else { None }
  Some(DocxTable(table~, row~, col~))
}

///|
fn parse_sheet_anchor(start : String, end : String?) -> ExcerptAnchor? {
  let (sheet, ref_part) = match start.rev_split_once("!") {
    Some((raw_sheet, r)) => {
      let t = raw_sheet.trim()
      let unquoted = if t.length() >= 2 &&
        t.has_prefix("'") &&
        t.has_suffix("'") {
        t[1:t.length() - 1].to_owned().replace(old="''", new="'")
      } else {
        t.to_owned()
      }
      if unquoted.is_empty() {
        (None, r.trim().to_owned())
      } else {
        (Some(unquoted), r.trim().to_owned())
      }
    }
    None => (None, start.trim().to_owned())
  }
  let (left, right) = match ref_part.split_once(":") {
    Some((a, b)) => (a.trim(), b.trim())
    None =>
      match end {
        Some(e) => {
          let e_part = match e.rev_split_once("!") {
            Some((_, r)) => r.trim()
            None => e.trim()
          }
          (ref_part.clamped_view(), e_part)
        }
        None => (ref_part.clamped_view(), ref_part.clamped_view())
      }
  }
  guard parse_excel_cell(left) is Some((r1, c1, s1)) &&
    parse_excel_cell(right) is Some((r2, c2, s2)) &&
    r1 <= r2 &&
    c1 <= c2 else {
    return None
  }
  let range_ref = if s1 == s2 { s1 } else { "\{s1}:\{s2}" }
  Some(SheetRange(sheet~, r1~, c1~, r2~, c2~, range_ref~))
}

///|
fn parse_slide_anchor(start : String, end : String?) -> ExcerptAnchor? {
  let (slide_part, shape_part) = match start.split_once("/") {
    Some((a, b)) => (a.trim(), Some(b.trim()))
    None => (start.trim(), None)
  }
  let slide = if parse_indexed(slide_part, "slide") is Some(n) {
    n
  } else if slide_part.strip_prefix("slide:") is Some(r) &&
    parse_pos_int(r) is Some(n) {
    n
  } else if slide_part.strip_prefix("slide=") is Some(r) &&
    parse_pos_int(r) is Some(n) {
    n
  } else {
    return None
  }
  let parse_shape = (text : StringView) => {
    let tail = match text.split_once("/") {
      Some((_, b)) => b.trim()
      None => text.trim()
    }
    match parse_indexed(tail, "shape") {
      Some(n) => Some(n)
      None => parse_indexed(tail, "s")
    }
  }
  let shape_start = shape_part.bind(parse_shape)
  let shape_end = end.bind(e => parse_shape(e.clamped_view()))
  Some(Slide(slide~, shape_start~, shape_end~))
}

///|
fn parse_pdf_anchor(start : String, end : String?) -> ExcerptAnchor? {
  let (page_part, block_part) = match start.split_once("/") {
    Some((a, b)) => (a.trim(), Some(b.trim()))
    None => (start.trim(), None)
  }
  let page = if parse_indexed(page_part, "page") is Some(n) {
    n
  } else if page_part.strip_prefix("page:") is Some(r) &&
    parse_pos_int(r) is Some(n) {
    n
  } else if page_part.strip_prefix("page=") is Some(r) &&
    parse_pos_int(r) is Some(n) {
    n
  } else if page_part.strip_prefix("p") is Some(r) &&
    !r.has_prefix("[") &&
    parse_pos_int(r) is Some(n) {
    n
  } else {
    return None
  }
  let parse_block = (text : StringView) => {
    let tail = match text.split_once("/") {
      Some((_, b)) => b.trim()
      None => text.trim()
    }
    match parse_indexed(tail, "b") {
      Some(n) => Some(n)
      None =>
        match parse_indexed(tail, "block") {
          Some(n) => Some(n)
          None => parse_indexed(tail, "p")
        }
    }
  }
  Some(
    PdfPage(
      page~,
      block_start=block_part.bind(parse_block),
      block_end=end.bind(e => parse_block(e.clamped_view())),
    ),
  )
}

///|
fn parse_line_anchor(start : String, end : String?) -> ExcerptAnchor? {
  let s = start.trim()
  let (l1, l2) = match s.split_once("-") {
    Some((a, b)) =>
      match (parse_line_num(a), parse_line_num(b)) {
        (Some(n1), Some(n2)) if n2 >= n1 => (n1, n2)
        _ => return None
      }
    None =>
      match parse_line_num(s) {
        Some(n1) =>
          match end.bind(e => parse_line_num(e.clamped_view())) {
            Some(n2) if n2 >= n1 => (n1, n2)
            _ => (n1, n1)
          }
        None => return None
      }
  }
  Some(Lines(start=l1, end=l2))
}

///|
/// Parse the structural anchor once according to `self.file` kind/extension.
pub fn FileExcerptRef::anchor(self : FileExcerptRef) -> ExcerptAnchor? {
  guard self.start is Some(raw) else { return None }
  let ext = self.file.extension.unwrap_or("")
  if ext == "docx" {
    parse_docx_anchor(raw, self.end)
  } else if ext == "xlsx" {
    parse_sheet_anchor(raw, self.end)
  } else if ext == "csv" || ext == "tsv" {
    match parse_line_anchor(raw, self.end) {
      Some(lines) => Some(lines)
      None => parse_sheet_anchor(raw, self.end)
    }
  } else if ext == "pptx" {
    parse_slide_anchor(raw, self.end)
  } else if ext == "pdf" {
    parse_pdf_anchor(raw, self.end)
  } else if ext is ("md" | "markdown" | "mdx") {
    let trimmed = raw.trim()
    if trimmed.strip_prefix("heading:") is Some(h) && !h.trim().is_empty() {
      Some(Heading(h.trim().to_owned()))
    } else {
      let start_block = match parse_indexed(trimmed, "p") {
        Some(n) => Some(n)
        None => parse_indexed(trimmed, "b")
      }
      match start_block {
        Some(b1) => {
          let b2 = match
            self.end.bind(e => {
              match parse_indexed(e, "p") {
                Some(n) => Some(n)
                None => parse_indexed(e, "b")
              }
            }) {
            Some(n) if n >= b1 => n
            _ => b1
          }
          Some(BlockRange(start=b1, end=b2))
        }
        None => parse_line_anchor(raw, self.end)
      }
    }
  } else {
    parse_line_anchor(raw, self.end)
  }
}

///|
fn percent_encode(value : String) -> String {
  let hex = "0123456789ABCDEF"
  let out = StringBuilder()
  let push_byte = (b : Int32) => {
    out.write_char('%')
    out.write_char(hex[(b >> 4) & 0xF].to_int().unsafe_to_char())
    out.write_char(hex[b & 0xF].to_int().unsafe_to_char())
  }
  for ch in value {
    let c = ch.to_int()
    if (c >= 'A'.to_int() && c <= 'Z'.to_int()) ||
      (c >= 'a'.to_int() && c <= 'z'.to_int()) ||
      (c >= '0'.to_int() && c <= '9'.to_int()) ||
      ch is ('-' | '_' | '.' | '~') {
      out.write_char(ch)
    } else if c < 0x80 {
      push_byte(c)
    } else if c < 0x800 {
      push_byte(0xC0 | (c >> 6))
      push_byte(0x80 | (c & 0x3F))
    } else if c < 0x10000 {
      push_byte(0xE0 | (c >> 12))
      push_byte(0x80 | ((c >> 6) & 0x3F))
      push_byte(0x80 | (c & 0x3F))
    } else {
      push_byte(0xF0 | (c >> 18))
      push_byte(0x80 | ((c >> 12) & 0x3F))
      push_byte(0x80 | ((c >> 6) & 0x3F))
      push_byte(0x80 | (c & 0x3F))
    }
  }
  out.to_string()
}

///|
/// Build the clickable destination understood by `open_file` / `office_location`.
pub fn FileExcerptRef::open_target(self : FileExcerptRef) -> String {
  let path = self.file.path
  match self.anchor() {
    Some(DocxParagraph(start~, ..)) =>
      "\{path}#paragraph=\{percent_encode("/docx/body/p[\{start}]")}"
    Some(DocxTable(table~, row~, col~)) => {
      let sel = match (row, col) {
        (Some(r), Some(c)) => "/docx/body/t[\{table}]/r[\{r}]/c[\{c}]"
        (Some(r), None) => "/docx/body/t[\{table}]/r[\{r}]"
        _ => "/docx/body/t[\{table}]"
      }
      "\{path}#paragraph=\{percent_encode(sel)}"
    }
    Some(Heading(title)) if self.file.extension == Some("docx") =>
      "\{path}#heading=\{percent_encode(title)}"
    Some(SheetRange(sheet=Some(sheet), range_ref~, ..)) if self.file.extension ==
      Some("xlsx") =>
      "\{path}#sheet=\{percent_encode(sheet)}&range=\{percent_encode(range_ref)}"
    Some(Slide(slide~, ..)) => "\{path}#slide=\{slide}"
    Some(PdfPage(page~, ..)) => "\{path}#page=\{page}"
    Some(Lines(start~, end~)) =>
      if end > start {
        "\{path}#L\{start}-L\{end}"
      } else {
        "\{path}#L\{start}"
      }
    _ => path
  }
}

///|
/// Compact human-readable location label for the excerpt header breadcrumb.
pub fn FileExcerptRef::location_label(self : FileExcerptRef) -> String? {
  match self.anchor() {
    Some(DocxParagraph(start~, end~)) =>
      Some(if end > start { "p[\{start}]–p[\{end}]" } else { "p[\{start}]" })
    Some(DocxTable(table~, row~, col~)) =>
      Some(
        match (row, col) {
          (Some(r), Some(c)) => "t[\{table}]/r[\{r}]/c[\{c}]"
          (Some(r), None) => "t[\{table}]/r[\{r}]"
          _ => "t[\{table}]"
        },
      )
    Some(Heading(title)) => Some(title)
    Some(SheetRange(sheet=Some(sheet), range_ref~, ..)) =>
      Some("\{sheet}!\{range_ref}")
    Some(SheetRange(sheet=None, range_ref~, ..)) => Some(range_ref)
    Some(Slide(slide~, shape_start~, ..)) =>
      Some(
        match shape_start {
          Some(sh) => "Slide \{slide} · shape[\{sh}]"
          None => "Slide \{slide}"
        },
      )
    Some(PdfPage(page~, block_start~, ..)) =>
      Some(
        match block_start {
          Some(b) => "p. \{page} · b[\{b}]"
          None => "p. \{page}"
        },
      )
    Some(Lines(start~, end~)) =>
      Some(if end > start { "L\{start}–L\{end}" } else { "L\{start}" })
    Some(BlockRange(start~, end~)) =>
      Some(if end > start { "b[\{start}]–b[\{end}]" } else { "b[\{start}]" })
    None => self.start
  }
}
