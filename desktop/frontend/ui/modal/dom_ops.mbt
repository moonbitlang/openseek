///|
priv struct ReturnFocus {
  element : @dom.HTMLElement?
  trigger_id : String?
}

///|
fn empty_return_focus() -> ReturnFocus {
  { element: None, trigger_id: None, }
}

///|
fn is_node_inside_content(content_id : String, node : @dom.Node) -> Bool {
  if @dom.document().get_element_by_id(content_id).to_option() is Some(content) {
    content.as_node().is_same_node(node) || content.contains(node)
  } else {
    false
  }
}

///|
fn is_active_inside_content(content_id : String) -> Bool {
  match @dom.document().get_active_element() {
    Some(active) => is_node_inside_content(content_id, active.as_node())
    None => false
  }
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
  if is_node_inside_content(content_id, active_node) {
    return true
  }
  false
}

///|
fn resolve_external_trigger(
  content_id : String,
  trigger_id : String?,
) -> @dom.HTMLElement? {
  guard trigger_id is Some(id) else { return None }
  guard @dom.document().get_element_by_id(id).to_option() is Some(el) else {
    return None
  }
  if is_node_inside_content(content_id, el.as_node()) {
    return None
  }
  el.to_html_element()
}

///|
fn mark_rev_cmd(rev~ : Int32, latest_rev~ : Ref[Int32]) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => latest_rev.val = rev, kind=@cmd.immediately)
}

///|
/// Capture the element that should regain focus when the modal closes.
///
/// - Retains an explicit external `trigger_id` as a fallback in case the
///   captured active element (for example a transient menu item) unmounts
///   before the modal closes.
/// - Preserves the pending return target when reopening from inside an
///   outgoing modal in the same frame or retargeting while open.
fn capture_return_focus_cmd(
  content_id~ : String,
  rev~ : Int32,
  latest_rev~ : Ref[Int32],
  focus_target~ : Ref[ReturnFocus],
  trigger_id~ : String?,
  was_open~ : Bool,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      latest_rev.val = rev
      let doc = @dom.document()
      let active_outside : @dom.HTMLElement? = if !is_focus_unowned(content_id) {
        doc.get_active_element().bind(el => el.to_html_element())
      } else {
        None
      }
      let external_trigger_id : String? = match trigger_id {
        Some(id) =>
          match doc.get_element_by_id(id).to_option() {
            Some(el) if is_node_inside_content(content_id, el.as_node()) => None
            _ => Some(id)
          }
        None => None
      }
      if active_outside is Some(_) || external_trigger_id is Some(_) {
        let next_trigger_id = match external_trigger_id {
          Some(_) => external_trigger_id
          None => if was_open { focus_target.val.trigger_id } else { None }
        }
        focus_target.val = {
          element: active_outside,
          trigger_id: next_trigger_id,
        }
      } else if !was_open && !is_active_inside_content(content_id) {
        focus_target.val = empty_return_focus()
      }
    },
    kind=@cmd.immediately,
  )
}

///|
fn open_modal_cmd(
  content_id~ : String,
  rev~ : Int32,
  latest_rev~ : Ref[Int32],
  initial_focus_id~ : String?,
  backdrop_armed~ : Ref[Bool],
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      // Discard superseded open effects when another open/close happened first.
      guard latest_rev.val == rev else { return }
      backdrop_armed.val = false
      let doc = @dom.document()
      guard doc.get_element_by_id(content_id).to_option() is Some(el) else {
        return
      }
      guard el.to_html_element().bind(html => html.to_html_dialog_element())
        is Some(dialog) else {
        return
      }
      if !dialog.open() {
        dialog.show_modal()
      }
      if initial_focus_id is Some(fid) &&
        doc.get_element_by_id(fid).to_option() is Some(target_el) &&
        target_el.to_html_element() is Some(target_html) {
        target_html.focus()
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn restore_focus_cmd(
  content_id~ : String,
  rev~ : Int32,
  latest_rev~ : Ref[Int32],
  focus_target~ : Ref[ReturnFocus],
  backdrop_armed~ : Ref[Bool],
  restore~ : Bool,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      // Ignore stale close effects if the modal reopened before render.
      guard latest_rev.val == rev else { return }
      backdrop_armed.val = false
      let target = focus_target.val
      focus_target.val = empty_return_focus()
      guard restore else { return }
      guard is_focus_unowned(content_id) else { return }
      if target.element is Some(html) && html.as_node().get_is_connected() {
        html.focus_with_options(prevent_scroll=true)
      }
      if is_focus_unowned(content_id) &&
        resolve_external_trigger(content_id, target.trigger_id) is Some(html) &&
        html.as_node().get_is_connected() {
        html.focus_with_options(prevent_scroll=true)
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn is_backdrop_event(content_id~ : String, event : @dom.MouseEvent) -> Bool {
  guard @dom.document().get_element_by_id(content_id).to_option()
    is Some(dialog_el) else {
    return false
  }
  guard event.target().to_node() is Some(target_node) else { return false }
  guard dialog_el.as_node().is_same_node(target_node) else { return false }
  let rect = dialog_el.get_bounding_client_rect()
  is_point_outside_rect(
    x=event.get_client_x(),
    y=event.get_client_y(),
    left=rect.get_left(),
    top=rect.get_top(),
    width=rect.get_width(),
    height=rect.get_height(),
  )
}

///|
fn arm_backdrop_cmd(
  content_id~ : String,
  backdrop_armed~ : Ref[Bool],
  event : @dom.MouseEvent,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => backdrop_armed.val = is_backdrop_event(content_id~, event),
    kind=@cmd.immediately,
  )
}

///|
fn backdrop_click_dismiss_cmd(
  content_id~ : String,
  backdrop_armed~ : Ref[Bool],
  event : @dom.MouseEvent,
  on_dismiss : @cmd.Cmd,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    scheduler => {
      let armed = backdrop_armed.val
      backdrop_armed.val = false
      if armed && is_backdrop_event(content_id~, event) {
        scheduler.add(on_dismiss)
      }
    },
    kind=@cmd.immediately,
  )
}

///|
priv suberror ModalCancelSub {
  ModalCancelSub(String, @cmd.Emit[Unit])
}

///|
/// Listen for `cancel` events targeting the dialog itself (ignoring bubbling
/// `cancel` events from child controls such as `<input type="file">`).
fn on_modal_cancel(
  key~ : String,
  content_id~ : String,
  on_cancel~ : @cmd.Emit[Unit],
) -> @sub.Sub {
  @sub.custom_sub(key, Global, ModalCancelSub(content_id, on_cancel), (
    payload,
    scheduler,
  ) => {
    match payload {
      ModalCancelSub(init_content_id, init_emit) => {
        let mut cur_content_id = init_content_id
        let mut cur_emit = init_emit
        let doc_target = @dom.document().as_event_target()
        let cancel_listener : (@dom.Event) -> Unit = event => {
          guard @dom.document().get_element_by_id(cur_content_id).to_option()
            is Some(dialog_el) else {
            return
          }
          guard event.target().to_node() is Some(target_node) else { return }
          guard dialog_el.as_node().is_same_node(target_node) else { return }
          event.prevent_default()
          if dialog_el.get_attribute("closedby") != Some("none") {
            scheduler.add(cur_emit(()))
          }
        }
        doc_target.add_event_listener_with_options(
          "cancel",
          cancel_listener,
          capture=true,
        )
        Some({
          unload: _ => {
            doc_target.remove_event_listener_with_options(
              "cancel",
              cancel_listener,
              capture=true,
            )
          },
          update_tagger: next_payload => {
            guard next_payload is ModalCancelSub(next_content_id, next_emit) else {
              return
            }
            cur_content_id = next_content_id
            cur_emit = next_emit
          },
        })
      }
      _ => None
    }
  })
}
