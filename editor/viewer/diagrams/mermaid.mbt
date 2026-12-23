///|
/// Mermaid color modes: `Light` is Mermaid's `default` theme, `Dark` its
/// `dark` theme.
#derive(Debug, Eq)
pub(all) enum MermaidTheme {
  Light
  Dark
}

///|
fn MermaidTheme::name(self : MermaidTheme) -> String {
  match self {
    Light => "default"
    Dark => "dark"
  }
}

///|
/// Synchronous Mermaid compiler taking source, theme, and SVG id. Unlike the
/// `DiagramKind` renderers, Mermaid bakes the theme into the SVG and scopes its
/// styles under the id. Invalid source returns `None` so callers can keep their
/// code fallback.
pub(all) struct MermaidRenderer((String, MermaidTheme, String) -> String?)

///|
/// Draws `source`, returning `None` when Mermaid rejects it. `id` must be
/// unique in the document that receives the SVG. The SVG can hold HTML labels
/// written by the diagram's author, so callers sanitize it before inserting it.
pub fn MermaidRenderer::render(
  self : MermaidRenderer,
  source : String,
  theme~ : MermaidTheme,
  id~ : String,
) -> String? {
  (self.0)(source, theme, id)
}

///|
/// Host-configured Mermaid renderer; empty until the host registers one.
let mermaid_module : Ref[LazyModule[MermaidRenderer]?] = Ref(None)

///|
/// Registers a lazily loaded Mermaid renderer.
pub fn register_mermaid(loader : LazyModule[MermaidRenderer]) -> Unit {
  mermaid_module.val = Some(loader)
}

///|
/// Unregisters the Mermaid renderer, if any.
pub fn unregister_mermaid() -> Unit {
  mermaid_module.val = None
}

///|
/// Configures Mermaid to load from the lazily fetched WasmGC module built from
/// `moonbitlang/editor-diagrams/mermaid` (`editor/diagrams/mermaid`). It is a
/// separate file from `use_module`'s so a page downloads only the renderers it
/// uses. Relative URLs resolve against `document.baseURI`.
pub fn use_mermaid_module(url : String) -> Unit {
  register_mermaid(
    LazyModule(() => {
      js_import_diagrams(url, [MermaidExportName]).wait().mermaid_renderer()
    }),
  )
}

///|
/// Loads the Mermaid renderer if needed and returns it, or `None` when the host
/// registered none. Operational failures while loading propagate through the
/// error channel; a later call retries.
pub async fn load_mermaid() -> MermaidRenderer? {
  guard mermaid_module.val is Some(loader) else { return None }
  Some(loader.get())
}
