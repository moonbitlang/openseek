///|
#derive(Eq, Debug)
pub(all) enum PreviewFindSurface {
  CodeViewer(label~ : String, revision~ : String)
  LineDiffViewer(label~ : String, revision~ : String)
  PageDom(container_id~ : String, label~ : String, revision~ : String)
  OfficeToolbar
}

///|
/// Identify the active preview surface on screen, paired with a stable scope
/// key so document or presentation switches automatically invalidate an open
/// Find session.
pub fn active_find_surface(
  state : State,
  ctx : Ctx,
) -> (PreviewFindSurface, String)? {
  guard ctx.panel_open && !(ctx.narrow && state.tree_open) else { return None }
  if ctx.active_history_diff is Some(diff) {
    guard history_diff_loaded(state, ctx) else { return None }
    let key = history_diff_key(diff)
    let label = basename(diff.path)
    let revision = "history:\{state.history_generation}"
    if moon_diff_ready(state, ctx) && state.review_diff_mode != ReviewDiffLine {
      return Some(
        (
          PageDom(container_id=SemanticReviewHostId, label~, revision~),
          "semantic:history:\{key}:\{Repr(state.review_diff_mode)}:\{state.review_diff_ignore_comments}:\{state.review_diff_ignore_tests}",
        ),
      )
    }
    let split = state.review_diff_layout == ReviewSideBySide
    return Some(
      (LineDiffViewer(label~, revision~), "diff:history:\{key}:\{split}"),
    )
  }
  guard ctx.active_file is Some(path) && state.docs.get(path) is Some(doc) else {
    return None
  }
  let path_key = path.to_string()
  let label = doc.name
  if doc.uses_diff_surface() {
    guard full_diff_ready(state, ctx) else { return None }
    let revision = match doc.review {
      Some(review) => "r\{review.generation}:w\{review.working_generation}"
      None => ""
    }
    if moon_diff_ready(state, ctx) && state.review_diff_mode != ReviewDiffLine {
      return Some(
        (
          PageDom(container_id=SemanticReviewHostId, label~, revision~),
          "semantic:\{path_key}:\{Repr(state.review_diff_mode)}:\{state.review_diff_ignore_comments}:\{state.review_diff_ignore_tests}",
        ),
      )
    }
    let split = state.review_diff_layout == ReviewSideBySide
    return Some(
      (LineDiffViewer(label~, revision~), "diff:\{path_key}:\{split}"),
    )
  }
  match doc.state {
    TabOffice(..) => Some((OfficeToolbar, "office:\{path_key}"))
    TabPdf(document~, ..) =>
      if document.status is PdfReady {
        Some((OfficeToolbar, "pdf:\{path_key}"))
      } else {
        None
      }
    TabLoaded(sig~, ..) =>
      if uses_mbti_diagram_surface(state, ctx) ||
        uses_package_diagram_surface(state, ctx) {
        None
      } else if uses_markdown_presentation(doc.name) &&
        !markdown_source_selected(state, path, doc) {
        Some(
          (
            PageDom(container_id=MarkdownViewerHostId, label~, revision=sig),
            "md:\{path_key}",
          ),
        )
      } else {
        Some((CodeViewer(label~, revision=sig), "code:\{path_key}"))
      }
    TabDeleted | TabReadFailed(_) =>
      if doc.review is Some({ generation, baseline: ReviewContent(_), .. }) {
        let revision = "head:\{generation}"
        if uses_markdown_presentation(doc.name) &&
          !markdown_source_selected(state, path, doc) {
          Some(
            (
              PageDom(container_id=MarkdownViewerHostId, label~, revision~),
              "md-head:\{path_key}",
            ),
          )
        } else {
          Some((CodeViewer(label~, revision~), "code-head:\{path_key}"))
        }
      } else {
        None
      }
    TabImage(..) | TabBinary | TabOversized | TabLoading | TabUnavailable(_) =>
      None
  }
}

///|
pub fn preview_selection_seed(surface : PreviewFindSurface) -> String? {
  match surface {
    CodeViewer(..) => mounted_viewer().bind(v => v.find_selection_seed())
    LineDiffViewer(..) =>
      mounted_diff_editor().bind(d => d.find_selection_seed())
    PageDom(..) | OfficeToolbar => None
  }
}

///|
pub fn preview_model_find(
  code_viewer~ : Bool,
  query : String,
  scroll~ : Bool = true,
) -> (Int32, Int32) {
  if code_viewer {
    mounted_viewer().map_or((0, 0), v => v.find(query, scroll~))
  } else {
    mounted_diff_editor().map_or((0, 0), d => d.find(query, scroll~))
  }
}

///|
pub fn preview_model_find_next(
  code_viewer~ : Bool,
  backward~ : Bool,
) -> (Int32, Int32) {
  if code_viewer {
    mounted_viewer().map_or((0, 0), v => v.find_next(backward~))
  } else {
    mounted_diff_editor().map_or((0, 0), d => d.find_next(backward~))
  }
}

///|
pub fn clear_preview_model_find(restore_focus~ : Bool = false) -> Unit {
  if mounted_viewer() is Some(viewer) {
    viewer.clear_find()
  }
  if mounted_diff_editor() is Some(diff_editor) {
    diff_editor.clear_find()
  }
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
