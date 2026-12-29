///|
/// The two caller-owned models installed as one atomic diff-editor pair.
pub(all) struct DiffEditorModel {
  original : @model.TextModel
  modified : @model.TextModel
}

///|
pub fn DiffEditorModel::DiffEditorModel(
  original : @model.TextModel,
  modified : @model.TextModel,
) -> DiffEditorModel {
  { original, modified, }
}

///|
/// The exact modified model range passed to one diff navigation reveal.
/// MultiDiff hosts can re-measure this range after their item layout settles.
#derive(Eq, Debug)
pub(all) struct DiffEditorRevealEvent {
  modified_range : @base_common.Range
}

///|
/// One F7/Shift+F7 hunk, retaining only its real changed mappings. Joined
/// unchanged context remains an internal navigation detail.
pub(all) struct DiffHunk {
  members : Array[@diff.DetailedLineRangeMapping]
}

///|
fn DiffHunk::from_internal(hunk : @diff_editor.DiffHunk) -> DiffHunk {
  { members: hunk.members.copy(), }
}

///|
#derive(Eq, Debug)
pub(all) enum DiffEditorLayout {
  SideBySide
  Inline
}

///|
#derive(Eq, Debug)
pub(all) enum DiffWordWrap {
  Inherit
  Off
}

///|
/// Public construction options for the comparison widget. Standalone editor
/// presentation remains an opaque ViewerOptions value; diff policy is mapped
/// explicitly into the internal package.
struct DiffEditorOptions {
  editor_options : ViewerOptions
  layout : DiffEditorLayout
  automatic_inline : Bool
  automatic_inline_width : Double
  sash_enabled : Bool
  split_ratio : Double
  diff_word_wrap : DiffWordWrap
  overview_ruler : Bool
  render_indicators : Bool
  render_markdown_comments : Bool
  handle_mouse_wheel : Bool
  ignore_trim_whitespace : Bool
}

///|
pub fn DiffEditorOptions::DiffEditorOptions(
  editor_options~ : ViewerOptions = ViewerOptions::default().with_soft_wrap(
    true,
  ),
  layout~ : DiffEditorLayout = SideBySide,
  automatic_inline~ : Bool = true,
  automatic_inline_width~ : Double = 900.0,
  sash_enabled~ : Bool = true,
  split_ratio~ : Double = 0.5,
  diff_word_wrap~ : DiffWordWrap = Inherit,
  overview_ruler~ : Bool = true,
  render_indicators~ : Bool = true,
  render_markdown_comments~ : Bool = true,
  handle_mouse_wheel~ : Bool = true,
  ignore_trim_whitespace~ : Bool = true,
) -> DiffEditorOptions {
  {
    editor_options,
    layout,
    automatic_inline,
    automatic_inline_width: automatic_inline_width.max(0.0),
    sash_enabled,
    split_ratio: split_ratio.clamp(min=0.1, max=0.9),
    diff_word_wrap,
    overview_ruler,
    render_indicators,
    render_markdown_comments,
    handle_mouse_wheel,
    ignore_trim_whitespace,
  }
}

///|
pub fn DiffEditorOptions::default() -> DiffEditorOptions {
  DiffEditorOptions()
}

///|
pub fn DiffEditorOptions::with_layout(
  self : DiffEditorOptions,
  layout : DiffEditorLayout,
) -> DiffEditorOptions {
  { ..self, layout, }
}

///|
pub fn DiffEditorOptions::with_editor_options(
  self : DiffEditorOptions,
  editor_options : ViewerOptions,
) -> DiffEditorOptions {
  { ..self, editor_options, }
}

///|
/// Controls only the add/remove Codicons. Diff line, character, and complete
/// gutter backgrounds remain visible when indicators are disabled.
pub fn DiffEditorOptions::with_render_indicators(
  self : DiffEditorOptions,
  render_indicators : Bool,
) -> DiffEditorOptions {
  { ..self, render_indicators, }
}

///|
pub fn DiffEditorOptions::layout(self : DiffEditorOptions) -> DiffEditorLayout {
  self.layout
}

///|
fn DiffEditorLayout::internal(
  self : DiffEditorLayout,
) -> @diff_editor.DiffEditorLayout {
  match self {
    SideBySide => SideBySide
    Inline => Inline
  }
}

///|
fn DiffWordWrap::internal(self : DiffWordWrap) -> @diff_editor.DiffWordWrap {
  match self {
    Inherit => Inherit
    Off => Off
  }
}

///|
fn DiffEditorOptions::internal(
  self : DiffEditorOptions,
) -> @diff_editor.DiffEditorOptions {
  DiffEditorOptions(
    layout=self.layout.internal(),
    automatic_inline=self.automatic_inline,
    automatic_inline_width=self.automatic_inline_width,
    sash_enabled=self.sash_enabled,
    split_ratio=self.split_ratio,
    diff_word_wrap=self.diff_word_wrap.internal(),
    overview_ruler=self.overview_ruler,
    render_indicators=self.render_indicators,
    render_markdown_comments=self.render_markdown_comments,
    handle_mouse_wheel=self.handle_mouse_wheel,
    ignore_trim_whitespace=self.ignore_trim_whitespace,
  )
}

///|
/// Public opaque façade. It owns no child public Viewer; the internal widget
/// directly owns two CodeEditorWidget kernels and the shared diff ViewModel.
struct DiffEditor {
  widget : @diff_editor.DiffEditorWidget
  owned_line_provider : @diff.LineDocumentDiffProvider?
}

///|
pub fn DiffEditor::create(
  host : @rdom.Element,
  services? : ViewerServices,
  options~ : DiffEditorOptions = DiffEditorOptions::default(),
  provider? : &@diff.DocumentDiffProvider,
) -> DiffEditor {
  let (provider, owned_line_provider) = match provider {
    Some(provider) => (provider, None)
    None => {
      let line = @diff.LineDocumentDiffProvider()
      let provider : &@diff.DocumentDiffProvider = line
      (provider, Some(line))
    }
  }
  let widget = @diff_editor.DiffEditorWidget::create(
    host,
    provider,
    services?=services.map(services => services.code_services()),
    editor_options=options.editor_options.code_options(),
    options=options.internal(),
  )
  { widget, owned_line_provider, }
}

///|
pub fn DiffEditor::set_model(
  self : DiffEditor,
  model : DiffEditorModel?,
) -> DiffEditorModel? {
  self.widget
  .set_model(
    model.map(model => { original: model.original, modified: model.modified, }),
  )
  .map(previous => { original: previous.original, modified: previous.modified, })
}

///|
pub fn DiffEditor::get_model(self : DiffEditor) -> DiffEditorModel? {
  self.widget
  .get_model()
  .map(model => { original: model.original, modified: model.modified, })
}

///|
pub fn DiffEditor::set_diff_provider(
  self : DiffEditor,
  provider : &@diff.DocumentDiffProvider,
) -> Unit {
  self.widget.set_diff_provider(provider)
}

///|
pub fn DiffEditor::update_options(
  self : DiffEditor,
  options : DiffEditorOptions,
) -> Unit {
  self.widget.update_options(
    options.editor_options.code_options(),
    options.internal(),
  )
}

///|
pub fn DiffEditor::get_layout(self : DiffEditor) -> DiffEditorLayout {
  match self.widget.get_layout() {
    SideBySide => SideBySide
    Inline => Inline
  }
}

///|
/// Total height required by the taller diff pane, including alignment zones.
pub fn DiffEditor::get_content_height(self : DiffEditor) -> Double {
  self.widget.get_content_height()
}

///|
/// Fires when a complete paired geometry reconciliation changes the final
/// maximum content height, after derived alignment zones have committed.
pub fn DiffEditor::on_did_change_content_height(
  self : DiffEditor,
  listener : (Double) -> Unit,
) -> @base_common.Disposable {
  self.widget.on_did_change_content_height(listener)
}

///|
/// Fires after a concrete first/last/next/previous hunk reveal. MultiDiff hosts
/// can project the child reveal into their shared outer vertical scroll plane.
pub fn DiffEditor::on_did_reveal_change(
  self : DiffEditor,
  listener : (DiffEditorRevealEvent) -> Unit,
) -> @base_common.Disposable {
  self.widget.on_did_reveal_change(event => {
    listener({ modified_range: event.modified_range, })
  })
}

///|
/// Current modified-pane pixel bounds for a model range, using the same
/// model-to-view conversion and line box as a centered Line diff reveal.
pub fn DiffEditor::get_modified_vertical_reveal_bounds(
  self : DiffEditor,
  range : @base_common.Range,
) -> (Double, Double)? {
  self.widget.get_modified_vertical_reveal_bounds(range)
}

///|
/// Horizontal overflow exposed for VS Code-shaped MultiDiffEditor hosts.
pub fn DiffEditor::get_max_scroll_left(self : DiffEditor) -> Double {
  self.widget.get_max_scroll_left()
}

///|
/// Set the shared horizontal offset through the pane with the larger overflow.
/// The other pane follows and clamps at its own limit.
pub fn DiffEditor::set_scroll_left(
  self : DiffEditor,
  scroll_left : Double,
) -> Unit {
  self.widget.set_scroll_left(scroll_left)
}

///|
pub fn DiffEditor::get_diff(self : DiffEditor) -> @diff.DocumentDiff? {
  self.widget.get_diff()
}

///|
pub fn DiffEditor::is_diff_up_to_date(self : DiffEditor) -> Bool {
  self.widget.is_diff_up_to_date()
}

///|
pub fn DiffEditor::on_did_update_diff(
  self : DiffEditor,
  listener : () -> Unit,
) -> @base_common.Disposable {
  self.widget.on_did_update_diff(listener)
}

///|
pub fn DiffEditor::get_hunks(self : DiffEditor) -> Array[DiffHunk] {
  self.widget.get_hunks().map(DiffHunk::from_internal)
}

///|
pub fn DiffEditor::get_active_hunk_index(self : DiffEditor) -> Int32? {
  self.widget.get_active_hunk_index()
}

///|
pub fn DiffEditor::on_did_change_active_hunk(
  self : DiffEditor,
  listener : (Int32?) -> Unit,
) -> @base_common.Disposable {
  self.widget.on_did_change_active_hunk(listener)
}

///|
/// Reveal the first raw diff mapping once the current comparison is ready.
/// The request is one-shot and model-bound, matching VS Code's
/// `IDiffEditor.revealFirstDiff` rather than cursor-relative F7 navigation.
pub fn DiffEditor::reveal_first_diff(self : DiffEditor) -> Unit {
  self.widget.reveal_first_diff()
}

///|
/// Reveal the final raw diff mapping once the current comparison is ready.
pub fn DiffEditor::reveal_last_diff(self : DiffEditor) -> Unit {
  self.widget.reveal_last_diff()
}

///|
pub fn DiffEditor::reveal_next_change(self : DiffEditor) -> Bool {
  self.widget.reveal_next_change()
}

///|
/// Reveal the next change only when it remains inside this comparison.
pub fn DiffEditor::reveal_next_change_without_wrap(self : DiffEditor) -> Bool {
  self.widget.reveal_next_change_without_wrap()
}

///|
pub fn DiffEditor::reveal_previous_change(self : DiffEditor) -> Bool {
  self.widget.reveal_previous_change()
}

///|
/// Reveal the previous change only when it remains inside this comparison.
pub fn DiffEditor::reveal_previous_change_without_wrap(
  self : DiffEditor,
) -> Bool {
  self.widget.reveal_previous_change_without_wrap()
}

///|
pub fn DiffEditor::layout(self : DiffEditor) -> Unit {
  self.widget.layout()
}

///|
pub fn DiffEditor::focus(self : DiffEditor) -> Unit {
  self.widget.focus()
}

///|
pub fn DiffEditor::dispose(self : DiffEditor) -> Unit {
  self.widget.dispose()
  // The empty Line provider has no disposal work; touching the field here
  // documents and preserves its lifetime until after the ViewModel is gone.
  match self.owned_line_provider {
    Some(_) => ()
    None => ()
  }
}

///|
/// Attach host-owned controls to each hunk. Replaces previous controls; passing
/// None removes them. The callback receives the current zero-based hunk index.
pub fn DiffEditor::set_hunk_action_renderer(
  self : DiffEditor,
  renderer : ((Int32) -> @rdom.Element?)?,
) -> Unit {
  self.widget.set_hunk_action_renderer(renderer)
}

///|
/// Current hunk bounds in viewport pixels, including pure deletion space.
pub fn DiffEditor::get_hunk_viewport_bounds(
  self : DiffEditor,
  index : Int32,
) -> (Double, Double)? {
  self.widget.get_hunk_viewport_bounds(index)
}

///|
/// Select a hunk without moving focus, cursor, or scroll. Navigation continues
/// from this hunk. Outer-scroll hosts use this to track the reading position.
pub fn DiffEditor::select_hunk(self : DiffEditor, index : Int32) -> Unit {
  self.widget.select_hunk(index)
}

///|
/// A host-rendered DOM block anchored after a line on either diff side.
/// on_layout receives Some((client left, top, width)), or None when hidden. The
/// host retains DOM ownership; the editor reserves and measures its space.
/// In unified layout an original-side block follows its deleted hunk. Keep
/// node identity stable across content edits so native focus is preserved.
pub(all) struct DiffLineWidget {
  original : Bool
  line : Int32
  node : @rdom.Element
  on_layout : ((Double, Double, Double)?) -> Unit
}

///|
pub fn DiffEditor::set_line_widgets(
  self : DiffEditor,
  widgets : Array[DiffLineWidget],
) -> Unit {
  self.widget.set_line_widgets(
    widgets.map(widget => {
      original: widget.original,
      line: widget.line,
      node: widget.node,
      on_layout: widget.on_layout,
    }),
  )
}

///|
/// Install an action for the hovered model line (original side, line number).
/// The callback is host policy; no comment or remote-service state is stored.
/// An optional predicate restricts the affordance and is rechecked on click.
pub fn DiffEditor::set_line_action(
  self : DiffEditor,
  action : ((Bool, Int32) -> Unit)?,
  allowed? : (Bool, Int32) -> Bool,
) -> Unit {
  self.widget.set_line_action(action, allowed?)
}

///|
pub fn DiffEditor::delta_pane_decorations(
  self : DiffEditor,
  original~ : Bool,
  old_decorations : Array[String],
  new_decorations : Array[@model.ModelDeltaDecoration],
) -> Array[String] {
  self.widget.delta_pane_decorations(
    original~,
    old_decorations,
    new_decorations,
  )
}

///|
pub fn DiffEditor::reveal_pane_range_in_center_if_outside_viewport(
  self : DiffEditor,
  original~ : Bool,
  range : @base_common.Range,
  source~ : String = "api",
) -> Unit {
  self.widget.reveal_pane_range_in_center_if_outside_viewport(
    original~,
    range,
    source~,
  )
}

///|
/// Permit unified layout below the host's minimum usable split width.
pub fn DiffEditorOptions::with_automatic_inline(
  self : DiffEditorOptions,
  enabled : Bool,
  width~ : Double = 900.0,
) -> DiffEditorOptions {
  { ..self, automatic_inline: enabled, automatic_inline_width: width, }
}
