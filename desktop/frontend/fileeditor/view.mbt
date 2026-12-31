// The file subsystem's views: the viewer/tree body, the breadcrumb header,
// and the file-tree rows. The dock package renders the panel's tab strip;
// the root view assembles `div.editor` from the dock's parts and these, with
// dispatches pre-mapped to this package's `Msg`.

///|
fn icon_git_repository() -> @html.Html {
  @icons.codicon(
    "M12.5 12C12.776 12 13 11.776 13 11.5V3C13 1.895 12.105 1 11 1H5C3.895 1 3 1.895 3 3V13C3 14.105 3.895 15 5 15V15.5C5 15.702 5.122 15.885 5.309 15.962C5.495 16.039 5.711 15.997 5.854 15.854L6.5 15.208L7.146 15.854C7.242 15.95 7.37 16 7.5 16C7.564 16 7.63 15.987 7.691 15.962C7.878 15.885 8 15.702 8 15.5V15H12.5C12.776 15 13 14.776 13 14.5C13 14.224 12.776 14 12.5 14H8V13.5C8 13.224 7.776 13 7.5 13H5.5C5.224 13 5 13.224 5 13.5V14C4.448 14 4 13.552 4 13V12H12.5ZM4 3C4 2.448 4.448 2 5 2H11C11.552 2 12 2.448 12 3V11H4V3Z",
  )
}

///|
fn icon_git_cloud() -> @html.Html {
  @icons.codicon(
    "M8 4C6.34315 4 5 5.34315 5 7C5 7.27614 4.77614 7.5 4.5 7.5H4.25C3.00736 7.5 2 8.50736 2 9.75C2 10.9926 3.00736 12 4.25 12H11.75C12.9926 12 14 10.9926 14 9.75C14 8.50736 12.9926 7.5 11.75 7.5H11.5C11.2239 7.5 11 7.27614 11 7C11 5.34315 9.65685 4 8 4ZM4.03004 6.50733C4.27283 4.53062 5.95767 3 8 3C10.0423 3 11.7272 4.53063 11.97 6.50733C13.6623 6.62043 15 8.029 15 9.75C15 11.5449 13.5449 13 11.75 13H4.25C2.45507 13 1 11.5449 1 9.75C1 8.029 2.33769 6.62043 4.03004 6.50733Z",
  )
}

///|
fn icon_git_chevron_right() -> @html.Html {
  @icons.codicon(
    "M6.14601 3.14579C5.95101 3.34079 5.95101 3.65779 6.14601 3.85279L10.292 7.99879L6.14601 12.1448C5.95101 12.3398 5.95101 12.6568 6.14601 12.8518C6.34101 13.0468 6.65801 13.0468 6.85301 12.8518L11.353 8.35179C11.548 8.15679 11.548 7.83979 11.353 7.64478L6.85301 3.14479C6.65801 2.94979 6.34101 2.95079 6.14601 3.14579Z",
  )
}

///|
fn icon_git_list_tree() -> @html.Html {
  @icons.codicon(
    "M2 3.5C2 3.22386 2.22386 3 2.5 3H13.5C13.7761 3 14 3.22386 14 3.5C14 3.77614 13.7761 4 13.5 4H6V6H13.5C13.7761 6 14 6.22386 14 6.5C14 6.77614 13.7761 7 13.5 7H6V9H13.5C13.7761 9 14 9.22386 14 9.5C14 9.77614 13.7761 10 13.5 10H6V12H13.5C13.7761 12 14 12.2239 14 12.5C14 12.7761 13.7761 13 13.5 13H5.5C5.22386 13 5 12.7761 5 12.5V4H2.5C2.22386 4 2 3.77614 2 3.5Z",
  )
}

///|
const ExplorerFilesTabId = "explorer-files-tab"

///|
const ExplorerChangesTabId = "explorer-changes-tab"

///|
const ExplorerSearchTabId = "explorer-search-tab"

///|
const ExplorerPanelId = "explorer-inventory"

///|
const BreadcrumbPickerId = "breadcrumb-directory-picker"

///|
fn breadcrumb_entry_id(index : Int32) -> String {
  "breadcrumb-entry-\{index}"
}

///|
fn focus_after_render(id : String) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if @dom.document().get_element_by_id(id).to_option() is Some(tab) &&
        tab.to_html_element() is Some(element) {
        element.focus()
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn explorer_tab_id(mode : ExplorerMode) -> String {
  match mode {
    ExplorerFiles => ExplorerFilesTabId
    ExplorerChanges => ExplorerChangesTabId
    ExplorerSearch => ExplorerSearchTabId
  }
}

///|
fn ExplorerMode::next(self : ExplorerMode) -> ExplorerMode {
  match self {
    ExplorerFiles => ExplorerChanges
    ExplorerChanges => ExplorerSearch
    ExplorerSearch => ExplorerFiles
  }
}

///|
fn ExplorerMode::previous(self : ExplorerMode) -> ExplorerMode {
  match self {
    ExplorerFiles => ExplorerSearch
    ExplorerChanges => ExplorerFiles
    ExplorerSearch => ExplorerChanges
  }
}

///|
fn explorer_tab_key_target(mode : ExplorerMode, key : String) -> ExplorerMode? {
  match key {
    "Home" => Some(ExplorerFiles)
    "End" => Some(ExplorerSearch)
    "ArrowRight" | "ArrowDown" => Some(mode.next())
    "ArrowLeft" | "ArrowUp" => Some(mode.previous())
    _ => None
  }
}

///|
/// One entry in the Files / Changes / Search roving tablist. Arrow keys wrap,
/// while Home and End select the first and last inventories.
fn explorer_tab(
  dispatch : @cmd.Emit[Msg],
  selected : ExplorerMode,
  mode : ExplorerMode,
  title : String,
  children : Array[@html.Html],
) -> @html.Html {
  let active = selected == mode
  @html.button(
    class=if active { "explorer-tab active" } else { "explorer-tab" },
    title~,
    on_click=dispatch(ExplorerModeSelected(mode)),
    attrs=@html.Attrs::build()
      .id(explorer_tab_id(mode))
      .role("tab")
      .tabindex(if active { 0 } else { -1 })
      .aria_controls(ExplorerPanelId)
      .aria_selected(active.to_string())
      .on_keydown(event => {
        match explorer_tab_key_target(mode, event.key()) {
          Some(target) => {
            event.prevent_default()
            @cmd.batch([
              dispatch(ExplorerModeSelected(target)),
              focus_after_render(explorer_tab_id(target)),
            ])
          }
          None => @cmd.none
        }
      }),
    children,
  )
}

///|
fn changed_file_row_id(index : Int32) -> String {
  "changed-file-row-\{index}"
}

///|
/// An icon in a fixed-size span. Icons are functions, not shared constants:
/// each render site gets its own virtual-DOM value, so no Props instance is
/// ever aliased between two mounted elements.
fn icon(image : () -> @html.Html) -> @html.Html {
  @html.span(class="icon", attrs=@html.Attrs::build().aria_hidden("true"), [
    image(),
  ])
}

///|
/// The `div.editor` class list the root view wraps the panel's parts in:
/// tree visibility and the Settings-chosen dock layout are both classes, not
/// structure, so every state renders the same children in the same order and
/// the viewer host is never re-keyed.
pub fn editor_classes(state : State, ctx : Ctx) -> String {
  let mut classes = "editor"
  if active_office_surface(state, ctx) is Some(_) {
    classes += " office-reading"
  }
  if @mobile_shell.owns(DocumentToolbar) && state.toolbar_document_active(ctx) {
    classes += " native-document"
  }
  if state.tree_open {
    classes += " tree-open"
  }
  if ctx.tree_layout is RightSidebar {
    classes += " tree-right"
  }
  classes
}

///|
/// The viewer-plus-tree body under the strip and breadcrumb: the embedded
/// viewer with its notice overlay, and the workspace tree (expandable and
/// always rooted at the workspace root) as a toggleable pane on
/// the viewer's right. Always rendered so the viewer's host element
/// (`viewer-host`, `markdown-viewer-host`, `mbti-diagram-host`,
/// `package-diagram-host`, `diff-editor-host`, `semantic-review-host`, and the
/// Office surface) stay put
/// across renders and screen
/// switches; CSS hides the inactive surface and the tree pane when toggled off,
/// and collapses the whole panel to zero width when it is closed. The children's
/// order is structural — rabbita diffs by index, so every part renders
/// unconditionally.
pub fn body_view(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  semantic_review~ : @html.Html = @html.nothing,
  resize_handles~ : ResizeHandles = ResizeHandles::empty(),
) -> @html.Html {
  // The stable elements the code Viewer, MarkdownViewer, and switchable Line
  // DiffEditor attach their imperative DOM into. Semantic review owns keyed
  // empty child hosts under its stable sibling.
  // (see editor_panel.mbt).
  // `editor-shell` brings in the viewer's `--vscode-*` / `--editor-*` theme
  // variables (defined on that class in the bundled viewer.css); `data-theme`
  // picks the palette matching the app's own light/dark scheme (the shell's
  // default is dark, `light` overrides). The viewer's colors cascade from
  // this host.
  let use_diff_surface = if ctx.active_history_diff is Some(_) {
    true
  } else {
    match ctx.active_file {
      Some(path) =>
        state.docs
        .get(path)
        .map(doc => doc.uses_diff_surface())
        .unwrap_or(false)
      None => false
    }
  }
  let office_document = active_office_surface(state, ctx)
  let image = if !use_diff_surface {
    ctx.active_file.bind(path => {
      match state.docs.get(path) {
        Some({ name, state: TabImage(url~, ..), .. }) => Some((name, url))
        _ => None
      }
    })
  } else {
    None
  }
  let use_image_surface = image is Some(_)
  let use_office_surface = !use_diff_surface && office_document is Some(_)
  let use_markdown_surface = !use_diff_surface &&
    !use_image_surface &&
    !use_office_surface &&
    (match ctx.active_file {
      Some(path) =>
        match state.docs.get(path) {
          Some(doc) =>
            uses_markdown_presentation(doc.name) &&
            !markdown_source_selected(state, path, doc)
          None => uses_markdown_presentation(path.path)
        }
      None => false
    })
  let use_mbti_surface = !use_diff_surface &&
    !use_image_surface &&
    !use_markdown_surface &&
    !use_office_surface &&
    uses_mbti_diagram_surface(state, ctx)
  let use_package_surface = !use_diff_surface &&
    !use_image_surface &&
    !use_markdown_surface &&
    !use_mbti_surface &&
    !use_office_surface &&
    uses_package_diagram_surface(state, ctx)
  let use_semantic_surface = use_diff_surface &&
    state.review_diff_mode != ReviewDiffLine &&
    (match ctx.active_history_diff {
      Some(diff) => supports_moon_diff(diff.path.0)
      None =>
        ctx.active_file
        .map(path => supports_moon_diff(path.path))
        .unwrap_or(false)
    })
  let viewer_host = @html.div(
    attrs=@html.Attrs::build()
      .id(ViewerHostId)
      .class(
        if use_diff_surface ||
          use_image_surface ||
          use_office_surface ||
          use_markdown_surface ||
          use_mbti_surface ||
          use_package_surface {
          "viewer-host editor-shell moonbit-viewer-surface-hidden"
        } else {
          "viewer-host editor-shell"
        },
      )
      .data_set("theme", if ctx.dark_mode { "dark" } else { "light" }),
    ([] : Array[@html.Html]),
  )
  let office_surface = @office_viewer.render_surface(
    match office_document {
      Some(config) => config
      None => empty_office_surface_config(state)
    },
  )
  let presentation = office_document is Some({ kind: Some(PowerPoint), .. })
  let slide_rail_open = presentation && state.office_pages_open
  let slide_count = if presentation && ctx.active_file is Some(path) {
    match state.docs.get(path) {
      Some({ state: TabOffice(document~, ..), .. }) => Some(document.item_count)
      _ => None
    }
  } else {
    None
  }
  let invert_pdf = office_document is Some({ kind: Some(Pdf), .. }) &&
    state.pdf_invert_dark
  let office_surface = @html.div(
    class=if presentation {
      if slide_rail_open {
        "office-surface-layout office-presentation-layout"
      } else {
        "office-surface-layout office-presentation-layout is-slide-rail-hidden"
      }
    } else if invert_pdf {
      "office-surface-layout office-pdf-invert"
    } else {
      "office-surface-layout"
    },
    [
      @html.nav(
        class="office-slide-rail",
        hidden=!slide_rail_open,
        attrs=@html.Attrs::build().aria_label(ui(locale, OfficePages)),
        [
          @html.div(class="office-slide-rail-heading", [
            @html.span(
              class="office-page-count",
              ui(locale, OfficePageCount).replace(
                old="{count}",
                new=slide_count.map(value => value.to_string()).unwrap_or("…"),
              ),
            ),
            @ui.icon_button(
              ui(locale, OfficeClosePages),
              @icons.icon(@icons.icon_layout_sidebar_left),
              class="office-viewer-control",
              on_click=dispatch(OfficePagesToggled),
            ),
          ]),
          @office_viewer.render_page_thumbnails(
            OfficeSlideListId,
            page_label=ui(locale, OfficePageLabel),
            unavailable_label=ui(locale, OfficePageUnavailable),
          ),
        ],
      ),
      office_surface,
      office_notes_drawer_view(locale~, dispatch, state, ctx),
    ],
  )
  let image_surface = @html.div(
    class=if use_image_surface {
      "viewer-host file-image-preview"
    } else {
      "viewer-host file-image-preview moonbit-viewer-surface-hidden"
    },
    match image {
      Some((name, url)) => [@html.img(src=url, alt=name)]
      None => []
    },
  )
  let markdown_viewer_host = @html.div(
    attrs=@action_menu.file_context_attrs("file-markdown")
      .id(MarkdownViewerHostId)
      .class(
        if use_markdown_surface {
          "viewer-host editor-shell"
        } else {
          "viewer-host editor-shell moonbit-viewer-surface-hidden"
        },
      )
      .data_set("theme", if ctx.dark_mode { "dark" } else { "light" }),
    ([] : Array[@html.Html]),
  )
  let mbti_diagram_host = @html.div(
    attrs=@html.Attrs::build()
      .id(MbtiDiagramHostId)
      .class(
        if use_mbti_surface {
          "viewer-host editor-shell mbti-diagram-host"
        } else {
          "viewer-host editor-shell mbti-diagram-host moonbit-viewer-surface-hidden"
        },
      )
      .data_set("theme", if ctx.dark_mode { "dark" } else { "light" }),
    ([] : Array[@html.Html]),
  )
  let package_diagram_host = @html.div(
    attrs=@html.Attrs::build()
      .id(PackageDiagramHostId)
      .class(
        if use_package_surface {
          "viewer-host editor-shell package-diagram-host"
        } else {
          "viewer-host editor-shell package-diagram-host moonbit-viewer-surface-hidden"
        },
      )
      .data_set("theme", if ctx.dark_mode { "dark" } else { "light" }),
    ([] : Array[@html.Html]),
  )
  let diff_editor_host = @html.div(
    attrs=@html.Attrs::build()
      .id(DiffEditorHostId)
      .class(
        if use_diff_surface && !use_semantic_surface {
          "viewer-host editor-shell"
        } else {
          "viewer-host editor-shell moonbit-viewer-surface-hidden"
        },
      )
      .data_set("theme", if ctx.dark_mode { "dark" } else { "light" }),
    ([] : Array[@html.Html]),
  )
  let semantic_review_host = @html.div(
    attrs=@html.Attrs::build()
      .id(SemanticReviewHostId)
      .class(
        if use_semantic_surface {
          "viewer-host editor-shell semantic-review-host"
        } else {
          "viewer-host editor-shell semantic-review-host moonbit-viewer-surface-hidden"
        },
      )
      .data_set("theme", if ctx.dark_mode { "dark" } else { "light" })
      .on_scroll(event => {
        guard event.target().to_element() is Some(element) else {
          return @cmd.none
        }
        sync_semantic_review_scroll_left(element.get_scroll_left())
        track_semantic_review_scroll(element)
        @cmd.none
      }),
    semantic_review,
  )
  let stack_attrs = @action_menu.file_context_attrs("file-preview")
  let stack_attrs = if state.text_zoom != 100 {
    stack_attrs.style(
      "--mobile-text-zoom",
      (state.text_zoom.to_double() / 100.0).to_string(),
    )
  } else {
    stack_attrs
  }
  @html.div(class="editor-body", [
    @html.div(
      class="viewer-stack",
      attrs=stack_attrs
        .on_keydown(event => {
          if event
            .to_keyboard_event()
            .map(key => key.key() == "Escape")
            .unwrap_or(false) &&
            state.pending_excel_selection(ctx) is Some(preview) {
            // Clearing the selection spends this Escape; it closes no layer.
            event.prevent_default()
            dispatch(ExcelSelectionCleared(preview))
          } else {
            @cmd.none
          }
        })
        .on_click(event => {
          if event
            .target()
            .to_element()
            .bind(element => element.closest("[data-excel-sheet-tab]"))
            is Some(_) &&
            state.pending_excel_selection(ctx) is Some(preview) {
            dispatch(ExcelSelectionCleared(preview))
          } else {
            @cmd.none
          }
        }),
      [
        office_pages_view(locale~, dispatch, state, ctx),
        viewer_host,
        office_surface,
        image_surface,
        markdown_viewer_host,
        mbti_diagram_host,
        package_diagram_host,
        diff_editor_host,
        semantic_review_host,
        viewer_notice(locale~, dispatch, state, ctx),
        github_review_line_layer(locale~, dispatch, state, ctx),
        office_selection_preview_view(state, ctx),
        pdf_capture_feedback_view(state, ctx),
      ],
    ),
    tree_pane(locale~, dispatch, state, ctx, resize_handles~),
    pdf_password_dialog(locale~, dispatch, state, ctx),
  ])
}

///|
/// An Office tab owns the same stable surface as the standalone viewer. Keep
/// history, diffs, Markdown, and code tabs on their existing surfaces; an
/// Office document is selected after its package renders into `TabOffice`;
/// `TabPdf` owns the asynchronous PDF surface and its loading/error notice.
fn active_office_surface(
  state : State,
  ctx : Ctx,
) -> @office_viewer.SurfaceConfig? {
  guard ctx.active_history_diff is None && ctx.active_file is Some(path) else {
    return None
  }
  match state.docs.get(path) {
    Some({ state: TabOffice(document~, ..), .. }) =>
      Some(office_surface_config(state, path, document))
    Some({ state: TabPdf(..), .. }) => Some(pdf_surface_config(state, path))
    _ => None
  }
}

///|
/// Keep the viewer mounted beneath picker prompts and document notices.
fn viewer_notice(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  if ctx.active_history_diff is Some(diff) {
    let text = history_diff_notice(locale~, state, diff)
    return @html.div(
      class=if text.is_empty() {
        "viewer-notice hidden"
      } else {
        "viewer-notice"
      },
      text,
    )
  }
  let diff_pending = match ctx.active_file {
    Some(path) =>
      state.docs.get(path).map(doc => doc.diff_is_pending()).unwrap_or(false)
    None => false
  }
  let text = match ctx.active_file {
    Some(path) =>
      match state.docs.get(path) {
        Some(doc) if state.shows_delayed_diff_loading(doc) =>
          dynamic_text(locale, DLoadingDiff(doc.name.to_string()))
        Some(doc) if doc.diff_is_pending() => ""
        Some(doc) =>
          match doc.state {
            TabDeleted =>
              match doc.review {
                Some({ baseline: ReviewLoading, .. }) =>
                  dynamic_text(locale, DLoadingBaseline(doc.name.to_string()))
                Some({ baseline: ReviewContent(_), .. }) => ""
                Some({ baseline: ReviewMissing, .. }) =>
                  dynamic_text(
                    locale,
                    DDeletedWithoutBaseline(doc.name.to_string()),
                  )
                Some({ baseline: ReviewBinary, .. }) =>
                  dynamic_text(locale, DBinaryBaseline(doc.name.to_string()))
                Some({ baseline: ReviewOversized, .. }) =>
                  dynamic_text(locale, DLargeBaseline(doc.name.to_string()))
                Some({ baseline: ReviewFailed(message), .. }) =>
                  dynamic_text(
                    locale,
                    DBaselineFailed(doc.name.to_string(), message.to_string()),
                  )
                None =>
                  dynamic_text(locale, DDeletedOnDisk(doc.name.to_string()))
              }
            TabBinary => dynamic_text(locale, DBinaryFile(doc.name.to_string()))
            TabOversized =>
              dynamic_text(locale, DLargeFile(doc.name.to_string()))
            TabReadFailed(message) =>
              if doc.review is Some({ baseline: ReviewContent(_), .. }) {
                ""
              } else {
                dynamic_text(
                  locale,
                  DReadFailed(doc.name.to_string(), message.text(locale)),
                )
              }
            TabUnavailable(message) => message
            TabPdf(document~, ..) =>
              match document.status {
                PdfLoading => ui(locale, PdfLoading)
                PdfFailed(message) => message
                PdfReady | PdfPasswordRequired(_) => ""
              }
            TabLoading => ui(locale, LoadingFile)
            TabLoaded(..) | TabOffice(..) | TabImage(..) => ""
          }
        None => ""
      }
    None => ui(locale, PickerPrompt(state.explorer_mode))
  }
  let content = [@html.span(text)]
  let preview = state.large_preview_file(ctx)
  if preview is Some((path, _)) {
    content.push(
      @rui.button(
        variant=Outline,
        on_click=dispatch(
          PreviewLargeFile(owner=ctx.owner, epoch=state.request_epoch, path~),
        ),
        ui(locale, PreviewAnyway),
      ),
    )
  }
  @html.div(
    class=if !text.is_empty() {
      if preview is Some(_) {
        "viewer-notice has-action"
      } else {
        "viewer-notice"
      }
    } else if diff_pending {
      // Preserve the last complete diff for a fast replacement without
      // letting clicks or selection reach that now-stale comparison. If the
      // delay expires this same overlay becomes the opaque loading notice.
      "viewer-notice diff-transition-shield"
    } else {
      "viewer-notice hidden"
    },
    content,
  )
}

///|
fn history_diff_notice(
  locale~ : @i18n.Locale = English,
  state : State,
  diff : @dock.GitHistoryDiff,
) -> String {
  guard state.history_docs.get(history_diff_key(diff)) is Some(doc) else {
    return dynamic_text(
      locale,
      DLoadingHistoryDiff(basename(diff.path).to_string()),
    )
  }
  match (doc.original, doc.modified) {
    (HistoryBlobLoading, _) | (_, HistoryBlobLoading) =>
      dynamic_text(locale, DLoadingHistoryDiff(basename(diff.path).to_string()))
    (HistoryBlobError(message), _) | (_, HistoryBlobError(message)) =>
      dynamic_text(
        locale,
        DHistoryDiffFailed(basename(diff.path).to_string(), message.to_string()),
      )
    (HistoryBlobBinary, _) | (_, HistoryBlobBinary) =>
      dynamic_text(locale, DBinaryHistoryFile(basename(diff.path).to_string()))
    (HistoryBlobOversized, _) | (_, HistoryBlobOversized) =>
      dynamic_text(locale, DLargeHistoryFile(basename(diff.path).to_string()))
    (HistoryBlobMissing, HistoryBlobMissing) => ui(locale, NoCommitContent)
    _ => ""
  }
}

///|
/// The toggleable file-tree panel, docked flat under the viewer like an Emacs
/// bottom window. Request-local listing failures remain beside the inventory;
/// watcher failures use the root app's transient toast rail instead.
fn tree_pane(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  resize_handles~ : ResizeHandles = ResizeHandles::empty(),
) -> @html.Html {
  let visible_error = if state.explorer_mode is ExplorerSearch {
    None
  } else {
    let errors = []
    if state.error is Some(message) {
      errors.push(message.text(locale))
    }
    for _, message in state.directory_errors {
      errors.push(message.text(locale))
    }
    errors.sort()
    if errors.is_empty() {
      None
    } else {
      Some(errors.join("\n"))
    }
  }
  let inventory = if !ctx.checkout_ready() && ctx.placement is None {
    [@ui.list_message(ui(locale, WaitingPlacement))]
  } else if ctx.placement is Some(@interop.MissingWorktree(..)) {
    [@ui.list_message(ui(locale, MissingCheckout))]
  } else if ctx.owner.session().is_empty() {
    [@ui.list_message(ui(locale, NoConversation))]
  } else {
    match state.explorer_mode {
      ExplorerFiles => file_inventory(locale~, dispatch, state, ctx)
      ExplorerChanges =>
        [
          review_git_layout(
            locale~,
            dispatch,
            state,
            ctx,
            git_graph_handle=resize_handles.git_graph,
          ),
        ]
      ExplorerSearch =>
        match ctx.search_input() {
          Some(input) => {
            let content_view = state.search.explorer_view(
              locale~,
              input,
              dispatch.map(msg => Search(msg)),
              (path, range) => dispatch(SearchMatchSelected(path~, range~)),
            )
            if @mobile_shell.owns(WorkspacePanel) {
              let file_matches = mobile_search_file_matches(
                locale~,
                dispatch,
                state,
              )
              [file_matches, content_view]
            } else {
              [content_view]
            }
          }
          None => []
        }
    }
  }
  @html.div(
    class="file-tree-pane",
    attrs=@action_menu.file_context_attrs("file-tree"),
    [
      // The grab strip on the panel's viewer-facing seam for drag-to-resize.
      resize_handles.tree,
      if @mobile_shell.owns(WorkspacePanel) {
        @html.nothing
      } else {
        @html.div(
          class="explorer-tabs",
          attrs=@html.Attrs::build()
            .role("tablist")
            .aria_label(ui(locale, ExplorerViews)),
          [
            explorer_tab(
              dispatch,
              state.explorer_mode,
              ExplorerFiles,
              ui(locale, WorkspaceFiles),
              [
                @icons.icon(@icons.icon_folder),
                @html.span(class="visually-hidden", ui(locale, FilesLabel)),
              ],
            ),
            if ctx.root() is Some(_) {
              explorer_tab(
                dispatch,
                state.explorer_mode,
                ExplorerChanges,
                ui(locale, ChangedFilesHint),
                // Keep the name and count in the accessibility tree, as before.
                [
                  @icons.icon(@icons.icon_diff_multiple),
                  @html.span(class="visually-hidden", ui(locale, ChangesLabel)),
                  change_count(state.changes),
                ],
              )
            } else {
              @html.nothing
            },
            if ctx.search_input() is Some(_) {
              explorer_tab(
                dispatch,
                state.explorer_mode,
                ExplorerSearch,
                ui(locale, SearchWorkspace),
                [
                  @icons.icon(@icons.icon_search),
                  @html.span(class="visually-hidden", ui(locale, SearchLabel)),
                ],
              )
            } else {
              @html.nothing
            },
          ],
        )
      },
      @html.div(
        class=if state.explorer_mode is ExplorerSearch {
          "file-tree search-inventory"
        } else if state.explorer_mode is ExplorerChanges {
          "file-tree review-git-tree"
        } else {
          "file-tree workspace-file-list"
        },
        attrs=@html.Attrs::build()
          .id(ExplorerPanelId)
          .role("tabpanel")
          .aria_labelledby(explorer_tab_id(state.explorer_mode)),
        inventory,
      ),
      // Rendered even while empty so the row's slot in the pane is stable.
      @html.div(
        class=if visible_error is Some(_) {
          "file-panel-error"
        } else {
          "file-panel-error empty"
        },
        visible_error.unwrap_or(""),
      ),
    ],
  )
}

///|
fn mobile_search_candidate_files(state : State) -> Array[@pathx.Relative] {
  match state.index {
    IndexReady(files~, ..) => files
    _ => {
      let seen : Map[String, Bool] = Map([])
      let collected : Array[@pathx.Relative] = []
      for _, entries in state.children {
        for entry in entries {
          if !entry.is_dir && !seen.contains(entry.path.0) {
            seen[entry.path.0] = true
            collected.push(entry.path)
          }
        }
      }
      collected
    }
  }
}

///|
fn mobile_file_split(path : String) -> (String, String) {
  match [..path.split("/")] {
    [] => (path, "")
    [last] => (last.to_owned(), "")
    [.. parents, last] =>
      (last.to_owned(), parents.map(p => p.to_owned()).join("/"))
  }
}

///|
fn mobile_search_file_matches(
  locale~ : @i18n.Locale,
  dispatch : @cmd.Emit[Msg],
  state : State,
) -> @html.Html {
  let needle = state.search.query().trim().to_owned().to_lower()
  guard !needle.is_empty() else { return @html.nothing }
  let prefix_hits : Array[(@pathx.Relative, String, String)] = []
  let other_hits : Array[(@pathx.Relative, String, String)] = []
  for rel in mobile_search_candidate_files(state) {
    let lower_path = rel.0.to_lower()
    if lower_path.contains(needle) {
      let (name, parent) = mobile_file_split(rel.0)
      if name.to_lower().has_prefix(needle) {
        prefix_hits.push((rel, name, parent))
      } else {
        other_hits.push((rel, name, parent))
      }
    }
  }
  let matches : Array[(@pathx.Relative, String, String)] = []
  for item in prefix_hits {
    if matches.length() >= 30 {
      break
    }
    matches.push(item)
  }
  for item in other_hits {
    if matches.length() >= 30 {
      break
    }
    matches.push(item)
  }
  guard !matches.is_empty() else { return @html.nothing }
  @html.div(
    class="mobile-search-files",
    [
      @html.div(class="search-summary", ui(locale, FilesLabel)),
      ..matches.map(item => {
        let (rel, name, parent) = item
        @html.button(
          class="mobile-search-file-row",
          on_click=dispatch(FileSelected(path=rel, name~)),
          [
            workspace_file_icon(name, class="tree-entry-icon"),
            @html.span(class="search-file-name", name),
            if parent.is_empty() {
              @html.nothing
            } else {
              @html.span(class="search-file-parent", parent)
            },
          ],
        )
      }),
    ],
  )
}

///|
fn change_count(changes : ChangeList) -> @html.Html {
  match changes {
    ChangeListReady(repository=true, files~, ..) =>
      @html.span(class="group-count", files.length().to_string())
    _ => @html.span(class="group-count hidden", "")
  }
}

///|
fn review_git_sections(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  git_graph_handle~ : @html.Html = @html.nothing,
) -> @html.Html {
  let layout_class = if state.changes_collapsed {
    "review-git-layout changes-collapsed"
  } else if state.git_graph_collapsed {
    "review-git-layout graph-collapsed"
  } else {
    "review-git-layout"
  }
  @html.div(
    attrs=@html.Attrs::build().id(GitGraphLayoutId).class(layout_class),
    [
      @html.section(
        class=if state.changes_collapsed {
          "review-section review-changes-section collapsed"
        } else {
          "review-section review-changes-section"
        },
        attrs=@html.Attrs::build().id(GitGraphChangesSectionId),
        [
          @html.button(
            class="review-section-header",
            on_click=dispatch(ToggleChangesSection),
            attrs=@html.Attrs::build()
              .aria_expanded((!state.changes_collapsed).to_string())
              .aria_controls("review-changes-body"),
            [
              @html.span(
                class="review-section-chevron",
                icon_git_chevron_right(),
              ),
              @html.span(class="review-section-title", ui(locale, ChangesLabel)),
              change_count(state.changes),
            ],
          ),
          @html.div(
            class="review-section-body",
            attrs=@html.Attrs::build().id("review-changes-body"),
            change_inventory_rows(locale~, dispatch, state, ctx),
          ),
        ],
      ),
      git_graph_handle,
      @html.section(
        class=if state.git_graph_collapsed {
          "review-section git-graph-section collapsed"
        } else {
          "review-section git-graph-section"
        },
        [
          @html.div(class="review-section-header git-graph-header", [
            @html.button(
              class="git-graph-collapse",
              on_click=dispatch(ToggleGitGraphSection),
              attrs=@html.Attrs::build()
                .aria_expanded((!state.git_graph_collapsed).to_string())
                .aria_controls("git-graph-body"),
              [
                @html.span(class="git-graph-chevron", icon_git_chevron_right()),
                @html.span(
                  class="review-section-title git-graph-title ellipsis-label",
                  ui(locale, GraphLabel),
                ),
              ],
            ),
            @html.div(class="git-graph-toolbar", [
              @html.span(
                class="git-graph-context git-graph-repository",
                title=git_graph_repository_label(locale~, ctx),
                [
                  @html.span(
                    class="git-graph-context-icon",
                    icon_git_repository(),
                  ),
                  @html.span(
                    class="ellipsis-label",
                    git_graph_repository_label(locale~, ctx),
                  ),
                ],
              ),
              @html.span(
                class="git-graph-context git-graph-branch",
                title=git_graph_branch_label(locale~, state),
                [
                  @html.span(
                    class="git-graph-context-icon",
                    @icons.icon_git_branch(),
                  ),
                  @html.span(
                    class="ellipsis-label",
                    git_graph_branch_label(locale~, state),
                  ),
                ],
              ),
              @html.button(
                class="git-graph-refresh",
                title=ui(locale, RefreshGraph),
                on_click=dispatch(GitHistoryRefreshRequested),
                attrs=@html.Attrs::build().aria_label(ui(locale, RefreshGraph)),
                @html.span(class="git-graph-refresh-icon", @icons.icon_sync()),
              ),
            ]),
          ]),
          @html.div(
            class="review-section-body git-graph-body",
            attrs=@html.Attrs::build()
              .id("git-graph-body")
              .on_scroll(event => {
                guard event.target().to_element() is Some(element) &&
                  element.get_scroll_height() -
                  element.get_scroll_top() -
                  element.get_client_height() <=
                  120.0 else {
                  return @cmd.none
                }
                dispatch(GitHistoryLoadMoreRequested)
              }),
            git_graph_inventory(locale~, dispatch, state, ctx),
          ),
        ],
      ),
    ],
  )
}

///|
fn git_graph_repository_label(
  locale~ : @i18n.Locale = English,
  ctx : Ctx,
) -> String {
  ctx
  .workspace()
  .map(resource => @resource.label(resource))
  .unwrap_or(ui(locale, RepositoryLabel))
}

///|
fn git_graph_branch_label(
  locale~ : @i18n.Locale = English,
  state : State,
) -> String {
  match state.git_graph {
    GitGraphReady(snapshot~, ..) =>
      snapshot.branch.unwrap_or(
        snapshot.head.map(short_commit).unwrap_or(ui(locale, NoCommits)),
      )
    _ => ""
  }
}

///|
fn git_commit_row_id(index : Int32) -> String {
  "git-commit-row-\{index}"
}

///|
fn focus_git_commit_after_render(index : Int32) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if @dom.document().get_element_by_id(git_commit_row_id(index)).to_option()
        is Some(row) &&
        row.to_html_element() is Some(element) {
        element.focus()
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn git_graph_inventory(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> Array[@html.Html] {
  match state.git_graph {
    GitGraphIdle | GitGraphLoading =>
      [@ui.list_message(ui(locale, LoadingHistory))]
    GitGraphFailed(message) =>
      [
        @html.div(class="git-graph-message", [
          @html.span(dynamic_text(locale, DHistoryFailed(message.to_string()))),
          @html.button(
            class="git-graph-retry",
            on_click=dispatch(GitHistoryRefreshRequested),
            ui(locale, RetryLabel),
          ),
        ]),
      ]
    GitGraphReady(repository=false, ..) =>
      [@ui.list_message(ui(locale, GitUnavailable))]
    GitGraphReady(
      snapshot~,
      commits~,
      has_more~,
      loading_more~,
      load_error~,
      ..
    ) => {
      if commits.is_empty() {
        return [@ui.list_message(ui(locale, EmptyBranch))]
      }
      let layouts = graph_rows(commits, snapshot)
      let children : Array[@html.Html] = []
      for index, commit in commits {
        children.push(
          git_commit_row(
            locale~,
            dispatch,
            state,
            ctx,
            commit,
            layouts[index],
            index,
            commits.length(),
          ),
        )
      }
      if load_error is Some(message) {
        children.push(
          @html.div(
            class="git-graph-load-error",
            dynamic_text(locale, DLoadMoreFailed(message.to_string())),
          ),
        )
      }
      if has_more || loading_more {
        let continuation = layouts[layouts.length() - 1].output_swimlanes
        children.push(
          @html.button(
            class="git-graph-load-more",
            disabled=loading_more,
            on_click=dispatch(GitHistoryLoadMoreRequested),
            [
              git_graph_placeholder(continuation, None),
              @html.span(
                class="git-graph-load-more-label",
                if loading_more {
                  ui(locale, LoadingLabel)
                } else {
                  ui(locale, LoadMore)
                },
              ),
            ],
          ),
        )
      }
      [
        @html.div(
          class="git-graph-list",
          attrs=@html.Attrs::build()
            .role("tree")
            .aria_label(ui(locale, CommitHistory)),
          children,
        ),
      ]
    }
  }
}

///|
fn graph_color_class(color : Int32) -> String {
  "git-graph-color-\{color}"
}

///|
fn graph_lane_x(lane : Int32) -> Int32 {
  11 * (lane + 1)
}

///|
fn graph_row_index(row : GraphRow, id : String) -> Int32 {
  match find_graph_lane(row.input_swimlanes, id) {
    Some(index) => index
    None => row.input_swimlanes.length()
  }
}

///|
fn graph_row_width(row : GraphRow) -> Int32 {
  11 *
  (row.input_swimlanes.length().max(row.output_swimlanes.length()).max(1) + 1)
}

///|
fn find_last_graph_lane(lanes : Array[GraphLane], id : String) -> Int32? {
  for index in lanes.length()>..0 {
    if lanes[index].id == id {
      return Some(index)
    }
  }
  None
}

///|
fn graph_circle_color(row : GraphRow, circle_index : Int32) -> Int32 {
  if circle_index < row.output_swimlanes.length() {
    row.output_swimlanes[circle_index].color
  } else if circle_index < row.input_swimlanes.length() {
    row.input_swimlanes[circle_index].color
  } else {
    GraphCurrentColor
  }
}

///|
fn git_graph_placeholder(
  columns : Array[GraphLane],
  highlight_index : Int32?,
) -> @html.Html {
  let graph_width = 11 * (columns.length() + 1)
  let paths : Array[@svg.Svg] = [
    for lane, column in columns => {
      let x = graph_lane_x(lane)
      let highlight_class = if highlight_index is Some(highlight) &&
        highlight == lane {
        " git-graph-edge-highlight"
      } else {
        ""
      }
      let path_class = "git-graph-edge \{graph_color_class(column.color)}\{highlight_class}"
      @svg.path(
        class=path_class,
        d="M\{x} 0 V22",
        attrs=@svg.Attrs::build()
          .stroke_width(
            if highlight_index is Some(highlight) && highlight == lane {
              "3"
            } else {
              "1"
            },
          )
          .stroke_linecap("round"),
      )
    }
  ]
  @html.span(
    class="git-graph-cell",
    attrs=@html.Attrs::build().aria_hidden("true"),
    @svg.svg(
      class="git-graph-svg",
      width=graph_width,
      height=22,
      view_box="0 0 \{graph_width} 22",
      paths,
    ),
  )
}

///|
fn git_graph_cell(
  row : GraphRow,
  commit : @protocol.GitHistoryCommit,
  head : Bool,
) -> @html.Html {
  let children : Array[@svg.Svg] = []
  let input_index = find_graph_lane(row.input_swimlanes, commit.id)
  let circle_index = graph_row_index(row, commit.id)
  let circle_x = graph_lane_x(circle_index)
  let circle_color = graph_circle_color(row, circle_index)
  let mut output_swimlane_index = 0

  for index, node in row.input_swimlanes {
    if node.id == commit.id {
      if index != circle_index {
        children.push(
          @svg.path(
            class="git-graph-edge \{graph_color_class(node.color)}",
            d="M \{graph_lane_x(index)} 0 A 11 11 0 0 1 \{11 * index} 11 H \{circle_x}",
            attrs=@svg.Attrs::build().stroke_linecap("round"),
          ),
        )
      } else {
        output_swimlane_index += 1
      }
    } else if output_swimlane_index < row.output_swimlanes.length() &&
      node.id == row.output_swimlanes[output_swimlane_index].id {
      let x = graph_lane_x(index)
      let output_x = graph_lane_x(output_swimlane_index)
      let d = if index == output_swimlane_index {
        "M \{x} 0 V 22"
      } else {
        "M \{x} 0 V 6 A 5 5 0 0 1 \{x - 5} 11 H \{output_x + 5} A 5 5 0 0 0 \{output_x} 16 V 22"
      }
      children.push(
        @svg.path(
          class="git-graph-edge \{graph_color_class(node.color)}",
          d~,
          attrs=@svg.Attrs::build().stroke_linecap("round"),
        ),
      )
      output_swimlane_index += 1
    }
  }

  for parent_index in 1..<commit.parent_ids.length() {
    guard find_last_graph_lane(
        row.output_swimlanes,
        commit.parent_ids[parent_index],
      )
      is Some(parent_output_index) else {
      continue
    }
    let start_x = 11 * parent_output_index
    children.push(
      @svg.path(
        class="git-graph-edge " +
          graph_color_class(row.output_swimlanes[parent_output_index].color),
        d="M \{start_x} 11 A 11 11 0 0 1 \{graph_lane_x(parent_output_index)} 22 M \{start_x} 11 H \{circle_x}",
        attrs=@svg.Attrs::build().stroke_linecap("round"),
      ),
    )
  }

  if input_index is Some(index) {
    children.push(
      @svg.path(
        class="git-graph-edge \{graph_color_class(row.input_swimlanes[index].color)}",
        d="M \{circle_x} 0 V 11",
        attrs=@svg.Attrs::build().stroke_linecap("round"),
      ),
    )
  }
  if !commit.parent_ids.is_empty() {
    children.push(
      @svg.path(
        class="git-graph-edge \{graph_color_class(circle_color)}",
        d="M \{circle_x} 11 V 22",
        attrs=@svg.Attrs::build().stroke_linecap("round"),
      ),
    )
  }

  let node_color = graph_color_class(circle_color)
  if head {
    children.push(
      @svg.circle(
        class="git-graph-node git-graph-node-head-outer \{node_color}",
        cx=circle_x,
        cy=11,
        r=7,
      ),
    )
    children.push(
      @svg.circle(
        class="git-graph-node git-graph-node-head-inner \{node_color}",
        cx=circle_x,
        cy=11,
        r=2,
        attrs=@svg.Attrs::build().stroke_width("4"),
      ),
    )
  } else if commit.parent_ids.length() > 1 {
    children.push(
      @svg.circle(
        class="git-graph-node git-graph-node-merge-outer \{node_color}",
        cx=circle_x,
        cy=11,
        r=6,
      ),
    )
    children.push(
      @svg.circle(
        class="git-graph-node git-graph-node-merge-inner \{node_color}",
        cx=circle_x,
        cy=11,
        r=3,
      ),
    )
  } else {
    children.push(
      @svg.circle(
        class="git-graph-node git-graph-node-commit \{node_color}",
        cx=circle_x,
        cy=11,
        r=5,
      ),
    )
  }
  @html.span(
    class="git-graph-cell",
    attrs=@html.Attrs::build().aria_hidden("true"),
    @svg.svg(
      class="git-graph-svg",
      width=graph_row_width(row),
      height=22,
      view_box="0 0 \{graph_row_width(row)} 22",
      children,
    ),
  )
}

///|
fn git_commit_refs(
  snapshot : @protocol.GitHistorySnapshot,
  commit : String,
) -> Array[@html.Html] {
  let visible = snapshot.refs.filter(ref_ => ref_.revision == commit)
  visible.sort_by((left, right) => {
    let rank = git_history_ref_rank(left.kind) -
      git_history_ref_rank(right.kind)
    if rank == 0 {
      left.name.lexical_compare(right.name)
    } else {
      rank
    }
  })
  let refs : Array[@html.Html] = []
  for index, ref_ in visible {
    let contents : Array[@html.Html] = [
      @html.span(
        class="git-ref-icon",
        if ["upstream", "base"].contains(ref_.kind) {
          icon_git_cloud()
        } else {
          @icons.icon_git_branch()
        },
      ),
    ]
    if index == 0 {
      contents.push(@html.span(class="git-ref-name ellipsis-label", ref_.name))
    }
    refs.push(
      @html.span(
        class="git-ref git-ref-\{ref_.kind}",
        title="\{ref_.kind}: \{ref_.name}",
        contents,
      ),
    )
  }
  refs
}

///|
fn git_commit_row(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  commit : @protocol.GitHistoryCommit,
  layout : GraphRow,
  index : Int32,
  total : Int32,
) -> @html.Html {
  let expanded = state.git_graph_selected is Some(selected) &&
    selected == commit.id
  let refs : Array[@html.Html] = []
  let mut head = false
  if state.git_graph is GitGraphReady(snapshot~, ..) {
    head = snapshot.head is Some(selected) && selected == commit.id
    refs.push_iter(git_commit_refs(snapshot, commit.id).iter())
  }
  let mut row_class = "git-commit-row"
  if head {
    row_class += " current"
  }
  if expanded {
    row_class += " selected"
  }
  let children : Array[@html.Html] = [
    @html.button(
      class=row_class,
      title="\{commit.subject}\n\{commit.id}\n\{commit.author} · \{commit.authored_at}",
      on_click=dispatch(GitCommitSelected(commit.id)),
      attrs=@html.Attrs::build()
        .id(git_commit_row_id(index))
        .role("treeitem")
        .aria_label(
          "\{commit.subject}, \{commit.author}, \{commit.authored_at}, \{commit.id}",
        )
        .aria_expanded(expanded.to_string())
        .on_keydown(event => {
          match event.key() {
            "ArrowUp" if index > 0 => {
              event.prevent_default()
              focus_git_commit_after_render(index - 1)
            }
            "ArrowDown" if index + 1 < total => {
              event.prevent_default()
              focus_git_commit_after_render(index + 1)
            }
            "Home" => {
              event.prevent_default()
              focus_git_commit_after_render(0)
            }
            "End" => {
              event.prevent_default()
              focus_git_commit_after_render(total - 1)
            }
            "ArrowRight" if !expanded => {
              event.prevent_default()
              dispatch(GitCommitSelected(commit.id))
            }
            "ArrowLeft" if expanded => {
              event.prevent_default()
              dispatch(GitCommitSelected(commit.id))
            }
            _ => @cmd.none
          }
        }),
      [
        git_graph_cell(layout, commit, head),
        @html.span(class="git-commit-label", [
          @html.span(class="git-commit-subject ellipsis-label", commit.subject),
          @html.span(class="git-commit-author ellipsis-label", commit.author),
        ]),
        @html.span(class="git-ref-list", refs),
        @html.span(
          class="git-commit-actions",
          attrs=@html.Attrs::build().aria_hidden("true"),
          icon_git_list_tree(),
        ),
      ],
    ),
  ]
  if expanded {
    children.push(
      git_commit_files(locale~, dispatch, state, ctx, commit, layout),
    )
  }
  @html.div(class="git-commit-entry", children)
}

///|
fn historical_status_label(status : String) -> String {
  match status {
    "added" => "A"
    "deleted" => "D"
    "renamed" => "R"
    "copied" => "C"
    "type-changed" => "T"
    _ => "M"
  }
}

///|
fn git_commit_files(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  commit : @protocol.GitHistoryCommit,
  layout : GraphRow,
) -> @html.Html {
  let columns = layout.output_swimlanes
  let highlight_index = Some(graph_row_index(layout, commit.id))
  let rows : Array[@html.Html] = match state.git_commit_files {
    GitCommitFilesLoading(commit=id) if id == commit.id =>
      [
        @html.div(class="git-commit-files-message", [
          git_graph_placeholder(columns, highlight_index),
          @html.span(ui(locale, LoadingChangedFiles)),
        ]),
      ]
    GitCommitFilesFailed(commit=id, message~) if id == commit.id =>
      [
        @html.div(class="git-commit-files-message error", [
          git_graph_placeholder(columns, highlight_index),
          @html.span(class="git-commit-files-message-content", [
            @html.span(dynamic_text(locale, DCommitFailed(message.to_string()))),
            @html.button(
              class="git-history-retry",
              on_click=dispatch(GitCommitChangesRetry(commit.id)),
              ui(locale, RetryLabel),
            ),
          ]),
        ]),
      ]
    GitCommitFilesReady(commit=id, parent~, files~) if id == commit.id =>
      if files.is_empty() {
        [
          @html.div(class="git-commit-files-message", [
            git_graph_placeholder(columns, highlight_index),
            @html.span(ui(locale, NoWorkspaceChanges)),
          ]),
        ]
      } else {
        let visible = filtered_history_changes(state, files)
        if visible.is_empty() {
          [
            @html.div(
              class="git-commit-files-message",
              ui(locale, NoFilterMatches),
            ),
          ]
        } else {
          visible.map(file => {
            let selectable = file.kind == "file" &&
              !(["renamed", "copied"].contains(file.status) &&
              file.original_path is None)
            let diff : @dock.GitHistoryDiff = {
              commit: commit.id,
              parent,
              path: @pathx.Relative(file.path),
              original_path: file.original_path.map(path => {
                @pathx.Relative(path)
              }),
              status: file.status,
              kind: file.kind,
            }
            let selected = ctx.active_history_diff is Some(active_diff) &&
              active_diff == diff
            let contents : Array[@html.Html] = [
              git_graph_placeholder(columns, highlight_index),
              @html.span(class="change-path ellipsis-label", file.path),
              @html.span(
                class="git-history-file-status status-\{file.status}",
                historical_status_label(file.status),
              ),
            ]
            if selectable {
              @html.button(
                class=if selected {
                  "git-history-file selected"
                } else {
                  "git-history-file"
                },
                title=dynamic_text(
                  locale,
                  DOpenHistoryDiff(file.path.to_string()),
                ),
                on_click=dispatch(HistoricalFileSelected(diff)),
                attrs=@html.Attrs::build()
                  .role("treeitem")
                  .aria_current(if selected { "page" } else { "false" }),
                contents,
              )
            } else {
              @html.div(
                class="git-history-file unavailable",
                title=if file.kind == "submodule" {
                  ui(locale, SubmoduleDiff)
                } else if file.kind == "symlink" {
                  ui(locale, SymlinkDiff)
                } else {
                  ui(locale, PathOutsideWorkspace)
                },
                attrs=@html.Attrs::build()
                  .role("treeitem")
                  .aria_disabled("true"),
                contents,
              )
            }
          })
        }
      }
    _ =>
      [
        @html.div(class="git-commit-files-message", [
          git_graph_placeholder(columns, highlight_index),
          @html.span(ui(locale, LoadingChangedFiles)),
        ]),
      ]
  }
  @html.div(
    class="git-commit-files",
    attrs=@html.Attrs::build().role("group"),
    rows,
  )
}

///|
fn file_inventory(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> Array[@html.Html] {
  let entries = visible_entries(state)
  let focus = tree_focus_target(state)
  let children = if !state.children.contains("") {
    [@ui.list_message(ui(locale, LoadingLabel))]
  } else if entries.is_empty() {
    [@ui.list_message(ui(locale, EmptyWorkspace))]
  } else {
    entries.map(pair => tree_row(dispatch, state, ctx, pair.0, pair.1, focus))
  }
  [
    @html.div(
      attrs=@html.Attrs::build()
        .id("workspace-file-tree")
        .role("tree")
        .aria_label(ui(locale, WorkspaceFiles))
        .tabindex(if entries.is_empty() { 0 } else { -1 }),
      children,
    ),
  ]
}

///|
fn change_inventory_rows(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> Array[@html.Html] {
  match state.changes {
    ChangeListIdle | ChangeListLoading(_) =>
      [@ui.list_message(ui(locale, LoadingChanges))]
    ChangeListFailed(message) =>
      [
        @ui.list_message(
          dynamic_text(locale, DChangesFailed(message.to_string())),
          tone=Error,
        ),
      ]
    ChangeListReady(repository=false, ..) =>
      [@ui.list_message(ui(locale, GitUnavailable))]
    ChangeListReady(files~, ..) =>
      if files.is_empty() {
        [@ui.list_message(ui(locale, NoChangedFiles))]
      } else {
        let reviewable = files.filter(change => change.selectable())
        let reviewed = reviewable.count_if(change => {
          state.is_change_reviewed(change)
        })
        let rows = [
          @html.div(
            class="review-progress-summary",
            if reviewable.is_empty() {
              ui(locale, NoReviewableFiles)
            } else {
              dynamic_text(
                locale,
                DReviewedFiles(reviewed, reviewable.length()),
              )
            },
          ),
        ]
        let visible = filtered_changes(state)
        if visible.is_empty() {
          rows.push(@ui.list_message(ui(locale, NoFilterMatches)))
        }
        let tree_rows = change_tree_rows(state)
        let focus = change_tree_focus_target(state, tree_rows)
        rows.push(
          @html.div(
            class="change-tree",
            attrs=@html.Attrs::build()
              .id("review-file-tree")
              .role("tree")
              .aria_label(ui(locale, ChangedFiles))
              .tabindex(if tree_rows.is_empty() { 0 } else { -1 }),
            [
              for index, row in tree_rows => {
                change_tree_row(
                  locale~,
                  dispatch,
                  state,
                  ctx,
                  tree_rows,
                  row,
                  index,
                  focus,
                )
              }
            ],
          ),
        )
        rows
      }
  }
}

///|
fn ChangedFile::kind_class(self : ChangedFile) -> String {
  if self.kind is ChangeSubmodule && self.has_unmerged_status() {
    return "unmerged"
  }
  match self.kind {
    ChangeAdded | ChangeUntracked => "added"
    ChangeDeleted => "deleted"
    ChangeRenamed | ChangeCopied => "renamed"
    ChangeUnmerged => "unmerged"
    ChangeModified
    | ChangeTypeChanged
    | ChangeSubmodule
    | ChangeSymlink
    | ChangeUnknown => "modified"
  }
}

///|
priv enum TreeRowSlot {
  Directory(Bool)
  File(@html.Html)
}

///|
fn tree_row_parts(
  class~ : String,
  path~ : @pathx.Relative,
  label~ : String,
  depth~ : Int32,
  position~ : Int32?,
  siblings~ : Int32,
  selected~ : Bool,
  focused~ : Bool,
  slot~ : TreeRowSlot,
) -> (@html.Attrs, @html.Html) {
  let highlight = selected && slot is File(_)
  let attrs = @html.Attrs::build()
    .class("tree-row " + class + (if highlight { " selected" } else { "" }))
    .style("--tree-depth", depth.to_string())
    .role("treeitem")
    .aria_label(label)
    .aria_level((depth + 1).to_string())
    .aria_setsize(siblings.to_string())
    .aria_selected(selected.to_string())
    .data_set("path", path.0)
    .tabindex(if focused { 0 } else { -1 })
  let attrs = match position {
    Some(index) => attrs.aria_posinset((index + 1).to_string())
    None => attrs
  }
  match slot {
    Directory(expanded) =>
      (
        attrs.aria_expanded(expanded.to_string()),
        @ui.disclosure_indicator(expanded~, class="tree-twistie"),
      )
    File(icon) => (attrs, icon)
  }
}

///|
fn change_tree_row(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  rows : Array[ChangeTreeRow],
  row : ChangeTreeRow,
  index : Int32,
  focus : ChangeTreeItem?,
) -> @html.Html {
  let item = row.node.item
  let selected = item is ChangeFile(change) && change.is_selected(state, ctx)
  let reviewable = row.node.changes.any(change => change.selectable())
  let progress = change_tree_review_state(state, row.node.changes)
  let mut class = match item {
    ChangeDirectory(_) => "change-directory"
    ChangeFile(change) => "change-row \{change.kind_class()}"
  }
  if progress is ReviewComplete {
    class += " reviewed"
  }
  if !reviewable {
    class += " disabled"
  }
  let label = match item {
    ChangeDirectory(path) => path.0
    ChangeFile(change) => ui(locale, ViewDiffPrefix) + change.status_title()
  }
  let title = match item {
    ChangeDirectory(path) => path.0
    ChangeFile(change) if change.selectable() =>
      ui(locale, OpenDiffPrefix) + change.status_title()
    ChangeFile(change) => change.unselectable_title(locale~)
  }
  let (attrs, leading) = tree_row_parts(
    class~,
    path=item.path(),
    label~,
    depth=row.depth,
    position=Some(row.position),
    siblings=row.siblings,
    selected~,
    focused=focus == Some(item),
    slot=match item {
      ChangeDirectory(_) => Directory(row.expanded)
      ChangeFile(_) =>
        File(
          @html.span(
            class="tree-twistie",
            attrs=@html.Attrs::build().aria_hidden("true"),
            @html.nothing,
          ),
        )
    },
  )
  let attrs = attrs
    .aria_current(if selected { "page" } else { "false" })
    .on_focus(_ => dispatch(ChangeTreeFocused(item)))
    .on_keydown(event => {
      if event.alt_key() || event.ctrl_key() || event.meta_key() {
        return @cmd.none
      }
      if [
          "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Home", "End", "Enter",
          " ",
        ].contains(event.key()) {
        event.prevent_default()
        event.stop_propagation()
        change_tree_key(dispatch, state, rows, index, event.key())
      } else {
        @cmd.none
      }
    })
  let attrs = match change_tree_row_id(state, item) {
    Some(id) => attrs.id(id)
    None => attrs
  }
  let attrs = match item {
    ChangeDirectory(_) => attrs
    ChangeFile(_) => attrs.aria_disabled((!reviewable).to_string())
  }
  @html.div(
    title~,
    attrs~,
    on_click=@cmd.batch([
      focus_change_tree_after_render(state, Some(item)),
      match item {
        ChangeDirectory(path) =>
          dispatch(ChangeDirectoryExpanded(path, !row.expanded))
        ChangeFile(change) if change.selectable() =>
          dispatch(ChangedFileSelected(change))
        _ => @cmd.none
      },
    ]),
    [
      leading,
      @html.button(
        class="change-review-checkbox",
        type_="button",
        disabled=!reviewable,
        title=if progress is ReviewComplete {
          ui(locale, MarkUnreviewed)
        } else {
          ui(locale, MarkReviewed)
        },
        attrs=@html.Attrs::build()
          .role("checkbox")
          .tabindex(-1)
          .aria_label(ui(locale, ReviewedPrefix) + item.path().0)
          .aria_checked(
            match progress {
              ReviewComplete => "true"
              ReviewInProgress => "mixed"
              ReviewUnviewed => "false"
            },
          )
          .on_click(event => {
            event.stop_propagation()
            @cmd.batch([
              dispatch(ChangeTreeReviewToggled(item)),
              focus_change_tree_after_render(state, Some(item)),
            ])
          })
          .on_keydown(event => {
            event.stop_propagation()
            @cmd.none
          }),
        match progress {
          ReviewComplete => @icons.icon_check()
          ReviewInProgress => @html.span(class="change-review-partial", "")
          ReviewUnviewed => @html.nothing
        },
      ),
      if item is ChangeFile(_) {
        @html.span(
          class="change-file-icon",
          attrs=@html.Attrs::build().aria_hidden("true"),
          @svg.svg(width=16, height=16, view_box="0 0 16 16", [
            @svg.path(
              d="M3 3.5h10M3 6.5h7M3 9.5h10M3 12.5h7",
              attrs=@svg.Attrs::build().stroke("currentColor").fill("none"),
            ),
          ]),
        )
      } else {
        @html.nothing
      },
      @html.span(class="change-path ellipsis-label", row.node.label),
      match item {
        ChangeFile(change) => {
          let count = state.github_review.comment_count(change.path.0)
          if count > 0 {
            @html.span(
              class="github-review-file-count",
              title=ui(locale, UnresolvedGithubConversations),
              [@icons.icon_comment(), @html.text(count.to_string())],
            )
          } else {
            @html.nothing
          }
        }
        _ => @html.nothing
      },
      match item {
        ChangeFile(change) =>
          @html.span(
            class="change-status \{change.kind_class()}",
            change.status_label(),
          )
        ChangeDirectory(_) => @html.nothing
      },
      @html.span(
        class="tree-indent-guides",
        attrs=@html.Attrs::build().aria_hidden("true"),
        @html.nothing,
      ),
    ],
  )
}

///|
fn reviewable_changes(state : State) -> Array[ChangedFile] {
  filtered_changes(state).filter(change => change.selectable())
}

///|
fn change_row_index(state : State, selected : ChangedFile) -> Int32? {
  filtered_changes(state).search_by(change => change == selected)
}

///|
/// Adjacent unreviewed row for change navigation. Exact row equality
/// keeps staged-delete plus same-path untracked pairs independently ordered.
fn review_neighbor(
  state : State,
  selected : ChangedFile,
  delta : Int32,
) -> ChangedFile? {
  let changes = reviewable_changes(state)
  guard delta != 0 &&
    changes.search_by(change => change == selected) is Some(index) else {
    return None
  }
  let mut next = index + delta
  while next >= 0 && next < changes.length() {
    let change = changes[next]
    if !state.is_change_reviewed(change) {
      return Some(change)
    }
    next += if delta < 0 { -1 } else { 1 }
  }
  None
}

///|
fn review_edge(
  state : State,
  selected : ChangedFile,
  first~ : Bool,
) -> ChangedFile? {
  let changes = reviewable_changes(state)
  for distance in 0..<changes.length() {
    let edge = changes[if first {
        distance
      } else {
        changes.length() - 1 - distance
      }]
    if !state.is_change_reviewed(edge) {
      return if edge == selected { None } else { Some(edge) }
    }
  }
  None
}

///|
fn active_review_change(state : State, ctx : Ctx) -> ChangedFile? {
  guard ctx.active_history_diff is None &&
    ctx.active_file is Some(path) &&
    state.docs.get(path) is Some({ review: Some(review), .. }) else {
    return None
  }
  Some(review.selected)
}

///|
fn active_review_position(
  state : State,
  ctx : Ctx,
) -> (ChangedFile, Int32, Int32)? {
  guard active_review_change(state, ctx) is Some(selected) else { return None }
  let changes = reviewable_changes(state)
  changes
  .search_by(change => change == selected)
  .map(index => (selected, index, changes.length()))
}

///|
/// A normal file open selects its matching path in Changes. A review open is
/// more precise: porcelain can report two rows for one path (for example a
/// staged deletion plus a recreated untracked file), so only the exact row
/// parked in the document's review state is current.
fn ChangedFile::is_selected(
  self : ChangedFile,
  state : State,
  ctx : Ctx,
) -> Bool {
  guard ctx.active_file is Some(active) &&
    ctx.relative(active) == Some(self.path) else {
    return false
  }
  match ctx.resource(self.path).bind(file => state.docs.get(file)) {
    Some({ review: Some(review), .. }) => review.selected == self
    _ => true
  }
}

///|
/// Split a relative path into its non-empty segments, e.g.
/// `"cef/runtime.mbt"` → `["cef", "runtime.mbt"]`.
fn path_segments(path : @pathx.Relative) -> Array[String] {
  [
    for segment in path.0.split("/") if !segment.is_empty() => {
      segment.to_owned()
    }
  ]
}

///|
/// The path formed by joining `segments`' first `count` entries, e.g.
/// `segments_prefix(["cef", "runtime.mbt"], 1)` → `"cef"`. The inverse of
/// `path_segments`, used to recover an ancestor directory's path for a
/// breadcrumb click.
fn segments_prefix(segments : Array[String], count : Int32) -> @pathx.Relative {
  let mut path = @pathx.Relative::root()
  for segment in segments[:count] {
    path = child_path(path, segment)
  }
  path
}

///|
/// A breadcrumb segment that opens `path`'s immediate children in the
/// anchored picker below the breadcrumb.
fn crumb_link(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  label : String,
  path : @pathx.Relative,
  open : Bool,
) -> @html.Html {
  @html.button(
    type_="button",
    class="crumb crumb-directory",
    title=dynamic_text(locale, DShowFiles(label.to_string())),
    on_click=dispatch(RevealDirectory(path)),
    attrs=@html.Attrs::build()
      .aria_controls(BreadcrumbPickerId)
      .aria_expanded(open.to_string())
      .on_keydown(event => {
        if open && event.key() == "Escape" {
          event.prevent_default()
          dispatch(HighlightCleared(path))
        } else {
          @cmd.none
        }
      }),
    label,
  )
}

///|
/// Keep the controls outside the document surface. The reducer applies visual
/// changes after Rabbita has rendered the new input values.
fn office_viewer_toolbar(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  guard active_office_surface(state, ctx) is Some(config) else {
    return @html.nothing
  }
  let pdf_document = active_pdf_document(state, ctx)
  let pdf = pdf_document is Some(_)
  let placeholder = if ctx.narrow { SearchLabel } else { OfficeFind }
  let find = backward => {
    dispatch(if pdf { PdfFind(backward) } else { OfficeFind(backward) })
  }
  let (minimum, maximum) = office_zoom_bounds(pdf)
  let zoom_out = if config.zoom <= minimum {
    @cmd.none
  } else {
    dispatch(OfficeZoomChanged((config.zoom - 10).to_string()))
  }
  let zoom_in = if config.zoom >= maximum {
    @cmd.none
  } else {
    dispatch(OfficeZoomChanged((config.zoom + 10).to_string()))
  }
  let fit_active = ctx.active_file
    .map(path => {
      office_zoom_preference(
        state,
        path,
        config.kind.unwrap_or(Word),
        narrow=ctx.narrow,
      ).fit_width
    })
    .unwrap_or(false)
  @html.div(
    class="office-viewer-toolbar",
    attrs=@html.Attrs::build()
      .role("group")
      .aria_label(ui(locale, OfficeControls)),
    [
      if config.kind == Some(Word) || config.kind == Some(PowerPoint) || pdf {
        @ui.icon_button(
          ui(locale, OfficePages),
          @icons.icon(@icons.icon_layout_sidebar_left),
          class="office-viewer-control",
          disabled=pdf_document
            .map(value => value.1.status != PdfReady)
            .unwrap_or(false),
          attrs=@html.Attrs::build().aria_pressed(
            state.office_pages_open.to_string(),
          ),
          on_click=dispatch(OfficePagesToggled),
        )
      } else {
        @html.nothing
      },
      ..if !pdf &&
        ctx.active_file is Some(path) &&
        state.office_paging(path) is Some((current_slide, slide_count)) {
        [
          @ui.icon_button(
            ui(locale, OfficePreviousSlide),
            "‹",
            class="office-viewer-control",
            disabled=current_slide <= 1,
            on_click=dispatch(
              OfficeSlideChanged((current_slide - 1).to_string()),
            ),
          ),
          @html.input(
            input_type=Number,
            class="office-page-number-input office-slide-input",
            min=1,
            value=current_slide.to_string(),
            on_change=dispatch.map(value => OfficeSlideChanged(value)),
            attrs=@html.Attrs::build()
              .aria_label(ui(locale, OfficeSlideNumber))
              .attribute("max", slide_count.to_string()),
          ),
          @html.span(class="office-slide-total", "/ \{slide_count}"),
          @ui.icon_button(
            ui(locale, OfficeNextSlide),
            "›",
            class="office-viewer-control",
            disabled=current_slide >= slide_count,
            on_click=dispatch(
              OfficeSlideChanged((current_slide + 1).to_string()),
            ),
          ),
        ]
      } else {
        []
      },
      @ui.icon_button(
        ui(locale, OfficeRegion),
        @icons.icon(@icons.icon_region_capture),
        class="office-viewer-control",
        disabled=!ctx.feedback_enabled ||
          state.office_region_request is Some(_) ||
          state.pending_region_feedback(ctx) is Some(_) ||
          state.has_pinned_office_selection(ctx),
        on_click=dispatch(OfficeRegionRequested),
      ),
      excel_copy_controls(locale~, dispatch, state, ctx),
      @html.label(
        class=if state.office_query.is_empty() {
          "office-viewer-find"
        } else {
          "office-viewer-find has-query"
        },
        title=ui(locale, OfficeFind),
        [
          @icons.icon(@icons.icon_search),
          @html.input(
            class="field-surface",
            input_type=@html.InputType::Search,
            value=state.office_query,
            placeholder=ui(locale, placeholder),
            on_input=dispatch.map(value => OfficeSearchChanged(value)),
            attrs=@html.Attrs::build()
              .aria_label(ui(locale, OfficeFind))
              .data_set("focus-owner", "")
              .on_keydown(event => {
                if event.key() == "Enter" && !event.is_composing() {
                  event.prevent_default()
                  find(event.shift_key())
                } else {
                  @cmd.none
                }
              }),
          ),
        ],
      ),
      ..if !state.office_query.is_blank() {
        let (count, matches) = state.office_matches(locale, pdf_document)
        [
          @html.span(
            class=if pdf { "pdf-search-count" } else { "office-search-count" },
            count,
          ),
          @ui.icon_button(
            ui(locale, PdfPreviousMatch),
            "‹",
            class="office-viewer-control office-find-step",
            disabled=!matches,
            on_click=find(true),
          ),
          @ui.icon_button(
            ui(locale, PdfNextMatch),
            "›",
            class="office-viewer-control office-find-step",
            disabled=!matches,
            on_click=find(false),
          ),
        ]
      } else {
        []
      },
      @ui.icon_button(
        ui(locale, OfficeZoomOut),
        "−",
        class="office-viewer-control",
        disabled=config.zoom <= minimum,
        on_click=zoom_out,
      ),
      @ui.ghost_control(
        class="office-viewer-zoom-value",
        title=ui(locale, OfficeZoomReset),
        disabled=config.zoom == 100 && !fit_active,
        on_click=dispatch(OfficeZoomChanged("100")),
        attrs=@html.Attrs::build().aria_label(ui(locale, OfficeZoomReset)),
        "\{config.zoom}%",
      ),
      @ui.icon_button(
        ui(locale, OfficeZoomIn),
        "+",
        class="office-viewer-control",
        disabled=config.zoom >= maximum,
        on_click=zoom_in,
      ),
      if pdf {
        @html.nothing
      } else {
        @ui.icon_button(
          ui(locale, PdfFitWidth),
          "↔",
          class="office-viewer-control",
          attrs=@html.Attrs::build().aria_pressed(fit_active.to_string()),
          on_click=dispatch(OfficeFitWidth),
        )
      },
      if pdf || config.kind == Some(PowerPoint) {
        @html.nothing
      } else {
        @ui.icon_button(
          ui(locale, OfficeFontSource),
          "Aa",
          class="office-viewer-control",
          title=if state.office_prefer_system_fonts {
            ui(locale, OfficeBundledFonts)
          } else {
            ui(locale, OfficeInstalledFonts)
          },
          on_click=dispatch(OfficeSystemFontsToggled),
          attrs=@html.Attrs::build().aria_pressed(
            state.office_prefer_system_fonts.to_string(),
          ),
        )
      },
    ],
  )
}

///|
fn crumb_path(crumbs : Array[@html.Html]) -> @html.Html {
  @html.div(class="crumb-path", @html.span(class="crumb-path-track", crumbs))
}

///|
/// The breadcrumb under the tab bar: the active file's path as
/// `dir › dir › file` (the file segment emphasized) behind a leading
/// ui(locale, WorkspaceLabel) crumb. Every crumb but the last opens a VS Code-style picker
/// of that directory's immediate children, without moving or hiding the
/// source viewer behind it.
/// Reviews add a second, horizontally scrolling command row so the path,
/// file navigation, and completion action never compete with comparison settings.
/// With no file open the whole breadcrumb hides; it stays in the DOM so the
/// editor's child order, and thus the viewer host, is never re-keyed.
pub fn breadcrumb_view(
  desktop~ : Bool = false,
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  reveal~ : (String, @cmd.Cmd)? = None,
  share~ : @cmd.Cmd? = None,
  preview~ : @cmd.Cmd? = None,
) -> @html.Html {
  if ctx.active_history_diff is Some(diff) {
    return @html.div(
      class="viewer-breadcrumb review-toolbar history-breadcrumb",
      [
        @html.div(class="viewer-breadcrumb-row", [
          crumb_path([
            @html.span(
              class="crumb history-commit-crumb",
              short_commit(diff.commit),
            ),
            @html.span(class="crumb-sep", "›"),
            @html.span(class="crumb crumb-file", diff.path.0),
          ]),
          @html.button(
            class="panel-toggle",
            title=if state.tree_open {
              ui(locale, HideFileTree)
            } else {
              ui(locale, ShowFileTree)
            },
            on_click=dispatch(ToggleTree),
            icon(@icons.icon_folder),
          ),
        ]),
        @html.div(class="review-command-row", [
          review_diff_mode_toolbar(locale~, dispatch, state, ctx),
          @html.span(
            class=if moon_diff_controls_visible(state, ctx) {
              "review-control-divider"
            } else {
              "review-control-divider hidden"
            },
            attrs=@html.Attrs::build().aria_hidden("true"),
            "",
          ),
          review_diff_layout_toggle(locale~, dispatch, state, ctx),
          review_comments_control(locale~, dispatch, state, ctx),
          review_tests_control(locale~, dispatch, state, ctx),
          review_diff_navigation(locale~, dispatch, state, ctx),
        ]),
      ],
    )
  }
  let crumbs : Array[@html.Html] = []
  match ctx.active_file {
    Some(file) =>
      if ctx.relative(file) is Some(path) {
        crumbs.push(
          crumb_link(
            locale~,
            dispatch,
            ui(locale, WorkspaceLabel),
            @pathx.Relative::root(),
            state.highlighted is Some(highlight) &&
            highlight == @pathx.Relative::root(),
          ),
        )
        let segments = path_segments(path)
        for index, segment in segments {
          crumbs.push(@html.span(class="crumb-sep", "›"))
          if index == segments.length() - 1 {
            crumbs.push(@html.span(class="crumb crumb-file", segment))
          } else {
            crumbs.push(
              crumb_link(
                locale~,
                dispatch,
                segment,
                segments_prefix(segments, index + 1),
                state.highlighted is Some(highlight) &&
                highlight == segments_prefix(segments, index + 1),
              ),
            )
          }
        }
      } else if ctx.cloud_artifact_root() is Some(artifact_root) &&
        @resource.relative_file_to(file, artifact_root) is Some(path) {
        crumbs.push(
          @html.span(
            class="crumb crumb-file",
            @workspace_file_ref.artifact_display_path(path.0),
          ),
        )
      } else {
        crumbs.push(@html.span(class="crumb crumb-file", file.path))
      }
    None =>
      crumbs.push(
        @html.span(class="crumb crumb-file", ui(locale, WorkspaceLabel)),
      )
  }
  let review = review_toolbar_visible(state, ctx)
  let path_row : Array[@html.Html] = [crumb_path(crumbs)]
  path_row.push(
    @html.span(
      if preview is Some(command) &&
        ctx.active_file is Some(path) &&
        is_html_file(path.path) &&
        (!(ctx.owner is @interop.Cloud(..)) || ctx.relative(path) is Some(_)) {
        @ui.icon_button(
          ui(locale, PreviewHtml),
          @icons.icon_eye(),
          compact=true,
          class="breadcrumb-action",
          on_click=command,
        )
      } else {
        @html.nothing
      },
    ),
  )
  if !review {
    path_row.push(review_diff_navigation(locale~, dispatch, state, ctx))
  }
  if !full_diff_available(state, ctx) {
    path_row.push(review_badge(locale~, dispatch, state, ctx))
  }
  path_row.push(review_progress(locale~, dispatch, state, ctx))
  let office = active_office_surface(state, ctx)
  let pdf = office is Some({ kind: Some(Pdf), .. })
  let separate_tools = pdf || (office is Some(_) && ctx.narrow && !review)
  if office is Some(_) && !separate_tools {
    path_row.push(office_viewer_toolbar(locale~, dispatch, state, ctx))
  }
  if mbti_view_available(state, ctx) {
    path_row.push(mbti_view_toolbar(locale~, dispatch, state, ctx))
  }
  if markdown_view_available(state, ctx) {
    path_row.push(markdown_view_toolbar(locale~, dispatch, state, ctx))
  }
  if moon_mod_view_available(state, ctx) {
    path_row.push(moon_mod_view_toolbar(locale~, dispatch, state, ctx))
  }
  // Keep a fixed slot so opening the first file cannot reuse the tree toggle
  // DOM node as a share button while a pointer action is in flight.
  path_row.push(
    @html.span(
      if share is Some(command) &&
        ctx.active_file is Some(path) &&
        ctx.root() is Some(_) &&
        (
          !(ctx.owner is @interop.Cloud(..)) ||
          ctx.cloud_file_target(path) is Some(_)
        ) {
        @ui.icon_button(
          ui(locale, ShareFile),
          @icons.icon_link(),
          compact=true,
          class="breadcrumb-action",
          on_click=command,
        )
      } else {
        @html.nothing
      },
    ),
  )
  if ctx.owner is @interop.Cloud(..) &&
    ctx.active_file is Some(path) &&
    ctx.cloud_file_target(path) is Some(_) {
    path_row.push(download_button(locale~, dispatch, state, path, desktop~))
  } else if reveal is Some((label, command)) {
    path_row.push(
      @ui.icon_button(
        label,
        @icons.icon_link_external(),
        compact=true,
        class="breadcrumb-action",
        on_click=command,
      ),
    )
  }
  path_row.push(
    @html.button(
      class="panel-toggle",
      title=if state.tree_open {
        ui(locale, HideFileTree)
      } else {
        ui(locale, ShowFileTree)
      },
      on_click=dispatch(ToggleTree),
      icon(@icons.icon_folder),
    ),
  )
  let recovery = ctx.active_file.bind(path => state.pdf_recovery.get(path))
  if (separate_tools || recovery is Some(_)) &&
    !review &&
    ctx.active_history_diff is None {
    let children : Array[@html.Html] = [
      @html.div(class="viewer-breadcrumb-row", path_row),
    ]
    if separate_tools {
      children.push(
        @html.div(class="office-command-row", [
          office_viewer_toolbar(locale~, dispatch, state, ctx),
          pdf_viewer_toolbar(locale~, dispatch, state, ctx),
        ]),
      )
    }
    if recovery is Some(drafts) {
      children.push(
        @html.details(
          class="pdf-unsaved-text",
          attrs=@html.Attrs::build().data_set("testid", "pdf-recovery"),
          [
            @html.summary(id="pdf-recovery-toggle", ui(locale, PdfUnsavedText)),
            @html.pre(
              drafts
              .map(d => {
                let text = if d.text.is_empty() {
                  ui(locale, PdfDeletedText)
                } else {
                  d.text
                }
                "[\{d.page}] \{d.original} → \{text}"
              })
              .join("\n"),
            ),
          ],
        ),
      )
    }
    if state.highlighted is Some(directory) {
      children.push(breadcrumb_picker(locale~, dispatch, state, ctx, directory))
    }
    return @html.div(class="viewer-breadcrumb review-toolbar", children)
  }
  if review {
    let children : Array[@html.Html] = [
      @html.div(class="viewer-breadcrumb-row", path_row),
      @html.div(class="review-command-row", [
        review_mode_toolbar(locale~, dispatch, state, ctx),
        @html.span(
          class="review-control-divider",
          attrs=@html.Attrs::build().aria_hidden("true"),
          "",
        ),
        review_diff_layout_toggle(locale~, dispatch, state, ctx),
        review_comments_control(locale~, dispatch, state, ctx),
        review_tests_control(locale~, dispatch, state, ctx),
        @github_review.toolbar(
          locale~,
          state.github_review,
          dispatch.map(msg => GithubReview(msg)),
          current=ctx.github,
        ),
        review_navigation_controls(locale~, dispatch, state, ctx),
      ]),
      github_review_status(locale~, dispatch, state, ctx),
    ]
    if state.highlighted is Some(directory) {
      children.push(breadcrumb_picker(locale~, dispatch, state, ctx, directory))
    }
    @html.div(class="viewer-breadcrumb review-toolbar", children)
  } else {
    if state.highlighted is Some(directory) {
      path_row.push(breadcrumb_picker(locale~, dispatch, state, ctx, directory))
    }
    @html.div(
      class=if ctx.active_file is None {
        "viewer-breadcrumb hidden"
      } else {
        "viewer-breadcrumb"
      },
      path_row,
    )
  }
}

///|
/// Only an ordinary, loaded generated interface owns the diagram/source
/// presentation. Review and historical paths retain their code surfaces.
fn mbti_view_available(state : State, ctx : Ctx) -> Bool {
  guard ctx.active_history_diff is None && ctx.active_file is Some(path) else {
    return false
  }
  state.docs.get(path) is Some({ name, state: TabLoaded(..), review: None, .. }) &&
  uses_mbti_presentation(name)
}

///|
fn uses_mbti_diagram_surface(state : State, ctx : Ctx) -> Bool {
  guard mbti_view_available(state, ctx) && ctx.active_file is Some(path) else {
    return false
  }
  state.mbti_view_mode(path) == MbtiDiagram
}

///|
fn mbti_view_button(
  dispatch : @cmd.Emit[Msg],
  selected : MbtiViewMode,
  mode : MbtiViewMode,
  label : String,
) -> @html.Html {
  let active = selected == mode
  @ui.segmented_option(
    selection=Pressed(active),
    class="review-mode-button",
    on_click=if active {
      @cmd.none
    } else {
      dispatch(MbtiViewModeSelected(mode))
    },
    label,
  )
}

///|
fn mbti_view_toolbar(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  guard ctx.active_file is Some(path) else { return @html.nothing }
  let selected = state.mbti_view_mode(path)
  @ui.segmented_control(
    variant=Tinted,
    class="review-mode-toolbar mbti-view-toolbar",
    attrs=@html.Attrs::build()
      .role("group")
      .aria_label(
        match locale {
          SimplifiedChinese => "MBTI 视图"
          TraditionalChinese => "MBTI 檢視"
          Japanese => "MBTI ビュー"
          English => "MBTI view"
          Spanish => "Vista MBTI"
        },
      ),
    [
      mbti_view_button(
        dispatch,
        selected,
        MbtiDiagram,
        ui(locale, DiagramLabel),
      ),
      mbti_view_button(dispatch, selected, MbtiSource, ui(locale, SourceLabel)),
    ],
  )
}

///|
/// Whether `doc` at `path` is shown as Markdown source in the code Viewer
/// rather than rendered. Only an ordinary tab follows its Rendered/Source
/// selection; review and deleted-file previews keep the rendered surface.
/// The view's surface choice and the show command both ask this, so the
/// visible host always holds the model.
fn markdown_source_selected(
  state : State,
  path : @common.Uri,
  doc : Doc,
) -> Bool {
  doc.review is None &&
  uses_markdown_presentation(doc.name) &&
  state.markdown_view_mode(path) == MarkdownSource
}

///|
/// Whether `doc` at `path` is shown as a rendered MBTI diagram rather than
/// source. Only an ordinary tab follows its Source/Diagram selection, so
/// opening `.mbti` source never downloads the lazy diagram module.
fn mbti_diagram_selected(state : State, path : @common.Uri, doc : Doc) -> Bool {
  doc.review is None &&
  uses_mbti_presentation(doc.name) &&
  state.mbti_view_mode(path) == MbtiDiagram
}

///|
/// Only an ordinary, loaded Markdown file offers Rendered and Source.
/// Reviews and historical comparisons keep their own surfaces.
fn markdown_view_available(state : State, ctx : Ctx) -> Bool {
  guard ctx.active_history_diff is None && ctx.active_file is Some(path) else {
    return false
  }
  state.docs.get(path) is Some({ name, state: TabLoaded(..), review: None, .. }) &&
  uses_markdown_presentation(name)
}

///|
fn markdown_view_button(
  dispatch : @cmd.Emit[Msg],
  selected : MarkdownViewMode,
  mode : MarkdownViewMode,
  label : String,
) -> @html.Html {
  let active = selected == mode
  @ui.segmented_option(
    selection=Pressed(active),
    class="review-mode-button",
    on_click=if active {
      @cmd.none
    } else {
      dispatch(MarkdownViewModeSelected(mode))
    },
    label,
  )
}

///|
fn markdown_view_toolbar(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  guard ctx.active_file is Some(path) else { return @html.nothing }
  let selected = state.markdown_view_mode(path)
  @ui.segmented_control(
    variant=Tinted,
    class="review-mode-toolbar markdown-view-toolbar",
    attrs=@html.Attrs::build()
      .role("group")
      .aria_label(ui(locale, MarkdownView)),
    [
      markdown_view_button(
        dispatch,
        selected,
        MarkdownRendered,
        ui(locale, RenderedLabel),
      ),
      markdown_view_button(
        dispatch,
        selected,
        MarkdownSource,
        ui(locale, SourceLabel),
      ),
    ],
  )
}

///|
/// A package dependency graph belongs only to an ordinary, loaded file whose
/// exact basename is `moon.mod`. Reviews and historical comparisons retain
/// their source/diff surfaces even if their path names a module manifest.
fn moon_mod_view_available(state : State, ctx : Ctx) -> Bool {
  guard ctx.checkout_ready() &&
    ctx.active_history_diff is None &&
    ctx.active_file is Some(path) &&
    ctx.relative(path) is Some(_) else {
    return false
  }
  state.docs.get(path) is Some({ name, state: TabLoaded(..), review: None, .. }) &&
  uses_moon_mod_presentation(name)
}

///|
fn uses_package_diagram_surface(state : State, ctx : Ctx) -> Bool {
  guard moon_mod_view_available(state, ctx) && ctx.active_file is Some(path) else {
    return false
  }
  state.moon_mod_view_mode(path) == MoonModDependencies
}

///|
fn moon_mod_view_button(
  dispatch : @cmd.Emit[Msg],
  selected : MoonModViewMode,
  mode : MoonModViewMode,
  label : String,
) -> @html.Html {
  @ui.segmented_option(
    selection=Pressed(selected == mode),
    class="review-mode-button",
    // An already-selected failed dependency view treats another click as an
    // explicit retry; the update loop leaves every other same-mode click inert.
    on_click=dispatch(MoonModViewModeSelected(mode)),
    label,
  )
}

///|
fn moon_mod_view_toolbar(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  guard ctx.active_file is Some(path) else { return @html.nothing }
  let selected = state.moon_mod_view_mode(path)
  @ui.segmented_control(
    variant=Tinted,
    class="review-mode-toolbar moon-mod-view-toolbar",
    attrs=@html.Attrs::build()
      .role("group")
      .aria_label(ui(locale, MoonModuleView)),
    [
      moon_mod_view_button(
        dispatch,
        selected,
        MoonModDependencies,
        ui(locale, DependencyGraph),
      ),
      moon_mod_view_button(
        dispatch,
        selected,
        MoonModSource,
        ui(locale, SourceLabel),
      ),
    ],
  )
}

///|
/// Toolbar placement belongs to the review context, not to asynchronously
/// loaded diff inputs. Keep the same rows and controls while either side loads.
fn review_toolbar_visible(state : State, ctx : Ctx) -> Bool {
  ctx.active_history_diff is Some(_) ||
  (
    ctx.active_file is Some(path) &&
    state.docs.get(path) is Some({ review: Some(_), .. })
  )
}

///|
fn moon_diff_controls_visible(state : State, ctx : Ctx) -> Bool {
  if ctx.active_history_diff is Some(diff) {
    supports_moon_diff(diff.path.0)
  } else {
    review_toolbar_visible(state, ctx) &&
    ctx.active_file is Some(path) &&
    supports_moon_diff(path.path)
  }
}

///|
fn review_controls_pending(state : State, ctx : Ctx) -> Bool {
  state.review_navigation_display is Some(_) &&
  ctx.active_history_diff is None &&
  ctx.active_file is Some(path) &&
  state.docs.get(path) is Some(doc) &&
  doc.diff_is_pending()
}

///|
/// Whether both sides of the active history comparison have loaded.
fn history_diff_loaded(state : State, ctx : Ctx) -> Bool {
  ctx.active_history_diff is Some(diff) &&
  state.history_docs.get(history_diff_key(diff)) is Some(history) &&
  history.original.text() is Some(_) &&
  history.modified.text() is Some(_)
}

///|
fn full_diff_available(state : State, ctx : Ctx) -> Bool {
  let review_available = ctx.active_file is Some(path) &&
    state.docs.get(path) is Some(doc) &&
    doc.review is Some(_) &&
    doc.diff_content() is Some(_)
  let history_available = history_diff_loaded(state, ctx)
  review_available || history_available
}

///|
fn full_diff_ready(state : State, ctx : Ctx) -> Bool {
  let review_ready = ctx.active_file is Some(path) &&
    state.docs.get(path) is Some(doc) &&
    doc.review is Some({ view_mode: ReviewDiff, .. }) &&
    doc.diff_content() is Some(_)
  let history_ready = history_diff_loaded(state, ctx)
  review_ready || history_ready
}

///|
fn moon_diff_available(state : State, ctx : Ctx) -> Bool {
  let review_available = ctx.active_file is Some(path) &&
    supports_moon_diff(path.path) &&
    state.docs.get(path) is Some(doc) &&
    doc.review is Some(_) &&
    doc.diff_content() is Some(_)
  let history_available = ctx.active_history_diff is Some(diff) &&
    supports_moon_diff(diff.path.0) &&
    history_diff_loaded(state, ctx)
  review_available || history_available
}

///|
fn moon_diff_ready(state : State, ctx : Ctx) -> Bool {
  moon_diff_available(state, ctx) && full_diff_ready(state, ctx)
}

///|
/// Whether the visible comparison is the complete Line DiffEditor. A parked
/// Token/Tree preference does not affect non-MoonBit files, which always keep
/// the Line surface.
fn line_diff_ready(state : State, ctx : Ctx) -> Bool {
  full_diff_ready(state, ctx) &&
  (state.review_diff_mode == ReviewDiffLine || !moon_diff_ready(state, ctx))
}

///|
/// Line receives availability from its mounted provider. Token/Tree plans are
/// already nonempty change documents, so their aggregate navigation is ready
/// once at least one semantic item exists.
fn review_diff_navigation_enabled(state : State, ctx : Ctx) -> Bool {
  guard ctx.active_history_diff is Some(_) ||
    reviewable_changes(state).any(change => !state.is_change_reviewed(change)) else {
    return false
  }
  if active_review_position(state, ctx) is Some((_, _, total)) && total > 1 {
    return true
  }
  if line_diff_ready(state, ctx) {
    state.review_diff_navigation_available
  } else {
    full_diff_ready(state, ctx) &&
    !semantic_sections(state.semantic_review_plan).is_empty()
  }
}

///|
fn ReviewDiffMode::label(
  locale~ : @i18n.Locale = English,
  self : ReviewDiffMode,
) -> String {
  match self {
    ReviewDiffLine => ui(locale, LineLabel)
    ReviewDiffToken => ui(locale, TokenLabel)
    ReviewDiffTree => ui(locale, TreeLabel)
  }
}

///|
fn ReviewDiffMode::attribute(self : ReviewDiffMode) -> String {
  match self {
    ReviewDiffLine => "line"
    ReviewDiffToken => "token"
    ReviewDiffTree => "tree"
  }
}

///|
fn review_diff_mode_button(
  locale~ : @i18n.Locale = English,
  mode : ReviewDiffMode,
  active : Bool,
  on_click : @cmd.Cmd,
  enabled~ : Bool,
) -> @html.Html {
  @ui.segmented_option(
    selection=Pressed(active),
    class="review-mode-button",
    title=match locale {
      SimplifiedChinese => "使用\{mode.label(locale~)}差异"
      TraditionalChinese => "使用\{mode.label(locale~)}差異"
      Japanese => "\{mode.label(locale~)}差分を使用"
      English => "Use \{mode.label(locale~)} diff"
      Spanish => "Usar diferencias de \{mode.label(locale~)}"
    },
    disabled=!enabled,
    on_click~,
    attrs=@html.Attrs::build()
      .data_set("diff-mode", mode.attribute())
      .aria_label(
        match locale {
          SimplifiedChinese => "\{mode.label(locale~)}差异"
          TraditionalChinese => "\{mode.label(locale~)}差異"
          Japanese => "\{mode.label(locale~)}差分"
          English => "\{mode.label(locale~)} diff"
          Spanish => "Diferencias de \{mode.label(locale~)}"
        },
      ),
    mode.label(locale~),
  )
}

///|
fn review_mode_toolbar(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  guard ctx.active_file is Some(path) &&
    state.docs.get(path) is Some(doc) &&
    doc.review is Some(review) else {
    return @html.span(class="review-mode-toolbar hidden", "")
  }
  let diff = review.view_mode == ReviewDiff
  let enabled = doc.diff_content() is Some(_)
  let moon = supports_moon_diff(path.path)
  let children : Array[@html.Html] = [
    @ui.segmented_option(
      selection=Pressed(!diff),
      class="review-mode-button",
      title=ui(locale, ShowFile),
      disabled=!enabled,
      on_click=if diff { dispatch(ToggleReviewDiff) } else { @cmd.none },
      attrs=@html.Attrs::build()
        .data_set("review-mode", "file")
        .aria_label(ui(locale, FileView)),
      ui(locale, FileLabel),
    ),
    @html.span(
      class="review-mode-divider",
      attrs=@html.Attrs::build().aria_hidden("true"),
      "",
    ),
    review_diff_mode_button(
      locale~,
      enabled~,
      ReviewDiffLine,
      diff && (!moon || state.review_diff_mode == ReviewDiffLine),
      if moon {
        dispatch(ReviewDiffModeSelected(ReviewDiffLine))
      } else if diff {
        @cmd.none
      } else {
        dispatch(ToggleReviewDiff)
      },
    ),
  ]
  if moon {
    children.push(
      review_diff_mode_button(
        locale~,
        enabled~,
        ReviewDiffToken,
        diff && state.review_diff_mode == ReviewDiffToken,
        dispatch(ReviewDiffModeSelected(ReviewDiffToken)),
      ),
    )
    children.push(
      review_diff_mode_button(
        locale~,
        enabled~,
        ReviewDiffTree,
        diff && state.review_diff_mode == ReviewDiffTree,
        dispatch(ReviewDiffModeSelected(ReviewDiffTree)),
      ),
    )
  }
  @ui.segmented_control(
    variant=Tinted,
    class=if review_controls_pending(state, ctx) {
      "review-mode-toolbar pending"
    } else {
      "review-mode-toolbar"
    },
    attrs=@html.Attrs::build()
      .role("toolbar")
      .aria_label(ui(locale, ReviewMode)),
    children,
  )
}

///|
/// Historical comparisons have no File surface, but retain the same explicit
/// MoonBit comparison algorithms as changed-file reviews.
fn review_diff_mode_toolbar(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  guard moon_diff_controls_visible(state, ctx) else {
    return @html.span(class="review-mode-toolbar hidden", "")
  }
  @ui.segmented_control(
    variant=Tinted,
    class="review-mode-toolbar review-history-mode-toolbar",
    attrs=@html.Attrs::build()
      .role("toolbar")
      .aria_label(ui(locale, ComparisonAlgorithm)),
    [
      review_diff_mode_button(
        locale~,
        enabled=moon_diff_ready(state, ctx),
        ReviewDiffLine,
        state.review_diff_mode == ReviewDiffLine,
        dispatch(ReviewDiffModeSelected(ReviewDiffLine)),
      ),
      review_diff_mode_button(
        locale~,
        enabled=moon_diff_ready(state, ctx),
        ReviewDiffToken,
        state.review_diff_mode == ReviewDiffToken,
        dispatch(ReviewDiffModeSelected(ReviewDiffToken)),
      ),
      review_diff_mode_button(
        locale~,
        enabled=moon_diff_ready(state, ctx),
        ReviewDiffTree,
        state.review_diff_mode == ReviewDiffTree,
        dispatch(ReviewDiffModeSelected(ReviewDiffTree)),
      ),
    ],
  )
}

///|
fn review_comments_control(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  let ignored = state.review_diff_ignore_comments
  review_diff_filter_toggle(
    locale~,
    dispatch,
    state,
    ctx,
    ignored~,
    label=IgnoreComments,
    title=if ignored { IncludeComments } else { IgnoreCommentChanges },
    text=if ignored { CommentsIgnored } else { CommentsIncluded },
    toggle=ToggleReviewDiffIgnoreComments,
  )
}

///|
fn review_tests_control(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  let ignored = state.review_diff_ignore_tests
  review_diff_filter_toggle(
    locale~,
    dispatch,
    state,
    ctx,
    ignored~,
    label=IgnoreTests,
    title=if ignored { IncludeTests } else { IgnoreTestBlocks },
    text=if ignored { TestsIgnored } else { TestsIncluded },
    toggle=ToggleReviewDiffIgnoreTests,
  )
}

///|
fn review_diff_filter_toggle(
  locale~ : @i18n.Locale,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  ignored~ : Bool,
  label~ : UiMessage,
  title~ : UiMessage,
  text~ : UiMessage,
  toggle~ : Msg,
) -> @html.Html {
  guard moon_diff_controls_visible(state, ctx) else {
    return @html.span(class="review-filter-toggle hidden", "")
  }
  let ready = full_diff_ready(state, ctx)
  let semantic = state.review_diff_mode != ReviewDiffLine
  let enabled = ready && semantic
  let pending = semantic && review_controls_pending(state, ctx)
  let pressed = (enabled || pending) && ignored
  @ui.button(
    variant=Secondary,
    compact=true,
    class="review-filter-toggle" + (if pending { " pending" } else { "" }),
    title=ui(
      locale,
      if !ready {
        AvailableDiff
      } else if !semantic {
        AvailableTokenTree
      } else {
        title
      },
    ),
    disabled=!enabled,
    on_click=dispatch(toggle),
    attrs=@html.Attrs::build()
      .aria_label(ui(locale, label))
      .aria_pressed(pressed.to_string()),
    ui(locale, text),
  )
}

///|
/// Retain the last complete navigation while a replacement is preparing.
fn review_navigation_controls(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  guard state.review_navigation_display is Some(display) else {
    return @html.nothing
  }
  let pending = !review_navigation_complete(state, ctx)
  @html.div(
    class="review-navigation-controls",
    attrs=@html.Attrs::build()
      .id("review-navigation-controls")
      .aria_busy(pending.to_string())
      .inert(pending),
    [
      review_navigation_view(locale~, dispatch, display),
      match display.hunk_toggle {
        Some((hunk_state, disabled)) =>
          review_hunk_toggle_button(locale~, dispatch, hunk_state, disabled)
        None => @html.nothing
      },
    ],
  )
}

///|
/// One navigation group walks changes, then files, and wraps the review queue.
fn review_diff_navigation(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  let display = current_review_navigation_display(state, ctx)
  guard full_diff_available(state, ctx) || display.file_position is Some(_) else {
    return @html.span(class="review-diff-navigation hidden", "")
  }
  review_navigation_view(locale~, dispatch, display)
}

///|
fn review_navigation_view(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  display : ReviewNavigationDisplay,
) -> @html.Html {
  let file_position = display.file_position
  let position = display.position
  let enabled = display.enabled
  let controls : Array[@html.Html] = []
  if file_position is Some((index, total)) {
    controls.push(
      @html.span(
        class="review-nav-position",
        dynamic_text(
          locale,
          DFilePosition((index + 1).to_string(), total.to_string()),
        ),
      ),
    )
  }
  if position is Some(position) {
    controls.push(
      @html.span(
        class="review-hunk-position",
        attrs=@html.Attrs::build()
          .aria_label(
            dynamic_text(
              locale,
              DHunkPosition(
                position.current.to_string(),
                position.total.to_string(),
              ),
            ),
          )
          .aria_live("polite"),
        dynamic_text(
          locale,
          DChangePosition(
            position.current.to_string(),
            position.total.to_string(),
          ),
        ),
      ),
    )
  }
  controls.push(
    @rui.button(
      variant=Ghost,
      size=IconXs,
      title=ui(locale, PreviousChangeShortcut),
      disabled=!enabled,
      on_click=dispatch(RevealPreviousReviewDiffChange),
      attrs=@html.Attrs::build()
        .data_set("action", "previous-diff-change")
        .aria_label(ui(locale, PreviousChange))
        .aria_keyshortcuts("p Shift+F7"),
      @icons.icon(@icons.icon_arrow_up),
    ),
  )
  controls.push(
    @rui.button(
      variant=Ghost,
      size=IconXs,
      title=ui(locale, NextChangeShortcut),
      disabled=!enabled,
      on_click=dispatch(RevealNextReviewDiffChange),
      attrs=@html.Attrs::build()
        .data_set("action", "next-diff-change")
        .aria_label(ui(locale, NextChange))
        .aria_keyshortcuts("n F7"),
      @icons.icon(@icons.icon_arrow_down),
    ),
  )
  @html.div(
    class="review-diff-navigation",
    attrs=@html.Attrs::build()
      .id("review-change-navigation")
      .role("group")
      .aria_label(ui(locale, DiffNavigation)),
    controls,
  )
}

///|
fn review_hunk_toggle_button(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  hunk_state : ReviewHunkState,
  disabled : Bool,
) -> @html.Html {
  let viewed = hunk_state is ReviewHunkViewed
  @html.button(
    type_="button",
    class=if viewed {
      "review-badge review-progress reviewed"
    } else {
      "review-badge review-progress"
    },
    title=if disabled {
      ui(locale, FileReviewed)
    } else if viewed {
      ui(locale, MarkHunkUnviewedShortcut)
    } else {
      ui(locale, MarkHunkViewedShortcut)
    },
    disabled~,
    on_click=dispatch(ToggleActiveReviewHunk),
    attrs=@html.Attrs::build()
      .aria_label(
        if disabled {
          ui(locale, HunkViewed)
        } else if viewed {
          ui(locale, UnmarkHunkViewed)
        } else {
          ui(locale, MarkHunkViewedLabel)
        },
      )
      .aria_keyshortcuts("m")
      .aria_pressed(
        match hunk_state {
          ReviewHunkUnviewed => "false"
          ReviewHunkPartial => "mixed"
          ReviewHunkViewed => "true"
        },
      ),
    match hunk_state {
      ReviewHunkUnviewed => ui(locale, MarkViewed)
      ReviewHunkPartial => "◐ Mark viewed"
      ReviewHunkViewed => "✓ Viewed"
    },
  )
}

///|
/// Line keeps its two models mounted while Token/Tree reuse one section plan;
/// this explicit pair changes either presentation. File mode preserves the
/// preference but disables both choices until the next review reveal.
fn review_diff_layout_toggle(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  guard review_toolbar_visible(state, ctx) else {
    return @html.span(class="review-layout-control hidden", "")
  }
  let ready = full_diff_ready(state, ctx)
  let pending = review_controls_pending(state, ctx)
  let shown_ready = ready || pending
  let inline = state.effective_diff_layout(ctx) == ReviewInline
  @ui.segmented_control(
    variant=Tinted,
    class=if pending {
      "review-layout-control pending"
    } else if ready {
      "review-layout-control"
    } else {
      "review-layout-control disabled"
    },
    attrs=@html.Attrs::build().role("group").aria_label(ui(locale, DiffLayout)),
    [
      @ui.segmented_option(
        selection=Pressed(shown_ready && !inline),
        class="review-layout-button",
        title=ui(locale, SideBySideHint),
        disabled=!ready,
        on_click=if ready && inline {
          dispatch(ToggleReviewDiffLayout)
        } else {
          @cmd.none
        },
        attrs=@html.Attrs::build()
          .data_set("layout", "side-by-side")
          .aria_label(ui(locale, SplitDiffLayout)),
        ui(locale, SplitLabel),
      ),
      @ui.segmented_option(
        selection=Pressed(shown_ready && inline),
        class="review-layout-button",
        title=ui(locale, UnifiedDiffHint),
        disabled=!ready,
        on_click=if ready && !inline {
          dispatch(ToggleReviewDiffLayout)
        } else {
          @cmd.none
        },
        attrs=@html.Attrs::build()
          .data_set("layout", "inline")
          .aria_label(ui(locale, UnifiedDiffLayout)),
        ui(locale, UnifiedLabel),
      ),
    ],
  )
}

///|
/// Floating one-level directory browser opened by a breadcrumb. It shares the
/// explorer's cache and filesystem messages, but not its expanded/collapsed
/// presentation, so it can stay compact over the source viewer.
fn breadcrumb_picker(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  directory : @pathx.Relative,
) -> @html.Html {
  let label = if directory.is_root() {
    ui(locale, WorkspaceLabel)
  } else {
    basename(directory)
  }
  let listed = state.children.get(directory)
  let rows : Array[@html.Html] = match listed {
    Some(entries) if entries.is_empty() =>
      [@ui.list_message(ui(locale, EmptyFolder))]
    Some(entries) =>
      [
        for index, entry in entries => {
          breadcrumb_picker_row(
            dispatch,
            ctx,
            directory,
            entry,
            index,
            entries.length(),
          )
        }
      ]
    None if state.loading.contains(directory) =>
      [@ui.list_message(ui(locale, LoadingLabel))]
    None =>
      [
        @ui.list_message(
          tone=Error,
          match state.directory_errors.get(directory) {
            Some(message) =>
              dynamic_text(locale, DFolderFailed(message.text(locale)))
            None => ui(locale, CannotLoadFolder)
          },
        ),
      ]
  }
  let count = match listed {
    Some(entries) => entries.length().to_string()
    None => ""
  }
  @html.div(
    class="breadcrumb-picker",
    attrs=@html.Attrs::build().id(BreadcrumbPickerId),
    [
      @html.div(class="breadcrumb-picker-heading", [
        @html.span(class="breadcrumb-picker-heading-icon", @icons.icon_folder()),
        @html.span(class="breadcrumb-picker-title", label),
        @html.span(class="breadcrumb-picker-count", count),
        @html.span(
          class=if state.loading.contains(directory) {
            "breadcrumb-picker-loading"
          } else {
            "breadcrumb-picker-loading hidden"
          },
          ui(locale, RefreshingLabel),
        ),
      ]),
      @html.div(
        class="breadcrumb-picker-list",
        attrs=@html.Attrs::build()
          .role("menu")
          .aria_label(dynamic_text(locale, DFilesIn(label.to_string()))),
        rows,
      ),
    ],
  )
}

///|
fn breadcrumb_picker_row(
  dispatch : @cmd.Emit[Msg],
  ctx : Ctx,
  directory : @pathx.Relative,
  entry : FileEntry,
  index : Int32,
  total : Int32,
) -> @html.Html {
  let selected = !entry.is_dir &&
    ctx.active_file is Some(active) &&
    ctx.relative(active) == Some(entry.path)
  let on_click = if entry.is_dir {
    dispatch(RevealDirectory(entry.path))
  } else {
    dispatch(FileSelected(path=entry.path, name=entry.name))
  }
  @ui.picker_row(
    entry.name,
    if entry.is_dir {
      @icons.icon_folder()
    } else {
      workspace_file_icon(entry.name, class="breadcrumb-picker-icon")
    },
    Compact(on_click, disabled=false),
    selected~,
    attrs=@html.Attrs::build()
      .title(entry.path.0)
      .id(breadcrumb_entry_id(index))
      .role("menuitem")
      .data_set("path", entry.path.0)
      .aria_current(if selected { "page" } else { "false" })
      .on_keydown(event => {
        match @menu.navigation(event) {
          Some(Dismiss) => dispatch(HighlightCleared(directory))
          Some(Move(target)) => {
            guard target.index(Some(index), total, wrap=false) is Some(next) &&
              next != index else {
              return @cmd.none
            }
            event.prevent_default()
            focus_after_render(breadcrumb_entry_id(next))
          }
          None if entry.is_dir && event.key() == "ArrowRight" => {
            event.prevent_default()
            dispatch(RevealDirectory(entry.path))
          }
          _ => @cmd.none
        }
      }),
    trailing=@html.span(
      class=if entry.is_dir {
        "breadcrumb-picker-chevron"
      } else {
        "breadcrumb-picker-chevron hidden"
      },
      "›",
    ),
  )
}

///|
/// Progress control for the exact Changes row attached to the active review.
/// Keeping it beside the diff-mode badge makes completion explicit without
/// turning an ordinary file open into review state.
fn review_progress(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  guard ctx.active_file is Some(path) &&
    state.docs.get(path) is Some({ review: Some(review), .. }) &&
    state.changes is ChangeListReady(files~, ..) &&
    files.contains(review.selected) else {
    return @html.span(class="review-badge hidden", "")
  }
  let progress = state.changed_file_review_state(review.selected)
  let reviewed = progress is ReviewComplete
  @html.button(
    type_="button",
    class=match progress {
      ReviewComplete => "review-badge review-progress reviewed"
      ReviewInProgress => "review-badge review-progress"
      ReviewUnviewed => "review-badge review-progress"
    },
    title=if reviewed {
      ui(locale, ReturnReviewQueue)
    } else {
      ui(locale, MarkChangedReviewed)
    },
    on_click=dispatch(ToggleReviewProgress),
    attrs=@html.Attrs::build()
      .aria_label(
        if reviewed {
          ui(locale, MarkFileUnreviewed)
        } else {
          ui(locale, MarkFileReviewed)
        },
      )
      .aria_pressed(
        match progress {
          ReviewComplete => "true"
          ReviewInProgress => "mixed"
          ReviewUnviewed => "false"
        },
      ),
    match progress {
      ReviewComplete => "✓ Reviewed"
      ReviewInProgress => "◐ In progress"
      ReviewUnviewed => ui(locale, MarkReviewed)
    },
  )
}

///|
/// Compact review control beside the active path. Textual reviews toggle the
/// full diff; unavailable reviews retain a non-interactive status. Loading uses
/// the delayed overlay so it cannot change the breadcrumb layout.
fn review_badge(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  let (text, title, action, pressed) = match ctx.active_file {
    Some(path) =>
      match state.docs.get(path) {
        Some(doc) if doc.diff_content() is Some(_) =>
          match doc.review {
            Some({ view_mode: ReviewDiff, .. }) =>
              (
                ui(locale, ViewFile),
                ui(locale, ReturnSourcePreview),
                true,
                true,
              )
            Some({ view_mode: ReviewSource, .. }) =>
              (ui(locale, ViewFullDiff), ui(locale, FullDiffHint), true, false)
            None => return @html.nothing
          }
        Some(
          {
            state: TabDeleted,
            review: Some({ baseline: ReviewContent(_), .. }),
            ..
          },
        ) =>
          (
            ui(locale, DeletedBaseline),
            ui(locale, DeletedBaselineHint),
            false,
            false,
          )
        Some(
          {
            state: TabReadFailed(_),
            review: Some({ baseline: ReviewContent(_), .. }),
            ..
          },
        ) =>
          (
            ui(locale, WorkingUnavailable),
            ui(locale, WorkingUnavailableHint),
            false,
            false,
          )
        Some({ state: TabBinary, review: Some(_), .. })
        | Some({ state: TabOversized, review: Some(_), .. })
        | Some({ state: TabReadFailed(_), review: Some(_), .. }) =>
          (
            ui(locale, DiffUnavailable),
            ui(locale, NotTextPreview),
            false,
            false,
          )
        // Loading is presented only by the delayed, non-layout overlay.
        Some({ review: Some({ baseline: ReviewLoading, .. }), .. }) =>
          return @html.nothing
        Some(
          {
            state: TabDeleted,
            review: Some({ baseline: ReviewMissing, .. }),
            ..
          },
        ) =>
          (ui(locale, DeletedNoBaseline), ui(locale, NoBaseline), false, false)
        Some({ name, review: Some({ baseline: ReviewContent(_), .. }), .. }) if name.has_suffix(
            ".md",
          ) =>
          (
            ui(locale, RenderedNoGutter),
            ui(locale, MarkdownGutterHint),
            false,
            false,
          )
        Some({ name, review: Some({ baseline: ReviewMissing, .. }), .. }) if name.has_suffix(
            ".md",
          ) =>
          (
            ui(locale, RenderedNoGutter),
            ui(locale, NewMarkdownHint),
            false,
            false,
          )
        Some({ review: Some({ baseline: ReviewContent(_), .. }), .. }) =>
          (
            ui(locale, DiffBaseline),
            ui(locale, QuickDiffBaseline),
            false,
            false,
          )
        Some({ review: Some({ baseline: ReviewMissing, .. }), .. }) =>
          (ui(locale, NewNoBaseline), ui(locale, NewBaselineHint), false, false)
        Some({ review: Some({ baseline: ReviewBinary, .. }), .. }) =>
          (
            ui(locale, DiffUnavailable),
            ui(locale, BinaryBaseline),
            false,
            false,
          )
        Some({ review: Some({ baseline: ReviewOversized, .. }), .. }) =>
          (ui(locale, DiffUnavailable), ui(locale, LargeBaseline), false, false)
        Some({ review: Some({ baseline: ReviewFailed(message), .. }), .. }) =>
          (
            ui(locale, DiffUnavailable),
            ui(locale, BaselineFailedPrefix) + message,
            false,
            false,
          )
        _ => return @html.nothing
      }
    None => return @html.nothing
  }
  if action {
    @html.button(
      type_="button",
      class="review-badge review-badge-action",
      title~,
      on_click=dispatch(ToggleReviewDiff),
      attrs=@html.Attrs::build()
        .aria_label(ui(locale, FullDiff))
        .aria_pressed(pressed.to_string()),
      text,
    )
  } else {
    @html.span(
      class="review-badge",
      title~,
      attrs=@html.Attrs::build().role("status").aria_live("polite"),
      text,
    )
  }
}

///|
/// A single leading slot holds the disclosure arrow or the file glyph.
fn tree_row(
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  entry : FileEntry,
  depth : Int32,
  focus : @pathx.Relative?,
) -> @html.Html {
  let siblings = state.children
    .get(FileChange::parent(entry.path))
    .unwrap_or([])
  let position = siblings.search_by(item => item.path == entry.path)
  let selected = ctx.active_file is Some(active) &&
    ctx.relative(active) == Some(entry.path)
  let (attrs, leading) = tree_row_parts(
    class=if entry.is_dir { "tree-dir" } else { "tree-file" },
    path=entry.path,
    label=entry.name,
    depth~,
    position~,
    siblings=siblings.length(),
    selected~,
    focused=focus == Some(entry.path),
    slot=if entry.is_dir {
      Directory(state.expanded.contains(entry.path))
    } else {
      File(workspace_file_icon(entry.name, class="tree-entry-icon"))
    },
  )
  let attrs = attrs
    .id("workspace-tree-\{entry.path.0}")
    .data_set("context-file", entry.path.0)
    .on_focus(_ => dispatch(TreeFocused(entry.path)))
    .on_keydown(event => {
      if event.alt_key() || event.ctrl_key() || event.meta_key() {
        return @cmd.none
      }
      let action = tree_key_action(state, entry, event.key())
      if action is Some(_) {
        event.prevent_default()
      }
      match action {
        Some(TreeMove(path)) => focus_tree_after_render(Some(path))
        Some(TreeToggle) => dispatch(DirToggle(entry.path))
        Some(TreeOpen) =>
          dispatch(FileSelected(path=entry.path, name=entry.name))
        Some(TreeStay) | None => @cmd.none
      }
    })
  let attrs = if ctx.root() is Some(root) {
    attrs.data_set(
      if entry.is_dir {
        "context-workspace-dir"
      } else {
        "context-workspace-file"
      },
      @resource.join_relative(root, entry.path).to_string(),
    )
  } else {
    attrs
  }
  @html.div(
    attrs~,
    on_click=@cmd.batch([
      focus_tree_after_render(Some(entry.path)),
      if entry.is_dir {
        dispatch(DirToggle(entry.path))
      } else {
        dispatch(FileSelected(path=entry.path, name=entry.name))
      },
    ]),
    [
      leading,
      @html.span(class="tree-name", entry.name),
      // Decorative guides never intercept clicks or change the label's slot.
      @html.span(
        class="tree-indent-guides",
        attrs=@html.Attrs::build().aria_hidden("true"),
        @html.nothing,
      ),
    ],
  )
}

///|
fn workspace_file_icon(name : String, class~ : String) -> @html.Html {
  let hidden = @html.Attrs::build().aria_hidden("true")
  let lower = name.to_lower()
  let icon = match lower {
    _ if lower.has_suffix(".mbt") =>
      return @html.span(
        class=class + " moonbit-file",
        attrs=hidden,
        @html.nothing,
      )
    "moon.mod" | "moon.mod.json" => @icons.icon_extensions()
    "moon.pkg" | "moon.pkg.json" => @icons.icon_package()
    _ if lower.has_suffix(".md") || lower.has_suffix(".markdown") =>
      @html.span(class="codicon codicon-markdown", "")
    _ =>
      @icons.codicon(
        @workspace_file_ref.file_icon_path(@workspace_file_ref.file_kind(name)),
      )
  }
  @html.span(class~, attrs=hidden, [icon])
}

///|
fn review_filter_controls(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
) -> @html.Html {
  @html.div(class="review-filter-controls", [
    @html.div(
      class="review-filter-scope",
      attrs=@html.Attrs::build().id("review-filter-scope"),
      match state.git_graph_selected {
        Some(commit) => ui(locale, FilteringCommit) + short_commit(commit)
        None => ui(locale, FilteringWorkingTree)
      },
    ),
    @html.div(class="review-path-filter", [
      @rui.input(
        input_type=@html.InputType::Text,
        value=state.change_path_filter,
        placeholder=ui(locale, FilterFilesPath),
        on_input=dispatch.map(value => ChangePathFilterChanged(value)),
        attrs=@html.Attrs::build()
          .id("review-path-filter-input")
          .data_set("focus-owner", "")
          .aria_describedby("review-filter-scope")
          .aria_label(ui(locale, FilterChangedPath))
          .on_keydown(event => {
            if event.key() == "Escape" && !state.change_path_filter.is_empty() {
              event.prevent_default()
              event.stop_propagation()
              dispatch(ChangePathFilterChanged(""))
            } else {
              @cmd.none
            }
          }),
      ),
      change_extension_filter(locale~, dispatch, state),
      @rui.button(
        variant=Outline,
        disabled=state.change_path_filter.is_empty() &&
          state.change_extensions is None,
        on_click=@cmd.batch([
          dispatch(ChangeFiltersCleared),
          focus_change_filter_after_render(),
        ]),
        attrs=@html.Attrs::build().aria_label(ui(locale, ClearFilters)),
        ui(locale, ClearLabel),
      ),
    ]),
    match review_filter_inventory(state) {
      Some(files) if !state.change_path_filter.is_empty() ||
        state.change_extensions is Some(_) => {
        let filter = state.review_file_filter()
        let count = files.count_if(file => {
          filter.matches(file.path, file.original)
        })
        @html.div(
          class="review-filter-count",
          attrs=@html.Attrs::build().role("status"),
          dynamic_text(
            locale,
            DShowingFiles(count.to_string(), files.length().to_string()),
          ),
        )
      }
      _ => @html.nothing
    },
  ])
}

///|
fn focus_change_filter_after_render() -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if @dom.document()
        .get_element_by_id("review-path-filter-input")
        .to_option()
        is Some(input) &&
        input.to_html_element() is Some(element) {
        element.focus()
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn change_extension_filter(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
) -> @html.Html {
  let options = change_extension_options(state)
  let label = match state.change_extensions {
    None => ui(locale, FileTypes)
    Some(selected) if selected.is_empty() => ui(locale, NoFileTypes)
    Some(selected) =>
      selected.map(value => extension_label(locale~, value)).join(", ")
  }
  @html.div(class="toolbar-filter", [
    @rui.button(
      variant=Outline,
      class="review-type-trigger",
      disabled=review_filter_inventory(state) is None,
      title=label,
      attrs=@html.Attrs::build()
        .id("review-file-types-trigger")
        .aria_label(
          ui(locale, FilterExtensionPrefix) +
          (if state.change_extensions is None {
            ui(locale, AllFileTypes)
          } else {
            label
          }),
        )
        .aria_describedby("review-filter-scope")
        .aria_haspopup("dialog")
        .aria_controls("review-file-types")
        .attribute("popovertarget", "review-file-types"),
      [
        @html.span(class="ellipsis-label", label),
        @icons.icon(@icons.icon_chevron_down),
      ],
    ),
    @ui.menu_surface(
      class="review-type-options",
      attrs=@html.Attrs::build()
        .id("review-file-types")
        .popover("auto")
        .role("dialog")
        .aria_label(ui(locale, FileTypes)),
      [
        @html.div(class="review-type-heading", ui(locale, FileTypes)),
        ..options.map(option => {
          @html.label(class="review-type-option", [
            @html.input(
              input_type=@html.InputType::Checkbox,
              checked=state.change_extensions is None ||
                (
                  state.change_extensions is Some(selected) &&
                  selected.contains(option.0)
                ),
              on_change=dispatch.map(_ => ChangeExtensionToggled(option.0)),
              attrs=@html.Attrs::build().aria_label(
                extension_label(locale~, option.0),
              ),
            ),
            @html.span(extension_label(locale~, option.0)),
            @html.span(class="review-type-count", option.1.to_string()),
          ])
        }),
        if options.is_empty() {
          @html.div(ui(locale, NoChangedTypes))
        } else {
          @html.nothing
        },
      ],
    ),
  ])
}

///|
fn review_git_layout(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  git_graph_handle~ : @html.Html = @html.nothing,
) -> @html.Html {
  @html.div(class="review-filter-layout", [
    review_filter_controls(locale~, dispatch, state),
    review_git_sections(locale~, dispatch, state, ctx, git_graph_handle~),
  ])
}
