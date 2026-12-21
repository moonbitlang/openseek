///|
const DragThresholdPx : Double = 5.0

///|
const AutoScrollEdgePx : Double = 36.0

///|
const AutoScrollMaxStepPx : Double = 10.0

///|
const ProjectReorderingAttr = "data-project-reordering"

///|
const ProjectDraggingAttr = "data-project-dragging"

///|
const DropPositionAttr = "data-drop-position"

///|
priv suberror ProjectDragSub {
  ProjectDragSub
}

///|
let next_project_drag_id : Ref[Int32] = Ref(0)

///|
fn fresh_project_drag_id() -> String {
  next_project_drag_id.val += 1
  "__openseek_project_drag_\{next_project_drag_id.val}"
}

///|
priv struct ProjectBand {
  id : @project.Id
  midpoint : Double
}

///|
/// Resolve which sibling project receives the drop indicator (and final insert
/// placement) for a drag at `pointer_y`. Returns `None` when dropping would not
/// change the dragged project's position.
fn resolve_project_drop(
  bands : Array[ProjectBand],
  dragged : @project.Id,
  pointer_y : Double,
) -> (@project.Id, @project.DropPlacement)? {
  guard bands.length() >= 2 else { return None }
  let mut drag_index = -1
  for i, band in bands {
    if band.id == dragged {
      drag_index = i
      break
    }
  }
  guard drag_index >= 0 else { return None }
  let mut slot = bands.length()
  for i, band in bands {
    if pointer_y < band.midpoint {
      slot = i
      break
    }
  }
  if slot == drag_index || slot == drag_index + 1 {
    return None
  }
  if slot < drag_index {
    Some((bands[slot].id, @project.Before))
  } else {
    Some((bands[slot - 1].id, @project.After))
  }
}

///|
fn auto_scroll_delta(
  pointer_y : Double,
  top~ : Double,
  bottom~ : Double,
) -> Double {
  if bottom <= top {
    return 0.0
  }
  if pointer_y < top + AutoScrollEdgePx {
    let ratio = ((top + AutoScrollEdgePx - pointer_y) / AutoScrollEdgePx).clamp(
      min=0.0,
      max=1.0,
    )
    -(AutoScrollMaxStepPx * ratio)
  } else if pointer_y > bottom - AutoScrollEdgePx {
    let ratio = ((pointer_y - (bottom - AutoScrollEdgePx)) / AutoScrollEdgePx).clamp(
      min=0.0,
      max=1.0,
    )
    AutoScrollMaxStepPx * ratio
  } else {
    0.0
  }
}

///|
// language = javascript
extern "js" fn find_draggable_project(
  event : @dom.MouseEvent,
  container_id : String,
) -> @js.Nullable[@dom.Element] =
  #|(event, containerId) => {
  #|  const container = document.getElementById(containerId);
  #|  if (!container) return null;
  #|  const rawTarget = event.target;
  #|  const target = rawTarget instanceof Element ? rawTarget : rawTarget?.parentElement;
  #|  if (!target || !container.contains(target)) return null;
  #|  const row = target.closest(".workspace-row");
  #|  if (!row || !container.contains(row)) return null;
  #|  if (target.closest(".workspace-actions")) return null;
  #|  const button = target.closest("button");
  #|  if (button && !button.classList.contains("workspace-disclosure")) return null;
  #|  const project = row.closest(".sidebar-project[data-project-reorderable='true']");
  #|  if (!project || !container.contains(project)) return null;
  #|  return project;
  #|}

///|
// language = javascript
extern "js" fn read_project_attr(
  el : @dom.Element,
  name : String,
) -> @js.Nullable[String] =
  #|(el, name) => el.getAttribute(name)

///|
// language = javascript
extern "js" fn reorderable_channel_projects(
  container_id : String,
  channel : String,
) -> FixedArray[@dom.Element] =
  #|(containerId, channel) => {
  #|  const container = document.getElementById(containerId);
  #|  if (!container) return [];
  #|  const result = [];
  #|  for (const el of container.querySelectorAll(".sidebar-project[data-project-reorderable='true']")) {
  #|    if (el.getAttribute("data-project-channel") === channel) {
  #|      result.push(el);
  #|    }
  #|  }
  #|  return result;
  #|}

///|
// language = javascript
extern "js" fn clear_drag_markers(container_id : String) -> Unit =
  #|containerId => {
  #|  const container = document.getElementById(containerId);
  #|  if (!container) return;
  #|  for (const el of container.querySelectorAll(".sidebar-project[data-project-dragging], .sidebar-project[data-drop-position]")) {
  #|    el.removeAttribute("data-project-dragging");
  #|    el.removeAttribute("data-drop-position");
  #|  }
  #|}

///|
// language = javascript
extern "js" fn clear_drop_markers(container_id : String) -> Unit =
  #|containerId => {
  #|  const container = document.getElementById(containerId);
  #|  if (!container) return;
  #|  for (const el of container.querySelectorAll(".sidebar-project[data-drop-position]")) {
  #|    el.removeAttribute("data-drop-position");
  #|  }
  #|}

///|
// language = javascript
extern "js" fn find_scroll_pane(
  container_id : String,
) -> @js.Nullable[@dom.Element] =
  #|containerId => {
  #|  const container = document.getElementById(containerId);
  #|  return container ? container.closest(".sidebar-scroll-pane") : null;
  #|}

///|
// language = javascript
extern "js" fn scroll_pane_by(pane : @dom.Element, delta_y : Double) -> Bool =
  #|(pane, deltaY) => {
  #|  const before = pane.scrollTop;
  #|  pane.scrollTop = before + deltaY;
  #|  return pane.scrollTop !== before;
  #|}

///|
// language = javascript
extern "js" fn mouse_primary_held(event : @dom.MouseEvent) -> Bool =
  #|event => typeof event.buttons !== "number" || (event.buttons & 1) === 1

///|
// language = javascript
extern "js" fn event_is_escape(event : @dom.Event) -> Bool =
  #|event => event.key === "Escape"

///|
fn project_id_of_element(el : @dom.Element) -> @project.Id? {
  guard read_project_attr(el, "data-project-source").to_option() is Some(source) &&
    read_project_attr(el, "data-project-channel").to_option() is Some(channel) &&
    read_project_attr(el, "data-project-root").to_option() is Some(root) else {
    return None
  }
  Some(@project.Id(source~, channel~, root~))
}

///|
/// Swallow the synthetic `click` that follows an active drag release.
/// When `wait_for_mouseup` is true (drag cancelled via Escape or right-click
/// while the primary button is still held), keep the suppressor armed until
/// that button is released so releasing over the dragged row does not toggle
/// its disclosure.
fn suppress_next_click(wait_for_mouseup~ : Bool = false) -> Unit {
  let doc = @dom.document()
  let mut timer : Int32? = None
  let mut installed = true
  let mut on_click_ref : ((@dom.Event) -> Unit)? = None
  let mut on_mouseup_ref : ((@dom.Event) -> Unit)? = None
  let mut on_mousedown_ref : ((@dom.Event) -> Unit)? = None
  let mut on_blur_ref : ((@dom.Event) -> Unit)? = None
  let cleanup = () => {
    guard installed else { return }
    installed = false
    if timer is Some(id) {
      timer = None
      @dom.window().clear_timeout(id)
    }
    if on_click_ref is Some(fn_) {
      doc.remove_event_listener_with_options("click", fn_, capture=true)
    }
    if on_mouseup_ref is Some(fn_) {
      doc.remove_event_listener_with_options("mouseup", fn_, capture=true)
    }
    if on_mousedown_ref is Some(fn_) {
      doc.remove_event_listener_with_options("mousedown", fn_, capture=true)
    }
    if on_blur_ref is Some(fn_) {
      @dom.window().remove_event_listener("blur", fn_)
    }
  }
  let on_click : (@dom.Event) -> Unit = event => {
    event.prevent_default()
    event.stop_propagation()
    cleanup()
  }
  on_click_ref = Some(on_click)
  doc.add_event_listener_with_options("click", on_click, capture=true)
  if wait_for_mouseup {
    let on_mouseup : (@dom.Event) -> Unit = event => {
      guard event
        .to_mouse_event()
        .map_or(false, mouse => mouse.get_button() == 0) else {
        return
      }
      if timer is None {
        timer = Some(@dom.window().set_timeout(() => cleanup(), 0))
      }
    }
    let on_mousedown : (@dom.Event) -> Unit = _ => cleanup()
    let on_blur : (@dom.Event) -> Unit = _ => cleanup()
    on_mouseup_ref = Some(on_mouseup)
    on_mousedown_ref = Some(on_mousedown)
    on_blur_ref = Some(on_blur)
    doc.add_event_listener_with_options("mouseup", on_mouseup, capture=true)
    doc.add_event_listener_with_options("mousedown", on_mousedown, capture=true)
    @dom.window().add_event_listener("blur", on_blur)
  } else {
    timer = Some(@dom.window().set_timeout(() => cleanup(), 0))
  }
}

///|
priv struct ActiveProjectDrag {
  container_id : String
  dragged : @project.Id
  start_x : Double
  start_y : Double
  mut last_y : Double
  mut active : Bool
  mut drop : (@project.Id, @project.DropPlacement)?
  mut frame_id : Double?
  scheduler : &@cmd.Scheduler
  on_reorder : (@project.Id, @project.Id, @project.DropPlacement) -> @cmd.Cmd
  mousemove : (@dom.Event) -> Unit
  mouseup : (@dom.Event) -> Unit
  keydown : (@dom.Event) -> Unit
  contextmenu : (@dom.Event) -> Unit
  blur : (@dom.Event) -> Unit
}

///|
priv struct ProjectDragController {
  mut current : ActiveProjectDrag?
}

///|
fn ProjectDragController::new() -> ProjectDragController {
  { current: None, }
}

///|
fn ProjectDragController::cancel_scroll_frame(
  self : ProjectDragController,
) -> Unit {
  if self.current is Some(drag) && drag.frame_id is Some(id) {
    drag.frame_id = None
    @dom.window().cancel_animation_frame(id)
  }
}

///|
fn ProjectDragController::teardown(
  self : ProjectDragController,
) -> ActiveProjectDrag? {
  self.cancel_scroll_frame()
  guard self.current is Some(drag) else { return None }
  self.current = None
  let doc = @dom.document()
  doc.remove_event_listener_with_options(
    "mousemove",
    drag.mousemove,
    capture=true,
  )
  doc.remove_event_listener_with_options("mouseup", drag.mouseup, capture=true)
  doc.remove_event_listener_with_options("keydown", drag.keydown, capture=true)
  doc.remove_event_listener_with_options(
    "contextmenu",
    drag.contextmenu,
    capture=true,
  )
  @dom.window().remove_event_listener("blur", drag.blur)
  clear_drag_markers(drag.container_id)
  if doc.get_document_element() is Some(root) {
    root.remove_attribute(ProjectReorderingAttr)
  }
  Some(drag)
}

///|
fn ProjectDragController::cancel(
  self : ProjectDragController,
  suppress_click~ : Bool,
) -> Unit {
  if self.teardown() is Some(drag) && suppress_click && drag.active {
    suppress_next_click(wait_for_mouseup=true)
  }
}

///|
fn ProjectDragController::update_target(self : ProjectDragController) -> Unit {
  guard self.current is Some(drag) && drag.active else { return }
  let elements = reorderable_channel_projects(
    drag.container_id,
    drag.dragged.channel(),
  )
  let bands : Array[ProjectBand] = []
  let by_id : Array[(@project.Id, @dom.Element)] = []
  for el in elements {
    guard project_id_of_element(el) is Some(id) else { continue }
    let rect = el.get_bounding_client_rect()
    guard rect.get_bottom() > rect.get_top() else { continue }
    let midpoint = (rect.get_top() + rect.get_bottom()) / 2.0
    bands.push({ id, midpoint, })
    by_id.push((id, el))
    if id == drag.dragged {
      el.set_attribute(ProjectDraggingAttr, "true")
    }
  }
  if bands.is_empty() {
    self.cancel(suppress_click=false)
    return
  }
  let next = resolve_project_drop(bands, drag.dragged, drag.last_y)
  drag.drop = next
  clear_drop_markers(drag.container_id)
  if next is Some((target_id, placement)) {
    for pair in by_id {
      if pair.0 == target_id {
        pair.1.set_attribute(
          DropPositionAttr,
          match placement {
            Before => "before"
            After => "after"
          },
        )
        break
      }
    }
  }
}

///|
fn ProjectDragController::schedule_auto_scroll(
  self : ProjectDragController,
) -> Unit {
  guard self.current is Some(drag) && drag.active && drag.frame_id is None else {
    return
  }
  guard find_scroll_pane(drag.container_id).to_option() is Some(pane) else {
    return
  }
  let rect = pane.get_bounding_client_rect()
  let delta = auto_scroll_delta(
    drag.last_y,
    top=rect.get_top(),
    bottom=rect.get_bottom(),
  )
  guard delta != 0.0 else { return }
  drag.frame_id = Some(
    @dom.window().request_animation_frame(_ => {
      guard self.current is Some(live) && live.active else { return }
      live.frame_id = None
      guard find_scroll_pane(live.container_id).to_option() is Some(live_pane) else {
        return
      }
      let live_rect = live_pane.get_bounding_client_rect()
      let step = auto_scroll_delta(
        live.last_y,
        top=live_rect.get_top(),
        bottom=live_rect.get_bottom(),
      )
      if step != 0.0 && scroll_pane_by(live_pane, step) {
        self.update_target()
        self.schedule_auto_scroll()
      }
    }),
  )
}

///|
fn ProjectDragController::finish(self : ProjectDragController) -> Unit {
  guard self.teardown() is Some(drag) else { return }
  if drag.active {
    suppress_next_click()
    if drag.drop is Some((target, placement)) {
      drag.scheduler.add((drag.on_reorder)(drag.dragged, target, placement))
    }
  }
}

///|
fn ProjectDragController::begin(
  self : ProjectDragController,
  scheduler : &@cmd.Scheduler,
  container_id : String,
  dragged : @project.Id,
  start_x : Double,
  start_y : Double,
  on_reorder : (@project.Id, @project.Id, @project.DropPlacement) -> @cmd.Cmd,
) -> Unit {
  ignore(self.teardown())
  let mousemove : (@dom.Event) -> Unit = event => {
    guard self.current is Some(drag) && event.to_mouse_event() is Some(mouse) else {
      return
    }
    if !mouse_primary_held(mouse) {
      self.cancel(suppress_click=false)
      return
    }
    let client_x = mouse.get_client_x()
    let client_y = mouse.get_client_y()
    drag.last_y = client_y
    if !drag.active {
      let dx = (client_x - drag.start_x).abs()
      let dy = (client_y - drag.start_y).abs()
      if dx < DragThresholdPx && dy < DragThresholdPx {
        return
      }
      drag.active = true
      if @dom.document().get_document_element() is Some(root) {
        root.set_attribute(ProjectReorderingAttr, "")
      }
    }
    event.prevent_default()
    self.update_target()
    self.schedule_auto_scroll()
  }
  let mouseup : (@dom.Event) -> Unit = event => {
    guard event.to_mouse_event().map_or(false, mouse => mouse.get_button() == 0) else {
      return
    }
    self.finish()
  }
  let keydown : (@dom.Event) -> Unit = event => {
    if event_is_escape(event) && self.current is Some(drag) && drag.active {
      event.prevent_default()
      event.stop_propagation()
      self.cancel(suppress_click=true)
    }
  }
  let contextmenu : (@dom.Event) -> Unit = event => {
    if self.current is Some(drag) && drag.active {
      event.prevent_default()
      event.stop_propagation()
      self.cancel(suppress_click=true)
    } else {
      self.cancel(suppress_click=false)
    }
  }
  let blur : (@dom.Event) -> Unit = _ => self.cancel(suppress_click=false)
  self.current = Some({
    container_id,
    dragged,
    start_x,
    start_y,
    last_y: start_y,
    active: false,
    drop: None,
    frame_id: None,
    scheduler,
    on_reorder,
    mousemove,
    mouseup,
    keydown,
    contextmenu,
    blur,
  })
  let doc = @dom.document()
  doc.add_event_listener_with_options("mousemove", mousemove, capture=true)
  doc.add_event_listener_with_options("mouseup", mouseup, capture=true)
  doc.add_event_listener_with_options("keydown", keydown, capture=true)
  doc.add_event_listener_with_options("contextmenu", contextmenu, capture=true)
  @dom.window().add_event_listener("blur", blur)
}

///|
fn ProjectDragController::handle_mousedown(
  self : ProjectDragController,
  event : @dom.MouseEvent,
  container_id~ : String,
  on_reorder~ : (@project.Id, @project.Id, @project.DropPlacement) -> @cmd.Cmd,
) -> @cmd.Cmd {
  guard event.get_button() == 0 else { return @cmd.none }
  guard find_draggable_project(event, container_id).to_option() is Some(el) &&
    project_id_of_element(el) is Some(dragged) else {
    return @cmd.none
  }
  let start_x = event.get_client_x()
  let start_y = event.get_client_y()
  @cmd.custom_cmd(scheduler => {
    self.begin(scheduler, container_id, dragged, start_x, start_y, on_reorder)
  })
}
