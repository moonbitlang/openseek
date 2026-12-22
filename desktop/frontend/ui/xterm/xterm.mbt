// Declarative Rabbita widget wrapping the packaged xterm.js emulator
// (`globalThis.__openseek_xterm`) via `@widget.widget`.
//
// Owns DOM mounting, ResizeObserver fitting, CSSOM typography/theme sync,
// binary input encoding, graceful unmount draining for final screen snapshots,
// and microtask-deferred fitting outside xterm's write callback stack.

///|
const DefaultScrollback : Int32 = 10000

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
/// document's registered CSSOM tokens (`--font-size-sm`, `--font-family-mono`,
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
  mut settled : Bool
  on_done : (() -> Unit)?
}

///|
priv struct MountedTerm {
  term : @js.Value
  fit : @js.Value
  element : @dom.Element
  mut observer : @js.Value?
  disposables : Array[@js.Value]
  focus_tracker : FocusTracker
  mut prev_props : Props
  mut unmounted : Bool
  mut disposed : Bool
  mut output_corrupted : Bool
  mut pending_snapshots : Int32
  mut pending_writes : Int32
  active_writes : Array[PendingWrite]
  mut deferred_fit : Bool
  mut fit_scheduled : Bool
  mut needs_initial_fit : Bool
}

///|
/// Imperative handle to a mounted xterm instance. Published synchronously via
/// `on_attach` before `on_ready` and revoked via `on_detach` on unmount.
struct Handle {
  mounted : MountedTerm
}

///|
priv enum WidgetState {
  Failed
  Active(Handle)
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
fn no_args() -> FixedArray[@js.Value] {
  []
}

///|
fn xterm_module() -> @js.Value? {
  js_prop(@js.globalThis, "__openseek_xterm")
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
fn terminal_style() -> @js.Value {
  let resolved : TerminalStyle = match @dom.document().get_document_element() {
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
      let font_family = style
        .get_property_value("--font-family-mono")
        .trim()
        .to_owned()
      let background = style
        .get_property_value("--color-bg-surface")
        .trim()
        .to_owned()
      let foreground = style
        .get_property_value("--color-text-primary")
        .trim()
        .to_owned()
      let selection = style
        .get_property_value("--color-text-selection")
        .trim()
        .to_owned()
      { font_family, font_size, background, foreground, selection, }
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
  let theme = @js.Object::new()
  theme["background"] = resolved.background
  theme["foreground"] = resolved.foreground
  theme["cursor"] = resolved.foreground
  // xterm's default selection is translucent white, which disappears against
  // light-theme surfaces. Use the app's text-selection token so normal text,
  // the editor, and the terminal stay visually consistent.
  theme["selectionBackground"] = resolved.selection
  theme["selectionInactiveBackground"] = resolved.selection
  let result = @js.Object::new()
  result["fontFamily"] = resolved.font_family
  result["fontSize"] = resolved.font_size
  result["theme"] = theme.to_value()
  result.to_value()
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
/// Fit the terminal to its host element when measurable and idle. If writes or
/// snapshots are in flight, defer the fit until xterm finishes parsing so
/// `WriteBuffer.flushSync()` cannot replay partially processed chunks.
/// Returns `true` only when a fit with valid cell metrics actually executed.
fn MountedTerm::request_fit(self : MountedTerm) -> Bool {
  guard !self.unmounted && !self.disposed else { return false }
  guard has_area(@js.Value::cast_from(self.element)) else { return false }
  if self.pending_writes > 0 || self.pending_snapshots > 0 {
    self.deferred_fit = true
    return false
  }
  guard can_propose_dimensions(self.fit) else { return false }
  self.deferred_fit = false
  self.needs_initial_fit = false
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
    self.pending_writes == 0 &&
    self.pending_snapshots == 0 else {
    return
  }
  self.fit_scheduled = true
  schedule_microtask(() => {
    self.fit_scheduled = false
    guard !self.unmounted &&
      !self.disposed &&
      self.deferred_fit &&
      self.pending_writes == 0 &&
      self.pending_snapshots == 0 else {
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
    if self.pending_writes > 0 {
      self.pending_writes -= 1
    }
    if !head.settled {
      head.settled = true
      if head.on_done is Some(cb) {
        cb()
      }
    }
  }
  if self.pending_writes == 0 && self.deferred_fit {
    self.schedule_deferred_fit()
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
  for entry in self.active_writes {
    entry.done = true
  }
  self.drain_completed_writes()
  ignore(
    try {
      let _ : @js.Value = @js.Error_::wrap(() => {
        self.term.apply_with_string("dispose", no_args())
      })
    } catch {
      _ => ()
    },
  )
}

///|
fn MountedTerm::detach_listeners(self : MountedTerm) -> Unit {
  if self.observer is Some(observer) {
    ignore(
      try {
        let _ : @js.Value = @js.Error_::wrap(() => {
          observer.apply_with_string("disconnect", no_args())
        })
      } catch {
        _ => ()
      },
    )
    self.observer = None
  }
  for disposable in self.disposables {
    if js_prop(disposable, "dispose") is Some(_) {
      ignore(
        try {
          let _ : @js.Value = @js.Error_::wrap(() => {
            disposable.apply_with_string("dispose", no_args())
          })
        } catch {
          _ => ()
        },
      )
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
      mounted.pending_writes += 1
      mounted.active_writes.push({ done: true, settled: false, on_done, })
      mounted.drain_completed_writes()
    }
    return
  }
  guard xterm_module() is Some(module_) else {
    mounted.output_corrupted = true
    mounted.pending_writes += 1
    mounted.active_writes.push({ done: true, settled: false, on_done, })
    mounted.drain_completed_writes()
    return
  }
  let entry : PendingWrite = { done: false, settled: false, on_done, }
  mounted.pending_writes += 1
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
    } else if self.pending_writes == 0 &&
      self.pending_snapshots == 0 &&
      self.deferred_fit {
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
      guard xterm_module() is Some(module_) else {
        dispatch(on_load_error("xterm bundle is unavailable"))
        return Failed
      }
      let style = terminal_style()
      let options = @js.Object::new()
      options["cursorBlink"] = true
      options["fontSize"] = (style.get_with_string("fontSize") : @js.Value)
      options["fontFamily"] = (style.get_with_string("fontFamily") : @js.Value)
      options["scrollback"] = DefaultScrollback
      options["theme"] = (style.get_with_string("theme") : @js.Value)
      // xterm halves this target for dim cells, so 9 keeps their target at
      // 4.5 while adjusting ANSI and command-supplied colors in both themes.
      options["minimumContrastRatio"] = 9.0
      let term : @js.Value = @js.Error_::wrap(() => {
        let ctor : @js.Value = module_.get_with_string("Terminal")
        ctor.new([options.to_value()])
      }) catch {
        err => {
          dispatch(on_load_error("failed to initialize xterm: \{err}"))
          return Failed
        }
      }
      let fit : @js.Value = @js.Error_::wrap(() => {
        let fit_ctor : @js.Value = module_.get_with_string("FitAddon")
        let fit_addon : @js.Value = fit_ctor.new(no_args())
        let _ : @js.Value = term.apply_with_string("loadAddon", [fit_addon])
        fit_addon
      }) catch {
        err => {
          ignore(
            try {
              let _ : @js.Value = @js.Error_::wrap(() => {
                term.apply_with_string("dispose", no_args())
              })
            } catch {
              _ => ()
            },
          )
          dispatch(
            on_load_error("failed to initialize xterm fit addon: \{err}"),
          )
          return Failed
        }
      }
      let disposables : Array[@js.Value] = []
      let mounted : MountedTerm = {
        term,
        fit,
        element: el,
        observer: None,
        disposables,
        focus_tracker,
        prev_props: initial,
        unmounted: false,
        disposed: false,
        output_corrupted: false,
        pending_snapshots: 0,
        pending_writes: 0,
        active_writes: [],
        deferred_fit: false,
        fit_scheduled: false,
        needs_initial_fit: true,
      }
      let setup_result : Result[Size, String] = try {
        let _ : @js.Value = @js.Error_::wrap(() => {
          if on_link is Some(link_cb) {
            let on_activate = (_event : @js.Value, url : @js.Value) => {
              guard !mounted.unmounted else { return }
              let url : String = url.cast()
              dispatch(link_cb(url))
            }
            let web_links_ctor : @js.Value = module_.get_with_string(
              "WebLinksAddon",
            )
            let web_links : @js.Value = web_links_ctor.new([
              @js.Value::cast_from(on_activate),
            ])
            let _ : @js.Value = term.apply_with_string("loadAddon", [web_links])
            disposables.push(web_links)
          }
          let _ : @js.Value = term.apply_with_string("open", [
            @js.Value::cast_from(el),
          ])
          // Perform the initial fit before registering `onResize` so an
          // initial mount fit cannot emit a `ViewportResized` ahead of
          // `on_ready`. Only clear `needs_initial_fit` once cell metrics are
          // actually measurable.
          if initial.visible &&
            has_area(@js.Value::cast_from(el)) &&
            can_propose_dimensions(fit) {
            mounted.needs_initial_fit = false
            let _ : @js.Value = fit.apply_with_string("fit", no_args())
          }
          let on_data_cb = (data : @js.Value) => {
            guard !mounted.unmounted else { return }
            let text : String = data.cast()
            on_data(text, dispatch)
          }
          disposables.push(
            term.apply_with_string("onData", [@js.Value::cast_from(on_data_cb)]),
          )
          let on_binary_cb = (data : @js.Value) => {
            guard !mounted.unmounted else { return }
            let binary : String = data.cast()
            on_binary(@terminal_input.encode_binary(binary), dispatch)
          }
          disposables.push(
            term.apply_with_string("onBinary", [
              @js.Value::cast_from(on_binary_cb),
            ]),
          )
          let on_resize_cb = (size : @js.Value) => {
            guard !mounted.unmounted else { return }
            let cols : Int32 = size.get_with_string("cols")
            let rows : Int32 = size.get_with_string("rows")
            dispatch(on_resize({ cols, rows, }))
          }
          disposables.push(
            term.apply_with_string("onResize", [
              @js.Value::cast_from(on_resize_cb),
            ]),
          )
          // Background tabs opened while hidden may acquire valid cell metrics
          // only when revealed; retry the initial fit when xterm reports new
          // dimensions until `proposeDimensions()` succeeds.
          if js_prop(term, "onDimensionsChange") is Some(_) {
            let on_dims_cb = (_dims : @js.Value) => {
              guard !mounted.unmounted && mounted.needs_initial_fit else {
                return
              }
              ignore(mounted.request_fit())
            }
            disposables.push(
              term.apply_with_string("onDimensionsChange", [
                @js.Value::cast_from(on_dims_cb),
              ]),
            )
          }
          mounted.observer = match js_prop(@js.globalThis, "ResizeObserver") {
            Some(ctor) => {
              let on_obs = (_entries : @js.Value) => {
                ignore(mounted.request_fit())
              }
              let obs : @js.Value = ctor.new([@js.Value::cast_from(on_obs)])
              let _ : @js.Value = obs.apply_with_string("observe", [
                @js.Value::cast_from(el),
              ])
              Some(obs)
            }
            None => None
          }
          @js.Value::cast_from(0)
        })
        let cols : Int32 = term.get_with_string("cols")
        let rows : Int32 = term.get_with_string("rows")
        Ok({ cols, rows, })
      } catch {
        err => Err("failed to mount xterm: \{err}")
      }
      match setup_result {
        Err(message) => {
          mounted.unmounted = true
          mounted.detach_listeners()
          mounted.dispose_now()
          dispatch(on_load_error(message))
          Failed
        }
        Ok(size) => {
          if initial.visible && initial.focus_seq is Some(seq) {
            mounted.apply_focus(seq)
          }
          let handle : Handle = { mounted, }
          on_attach(handle)
          dispatch(on_ready(size))
          Active(handle)
        }
      }
    },
    on_update=(st, next) => {
      guard st is Active(handle) else { return }
      let mounted = handle.mounted
      let prev = mounted.prev_props
      mounted.prev_props = next
      guard !mounted.unmounted && !mounted.disposed else { return }
      let mut refit = false
      if next.dark_mode != prev.dark_mode || next.font_scale != prev.font_scale {
        let style = terminal_style()
        let options : @js.Value = mounted.term.get_with_string("options")
        let theme : @js.Value = style.get_with_string("theme")
        options.set_with_string("theme", theme)
        if next.font_scale != prev.font_scale {
          let font_family : @js.Value = style.get_with_string("fontFamily")
          let font_size : @js.Value = style.get_with_string("fontSize")
          options.set_with_string("fontFamily", font_family)
          options.set_with_string("fontSize", font_size)
          refit = true
        }
      }
      if !prev.visible && next.visible {
        refit = true
      }
      if refit && next.visible {
        ignore(mounted.request_fit())
      }
      if next.visible && next.focus_seq is Some(seq) {
        mounted.apply_focus(seq)
      }
    },
    on_unmount=st => {
      guard st is Active(handle) else { return }
      let mounted = handle.mounted
      mounted.unmounted = true
      mounted.detach_listeners()
      on_detach(handle)
      if mounted.pending_snapshots == 0 {
        mounted.dispose_now()
      }
    },
  )
}
