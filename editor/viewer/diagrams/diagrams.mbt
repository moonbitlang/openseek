///|
pub using @base_browser {type LazyModule}

///|
/// Diagram format rendered through the browser diagram registry.
#derive(Debug, Eq, Hash)
pub(all) enum DiagramKind {
  Diago
  Uml
  Mbti
  PackageDeps
}

///|
/// Synchronous SVG compiler for one diagram format. Invalid source returns
/// `None` so callers can keep their code fallback.
pub(all) struct Renderer((String) -> String?)

///|
/// Compiles `source` to SVG, returning `None` when compilation fails.
pub fn Renderer::render(self : Renderer, source : String) -> String? {
  (self.0)(source)
}

///|
/// Host-configured diagram renderers keyed by `DiagramKind`. Starts empty until
/// the host registers bundled renderers or calls `use_module`.
let registry : Map[DiagramKind, LazyModule[Renderer]] = Map([])

///|
/// Registers a synchronous bundled renderer for `kind`.
pub fn register(kind : DiagramKind, renderer : Renderer) -> Unit {
  registry[kind] = LazyModule::ready(renderer)
}

///|
/// Registers a lazily loaded renderer for `kind`.
pub fn register_lazy(kind : DiagramKind, loader : LazyModule[Renderer]) -> Unit {
  registry[kind] = loader
}

///|
/// Unregisters the renderer for `kind`, if any.
pub fn unregister(kind : DiagramKind) -> Unit {
  registry.remove(kind)
}

///|
/// Configures all built-in diagram kinds to load from a single lazily fetched
/// WasmGC module built from `moonbitlang/editor-diagrams` (`editor/diagrams`).
/// Relative URLs resolve against `document.baseURI`.
pub fn use_module(url : String) -> Unit {
  let kinds : FixedArray[DiagramKind] = [Diago, Uml, Mbti, PackageDeps]
  let required_exports = kinds.map(DiagramKind::export_name)
  let mod = LazyModule(() => js_import_diagrams(url, required_exports).wait())
  for kind in kinds {
    register_lazy(kind, mod.map(m => m.renderer(kind)))
  }
}

///|
/// Whether a renderer (bundled or lazy) is registered for `kind`.
pub fn is_configured(kind : DiagramKind) -> Bool {
  registry.contains(kind)
}

///|
/// Returns the renderer for `kind` immediately if already loaded, without
/// starting a module import.
pub fn try_get(kind : DiagramKind) -> Renderer? {
  registry.get(kind).bind(mod => mod.try_get())
}

///|
/// Loads the renderer for `kind` if needed and returns it, or `None` when no
/// renderer is registered for `kind`. Operational failures while loading a
/// configured renderer propagate through the error channel.
pub async fn load(kind : DiagramKind) -> Renderer? {
  guard registry.get(kind) is Some(mod) else { return None }
  Some(mod.get())
}
