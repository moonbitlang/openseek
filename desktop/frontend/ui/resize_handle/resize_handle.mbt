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
/// Which edge of `container` the dragged pane is anchored to.
/// `Start` measures from the left/top edge; `End` measures from the right/bottom edge.
#derive(Eq, Debug)
pub(all) enum Edge {
  Start
  End
}

///|
/// Unit used when writing the CSS custom property.
#derive(Eq, Debug)
pub(all) enum LengthUnit {
  Px
  /// Convert pixels to `rem` against the root computed `font-size`, while
  /// scaling `min_px`/`max_px` against `base_px` so font-size changes preserve
  /// the pane ratio.
  Rem(base_px~ : Double)
}

///|
/// Element that receives the resized CSS custom property.
/// `Root` persists the value on `document.documentElement` across container
/// remounts and shares it with descendants via inheritance.
/// `Container` writes directly onto `Spec::container` so a non-inheriting
/// `@property` updates only the container's own style.
#derive(Eq, Debug)
pub(all) enum PropertyTarget {
  Root
  Container
}

///|
/// Declarative resize rule: measure pointer distance from `edge` of
/// `container`, clamp against `[min_px, max_px]` while reserving `reserve_px`
/// for the opposing pane, and write `property` on `target` (`Root` or
/// `Container`).
#derive(Eq, Debug)
pub(all) struct Spec {
  axis : Axis
  container : String
  edge : Edge
  property : String
  target : PropertyTarget
  min_px : Double
  max_px : Double?
  reserve_px : Double
  unit : LengthUnit
  keyboard_target : String?
}

///|
pub fn Spec::Spec(
  axis~ : Axis,
  container~ : String,
  edge~ : Edge,
  property~ : String,
  target~ : PropertyTarget = Root,
  min_px~ : Double,
  max_px? : Double,
  reserve_px~ : Double,
  unit~ : LengthUnit = Px,
  keyboard_target? : String,
) -> Spec {
  {
    axis,
    container,
    edge,
    property,
    target,
    min_px,
    max_px,
    reserve_px,
    unit,
    keyboard_target,
  }
}

///|
fn Spec::format_extent(
  self : Spec,
  raw_px~ : Double,
  container_px~ : Double,
  root_font_px~ : Double,
) -> String {
  match self.unit {
    Px => {
      let floor = self.min_px
      let available = container_px - self.reserve_px
      let upper = match self.max_px {
        Some(max) => available.min(max)
        None => available
      }
      let px = raw_px.clamp(min=floor, max=upper.max(floor)).to_int()
      "\{px}px"
    }
    Rem(base_px~) => {
      let min_rem = self.min_px / base_px
      let raw_rem = raw_px / root_font_px
      let available_rem = (container_px - self.reserve_px) / root_font_px
      let upper_rem = match self.max_px {
        Some(max) => available_rem.min(max / base_px)
        None => available_rem
      }
      let value = raw_rem.clamp(min=min_rem, max=upper_rem.max(min_rem))
      "\{value}rem"
    }
  }
}

///|
fn Spec::set_property(
  self : Spec,
  container : @dom.Element,
  value : String,
) -> Unit {
  let element : @dom.Element? = match self.target {
    Root => @dom.document().get_document_element()
    Container => Some(container)
  }
  guard element is Some(el) && el.to_html_element() is Some(html) else {
    return
  }
  html.get_style().set_property(self.property, value)
}

///|
fn root_font_size(fallback~ : Double) -> Double {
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
fn Spec::root_font_px(self : Spec) -> Double {
  match self.unit {
    Px => 15.0
    Rem(base_px~) => root_font_size(fallback=base_px)
  }
}

///|
fn Spec::apply_pointer(self : Spec, mouse : @dom.MouseEvent) -> Unit {
  guard @dom.document().query_selector(self.container).to_option()
    is Some(container) else {
    return
  }
  let rect = container.get_bounding_client_rect()
  let (raw_px, container_px) = match (self.axis, self.edge) {
    (Col, Start) => (mouse.get_client_x() - rect.get_left(), rect.get_width())
    (Col, End) => (rect.get_right() - mouse.get_client_x(), rect.get_width())
    (Row, Start) => (mouse.get_client_y() - rect.get_top(), rect.get_height())
    (Row, End) => (rect.get_bottom() - mouse.get_client_y(), rect.get_height())
  }
  self.set_property(
    container,
    self.format_extent(raw_px~, container_px~, root_font_px=self.root_font_px()),
  )
}

///|
fn Spec::key_extent_delta(self : Spec, key : String, step : Int32) -> Int32? {
  self.axis
  .key_delta(key, step)
  .map(delta => {
    match self.edge {
      Start => delta
      End => -delta
    }
  })
}

///|
fn Spec::apply_key_step(self : Spec, delta : Int32) -> Unit {
  guard self.keyboard_target is Some(target_selector) &&
    @dom.document().query_selector(self.container).to_option()
    is Some(container) &&
    @dom.document().query_selector(target_selector).to_option() is Some(target) else {
    return
  }
  let container_rect = container.get_bounding_client_rect()
  let target_rect = target.get_bounding_client_rect()
  let (current_px, container_px) = match self.axis {
    Col => (target_rect.get_width(), container_rect.get_width())
    Row => (target_rect.get_height(), container_rect.get_height())
  }
  self.set_property(
    container,
    self.format_extent(
      raw_px=current_px + delta.to_double(),
      container_px~,
      root_font_px=self.root_font_px(),
    ),
  )
}

///|
#derive(Eq)
priv struct HandleProps {
  spec : Spec
  label : String?
}

///|
priv struct DragSession {
  handle : @dom.Element
  mut spec : Spec
  mut dragging : Bool
  mut frame_id : Double?
  dispatch : (@cmd.Cmd) -> Unit
  on_frame : (() -> Unit)?
  on_end : @cmd.Cmd?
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
    root.set_attribute(ResizingAttr, self.spec.axis.attr_value())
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
  if notify && self.on_end is Some(cmd) {
    (self.dispatch)(cmd)
  }
}

///|
/// Declarative drag-to-resize grab strip backed by `@widget.widget`.
///
/// Owns pointer dragging, container measurement, clamping, CSS custom property
/// updates, optional keyboard stepping (`spec.keyboard_target`), and optional
/// per-frame coalescing (`on_frame`). Document-level `mousemove` / `mouseup`
/// capture listeners are attached only during an active drag and cleaned up
/// automatically on drag end or unmount.
///
/// Lifecycle contract (inherited from `@widget.widget`):
/// - Construct inside a component scope (`switch_by`, `assoc_by`, or root
///   component) matching its DOM lifetime; do not hide/show its rendered `Html`
///   with a plain `if`.
/// - Keep it at a stable sibling index or keyed `Map[String, @html.Html]` slot.
pub fn resize_handle(
  spec~ : @rabbita.Val[Spec],
  class~ : @rabbita.Val[String],
  id? : @rabbita.Val[String],
  label? : @rabbita.Val[String],
  key_step~ : Int32 = 24,
  on_frame? : () -> Unit,
  on_end? : @cmd.Cmd,
) -> @rabbita.Val[@html.Html] {
  let props : @rabbita.Val[HandleProps] = match label {
    Some(label_val) =>
      spec.map2(label_val, (spec, text) => { spec, label: Some(text), })
    None => spec.map(spec => { spec, label: None, })
  }
  @widget.widget(
    props~,
    id?,
    class~,
    attrs=p => {
      let a = @html.Attrs::build()
      if p.label is Some(_) || p.spec.keyboard_target is Some(_) {
        ignore(
          a.role("separator").aria_orientation(p.spec.axis.aria_orientation()),
        )
      }
      if p.label is Some(text) {
        ignore(a.title(text).aria_label(text))
      }
      if p.spec.keyboard_target is Some(_) {
        ignore(
          a
          .tabindex(0)
          .on_keydown(event => {
            if p.spec.key_extent_delta(event.key(), key_step) is Some(delta) {
              event.prevent_default()
              p.spec.apply_key_step(delta)
            }
            @cmd.none
          }),
        )
      }
      a
    },
    on_mount=(el, initial, dispatch) => {
      let session : DragSession = {
        handle: el,
        spec: initial.spec,
        dragging: false,
        frame_id: None,
        dispatch,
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
        session.spec.apply_pointer(mouse)
        session.schedule_frame()
      }
      let mouseup : (@dom.Event) -> Unit = _ => session.end(notify=true)
      session.mousedown = Some(mousedown)
      session.mousemove = Some(mousemove)
      session.mouseup = Some(mouseup)
      el.add_event_listener_with_options("mousedown", mousedown, capture=true)
      session
    },
    on_update=(session, next) => {
      session.spec = next.spec
      if session.dragging &&
        @dom.document().get_document_element() is Some(root) {
        root.set_attribute(ResizingAttr, next.spec.axis.attr_value())
      }
    },
    on_unmount=session => {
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
