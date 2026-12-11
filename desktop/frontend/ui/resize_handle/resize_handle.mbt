///|
const ResizingAttr = "data-resizing"

///|
#derive(Eq, Debug)
pub(all) enum Axis {
  Col
  Row
}

///|
fn Axis::attr_value(self : Axis) -> String {
  match self {
    Col => "col"
    Row => "row"
  }
}

///|
fn Axis::aria_orientation(self : Axis) -> String {
  match self {
    Col => "vertical"
    Row => "horizontal"
  }
}

///|
fn Axis::key_delta(self : Axis, key : String, step : Int32) -> Int32? {
  match (self, key) {
    (Col, "ArrowLeft") | (Row, "ArrowUp") => Some(-step)
    (Col, "ArrowRight") | (Row, "ArrowDown") => Some(step)
    _ => None
  }
}

///|
/// Clamp a dragged edge-to-cursor distance into `[floor, max]`.
/// When the viewport is too small to satisfy both bounds (`max < floor`),
/// `floor` wins so the pane keeps its minimum size instead of collapsing.
pub fn clamp_size(raw : Double, floor~ : Double, max~ : Double) -> Double {
  let ceiling = if max > floor { max } else { floor }
  raw.clamp(min=floor, max=ceiling)
}

///|
/// Clamp a dragged distance into whole pixels, truncating toward zero.
pub fn clamp_px(raw : Double, floor~ : Double, max~ : Double) -> Int32 {
  clamp_size(raw, floor~, max~).to_int()
}

///|
/// Write one CSS custom property on `document.documentElement` via CSSOM,
/// preserving custom properties owned by other panels.
pub fn set_root_property(name : String, value : String) -> Unit {
  guard @dom.document().get_document_element() is Some(root) &&
    root.to_html_element() is Some(html) else {
    return
  }
  html.get_style().set_property(name, value)
}

///|
/// Read the document root's computed `font-size` in pixels, falling back to
/// `fallback` when unavailable.
pub fn root_font_size(fallback~ : Double = 15.0) -> Double {
  guard @dom.document().get_document_element() is Some(root) else {
    return fallback
  }
  let raw = @dom.window()
    .get_computed_style(root)
    .get_property_value("font-size")
    .trim()
    .to_owned()
  match raw.strip_suffix("px") {
    Some(value) => @string.parse_double(value) catch { _ => fallback }
    None => fallback
  }
}

///|
#derive(Eq)
priv struct HandleProps {
  axis : Axis
  label : String?
}

///|
priv struct DragSession {
  handle : @dom.Element
  mut axis : Axis
  mut dragging : Bool
  mut frame_id : Double?
  on_drag : (@dom.MouseEvent, Axis) -> Unit
  on_frame : (() -> Unit)?
  on_end : (() -> Unit)?
  mut mousedown : ((@dom.Event) -> Unit)?
  mut mousemove : ((@dom.Event) -> Unit)?
  mut mouseup : ((@dom.Event) -> Unit)?
}

///|
fn DragSession::start(self : DragSession, event : @dom.Event) -> Unit {
  guard event.to_mouse_event() is Some(mouse) && mouse.get_button() == 0 else {
    return
  }
  event.prevent_default()
  if self.dragging {
    return
  }
  self.dragging = true
  self.handle.set_attribute(ResizingAttr, "")
  let doc = @dom.document()
  if doc.get_document_element() is Some(root) {
    root.set_attribute(ResizingAttr, self.axis.attr_value())
  }
  if self.mousemove is Some(move_fn) {
    doc.add_event_listener_with_options("mousemove", move_fn, capture=true)
  }
  if self.mouseup is Some(up_fn) {
    doc.add_event_listener_with_options("mouseup", up_fn, capture=true)
  }
}

///|
fn DragSession::schedule_frame(self : DragSession) -> Unit {
  guard self.frame_id is None && self.on_frame is Some(on_frame) else { return }
  self.frame_id = Some(
    @dom.window().request_animation_frame(_ => {
      self.frame_id = None
      on_frame()
    }),
  )
}

///|
fn DragSession::cancel_frame(self : DragSession) -> Unit {
  if self.frame_id is Some(id) {
    self.frame_id = None
    @dom.window().cancel_animation_frame(id)
  }
}

///|
fn DragSession::end(self : DragSession, notify~ : Bool) -> Unit {
  self.cancel_frame()
  guard self.dragging else { return }
  self.dragging = false
  let doc = @dom.document()
  if self.mousemove is Some(move_fn) {
    doc.remove_event_listener_with_options("mousemove", move_fn, capture=true)
  }
  if self.mouseup is Some(up_fn) {
    doc.remove_event_listener_with_options("mouseup", up_fn, capture=true)
  }
  self.handle.remove_attribute(ResizingAttr)
  if doc.get_document_element() is Some(root) {
    root.remove_attribute(ResizingAttr)
  }
  if notify && self.on_end is Some(on_end) {
    on_end()
  }
}

///|
/// Declarative drag-to-resize grab strip backed by `@widget.widget`.
///
/// Installs a capture-phase `mousedown` listener on its own host element on
/// mount, attaches document-level `mousemove` / `mouseup` capture listeners
/// only while an active drag is in progress, optionally coalesces `on_frame`
/// to at most once per animation frame (cancelled on drag end or unmount),
/// toggles `data-resizing` on both the handle and `document.documentElement`,
/// and removes all listeners and drag attributes on unmount.
///
/// Lifecycle contract (inherited from `@widget.widget`):
/// - Construct inside a component scope (`switch_by`, `assoc_by`, or root
///   component) matching its DOM lifetime; do not hide/show its rendered `Html`
///   with a plain `if`.
/// - Keep it at a stable sibling index or keyed `Map[String, @html.Html]` slot.
pub fn resize_handle(
  axis~ : @rabbita.Val[Axis],
  class~ : @rabbita.Val[String],
  id? : @rabbita.Val[String],
  label? : @rabbita.Val[String],
  key_step~ : Int32 = 24,
  on_key_step? : (Int32) -> Unit,
  on_drag~ : (@dom.MouseEvent, Axis) -> Unit,
  on_frame? : () -> Unit,
  on_end? : () -> Unit,
) -> @rabbita.Val[@html.Html] {
  let props : @rabbita.Val[HandleProps] = match label {
    Some(label_val) =>
      axis.map2(label_val, (axis, text) => { axis, label: Some(text), })
    None => axis.map(axis => { axis, label: None, })
  }
  let attrs : ((HandleProps) -> @html.Attrs)? = if label is Some(_) ||
    on_key_step is Some(_) {
    Some(p => {
      let a = @html.Attrs::build()
        .role("separator")
        .aria_orientation(p.axis.aria_orientation())
      if p.label is Some(text) {
        ignore(a.title(text).aria_label(text))
      }
      if on_key_step is Some(step_fn) {
        ignore(
          a
          .tabindex(0)
          .on_keydown(event => {
            if p.axis.key_delta(event.key(), key_step) is Some(delta) {
              event.prevent_default()
              step_fn(delta)
            }
            @cmd.none
          }),
        )
      }
      a
    })
  } else {
    None
  }
  @widget.widget(
    props~,
    id?,
    class~,
    attrs?,
    on_mount=(el, initial, _dispatch) => {
      let session : DragSession = {
        handle: el,
        axis: initial.axis,
        dragging: false,
        frame_id: None,
        on_drag,
        on_frame,
        on_end,
        mousedown: None,
        mousemove: None,
        mouseup: None,
      }
      let mousedown : (@dom.Event) -> Unit = event => session.start(event)
      let mousemove : (@dom.Event) -> Unit = event => {
        guard session.dragging && event.to_mouse_event() is Some(mouse) else {
          return
        }
        (session.on_drag)(mouse, session.axis)
        session.schedule_frame()
      }
      let mouseup : (@dom.Event) -> Unit = _ => session.end(notify=true)
      session.mousedown = Some(mousedown)
      session.mousemove = Some(mousemove)
      session.mouseup = Some(mouseup)
      el.add_event_listener_with_options("mousedown", mousedown, capture=true)
      session
    },
    on_update=(session, next, _dispatch) => {
      session.axis = next.axis
      if session.dragging &&
        @dom.document().get_document_element() is Some(root) {
        root.set_attribute(ResizingAttr, next.axis.attr_value())
      }
    },
    on_unmount=(session, _dispatch) => {
      session.end(notify=false)
      if session.mousedown is Some(down_fn) {
        session.handle.remove_event_listener_with_options(
          "mousedown",
          down_fn,
          capture=true,
        )
      }
    },
  )
}
