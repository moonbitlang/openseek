///|
// language = javascript
extern "js" fn js_to_lower(text : String) -> String =
  #|text => text.toLowerCase()

///|
/// Case-insensitive literal substring matcher over 1-based UTF-16 `TextModel`
/// lines. Handles Unicode case-folding length expansion safely without
/// splitting surrogate pairs.
pub fn find_literal_ranges_in_lines(
  lines : ArrayView[String],
  query : String,
  max_matches~ : Int32 = 5000,
) -> Array[@base_common.Range] {
  if query.is_empty() || max_matches <= 0 {
    return []
  }
  let needle_buf = StringBuilder()
  for ch in query {
    needle_buf.write_string(js_to_lower(ch.to_string()))
  }
  let needle = needle_buf.to_string()
  if needle.is_empty() {
    return []
  }
  let needle_len = needle.length()
  let ranges : Array[@base_common.Range] = []
  for line_idx in 0..<lines.length() {
    if ranges.length() >= max_matches {
      break
    }
    let line = lines[line_idx]
    if line.is_empty() {
      continue
    }
    let line_number = line_idx + 1
    let lower = js_to_lower(line)
    if lower.length() == line.length() {
      let mut from = 0
      while ranges.length() < max_matches && from <= lower.length() - needle_len {
        match lower[from:].find(needle) {
          Some(rel) => {
            let hit = from + rel
            ranges.push(
              @base_common.Range(
                line_number,
                hit + 1,
                line_number,
                hit + needle_len + 1,
              ),
            )
            from = hit + needle_len
          }
          None => break
        }
      }
    } else {
      let folded_buf = StringBuilder()
      let starts : Array[Int32] = []
      let ends : Array[Int32] = []
      let mut raw_offset = 0
      for ch in line {
        let ch_str = ch.to_string()
        let next_raw = raw_offset + ch_str.length()
        let piece = js_to_lower(ch_str)
        for _ in 0..<piece.length() {
          starts.push(raw_offset)
          ends.push(next_raw)
        }
        folded_buf.write_string(piece)
        raw_offset = next_raw
      }
      let folded = folded_buf.to_string()
      let mut from = 0
      while ranges.length() < max_matches &&
            from <= folded.length() - needle_len {
        match folded[from:].find(needle) {
          Some(rel) => {
            let hit = from + rel
            let start_raw = starts[hit]
            let end_raw = ends[hit + needle_len - 1]
            ranges.push(
              @base_common.Range(
                line_number,
                start_raw + 1,
                line_number,
                end_raw + 1,
              ),
            )
            from = hit + needle_len
          }
          None => break
        }
      }
    }
  }
  ranges
}

///|
/// Pick the first match at or after `anchor` so typing in Find reveals the
/// nearest match in the reader's current viewport rather than jumping to line 1.
pub fn nearest_match_index(
  ranges : ArrayView[@base_common.Range],
  anchor : @base_common.Position,
) -> Int32 {
  for i in 0..<ranges.length() {
    let r = ranges[i]
    if r.start_line_number > anchor.line_number ||
      (
        r.start_line_number == anchor.line_number &&
        r.start_column >= anchor.column
      ) {
      return i
    }
  }
  0
}

///|
pub fn find_match_decoration(
  range : @base_common.Range,
  active~ : Bool,
) -> @model.ModelDeltaDecoration {
  {
    range,
    options: @model.ModelDecorationOptions(
      if active {
        "findMatch currentFindMatch"
      } else {
        "findMatch"
      },
      inline_class_name=if active {
        "findMatchInline currentFindMatchInline"
      } else {
        "findMatchInline"
      },
      z_index=if active { 20 } else { 11 },
      show_if_collapsed=true,
      stickiness=@model.NeverGrowsWhenTypingAtEdges,
      description=if active {
        "editor-find-current-match"
      } else {
        "editor-find-match"
      },
    ),
  }
}

///|
fn CodeEditorWidget::reset_find_state(self : CodeEditorWidget) -> Unit {
  self.find_decoration_ids = []
  self.find_query = ""
  self.find_active_index = -1
}

///|
pub fn CodeEditorWidget::find_anchor_position(
  self : CodeEditorWidget,
) -> @base_common.Position {
  let has_viewport = self.get_layout_info().height > 0.0
  let visible = if has_viewport { self.get_visible_ranges() } else { [] }
  match (self.get_position(), visible) {
    (Some(pos), []) => pos
    (Some(pos), [first, ..]) => {
      let in_viewport = visible
        .iter()
        .any(r => {
          pos.line_number >= r.start_line_number &&
          pos.line_number <= r.end_line_number
        })
      if in_viewport {
        pos
      } else {
        @base_common.Position(first.start_line_number, first.start_column)
      }
    }
    (None, [first, ..]) =>
      @base_common.Position(first.start_line_number, first.start_column)
    (None, []) => @base_common.Position(1, 1)
  }
}

///|
pub fn CodeEditorWidget::clear_find(self : CodeEditorWidget) -> Unit {
  if !self.disposed && !self.find_decoration_ids.is_empty() {
    let _ = self.delta_decorations(self.find_decoration_ids, [])
  }
  self.reset_find_state()
}

///|
pub fn CodeEditorWidget::find_selection_seed(
  self : CodeEditorWidget,
) -> String? {
  guard !self.disposed &&
    self.get_model() is Some(model) &&
    self.get_selection() is Some(selection) &&
    !selection.is_empty() else {
    return None
  }
  let start = selection.start()
  let end = selection.end()
  guard start.line_number == end.line_number else { return None }
  let text = model.get_value_in_range(
    @base_common.Range(
      start.line_number,
      start.column,
      end.line_number,
      end.column,
    ),
  )
  if text.is_empty() ||
    text.length() > 200 ||
    text.contains("\n") ||
    text.contains("\r") {
    None
  } else {
    Some(text)
  }
}

///|
fn CodeEditorWidget::apply_find_ranges(
  self : CodeEditorWidget,
  ranges : Array[@base_common.Range],
  idx : Int32,
  scroll~ : Bool,
) -> (Int32, Int32) {
  let total = ranges.length()
  if total <= 0 {
    self.find_decoration_ids = self.delta_decorations(
      self.find_decoration_ids,
      [],
    )
    self.find_active_index = -1
    return (0, 0)
  }
  let clamped = (idx % total + total) % total
  let decorations = ranges.mapi((i, range) => {
    find_match_decoration(range, active=i == clamped)
  })
  self.find_decoration_ids = self.delta_decorations(
    self.find_decoration_ids,
    decorations,
  )
  self.find_active_index = clamped
  if scroll {
    let active = ranges[clamped]
    self.set_position(active.get_start_position(), source="find")
    self.reveal_range_in_center_if_outside_viewport(active)
  }
  (clamped + 1, total)
}

///|
pub fn CodeEditorWidget::find(
  self : CodeEditorWidget,
  query : String,
  scroll~ : Bool = true,
) -> (Int32, Int32) {
  if self.disposed || query.is_empty() {
    self.clear_find()
    return (0, 0)
  }
  guard self.get_model() is Some(model) else {
    self.clear_find()
    return (0, 0)
  }
  let ranges = find_literal_ranges_in_lines(model.get_lines_content(), query)
  let total = ranges.length()
  if total <= 0 {
    self.find_query = query
    return self.apply_find_ranges([], 0, scroll=false)
  }
  let idx = if !scroll &&
    query == self.find_query &&
    self.find_active_index >= 0 {
    self.find_active_index.clamp(min=0, max=total - 1)
  } else {
    nearest_match_index(ranges, self.find_anchor_position())
  }
  self.find_query = query
  self.apply_find_ranges(ranges, idx, scroll~)
}

///|
pub fn CodeEditorWidget::find_next(
  self : CodeEditorWidget,
  backward~ : Bool = false,
) -> (Int32, Int32) {
  guard !self.disposed &&
    !self.find_query.is_empty() &&
    self.get_model() is Some(model) else {
    return (0, 0)
  }
  let ranges = find_literal_ranges_in_lines(
    model.get_lines_content(),
    self.find_query,
  )
  let total = ranges.length()
  if total <= 0 {
    return self.apply_find_ranges([], 0, scroll=false)
  }
  let base = if self.find_active_index >= 0 && self.find_active_index < total {
    self.find_active_index
  } else {
    nearest_match_index(ranges, self.find_anchor_position())
  }
  let delta = if backward { -1 } else { 1 }
  self.apply_find_ranges(ranges, base + delta, scroll=true)
}
