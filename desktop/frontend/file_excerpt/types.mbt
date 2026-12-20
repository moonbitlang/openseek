///|
/// Maximum characters displayed inside a single excerpt paragraph before
/// applying intra-paragraph elision around the focused span (or tail clipping).
const MaxParagraphChars : Int32 = 420

///|
/// Maximum surrounding characters kept on each side of a matched `focus` span
/// when eliding a very long paragraph.
const FocusContextChars : Int32 = 130

///|
/// Maximum total blocks emitted in a single document/presentation excerpt.
const MaxExcerptBlocks : Int32 = 10

///|
/// Maximum cumulative characters emitted across all blocks of a document excerpt.
const MaxDocumentChars : Int32 = 2600

///|
/// Maximum code lines rendered in one inline code/text excerpt.
const MaxCodeLines : Int32 = 24

///|
/// Maximum display characters per single code line before trailing ellipsis.
const MaxCodeLineChars : Int32 = 280

///|
/// Maximum rows and columns rendered in one spreadsheet/CSV inline excerpt.
const MaxSheetRows : Int32 = 12

///|
const MaxSheetCols : Int32 = 8

///|
/// A styled text fragment inside a rendered excerpt block, code line, or cell.
#derive(Eq, Debug)
pub(all) struct InlineRun {
  text : String
  bold : Bool
  italic : Bool
  underline : Bool
  strike : Bool
  code : Bool
  highlight : Bool
  syntax_class : String?
}

///|
pub fn InlineRun::plain(text : String, highlight~ : Bool = false) -> InlineRun {
  {
    text,
    bold: false,
    italic: false,
    underline: false,
    strike: false,
    code: false,
    highlight,
    syntax_class: None,
  }
}

///|
/// One structural block inside a rendered Word, Markdown, PowerPoint, or PDF
/// inline excerpt.
#derive(Eq, Debug)
pub(all) enum ExcerptBlock {
  Heading(
    level~ : Int32,
    runs~ : Array[InlineRun],
    target~ : Bool,
    has_focus~ : Bool,
  )
  Paragraph(
    runs~ : Array[InlineRun],
    bullet~ : String?,
    target~ : Bool,
    has_focus~ : Bool,
  )
  Quote(runs~ : Array[InlineRun], target~ : Bool, has_focus~ : Bool)
  CodeSnippet(
    language~ : String,
    code~ : String,
    target~ : Bool,
    has_focus~ : Bool,
  )
  DocTable(
    headers~ : Array[String],
    rows~ : Array[Array[String]],
    target~ : Bool,
    target_row~ : Int32?,
    target_col~ : Int32?,
    has_focus~ : Bool,
    focus~ : @workspace_file_ref.FocusSpec?,
  )
  Ellipsis(String)
}

///|
/// One numbered line in a code or plain-text inline excerpt.
#derive(Eq, Debug)
pub(all) struct CodeLine {
  number : Int32
  runs : Array[InlineRun]
  target : Bool
  has_focus : Bool
}

///|
/// One cell in a spreadsheet or CSV/TSV inline excerpt.
#derive(Eq, Debug)
pub(all) struct SheetCell {
  col : Int32
  runs : Array[InlineRun]
  target : Bool
  has_focus : Bool
  numeric : Bool
}

///|
/// One row in a spreadsheet or CSV/TSV inline excerpt.
#derive(Eq, Debug)
pub(all) struct SheetRow {
  row_number : Int32
  is_header : Bool
  cells : Array[SheetCell]
  ellipsis_before : Bool
}

///|
/// Pure, renderer-ready excerpt content produced by format-specific AST
/// extractors. Mounted into the DOM via safe element creation + `textContent`.
#derive(Eq, Debug)
pub(all) enum ExcerptContent {
  Document(
    blocks~ : Array[ExcerptBlock],
    resolved_location~ : String?,
    truncated~ : Bool,
    focus_matched~ : Bool,
  )
  Code(
    language~ : String,
    lines~ : Array[CodeLine],
    resolved_location~ : String?,
    truncated~ : Bool,
    focus_matched~ : Bool,
  )
  Sheet(
    sheet_name~ : String?,
    col_headers~ : Array[String],
    rows~ : Array[SheetRow],
    resolved_location~ : String?,
    truncated~ : Bool,
    focus_matched~ : Bool,
  )
  Image(data_url~ : String, alt~ : String)
}

///|
/// Payload fetched from Local Host or Cloud for an excerpted file.
#derive(Eq)
pub(all) enum ExcerptPayload {
  TextPayload(String)
  BinaryPayload(data_base64~ : String, media_type~ : String)
}

///|
/// Parse a positive 1-based integer from ASCII digits.
fn parse_pos_int(raw : StringView) -> Int32? {
  let trimmed = raw.trim()
  guard !trimmed.is_empty() && trimmed.length() <= 9 else { return None }
  for ch in trimmed {
    if ch < '0' || ch > '9' {
      return None
    }
  }
  let value = @string.parse_int(trimmed, radix=10) catch { _ => return None }
  if value > 0 {
    Some(value)
  } else {
    None
  }
}

///|
fn parse_indexed_token(raw : StringView, prefix : String) -> Int32? {
  let trimmed = raw.trim()
  guard trimmed.strip_prefix(prefix) is Some(rest) &&
    rest.strip_prefix("[") is Some(after_open) &&
    after_open.strip_suffix("]") is Some(digits) else {
    return None
  }
  parse_pos_int(digits)
}

///|
fn excel_col_name(col_1based : Int32) -> String {
  let mut n = col_1based
  if n <= 0 {
    return "A"
  }
  let letters : Array[Char] = []
  while n > 0 {
    let rem = (n - 1) % 26
    letters.push(('A'.to_int() + rem).unsafe_to_char())
    n = (n - 1) / 26
  }
  let out = StringBuilder()
  for i = letters.length() - 1; i >= 0; i = i - 1 {
    out.write_char(letters[i])
  }
  out.to_string()
}

///|
fn parse_excel_cell(raw : StringView) -> (Int32, Int32)? {
  let trimmed = raw.trim().to_upper()
  let mut col = 0
  let mut letters = 0
  let mut offset = 0
  for ch in trimmed {
    if ch >= 'A' && ch <= 'Z' {
      col = col * 26 + (ch.to_int() - 'A'.to_int() + 1)
      letters += 1
      offset += 1
    } else {
      break
    }
  }
  guard letters >= 1 && letters <= 3 && col <= 16384 else { return None }
  guard parse_pos_int(trimmed[offset:]) is Some(row) && row <= 1048576 else {
    return None
  }
  Some((row, col))
}

///|
fn normalize_ws(text : String) -> String {
  let out = StringBuilder()
  let mut pending_space = false
  let mut started = false
  for ch in text {
    if ch is (' ' | '\t' | '\r' | '\n' | '\u{00A0}') {
      if started {
        pending_space = true
      }
    } else {
      if pending_space {
        out.write_char(' ')
        pending_space = false
      }
      out.write_char(ch)
      started = true
    }
  }
  out.to_string()
}

///|
fn ascii_lower(text : String) -> String {
  let out = StringBuilder()
  for ch in text {
    if ch >= 'A' && ch <= 'Z' {
      out.write_char((ch.to_int() + 32).unsafe_to_char())
    } else {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
/// Return the UTF-16 code-unit length of a Unicode scalar value.
fn char_utf16_len(ch : Char) -> Int32 {
  if ch.to_int() >= 0x10000 {
    2
  } else {
    1
  }
}

///|
/// Adjust a UTF-16 offset backward if it lands on a trailing surrogate.
fn safe_utf16_boundary(text : String, offset : Int32) -> Int32 {
  let len = text.length()
  if offset <= 0 {
    return 0
  }
  if offset >= len {
    return len
  }
  let unit = text.code_unit_at(offset).to_int()
  if unit >= 0xDC00 && unit <= 0xDFFF && offset > 0 {
    let prev = text.code_unit_at(offset - 1).to_int()
    if prev >= 0xD800 && prev <= 0xDBFF {
      return offset - 1
    }
  }
  offset
}

///|
fn is_word_break_char(unit : Int32) -> Bool {
  unit == 0x20 ||
  unit == 0x09 ||
  unit == 0x0A ||
  unit == 0x0D ||
  unit == 0x3000 ||
  unit == 0x3001 ||
  unit == 0x3002 ||
  unit == 0xFF0C ||
  unit == 0xFF1B ||
  unit == 0x2C ||
  unit == 0x2E ||
  unit == 0x3B
}
