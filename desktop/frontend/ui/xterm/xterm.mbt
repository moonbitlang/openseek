// Declarative Rabbita widget wrapping the packaged xterm.js emulator
// (loaded on demand as `globalThis.__openseek_xterm` alongside
// `/assets/xterm.css`) via `@widget.widget`.
//
// Owns DOM mounting, ResizeObserver fitting, CSSOM typography/theme sync,
// binary input encoding, graceful unmount draining for final screen snapshots,
// and microtask-deferred fitting outside xterm's write callback stack.

///|
const DefaultScrollback : Int32 = 10000

///|
/// Cap OSC 52 clipboard writes so runaway terminal output cannot stall the
/// browser clipboard API.
const MaxOsc52ClipboardChars : Int32 = 1_048_576

///|
/// Terminal grid dimensions reported by xterm.
#derive(Eq, @debug.Debug)
pub(all) struct Size {
  cols : Int32
  rows : Int32
}

///|
/// Plain-text capture of xterm's normal screen buffer (scrollback included).
#derive(Eq, @debug.Debug)
pub struct ScreenSnapshot {
  text : String
  truncated : Bool
}

///|
/// Reactive inputs for one mounted xterm widget.
/// `dark_mode` and `font_scale` act as invalidation keys for re-reading the
/// document's registered CSSOM tokens (`--font-size-sm`, `--font-family-terminal`,
/// and surface/text/selection colors) during the post-render update.
#derive(Eq, @debug.Debug)
pub struct Props {
  visible : Bool
  focus_seq : Int32?
  dark_mode : Bool
  font_scale : Int32
}

///|
pub fn Props::Props(
  visible~ : Bool,
  focus_seq? : Int32,
  dark_mode~ : Bool,
  font_scale~ : Int32,
) -> Props {
  { visible, focus_seq, dark_mode, font_scale, }
}

///|
/// Survives host-node replacement within a single widget scope so an already
/// consumed focus request is never replayed on remount.
priv struct FocusTracker {
  mut consumed_seq : Int32?
}

///|
/// One submitted write tracked in submission order so a synchronous write
/// failure never settles a cumulative acknowledgement ahead of an earlier
/// still-parsing chunk.
priv struct PendingWrite {
  mut done : Bool
  on_done : (() -> Unit)?
}

///|
priv enum WebglState {
  NotLoaded
  Loaded(@js.Value, @js.Value?)
  Disabled
}

///|
priv struct MountedTerm {
  term : @js.Value
  fit : @js.Value
  element : @dom.Element
  mut observer : @js.Value?
  mut webgl : WebglState
  disposables : Array[@js.Value]
  focus_tracker : FocusTracker
  mut visible : Bool
  mut unmounted : Bool
  mut disposed : Bool
  mut output_corrupted : Bool
  mut pending_snapshots : Int32
  active_writes : Array[PendingWrite]
  mut deferred_fit : Bool
  mut fit_scheduled : Bool
}

///|
/// Imperative handle to a mounted xterm instance. Published synchronously via
/// `on_attach` before `on_ready` and revoked via `on_detach` on unmount.
struct Handle {
  mounted : MountedTerm
}

///|
priv enum WidgetState {
  Loading
  Failed
  Active(Handle)
}

///|
priv struct WidgetSlot {
  mut state : WidgetState
  mut props : Props
  mut unmounted : Bool
  mut focus_baseline : @js.Value?
}

///|
priv struct TerminalStyle {
  font_family : String
  font_size : Double
  background : String
  foreground : String
  selection : String
}

///|
fn js_prop(value : @js.Value, key : String) -> @js.Value? {
  let prop : @js.Value = value.get_with_string(key)
  if prop.is_undefined() || prop.is_null() {
    None
  } else {
    Some(prop)
  }
}

///|
fn js_bool(value : @js.Value, key : String) -> Bool {
  match js_prop(value, key) {
    Some(prop) => (@js.Cast::into(prop) : Bool?).unwrap_or(false)
    None => false
  }
}

///|
fn js_string(value : @js.Value, key : String) -> String? {
  js_prop(value, key).bind(prop => (@js.Cast::into(prop) : String?))
}

///|
/// Allow only web URI schemes (`http://`, `https://`) from OSC 8 or detected
/// terminal links before they leave the xterm boundary. Rejects schemes such as
/// `javascript:`, `data:`, or `file:` as well as control characters.
fn is_supported_link_url(url : String) -> Bool {
  let trimmed = url.trim().to_owned()
  guard !trimmed.is_empty() else { return false }
  for ch in trimmed {
    let code = ch.to_int()
    if code < 0x20 || code == 0x7f {
      return false
    }
  }
  let lower = trimmed.to_lower()
  lower.has_prefix("http://") || lower.has_prefix("https://")
}

///|
fn is_mouse_reporting_active(term : @js.Value) -> Bool {
  guard js_prop(term, "modes").bind(modes => {
      js_string(modes, "mouseTrackingMode")
    })
    is Some(mode) else {
    return false
  }
  !mode.is_empty() && mode != "none"
}

///|
fn has_selection(term : @js.Value) -> Bool {
  guard js_prop(term, "hasSelection") is Some(_) else { return false }
  let selected : @js.Value = @js.Error_::wrap(() => {
    term.apply_with_string("hasSelection", no_args())
  }) catch {
    _ => return false
  }
  (@js.Cast::into(selected) : Bool?).unwrap_or(false)
}

///|
fn is_primary_button_event(event : @js.Value) -> Bool {
  match js_prop(event, "button") {
    Some(prop) => (@js.Cast::into(prop) : Int32?) == Some(0)
    None => true
  }
}

///|
/// The modifier key that activates links while a TUI enables mouse reporting
/// (Cmd on macOS, Ctrl on Windows/Linux).
fn is_link_modifier_event(event : @js.Value, is_apple~ : Bool) -> Bool {
  if is_apple {
    js_bool(event, "metaKey")
  } else {
    js_bool(event, "ctrlKey")
  }
}

///|
/// Decide whether a mouse event on a detected link should activate it.
/// - Ignores non-primary buttons and clicks that finished a text selection.
/// - When TUI mouse reporting is active, requires Cmd (macOS) / Ctrl (other)
///   so plain clicks continue reaching the TUI application.
/// - Outside mouse reporting, preserves plain left-click while ignoring
///   platform selection-forcing modifiers (Option on macOS, Shift elsewhere).
fn should_activate_link(
  term : @js.Value,
  event : @js.Value,
  is_apple~ : Bool,
) -> Bool {
  guard is_primary_button_event(event) else { return false }
  guard !has_selection(term) else { return false }
  if is_mouse_reporting_active(term) {
    is_link_modifier_event(event, is_apple~)
  } else if is_apple && js_bool(event, "altKey") {
    false
  } else if !is_apple && js_bool(event, "shiftKey") {
    false
  } else {
    true
  }
}

///|
fn no_args() -> FixedArray[@js.Value] {
  []
}

///|
fn try_call_no_args(target : @js.Value, method_ : String) -> Unit {
  ignore(
    try {
      let _ : @js.Value = @js.Error_::wrap(() => {
        target.apply_with_string(method_, no_args())
      })
    } catch {
      _ => ()
    },
  )
}

///|
fn xterm_module() -> @js.Value? {
  js_prop(@js.globalThis, "__openseek_xterm")
}

///|
/// Load `/assets/xterm.css` and `/assets/xterm.js` in parallel via `LazyModule`
/// before mounting the first terminal so `FitAddon.fit()` measures the styled
/// layout. Any failure (CSS or JS) propagates so `LazyModule` retries on a
/// subsequent mount instead of caching a broken state.
let xterm_loader : @base_browser.LazyModule[@js.Value] = @base_browser.LazyModule(() => {
    @async.with_task_group(group => {
      let css = group.spawn(() => @assets.load_stylesheet("/assets/xterm.css"))
      let js = group.spawn(() => {
        if xterm_module() is None {
          @assets.load_script("/assets/xterm.js")
        }
      })
      css.wait()
      js.wait()
    })
    guard xterm_module() is Some(module_) else {
      fail("xterm script did not register __openseek_xterm")
    }
    module_
  },
)

///|
fn current_active_element() -> @js.Value? {
  guard js_prop(@js.globalThis, "document") is Some(doc) else { return None }
  js_prop(doc, "activeElement")
}

///|
/// Preserve focus changes the user made while xterm assets were downloading:
/// only focus the newly mounted terminal if focus is still on the baseline
/// element captured when the mount (or latest focus request) started, or has
/// fallen back to `document.body` / `documentElement`.
fn should_restore_focus(baseline : @js.Value?) -> Bool {
  guard current_active_element() is Some(active) else { return true }
  if js_prop(@js.globalThis, "document") is Some(doc) {
    if js_prop(doc, "body") is Some(body) && physical_equal(active, body) {
      return true
    }
    if js_prop(doc, "documentElement") is Some(root) &&
      physical_equal(active, root) {
      return true
    }
  }
  baseline.map_or(false, base => physical_equal(base, active))
}

///|
/// Run `f` in a microtask outside xterm's synchronous write callback stack so
/// `FitAddon.fit()` -> `WriteBuffer.flushSync()` cannot re-enter an active
/// write batch before `_bufferOffset` advances.
fn schedule_microtask(f : () -> Unit) -> Unit {
  if js_prop(@js.globalThis, "queueMicrotask") is Some(_) {
    let _ : @js.Value = @js.globalThis.apply_with_string("queueMicrotask", [
      @js.Value::cast_from(f),
    ])
  } else {
    let promise : @js.Value = @js.globalThis.get_with_string("Promise")
    let resolved : @js.Value = promise.apply_with_string("resolve", no_args())
    let _ : @js.Value = resolved.apply_with_string("then", [
      @js.Value::cast_from(f),
    ])
  }
}

///|
/// Resolve live typography and colors from the document's registered CSS
/// tokens into values xterm accepts.
fn terminal_style() -> TerminalStyle {
  match @dom.document().get_document_element() {
    Some(root) => {
      let style = @dom.window().get_computed_style(root)
      let font_size_text = style
        .get_property_value("--font-size-sm")
        .trim()
        .to_owned()
      let font_size = match font_size_text.strip_suffix("px") {
        Some(value) => @string.parse_double(value) catch { _ => 13.0 }
        None => 13.0
      }
      let mono_font = style.get_property_value("--font-family-terminal").trim()
      let font_family = if mono_font.is_empty() {
        "monospace"
      } else {
        mono_font.to_owned()
      }
      {
        font_family,
        font_size,
        background: style
        .get_property_value("--color-bg-surface")
        .trim()
        .to_owned(),
        foreground: style
        .get_property_value("--color-text-primary")
        .trim()
        .to_owned(),
        selection: style
        .get_property_value("--color-text-selection")
        .trim()
        .to_owned(),
      }
    }
    None =>
      {
        font_family: "monospace",
        font_size: 13.0,
        background: "#ffffff",
        foreground: "#16171a",
        selection: "#eef2fe",
      }
  }
}

///|
fn TerminalStyle::theme_js(self : TerminalStyle) -> @js.Value {
  let theme = @js.Object::new()
  theme["background"] = self.background
  theme["foreground"] = self.foreground
  theme["cursor"] = self.foreground
  // xterm's default selection is translucent white, which disappears against
  // light-theme surfaces. Use the app's text-selection token so normal text,
  // the editor, and the terminal stay visually consistent.
  theme["selectionBackground"] = self.selection
  theme["selectionInactiveBackground"] = self.selection
  theme.to_value()
}

///|
fn TerminalStyle::apply_to(
  self : TerminalStyle,
  options : @js.Value,
  include_font~ : Bool = true,
) -> Unit {
  options.set_with_string("theme", self.theme_js())
  if include_font {
    options.set_with_string("fontFamily", self.font_family)
    options.set_with_string("fontSize", self.font_size)
  }
}

///|
/// Whether the host element is laid out with room to draw. Fitting a zero-size
/// element would collapse the emulator and backing PTY to a single row.
fn has_area(element : @js.Value) -> Bool {
  let width : Int32 = element.get_with_string("clientWidth")
  let height : Int32 = element.get_with_string("clientHeight")
  width > 0 && height > 0
}

///|
/// Whether `FitAddon` can compute a valid grid (i.e. xterm has nonzero cell
/// metrics as well as a nonzero host element). When `proposeDimensions` is
/// absent (e.g. minimal unit-test mocks), fall back to `true`.
fn can_propose_dimensions(fit : @js.Value) -> Bool {
  guard js_prop(fit, "proposeDimensions") is Some(_) else { return true }
  let dims : @js.Value = @js.Error_::wrap(() => {
    fit.apply_with_string("proposeDimensions", no_args())
  }) catch {
    _ => return false
  }
  !dims.is_undefined() && !dims.is_null()
}

///|
fn MountedTerm::apply_focus(self : MountedTerm, seq : Int32) -> Unit {
  guard !self.unmounted && !self.disposed else { return }
  guard self.focus_tracker.consumed_seq != Some(seq) else { return }
  self.focus_tracker.consumed_seq = Some(seq)
  let _ : @js.Value = self.term.apply_with_string("focus", no_args())
}

///|
/// Focus the mounted terminal for targeted focus request `seq` if that request
/// has not already been consumed. Used by update-issued `after_render` commands
/// for same-frame focus handoff after tab switches or closes.
pub fn Handle::focus(self : Handle, seq~ : Int32) -> Unit {
  self.mounted.apply_focus(seq)
}

///|
fn MountedTerm::is_idle(self : MountedTerm) -> Bool {
  self.active_writes.is_empty() && self.pending_snapshots == 0
}

///|
/// Fit the terminal to its host element when measurable and idle. If writes or
/// snapshots are in flight, defer the fit until xterm finishes parsing so
/// `WriteBuffer.flushSync()` cannot replay partially processed chunks.
/// Returns `true` only when a fit with valid cell metrics actually executed.
fn MountedTerm::request_fit(self : MountedTerm) -> Bool {
  guard !self.unmounted && !self.disposed else { return false }
  guard has_area(@js.Value::cast_from(self.element)) else { return false }
  if !self.is_idle() {
    self.deferred_fit = true
    return false
  }
  guard can_propose_dimensions(self.fit) else { return false }
  self.deferred_fit = false
  let _ : @js.Value = self.fit.apply_with_string("fit", no_args())
  true
}

///|
/// Schedule any deferred fit on a microtask outside xterm's write callback
/// stack so xterm finishes advancing `_bufferOffset` before `fit()` runs.
fn MountedTerm::schedule_deferred_fit(self : MountedTerm) -> Unit {
  guard !self.fit_scheduled &&
    self.deferred_fit &&
    !self.unmounted &&
    !self.disposed &&
    self.is_idle() else {
    return
  }
  self.fit_scheduled = true
  schedule_microtask(() => {
    self.fit_scheduled = false
    guard !self.unmounted &&
      !self.disposed &&
      self.deferred_fit &&
      self.is_idle() else {
      return
    }
    ignore(self.request_fit())
  })
}

///|
/// Settle completed writes strictly from the head of `active_writes` so a
/// synchronous failure on a later chunk never triggers a cumulative
/// acknowledgement ahead of an earlier chunk still parsing in xterm.
fn MountedTerm::drain_completed_writes(self : MountedTerm) -> Unit {
  while self.active_writes.get(0) is Some(head) && head.done {
    ignore(self.active_writes.remove(0))
    if head.on_done is Some(cb) {
      cb()
    }
  }
  if self.is_idle() && self.deferred_fit {
    self.schedule_deferred_fit()
  }
}

///|
fn MountedTerm::detach_webgl_listener(self : MountedTerm) -> Unit {
  if self.webgl is Loaded(addon, Some(sub)) {
    self.webgl = Loaded(addon, None)
    try_call_no_args(sub, "dispose")
  }
}

///|
/// Attach `@xterm/addon-webgl` once the terminal is visible, falling back
/// silently to xterm's DOM renderer if WebGL2 is unavailable or loses context.
fn MountedTerm::ensure_webgl(self : MountedTerm) -> Unit {
  guard !self.unmounted && !self.disposed else { return }
  guard self.webgl is NotLoaded else { return }
  guard xterm_module() is Some(module_) else { return }
  guard js_prop(module_, "WebglAddon") is Some(webgl_ctor) else {
    self.webgl = Disabled
    return
  }
  let mut created_addon : @js.Value? = None
  let mut created_sub : @js.Value? = None
  try {
    let _ : @js.Value = @js.Error_::wrap(() => {
      let addon : @js.Value = webgl_ctor.new(no_args())
      created_addon = Some(addon)
      let loss_sub : @js.Value? = if js_prop(addon, "onContextLoss") is Some(_) {
        let on_loss = (_ : @js.Value) => {
          guard !self.unmounted && !self.disposed else { return }
          guard self.webgl is Loaded(current, sub) else { return }
          self.webgl = Disabled
          if sub is Some(disposable) {
            try_call_no_args(disposable, "dispose")
          }
          try_call_no_args(current, "dispose")
          ignore(self.request_fit())
        }
        let sub : @js.Value = addon.apply_with_string("onContextLoss", [
          @js.Value::cast_from(on_loss),
        ])
        created_sub = Some(sub)
        Some(sub)
      } else {
        None
      }
      self.webgl = Loaded(addon, loss_sub)
      let _ : @js.Value = self.term.apply_with_string("loadAddon", [addon])
      @js.Value::cast_from(0)
    })
  } catch {
    _ => {
      self.webgl = Disabled
      if created_sub is Some(sub) {
        try_call_no_args(sub, "dispose")
      }
      if created_addon is Some(addon) {
        try_call_no_args(addon, "dispose")
      }
    }
  }
}

///|
/// Dispose the underlying xterm instance and settle any still-outstanding write
/// completion callbacks in order so caller flow-control windows cannot stall.
fn MountedTerm::dispose_now(self : MountedTerm) -> Unit {
  guard !self.disposed else { return }
  self.disposed = true
  self.deferred_fit = false
  self.fit_scheduled = false
  self.detach_webgl_listener()
  self.webgl = Disabled
  for entry in self.active_writes {
    entry.done = true
  }
  self.drain_completed_writes()
  try_call_no_args(self.term, "dispose")
}

///|
fn MountedTerm::detach_listeners(self : MountedTerm) -> Unit {
  self.detach_webgl_listener()
  if self.observer is Some(observer) {
    try_call_no_args(observer, "disconnect")
    self.observer = None
  }
  for disposable in self.disposables {
    if js_prop(disposable, "dispose") is Some(_) {
      try_call_no_args(disposable, "dispose")
    }
  }
  self.disposables.clear()
}

///|
/// Decode and submit one base64 chunk to xterm. Intended to be called from
/// effect/command handlers only. Empty chunks and writes targeting a detached
/// or disposed handle settle `on_done` in order without entering xterm's
/// `WriteBuffer`. `on_done` is guaranteed to run at most once. If submission
/// fails on a live terminal, the instance records output corruption so a later
/// `snapshot_text` marks the captured result as truncated.
pub fn Handle::write_base64(
  self : Handle,
  data : String,
  on_done? : () -> Unit,
) -> Unit {
  let mounted = self.mounted
  if mounted.unmounted || mounted.disposed || data.is_empty() {
    if mounted.active_writes.is_empty() {
      if on_done is Some(cb) {
        cb()
      }
    } else {
      mounted.active_writes.push({ done: true, on_done, })
      mounted.drain_completed_writes()
    }
    return
  }
  guard xterm_module() is Some(module_) else {
    mounted.output_corrupted = true
    mounted.active_writes.push({ done: true, on_done, })
    mounted.drain_completed_writes()
    return
  }
  let entry : PendingWrite = { done: false, on_done, }
  mounted.active_writes.push(entry)
  let complete = () => {
    guard !entry.done else { return }
    entry.done = true
    mounted.drain_completed_writes()
  }
  let submitted = try {
    let _ : @js.Value = @js.Error_::wrap(() => {
      module_.apply_with_string("writeBase64", [
        mounted.term,
        @js.Value::cast_from(data),
        @js.Value::cast_from((_ : @js.Value) => complete()),
      ])
    })
    true
  } catch {
    _ => false
  }
  if !submitted {
    mounted.output_corrupted = true
    complete()
  }
}

///|
/// Read plain text from xterm's normal screen buffer (scrollback included),
/// joining soft-wrapped rows, stripping only width-1 wrap-padding cells
/// immediately preceding a width-2 character on the wrapped continuation row
/// (matching xterm's `BufferReflow.ts`), bounding lookahead to avoid
/// circular-buffer wraparound, and capping the tail to `max_chars`.
/// Returns `null` if extraction fails.
// language = javascript
extern "js" fn emulator_text(term : @js.Value, max_chars : Int32) -> @js.Value =
  #|(term, maxChars) => {
  #|  try {
  #|    const buffer = term.buffer.normal;
  #|    const lines = [];
  #|    let current = "";
  #|    for (let row = 0; row < buffer.length; row++) {
  #|      const line = buffer.getLine(row);
  #|      if (!line) continue;
  #|      const nextLine = row + 1 < buffer.length ? buffer.getLine(row + 1) : null;
  #|      const wraps = nextLine?.isWrapped === true;
  #|      let text = line.translateToString(!wraps);
  #|      // A double-width character that does not fit in the last column wraps
  #|      // whole onto row+1 col 0, leaving a width-1 empty padding cell at the
  #|      // end of row. Require nextLine[0].getWidth() === 2 so erased cells
  #|      // (e.g. `\x1b[X`) and fitted wide-char continuations (width 0) stay.
  #|      const lastCell = line.length > 0 ? line.getCell(line.length - 1) : null;
  #|      const nextFirstCell =
  #|        wraps && nextLine.length > 0 ? nextLine.getCell(0) : null;
  #|      if (
  #|        wraps &&
  #|        lastCell?.getChars() === "" &&
  #|        lastCell.getWidth() === 1 &&
  #|        nextFirstCell?.getWidth() === 2
  #|      ) {
  #|        text = text.slice(0, -1);
  #|      }
  #|      current += text;
  #|      if (!wraps) {
  #|        lines.push(current);
  #|        current = "";
  #|      }
  #|    }
  #|    while (lines.length > 0 && lines[lines.length - 1] === "") lines.pop();
  #|    const chars = Array.from(lines.join("\n"));
  #|    const long = chars.length > maxChars;
  #|    // Conservative eviction indicator when the configured scrollback ring is full.
  #|    const scrollback = term.options.scrollback ?? 0;
  #|    const evicted = scrollback > 0 && buffer.length >= scrollback + term.rows;
  #|    return {
  #|      text: (long ? chars.slice(chars.length - maxChars) : chars).join(""),
  #|      truncated: long || evicted,
  #|    };
  #|  } catch (_err) {
  #|    return null;
  #|  }
  #|}

///|
fn read_screen_snapshot(
  term : @js.Value,
  max_chars : Int32,
  corrupted~ : Bool = false,
) -> ScreenSnapshot? {
  let shown = emulator_text(term, max_chars)
  if shown.is_null() || shown.is_undefined() {
    return None
  }
  let text : String = shown.get_with_string("text")
  let truncated : Bool = shown.get_with_string("truncated")
  Some({ text, truncated: truncated || corrupted, })
}

///|
fn MountedTerm::begin_snapshot(
  self : MountedTerm,
  max_chars~ : Int32,
  on_done~ : (ScreenSnapshot?) -> Unit,
) -> Unit {
  guard !self.disposed && !self.unmounted else {
    on_done(None)
    return
  }
  self.pending_snapshots += 1
  let mut settled = false
  let settle = (result : ScreenSnapshot?) => {
    guard !settled else { return }
    settled = true
    if self.pending_snapshots > 0 {
      self.pending_snapshots -= 1
    }
    on_done(result)
    if self.unmounted && self.pending_snapshots == 0 {
      self.dispose_now()
    } else if self.is_idle() && self.deferred_fit {
      self.schedule_deferred_fit()
    }
  }
  let rendered = () => {
    let snapshot = if self.disposed {
      None
    } else {
      read_screen_snapshot(
        self.term,
        max_chars,
        corrupted=self.output_corrupted,
      )
    }
    settle(snapshot)
  }
  let submitted = try {
    let _ : @js.Value = @js.Error_::wrap(() => {
      self.term.apply_with_string("write", [
        @js.Value::cast_from("\u{1b}[0m"),
        @js.Value::cast_from(rendered),
      ])
    })
    true
  } catch {
    _ => false
  }
  if !submitted {
    settle(None)
  }
}

///|
/// Capture the terminal's normal-buffer plain text once all writes already
/// queued before this command have been parsed by xterm.
///
/// Writes a non-empty SGR reset (`\x1b[0m`) as an ordering fence (appropriate
/// for terminal-final snapshots; resets rendition attributes). If the widget
/// unmounts while this snapshot is still pending, disposal of the underlying
/// xterm instance is deferred until this callback settles, and `on_done` is
/// delivered through this command's own scheduler rather than the widget's
/// mount-scoped dispatcher.
pub fn Handle::snapshot_text(
  self : Handle,
  max_chars~ : Int32,
  on_done~ : (ScreenSnapshot?) -> @cmd.Cmd,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    self.mounted.begin_snapshot(max_chars~, on_done=result => {
      scheduler.add(on_done(result))
    })
  })
}

///|
priv suberror XtermInitError {
  XtermInitError(String)
}

///|
/// Attach `@xterm/addon-web-fonts` so xterm reloads and relayouts any web
/// fonts referenced in `options.fontFamily` once they finish downloading.
fn MountedTerm::install_web_fonts(
  self : MountedTerm,
  module_ : @js.Value,
) -> Unit {
  guard !self.unmounted && !self.disposed else { return }
  guard js_prop(module_, "WebFontsAddon") is Some(ctor) else { return }
  let addon : @js.Value = @js.Error_::wrap(() => {
    let instance : @js.Value = ctor.new(no_args())
    let _ : @js.Value = self.term.apply_with_string("loadAddon", [instance])
    instance
  }) catch {
    _ => return
  }
  self.disposables.push(addon)
}

///|
/// Register `@xterm/addon-unicode11` and switch xterm from its legacy Unicode 6
/// width tables to Unicode 11. Best-effort: if the addon or `term.unicode` is
/// unavailable or throws, xterm keeps its built-in Unicode 6 provider.
fn install_unicode11(term : @js.Value, module_ : @js.Value) -> Unit {
  guard js_prop(module_, "Unicode11Addon") is Some(ctor) else { return }
  guard js_prop(term, "unicode") is Some(unicode) else { return }
  ignore(
    try {
      let _ : @js.Value = @js.Error_::wrap(() => {
        let addon : @js.Value = ctor.new(no_args())
        let _ : @js.Value = term.apply_with_string("loadAddon", [addon])
        unicode.set_with_string("activeVersion", "11")
        @js.Value::cast_from(0)
      })
    } catch {
      _ => ()
    },
  )
}

///|
fn create_terminal_and_fit(
  module_ : @js.Value,
) -> (@js.Value, @js.Value) raise XtermInitError {
  let options = @js.Object::new()
  options["allowProposedApi"] = true
  options["cursorBlink"] = true
  options["scrollback"] = DefaultScrollback
  // On macOS, let Option+click/drag bypass TUI mouse reporting to force normal
  // text selection (matching iTerm2/VS Code; Windows/Linux use Shift+drag).
  options["macOptionClickForcesSelection"] = true
  // xterm halves this target for dim cells, so 9 keeps their target at
  // 4.5 while adjusting ANSI and command-supplied colors in both themes.
  options["minimumContrastRatio"] = 9.0
  let options_val = options.to_value()
  terminal_style().apply_to(options_val)
  let term : @js.Value = @js.Error_::wrap(() => {
    let ctor : @js.Value = module_.get_with_string("Terminal")
    ctor.new([options_val])
  }) catch {
    err => raise XtermInitError("failed to initialize xterm: \{err}")
  }
  let fit : @js.Value = @js.Error_::wrap(() => {
    let fit_ctor : @js.Value = module_.get_with_string("FitAddon")
    let fit_addon : @js.Value = fit_ctor.new(no_args())
    let _ : @js.Value = term.apply_with_string("loadAddon", [fit_addon])
    fit_addon
  }) catch {
    err => {
      try_call_no_args(term, "dispose")
      raise XtermInitError("failed to initialize xterm fit addon: \{err}")
    }
  }
  install_unicode11(term, module_)
  (term, fit)
}

///|
/// Whether an OSC 52 payload (`<selection>;<data>[;...]`) is a clipboard read
/// query (`?`). Matches `@xterm/addon-clipboard`'s `data.split(';')[1] === '?'`
/// parsing so read queries are dropped before reaching the addon, preventing
/// system clipboard reads and unsolicited PTY replies.
fn is_osc52_read_query(data : String) -> Bool {
  data.split(";").collect() is [_, "?", ..]
}

///|
/// Whether this mounted terminal may write an OSC 52 payload to the browser's
/// system clipboard.
///
/// Browsers expose only a single system clipboard (`navigator.clipboard`),
/// whereas X11/TUI programs (e.g. Vim, tmux) also emit OSC 52 for the primary
/// selection (`"p"`) or cut buffers (`"0"`..`"7"`). Requiring an active visible
/// terminal and restricting writes to `"c"` (including combined targets like
/// `"pc"` / `"cp"`) or the empty-selection shorthand (`""`, i.e. `OSC 52;;<b64>`)
/// prevents hidden tabs or non-clipboard selections from silently overwriting
/// the user's system clipboard.
fn MountedTerm::can_write_osc52_clipboard(
  self : MountedTerm,
  selection : String,
  text : String,
  max_chars~ : Int32 = MaxOsc52ClipboardChars,
) -> Bool {
  self.visible &&
  !self.unmounted &&
  !self.disposed &&
  (selection.is_empty() || selection.contains("c")) &&
  text.length() <= max_chars
}

///|
/// Best-effort write to `navigator.clipboard.writeText`, swallowing synchronous
/// throws and rejected Promises so permission denials never stall xterm's parser.
// language = javascript
extern "js" fn write_browser_clipboard_text(text : String) -> Unit =
  #|(text) => {
  #|  const clipboard = globalThis.navigator?.clipboard;
  #|  if (!clipboard || typeof clipboard.writeText !== "function") return;
  #|  try {
  #|    const result = clipboard.writeText(text);
  #|    if (result && typeof result.catch === "function") {
  #|      result.catch(() => {});
  #|    }
  #|  } catch (_err) {
  #|    // Ignore browser clipboard permission denials.
  #|  }
  #|}

///|
/// Instantiate `new ClipboardAddon(undefined, provider)` with a write-only
/// `IClipboardProvider` so the addon keeps its built-in UTF-8 Base64 decoder
/// while never reading `navigator.clipboard.readText()`.
// language = javascript
extern "js" fn new_write_only_clipboard_addon(
  ctor : @js.Value,
  on_write : (String, String) -> Unit,
) -> @js.Value =
  #|(Ctor, onWrite) => new Ctor(undefined, {
  #|  readText(_selection) {
  #|    return "";
  #|  },
  #|  writeText(selection, text) {
  #|    if (typeof text !== "string") return;
  #|    onWrite(String(selection || ""), text);
  #|  },
  #|})

///|
/// Register a high-priority OSC 52 guard after `ClipboardAddon` loads so read
/// queries (`?`) are dropped silently without reading the clipboard or sending
/// an unsolicited reply back to the PTY.
// language = javascript
extern "js" fn register_osc52_read_guard(
  term : @js.Value,
  is_read_query : (String) -> Bool,
) -> @js.Value =
  #|(term, isReadQuery) => {
  #|  if (typeof term?.parser?.registerOscHandler !== "function") return undefined;
  #|  return term.parser.registerOscHandler(52, (data) => isReadQuery(String(data)));
  #|}

///|
/// Attach write-only OSC 52 clipboard support via `@xterm/addon-clipboard`
/// alongside an OSC 52 read-query guard. Best-effort: absent or failing addons
/// leave the terminal working without OSC 52.
fn MountedTerm::install_clipboard(
  self : MountedTerm,
  module_ : @js.Value,
) -> Unit {
  guard !self.unmounted && !self.disposed else { return }
  guard js_prop(module_, "ClipboardAddon") is Some(ctor) else { return }
  let on_write = (selection : String, text : String) => {
    if self.can_write_osc52_clipboard(selection, text) {
      write_browser_clipboard_text(text)
    }
  }
  let addon : @js.Value = @js.Error_::wrap(() => {
    let instance = new_write_only_clipboard_addon(ctor, on_write)
    let _ : @js.Value = self.term.apply_with_string("loadAddon", [instance])
    instance
  }) catch {
    _ => return
  }
  self.disposables.push(addon)
  let guard_sub = register_osc52_read_guard(self.term, is_osc52_read_query)
  if !guard_sub.is_undefined() && !guard_sub.is_null() {
    self.disposables.push(guard_sub)
  }
}

///|
fn MountedTerm::install_listeners(
  self : MountedTerm,
  dispatch : (@cmd.Cmd) -> Unit,
  on_data : (String, (@cmd.Cmd) -> Unit) -> Unit,
  on_binary : (String, (@cmd.Cmd) -> Unit) -> Unit,
  on_resize : (Size) -> @cmd.Cmd,
) -> Unit {
  let on_data_cb = (data : @js.Value) => {
    guard !self.unmounted else { return }
    let text : String = data.cast()
    on_data(text, dispatch)
  }
  self.disposables.push(
    self.term.apply_with_string("onData", [@js.Value::cast_from(on_data_cb)]),
  )
  let on_binary_cb = (data : @js.Value) => {
    guard !self.unmounted else { return }
    let binary : String = data.cast()
    on_binary(@terminal_input.encode_binary(binary), dispatch)
  }
  self.disposables.push(
    self.term.apply_with_string("onBinary", [@js.Value::cast_from(on_binary_cb)]),
  )
  let on_resize_cb = (size : @js.Value) => {
    guard !self.unmounted else { return }
    let cols : Int32 = size.get_with_string("cols")
    let rows : Int32 = size.get_with_string("rows")
    dispatch(on_resize({ cols, rows, }))
  }
  self.disposables.push(
    self.term.apply_with_string("onResize", [@js.Value::cast_from(on_resize_cb)]),
  )
  // Refit when xterm reports new cell/canvas dimensions (e.g. a background tab
  // acquiring metrics on reveal, or `WebFontsAddon` completing a font relayout).
  // Coalesce onto a microtask so `WebFontsAddon`'s synchronous fallback -> final
  // `fontFamily` toggle fits once against the loaded font metrics.
  if js_prop(self.term, "onDimensionsChange") is Some(_) {
    let on_dims_cb = (_dims : @js.Value) => {
      guard !self.unmounted && !self.disposed else { return }
      self.deferred_fit = true
      self.schedule_deferred_fit()
    }
    self.disposables.push(
      self.term.apply_with_string("onDimensionsChange", [
        @js.Value::cast_from(on_dims_cb),
      ]),
    )
  }
}

///|
fn MountedTerm::install_link_handlers(
  self : MountedTerm,
  module_ : @js.Value,
  dispatch : (@cmd.Cmd) -> Unit,
  link_cb : (String) -> @cmd.Cmd,
  is_apple~ : Bool,
) -> Unit {
  let on_activate = (event : @js.Value, url : @js.Value) => {
    guard !self.unmounted else { return }
    guard should_activate_link(self.term, event, is_apple~) else { return }
    let url : String = url.cast()
    guard is_supported_link_url(url) else { return }
    dispatch(link_cb(url))
  }
  // Configure xterm's OSC 8 link handler alongside `WebLinksAddon`, leaving
  // `allowNonHttpProtocols` unset so xterm core restricts OSC 8 to `http:` /
  // `https:` while `is_supported_link_url` enforces the same boundary.
  let link_handler = @js.Object::new()
  link_handler["activate"] = (
    event : @js.Value,
    url : @js.Value,
    _range : @js.Value,
  ) => on_activate(event, url)
  let options : @js.Value = self.term.get_with_string("options")
  options.set_with_string("linkHandler", link_handler.to_value())
  if js_prop(module_, "WebLinksAddon") is Some(web_links_ctor) {
    let web_links : @js.Value = web_links_ctor.new([
      @js.Value::cast_from(on_activate),
    ])
    let _ : @js.Value = self.term.apply_with_string("loadAddon", [web_links])
    self.disposables.push(web_links)
  }
}

///|
fn MountedTerm::install_resize_observer(self : MountedTerm) -> Unit {
  self.observer = match js_prop(@js.globalThis, "ResizeObserver") {
    Some(ctor) => {
      let on_obs = (_entries : @js.Value) => ignore(self.request_fit())
      let obs : @js.Value = ctor.new([@js.Value::cast_from(on_obs)])
      let _ : @js.Value = obs.apply_with_string("observe", [
        @js.Value::cast_from(self.element),
      ])
      Some(obs)
    }
    None => None
  }
}

///|
fn mount_xterm_into(
  module_ : @js.Value,
  el : @dom.Element,
  initial : Props,
  focus_tracker : FocusTracker,
  is_apple~ : Bool = false,
  on_attach : (Handle) -> Unit,
  on_ready : (Size) -> @cmd.Cmd,
  on_load_error : (String) -> @cmd.Cmd,
  on_data : (String, (@cmd.Cmd) -> Unit) -> Unit,
  on_binary : (String, (@cmd.Cmd) -> Unit) -> Unit,
  on_resize : (Size) -> @cmd.Cmd,
  on_link : ((String) -> @cmd.Cmd)?,
  dispatch : (@cmd.Cmd) -> Unit,
) -> WidgetState {
  let (term, fit) = create_terminal_and_fit(module_) catch {
    XtermInitError(message) => {
      dispatch(on_load_error(message))
      return Failed
    }
  }
  let mounted : MountedTerm = {
    term,
    fit,
    element: el,
    observer: None,
    webgl: NotLoaded,
    disposables: [],
    focus_tracker,
    visible: initial.visible,
    unmounted: false,
    disposed: false,
    output_corrupted: false,
    pending_snapshots: 0,
    active_writes: [],
    deferred_fit: false,
    fit_scheduled: false,
  }
  try {
    let _ : @js.Value = @js.Error_::wrap(() => {
      if on_link is Some(link_cb) {
        mounted.install_link_handlers(module_, dispatch, link_cb, is_apple~)
      }
      let _ : @js.Value = term.apply_with_string("open", [
        @js.Value::cast_from(el),
      ])
      mounted.install_web_fonts(module_)
      mounted.install_clipboard(module_)
      // Perform the initial fit before registering `onResize` so an
      // initial mount fit cannot emit a `ViewportResized` ahead of
      // `on_ready`.
      if initial.visible {
        mounted.ensure_webgl()
        ignore(mounted.request_fit())
      }
      mounted.install_listeners(dispatch, on_data, on_binary, on_resize)
      mounted.install_resize_observer()
      @js.Value::cast_from(0)
    })
    let cols : Int32 = term.get_with_string("cols")
    let rows : Int32 = term.get_with_string("rows")
    { cols, rows, }
  } catch {
    err => {
      mounted.unmounted = true
      mounted.detach_listeners()
      mounted.dispose_now()
      dispatch(on_load_error("failed to mount xterm: \{err}"))
      Failed
    }
  } noraise {
    size => {
      if initial.visible && initial.focus_seq is Some(seq) {
        mounted.apply_focus(seq)
      }
      let handle : Handle = { mounted, }
      on_attach(handle)
      dispatch(on_ready(size))
      Active(handle)
    }
  }
}

///|
fn mount_widget_slot(
  loader : @base_browser.LazyModule[@js.Value],
  el : @dom.Element,
  initial : Props,
  focus_tracker : FocusTracker,
  is_apple~ : Bool = false,
  on_attach : (Handle) -> Unit,
  on_ready : (Size) -> @cmd.Cmd,
  on_load_error : (String) -> @cmd.Cmd,
  on_data : (String, (@cmd.Cmd) -> Unit) -> Unit,
  on_binary : (String, (@cmd.Cmd) -> Unit) -> Unit,
  on_resize : (Size) -> @cmd.Cmd,
  on_link : ((String) -> @cmd.Cmd)?,
  dispatch : (@cmd.Cmd) -> Unit,
) -> WidgetSlot {
  if loader.try_get() is Some(module_) {
    let state = mount_xterm_into(
      module_,
      el,
      initial,
      focus_tracker,
      is_apple~,
      on_attach,
      on_ready,
      on_load_error,
      on_data,
      on_binary,
      on_resize,
      on_link,
      dispatch,
    )
    return { state, props: initial, unmounted: false, focus_baseline: None, }
  }
  let slot : WidgetSlot = {
    state: Loading,
    props: initial,
    unmounted: false,
    focus_baseline: current_active_element(),
  }
  @js.Promise::from_async(() => {
    let loaded : Result[@js.Value, Error] = Ok(loader.get()) catch {
      err => Err(err)
    }
    guard !slot.unmounted else { return }
    match loaded {
      Err(err) => {
        slot.state = Failed
        dispatch(on_load_error("failed to load xterm: \{err}"))
      }
      Ok(module_) => {
        if !should_restore_focus(slot.focus_baseline) &&
          slot.props.focus_seq is Some(seq) {
          focus_tracker.consumed_seq = Some(seq)
        }
        slot.state = mount_xterm_into(
          module_,
          el,
          slot.props,
          focus_tracker,
          is_apple~,
          on_attach,
          on_ready,
          on_load_error,
          on_data,
          on_binary,
          on_resize,
          on_link,
          dispatch,
        )
      }
    }
  })
  |> ignore
  slot
}

///|
fn update_widget_slot(slot : WidgetSlot, next : Props) -> Unit {
  let prev = slot.props
  slot.props = next
  match slot.state {
    Loading =>
      if next.focus_seq != prev.focus_seq {
        slot.focus_baseline = current_active_element()
      }
    Failed => ()
    Active(handle) => {
      let mounted = handle.mounted
      guard !mounted.unmounted && !mounted.disposed else { return }
      mounted.visible = next.visible
      let mut refit = false
      if next.dark_mode != prev.dark_mode || next.font_scale != prev.font_scale {
        let font_changed = next.font_scale != prev.font_scale
        let options : @js.Value = mounted.term.get_with_string("options")
        terminal_style().apply_to(options, include_font=font_changed)
        if font_changed {
          refit = true
        }
      }
      if !prev.visible && next.visible {
        mounted.ensure_webgl()
        refit = true
      }
      if refit && next.visible {
        ignore(mounted.request_fit())
      }
      if next.visible && next.focus_seq is Some(seq) {
        mounted.apply_focus(seq)
      }
    }
  }
}

///|
fn unmount_widget_slot(slot : WidgetSlot, on_detach : (Handle) -> Unit) -> Unit {
  slot.unmounted = true
  guard slot.state is Active(handle) else { return }
  let mounted = handle.mounted
  mounted.unmounted = true
  mounted.detach_listeners()
  on_detach(handle)
  if mounted.pending_snapshots == 0 {
    mounted.dispose_now()
  }
}

///|
/// Mount one xterm.js emulator inside a declarative Rabbita component tree.
///
/// Lifecycle contract (inherited from `@widget.widget`):
/// - Construct inside a reactive component scope (`assoc_by`, `switch_by`, or
///   root component) matching the emulator's lifetime.
/// - Place the returned `Html` inside a keyed `Map[String, @html.Html]` or
///   stable sibling slot so Rabbita never silently recreates the host `div`.
pub fn view(
  props~ : @rabbita.Val[Props],
  class? : @rabbita.Val[String],
  id? : @rabbita.Val[String],
  is_apple~ : Bool = false,
  on_attach~ : (Handle) -> Unit,
  on_detach~ : (Handle) -> Unit,
  on_ready~ : (Size) -> @cmd.Cmd,
  on_load_error~ : (String) -> @cmd.Cmd,
  on_data~ : (String, (@cmd.Cmd) -> Unit) -> Unit,
  on_binary~ : (String, (@cmd.Cmd) -> Unit) -> Unit,
  on_resize~ : (Size) -> @cmd.Cmd,
  on_link? : (String) -> @cmd.Cmd,
) -> @rabbita.Val[@html.Html] {
  let host_class = class.unwrap_or(@rabbita.Val::constant("terminal-instance"))
  let focus_tracker : FocusTracker = { consumed_seq: None, }
  @widget.widget(
    props~,
    id?,
    class=host_class,
    attrs=p => {
      @html.Attrs::build().style(
        "display",
        if p.visible {
          "block"
        } else {
          "none"
        },
      )
    },
    on_mount=(el, initial, dispatch) => {
      mount_widget_slot(
        xterm_loader,
        el,
        initial,
        focus_tracker,
        is_apple~,
        on_attach,
        on_ready,
        on_load_error,
        on_data,
        on_binary,
        on_resize,
        on_link,
        dispatch,
      )
    },
    on_update=(slot, next) => update_widget_slot(slot, next),
    on_unmount=slot => unmount_widget_slot(slot, on_detach),
  )
}
