///|
#external
priv type DiagramsModule

///|
// language = javascript
extern "js" fn js_import_diagrams(
  url : String,
  required_exports : FixedArray[String],
) -> @js.Promise[DiagramsModule] =
  #| async (url, requiredExports) => {
  #|   const base =
  #|     typeof document === "object" && document !== null && typeof document.baseURI === "string"
  #|       ? document.baseURI
  #|       : undefined;
  #|   const resolved = base !== undefined ? new URL(url, base).href : new URL(url).href;
  #|   const mod = await import(resolved);
  #|   for (const name of requiredExports) {
  #|     if (!mod || typeof mod[name] !== "function") {
  #|       throw new Error(`diagram module "${resolved}" is missing export "${name}"`);
  #|     }
  #|   }
  #|   return mod;
  #| }

///|
fn DiagramKind::export_name(self : DiagramKind) -> String {
  match self {
    Diago => "render_diago"
    Uml => "render_uml"
    Mbti => "render_mbti"
    PackageDeps => "render_package_deps"
  }
}

///|
// language = javascript
extern "js" fn DiagramsModule::js_call_export(
  self : DiagramsModule,
  export_name : String,
  source : String,
) -> @js.Nullable[String] =
  #| (mod, name, source) => {
  #|   try {
  #|     const fn = mod[name];
  #|     if (typeof fn !== "function") return null;
  #|     const svg = fn(source);
  #|     return typeof svg === "string" ? svg : null;
  #|   } catch {
  #|     return null;
  #|   }
  #| }

///|
fn DiagramsModule::renderer(
  self : DiagramsModule,
  kind : DiagramKind,
) -> Renderer {
  let export_name = kind.export_name()
  Renderer(source => self.js_call_export(export_name, source).to_option())
}
