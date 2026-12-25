///|
/// Maximum auto-resized height (in CSS pixels) for an inline artifact iframe.
/// Tall enough for multi-day planners and comparison tables to scroll naturally
/// with the conversation while still bounding pathological layouts.
pub const ArtifactFrameMaxHeight : Int32 = 16000

///|
const ARTIFACT_FRAME_POLICY : String = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; connect-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'"

///|
/// Shared base stylesheet injected into every inline artifact iframe before
/// author styles. Mirrors MoonBit 365's light/dark semantic palette through
/// `--host-*` custom properties so components blend naturally into the host
/// transcript and follow live `data-theme` switches without reloading.
const ARTIFACT_FRAME_THEME_STYLE : String = "<style>:root{color-scheme:light dark;--host-bg:transparent;--host-canvas:light-dark(#ffffff,#191919);--host-surface:light-dark(#fafafa,#1f1f1f);--host-surface-subtle:light-dark(#f2f2f2,#252525);--host-fg:light-dark(#191919,#f1f1f1);--host-fg-secondary:light-dark(#3f444d,#a3a3a3);--host-muted:light-dark(#565d68,#969daa);--host-border:light-dark(#e5e5e5,#303030);--host-accent:light-dark(#315fe5,#257ddf);--host-accent-soft:light-dark(#eef2fe,#1e2740);--host-accent-border:light-dark(#d6e0fd,#2f3e63);--host-on-accent:#ffffff;--host-success:light-dark(#176b46,#3fd089);--host-danger:light-dark(#c0453b,#ff8a80);--host-warning:light-dark(#875a16,#e3b341);--host-radius:12px;--host-radius-sm:8px;--host-font-sans:ui-sans-serif,system-ui,-apple-system,BlinkMacSystemFont,\"PingFang SC\",\"Hiragino Sans GB\",\"Noto Sans CJK SC\",\"Segoe UI\",sans-serif;--host-font-mono:ui-monospace,SFMono-Regular,Menlo,Monaco,Consolas,\"Liberation Mono\",\"Courier New\",monospace}:root[data-theme=\"light\"]{color-scheme:light}:root[data-theme=\"dark\"]{color-scheme:dark}html{height:auto!important;min-height:0!important;background:transparent}body{background:transparent;color:var(--host-fg);font-family:var(--host-font-sans)}</style>"

///|
/// Runs inside the frame before the artifact to capture `window.parent`, report
/// natural flow height (growing and shrinking with dynamic content), and
/// surface uncaught boot-time and runtime script errors instead of failing
/// silently.
let artifact_frame_resize : String =
  // language = javascript
  #|const MAX_HEIGHT = 16000;
  #|const postHeight = parent.postMessage.bind(parent);
  #|const measure = () => {
  #|  const root = document.documentElement;
  #|  const body = document.body;
  #|  if (!root || !body) return 420;
  #|  const rawZoom = typeof root.currentCSSZoom === "number"
  #|    ? root.currentCSSZoom
  #|    : parseFloat(getComputedStyle(root).zoom);
  #|  const zoom = Number.isFinite(rawZoom) && rawZoom > 0 ? rawZoom : 1;
  #|  const bodyStyle = getComputedStyle(body);
  #|  const padBottom = (parseFloat(bodyStyle.paddingBottom) || 0) * zoom;
  #|  const borderBottom = (parseFloat(bodyStyle.borderBottomWidth) || 0) * zoom;
  #|  const marginBottom = (parseFloat(bodyStyle.marginBottom) || 0) * zoom;
  #|  const rootRect = root.getBoundingClientRect();
  #|  let maxBottom = 0;
  #|  for (const child of body.children) {
  #|    if (child.tagName === "SCRIPT" || child.tagName === "STYLE") continue;
  #|    const style = getComputedStyle(child);
  #|    if (style.display === "none") continue;
  #|    const rect = child.getBoundingClientRect();
  #|    if (rect.height <= 0 && rect.width <= 0) continue;
  #|    const childMb = (parseFloat(style.marginBottom) || 0) * zoom;
  #|    maxBottom = Math.max(maxBottom, rect.bottom + childMb);
  #|  }
  #|  const childrenHeight = maxBottom > 0
  #|    ? maxBottom - rootRect.top + padBottom + borderBottom + marginBottom
  #|    : 0;
  #|  const height = Math.max(rootRect.height, childrenHeight);
  #|  return Number.isFinite(height) && height > 0 ? Math.ceil(height) : 420;
  #|};
  #|let lastSent = 0;
  #|let pending = 0;
  #|let pendingError = null;
  #|const sendNow = () => {
  #|  pending = 0;
  #|  const height = measure();
  #|  if (document.documentElement) {
  #|    document.documentElement.style.overflowY = height > MAX_HEIGHT ? "auto" : "hidden";
  #|  }
  #|  if (height === lastSent) return;
  #|  lastSent = height;
  #|  postHeight(
  #|    heightToken === null
  #|      ? { type: "openseek-artifact-height", height }
  #|      : { type: "openseek-artifact-height", height, token: heightToken },
  #|    "*",
  #|  );
  #|};
  #|const schedule = () => {
  #|  if (!pending) pending = requestAnimationFrame(sendNow);
  #|};
  #|const renderError = message => {
  #|  const body = document.body;
  #|  if (!body || !message) return false;
  #|  let bar = document.getElementById("__openseek_artifact_error");
  #|  if (!bar) {
  #|    bar = document.createElement("div");
  #|    bar.id = "__openseek_artifact_error";
  #|    bar.setAttribute("role", "alert");
  #|    bar.style.cssText = "margin:10px 0 0;padding:8px 10px;border-radius:var(--host-radius-sm,8px);border:1px solid color-mix(in srgb,var(--host-danger,#c0453b) 35%,transparent);background:color-mix(in srgb,var(--host-danger,#c0453b) 8%,transparent);color:var(--host-danger,#c0453b);font:12px/1.45 var(--host-font-mono,monospace);white-space:pre-wrap;overflow-wrap:anywhere";
  #|    body.appendChild(bar);
  #|  }
  #|  bar.textContent = "Script error: " + String(message);
  #|  return true;
  #|};
  #|const showRuntimeError = message => {
  #|  if (!message) return;
  #|  if (renderError(message)) {
  #|    pendingError = null;
  #|    schedule();
  #|  } else {
  #|    pendingError = String(message);
  #|  }
  #|};
  #|addEventListener("error", event => {
  #|  showRuntimeError(event.message || event.error?.message || "Unexpected error");
  #|});
  #|addEventListener("unhandledrejection", event => {
  #|  const reason = event.reason;
  #|  showRuntimeError(reason instanceof Error ? reason.message : String(reason ?? "Unhandled rejection"));
  #|});
  #|const start = () => {
  #|  if (!document.body) return;
  #|  if (pendingError) {
  #|    renderError(pendingError);
  #|    pendingError = null;
  #|  }
  #|  if (typeof ResizeObserver === "function") {
  #|    const observer = new ResizeObserver(schedule);
  #|    observer.observe(document.body);
  #|    if (document.documentElement) observer.observe(document.documentElement);
  #|  }
  #|  if (typeof MutationObserver === "function") {
  #|    new MutationObserver(schedule).observe(document.body, {
  #|      childList: true,
  #|      subtree: true,
  #|      attributes: true,
  #|      characterData: true,
  #|    });
  #|  }
  #|  addEventListener("resize", schedule);
  #|  document.fonts?.ready?.then(schedule).catch(() => {});
  #|  sendNow();
  #|};
  #|if (document.readyState === "loading") {
  #|  addEventListener("DOMContentLoaded", start, { once: true });
  #|} else {
  #|  start();
  #|}
  #|addEventListener("load", schedule);

///|
fn has_ascii_prefix_ignore_case(text : StringView, prefix : String) -> Bool {
  text.length() >= prefix.length() &&
  text[:prefix.length()].equal_ignore_ascii_case(prefix)
}

///|
/// Scan past a `<!doctype ...>` declaration, respecting quoted strings and
/// internal DTD subsets (`[ ... ]`) common in standalone SVG files.
fn find_doctype_end(text : StringView, start : Int32) -> Int32? {
  let mut quote = 0
  let mut brackets = 0
  for i in start..<text.length() {
    let unit = text.code_unit_at(i).to_int()
    if quote != 0 {
      if unit == quote {
        quote = 0
      }
      continue
    }
    if unit == 0x22 || unit == 0x27 {
      quote = unit
    } else if unit == 0x5B {
      brackets += 1
    } else if unit == 0x5D {
      if brackets > 0 {
        brackets -= 1
      }
    } else if unit == 0x3E && brackets == 0 {
      return Some(i)
    }
  }
  None
}

///|
/// Strip an optional leading XML declaration and `<!doctype ...>` so the host's
/// `<!doctype html>` stays first and keeps every embedded document in Standards
/// Mode without lowercasing or copying large payloads unnecessarily.
fn strip_leading_doctype(content : String) -> String {
  let without_bom = content.strip_prefix("\u{FEFF}").unwrap_or(content)
  let mut view = without_bom.trim_start()
  let mut stripped = false
  if has_ascii_prefix_ignore_case(view, "<?xml") &&
    view.length() > 5 &&
    view.code_unit_at(5).to_int() is (0x20 | 0x09 | 0x0A | 0x0D | 0x3F) &&
    view.find("?>") is Some(end) {
    view = view[end + 2:].trim_start()
    stripped = true
  }
  if has_ascii_prefix_ignore_case(view, "<!doctype") &&
    find_doctype_end(view, 9) is Some(end) {
    view[end + 1:].to_owned()
  } else if stripped {
    view.to_owned()
  } else {
    without_bom.to_owned()
  }
}

///|
/// Wrap self-contained artifact HTML/SVG with strict CSP, host design tokens,
/// the host-provided `bridge_script`, Standards Mode doctype, auto-resize, and
/// runtime error reporting.
pub fn artifact_srcdoc(
  content : String,
  bridge_script~ : String,
  height_token? : String,
) -> String {
  let height_token_binding = match height_token {
    Some(token) => "const heightToken = \{Json::string(token).stringify()};\n"
    None => "const heightToken = null;\n"
  }
  "<!doctype html>" +
  "<meta http-equiv=\"Content-Security-Policy\" content=\"\{ARTIFACT_FRAME_POLICY}\"><meta name=\"referrer\" content=\"no-referrer\">" +
  ARTIFACT_FRAME_THEME_STYLE +
  "<script>(() => {\nconst parent = window.parent;\n{\n\{height_token_binding}\{artifact_frame_resize}\n}\n{\n\{bridge_script}\n}\n})();</script>" +
  strip_leading_doctype(content)
}
