// The embedded read-only code viewer (moonbitlang/editor). Rabbita has
// no escape hatch for a foreign DOM widget, so the source viewer and Line
// full-file comparison each own a stable, never-diffed host element. The view
// renders those hosts empty, and after the first paint each widget attaches its
// imperative DOM. Diagrams use their own stable siblings, and Token/Tree uses
// another stable sibling containing keyed,
// empty per-section hosts; each receives a real DiffEditor. Every top-level
// stays independent, so no global monotonic line mapping is synthesized.

///|
/// The id of the stable element the viewer attaches into; the panel view must
/// render exactly one empty element with this id.
const ViewerHostId = "viewer-host"

///|
/// The stable sibling host for rich Markdown source presentation. Selection
/// is an explicit desktop policy; the code-only Viewer never changes its own
/// presentation from model metadata.
const MarkdownViewerHostId = "markdown-viewer-host"

///|
/// The stable sibling host for the UML rendering of an ordinary generated
/// MoonBit interface. The code Viewer keeps the same source model mounted
/// behind it so switching back to source is non-destructive.
const MbtiDiagramHostId = "mbti-diagram-host"

///|
/// The stable sibling host for a `moon.mod` package-dependency graph. Its
/// source is produced asynchronously by the Desktop Host, while the ordinary
/// code Viewer keeps the manifest model mounted behind it.
const PackageDiagramHostId = "package-diagram-host"

///|
/// The stable sibling host reserved for the switchable DiffEditor.
const DiffEditorHostId = "diff-editor-host"

///|
/// The stable sibling host for Token/Tree semantic review. Rabbita owns its
/// section chrome and the imperative section DiffEditors own their host DOM.
const SemanticReviewHostId = "semantic-review-host"

///|
/// A model in this URI scheme is a Git HEAD snapshot, not a document the
/// current host language tools can answer for. The live provider selector is
/// intentionally restricted to `@resource.Scheme` (see lsp.mbt).
const OriginalRevisionScheme = "openseek-review-original"

///|
/// Both sides of a historical comparison are immutable Git objects. Keeping a
/// separate inert scheme ensures current-checkout language providers never
/// answer hover/navigation requests for either revision.
const HistoryRevisionScheme = "openseek-git-history"

///|
/// The `MarkerService` owner for the language server's diagnostics — Monaco
/// keys markers by owner so one source's set replaces cleanly.
const DiagnosticsOwner = "moon-lsp"

///|
/// Fallback when `--font-family-mono` is unavailable (headless tests or before
/// stylesheets apply). Live mounts read `--font-family-mono` from `:root` so
/// `desktop/styles/tokens.css` stays the single source of truth.
const DefaultEditorFontFamily = "monospace"

///|
/// Startup fallback before `apply_app_font_size` supplies the actual CSS size.
/// Keep in sync with the root default `--font-size-base` in
/// `desktop/styles/tokens.css`, not the Viewer's independent library defaults.
const DefaultEditorFontSize : Double = 15.0

///|
/// The viewer's imperative state — the attached widget, its services, and the
/// document it currently shows. None of this may live in the Rabbita model
/// (the virtual DOM must not own imperative DOM state), so it is collected
/// into this one module-level instance instead of loose globals.
priv struct ViewerHost {
  // The code-only source Viewer. `None` until the first
  // `request_viewer_mount` finds the host element in the DOM — the Viewer API constructs attached
  // (`Viewer::create`), so creation and mounting are one step. The host is
  // rendered on every screen from the first paint, and every file read is
  // batched behind a mount request whose after-render tick precedes the async
  // reply, so by the time a document arrives the viewer exists.
  mut viewer : @viewer.Viewer?
  // The stable source host lives for the app's lifetime. Observe its box so
  // CSS drawer animations keep the code viewport measured through the final
  // frame, just as the Markdown and diff widgets observe their own hosts.
  mut _viewer_resize_observer : @common.Disposable?
  // Kept separate from the source Viewer so a Diff/Source toggle preserves
  // the source model, selection, folding, and scroll state. DiffEditor owns
  // two code kernels directly rather than wrapping public Viewers.
  mut diff_editor : @viewer.DiffEditor?
  review_hunk_actions : Ref[ReviewHunkActionBinding?]
  // Exact host inputs for the installed review pair. Models normalize CRLF,
  // so model text cannot identify the original input across async updates.
  mut review_diff_inputs : (String, String)?
  // Rich Markdown is a separate public surface, never a presentation branch
  // inside the code Viewer. It shares product services but owns its own model
  // and view-state lifetime.
  mut markdown_viewer : @viewer.MarkdownViewer?
  // The MBTI host uses the same interactive SVG viewport as diagrams rendered
  // in Markdown. Cache the rendered input so unrelated app updates do not
  // repeat UML layout while its stable host remains mounted.
  mut mbti_resource : String?
  mut mbti_source : String?
  mbti_slot : DiagramSlot
  // Package graph layout is also imperative. Cache the complete presentation
  // so root-level sync messages cannot recreate a loading/error live region or
  // make a screen reader announce the same status repeatedly.
  mut package_graph : PackageGraphState?
  package_slot : DiagramSlot
  // Desired full-comparison layout survives a pre-mount command in the same
  // way font settings do for the source Viewer.
  mut diff_options : @viewer.DiffEditorOptions
  // A positioned transcript link keeps its caret collapsed at the requested
  // column. This persistent whole-line decoration makes the destination visible
  // without turning the line into a selection and opening Comment UI. Symbol
  // navigation uses a fresh, short-lived collection instead (see below).
  mut point_range_highlight : @viewer.EditorDecorationsCollection?
  // Workspace Search owns one persistent collection over the displayed source
  // model. Every result range uses the same readable `findMatch` presentation.
  // The collection is replaced when Search state changes and cleared before a
  // model swap, matching VS Code's FileMatch lifetime.
  mut search_match_highlights : @viewer.EditorDecorationsCollection?
  mut text_find_highlights : @viewer.EditorDecorationsCollection?
  mut mobile_narrow : Bool
  mut mobile_soft_wrap : Bool
  mut mobile_diff_layout : ReviewDiffLayout
  mut text_zoom : Int32
  // Desktop owns the concrete marker and feedback stores passed through the
  // Viewer's public handle API. They receive language-server diagnostics and
  // turn inline reviews into composer chips without requiring editor internals.
  mut services : DesktopViewerServices?
  // The dock document the viewer currently shows: the key its scroll
  // position is parked under, and the identity a diagnostics push or a
  // review hunk bridge must match. `None` when the viewer shows a notice or
  // nothing.
  mut document : @common.Uri?
  // Whether a live file on disk backs `document`. A deleted or unreadable
  // review file still shows its HEAD baseline under an inert model URI, so
  // that preview takes no diagnostics and no working-side comments.
  mut live : Bool
  // Workspace-relative feedback applies to both Host and Cloud files.
  mut feedback_root : @common.Uri?
  // The active conversation/workspace route for Definition/References and
  // cross-file Peek previews. Cleared together with the document so a late
  // navigation request can never reopen a previous conversation's file.
  mut navigation : NavigationContext?
  // Monotonic model version; the viewer treats a new version as a new
  // document.
  mut version : Int32
  // Imperative canvas/Markdown renderers must receive theme changes through
  // their options API; CSS data attributes alone cannot repaint their pixels.
  mut theme : String
  // Desired family survives before the Viewer mounts, and is resolved from
  // `:root`'s `--font-family-mono` token once the document is available.
  mut font_family : String
  // Desired size has the same pre-mount lifetime as the family. The Viewer
  // consumes pixels as a Double and re-measures whenever this value changes.
  mut font_size : Double
  // Each open tab's last scroll position, keyed by absolute resource URI,
  // saved as the viewer switches away and restored when the tab returns.
  // Scroll is DOM state, so it lives here beside the viewer rather than in
  // the Rabbita model.
  view_states : Map[String, @viewer.ViewerViewState]
  markdown_view_states : Map[String, @viewer.MarkdownViewerViewState]
}

///|
let viewer_state : ViewerHost = {
  viewer: None,
  _viewer_resize_observer: None,
  diff_editor: None,
  review_hunk_actions: Ref(None),
  review_diff_inputs: None,
  markdown_viewer: None,
  mbti_resource: None,
  mbti_source: None,
  mbti_slot: DiagramSlot(),
  package_graph: None,
  package_slot: DiagramSlot(),
  diff_options: @viewer.DiffEditorOptions(
    editor_options=@viewer.ViewerOptions(
      theme="light",
      soft_wrap=true,
      font_family=DefaultEditorFontFamily,
      font_size=DefaultEditorFontSize,
    ),
    layout=@viewer.SideBySide,
    automatic_inline=false,
    diff_word_wrap=@viewer.Off,
    render_markdown_comments=false,
  ),
  point_range_highlight: None,
  search_match_highlights: None,
  text_find_highlights: None,
  mobile_narrow: false,
  mobile_soft_wrap: true,
  mobile_diff_layout: ReviewInline,
  text_zoom: 100,
  services: None,
  document: None,
  live: false,
  feedback_root: None,
  navigation: None,
  version: 0,
  theme: "light",
  font_family: DefaultEditorFontFamily,
  font_size: DefaultEditorFontSize,
  view_states: Map([]),
  markdown_view_states: Map([]),
}

///|
/// The mounted viewer, or `None` before the first mount.
fn mounted_viewer() -> @viewer.Viewer? {
  viewer_state.viewer
}

///|
fn mounted_markdown_viewer() -> @viewer.MarkdownViewer? {
  viewer_state.markdown_viewer
}

///|
fn mounted_diff_editor() -> @viewer.DiffEditor? {
  viewer_state.diff_editor
}

///|
priv enum ActiveEditorSurface {
  CodeEditorSurface
  MarkdownEditorSurface
  DiffEditorSurface
  SemanticEditorSurface
}

///|
fn active_editor_surface_from_visibility(
  code_visible : Bool,
  markdown_visible : Bool,
  diff_visible : Bool,
  semantic_visible : Bool,
) -> ActiveEditorSurface? {
  if semantic_visible {
    Some(SemanticEditorSurface)
  } else if diff_visible {
    Some(DiffEditorSurface)
  } else if markdown_visible {
    Some(MarkdownEditorSurface)
  } else if code_visible {
    Some(CodeEditorSurface)
  } else {
    None
  }
}

///|
fn editor_surface_host_visible(host_id : String) -> Bool {
  guard @dom.document().get_element_by_id(host_id).to_option() is Some(host) else {
    return false
  }
  if host.class_list().contains("moonbit-viewer-surface-hidden") {
    return false
  }
  let rect = host.get_bounding_client_rect()
  rect.get_width() > 0.0 && rect.get_height() > 0.0
}

///|
fn active_editor_surface() -> ActiveEditorSurface? {
  let semantic = !semantic_review_editors.is_empty() &&
    editor_surface_host_visible(SemanticReviewHostId)
  let diff = !semantic &&
    mounted_diff_editor() is Some(_) &&
    editor_surface_host_visible(DiffEditorHostId)
  let markdown = !semantic &&
    !diff &&
    mounted_markdown_viewer() is Some(_) &&
    editor_surface_host_visible(MarkdownViewerHostId)
  let code = !semantic &&
    !diff &&
    !markdown &&
    mounted_viewer() is Some(_) &&
    editor_surface_host_visible(ViewerHostId)
  active_editor_surface_from_visibility(code, markdown, diff, semantic)
}

///|
fn layout_active_editor_surface() -> Unit {
  match active_editor_surface() {
    Some(CodeEditorSurface) =>
      match mounted_viewer() {
        Some(viewer) => viewer.layout()
        None => ()
      }
    Some(MarkdownEditorSurface) =>
      match mounted_markdown_viewer() {
        Some(viewer) => viewer.layout()
        None => ()
      }
    Some(DiffEditorSurface) =>
      match mounted_diff_editor() {
        Some(viewer) => viewer.layout()
        None => ()
      }
    Some(SemanticEditorSurface) => layout_semantic_review_editors()
    None => ()
  }
}

///|
/// Resolves feedback for the live working document. The code source Viewer is
/// authoritative for source presentation; rich Markdown owns its separate
/// model. A detached source surface can still have a modified diff model.
fn working_feedback_model(
  source_model : @model.TextModel?,
  markdown_model : @viewer.MarkdownViewerModel?,
  diff_model : @viewer.DiffEditorModel?,
  resource : @common.Uri,
) -> @model.TextModel? {
  match source_model {
    Some(model) if model.uri.to_string() == resource.to_string() => Some(model)
    _ =>
      match markdown_model {
        Some(markdown) if markdown.model.uri.to_string() == resource.to_string() =>
          Some(markdown.model)
        _ =>
          match diff_model {
            Some(model) if model.modified.uri.to_string() ==
              resource.to_string() => Some(model.modified)
            _ => None
          }
      }
  }
}

///|
/// Rendered selections provide their visible text while the source range only
/// locates the enclosing block. Source editors still quote their exact range.
fn working_feedback_message(
  file : @pathx.Relative,
  model : @model.TextModel,
  feedback : @agent_feedback_api.AgentFeedback,
) -> Msg {
  EditorCommentAdded(
    resource=ModelUri(feedback.resource.to_string()),
    file~,
    range=feedback.range,
    quote=match feedback.selected_text {
      Some(selected) if !selected.is_blank() => selected
      _ => model.get_value_in_range(feedback.range)
    },
    comment=feedback.text,
    feedback_id=feedback.id,
  )
}

///|
/// Register syntax highlighting for the languages the panel can recognize:
/// the editor's highlighting languages. MoonBit source and standalone `.mbtx`
/// scripts share a tokenizer and language services. Files of any other type
/// render as plain text.
fn register_tokenizers() -> Unit {
  @syntax_languages.register_editor_languages((language_id, create) => {
    @languages.languages.set_tokens_provider(language_id, create) |> ignore
  })
  install_moonbit_markdown_comment_provider()
}

///|
fn supports_moon_diff(path : String) -> Bool {
  path.to_lower().has_suffix(".mbt")
}

///|
fn uses_markdown_presentation(name : String) -> Bool {
  name.to_lower().has_suffix(".md") || language_id(name) == "markdown"
}

///|
fn uses_mbti_presentation(name : String) -> Bool {
  name.to_lower().has_suffix(".mbti")
}

///|
/// Only the module manifest itself owns the dependency-graph presentation;
/// similarly named files and legacy JSON manifests remain ordinary source.
fn uses_moon_mod_presentation(name : String) -> Bool {
  name == "moon.mod"
}

///|
/// The model language for the code or rich Markdown Viewer. A Markdown file
/// shown as source is coloured as Markdown, including a literate `.mbt.md`
/// whose rendered model stays `moonbit` for its code blocks. Only the language
/// differs: the text, and so every offset hover and navigation resolve, is the
/// file's own.
fn viewer_language_id(name : String, markdown_source~ : Bool) -> String {
  if markdown_source && uses_markdown_presentation(name) {
    "markdown"
  } else {
    language_id(name)
  }
}

///|
fn markdown_resource_kind(name : String) -> @viewer.MarkdownResourceKind {
  if name.to_lower().has_suffix(".mbt.md") {
    @viewer.MoonBitMarkdown
  } else {
    @viewer.OrdinaryMarkdown
  }
}

///|
/// The language for diff-editor models. Markdown documents diff as Markdown
/// source: tokenizing them as code (e.g. `.mbt.md` as MoonBit) would paint
/// prose like source code.
fn diff_language_id(name : String) -> String {
  if uses_markdown_presentation(name) {
    "markdown"
  } else {
    language_id(name)
  }
}

///|
fn resolved_editor_font_family() -> String {
  match @dom.document().get_document_element() {
    Some(root) => {
      let mono_font = @dom.window()
        .get_computed_style(root)
        .get_property_value("--font-family-mono")
        .trim()
      if mono_font.is_empty() {
        DefaultEditorFontFamily
      } else {
        mono_font.to_owned()
      }
    }
    None => DefaultEditorFontFamily
  }
}

///|
/// Create the viewer in its host element after the next paint, once (the
/// tokenizers and hover provider register with it). A no-op if already
/// mounted or the host element is not in the DOM yet.
///
/// Mounting also wires code and rendered Markdown feedback into the update
/// loop. Working-side feedback becomes `EditorCommentAdded`; feedback filed on
/// the original pane becomes `DiffCommentAdded` with original-revision
/// identity. The main package turns either event into a composer chip.
fn request_viewer_mount(dispatch : @cmd.Emit[Msg]) -> @cmd.Cmd {
  @cmd.custom_cmd(
    scheduler => {
      if viewer_state.viewer is None || viewer_state.diff_editor is None {
        let resolved = resolved_editor_font_family()
        if resolved != viewer_state.font_family {
          viewer_state.font_family = resolved
          refresh_diff_pane_options()
        }
      }
      if viewer_state.viewer is None &&
        @dom.document().get_element_by_id(ViewerHostId).to_option()
        is Some(host) {
        register_tokenizers()
        register_hover_provider()
        let services = DesktopViewerServices(
          navigation_location_opener((owner, path, range, cloud_epoch) => {
            scheduler.add(
              dispatch(
                OpenNavigationLocation(owner~, path~, range~, cloud_epoch~),
              ),
            )
          }),
          navigation_text_model_resolver(),
          (owner, message, cloud_epoch) => {
            scheduler.add(
              dispatch(LanguageRequestFailed(owner~, message~, cloud_epoch~)),
            )
          },
        )
        viewer_state.services = Some(services)
        let viewer = @viewer.Viewer::create(
          host,
          services=services.viewer_services,
          options=@viewer.ViewerOptions(
            theme=viewer_state.theme,
            soft_wrap=viewer_state.mobile_narrow &&
              viewer_state.mobile_soft_wrap,
            line_numbers_min_chars=if viewer_state.mobile_narrow {
              3
            } else {
              5
            },
            line_decorations_width=if viewer_state.mobile_narrow {
              4
            } else {
              10
            },
            folding=!viewer_state.mobile_narrow,
            placeholder=file_placeholder(false),
            font_family=viewer_state.font_family,
            font_size=effective_editor_font_size(),
          ),
        )
        apply_current_viewer_options(viewer)
        viewer_state.viewer = Some(viewer)
        viewer_state._viewer_resize_observer = @base_browser.observe_element_resize(
          host,
          () => if editor_surface_host_visible(ViewerHostId) { viewer.layout() },
        )
        viewer_state.point_range_highlight = Some(
          viewer.create_decorations_collection(),
        )
        viewer_state.search_match_highlights = Some(
          viewer.create_decorations_collection(),
        )
        viewer_state.text_find_highlights = Some(
          viewer.create_decorations_collection(),
        )
        services.feedback.on_did_add_feedback(event => {
          guard event.feedback.kind is @agent_feedback_api.UserReview else {
            return
          }
          if semantic_feedback_model_projection(event.feedback.resource)
            is Some(projection) {
            let range = project_semantic_feedback_range(
              event.feedback.range,
              projection.line_offset,
            )
            scheduler.add(
              dispatch(
                semantic_feedback_message(
                  projection.file,
                  projection.side,
                  range,
                  projection.model.get_value_in_range(event.feedback.range),
                  event.feedback.text,
                  feedback_model_uri(event.feedback.resource),
                  event.feedback.id,
                ),
              ),
            )
            return
          }
          // Chips name the file the way the conversation does, relative to
          // the navigation root; a file outside every root takes no chip.
          guard viewer_state.document is Some(document) &&
            viewer_state.feedback_root is Some(root) &&
            @resource.relative_to(document, root) is Some(file) else {
            return
          }
          // Each presentation owns its model; rich Markdown detaches the code
          // source Viewer. Resolve its model for source-location ownership.
          let markdown_model = viewer_state.markdown_viewer.bind(editor => {
            editor.get_model()
          })
          let diff_model = viewer_state.diff_editor.bind(editor => {
            editor.get_model()
          })
          if working_feedback_model(
              viewer.get_model(),
              markdown_model,
              diff_model,
              event.feedback.resource,
            )
            is Some(model) {
            scheduler.add(
              dispatch(working_feedback_message(file, model, event.feedback)),
            )
            return
          }
          // Original models use an inert revision URI, so they never enter
          // host language providers. Their feedback still uses the ordinary
          // Viewer UI and is projected onto the existing original-side chip
          // contract, including a key for clearing that Viewer's bubble.
          guard diff_model is Some(diff_model) &&
            diff_model.original.uri.to_string() ==
            event.feedback.resource.to_string() else {
            return
          }
          let quote = diff_model.original.get_value_in_range(
            event.feedback.range,
          )
          scheduler.add(
            dispatch(
              diff_comment_message(
                file,
                original_line_number=Some(
                  event.feedback.range.start_line_number,
                ),
                modified_line_number=None,
                quote~,
                comment=event.feedback.text,
                resource=feedback_model_uri(event.feedback.resource),
                feedback_id=event.feedback.id,
              ),
            ),
          )
        })
        |> ignore
        services.feedback.on_did_submit_feedback(event => {
          // `add_feedback` fires first, so the scheduler receives the comment
          // chip before this apply action. Ignore batches without user review
          // items; only the inline user's explicit action should send a prompt.
          if event.user_count > 0 {
            scheduler.add(
              dispatch(ApplyEditorFeedback(feedback_model_uri(event.resource))),
            )
          }
        })
        |> ignore
      }
      if viewer_state.markdown_viewer is None &&
        viewer_state.services is Some(services) &&
        @dom.document().get_element_by_id(MarkdownViewerHostId).to_option()
        is Some(markdown_host) {
        viewer_state.markdown_viewer = Some(
          @viewer.MarkdownViewer::create(
            markdown_host,
            services=services.viewer_services,
            options=@viewer.MarkdownViewerOptions(
              theme=viewer_state.theme,
              placeholder=file_placeholder(true),
            ),
          ),
        )
      }
      if viewer_state.diff_editor is None &&
        viewer_state.services is Some(services) &&
        @dom.document().get_element_by_id(DiffEditorHostId).to_option()
        is Some(diff_host) {
        let diff_editor = @viewer.DiffEditor::create(
          diff_host,
          services=services.viewer_services,
          options=viewer_state.diff_options,
        )
        diff_editor.on_did_update_diff(() => {
          let navigation_available = if diff_editor.is_diff_up_to_date() {
            match diff_editor.get_diff() {
              Some(diff) => !diff.changes.is_empty()
              None => false
            }
          } else {
            false
          }
          scheduler.add(
            dispatch(
              ReviewDiffNavigationAvailabilityChanged(navigation_available),
            ),
          )
          publish_line_review_hunk_context(diff_editor)
        })
        |> ignore
        diff_editor.on_did_change_active_hunk(_active_index => {
          publish_line_review_hunk_context(diff_editor)
        })
        |> ignore
        viewer_state.diff_editor = Some(diff_editor)
      }
    },
    kind=@cmd.after_render,
  )
}

///|
/// Skip reviewed hunks inside a file; the host owns file boundaries.
fn navigate_line_review_change(
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  previous : Bool,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    guard viewer_state.diff_editor is Some(editor) &&
      editor.is_diff_up_to_date() else {
      return
    }
    let change = active_review_change(state, ctx)
    if review_editor_navigation_index(
        state,
        change,
        editor,
        Some(0),
        Some(0),
        previous,
        edge=false,
      )
      is Some(index) {
      reveal_review_editor_hunk(editor, index)
    } else {
      scheduler.add(dispatch(ReviewDiffFileBoundary(previous)))
    }
  })
}

///|
fn reveal_line_review_edge(state : State, ctx : Ctx, last : Bool) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _scheduler => {
      let change = active_review_change(state, ctx)
      if viewer_state.diff_editor is Some(editor) &&
        review_editor_navigation_index(
          state,
          change,
          editor,
          Some(0),
          Some(0),
          last,
          edge=true,
        )
        is Some(index) {
        reveal_review_editor_hunk(editor, index)
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn effective_editor_font_size() -> Double {
  let base = if viewer_state.mobile_narrow {
    viewer_state.font_size.min(14.0)
  } else {
    viewer_state.font_size
  }
  (base * viewer_state.text_zoom.to_double() / 100.0).clamp(min=8.0, max=32.0)
}

///|
fn apply_current_viewer_options(viewer : @viewer.Viewer) -> Unit {
  let size = effective_editor_font_size()
  let current = viewer.get_options()
  let updated = if viewer_state.mobile_narrow {
    current
    .with_theme(viewer_state.theme)
    .with_font_size(size)
    .with_soft_wrap(viewer_state.mobile_soft_wrap)
    .with_line_numbers_min_chars(3)
    .with_line_decorations_width(4)
  } else {
    current
    .with_theme(viewer_state.theme)
    .with_font_size(size)
    .with_soft_wrap(false)
    .with_line_numbers_min_chars(5)
    .with_line_decorations_width(10)
  }
  viewer.update_options(updated)
}

///|
/// Retain and apply the panel's side-by-side/inline preference without
/// replacing the comparison models or either code kernel.
fn apply_review_diff_layout(layout : ReviewDiffLayout) -> @cmd.Cmd {
  @cmd.custom_cmd(_scheduler => {
    if viewer_state.mobile_narrow {
      viewer_state.mobile_diff_layout = layout
    }
    let editor_layout = match layout {
      ReviewSideBySide => @viewer.SideBySide
      ReviewInline => @viewer.Inline
    }
    let options = viewer_state.diff_options.with_layout(editor_layout)
    viewer_state.diff_options = options
    if viewer_state.diff_editor is Some(diff_editor) {
      diff_editor.update_options(options)
    }
    update_semantic_review_editor_layout(layout)
  })
}

///|
fn current_diff_pane_options() -> @viewer.ViewerOptions {
  if viewer_state.mobile_narrow {
    @viewer.ViewerOptions(
      theme=viewer_state.theme,
      soft_wrap=viewer_state.mobile_soft_wrap,
      line_numbers_min_chars=3,
      line_decorations_width=4,
      folding=false,
      font_family=viewer_state.font_family,
      font_size=effective_editor_font_size(),
    )
  } else {
    @viewer.ViewerOptions(
      theme=viewer_state.theme,
      soft_wrap=true,
      font_family=viewer_state.font_family,
      font_size=effective_editor_font_size(),
    )
  }
}

///|
fn refresh_diff_pane_options() -> Unit {
  let layout = if viewer_state.mobile_narrow {
    match viewer_state.mobile_diff_layout {
      ReviewSideBySide => @viewer.SideBySide
      ReviewInline => @viewer.Inline
    }
  } else {
    viewer_state.diff_options.layout()
  }
  let diff_wrap = if viewer_state.mobile_narrow && viewer_state.mobile_soft_wrap {
    @viewer.Inherit
  } else {
    @viewer.Off
  }
  let base = @viewer.DiffEditorOptions(
    editor_options=current_diff_pane_options(),
    layout~,
    automatic_inline=github_review_auto_layout.val &&
      !viewer_state.mobile_narrow,
    automatic_inline_width=640.0,
    diff_word_wrap=diff_wrap,
    render_markdown_comments=false,
  )
  viewer_state.diff_options = base
  if viewer_state.diff_editor is Some(diff_editor) {
    diff_editor.update_options(base)
  }
  refresh_semantic_review_editor_options()
}

///|
/// Update every imperative presentation, including canvas overview markers
/// and Markdown diagrams that cannot repaint from inherited CSS alone.
pub fn apply_theme(theme : String) -> @cmd.Cmd {
  @cmd.custom_cmd(_scheduler => {
    viewer_state.theme = theme
    if viewer_state.viewer is Some(viewer) {
      apply_current_viewer_options(viewer)
    }
    if viewer_state.markdown_viewer is Some(markdown_viewer) {
      markdown_viewer.update_options(
        markdown_viewer.get_options().with_theme(theme),
      )
    }
    refresh_diff_pane_options()
  })
}

///|
/// Retain the selected size for future mounts and update an attached Viewer.
/// ViewerOptions owns the rebuild decision, including glyph measurement and
/// wrapping changes caused by the new pixel size.
pub fn apply_font_size(font_size : Double) -> @cmd.Cmd {
  @cmd.custom_cmd(_scheduler => {
    viewer_state.font_size = font_size
    if viewer_state.viewer is Some(viewer) {
      apply_current_viewer_options(viewer)
    }
    refresh_diff_pane_options()
  })
}

///|
fn sync_mobile_viewer_options(state : State, ctx : Ctx) -> @cmd.Cmd {
  let effective_diff_layout = state.effective_diff_layout(ctx)
  @cmd.custom_cmd(_scheduler => {
    let changed = viewer_state.mobile_narrow != ctx.narrow ||
      viewer_state.mobile_soft_wrap != state.mobile_soft_wrap ||
      viewer_state.text_zoom != state.text_zoom ||
      (ctx.narrow && viewer_state.mobile_diff_layout != effective_diff_layout)
    guard changed else { return }
    viewer_state.mobile_narrow = ctx.narrow
    viewer_state.mobile_soft_wrap = state.mobile_soft_wrap
    viewer_state.text_zoom = state.text_zoom
    viewer_state.mobile_diff_layout = effective_diff_layout
    if viewer_state.viewer is Some(viewer) {
      apply_current_viewer_options(viewer)
    }
    refresh_diff_pane_options()
  })
}

///|
fn apply_text_find_matches(
  ranges : Array[@common.Range],
  active_index : Int32?,
  reveal~ : Bool,
) -> @cmd.Cmd {
  @cmd.custom_cmd(_scheduler => {
    if viewer_state.text_find_highlights is Some(collection) {
      collection.set(search_match_decorations(ranges)) |> ignore
    }
    guard reveal &&
      active_index is Some(index) &&
      index >= 0 &&
      index < ranges.length() else {
      return
    }
    let range = ranges[index]
    if editor_surface_host_visible(MarkdownViewerHostId) &&
      viewer_state.markdown_viewer is Some(markdown_viewer) {
      markdown_viewer.reveal_range_in_center(range)
    } else if editor_surface_host_visible(ViewerHostId) &&
      viewer_state.viewer is Some(viewer) {
      viewer.reveal_range_in_center(range)
    } else if editor_surface_host_visible(DiffEditorHostId) &&
      viewer_state.diff_editor is Some(diff_editor) {
      if diff_editor.get_modified_vertical_reveal_bounds(range)
        is Some((top, _)) &&
        @dom.document()
        .query_selector("#diff-editor-host .monaco-scrollable-element")
        .to_option()
        is Some(scroller) {
        scroller.set_scroll_top((top - 80.0).max(0.0))
      }
    }
  })
}

///|
fn reveal_markdown_section_line(line : Int32) -> @cmd.Cmd {
  @cmd.custom_cmd(_scheduler => {
    let range = @common.Range(line, 1, line, 1)
    if editor_surface_host_visible(MarkdownViewerHostId) &&
      viewer_state.markdown_viewer is Some(markdown_viewer) {
      markdown_viewer.reveal_range_in_center(range)
    } else if viewer_state.viewer is Some(viewer) {
      viewer.reveal_line_in_center(line)
    }
  })
}

///|
fn jump_to_review_diff_hunk(one_based : Int32) -> @cmd.Cmd {
  @cmd.custom_cmd(_scheduler => {
    guard viewer_state.diff_editor is Some(editor) &&
      editor.is_diff_up_to_date() else {
      return
    }
    let hunks = editor.get_hunks()
    guard !hunks.is_empty() else { return }
    let target = (one_based - 1).clamp(min=0, max=hunks.length() - 1)
    reveal_review_editor_hunk(editor, target)
  })
}

///|
/// Keep the renderer-to-application mapping explicit and independently
/// testable. No DOM details cross this boundary; both line-number domains are
/// retained for the main update loop to interpret.
fn diff_comment_message(
  file : @pathx.Relative,
  original_line_number~ : Int32?,
  modified_line_number~ : Int32?,
  quote~ : String,
  comment~ : String,
  resource? : ModelUri,
  feedback_id? : String,
) -> Msg {
  DiffCommentAdded(
    file~,
    original_line_number~,
    modified_line_number~,
    quote~,
    comment~,
    resource~,
    feedback_id~,
  )
}

///|
/// Clear one comment bubble from the editor once its text has become a
/// composer chip — the chip is the comment's carrier from then on. Routed by
/// the same model URI the feedback was filed under. Public for the main
/// package's `EditorCommentAdded` handler, which owns the chip flow. Removal
/// waits until after render so Add-and-Apply can synchronously mark the still
/// accepted item submitted and publish its host event first.
pub fn remove_editor_feedback(
  resource : ModelUri,
  feedback_id : String,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _scheduler => {
      guard viewer_state.services is Some(services) else { return }
      // The string is the `to_string()` of a URI this package minted, so the
      // re-parse cannot fail; a stray unparsable string has no bubble anyway.
      let uri = @common.Uri::parse(resource.uri) catch { _ => return }
      services.feedback.remove_feedback(uri, feedback_id)
    },
    kind=@cmd.after_render,
  )
}

///|
/// Re-measure the viewport after the panel's width changes (it is laid out by
/// CSS, so the viewer cannot see the change on its own). Public for the main
/// package's viewport-resize handler — a window resize or phone rotation
/// changes the panel's host size without any panel message.
pub fn request_viewer_remeasure() -> @cmd.Cmd {
  @cmd.custom_cmd(
    _after => layout_active_editor_surface(),
    kind=@cmd.after_render,
  )
}

///|
/// Build an inert model identity for the Git HEAD side of a comparison. The
/// path remains useful for feedback identity and display, but the distinct
/// scheme prevents every live-checkout language selector from matching it.
fn original_revision_model_uri(
  owner : @interop.ConversationIdentity,
  document : @common.Uri,
) -> @common.Uri? {
  let uri = @common.Uri::from(
    scheme=OriginalRevisionScheme,
    authority=match owner {
      Host(host) => host.channel.uri_authority()
      Cloud(..) => document.authority
    },
    path=document.path,
  ) catch {
    _ => return None
  }
  Some(uri)
}

///|
/// Dispose a pair returned by `DiffEditor::set_model`. The return contract
/// guarantees both kernels and the shared view model have already detached
/// it, so no frame-delayed retirement or compatibility grace period exists.
fn dispose_diff_comparison_models(previous : @viewer.DiffEditorModel) -> Unit {
  previous.original.dispose()
  if !previous.modified.same(previous.original) {
    previous.modified.dispose()
  }
}

///|
/// Detach the caller-owned models currently installed in the comparison.
/// Ordinary source/diff toggles and file navigation deliberately do not call
/// this: the last complete pair stays parked behind the inactive surface until
/// its successor is ready. Hard owner/workspace boundaries clear it here.
fn clear_diff_comparison() -> Unit {
  viewer_state.review_diff_inputs = None
  guard viewer_state.diff_editor is Some(diff_editor) else { return }
  let previous = diff_editor.set_model(None)
  if previous is Some(previous) {
    if viewer_state.services is Some(services) {
      services.feedback.set_feedback_enabled(previous.original.uri, false)
      services.feedback.clear_feedback(previous.original.uri)
    }
    dispose_diff_comparison_models(previous)
  }
}

///|
/// Install one full comparison without disturbing the separately mounted
/// source Viewer. Equal inputs retain the current pair so selection, scroll,
/// and feedback UI survive an unchanged review refresh.
fn show_diff_comparison(
  owner : @interop.ConversationIdentity,
  name : String,
  modified_uri : @common.Uri,
  document : @common.Uri,
  original_content : String,
  modified_content : String,
) -> Unit {
  guard viewer_state.diff_editor is Some(diff_editor) &&
    viewer_state.services is Some(services) &&
    original_revision_model_uri(owner, document) is Some(original_uri) else {
    return
  }
  // The HEAD side takes comments only while the document has a workspace
  // name for their chips.
  let commentable = match owner {
    Host(_) => viewer_state.navigation is Some(_)
    Cloud(..) => viewer_state.feedback_root is Some(_)
  }
  if diff_editor.get_model() is Some(current) &&
    current.original.uri.to_string() == original_uri.to_string() &&
    current.modified.uri.to_string() == modified_uri.to_string() &&
    viewer_state.review_diff_inputs ==
    Some((original_content, modified_content)) {
    services.feedback.set_feedback_enabled(original_uri, commentable)
    return
  }
  let current = diff_editor.get_model()
  if current is Some(previous) {
    services.feedback.set_feedback_enabled(previous.original.uri, false)
    services.feedback.clear_feedback(previous.original.uri)
  }
  let model_version = viewer_state.version
  let language = diff_language_id(name)
  let original_model = @model.TextModel(
    original_uri,
    name,
    language,
    model_version,
    "head-v\{model_version}",
    original_content,
  )
  let modified_model = @model.TextModel(
    modified_uri,
    name,
    language,
    model_version,
    "diff-v\{model_version}",
    modified_content,
  )
  let previous = diff_editor.set_model(
    Some(@viewer.DiffEditorModel(original_model, modified_model)),
  )
  viewer_state.review_diff_inputs = Some((original_content, modified_content))
  // Match VS Code's TextDiffEditor host policy: a genuinely new comparison
  // with no restored view state starts at its first raw diff mapping. The
  // equality guard above deliberately keeps Source/Diff toggles and unchanged
  // review refreshes at the reviewer's existing position.
  diff_editor.reveal_first_diff()
  services.feedback.set_feedback_enabled(original_uri, commentable)
  if previous is Some(previous) {
    dispose_diff_comparison_models(previous)
  }
}

///|
fn history_revision_model_uri(
  owner : @interop.ConversationIdentity,
  revision : String,
  side : String,
  path : @pathx.Relative,
) -> @common.Uri? {
  let uri = @common.Uri::from(
    scheme=HistoryRevisionScheme,
    authority=match owner {
      Host(host) => host.channel.uri_authority()
      Cloud(..) => "cloud"
    },
    path=match owner {
      Host(_) => "/\{revision}/\{side}/\{path.0}"
      Cloud(account~, session~) =>
        "/\{account}/\{session}/\{revision}/\{side}/\{path.0}"
    },
  ) catch {
    _ => return None
  }
  Some(uri)
}

///|
/// Install a historical pair directly into the permanent DiffEditor. Neither
/// model represents the working tree, so feedback, quick diff, diagnostics,
/// and language navigation stay disabled on both sides.
fn show_history_diff_in_viewer(
  owner : @interop.ConversationIdentity,
  diff : @dock.GitHistoryDiff,
  original_content : String,
  modified_content : String,
) -> @cmd.Cmd {
  let show = @cmd.custom_cmd(_scheduler => {
    guard viewer_state.diff_editor is Some(diff_editor) &&
      viewer_state.services is Some(services) else {
      return
    }
    viewer_state.review_diff_inputs = None
    let original_revision = diff.parent.unwrap_or("empty-tree")
    let original_path = diff.original_path.unwrap_or(diff.path)
    guard history_revision_model_uri(
        owner, original_revision, "original", original_path,
      )
      is Some(original_uri) &&
      history_revision_model_uri(owner, diff.commit, "modified", diff.path)
      is Some(modified_uri) else {
      return
    }
    if diff_editor.get_model() is Some(current) &&
      current.original.uri.to_string() == original_uri.to_string() &&
      current.modified.uri.to_string() == modified_uri.to_string() &&
      current.original.get_value() == original_content &&
      current.modified.get_value() == modified_content {
      services.feedback.set_feedback_enabled(original_uri, false)
      services.feedback.set_feedback_enabled(modified_uri, false)
      return
    }
    let current = diff_editor.get_model()
    if current is Some(previous) {
      services.feedback.set_feedback_enabled(previous.original.uri, false)
      services.feedback.set_feedback_enabled(previous.modified.uri, false)
      services.feedback.clear_feedback(previous.original.uri)
      services.feedback.clear_feedback(previous.modified.uri)
    }
    viewer_state.version += 1
    let version = viewer_state.version
    let name = basename(diff.path)
    let language = diff_language_id(name)
    let original_model = @model.TextModel(
      original_uri,
      name,
      language,
      version,
      "history-original-v\{version}",
      original_content,
    )
    let modified_model = @model.TextModel(
      modified_uri,
      name,
      language,
      version,
      "history-modified-v\{version}",
      modified_content,
    )
    let previous = diff_editor.set_model(
      Some(@viewer.DiffEditorModel(original_model, modified_model)),
    )
    // Historical comparisons are fresh DiffEditor inputs too. Equal pairs
    // return above, preserving the reader's position just like a restored VS
    // Code diff view state.
    diff_editor.reveal_first_diff()
    services.feedback.set_feedback_enabled(original_uri, false)
    services.feedback.set_feedback_enabled(modified_uri, false)
    viewer_state.document = None
    viewer_state.live = false
    viewer_state.navigation = None
    if previous is Some(previous) {
      dispose_diff_comparison_models(previous)
    }
  })
  @cmd.batch([
    park_markdown_view_state(),
    clear_office_surface(),
    show,
    request_viewer_remeasure(),
  ])
}

///|
/// The collapsed caret and decoration used for one programmatic navigation.
/// Point locations highlight their whole line; non-empty symbol locations use
/// the same exact-range feedback as the Viewer's same-resource Definition
/// path. Neither presentation creates a selection, so navigation cannot open
/// the selection-driven Comment UI.
priv struct NavigationTargetPresentation {
  position : @common.Position
  decoration : @model.ModelDeltaDecoration
  is_transient : Bool
}

///|
fn navigation_target_presentation(
  range : @common.Range,
) -> NavigationTargetPresentation {
  let position = range.get_start_position()
  let point = range.is_empty()
  let decoration : @model.ModelDeltaDecoration = if point {
    {
      range: @common.Range(
        range.start_line_number,
        1,
        range.start_line_number,
        1,
      ),
      options: @model.ModelDecorationOptions(
        "rangeHighlight",
        is_whole_line=true,
        description="point-range-line-highlight",
      ),
    }
  } else {
    {
      range,
      options: @model.ModelDecorationOptions(
        "symbolHighlight",
        description="symbol-navigate-action-highlight",
      ),
    }
  }
  { position, decoration, is_transient: !point, }
}

///|
/// VS Code `FileMatchImpl.updateHighlights` projects every match into one model
/// decoration collection. OpenSeek receives the same one-based UTF-16 ranges
/// from its Host search, but deliberately uses one readable presentation for
/// every result instead of a stronger current-match color.
fn search_match_decorations(
  ranges : Array[@common.Range],
) -> Array[@model.ModelDeltaDecoration] {
  ranges.map(range => {
    range,
    options: @model.ModelDecorationOptions(
      "findMatch",
      inline_class_name="findMatchInline",
      z_index=10,
      show_if_collapsed=true,
      stickiness=@model.NeverGrowsWhenTypingAtEdges,
      description="search-find-match",
    ),
  })
}

///|
fn set_search_match_highlights(
  highlights : @grep_search.EditorHighlights?,
) -> Unit {
  if viewer_state.search_match_highlights is Some(collection) {
    let decorations = match highlights {
      Some(highlights) => search_match_decorations(highlights.ranges())
      None => []
    }
    collection.set(decorations) |> ignore
  }
}

///|
/// Refresh Search decorations without replacing the current Viewer model.
/// Query/options changes clear them immediately; the accepted Host reply then
/// installs the new complete file projection.
fn update_search_match_highlights(
  highlights : @grep_search.EditorHighlights?,
) -> @cmd.Cmd {
  @cmd.custom_cmd(_scheduler => set_search_match_highlights(highlights))
}

///|
/// Match the reusable Viewer's Definition/References target feedback: keep an
/// exact symbol highlight for 350ms, then clear it only while the Viewer still
/// owns the model that received it. A fresh collection prevents an older timer
/// from clearing a newer navigation target.
fn show_transient_navigation_target_highlight(
  viewer : @viewer.Viewer,
  target_model : @model.TextModel,
  decoration : @model.ModelDeltaDecoration,
) -> Unit {
  let decorations = viewer.create_decorations_collection(decorations=[
    decoration,
  ])
  @base_browser.schedule_timeout(
    () => {
      match viewer.get_model() {
        Some(current) if current.same(target_model) => decorations.clear()
        _ => ()
      }
    },
    350,
  )
  |> ignore
}

///|
fn dispose_markdown_model(model : @viewer.MarkdownViewerModel) -> Unit {
  model.model.dispose()
}

///|
fn dispose_source_model(model : @model.TextModel?) -> Unit {
  match model {
    Some(model) => model.dispose()
    None => ()
  }
}

///|
/// Put one trusted generated SVG behind the same interaction surface used by
/// Markdown diagrams. The wrapper is the shared component's DOM contract; the
/// returned lifetime owns its controls, resize observer, and input listeners.
fn mount_generated_svg_viewport(
  host : @dom.Element,
  svg : String,
) -> @diagram_viewport.DiagramViewports {
  host.set_inner_html("")
  let wrapper = @dom.document().create_element("div")
  wrapper.set_attribute("class", "moonbit-viewer-markdown-diagram")
  wrapper.set_attribute("data-diagram-language", "uml")
  wrapper.set_inner_html(svg)
  host.append_child(wrapper.as_node())
  @diagram_viewport.DiagramViewports(
    host,
    () => (),
    fill_container=true,
    localization=viewer_localization,
  )
}

///|
/// Shared imperative lifetime for a generated SVG diagram host (MBTI or
/// package-dependency graph). Each transition advances `epoch` and disposes
/// any mounted viewport so late async loads can never overwrite a newer view.
priv struct DiagramSlot {
  mut epoch : Int32
  mut viewports : @diagram_viewport.DiagramViewports?
}

///|
fn DiagramSlot::DiagramSlot() -> DiagramSlot {
  { epoch: 0, viewports: None, }
}

///|
fn DiagramSlot::dispose_viewports(self : DiagramSlot) -> Unit {
  if self.viewports is Some(viewports) {
    viewports.dispose()
  }
  self.viewports = None
}

///|
fn DiagramSlot::clear(self : DiagramSlot, host_id : String) -> Unit {
  self.epoch += 1
  self.dispose_viewports()
  if @dom.document().get_element_by_id(host_id).to_option() is Some(host) {
    host.set_inner_html("")
  }
}

///|
fn DiagramSlot::render_async(
  self : DiagramSlot,
  host : @dom.Element,
  kind : @diagrams.DiagramKind,
  source : String,
  on_error : (@dom.Element) -> Unit,
) -> Unit {
  self.epoch += 1
  let epoch = self.epoch
  self.dispose_viewports()
  host.set_inner_html("")
  @js.Promise::from_async(() => {
    let loaded = @diagrams.load(kind) catch { _ => None }
    guard self.epoch == epoch else { return }
    if loaded is Some(renderer) && renderer.render(source) is Some(svg) {
      self.viewports = Some(mount_generated_svg_viewport(host, svg))
    } else {
      on_error(host)
    }
  })
  |> ignore
}

///|
/// Render a generated interface into the stable MBTI host at most once per
/// resource/content pair. The UML module returns generated SVG at this trusted
/// insertion boundary; a malformed interface gets an explicit error surface
/// with the source toggle still available in the breadcrumb.
fn show_mbti_diagram(resource : @common.Uri, source : String) -> Unit {
  let resource_key = resource.to_string()
  if viewer_state.mbti_resource is Some(resource_shown) &&
    resource_shown == resource_key &&
    viewer_state.mbti_source is Some(source_shown) &&
    source_shown == source {
    return
  }
  guard @dom.document().get_element_by_id(MbtiDiagramHostId).to_option()
    is Some(host) else {
    return
  }
  viewer_state.mbti_resource = Some(resource_key)
  viewer_state.mbti_source = Some(source)
  viewer_state.mbti_slot.render_async(
    host,
    Mbti,
    source,
    show_mbti_diagram_error,
  )
}

///|
fn show_mbti_diagram_error(host : @dom.Element) -> Unit {
  let message =
    // language = htmlmixed
    #|<div class="mbti-diagram-error" role="status">Cannot render UML diagram. View source for details.</div>
  host.set_inner_html(
    match viewer_locale() {
      SimplifiedChinese =>
        "<div class=\"mbti-diagram-error\" role=\"status\">无法渲染 UML 图，请查看源码。</div>"
      TraditionalChinese =>
        "<div class=\"mbti-diagram-error\" role=\"status\">無法渲染 UML 圖，請檢視原始碼。</div>"
      Japanese =>
        "<div class=\"mbti-diagram-error\" role=\"status\">UML 図を表示できません。ソースを確認してください。</div>"
      English => message
      Spanish =>
        "<div class=\"mbti-diagram-error\" role=\"status\">No se pudo renderizar el diagrama UML. Consulta el código fuente.</div>"
    },
  )
}

///|
fn clear_mbti_diagram() -> Unit {
  viewer_state.mbti_resource = None
  viewer_state.mbti_source = None
  viewer_state.mbti_slot.clear(MbtiDiagramHostId)
}

///|
/// Replace the package graph host with a status node without interpreting any
/// Host-provided text as HTML. Only SVG returned by the pinned UML renderer is
/// inserted through the trusted `innerHTML` boundary below.
fn show_package_diagram_status(host : @dom.Element, message : String) -> Unit {
  viewer_state.package_slot.dispose_viewports()
  host.set_inner_html("")
  let status = @dom.document().create_element("div")
  status.set_attribute("class", "package-diagram-status")
  status.set_attribute("role", "status")
  status.append_child(@dom.document().create_text_node(message).as_node())
  host.append_child(status.as_node())
}

///|
/// Reconcile one asynchronous `moon tree --package --json` result into the
/// stable package-diagram host after Rabbita has exposed it. Every complete
/// presentation is applied at most once; a new loading or failure state still
/// retires the preceding graph so switching tabs can never display stale SVG.
fn show_package_graph_in_viewer(state : PackageGraphState) -> @cmd.Cmd {
  after_render_effect(() => {
    guard @dom.document().get_element_by_id(PackageDiagramHostId).to_option()
      is Some(host) else {
      return
    }
    if viewer_state.package_graph is Some(graph_shown) && graph_shown == state {
      return
    }
    viewer_state.package_graph = Some(state)
    match state {
      PackageGraphLoading(_) => {
        viewer_state.package_slot.epoch += 1
        show_package_diagram_status(
          host,
          match viewer_locale() {
            SimplifiedChinese => "正在加载依赖图…"
            TraditionalChinese => "正在載入依賴圖…"
            Japanese => "依存関係グラフを読み込み中…"
            English => "Loading dependency graph…"
            Spanish => "Cargando grafo de dependencias…"
          },
        )
      }
      PackageGraphReady(_, source) =>
        viewer_state.package_slot.render_async(host, PackageDeps, source, host => {
          show_package_diagram_status(
            host,
            match viewer_locale() {
              SimplifiedChinese => "无法渲染依赖图，请查看源码。"
              TraditionalChinese =>
                "無法渲染依賴圖，請檢視原始碼。"
              Japanese =>
                "依存関係グラフを表示できません。ソースを確認してください。"
              English => "Cannot render dependency graph. View source."
              Spanish =>
                "No se pudo renderizar el grafo de dependencias. Consulta el código fuente."
            },
          )
        })
      PackageGraphFailed(_, message) => {
        viewer_state.package_slot.epoch += 1
        show_package_diagram_status(
          host,
          match viewer_locale() {
            SimplifiedChinese => "无法加载依赖图：\{message}"
            TraditionalChinese => "無法載入依賴圖：\{message}"
            Japanese =>
              "依存関係グラフを読み込めません：\{message}"
            English => "Could not load dependency graph: \{message}"
            Spanish => "No se pudo cargar el grafo de dependencias: \{message}"
          },
        )
      }
    }
  })
}

///|
fn clear_package_graph() -> Unit {
  viewer_state.package_graph = None
  viewer_state.package_slot.clear(PackageDiagramHostId)
}

///|
/// Schedule an imperative editor effect for the render that exposes its stable
/// host. Keeping the scheduler plumbing here also leaves large effect bodies in
/// the formatter's compact single-closure form.
fn after_render_effect(action : () -> Unit) -> @cmd.Cmd {
  @cmd.custom_cmd(_scheduler => action(), kind=@cmd.after_render)
}

///|
/// Show a file's contents in the viewer as a fresh read-only document. A
/// symbol jump's `range`, when present, is revealed centered once the
/// document is set. The caret stays collapsed at the range start while an
/// independent decoration highlights either the exact symbol for 350ms or a
/// point's whole line until the next document show. `annotation`, when
/// present (an annotation chip's jump), is re-shown as a comment bubble over
/// `range` — the bubble the chip replaced when the comment was filed.
///
/// The outgoing document's scroll position is always saved under its
/// absolute resource URI; `restore_scroll` (a tab switch or an in-place reload)
/// brings the incoming document back to its saved position instead of the
/// top — the Monaco save/restore-view-state contract around `set_model`.
/// `review_original`, when present, is the Git HEAD baseline used by the
/// code Viewer's quick-diff contribution. An empty string is meaningful for a
/// new file; omission clears any earlier baseline for this resource. A
/// comparison pair, when present, is rendered by the sibling DiffEditor while
/// both source widgets remain mounted. Every show is followed by an
/// after-render layout pass: a sibling host may have just left `display: none`,
/// where its child widget could only measure Monaco's 5px minimum.
fn show_file_in_viewer(
  owner : @interop.ConversationIdentity,
  root~ : @common.Uri?,
  cloud? : CloudFiles,
  name : String,
  content : String,
  document~ : @common.Uri,
  live~ : Bool,
  feedback_enabled~ : Bool,
  range~ : @common.Range? = None,
  annotation? : String,
  restore_scroll~ : Bool = false,
  markdown_source~ : Bool = false,
  mbti_diagram~ : Bool = false,
  review_original? : String,
  diff? : (String, String),
  search_highlights? : @grep_search.EditorHighlights,
) -> @cmd.Cmd {
  let show = after_render_effect(() => {
    // A fast host (including the browser fixture) may settle `read_file`
    // before the mount command from the open action reaches its after-render
    // phase. Commit the document in that same phase so the stable hosts and
    // their widgets exist before either the source model or MBTI SVG is set.
    guard viewer_state.viewer is Some(viewer) &&
      viewer_state.markdown_viewer is Some(markdown_viewer) else {
      return
    }
    let show_markdown = uses_markdown_presentation(name) && !markdown_source
    // The URI is the file's absolute path and host identity. The hover
    // provider pairs it with the active navigation root. A notice document
    // (withheld binary/oversized file) has no file behind it, so its inert
    // scheme never parses as a model path and hover stays off.
    let uri = if live {
      document
    } else {
      // A deleted preview has no file behind it. Keep the document's full
      // path so equal basenames in different directories do not alias one
      // Viewer model and leak its view state across tabs.
      @common.Uri::from(scheme="openseek-notice", path=document.path) catch {
        _ => return
      }
    }
    if uses_mbti_presentation(name) && mbti_diagram {
      show_mbti_diagram(uri, content)
    } else {
      clear_mbti_diagram()
    }
    if !uses_moon_mod_presentation(name) {
      clear_package_graph()
    }
    // Whether anything needs redrawing is decided here, against the document
    // the viewer really shows — the update loop only says "show this", it
    // does not guess at the screen from its tab cache. When the viewer
    // already displays this exact text (a reload that found the disk
    // unchanged, or a jump into the file on screen), the model is left
    // untouched so the selection, scroll, and feedback bubbles survive; a
    // jump's reveal and annotation still apply below, over the kept document.
    let code_model = viewer.get_model()
    let markdown_model = markdown_viewer.get_model()
    let same_code_resource = !show_markdown &&
      code_model is Some(current) &&
      current.uri.to_string() == uri.to_string()
    let same_document = if show_markdown {
      markdown_model is Some(current) &&
      current.model.uri.to_string() == uri.to_string() &&
      current.model.get_value() == content &&
      current.resource_kind == markdown_resource_kind(name)
    } else {
      code_model is Some(current) &&
      current.uri.to_string() == uri.to_string() &&
      current.get_value() == content
    }
    let previous_uri = match code_model {
      Some(model) => Some(model.uri)
      None => markdown_model.map(model => model.model.uri)
    }
    let restore_view_state = should_restore_view_state(
      restore_scroll, previous_uri, uri,
    )
    // Decorations live on the current text model. Remove the previous
    // persistent point highlight before a possible model swap. Symbol jumps
    // use fresh transient collections that retire themselves after 350ms.
    if viewer_state.point_range_highlight is Some(highlight) {
      highlight.clear()
    }
    if viewer_state.search_match_highlights is Some(highlights) {
      highlights.clear()
    }
    if viewer_state.text_find_highlights is Some(highlights) {
      highlights.clear()
    }
    if same_code_resource && !same_document {
      // VS Code reloads an existing text-file model in place. The readonly
      // Viewer uses its whole-value flush lane, bracketed by view-state
      // persistence so folding contribution state survives the decorations
      // that `set_value` deliberately destroys.
      let current_view_state = viewer.save_view_state()
      viewer.set_value(content)
      viewer.restore_view_state(current_view_state)
    } else if !same_document {
      // Park the outgoing document's view state for its tab's return.
      if viewer_state.document is Some(prev) {
        if code_model is Some(_) && viewer.save_view_state() is Some(view_state) {
          viewer_state.view_states[prev.to_string()] = view_state
        }
        // A hidden rendered host has no offsets to read; its position was
        // parked before the render that hid it.
        if markdown_model is Some(_) &&
          editor_surface_host_visible(MarkdownViewerHostId) &&
          markdown_viewer.save_view_state() is Some(view_state) {
          viewer_state.markdown_view_states[prev.to_string()] = view_state
        }
      }
      viewer_state.version += 1
      let version = viewer_state.version
      let text_model = @model.TextModel(
        uri,
        name,
        viewer_language_id(name, markdown_source~),
        version,
        "v\{version}",
        content,
      )
      if show_markdown {
        // The public surfaces are mutually exclusive model owners. Detach and
        // retire Code before installing the rich Markdown model.
        viewer.set_model(None)
        dispose_source_model(code_model)
        let previous = markdown_viewer.set_model(
          Some(
            @viewer.MarkdownViewerModel(
              text_model,
              markdown_resource_kind(name),
            ),
          ),
        )
        match previous {
          Some(previous) => dispose_markdown_model(previous)
          None => ()
        }
        if restore_view_state &&
          viewer_state.markdown_view_states.get(document.to_string())
          is Some(saved) {
          markdown_viewer.restore_view_state(Some(saved))
        }
      } else {
        // `MarkdownViewer::set_model` returns only after its attachment and
        // bridges are detached, so the caller-owned TextModel can be retired
        // immediately before Code takes over.
        match markdown_viewer.set_model(None) {
          Some(previous) => dispose_markdown_model(previous)
          None => ()
        }
        viewer.set_model(Some(text_model))
        dispose_source_model(code_model)
        let restored_code_view_state = if restore_view_state &&
          viewer_state.view_states.get(document.to_string()) is Some(saved) {
          viewer.restore_view_state(Some(saved))
          true
        } else {
          false
        }
        // Match the reference workbench's host policy: ordinary `.mbt` files
        // open as a top-level outline. `set_model` computes folding ranges
        // synchronously, so this is stable initialization state rather than a
        // delayed render effect. A restored state already carries the user's
        // fold choices, so the initial policy must not run over it.
        if !restored_code_view_state && should_auto_fold_top_level(text_model) {
          viewer.fold_top_level()
        }
      }
    } else if show_markdown {
      viewer.set_model(None)
      dispose_source_model(code_model)
    } else {
      match markdown_viewer.set_model(None) {
        Some(previous) => dispose_markdown_model(previous)
        None => ()
      }
    }
    // Gate incoming diagnostics and navigation to the file now on screen; a
    // deleted preview or a notice document takes neither.
    viewer_state.document = Some(document)
    viewer_state.feedback_root = root
    viewer_state.live = live
    viewer_state.navigation = navigation_context_for_file(
      owner,
      root,
      document,
      cloud?,
    )
    // Commenting (select → inline input → composer chip) is for real files;
    // a notice document has nothing behind it to comment on.
    if viewer_state.services is Some(services) {
      // Only the displayed resource needs a stored baseline. Retire the
      // outgoing URI before publishing the incoming one so tab switches and
      // conversation changes cannot accumulate up-to-1-MiB HEAD blobs.
      if previous_uri is Some(previous) &&
        previous.to_string() != uri.to_string() {
        services.quick_diff.set_original_content(previous, None)
      }
      // The service is resource-keyed, so setting this after `set_model` also
      // handles a late HEAD reply for the document already on screen. The
      // service event makes the gutter recompute without replacing the model.
      services.quick_diff.set_original_content(
        uri,
        if show_markdown {
          None
        } else {
          review_original
        },
      )
      // Code, rendered Markdown, and modified diff panes share the live
      // resource's feedback permission.
      services.feedback.set_feedback_enabled(
        uri,
        live &&
        feedback_enabled &&
        document.scheme != "openseek-cloud-stdlib" &&
        document.scheme != "openseek-cloud-artifact",
      )
      if live && !show_markdown {
        // A fresh document view starts with no bubbles (comments become
        // chips the moment they are filed, so anything lingering here is a
        // previous jump's re-display); an annotation chip's jump then
        // re-shows its comment over the commented range. `Submitted` keeps
        // the display copy quiet: it fires no `did_add_feedback` (so the
        // chip callback cannot mint a duplicate) and draws no Created-state
        // button bar. A same-document show only re-stages bubbles for a
        // jump that carries an annotation — a plain unchanged reload must
        // not clear what the user is looking at (or typing into).
        if !same_document || annotation is Some(_) {
          services.feedback.clear_feedback(uri)
          if annotation is Some(text) && range is Some(range) {
            services.feedback.add_feedback(
              uri,
              range,
              text,
              state=@agent_feedback_api.Submitted,
            )
            |> ignore
          }
        }
      }
    }
    match diff {
      Some((original, modified)) =>
        show_diff_comparison(owner, name, uri, document, original, modified)
      // The sibling comparison is intentionally parked when the source
      // surface is active or a replacement pair is still loading. CSS alone
      // selects the visible surface; keeping this bounded two-model cache
      // avoids a blank repaint and makes View file a non-destructive toggle.
      None => ()
    }
    set_search_match_highlights(
      if show_markdown {
        None
      } else {
        search_highlights
      },
    )
    if range is Some(range) {
      if show_markdown {
        markdown_viewer.reveal_range_in_center(range)
      } else {
        let target = navigation_target_presentation(range)
        viewer.set_position(target.position)
        let search_match = match search_highlights {
          Some(highlights) => highlights.ranges().contains(range)
          None => false
        }
        if search_match {
          ()
        } else if target.is_transient {
          if viewer.get_model() is Some(target_model) {
            show_transient_navigation_target_highlight(
              viewer,
              target_model,
              target.decoration,
            )
          }
        } else if viewer_state.point_range_highlight is Some(highlight) {
          highlight.set([target.decoration]) |> ignore
        }
        viewer.reveal_range_in_center(range)
      }
    }
  })
  @cmd.batch([
    park_markdown_view_state(),
    clear_office_surface(),
    show,
    request_viewer_remeasure(),
  ])
}

///|
/// Preserve reading position for an explicit tab/reload request and whenever
/// the Viewer replaces the model for the resource already on screen. The latter
/// covers generation-fenced review refreshes whose cached `Doc` is deliberately
/// parked as `TabLoading` while its old working text remains visible.
fn should_restore_view_state(
  explicit : Bool,
  previous : @common.Uri?,
  current : @common.Uri,
) -> Bool {
  explicit ||
  (previous is Some(previous) && previous.to_string() == current.to_string())
}

///|
/// Remove only the displayed model's quick-diff baseline. Ordinary navigation
/// out of review mode uses this before starting a ranged read, so a failed read
/// cannot leave the former HEAD gutter attached to an ordinary document.
fn clear_quick_diff_baseline() -> @cmd.Cmd {
  @cmd.custom_cmd(_scheduler => {
    if viewer_state.viewer is Some(viewer) &&
      viewer_state.services is Some(services) &&
      viewer.get_model() is Some(model) {
      services.quick_diff.set_original_content(model.uri, None)
    }
  })
}

///|
/// Whether Desktop applies the reference workbench's initial outline policy.
///
/// Only ordinary MoonBit `.mbt` source files opt in. Interfaces, literate
/// documents, extensionless sources, and other languages stay expanded.
fn should_auto_fold_top_level(text_model : @model.TextModel) -> Bool {
  text_model.get_language_id() == "moonbit" &&
  text_model.display_name.has_suffix(".mbt")
}

///|
/// Drop the viewer's current document so it falls back to the placeholder.
/// Used when the active conversation changes. Cloud reading positions stay
/// with their open documents; Host checkout positions keep their old lifecycle.
/// and when the last tab closes: the viewer is imperative state outside the
/// model, so it would otherwise keep showing the previous document. A no-op
/// until the viewer has been attached.
fn clear_viewer() -> @cmd.Cmd {
  let clear = @cmd.custom_cmd(_scheduler => {
    detach_viewer_models()
    viewer_state.view_states.retain((key, _) => {
      key.has_prefix("openseek-cloud:") ||
      key.has_prefix("openseek-cloud-artifact:")
    })
    viewer_state.markdown_view_states.retain((key, _) => {
      key.has_prefix("openseek-cloud:") ||
      key.has_prefix("openseek-cloud-artifact:")
    })
    clear_diff_comparison()
    clear_semantic_review_editors()
  })
  @cmd.batch([clear, clear_office_surface()])
}

///|
/// Save the rendered Markdown reading position while its host is still
/// visible. A show runs after the next render, and a render that hides the
/// host (the tab switched to Source, a file shown as code, or a comparison)
/// leaves the widget measuring a hidden viewport whose offsets read as zero.
fn park_markdown_view_state() -> @cmd.Cmd {
  @cmd.custom_cmd(_scheduler => {
    if viewer_state.document is Some(document) &&
      viewer_state.markdown_viewer is Some(markdown_viewer) &&
      markdown_viewer.get_model() is Some(_) &&
      editor_surface_host_visible(MarkdownViewerHostId) &&
      markdown_viewer.save_view_state() is Some(view_state) {
      viewer_state.markdown_view_states[document.to_string()] = view_state
    }
  })
}

///|
/// Clear the active source presentation without touching the other tabs'
/// parked scroll positions. The comparison remains parked: transient review
/// reads, unavailable files, ordinary navigation, and View file all hide it by
/// CSS, while the next complete comparison replaces it atomically. Its memory
/// stays bounded to one pair and `clear_viewer` retires it at an owner boundary.
fn clear_document() -> @cmd.Cmd {
  let clear = @cmd.custom_cmd(_scheduler => detach_viewer_models())
  @cmd.batch([clear, clear_office_surface()])
}

///|
/// Detach and dispose the mounted source and markdown models, clearing their
/// highlights and the generated diagram surfaces. Cloud reading positions are
/// parked first so they survive the disposal.
fn detach_viewer_models() -> Unit {
  park_cloud_view_state()
  if viewer_state.viewer is Some(viewer) {
    if viewer_state.point_range_highlight is Some(highlight) {
      highlight.clear()
    }
    if viewer_state.search_match_highlights is Some(highlights) {
      highlights.clear()
    }
    if viewer_state.text_find_highlights is Some(highlights) {
      highlights.clear()
    }
    if viewer_state.services is Some(services) &&
      viewer.get_model() is Some(model) {
      services.quick_diff.set_original_content(model.uri, None)
    }
    let previous = viewer.get_model()
    viewer.set_model(None)
    dispose_source_model(previous)
  }
  if viewer_state.markdown_viewer is Some(markdown_viewer) {
    match markdown_viewer.set_model(None) {
      Some(previous) => dispose_markdown_model(previous)
      None => ()
    }
  }
  viewer_state.document = None
  viewer_state.live = false
  viewer_state.navigation = None
  clear_mbti_diagram()
  clear_package_graph()
}

///|
/// Forget a closed tab's parked scroll position. Batched after the
/// neighbor's `show_file_in_viewer` (which re-parks the outgoing document,
/// closed tab included), so the closed tab's entry does not linger.
fn forget_view_state(path : @common.Uri) -> @cmd.Cmd {
  @cmd.custom_cmd(_scheduler => {
    viewer_state.view_states.remove(path.to_string())
    viewer_state.markdown_view_states.remove(path.to_string())
  })
}

///|
/// Draw the language server's diagnostics for the file at `absolute` onto the
/// viewer — but only while it still shows that file, so a push that raced a
/// file switch or a cleared panel is dropped. The diagnostics are keyed to the
/// model's own URI, so the viewer's marker-decoration service renders their
/// squiggles on the document on screen.
fn apply_diagnostics(
  absolute : @common.Uri,
  diagnostics : Array[@protocol.LspDiagnostic],
) -> @cmd.Cmd {
  @cmd.custom_cmd(_scheduler => {
    if viewer_state.live &&
      viewer_state.document == Some(absolute) &&
      viewer_state.services is Some(services) {
      let uri = absolute
      services.markers.set_diagnostics(
        DiagnosticsOwner,
        uri,
        DiagnosticsProjection(diagnostics).to_viewer(),
      )
      refresh_semantic_modified_diagnostics(uri)
    }
  })
}

///|
/// The viewer language id for a file name. MoonBit source (`.mbt`, `.mbti`,
/// `.mbt.md`, `.mbtx`), MoonBit manifests, JavaScript, TypeScript, JSON,
/// JSONL, CSS, SCSS, Less, HTML, SQL, TOML and YAML have tokenizers;
/// everything else falls back to unhighlighted plain text.
/// Standalone scripts use the same MoonBit language services as package source.
fn language_id(name : String) -> String {
  let lower = name.to_lower()
  if lower == "moon.pkg" || lower == "moon.mod" {
    "moonbit-config"
  } else if lower.has_suffix(".mbtx") ||
    lower.has_suffix(".mbt") ||
    lower.has_suffix(".mbti") ||
    lower.has_suffix(".mbt.md") {
    "moonbit"
  } else if lower.has_suffix(".js") ||
    lower.has_suffix(".mjs") ||
    lower.has_suffix(".cjs") {
    "javascript"
  } else if lower.has_suffix(".ts") ||
    lower.has_suffix(".mts") ||
    lower.has_suffix(".cts") {
    "typescript"
  } else if lower.has_suffix(".json") || lower.has_suffix(".jsonl") {
    "json"
  } else if lower.has_suffix(".css") {
    "css"
  } else if lower.has_suffix(".scss") {
    "scss"
  } else if lower.has_suffix(".less") {
    "less"
  } else if lower.has_suffix(".html") || lower.has_suffix(".htm") {
    "html"
  } else if lower.has_suffix(".sql") {
    "sql"
  } else if lower.has_suffix(".toml") {
    "toml"
  } else if lower.has_suffix(".yaml") || lower.has_suffix(".yml") {
    "yaml"
  } else if lower.has_suffix(".md") {
    "markdown"
  } else {
    "plaintext"
  }
}

///|
/// Save value-only reading positions before the mounted model is disposed.
fn park_cloud_view_state() -> Unit {
  guard viewer_state.document is Some(path) &&
    (
      path.scheme == "openseek-cloud" ||
      path.scheme == "openseek-cloud-artifact"
    ) else {
    return
  }
  if viewer_state.viewer is Some(viewer) &&
    viewer.get_model() is Some(_) &&
    viewer.save_view_state() is Some(position) {
    viewer_state.view_states[path.to_string()] = position
  }
  if viewer_state.markdown_viewer is Some(viewer) &&
    viewer.get_model() is Some(_) &&
    viewer.save_view_state() is Some(position) {
    viewer_state.markdown_view_states[path.to_string()] = position
  }
}

///|
fn forget_cloud_view_states(root : @common.Uri) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    let prefix = root.to_string()
    viewer_state.view_states.retain((key, _) => !key.has_prefix(prefix))
    viewer_state.markdown_view_states.retain((key, _) => !key.has_prefix(prefix))
  })
}

///|
fn forget_unmatched_cloud_view_states(
  surviving_roots : Array[String],
) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    let keep = (key : String) => {
      (
        !key.has_prefix("openseek-cloud://") &&
        !key.has_prefix("openseek-cloud-artifact://")
      ) ||
      surviving_roots.any(prefix => key.has_prefix(prefix))
    }
    viewer_state.view_states.retain((key, _) => keep(key))
    viewer_state.markdown_view_states.retain((key, _) => keep(key))
  })
}

///|
/// Refresh read-only permission without replacing the current text model.
pub fn sync_feedback_permission(ctx : Ctx) -> @cmd.Cmd {
  after_render_effect(() => {
    if viewer_state.document is Some(document) &&
      viewer_state.services is Some(services) {
      services.feedback.set_feedback_enabled(
        document,
        viewer_state.live &&
        ctx.feedback_enabled &&
        ctx.root().map_or(false, root => @resource.contains(root, document)),
      )
    }
  })
}

///|
/// Revision and semantic models keep their own feedback keys while routing
/// Cloud comments through the owning workspace file and composer.
fn feedback_model_uri(resource : @common.Uri) -> ModelUri {
  let source = viewer_state.document.filter(document => {
    document.scheme == "openseek-cloud" &&
    (
      semantic_feedback_model_projection(resource) is Some(_) ||
      viewer_state.diff_editor
      .bind(editor => editor.get_model())
      .map_or(false, pair => pair.original.uri == resource)
    )
  })
  ModelUri(resource.to_string(), feedback_source?=source)
}
