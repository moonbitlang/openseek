// Declarative drag-to-resize handles for the editor side-panel, docked
// file-tree pane, and Changes/Git-Graph split. Each handle writes its CSS
// custom property directly via CSSOM instead of sending mousemove messages
// through the Rabbita model, so dragging never re-renders the transcript or
// editor chrome.

///|
/// The editor never shrinks below this. Mirrors the CSS `clamp` floor.
const MinEditorWidth = 360

///|
/// Width (px) always left to the conversation column. Mirrors the CSS `clamp`
/// ceiling, `calc(100% - 240px)`.
const MinChatWidth = 240

///|
/// The bottom-docked tree never shrinks below this. Mirrors the CSS `clamp`
/// floor.
const MinTreeHeight = 96

///|
/// Height (px) always left to the viewer above. Mirrors `calc(100% - 120px)`.
const MinViewerHeight = 120

///|
/// The sidebar-docked tree never shrinks below this. Mirrors the CSS `clamp`
/// floor.
const MinTreeWidth = 180

///|
/// Width (px) always left to the viewer beside it. Mirrors `calc(100% - 240px)`.
const MinViewerWidth = 240

///|
const GitGraphLayoutId = "review-git-layout"

///|
const GitGraphChangesSectionId = "review-changes-section"

///|
const MinReviewSectionHeight = 96

///|
fn set_git_graph_split(height : Int32) -> Unit {
  @resize_handle.set_root_property("--review-changes-height", "\{height}px")
}

///|
fn adjust_git_graph_split(delta : Int32) -> Unit {
  guard @dom.document().get_element_by_id(GitGraphLayoutId).to_option()
    is Some(layout) &&
    @dom.document().get_element_by_id(GitGraphChangesSectionId).to_option()
    is Some(changes) else {
    return
  }
  let layout_rect = layout.get_bounding_client_rect()
  let current = changes.get_bounding_client_rect().get_height()
  set_git_graph_split(
    @resize_handle.clamp_px(
      current + delta.to_double(),
      floor=MinReviewSectionHeight.to_double(),
      max=layout_rect.get_height() - MinReviewSectionHeight.to_double(),
    ),
  )
}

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
fn editor_resize_handle() -> @rabbita.Val[@html.Html] {
  @resize_handle.resize_handle(
    axis=@rabbita.Val::constant(@resize_handle.Col),
    class=@rabbita.Val::constant("resize-handle editor-resize-handle"),
    on_drag=(mouse, _) => {
      guard @dom.document().query_selector(".content").to_option()
        is Some(content) else {
        return
      }
      let rect = content.get_bounding_client_rect()
      let width = @resize_handle.clamp_px(
        rect.get_right() - mouse.get_client_x(),
        floor=MinEditorWidth.to_double(),
        max=rect.get_width() - MinChatWidth.to_double(),
      )
      @resize_handle.set_root_property("--editor-width", "\{width}px")
    },
    on_frame=layout_active_editor_surface,
    on_end=layout_active_editor_surface,
  )
}

///|
fn tree_resize_handle(
  tree_layout : @rabbita.Val[TreeLayout],
) -> @rabbita.Val[@html.Html] {
  let axis = tree_layout.map(layout => {
    match layout {
      RightSidebar => @resize_handle.Col
      BottomPanel => @resize_handle.Row
    }
  })
  @resize_handle.resize_handle(
    axis~,
    class=@rabbita.Val::constant("resize-handle tree-resize-handle"),
    on_drag=(mouse, axis) => {
      guard @dom.document().query_selector(".editor-body").to_option()
        is Some(body) else {
        return
      }
      let rect = body.get_bounding_client_rect()
      match axis {
        Col => {
          let width = @resize_handle.clamp_px(
            rect.get_right() - mouse.get_client_x(),
            floor=MinTreeWidth.to_double(),
            max=rect.get_width() - MinViewerWidth.to_double(),
          )
          @resize_handle.set_root_property("--tree-width", "\{width}px")
        }
        Row => {
          let height = @resize_handle.clamp_px(
            rect.get_bottom() - mouse.get_client_y(),
            floor=MinTreeHeight.to_double(),
            max=rect.get_height() - MinViewerHeight.to_double(),
          )
          @resize_handle.set_root_property("--tree-height", "\{height}px")
        }
      }
    },
    on_frame=layout_active_editor_surface,
    on_end=layout_active_editor_surface,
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
  visible.switch_by(
    visible => {
      if !visible {
        return @rabbita.Val::constant(@html.nothing)
      }
      @resize_handle.resize_handle(
        axis=@rabbita.Val::constant(@resize_handle.Row),
        class=split_hidden.map(hidden => {
          if hidden {
            "resize-handle review-split-handle hidden"
          } else {
            "resize-handle review-split-handle"
          }
        }),
        label=locale.map(locale => ui(locale, ResizeGraph)),
        on_key_step=delta => adjust_git_graph_split(delta),
        on_drag=(mouse, _) => {
          guard @dom.document().get_element_by_id(GitGraphLayoutId).to_option()
            is Some(layout) else {
            return
          }
          let rect = layout.get_bounding_client_rect()
          set_git_graph_split(
            @resize_handle.clamp_px(
              mouse.get_client_y() - rect.get_top(),
              floor=MinReviewSectionHeight.to_double(),
              max=rect.get_height() - MinReviewSectionHeight.to_double(),
            ),
          )
        },
        on_end=() => layout_active_editor_surface(),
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
