///|
/// Compiles D2/Diago source to SVG using the browser's resolved sans/mono font
/// stacks. Invalid source returns `None` so the caller can keep its fallback.
pub fn render_diago(source : String) -> String? {
  guard @rdom.document().get_document_element() is Some(root) else {
    return None
  }
  let css = @rdom.window().get_computed_style(root)
  fn font_stack(property : String, fallback : String) -> String {
    let stack = css.get_property_value(property).trim()
    if stack.is_empty() {
      fallback
    } else {
      stack.to_owned()
    }
  }
  Some(
    @diago_browser.compile_svg_from_css(
      source,
      sans=font_stack("--font-family-sans", "system-ui, sans-serif"),
      mono=font_stack("--font-family-mono", "monospace"),
    ),
  ) catch {
    _ => None
  }
}

///|
/// The UML service acquires its canvas on first measurement and invalidates
/// its own cache on font loads. Share it so those listeners are installed once.
let uml_measurer : @uml_metrics.Measurer = @uml_canvas.measurer()

///|
/// Canvas adapters can throw JS exceptions (e.g. on missing TextMetrics)
/// outside the renderer's MoonBit error channel.
// language = javascript
extern "js" fn with_canvas_2d(
  render : (@graphviz_canvas.Context2D) -> @js.Nullable[String],
) -> @js.Nullable[String] =
  #| render => {
  #|   try {
  #|     const ctx = globalThis.document?.createElement("canvas").getContext?.("2d");
  #|     return ctx ? render(ctx) : null;
  #|   } catch { return null; }
  #| }

///|
/// Scope Graphviz's measurement cache to one diagram so that a later layout
/// measures the then-loaded fonts without retaining old labels.
fn render_with_graphviz(
  render : (@graphviz_text.Context) -> String raise,
) -> String? {
  with_canvas_2d(ctx => {
    let context = @graphviz_text.Context::new(@graphviz_canvas.Canvas::new(ctx))
    @js.Nullable::from_option(Some(render(context)) catch { _ => None })
  }).to_option()
}

///|
/// Compiles PlantUML-style diagram source to theme-aware SVG.
pub fn render_uml(source : String) -> String? {
  render_with_graphviz(graphviz_context => {
    @uml.render_svg(
      source,
      color_scheme=viewer_uml_color_scheme(),
      measurer=uml_measurer,
      graphviz_context~,
    )
  })
}

///|
/// Compiles a generated `.mbti` interface body to theme-aware SVG.
pub fn render_mbti(source : String) -> String? {
  render_with_graphviz(graphviz_context => {
    @uml.render_mbti_svg(
      source,
      color_scheme=viewer_uml_color_scheme(),
      measurer=uml_measurer,
      graphviz_context~,
    )
  })
}

///|
/// Compiles `moon tree --package --json` output to a theme-aware package
/// dependency SVG.
pub fn render_package_deps(source : String) -> String? {
  render_with_graphviz(graphviz_context => {
    @uml.render_package_dep_svg(
      source,
      color_scheme=viewer_uml_color_scheme(),
      graphviz_context~,
    )
  })
}

///|
/// Keep every synchronous UML surface on the same CSS-backed palette. SVGs
/// can then follow a host theme change without recompiling their source.
fn viewer_uml_color_scheme() -> @uml_style.ColorScheme {
  let foreground = "var(--vscode-editor-foreground, #1f2328)"
  let muted = "var(--vscode-descriptionForeground, #6e7781)"
  let surface = "var(--vscode-editorWidget-background, var(--vscode-editor-background, #ffffff))"
  let note_surface = "var(--vscode-editorHoverWidget-background, var(--vscode-editorWidget-background, #fff8c5))"
  ColorScheme(
    foreground,
    foreground,
    canvas="none",
    node=surface,
    note=note_surface,
    partition="none",
    participant=surface,
    activation=surface,
    lifeline=muted,
    divider=muted,
    divider_title=surface,
    delay=muted,
    reference_tab=surface,
    page_break=muted,
    transparent="none",
  )
}

///|
/// Registers all bundled browser diagram renderers for hosts that link this
/// package directly.
pub fn register_bundled() -> Unit {
  @diagrams.register(Diago, Renderer(render_diago))
  @diagrams.register(Uml, Renderer(render_uml))
  @diagrams.register(Mbti, Renderer(render_mbti))
  @diagrams.register(PackageDeps, Renderer(render_package_deps))
}
