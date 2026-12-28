///|
fn side_attr(side : Side) -> String {
  match side {
    Top => "top"
    Right => "right"
    Bottom => "bottom"
    Left => "left"
  }
}

///|
fn align_attr(align : Align) -> String {
  match align {
    Start => "start"
    Center => "center"
    End => "end"
  }
}

///|
fn current_viewport() -> Rect {
  let win = @dom.window()
  if win.get_visual_viewport() is Some(vp) {
    {
      left: vp.get_offset_left(),
      top: vp.get_offset_top(),
      width: vp.get_width(),
      height: vp.get_height(),
    }
  } else if @dom.document().get_document_element() is Some(root) &&
    root.get_client_width() > 0.0 {
    {
      left: 0.0,
      top: 0.0,
      width: root.get_client_width(),
      height: root.get_client_height(),
    }
  } else {
    {
      left: 0.0,
      top: 0.0,
      width: win.inner_width(),
      height: win.inner_height(),
    }
  }
}

///|
fn rect_of_element(el : @dom.Element) -> Rect {
  let rect = el.get_bounding_client_rect()
  {
    left: rect.get_left(),
    top: rect.get_top(),
    width: rect.get_width(),
    height: rect.get_height(),
  }
}

///|
fn is_item_disabled(el : @dom.Element) -> Bool {
  el.has_attribute("disabled") ||
  el.get_attribute("aria-disabled") == Some("true")
}

///|
fn enabled_menu_items(content : @dom.Element) -> Array[@dom.HTMLElement] {
  let items : Array[@dom.HTMLElement] = []
  let nodes = content.query_selector_all(
    "[role=\"menuitem\"],[role=\"menuitemcheckbox\"],[role=\"menuitemradio\"]",
  )
  for node in nodes.iter() {
    if !is_item_disabled(node) && node.to_html_element() is Some(html) {
      items.push(html)
    }
  }
  items
}

///|
fn sync_roving_focus(
  items : Array[@dom.HTMLElement],
  active_idx : Int32,
) -> Unit {
  for idx, item in items {
    if idx == active_idx {
      item.set_attribute("tabindex", "0")
      item.set_attribute("data-highlighted", "true")
      item.focus()
    } else {
      item.set_attribute("tabindex", "-1")
      item.remove_attribute("data-highlighted")
    }
  }
}

///|
fn active_item_index(items : Array[@dom.HTMLElement]) -> Int32? {
  guard @dom.document().get_active_element() is Some(active) else {
    return None
  }
  for idx, item in items {
    if item.as_node().is_same_node(active.as_node()) {
      return Some(idx)
    }
  }
  None
}

///|
fn is_focus_unowned(content_id : String) -> Bool {
  let doc = @dom.document()
  guard doc.get_active_element() is Some(active) else { return true }
  let active_node = active.as_node()
  if doc.get_body() is Some(body) && active_node.is_same_node(body.as_node()) {
    return true
  }
  if doc.get_document_element() is Some(root) &&
    active_node.is_same_node(root.as_node()) {
    return true
  }
  if doc.get_element_by_id(content_id).to_option() is Some(content) &&
    content.contains(active_node) {
    return true
  }
  false
}

///|
/// Safari can leave focus on the body after a button click. In that case,
/// return focus to the toggle button, if any.
fn capture_return_focus_cmd(
  content_id~ : String,
  focus_target~ : Ref[@dom.HTMLElement?],
  toggle_id~ : String?,
  was_open~ : Bool,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      let doc = @dom.document()
      let active_outside : @dom.HTMLElement? = if !is_focus_unowned(content_id) {
        doc.get_active_element().bind(el => el.to_html_element())
      } else {
        None
      }
      if active_outside is Some(_) {
        focus_target.val = active_outside
      } else if toggle_id is Some(id) &&
        doc.get_element_by_id(id).to_option() is Some(el) &&
        el.to_html_element() is Some(html) {
        focus_target.val = Some(html)
      } else if !was_open {
        focus_target.val = None
      }
    },
    kind=@cmd.immediately,
  )
}

///|
priv enum InitialFocus {
  NoFocus
  FirstItem
  LastItem
}

///|
fn open_and_position_menu_cmd(
  content_id~ : String,
  anchor~ : Anchor,
  placement~ : Placement,
  initial_focus~ : InitialFocus,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      guard @dom.document().get_element_by_id(content_id).to_option()
        is Some(el) else {
        return
      }
      guard el.to_html_element() is Some(menu_html) else { return }
      if el.get_attribute("data-popover-open") != Some("true") {
        menu_html.show_popover()
        el.set_attribute("data-popover-open", "true")
      }
      let viewport = current_viewport()
      // The opening transition scales the bounding rect. Position the final
      // layout box, while keeping the anchor in viewport coordinates.
      let menu_width = menu_html.get_offset_width()
      let menu_height = menu_html.get_offset_height()
      let pos = match anchor {
        Point(x, y) =>
          compute_point_position(
            x~,
            y~,
            menu_width~,
            menu_height~,
            viewport~,
            margin=placement.margin,
          )
        Element(anchor_id) =>
          match @dom.document().get_element_by_id(anchor_id).to_option() {
            Some(anchor_el) =>
              compute_element_position(
                anchor=rect_of_element(anchor_el),
                menu_width~,
                menu_height~,
                viewport~,
                placement~,
              )
            None =>
              compute_point_position(
                x=placement.margin,
                y=placement.margin,
                menu_width~,
                menu_height~,
                viewport~,
                margin=placement.margin,
              )
          }
      }
      let style = menu_html.get_style()
      style.set_property("position", "fixed")
      style.set_property("inset", "auto")
      style.set_property("margin", "0")
      style.set_property("left", "\{pos.left}px")
      style.set_property("top", "\{pos.top}px")
      el.set_attribute("data-side", side_attr(pos.side))
      el.set_attribute("data-align", align_attr(pos.align))
      el.set_attribute("data-positioned", "true")
      match initial_focus {
        NoFocus => ()
        FirstItem => {
          let items = enabled_menu_items(el)
          if !items.is_empty() {
            sync_roving_focus(items, 0)
          } else {
            menu_html.focus()
          }
        }
        LastItem => {
          let items = enabled_menu_items(el)
          if !items.is_empty() {
            sync_roving_focus(items, items.length() - 1)
          } else {
            menu_html.focus()
          }
        }
      }
    },
    kind=@cmd.after_render,
  )
}

///|
pub enum FocusTarget {
  First
  Last
  Step(Int32)
}

///|
pub enum Navigation {
  Dismiss
  Move(FocusTarget)
}

///|
pub fn navigation(
  event : @dom.KeyboardEvent,
  edges~ : Bool = true,
) -> Navigation? {
  match event.key() {
    "Escape" => {
      event.prevent_default()
      Some(Dismiss)
    }
    "ArrowDown" => Some(Move(Step(1)))
    "ArrowUp" => Some(Move(Step(-1)))
    "Home" if edges => Some(Move(First))
    "End" if edges => Some(Move(Last))
    _ => None
  }
}

///|
pub fn FocusTarget::index(
  self : FocusTarget,
  current : Int32?,
  count : Int32,
  wrap~ : Bool = true,
) -> Int32? {
  guard count > 0 else { return None }
  match self {
    First => Some(0)
    Last => Some(count - 1)
    Step(delta) => next_enabled_index(current, count, delta, wrap~)
  }
}

///|
pub fn focus_item(
  content : @dom.Element,
  target~ : FocusTarget = First,
  prevent_scroll~ : Bool = false,
  roving~ : Bool = false,
) -> Unit {
  let items = enabled_menu_items(content)
  if target.index(active_item_index(items), items.length()) is Some(idx) {
    if roving {
      sync_roving_focus(items, idx)
    } else {
      items[idx].focus_with_options(prevent_scroll~)
    }
  }
}

///|
pub fn move_menu_focus_cmd(
  content_id~ : String,
  target~ : FocusTarget,
  roving~ : Bool = false,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      guard @dom.document().get_element_by_id(content_id).to_option()
        is Some(el) else {
        return
      }
      focus_item(el, target~, roving~)
    },
    kind=@cmd.immediately,
  )
}

///|
fn focus_item_element_cmd(
  content_id~ : String,
  target : @dom.EventTarget,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      guard target.to_node() is Some(node) else { return }
      let doc = @dom.document()
      if doc.get_active_element() is Some(active) &&
        active.as_node().is_same_node(node) {
        return
      }
      guard doc.get_element_by_id(content_id).to_option() is Some(content) else {
        return
      }
      let items = enabled_menu_items(content)
      for idx, item in items {
        if item.as_node().is_same_node(node) {
          sync_roving_focus(items, idx)
          return
        }
      }
    },
    kind=@cmd.immediately,
  )
}

///|
fn activate_focused_item_cmd(content_id~ : String) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      guard @dom.document().get_element_by_id(content_id).to_option()
        is Some(content) else {
        return
      }
      let items = enabled_menu_items(content)
      if active_item_index(items) is Some(idx) {
        items[idx].click()
      }
    },
    kind=@cmd.immediately,
  )
}

///|
fn restore_focus_cmd(
  content_id~ : String,
  focus_target~ : Ref[@dom.HTMLElement?],
  restore~ : Bool,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      let target = focus_target.val
      focus_target.val = None
      guard restore else { return }
      guard is_focus_unowned(content_id) else { return }
      if target is Some(html) && html.as_node().get_is_connected() {
        html.focus_with_options(prevent_scroll=true)
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn is_node_inside_element(node : @dom.Node, element_id : String) -> Bool {
  if @dom.document().get_element_by_id(element_id).to_option() is Some(el) {
    el.as_node().is_same_node(node) || el.contains(node)
  } else {
    false
  }
}

///|
priv suberror MenuDismissSub {
  MenuDismissSub(String, String?, @cmd.Emit[Unit])
}

///|
fn on_menu_outside_dismiss(
  key~ : String,
  content_id~ : String,
  toggle_id~ : String?,
  on_dismiss~ : @cmd.Emit[Unit],
) -> @sub.Sub {
  @sub.custom_sub(
    key,
    Global,
    MenuDismissSub(content_id, toggle_id, on_dismiss),
    (payload, scheduler) => {
      match payload {
        MenuDismissSub(init_content_id, init_toggle_id, init_emit) => {
          let mut cur_content_id = init_content_id
          let mut cur_toggle_id = init_toggle_id
          let mut cur_emit = init_emit
          let doc_target = @dom.document().as_event_target()
          let pointer_listener : (@dom.Event) -> Unit = event => {
            if event.target().to_node() is Some(node) {
              if is_node_inside_element(node, cur_content_id) {
                return
              }
              if cur_toggle_id is Some(trig_id) &&
                is_node_inside_element(node, trig_id) {
                return
              }
            }
            scheduler.add(cur_emit(()))
          }
          let scroll_listener : (@dom.Event) -> Unit = event => {
            if event.target().to_node() is Some(node) &&
              is_node_inside_element(node, cur_content_id) {
              return
            }
            scheduler.add(cur_emit(()))
          }
          doc_target.add_event_listener_with_options(
            "pointerdown",
            pointer_listener,
            capture=true,
          )
          doc_target.add_event_listener_with_options(
            "scroll",
            scroll_listener,
            capture=true,
          )
          Some({
            unload: _ => {
              doc_target.remove_event_listener_with_options(
                "pointerdown",
                pointer_listener,
                capture=true,
              )
              doc_target.remove_event_listener_with_options(
                "scroll",
                scroll_listener,
                capture=true,
              )
            },
            update_tagger: next_payload => {
              guard next_payload
                is MenuDismissSub(next_content_id, next_toggle_id, next_emit) else {
                return
              }
              cur_content_id = next_content_id
              cur_toggle_id = next_toggle_id
              cur_emit = next_emit
            },
          })
        }
        _ => None
      }
    },
  )
}
