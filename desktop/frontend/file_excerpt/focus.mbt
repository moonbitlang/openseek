// Shared excerpt AST types, Option B focus matching, and unified document,
// heading-section, and spreadsheet slicers.

///|
const MaxExcerptBlocks : Int32 = 12

///|
const MaxParagraphChars : Int32 = 420

///|
const MaxContextParagraphChars : Int32 = 220

///|
const MaxDocumentChars : Int32 = 2600

///|
const MaxCodeLines : Int32 = 24

///|
const MaxSheetRows : Int32 = 16

///|
const MaxSheetCols : Int32 = 8

///|
#derive(Eq, Debug)
pub(all) struct InlineRun {
  text : String
  bold : Bool
  italic : Bool
  underline : Bool
  strike : Bool
  code : Bool
  syntax_class : String?
  highlight : Bool
}

///|
pub fn InlineRun::plain(
  text : String,
  bold~ : Bool = false,
  italic~ : Bool = false,
  underline~ : Bool = false,
  strike~ : Bool = false,
  code~ : Bool = false,
  syntax_class? : String,
  highlight~ : Bool = false,
) -> InlineRun {
  { text, bold, italic, underline, strike, code, syntax_class, highlight, }
}

///|
#derive(Eq, Debug)
pub(all) enum BlockKind {
  Heading(level~ : Int32, runs~ : Array[InlineRun])
  Paragraph(runs~ : Array[InlineRun], bullet~ : String?)
  Quote(runs~ : Array[InlineRun])
  CodeSnippet(code~ : String)
  DocTable(
    headers~ : Array[String],
    rows~ : Array[Array[String]],
    target_row~ : Int32?,
    target_col~ : Int32?,
    focus~ : @workspace_file_ref.FocusSpec?,
  )
  Ellipsis
}

///|
#derive(Eq, Debug)
pub(all) struct ExcerptBlock {
  kind : BlockKind
  target : Bool
  has_focus : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct CodeLine {
  number : Int32
  runs : Array[InlineRun]
  target : Bool
  has_focus : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct SheetCell {
  col : Int32
  runs : Array[InlineRun]
  target : Bool
  has_focus : Bool
  numeric : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct SheetRow {
  row_number : Int32
  is_header : Bool
  cells : Array[SheetCell]
  ellipsis_before : Bool
}

///|
#derive(Eq, Debug)
pub(all) enum ExcerptContent {
  Document(
    blocks~ : Array[ExcerptBlock],
    location~ : ExcerptLocation?,
    truncated~ : Bool,
    focus_matched~ : Bool,
  )
  Code(
    lines~ : Array[CodeLine],
    location~ : ExcerptLocation?,
    truncated~ : Bool,
    focus_matched~ : Bool,
  )
  Sheet(
    sheet_name~ : String?,
    col_headers~ : Array[String],
    rows~ : Array[SheetRow],
    location~ : ExcerptLocation?,
    truncated~ : Bool,
    focus_matched~ : Bool,
  )
  Image(data_url~ : String, alt~ : String)
}

///|
#derive(Eq)
pub(all) enum ExcerptPayload {
  TextPayload(String)
  BinaryPayload(data_base64~ : String, media_type~ : String)
}

///|
fn BlockKind::plain_text(self : BlockKind) -> String {
  match self {
    Heading(runs~, ..) | Paragraph(runs~, ..) | Quote(runs~) =>
      flatten_runs(runs)
    CodeSnippet(code~) => code
    DocTable(headers~, rows~, ..) =>
      ([headers.join(" ")] + rows.map(r => r.join(" "))).join(" ")
    Ellipsis => ""
  }
}

///|
fn normalize_ws(text : String) -> String {
  let out = StringBuilder()
  let mut pending = false
  let mut started = false
  for ch in text {
    if ch is (' ' | '\t' | '\r' | '\n' | '\u{00A0}') {
      if started {
        pending = true
      }
    } else {
      if pending {
        out.write_char(' ')
        pending = false
      }
      out.write_char(ch)
      started = true
    }
  }
  out.to_string()
}

///|
fn flatten_runs(runs : Array[InlineRun]) -> String {
  let out = StringBuilder()
  for r in runs {
    out.write_string(r.text)
  }
  out.to_string()
}

///|
fn safe_utf16(text : String, raw : Int32) -> Int32 {
  let pos = raw.clamp(min=0, max=text.length())
  if pos > 0 && pos < text.length() {
    let unit = text.code_unit_at(pos).to_int()
    if unit >= 0xDC00 && unit <= 0xDFFF {
      return pos - 1
    }
  }
  pos
}

///|
fn slice_utf16(text : String, start : Int32, end : Int32) -> String {
  let s = safe_utf16(text, start)
  let e = safe_utf16(text, end)
  if e <= s {
    ""
  } else {
    text.exact_view(start=s, end=e).to_owned()
  }
}

///|
/// Match an Option B `FocusSpec` against `source`, returning the UTF-16
/// `[start, end)` range inside `source` when found.
pub fn match_focus_span(
  source : String,
  focus : @workspace_file_ref.FocusSpec,
) -> (Int32, Int32)? {
  let out = StringBuilder()
  let starts : Array[Int32] = []
  let ends : Array[Int32] = []
  let mut pos = 0
  let mut ws_start : Int32? = None
  let mut ws_end = 0
  let mut started = false
  for ch in source {
    let width = if ch.to_int() > 0xFFFF { 2 } else { 1 }
    let next = pos + width
    if ch is (' ' | '\t' | '\r' | '\n' | '\u{00A0}') {
      if started {
        if ws_start is None {
          ws_start = Some(pos)
        }
        ws_end = next
      }
    } else {
      if ws_start is Some(ws) {
        out.write_char(' ')
        starts.push(ws)
        ends.push(ws_end)
        ws_start = None
      }
      out.write_char(ch)
      for _ in 0..<width {
        starts.push(pos)
        ends.push(next)
      }
      started = true
    }
    pos = next
  }
  let norm = out.to_string()
  guard !norm.is_empty() else { return None }
  let find_in = (needle : String, from : Int32) => {
    guard !needle.is_empty() && from >= 0 && from <= norm.length() else {
      return None
    }
    alt(norm.exact_view(start=from).find(needle), () => {
      norm.to_lower().exact_view(start=from).find(needle.to_lower())
    }).map(off => (from + off, from + off + needle.length()))
  }
  let found = match focus {
    Exact(phrase) => find_in(normalize_ws(phrase), 0)
    Span(start~, end~) => {
      let s_n = normalize_ws(start)
      let e_n = normalize_ws(end)
      find_in(s_n, 0).bind(s => {
        alt(find_in(e_n, s.1), () => find_in(e_n, s.0)).bind(e => {
          if e.1 > s.0 {
            Some((s.0, e.1))
          } else {
            None
          }
        })
      })
    }
  }
  match found {
    Some((ns, ne)) if ns >= 0 && ne > ns && ne <= starts.length() => {
      let os = starts[ns]
      let oe = ends[ne - 1]
      if oe > os {
        Some((os, oe))
      } else {
        None
      }
    }
    _ => None
  }
}

///|
fn slice_runs_window(
  runs : Array[InlineRun],
  win_start : Int32,
  win_end : Int32,
  hl : (Int32, Int32)?,
  prefix_ellipsis : Bool,
  suffix_ellipsis : Bool,
) -> Array[InlineRun] {
  let result : Array[InlineRun] = []
  if prefix_ellipsis {
    result.push(InlineRun::plain("… "))
  }
  let push = (run : InlineRun, s : Int32, e : Int32, mark : Bool) => {
    if e > s {
      let piece = slice_utf16(run.text, s, e)
      if !piece.is_empty() {
        result.push({ ..run, text: piece, highlight: run.highlight || mark, })
      }
    }
  }
  let mut cursor = 0
  for run in runs {
    let rs = cursor
    let re = cursor + run.text.length()
    cursor = re
    let ov_s = rs.max(win_start)
    let ov_e = re.min(win_end)
    if ov_e <= ov_s {
      continue
    }
    match hl {
      Some((hs, he)) if he > ov_s && hs < ov_e => {
        let a = hs.max(ov_s)
        let b = he.min(ov_e)
        push(run, ov_s - rs, a - rs, false)
        push(run, a - rs, b - rs, true)
        push(run, b - rs, ov_e - rs, false)
      }
      _ => push(run, ov_s - rs, ov_e - rs, false)
    }
  }
  if suffix_ellipsis {
    result.push(InlineRun::plain(" …"))
  }
  result
}

///|
/// Apply an optional Option B focus highlight and intra-paragraph `…` elision.
pub fn apply_focus_to_runs(
  runs : Array[InlineRun],
  focus : @workspace_file_ref.FocusSpec?,
  max_chars~ : Int32 = MaxParagraphChars,
) -> (Array[InlineRun], Bool, Bool) {
  let plain = flatten_runs(runs)
  let total = plain.length()
  if total == 0 {
    return ([], false, false)
  }
  match focus.bind(spec => match_focus_span(plain, spec)) {
    Some((hs, he)) =>
      if total <= max_chars {
        (
          slice_runs_window(runs, 0, total, Some((hs, he)), false, false),
          true,
          false,
        )
      } else {
        let pad = ((max_chars - (he - hs)) / 2).max(40)
        let ws = safe_utf16(plain, (hs - pad).max(0))
        let we = safe_utf16(plain, (he + pad).min(total))
        (
          slice_runs_window(runs, ws, we, Some((hs, he)), ws > 0, we < total),
          true,
          ws > 0 || we < total,
        )
      }
    None =>
      if total <= max_chars {
        (runs, false, false)
      } else {
        let we = safe_utf16(plain, max_chars)
        (slice_runs_window(runs, 0, we, None, false, true), false, true)
      }
  }
}

///|
/// Convenience wrapper applying Option B focus & elision to a plain string.
pub fn apply_focus_to_text(
  text : String,
  focus : @workspace_file_ref.FocusSpec?,
  max_chars~ : Int32 = MaxParagraphChars,
) -> (Array[InlineRun], Bool, Bool) {
  apply_focus_to_runs([InlineRun::plain(text)], focus, max_chars~)
}

///|
/// Shared heading-section resolver used by both DOCX and Markdown extractors.
fn find_heading_section(
  blocks : Array[BlockKind],
  query : String,
) -> Result[(Int32, Int32), String] {
  let q = normalize_ws(query).to_lower()
  let mut hit : (Int32, Int32)? = None
  for pass in 0..<2 {
    for i, b in blocks {
      if b is Heading(level~, ..) {
        let title = normalize_ws(b.plain_text()).to_lower()
        if (pass == 0 && title == q) || (pass == 1 && title.contains(q)) {
          hit = Some((i, level))
          break
        }
      }
    }
    if hit is Some(_) {
      break
    }
  }
  guard hit is Some((hi, hl)) else {
    return Err("Heading \"\{query}\" not found")
  }
  let mut te = hi
  for i in (hi + 1)..<blocks.length() {
    if blocks[i] is Heading(level~, ..) && level <= hl {
      break
    }
    te = i
    if te - hi >= 5 {
      break
    }
  }
  Ok((hi, te))
}

///|
/// Unified context-window, Option B focus matching, and truncation slicer
/// shared by DOCX, PPTX, PDF, and Markdown extractors.
fn slice_doc_blocks(
  items : Array[BlockKind],
  target_start : Int32,
  target_end : Int32,
  ctx : Int32,
  focus : @workspace_file_ref.FocusSpec?,
  location~ : ExcerptLocation?,
  table_row~ : Int32? = None,
  table_col~ : Int32? = None,
  plain_when_unfocused~ : Bool = false,
) -> ExcerptContent {
  let n = items.length()
  let ts = target_start.clamp(min=0, max=n - 1)
  let te = target_end.clamp(min=ts, max=n - 1)
  let win_start = (ts - ctx).max(0)
  let win_end = (te + ctx).min(n - 1)
  let mut any_focus = false
  if focus is Some(spec) {
    for idx in ts..<=te {
      if match_focus_span(items[idx].plain_text(), spec) is Some(_) {
        any_focus = true
        break
      }
    }
  }
  let blocks : Array[ExcerptBlock] = []
  let mut total_chars = 0
  let mut truncated = false
  for idx in win_start..<=win_end {
    if blocks.length() >= MaxExcerptBlocks || total_chars >= MaxDocumentChars {
      truncated = true
      break
    }
    let is_target = idx >= ts && idx <= te
    let active_focus = if is_target && any_focus { focus } else { None }
    let limit = if is_target {
      MaxParagraphChars
    } else {
      MaxContextParagraphChars
    }
    let (kind, matched) = match items[idx] {
      Heading(level~, runs~) => {
        let (r, m, c) = apply_focus_to_runs(runs, active_focus, max_chars=limit)
        truncated = truncated || c
        total_chars += flatten_runs(r).length()
        (Heading(level~, runs=r), m)
      }
      Paragraph(runs~, bullet~) => {
        let (r, m, c) = apply_focus_to_runs(runs, active_focus, max_chars=limit)
        truncated = truncated || c
        total_chars += flatten_runs(r).length()
        (Paragraph(runs=r, bullet~), m)
      }
      Quote(runs~) => {
        let (r, m, c) = apply_focus_to_runs(runs, active_focus, max_chars=limit)
        truncated = truncated || c
        total_chars += flatten_runs(r).length()
        (Quote(runs=r), m)
      }
      CodeSnippet(code~) => {
        let c = code.length() > limit
        let body = if c { "\{slice_utf16(code, 0, limit)}…" } else { code }
        truncated = truncated || c
        total_chars += body.length()
        (CodeSnippet(code=body), false)
      }
      DocTable(headers~, rows~, ..) => {
        let capped = if rows.length() > 8 {
          truncated = true
          rows[:8].to_owned()
        } else {
          rows
        }
        let m = active_focus.bind(sp => {
            match_focus_span(items[idx].plain_text(), sp)
          })
          is Some(_)
        total_chars += items[idx].plain_text().length().min(600)
        (
          DocTable(
            headers~,
            rows=capped,
            target_row=if is_target { table_row } else { None },
            target_col=if is_target { table_col } else { None },
            focus=active_focus,
          ),
          m,
        )
      }
      Ellipsis => (Ellipsis, false)
    }
    let target = if plain_when_unfocused {
      any_focus && matched
    } else {
      is_target
    }
    blocks.push({ kind, target, has_focus: matched, })
  }
  if truncated {
    blocks.push({ kind: Ellipsis, target: false, has_focus: false, })
  }
  Document(blocks~, location~, truncated~, focus_matched=any_focus)
}

///|
fn looks_numeric(text : String) -> Bool {
  let t = text.trim().to_owned()
  guard !t.is_empty() else { return false }
  let mut digits = 0
  for ch in t {
    if ch >= '0' && ch <= '9' {
      digits += 1
    } else if !(ch is ('-' | '+' | '.' | ',' | '%' | '$' | '¥' | '€' | ' ')) {
      return false
    }
  }
  digits > 0
}

///|
/// Unified spreadsheet/CSV range slicer shared by XLSX and CSV extractors.
fn slice_sheet(
  max_r : Int32,
  max_c : Int32,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
  ctx : Int32,
  focus : @workspace_file_ref.FocusSpec?,
  sheet_name~ : String?,
  location~ : ExcerptLocation?,
  cell_at~ : (Int32, Int32) -> String,
) -> ExcerptContent {
  let col_lo = (c1 - ctx).max(1)
  let col_hi = (c2 + ctx).min(max_c).min(col_lo + MaxSheetCols - 1)
  let mut row_lo = (r1 - ctx).max(1)
  let mut row_hi = (r2 + ctx).min(max_r).min(row_lo + MaxSheetRows - 1)
  let row_has_val = (r : Int32) => {
    for c in col_lo..<=col_hi {
      if !cell_at(r, c).trim().is_empty() {
        return true
      }
    }
    false
  }
  while row_lo < r1 && !row_has_val(row_lo) {
    row_lo += 1
  }
  while row_hi > r2 && !row_has_val(row_hi) {
    row_hi -= 1
  }
  let include_header = row_lo > 1 && row_has_val(1)
  let row_nums : Array[Int32] = []
  if include_header {
    row_nums.push(1)
  }
  for r in row_lo..<=row_hi {
    row_nums.push(r)
  }
  let col_headers : Array[String] = []
  for c in col_lo..<=col_hi {
    col_headers.push(
      @mbtexcel.column_number_to_name(c) catch {
        _ => c.to_string()
      },
    )
  }
  let mut any_focus = false
  let rows : Array[SheetRow] = []
  for idx, r in row_nums {
    let cells : Array[SheetCell] = []
    for c in col_lo..<=col_hi {
      let val = cell_at(r, c)
      let is_target = r >= r1 && r <= r2 && c >= c1 && c <= c2
      let (runs, matched, _) = apply_focus_to_text(
        val,
        if is_target {
          focus
        } else {
          None
        },
        max_chars=120,
      )
      if matched {
        any_focus = true
      }
      cells.push({
        col: c,
        runs,
        target: is_target,
        has_focus: matched,
        numeric: looks_numeric(val),
      })
    }
    rows.push({
      row_number: r,
      is_header: r == 1 || (idx == 0 && r == row_lo && row_lo < r1),
      cells,
      ellipsis_before: idx == 1 && include_header && row_lo > 2,
    })
  }
  Sheet(
    sheet_name~,
    col_headers~,
    rows~,
    location~,
    truncated=r2 - r1 + 1 > MaxSheetRows || c2 - c1 + 1 > MaxSheetCols,
    focus_matched=any_focus,
  )
}
