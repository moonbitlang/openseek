// Shared excerpt AST types, Option B coarse focus matching, intra-paragraph
// elision, and unified document-block window slicing (used by DOCX, PPTX, PDF,
// and Markdown so context/focus/truncation logic lives in one place).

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
pub fn InlineRun::plain(text : String, highlight~ : Bool = false) -> InlineRun {
  {
    text,
    bold: false,
    italic: false,
    underline: false,
    strike: false,
    code: false,
    syntax_class: None,
    highlight,
  }
}

///|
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
#derive(Eq)
pub(all) enum ExcerptPayload {
  TextPayload(String)
  BinaryPayload(data_base64~ : String, media_type~ : String)
}

///|
/// Intermediate un-sliced document block shared across DOCX, PPTX, PDF, and Markdown.
priv enum RawDocBlock {
  RawHeading(level~ : Int32, runs~ : Array[InlineRun])
  RawParagraph(runs~ : Array[InlineRun], bullet~ : String?)
  RawQuote(runs~ : Array[InlineRun])
  RawCode(language~ : String, code~ : String)
  RawTable(headers~ : Array[String], rows~ : Array[Array[String]])
}

///|
fn RawDocBlock::plain_text(self : RawDocBlock) -> String {
  match self {
    RawHeading(runs~, ..) | RawParagraph(runs~, ..) | RawQuote(runs~) =>
      flatten_runs(runs)
    RawCode(code~, ..) => code
    RawTable(headers~, rows~) => {
      let parts : Array[String] = []
      if !headers.is_empty() {
        parts.push(headers.join(" "))
      }
      for row in rows {
        parts.push(row.join(" "))
      }
      parts.join(" ")
    }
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
fn is_word_break(unit : Int32) -> Bool {
  unit
  is (0x20
  | 0x09
  | 0x0A
  | 0x0D
  | 0x2C
  | 0x2E
  | 0x3B
  | 0x3A
  | 0x3001
  | 0x3002
  | 0xFF0C
  | 0xFF1B)
}

///|
fn snap_start(text : String, raw : Int32) -> Int32 {
  let pos = safe_utf16(text, raw)
  if pos <= 0 {
    return 0
  }
  let limit = (pos + 24).min(text.length())
  for cursor = pos; cursor < limit; cursor = cursor + 1 {
    if is_word_break(text.code_unit_at(cursor).to_int()) {
      let after = safe_utf16(text, cursor + 1)
      if after < text.length() {
        return after
      }
      break
    }
  }
  pos
}

///|
fn snap_end(text : String, raw : Int32) -> Int32 {
  let pos = safe_utf16(text, raw)
  if pos >= text.length() {
    return text.length()
  }
  let floor = (pos - 24).max(0)
  for cursor = pos; cursor > floor; cursor = cursor - 1 {
    if is_word_break(text.code_unit_at(cursor - 1).to_int()) {
      let boundary = safe_utf16(text, cursor)
      if boundary > 0 {
        return boundary
      }
      break
    }
  }
  pos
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
    let next_pos = pos + width
    if ch is (' ' | '\t' | '\r' | '\n' | '\u{00A0}') {
      if started {
        if ws_start is None {
          ws_start = Some(pos)
        }
        ws_end = next_pos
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
        ends.push(next_pos)
      }
      started = true
    }
    pos = next_pos
  }
  let norm = out.to_string()
  guard !norm.is_empty() else { return None }
  let find_in = (needle : String, from : Int32) => {
    guard !needle.is_empty() && from >= 0 && from <= norm.length() else {
      return None
    }
    match norm.exact_view(start=from).find(needle) {
      Some(off) => Some((from + off, from + off + needle.length()))
      None =>
        match norm.to_lower().exact_view(start=from).find(needle.to_lower()) {
          Some(off) => Some((from + off, from + off + needle.length()))
          None => None
        }
    }
  }
  let found = match focus {
    Exact(phrase) => find_in(normalize_ws(phrase), 0)
    Span(start~, end~) => {
      let s_needle = normalize_ws(start)
      let e_needle = normalize_ws(end)
      match find_in(s_needle, 0) {
        Some((s0, s1)) =>
          match find_in(e_needle, s1) {
            Some((_, e1)) => Some((s0, e1))
            None =>
              match find_in(e_needle, s0) {
                Some((_, e1)) if e1 > s0 => Some((s0, e1))
                _ => None
              }
          }
        None => None
      }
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
  hl_start : Int32?,
  hl_end : Int32?,
  prefix_ellipsis : Bool,
  suffix_ellipsis : Bool,
) -> Array[InlineRun] {
  let result : Array[InlineRun] = []
  if prefix_ellipsis {
    result.push(InlineRun::plain("… "))
  }
  let push_slice = (run : InlineRun, s : Int32, e : Int32, hl : Bool) => {
    if e > s {
      let piece = slice_utf16(run.text, s, e)
      if !piece.is_empty() {
        result.push({ ..run, text: piece, highlight: run.highlight || hl, })
      }
    }
  }
  let mut cursor = 0
  for run in runs {
    let rlen = run.text.length()
    let rs = cursor
    let re = cursor + rlen
    cursor = re
    let ov_s = rs.max(win_start)
    let ov_e = re.min(win_end)
    if ov_e <= ov_s {
      continue
    }
    match (hl_start, hl_end) {
      (Some(hs), Some(he)) if he > ov_s && hs < ov_e => {
        let a = hs.max(ov_s)
        let b = he.min(ov_e)
        push_slice(run, ov_s - rs, a - rs, false)
        push_slice(run, a - rs, b - rs, true)
        push_slice(run, b - rs, ov_e - rs, false)
      }
      _ => push_slice(run, ov_s - rs, ov_e - rs, false)
    }
  }
  if suffix_ellipsis {
    result.push(InlineRun::plain(" …"))
  }
  result
}

///|
/// Apply an optional Option B focus highlight and bounded intra-paragraph `…`
/// elision to rich inline runs, preserving bold/italic/code/syntax formatting.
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
          slice_runs_window(runs, 0, total, Some(hs), Some(he), false, false),
          true,
          false,
        )
      } else {
        let span_len = he - hs
        let pad = ((max_chars - span_len) / 2).max(40)
        let mut ws = (hs - pad).max(0)
        let mut we = (he + pad).min(total)
        if ws > 0 {
          ws = snap_start(plain, ws).min(hs)
        }
        if we < total {
          we = snap_end(plain, we).max(he)
        }
        (
          slice_runs_window(
            runs,
            ws,
            we,
            Some(hs),
            Some(he),
            ws > 0,
            we < total,
          ),
          true,
          ws > 0 || we < total,
        )
      }
    None =>
      if total <= max_chars {
        (runs, false, false)
      } else {
        let we = snap_end(plain, max_chars)
        (slice_runs_window(runs, 0, we, None, None, false, true), false, true)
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
/// Unified context-window, Option B focus matching, and truncation slicer
/// shared by DOCX, PPTX, PDF, and Markdown extractors.
fn slice_doc_blocks(
  items : Array[RawDocBlock],
  target_start : Int32,
  target_end : Int32,
  ctx : Int32,
  focus : @workspace_file_ref.FocusSpec?,
  resolved_location~ : String?,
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
    let effective_target = if plain_when_unfocused && !any_focus {
      false
    } else if plain_when_unfocused && any_focus {
      match active_focus {
        Some(spec) => match_focus_span(items[idx].plain_text(), spec) is Some(_)
        None => false
      }
    } else {
      is_target
    }
    match items[idx] {
      RawHeading(level~, runs~) => {
        let (out_runs, matched, clipped) = apply_focus_to_runs(
          runs,
          active_focus,
          max_chars=limit,
        )
        truncated = truncated || clipped
        total_chars += flatten_runs(out_runs).length()
        blocks.push(
          Heading(
            level~,
            runs=out_runs,
            target=effective_target,
            has_focus=matched,
          ),
        )
      }
      RawParagraph(runs~, bullet~) => {
        let (out_runs, matched, clipped) = apply_focus_to_runs(
          runs,
          active_focus,
          max_chars=limit,
        )
        truncated = truncated || clipped
        total_chars += flatten_runs(out_runs).length()
        blocks.push(
          Paragraph(
            runs=out_runs,
            bullet~,
            target=effective_target,
            has_focus=matched,
          ),
        )
      }
      RawQuote(runs~) => {
        let (out_runs, matched, clipped) = apply_focus_to_runs(
          runs,
          active_focus,
          max_chars=limit,
        )
        truncated = truncated || clipped
        total_chars += flatten_runs(out_runs).length()
        blocks.push(
          Quote(runs=out_runs, target=effective_target, has_focus=matched),
        )
      }
      RawCode(language~, code~) => {
        let clipped = code.length() > limit
        let body = if clipped {
          "\{slice_utf16(code, 0, limit)}…"
        } else {
          code
        }
        truncated = truncated || clipped
        total_chars += body.length()
        blocks.push(
          CodeSnippet(
            language~,
            code=body,
            target=effective_target,
            has_focus=false,
          ),
        )
      }
      RawTable(headers~, rows~) => {
        let capped_rows = if rows.length() > 8 {
          truncated = true
          rows[:8].to_owned()
        } else {
          rows
        }
        let has_focus = match active_focus {
          Some(spec) =>
            match_focus_span(items[idx].plain_text(), spec) is Some(_)
          None => false
        }
        total_chars += items[idx].plain_text().length().min(600)
        blocks.push(
          DocTable(
            headers~,
            rows=capped_rows,
            target=effective_target,
            target_row=if is_target { table_row } else { None },
            target_col=if is_target { table_col } else { None },
            has_focus~,
            focus=active_focus,
          ),
        )
      }
    }
  }
  if truncated {
    blocks.push(Ellipsis("…"))
  }
  Document(blocks~, resolved_location~, truncated~, focus_matched=any_focus)
}
