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
const MaxDocTableRows : Int32 = 8

///|
const MaxFocusScanChars : Int32 = 131_072

///|
const MaxAstDepth : Int32 = 64

///|
#derive(Eq, Debug)
priv struct InlineRun {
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
fn InlineRun::plain(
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
priv enum BlockKind {
  Heading(level~ : Int32, runs~ : Array[InlineRun])
  Paragraph(runs~ : Array[InlineRun], bullet~ : String?)
  Quote(runs~ : Array[InlineRun])
  CodeSnippet(runs~ : Array[InlineRun])
  DocTable(
    headers~ : Array[String],
    rows~ : Array[(Int32, Array[String])],
    target_row~ : Int32?,
    target_col~ : Int32?,
    focus~ : @workspace_file_ref.FocusSpec?,
  )
  Ellipsis
}

///|
#derive(Eq, Debug)
priv struct ExcerptBlock {
  kind : BlockKind
  target : Bool
  has_focus : Bool
}

///|
#derive(Eq, Debug)
priv struct CodeLine {
  number : Int32
  runs : Array[InlineRun]
  target : Bool
  has_focus : Bool
}

///|
#derive(Eq, Debug)
priv struct SheetCell {
  col : Int32
  runs : Array[InlineRun]
  target : Bool
  has_focus : Bool
  numeric : Bool
}

///|
#derive(Eq, Debug)
priv struct SheetRow {
  row_number : Int32
  is_header : Bool
  cells : Array[SheetCell]
  ellipsis_before : Bool
}

///|
#derive(Eq, Debug)
priv enum ExcerptBody {
  Document(
    blocks~ : Array[ExcerptBlock],
    location~ : ExcerptLocation?,
    truncated~ : Bool,
    focus_matched~ : Bool,
    open_override~ : String?,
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
/// Extracted, bounded partial excerpt ready for declarative Rabbita rendering.
#derive(Eq, Debug)
pub struct ExcerptContent {
  priv inner : ExcerptBody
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
    Heading(runs~, ..)
    | Paragraph(runs~, ..)
    | Quote(runs~)
    | CodeSnippet(runs~) => flatten_runs(runs)
    DocTable(headers~, rows~, ..) =>
      ([headers.join(" ")] + rows.map(r => r.1.join(" "))).join(" ")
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
fn match_focus_span(
  source : String,
  focus : @workspace_file_ref.FocusSpec,
) -> (Int32, Int32)? {
  guard source.length() <= MaxFocusScanChars else { return None }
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
  let norm_lower : Ref[String?] = Ref(None)
  let get_norm_lower = () => {
    match norm_lower.val {
      Some(s) => s
      None => {
        let s = norm.to_lower()
        norm_lower.val = Some(s)
        s
      }
    }
  }
  let find_in = (needle : String, from : Int32) => {
    guard !needle.is_empty() && from >= 0 && from <= norm.length() else {
      return None
    }
    alt(norm.exact_view(start=from).find(needle), () => {
      get_norm_lower().exact_view(start=from).find(needle.to_lower())
    }).map(off => (from + off, from + off + needle.length()))
  }
  let found = match focus {
    Exact(phrase) => find_in(normalize_ws(phrase), 0)
    Span(start~, end~) => {
      let s_n = normalize_ws(start)
      let e_n = normalize_ws(end)
      find_in(s_n, 0).bind(s => {
        alt(find_in(e_n, s.1), () => find_in(e_n, s.0)).bind(e => {
          if e.1 >= s.1 {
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
fn apply_focus_to_runs(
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
        let span_len = he - hs
        let (ws, we) = if span_len >= max_chars {
          let s = safe_utf16(plain, (hs - 20).max(0))
          let e = safe_utf16(plain, (s + max_chars).min(total))
          (s, e)
        } else {
          let pad = ((max_chars - span_len) / 2).max(40)
          let s = safe_utf16(plain, (hs - pad).max(0))
          let e = safe_utf16(plain, (he + pad).min(total))
          (s, e)
        }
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
fn apply_focus_to_text(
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
  guard !q.is_empty() else { return Err("Heading \"\{query}\" not found") }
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
/// Window `DocTable` body rows around `target_row` while keeping up to
/// `MaxDocTableRows` body rows and preserving real 1-based XML row numbers.
fn window_doc_table_rows(
  rows : Array[(Int32, Array[String])],
  target_row : Int32?,
) -> (Array[(Int32, Array[String])], Bool) {
  if rows.length() <= MaxDocTableRows {
    return (rows, false)
  }
  let start_idx = match target_row {
    Some(tr) => {
      let mut found = 0
      for i, pair in rows {
        if pair.0 == tr {
          found = i
          break
        }
      }
      (found - MaxDocTableRows / 2).clamp(
        min=0,
        max=rows.length() - MaxDocTableRows,
      )
    }
    None => 0
  }
  (rows[start_idx:start_idx + MaxDocTableRows].to_owned(), true)
}

///|
/// Check whether any visible target cell in a `DocTable` will actually emit
/// a `<mark class="excerpt-focus">` span during rendering.
fn doc_table_has_rendered_focus(
  headers : Array[String],
  rows : Array[(Int32, Array[String])],
  target_row : Int32?,
  target_col : Int32?,
  focus : @workspace_file_ref.FocusSpec?,
) -> Bool {
  guard focus is Some(spec) else { return false }
  let hits = (rn : Int32, ci : Int32, text : String) => {
    (target_row is None || target_row == Some(rn)) &&
    (target_col is None || target_col == Some(ci + 1)) &&
    match_focus_span(text, spec) is Some(_)
  }
  for ci, h in headers {
    if hits(1, ci, h) {
      return true
    }
  }
  for pair in rows {
    let (rn, row) = pair
    for ci, cell in row {
      if hits(rn, ci, cell) {
        return true
      }
    }
  }
  false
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
  open_override~ : String? = None,
) -> ExcerptContent {
  let n = items.length()
  let ts = target_start.clamp(min=0, max=n - 1)
  let te = target_end.clamp(min=ts, max=n - 1)
  let target_count = (te - ts + 1).min(MaxExcerptBlocks)
  let extra = MaxExcerptBlocks - target_count
  let ctx_before = ctx.min(extra / 2 + extra % 2)
  let win_start = (ts - ctx_before).max(0)
  let used_before = ts - win_start
  let win_end = (ts + target_count - 1 + ctx.min(extra - used_before)).min(
    n - 1,
  )
  let blocks : Array[ExcerptBlock] = []
  let mut total_chars = 0
  let mut truncated = win_end < te
  let mut any_rendered_focus = false
  for idx in win_start..<=win_end {
    if blocks.length() >= MaxExcerptBlocks || total_chars >= MaxDocumentChars {
      truncated = true
      break
    }
    let is_target = idx >= ts && idx <= te
    let active_focus = if is_target { focus } else { None }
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
      CodeSnippet(runs~) => {
        let (r, m, c) = apply_focus_to_runs(runs, active_focus, max_chars=limit)
        truncated = truncated || c
        total_chars += flatten_runs(r).length()
        (CodeSnippet(runs=r), m)
      }
      DocTable(headers~, rows~, ..) => {
        let t_row = if is_target { table_row } else { None }
        let t_col = if is_target { table_col } else { None }
        let (windowed, was_capped) = window_doc_table_rows(rows, t_row)
        truncated = truncated || was_capped
        let m = doc_table_has_rendered_focus(
          headers, windowed, t_row, t_col, active_focus,
        )
        let mut table_chars = 0
        for h in headers {
          table_chars += h.length()
        }
        for pair in windowed {
          for cell in pair.1 {
            table_chars += cell.length()
            if table_chars >= 600 {
              break
            }
          }
          if table_chars >= 600 {
            break
          }
        }
        total_chars += table_chars.min(600)
        (
          DocTable(
            headers~,
            rows=windowed,
            target_row=t_row,
            target_col=t_col,
            focus=if m { active_focus } else { None },
          ),
          m,
        )
      }
      Ellipsis => (Ellipsis, false)
    }
    if matched {
      any_rendered_focus = true
    }
    let target = if plain_when_unfocused { matched } else { is_target }
    blocks.push({ kind, target, has_focus: matched, })
  }
  if truncated {
    blocks.push({ kind: Ellipsis, target: false, has_focus: false, })
  }
  {
    inner: Document(
      blocks~,
      location~,
      truncated~,
      focus_matched=any_rendered_focus,
      open_override~,
    ),
  }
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
/// Prioritizes the target range within `MaxSheetRows`/`MaxSheetCols` before
/// allocating remaining budget to surrounding context.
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
  let safe_max_r = max_r.max(1)
  let safe_max_c = max_c.max(1)
  let sr1 = r1.clamp(min=1, max=safe_max_r)
  let sr2 = r2.clamp(min=sr1, max=safe_max_r)
  let sc1 = c1.clamp(min=1, max=safe_max_c)
  let sc2 = c2.clamp(min=sc1, max=safe_max_c)
  let target_rows = (sr2 - sr1 + 1).min(MaxSheetRows)
  let target_cols = (sc2 - sc1 + 1).min(MaxSheetCols)
  let extra_r = MaxSheetRows - target_rows
  let extra_c = MaxSheetCols - target_cols
  let mut row_lo = (sr1 - ctx.min(extra_r / 2 + extra_r % 2)).max(1)
  let mut row_hi = (sr1 + target_rows - 1 + ctx.min(extra_r - (sr1 - row_lo))).min(
    safe_max_r,
  )
  let col_lo = (sc1 - ctx.min(extra_c / 2 + extra_c % 2)).max(1)
  let col_hi = (sc1 + target_cols - 1 + ctx.min(extra_c - (sc1 - col_lo))).min(
    safe_max_c,
  )
  let row_has_val = (r : Int32) => {
    if r < 1 || r > safe_max_r || col_lo > col_hi {
      return false
    }
    for c in col_lo..<=col_hi {
      if !cell_at(r, c).trim().is_empty() {
        return true
      }
    }
    false
  }
  while row_lo < sr1 && row_lo <= row_hi && !row_has_val(row_lo) {
    row_lo += 1
  }
  while row_hi > sr2 && row_hi >= row_lo && !row_has_val(row_hi) {
    row_hi -= 1
  }
  let include_header = row_lo > 1 && row_has_val(1)
  let row_nums : Array[Int32] = []
  if include_header {
    row_nums.push(1)
  }
  if row_lo <= row_hi {
    for r in row_lo..<=row_hi {
      row_nums.push(r)
    }
  }
  let col_headers : Array[String] = []
  if col_lo <= col_hi {
    for c in col_lo..<=col_hi {
      col_headers.push(
        @mbtexcel.column_number_to_name(c) catch {
          _ => c.to_string()
        },
      )
    }
  }
  let mut any_focus = false
  let rows : Array[SheetRow] = []
  for idx, r in row_nums {
    let cells : Array[SheetCell] = []
    if col_lo <= col_hi {
      for c in col_lo..<=col_hi {
        let val = cell_at(r, c)
        let is_target = r >= sr1 && r <= sr2 && c >= sc1 && c <= sc2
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
    }
    rows.push({
      row_number: r,
      is_header: r == 1 || (idx == 0 && r == row_lo && row_lo < sr1),
      cells,
      ellipsis_before: idx == 1 && include_header && row_lo > 2,
    })
  }
  {
    inner: Sheet(
      sheet_name~,
      col_headers~,
      rows~,
      location~,
      truncated=row_hi < sr2 || col_hi < sc2,
      focus_matched=any_focus,
    ),
  }
}
