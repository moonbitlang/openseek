///|
#derive(Eq, Debug)
pub(all) enum PreviewFindSurface {
  ViewerModel
  LineDiffModel
  DomContainer(String)
  OfficeInput
}

///|
/// Identify the searchable preview surface currently displayed on screen, paired
/// with a stable scope token so switching documents or view modes automatically
/// invalidates an earlier Find session.
pub fn active_find_surface(
  state : State,
  ctx : Ctx,
) -> (PreviewFindSurface, String)? {
  guard ctx.panel_open && !(ctx.narrow && state.tree_open) else { return None }
  if ctx.active_history_diff is Some(diff) {
    guard history_diff_loaded(state, ctx) else { return None }
    let key = history_diff_key(diff)
    if moon_diff_ready(state, ctx) && state.review_diff_mode != ReviewDiffLine {
      return Some(
        (
          DomContainer(SemanticReviewHostId),
          "semantic:history:\{key}:\{Repr(state.review_diff_mode)}:\{state.review_diff_ignore_comments}:\{state.review_diff_ignore_tests}",
        ),
      )
    }
    let split = state.review_diff_layout == ReviewSideBySide
    return Some((LineDiffModel, "diff:history:\{key}:\{split}"))
  }
  guard ctx.active_file is Some(path) && state.docs.get(path) is Some(doc) else {
    return None
  }
  let path_key = path.to_string()
  if doc.uses_diff_surface() {
    guard full_diff_ready(state, ctx) else { return None }
    if moon_diff_ready(state, ctx) && state.review_diff_mode != ReviewDiffLine {
      return Some(
        (
          DomContainer(SemanticReviewHostId),
          "semantic:\{path_key}:\{Repr(state.review_diff_mode)}:\{state.review_diff_ignore_comments}:\{state.review_diff_ignore_tests}",
        ),
      )
    }
    let split = state.review_diff_layout == ReviewSideBySide
    return Some((LineDiffModel, "diff:\{path_key}:\{split}"))
  }
  match doc.state {
    TabOffice(..) => Some((OfficeInput, "office:\{path_key}"))
    TabPdf(document~, ..) =>
      if document.status is PdfReady {
        Some((OfficeInput, "pdf:\{path_key}"))
      } else {
        None
      }
    TabLoaded(..) =>
      if uses_mbti_diagram_surface(state, ctx) ||
        uses_package_diagram_surface(state, ctx) {
        None
      } else if uses_markdown_presentation(doc.name) &&
        !markdown_source_selected(state, path, doc) {
        Some((DomContainer(MarkdownViewerHostId), "md:\{path_key}"))
      } else {
        Some((ViewerModel, "code:\{path_key}"))
      }
    TabDeleted | TabReadFailed(_) =>
      if doc.review is Some({ baseline: ReviewContent(_), .. }) {
        if uses_markdown_presentation(doc.name) &&
          !markdown_source_selected(state, path, doc) {
          Some((DomContainer(MarkdownViewerHostId), "md-head:\{path_key}"))
        } else {
          Some((ViewerModel, "code-head:\{path_key}"))
        }
      } else {
        None
      }
    TabImage(..) | TabBinary | TabOversized | TabLoading | TabUnavailable(_) =>
      None
  }
}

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
) -> Array[@common.Range] {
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
  let ranges : Array[@common.Range] = []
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
              @common.Range(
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
              @common.Range(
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
pub fn preview_selection_seed(surface : PreviewFindSurface) -> String? {
  match surface {
    ViewerModel => {
      guard mounted_viewer() is Some(viewer) &&
        viewer.get_model() is Some(model) &&
        viewer.get_selection() is Some(selection) &&
        !selection.is_empty() else {
        return None
      }
      let start = selection.start()
      let end = selection.end()
      guard start.line_number == end.line_number else { return None }
      let text = model.get_value_in_range(
        @common.Range(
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
    LineDiffModel | DomContainer(_) | OfficeInput => None
  }
}

///|
fn find_match_decoration(
  range : @common.Range,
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
        "page-find-current-match"
      } else {
        "page-find-match"
      },
    ),
  }
}

///|
fn clear_viewer_find_decorations() -> Unit {
  if viewer_state.find_highlights is Some(collection) {
    collection.clear()
  }
}

///|
fn clear_diff_find_decorations() -> Unit {
  if viewer_state.diff_editor is Some(diff_editor) {
    if !viewer_state.diff_original_find_ids.is_empty() {
      viewer_state.diff_original_find_ids = diff_editor.delta_pane_decorations(
        original=true,
        viewer_state.diff_original_find_ids,
        [],
      )
    }
    if !viewer_state.diff_modified_find_ids.is_empty() {
      viewer_state.diff_modified_find_ids = diff_editor.delta_pane_decorations(
        original=false,
        viewer_state.diff_modified_find_ids,
        [],
      )
    }
  } else {
    viewer_state.diff_original_find_ids = []
    viewer_state.diff_modified_find_ids = []
  }
}

///|
pub fn clear_preview_model_find(restore_focus~ : Bool = false) -> Unit {
  clear_viewer_find_decorations()
  clear_diff_find_decorations()
  if restore_focus {
    match active_editor_surface() {
      Some(CodeEditorSurface) =>
        if mounted_viewer() is Some(viewer) {
          viewer.focus()
        }
      Some(MarkdownEditorSurface) =>
        if mounted_markdown_viewer() is Some(viewer) {
          viewer.focus()
        }
      Some(DiffEditorSurface) =>
        if mounted_diff_editor() is Some(viewer) {
          viewer.focus()
        }
      Some(SemanticEditorSurface) | None => ()
    }
  }
}

///|
pub fn apply_preview_model_find(
  surface : PreviewFindSurface,
  query : String,
  target_index : Int32,
  scroll~ : Bool,
) -> (Int32, Int32) {
  if query.is_empty() {
    clear_viewer_find_decorations()
    clear_diff_find_decorations()
    return (0, 0)
  }
  match surface {
    ViewerModel => {
      clear_diff_find_decorations()
      guard mounted_viewer() is Some(viewer) &&
        viewer.get_model() is Some(model) else {
        clear_viewer_find_decorations()
        return (0, 0)
      }
      let ranges = find_literal_ranges_in_lines(
        model.get_lines_content(),
        query,
      )
      let total = ranges.length()
      if total <= 0 {
        clear_viewer_find_decorations()
        return (0, 0)
      }
      let idx = (target_index % total + total) % total
      let decorations = ranges.mapi((i, range) => {
        find_match_decoration(range, active=i == idx)
      })
      if viewer_state.find_highlights is Some(collection) {
        collection.set(decorations) |> ignore
      }
      if scroll {
        let active = ranges[idx]
        viewer.set_position(active.get_start_position(), source="find")
        viewer.reveal_range_in_center_if_outside_viewport(active)
      }
      (idx + 1, total)
    }
    LineDiffModel => {
      clear_viewer_find_decorations()
      guard mounted_diff_editor() is Some(diff_editor) &&
        diff_editor.get_model() is Some(diff_model) else {
        clear_diff_find_decorations()
        return (0, 0)
      }
      let mod_ranges = find_literal_ranges_in_lines(
        diff_model.modified.get_lines_content(),
        query,
      )
      let orig_ranges = if diff_editor.get_layout() is @viewer.SideBySide {
        let remaining = (5000 - mod_ranges.length()).max(0)
        find_literal_ranges_in_lines(
          diff_model.original.get_lines_content(),
          query,
          max_matches=remaining,
        )
      } else {
        []
      }
      let total = mod_ranges.length() + orig_ranges.length()
      if total <= 0 {
        clear_diff_find_decorations()
        return (0, 0)
      }
      let idx = (target_index % total + total) % total
      let active_in_modified = idx < mod_ranges.length()
      let mod_decorations = mod_ranges.mapi((i, range) => {
        find_match_decoration(range, active=active_in_modified && i == idx)
      })
      let orig_active_idx = idx - mod_ranges.length()
      let orig_decorations = orig_ranges.mapi((i, range) => {
        find_match_decoration(
          range,
          active=!active_in_modified && i == orig_active_idx,
        )
      })
      viewer_state.diff_modified_find_ids = diff_editor.delta_pane_decorations(
        original=false,
        viewer_state.diff_modified_find_ids,
        mod_decorations,
      )
      viewer_state.diff_original_find_ids = diff_editor.delta_pane_decorations(
        original=true,
        viewer_state.diff_original_find_ids,
        orig_decorations,
      )
      if scroll {
        if active_in_modified {
          diff_editor.reveal_pane_range_in_center_if_outside_viewport(
            original=false,
            mod_ranges[idx],
            source="find",
          )
        } else {
          diff_editor.reveal_pane_range_in_center_if_outside_viewport(
            original=true,
            orig_ranges[orig_active_idx],
            source="find",
          )
        }
      }
      (idx + 1, total)
    }
    DomContainer(_) | OfficeInput => {
      clear_viewer_find_decorations()
      clear_diff_find_decorations()
      (0, 0)
    }
  }
}

///|
// language = javascript
extern "js" fn focus_office_find_input_ffi() -> Unit =
  #|() => {
  #|  if (typeof document !== "object") return;
  #|  const input = document.querySelector(".office-viewer-find input");
  #|  if (!input) return;
  #|  input.focus({ preventScroll: true });
  #|  if (typeof input.select === "function") input.select();
  #|}

///|
pub fn focus_office_find_input() -> @cmd.Cmd {
  after_render_effect(() => focus_office_find_input_ffi())
}
