// Declarative drag-to-resize handles for the editor side-panel, docked
// file-tree pane, and Changes/Git-Graph split. Each handle writes its CSS
// custom property directly via CSSOM instead of sending mousemove messages
// through the Rabbita model, so dragging never re-renders the transcript or
// editor chrome.

///|
const GitGraphLayoutId = "review-git-layout"

///|
const GitGraphChangesSectionId = "review-changes-section"

///|
/// Whether `tree_pane` renders `review_git_layout` (which hosts the
/// Changes/Git-Graph split handle). Shared between `tree_pane` and the
/// reactive `switch_by` boundary so the handle's widget scope matches its DOM
/// lifetime 1-to-1.
fn shows_review_git_layout(state : State, ctx : Ctx) -> Bool {
  (ctx.checkout_ready() || ctx.placement is Some(_)) &&
  !(ctx.placement is Some(@interop.MissingWorktree(..))) &&
  !ctx.owner.session().is_empty() &&
  state.explorer_mode is ExplorerChanges
}

///|
/// Rendered resize handles owned by the file editor's reactive component
/// boundary and placed into fixed structural slots in `right_panel` / `view`.
#derive(Eq)
pub(all) struct ResizeHandles {
  editor : @html.Html
  tree : @html.Html
  git_graph : @html.Html
}

///|
pub fn ResizeHandles::empty() -> ResizeHandles {
  { editor: @html.nothing, tree: @html.nothing, git_graph: @html.nothing, }
}

///|
fn layout_editor_surface_cmd() -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    ignore(
      @dom.window().request_animation_frame(_ => layout_active_editor_surface()),
    )
  })
}

///|
fn editor_resize_handle() -> @rabbita.Val[@html.Html] {
  @resize_handle.resize_handle(
    spec=@rabbita.Val::constant(
      @resize_handle.Spec(
        axis=Col,
        container=".content",
        edge=End,
        property="--editor-width",
        min_px=360.0,
        reserve_px=240.0,
      ),
    ),
    class=@rabbita.Val::constant("resize-handle editor-resize-handle"),
    on_frame=layout_active_editor_surface,
    on_end=layout_editor_surface_cmd(),
  )
}

///|
fn tree_resize_handle(
  tree_layout : @rabbita.Val[TreeLayout],
) -> @rabbita.Val[@html.Html] {
  let spec = tree_layout.map(layout => {
    match layout {
      RightSidebar =>
        @resize_handle.Spec(
          axis=Col,
          container=".editor-body",
          target=".file-tree-pane",
          edge=End,
          property="--tree-width",
          min_px=180.0,
          reserve_px=240.0,
        )
      BottomPanel =>
        @resize_handle.Spec(
          axis=Row,
          container=".editor-body",
          target=".file-tree-pane",
          edge=End,
          property="--tree-height",
          min_px=96.0,
          reserve_px=120.0,
        )
    }
  })
  @resize_handle.resize_handle(
    spec~,
    class=@rabbita.Val::constant("resize-handle tree-resize-handle"),
    on_frame=layout_active_editor_surface,
    on_end=layout_editor_surface_cmd(),
  )
}

///|
fn git_graph_resize_handle(
  locale : @rabbita.Val[@i18n.Locale],
  state : @rabbita.Val[State],
  ctx : @rabbita.Val[Ctx],
) -> @rabbita.Val[@html.Html] {
  let visible = state.map2(ctx, shows_review_git_layout)
  let split_hidden = state.map(state => {
    state.changes_collapsed || state.git_graph_collapsed
  })
  let spec = @rabbita.Val::constant(
    @resize_handle.Spec(
      axis=Row,
      container="#\{GitGraphLayoutId}",
      target="#\{GitGraphChangesSectionId}",
      edge=Start,
      property="--review-changes-height",
      min_px=96.0,
      reserve_px=96.0,
      keyboard_target="#\{GitGraphChangesSectionId}",
    ),
  )
  visible.switch_by(
    visible => {
      if !visible {
        return @rabbita.Val::constant(@html.nothing)
      }
      @resize_handle.resize_handle(
        spec~,
        class=split_hidden.map(hidden => {
          if hidden {
            "resize-handle review-split-handle hidden"
          } else {
            "resize-handle review-split-handle"
          }
        }),
        label=locale.map(locale => ui(locale, ResizeGraph)),
        on_end=layout_editor_surface_cmd(),
      )
    },
    by=visible => if visible { "shown" } else { "hidden" },
  )
}

///|
/// Build all three declarative resize handles for the right panel.
pub fn resize_handles(
  locale : @rabbita.Val[@i18n.Locale],
  state : @rabbita.Val[State],
  ctx : @rabbita.Val[Ctx],
) -> @rabbita.Val[ResizeHandles] {
  let editor = editor_resize_handle()
  let tree = tree_resize_handle(ctx.map(ctx => ctx.tree_layout))
  let git_graph = git_graph_resize_handle(locale, state, ctx)
  editor.map3(tree, git_graph, (editor, tree, git_graph) => {
    editor,
    tree,
    git_graph,
  })
}
