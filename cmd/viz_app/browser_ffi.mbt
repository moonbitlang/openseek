// Browser access for the session viewer. Prefer Rabbita's typed DOM API;
// use its JS interop for missing bindings and keep the remaining FFI here.

///|
priv struct HashParams(@js.Value)

///|
fn read_hash_params() -> HashParams? {
  let location : @js.Value = @js.globalThis.get_with_string("location")
  if location.is_undefined() {
    return None
  }
  let hash : String = location.get_with_string("hash")
  let query = if hash.strip_prefix("#") is Some(rest) {
    rest.to_owned()
  } else {
    hash
  }
  let params : @js.Value = @js.globalThis.new_with_string("URLSearchParams", [
    query,
  ])
  Some(HashParams(params))
}

///|
fn HashParams::get(self : HashParams, key : String) -> String? {
  let value : @js.Nullable[String] = self.0.apply_with_string("get", [key])
  value.to_option()
}

///|
fn HashParams::set(self : HashParams, key : String, value : String) -> Unit {
  self.0.apply_with_string("set", [key, value])
}

///|
fn HashParams::delete(self : HashParams, key : String) -> Unit {
  self.0.apply_with_string("delete", [key])
}

///|
fn HashParams::save(self : HashParams) -> Unit {
  @dom.window().replace_url("#" + self.0.to_string())
}

///|
// Keep JS coercion semantics: parseInt accepts a decimal prefix, whereas
// Number consumes the whole value and treats an empty string as zero.
fn decimal_prefix(value : String) -> Double {
  @js.globalThis.apply_with_string("parseInt", [
    @js.Value::cast_from(value),
    @js.Value::cast_from(10),
  ])
}

///|
fn browser_number(value : String) -> Double {
  @js.globalThis.apply_with_string("Number", [value])
}

///|
fn toggle_class(element : @dom.Element, name : String, enabled : Bool) -> Unit {
  let classes : @js.Value = @js.Value::cast_from(element).get_with_string(
    "classList",
  )
  let _ : Bool = classes.apply_with_string("toggle", [
    @js.Value::cast_from(name),
    @js.Value::cast_from(enabled),
  ])
}

///|
fn has_class(element : @dom.Element, name : String) -> Bool {
  let classes : @js.Value = @js.Value::cast_from(element).get_with_string(
    "classList",
  )
  classes.apply_with_string("contains", [@js.Value::cast_from(name)])
}

///|
fn element_style(element : @dom.Element) -> @dom.CSSStyleDeclaration {
  @js.Value::cast_from(element).get_with_string("style")
}

///|
fn set_text_content(element : @dom.Element, text : String) -> Unit {
  @js.Value::cast_from(element).set_with_string("textContent", text)
}

///|
fn element_offset_width(element : @dom.Element) -> Double {
  @js.Value::cast_from(element).get_with_string("offsetWidth")
}

///|
fn encode_uri_component(value : String) -> String {
  @js.globalThis.apply_with_string("encodeURIComponent", [value])
}

///|
/// Set `data-theme` on the document root. `light`/`dark` pick a fixed palette;
/// `system` defers to the OS via the stylesheet's `prefers-color-scheme` query.
extern "js" fn set_document_theme(theme : String) -> Unit = "(t) => document.documentElement.setAttribute('data-theme', t)"

///|
/// Sync the resolved host theme (`light`/`dark`) and locale to every rendered
/// interactive artifact iframe without reloading its `srcdoc`.
// language = javascript
extern "js" fn sync_artifact_frames_context() -> Unit =
  #|() => {
  #|  if (typeof document === "undefined" || typeof window === "undefined") return;
  #|  const attr = document.documentElement.getAttribute("data-theme");
  #|  const theme = attr === "dark"
  #|    ? "dark"
  #|    : attr === "light"
  #|      ? "light"
  #|      : (typeof window.matchMedia === "function" && window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light");
  #|  const locale = document.documentElement.lang || (typeof navigator === "object" && navigator.language) || "en";
  #|  for (const frame of document.querySelectorAll("iframe.workspace-artifact")) {
  #|    frame.contentWindow?.postMessage(
  #|      { type: "openseek-artifact-context", version: 2, theme, locale },
  #|      "*",
  #|    );
  #|  }
  #|}

///|
/// Listen for interactive artifact frame ready/resize messages and OS theme
/// changes so embedded artifacts stay sized and themed in lockstep with the viewer.
// language = javascript
extern "js" fn install_artifact_frame_host() -> Unit =
  #|() => {
  #|  if (typeof document === "undefined" || typeof window === "undefined") return;
  #|  const resolveContext = () => {
  #|    const attr = document.documentElement.getAttribute("data-theme");
  #|    const theme = attr === "dark"
  #|      ? "dark"
  #|      : attr === "light"
  #|        ? "light"
  #|        : (typeof window.matchMedia === "function" && window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light");
  #|    const locale = document.documentElement.lang || (typeof navigator === "object" && navigator.language) || "en";
  #|    return { type: "openseek-artifact-context", version: 2, theme, locale };
  #|  };
  #|  const findSourceFrame = source => {
  #|    if (!source) return null;
  #|    for (const frame of document.querySelectorAll("iframe.workspace-artifact")) {
  #|      if (frame.contentWindow === source) return frame;
  #|    }
  #|    return null;
  #|  };
  #|  window.addEventListener("message", event => {
  #|    const data = event.data;
  #|    if (!data || typeof data !== "object") return;
  #|    const frame = findSourceFrame(event.source);
  #|    if (!frame) return;
  #|    if (data.type === "openseek-artifact-ready" && data.version === 2) {
  #|      frame.contentWindow?.postMessage(resolveContext(), "*");
  #|      return;
  #|    }
  #|    if (data.type === "openseek-artifact-height" && typeof data.height === "number" && Number.isFinite(data.height)) {
  #|      const clamped = Math.min(16000, Math.max(64, Math.ceil(data.height)));
  #|      const height = clamped + "px";
  #|      if (frame.style.height !== height) {
  #|        frame.style.height = height;
  #|      }
  #|    }
  #|  });
  #|  if (typeof window.matchMedia === "function") {
  #|    const media = window.matchMedia("(prefers-color-scheme: dark)");
  #|    const syncAll = () => {
  #|      const context = resolveContext();
  #|      for (const frame of document.querySelectorAll("iframe.workspace-artifact")) {
  #|        frame.contentWindow?.postMessage(context, "*");
  #|      }
  #|    };
  #|    if (typeof media.addEventListener === "function") {
  #|      media.addEventListener("change", syncAll);
  #|    }
  #|  }
  #|}

///|
/// Whether a self-contained export (see `inspect --export`) baked a
/// response for `url` into `window.__OPENSEEK_DATA__`. False in a normal server
/// build, where the global is absent and every lookup misses.
extern "js" fn embedded_has(url : String) -> Bool = "(url) => (typeof window !== 'undefined') && !!window.__OPENSEEK_DATA__ && Object.prototype.hasOwnProperty.call(window.__OPENSEEK_DATA__, url)"

///|
/// The baked response body for `url`. Only called after `embedded_has` is true.
extern "js" fn embedded_get(url : String) -> String = "(url) => window.__OPENSEEK_DATA__[url]"

///|
/// `rabbita/dom` binds `DataTransfer.items` but not `DataTransfer.files`; a
/// dropped `File` is a `Blob` subtype, which is all the reader needs.
extern "js" fn data_transfer_file_count(transfer : @dom.DataTransfer) -> Int32 = "(t) => (t.files ? t.files.length : 0)"

///|
extern "js" fn data_transfer_file_name(
  transfer : @dom.DataTransfer,
  index : Int32,
) -> String = "(t, i) => t.files[i].name"

///|
extern "js" fn data_transfer_file(
  transfer : @dom.DataTransfer,
  index : Int32,
) -> @dom.Blob = "(t, i) => t.files[i]"

///|
// language = javascript
extern "js" fn format_unix_ms_utc(milliseconds : Double) -> String =
  #|(milliseconds) => {
  #|  const date = new Date(milliseconds);
  #|  if (!Number.isFinite(date.getTime())) return "";
  #|  return date.toISOString().slice(0, 16).replace("T", " ") + " UTC";
  #|}

///|
/// The `inspect --watch` polling interval the server injected into the shell as
/// `window.__OPENSEEK_WATCH_MS__`, or 0 when absent (no `--watch`).
extern "js" fn watch_interval_ms() -> Int32 = "() => { const ms = (typeof window !== 'undefined') ? window.__OPENSEEK_WATCH_MS__ : undefined; return (Number.isInteger(ms) && ms > 0) ? ms : 0; }"

///|
/// Whether the scrolling `.main` pane is at (or within a few lines of) its
/// bottom, so a watch refresh knows the reader is following the log.
extern "js" fn main_scrolled_to_bottom() -> Bool = "() => { const main = document.querySelector('.main'); return !main || main.scrollHeight - main.scrollTop - main.clientHeight < 80; }"

///|
/// Scroll `.main` to its bottom once the freshly rendered events are laid out.
extern "js" fn scroll_main_to_bottom() -> Unit = "() => { requestAnimationFrame(() => requestAnimationFrame(() => { const main = document.querySelector('.main'); if (main) main.scrollTop = main.scrollHeight; })); }"

///|
/// GET `url` and resolve to its body text; a non-2xx status or a network
/// failure rejects with `HTTP <code> <reason>` or the browser's message.
// language = javascript
extern "js" fn browser_fetch_text(url : String) -> @js.Promise[String] =
  #|(url) => fetch(url).then((response) => {
  #|  if (!response.ok) {
  #|    const reason = response.statusText ? ` ${response.statusText}` : "";
  #|    throw new Error(`HTTP ${response.status}${reason}`);
  #|  }
  #|  return response.text();
  #|})
