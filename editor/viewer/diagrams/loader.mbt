///|
/// An instantiated WasmGC module from `editor/diagrams`.
#external
priv type DiagramsModule

///|
/// Fetches and instantiates one renderer module. Modules import only what they
/// use, so every host import they may need is offered to each of them.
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
  #|   const response = await fetch(resolved);
  #|   if (!response.ok) {
  #|     throw new Error(`failed to fetch diagram module "${resolved}": HTTP ${response.status}`);
  #|   }
  #|   const bytes = await response.arrayBuffer();
  #|
  #|   let canvasCtx = null;
  #|   let fontEpoch = 0;
  #|   let fontListenersAttached = false;
  #|
  #|   const ensureCanvas = () => {
  #|     if (!canvasCtx) {
  #|       const ctx = globalThis.document?.createElement("canvas").getContext?.("2d");
  #|       if (!ctx) return null;
  #|       ctx.fontKerning = "auto";
  #|       ctx.fontVariantCaps = "normal";
  #|       ctx.letterSpacing = "0px";
  #|       ctx.wordSpacing = "0px";
  #|       ctx.textRendering = "auto";
  #|       ctx.textAlign = "left";
  #|       ctx.textBaseline = "alphabetic";
  #|       ctx.direction = "ltr";
  #|       canvasCtx = ctx;
  #|     }
  #|     if (!fontListenersAttached && globalThis.document?.fonts) {
  #|       fontListenersAttached = true;
  #|       const bump = () => { fontEpoch = (fontEpoch + 1) | 0; };
  #|       globalThis.document.fonts.addEventListener("loadingdone", bump);
  #|       globalThis.document.fonts.addEventListener("loadingerror", bump);
  #|     }
  #|     return canvasCtx;
  #|   };
  #|
  #|   const metricKeys = [
  #|     "width",
  #|     "fontBoundingBoxAscent",
  #|     "fontBoundingBoxDescent",
  #|     "actualBoundingBoxLeft",
  #|     "actualBoundingBoxRight",
  #|     "actualBoundingBoxAscent",
  #|     "actualBoundingBoxDescent",
  #|   ];
  #|
  #|   const imports = {
  #|     // `moonbit-community/graphviz` reads `DOT_*` debug env vars via `core/env`
  #|     // (and logs under `DOT_TRACE`); browsers have no process env, so stub
  #|     // these runtime imports as absent/no-op.
  #|     console: {
  #|       log: () => {},
  #|     },
  #|     __moonbit_fs_unstable: {
  #|       begin_create_string: () => "",
  #|       string_append_char: () => {},
  #|       finish_create_string: () => "",
  #|       begin_read_string: () => 0,
  #|       string_read_char: () => -1,
  #|       finish_read_string: () => {},
  #|       get_env_var_exists: () => 0,
  #|       get_env_var: () => "",
  #|     },
  #|     __moonbit_time_unstable: {
  #|       now: () => BigInt(Date.now()),
  #|     },
  #|     js_number_array: {
  #|       get: (array, index) => array[index],
  #|     },
  #|     js_canvas: {
  #|       is_available: () => (ensureCanvas() ? 1 : 0),
  #|       font_epoch: () => fontEpoch,
  #|       document_font_stack: (property, fallback) => {
  #|         const root = globalThis.document?.documentElement;
  #|         if (!root || typeof globalThis.window?.getComputedStyle !== "function") {
  #|           return "";
  #|         }
  #|         const raw = globalThis.window.getComputedStyle(root).getPropertyValue(property).trim();
  #|         const style = globalThis.document.createElement("span").style;
  #|         style.fontFamily = raw === "" ? fallback : raw;
  #|         if (style.fontFamily === "") return "";
  #|         // Validate that the stack is also usable in a Canvas font shorthand.
  #|         style.font = "16px " + style.fontFamily;
  #|         return style.fontSize === "16px" ? style.fontFamily : "";
  #|       },
  #|       measure_text: (font, stretch, text) => {
  #|         const ctx = ensureCanvas();
  #|         if (!ctx) throw new Error("Canvas 2D context is unavailable");
  #|         // Reset first so invalid CSS never reuses the previous call's font.
  #|         ctx.font = "10px sans-serif";
  #|         ctx.font = font;
  #|         ctx.fontStretch = stretch;
  #|         const metrics = ctx.measureText(text);
  #|         const out = new Array(metricKeys.length);
  #|         for (let i = 0; i < metricKeys.length; i++) {
  #|           const value = metrics[metricKeys[i]];
  #|           if (!Number.isFinite(value)) {
  #|             throw new TypeError("Canvas TextMetrics requires " + metricKeys[i]);
  #|           }
  #|           out[i] = value;
  #|         }
  #|         return out;
  #|       },
  #|     },
  #|   };
  #|
  #|   // Use arrayBuffer() + instantiate() rather than instantiateStreaming() so
  #|   // Safari 26.2-26.5 (which supports JS String Builtins only on non-streaming
  #|   // compilation) and data: URLs work without MIME-type failures.
  #|   const { instance } = await WebAssembly.instantiate(bytes, imports, {
  #|     builtins: ["js-string"],
  #|     importedStringConstants: "_",
  #|   });
  #|   const exports = instance.exports;
  #|   for (const name of requiredExports) {
  #|     if (!exports || typeof exports[name] !== "function") {
  #|       throw new Error(`diagram module "${resolved}" is missing export "${name}"`);
  #|     }
  #|   }
  #|   return exports;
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

///|
const MermaidExportName = "render_mermaid"

///|
// language = javascript
extern "js" fn DiagramsModule::js_render_mermaid(
  self : DiagramsModule,
  export_name : String,
  source : String,
  theme : String,
  id : String,
) -> @js.Nullable[String] =
  #| (mod, name, source, theme, id) => {
  #|   try {
  #|     const svg = mod[name](source, theme, id);
  #|     return typeof svg === "string" ? svg : null;
  #|   } catch {
  #|     return null;
  #|   }
  #| }

///|
fn DiagramsModule::mermaid_renderer(self : DiagramsModule) -> MermaidRenderer {
  MermaidRenderer((source, theme, id) => {
    self
    .js_render_mermaid(MermaidExportName, source, theme.name(), id)
    .to_option()
  })
}
