// Option B coarse in-block focus matching (`focus: phrase` or `focus: start .. end`)
// with whitespace normalization, UTF-16 boundary safety, rich run preservation,
// and intra-paragraph `…` elision for long paragraphs.

///|
priv struct NormalizedMap {
  text : String
  starts : Array[Int32]
  ends : Array[Int32]
}

///|
fn build_normalized_map(source : String) -> NormalizedMap {
  let out = StringBuilder()
  let starts : Array[Int32] = []
  let ends : Array[Int32] = []
  let mut pos = 0
  let mut pending_ws_start : Int32? = None
  let mut pending_ws_end = 0
  let mut started = false
  for ch in source {
    let width = char_utf16_len(ch)
    let next_pos = pos + width
    if ch is (' ' | '\t' | '\r' | '\n' | '\u{00A0}') {
      if started {
        if pending_ws_start is None {
          pending_ws_start = Some(pos)
        }
        pending_ws_end = next_pos
      }
    } else {
      if pending_ws_start is Some(ws_start) {
        out.write_char(' ')
        starts.push(ws_start)
        ends.push(pending_ws_end)
        pending_ws_start = None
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
  { text: out.to_string(), starts, ends, }
}

///|
fn find_normalized_range(
  haystack : String,
  needle : String,
  from~ : Int32 = 0,
) -> (Int32, Int32)? {
  guard !needle.is_empty() && from >= 0 && from <= haystack.length() else {
    return None
  }
  let view = haystack.exact_view(start=from)
  match view.find(needle) {
    Some(offset) => {
      let start = from + offset
      Some((start, start + needle.length()))
    }
    None => {
      let lower_hay = ascii_lower(haystack)
      let lower_needle = ascii_lower(needle)
      match lower_hay.exact_view(start=from).find(lower_needle) {
        Some(offset) => {
          let start = from + offset
          Some((start, start + lower_needle.length()))
        }
        None => None
      }
    }
  }
}

///|
/// Match an Option B `FocusSpec` against `source`, returning the original
/// UTF-16 `[start, end)` range inside `source` when found.
pub fn match_focus_span(
  source : String,
  focus : @workspace_file_ref.FocusSpec,
) -> (Int32, Int32)? {
  let norm = build_normalized_map(source)
  guard !norm.text.is_empty() else { return None }
  let matched = match focus {
    Exact(phrase) => {
      let needle = normalize_ws(phrase)
      find_normalized_range(norm.text, needle)
    }
    Span(start~, end~) => {
      let start_needle = normalize_ws(start)
      let end_needle = normalize_ws(end)
      match find_normalized_range(norm.text, start_needle) {
        Some((s_start, s_end)) =>
          match find_normalized_range(norm.text, end_needle, from=s_end) {
            Some((_, e_end)) => Some((s_start, e_end))
            None =>
              // Allow overlapping/adjacent start & end phrases as fallback.
              match find_normalized_range(norm.text, end_needle, from=s_start) {
                Some((_, e_end)) if e_end > s_start => Some((s_start, e_end))
                _ => None
              }
          }
        None => None
      }
    }
  }
  match matched {
    Some((norm_start, norm_end)) if norm_start >= 0 &&
      norm_end > norm_start &&
      norm_end <= norm.starts.length() => {
      let orig_start = norm.starts[norm_start]
      let orig_end = norm.ends[norm_end - 1]
      if orig_end > orig_start {
        Some((orig_start, orig_end))
      } else {
        None
      }
    }
    _ => None
  }
}

///|
fn flatten_runs_text(runs : Array[InlineRun]) -> String {
  let out = StringBuilder()
  for run in runs {
    out.write_string(run.text)
  }
  out.to_string()
}

///|
fn snap_window_start(text : String, raw : Int32) -> Int32 {
  let pos = safe_utf16_boundary(text, raw)
  if pos <= 0 {
    return 0
  }
  // Nudge forward slightly to a word boundary if one is close by.
  let limit = if pos + 24 < text.length() { pos + 24 } else { text.length() }
  let mut cursor = pos
  while cursor < limit {
    let unit = text.code_unit_at(cursor).to_int()
    if is_word_break_char(unit) {
      let after = safe_utf16_boundary(text, cursor + 1)
      if after < text.length() {
        return after
      }
      break
    }
    cursor += 1
  }
  pos
}

///|
fn snap_window_end(text : String, raw : Int32) -> Int32 {
  let pos = safe_utf16_boundary(text, raw)
  if pos >= text.length() {
    return text.length()
  }
  let floor = if pos > 24 { pos - 24 } else { 0 }
  let mut cursor = pos
  while cursor > floor {
    let unit = text.code_unit_at(cursor - 1).to_int()
    if is_word_break_char(unit) {
      return safe_utf16_boundary(text, cursor)
    }
    cursor -= 1
  }
  pos
}

///|
/// Slice rich `InlineRun`s to UTF-16 window `[win_start, win_end)`, optionally
/// marking `[hl_start, hl_end)` with `highlight = true` and prepending/appending
/// ellipsis runs when clipped.
fn project_runs(
  runs : Array[InlineRun],
  win_start : Int32,
  win_end : Int32,
  hl_range : (Int32, Int32)?,
  prefix_ellipsis~ : Bool,
  suffix_ellipsis~ : Bool,
) -> Array[InlineRun] {
  let out : Array[InlineRun] = []
  if prefix_ellipsis {
    out.push(InlineRun::plain("… "))
  }
  let mut offset = 0
  for run in runs {
    let run_len = run.text.length()
    let run_start = offset
    let run_end = offset + run_len
    offset = run_end
    if run_len == 0 || run_end <= win_start || run_start >= win_end {
      continue
    }
    let seg_start = if run_start < win_start { win_start } else { run_start }
    let seg_end = if run_end > win_end { win_end } else { run_end }
    match hl_range {
      Some((hl_start, hl_end)) if hl_end > seg_start && hl_start < seg_end => {
        let mid_start = if hl_start > seg_start { hl_start } else { seg_start }
        let mid_end = if hl_end < seg_end { hl_end } else { seg_end }
        if mid_start > seg_start {
          let s = safe_utf16_boundary(run.text, seg_start - run_start)
          let e = safe_utf16_boundary(run.text, mid_start - run_start)
          if e > s {
            out.push({
              ..run,
              text: run.text.exact_view(start=s, end=e).to_owned(),
              highlight: false,
            })
          }
        }
        if mid_end > mid_start {
          let s = safe_utf16_boundary(run.text, mid_start - run_start)
          let e = safe_utf16_boundary(run.text, mid_end - run_start)
          if e > s {
            out.push({
              ..run,
              text: run.text.exact_view(start=s, end=e).to_owned(),
              highlight: true,
            })
          }
        }
        if seg_end > mid_end {
          let s = safe_utf16_boundary(run.text, mid_end - run_start)
          let e = safe_utf16_boundary(run.text, seg_end - run_start)
          if e > s {
            out.push({
              ..run,
              text: run.text.exact_view(start=s, end=e).to_owned(),
              highlight: false,
            })
          }
        }
      }
      _ => {
        let s = safe_utf16_boundary(run.text, seg_start - run_start)
        let e = safe_utf16_boundary(run.text, seg_end - run_start)
        if e > s {
          out.push({
            ..run,
            text: run.text.exact_view(start=s, end=e).to_owned(),
          })
        }
      }
    }
  }
  if suffix_ellipsis {
    out.push(InlineRun::plain(" …"))
  }
  out
}

///|
/// Apply an optional Option B `FocusSpec` and max-character elision window to
/// rich inline runs. Returns `(projected_runs, focus_matched, was_clipped)`.
pub fn apply_focus_to_runs(
  runs : Array[InlineRun],
  focus : @workspace_file_ref.FocusSpec?,
  max_chars~ : Int32 = MaxParagraphChars,
) -> (Array[InlineRun], Bool, Bool) {
  let plain = flatten_runs_text(runs)
  let total_len = plain.length()
  if total_len == 0 {
    return ([], false, false)
  }
  match focus.bind(spec => match_focus_span(plain, spec)) {
    Some((hl_start, hl_end)) => {
      if total_len <= max_chars {
        return (
          project_runs(
            runs,
            0,
            total_len,
            Some((hl_start, hl_end)),
            prefix_ellipsis=false,
            suffix_ellipsis=false,
          ),
          true,
          false,
        )
      }
      // Center a bounded context window around the focused span with `…` elision.
      let raw_start = if hl_start > FocusContextChars {
        hl_start - FocusContextChars
      } else {
        0
      }
      let win_start = if raw_start > 0 {
        let snapped = snap_window_start(plain, raw_start)
        if snapped > hl_start {
          hl_start
        } else {
          snapped
        }
      } else {
        0
      }
      let desired_end = hl_end + FocusContextChars
      let max_window_end = win_start + max_chars
      let capped_end = if desired_end > max_window_end &&
        max_window_end > hl_end {
        max_window_end
      } else if desired_end > hl_start + max_chars {
        hl_start + max_chars
      } else {
        desired_end
      }
      let win_end = if capped_end < total_len {
        let snapped = snap_window_end(plain, capped_end)
        if snapped < hl_end && hl_end <= total_len {
          let bound = if hl_start + max_chars < total_len {
            safe_utf16_boundary(plain, hl_start + max_chars)
          } else {
            hl_end
          }
          if bound > snapped {
            bound
          } else {
            snapped
          }
        } else {
          snapped
        }
      } else {
        total_len
      }
      let prefix_ellipsis = win_start > 0
      let suffix_ellipsis = win_end < total_len
      (
        project_runs(
          runs,
          win_start,
          win_end,
          Some((hl_start, hl_end)),
          prefix_ellipsis~,
          suffix_ellipsis~,
        ),
        true,
        prefix_ellipsis || suffix_ellipsis,
      )
    }
    None => {
      if total_len <= max_chars {
        return (runs, false, false)
      }
      let win_end = snap_window_end(plain, max_chars)
      (
        project_runs(
          runs,
          0,
          win_end,
          None,
          prefix_ellipsis=false,
          suffix_ellipsis=true,
        ),
        false,
        true,
      )
    }
  }
}

///|
/// Apply an optional Option B `FocusSpec` to plain text (e.g. a code line or cell).
pub fn apply_focus_to_text(
  text : String,
  focus : @workspace_file_ref.FocusSpec?,
  max_chars~ : Int32 = MaxParagraphChars,
) -> (Array[InlineRun], Bool, Bool) {
  apply_focus_to_runs([InlineRun::plain(text)], focus, max_chars~)
}
