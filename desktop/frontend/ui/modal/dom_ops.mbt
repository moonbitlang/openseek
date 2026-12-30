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
fn ReturnFocus::is_empty(self : ReturnFocus) -> Bool {
  self.element is None && self.trigger_id is None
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
/// Capture the element that should regain focus when the modal closes.
///
/// Retains an explicit external `trigger_id` as a fallback in case the
/// captured active element (for example a transient menu item) unmounts
/// before the modal closes.
fn capture_return_focus_cmd(
  content_id~ : String,
  focus_target~ : Ref[ReturnFocus],
  trigger_id~ : String?,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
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
        focus_target.val = {
          element: active_outside,
          trigger_id: external_trigger_id,
        }
      } else if !is_active_inside_content(content_id) {
        focus_target.val = empty_return_focus()
      }
    },
    kind=@cmd.immediately,
  )
}

///|
priv struct FocusGuard {
  mut active : Bool
  mut disconnect : (() -> Unit)?
}

///|
fn FocusGuard::new() -> FocusGuard {
  { active: true, disconnect: None, }
}

///|
fn FocusGuard::stop(self : FocusGuard) -> Unit {
  self.active = false
  if self.disconnect is Some(disconnect) {
    disconnect()
    self.disconnect = None
  }
}

///|
fn reclaim_dialog_focus(dialog : @dom.HTMLDialogElement) -> Unit {
  guard dialog.get_is_connected() && dialog.open() else { return }
  let doc = @dom.document()
  if doc.get_active_element() is Some(active) {
    let active_node = active.as_node()
    let is_body = doc.get_body() is Some(body) &&
      active_node.is_same_node(body.as_node())
    let is_root = doc.get_document_element() is Some(root) &&
      active_node.is_same_node(root.as_node())
    let is_disabled_inside = dialog.contains(active_node) &&
      (
        active.matches(":disabled") ||
        active.closest("[hidden], [inert]") is Some(_)
      )
    guard is_body || is_root || is_disabled_inside else { return }
  }
  dialog.focus_with_options(prevent_scroll=true)
}

///|
/// Keep focus inside an open modal dialog if an inner focused control is
/// removed from the DOM, becomes disabled/hidden/inert, or a stacked dialog
/// above it closes without restoring focus into this dialog.
/// Inert dialogs below a stacked modal ignore `focus()` per the HTML spec.
fn observe_modal_focus(dialog : @dom.HTMLDialogElement) -> () -> Unit {
  let mut pending_frame : Double? = None
  let mut stopped = false
  let schedule_reclaim = () => {
    guard !stopped && pending_frame is None else { return }
    pending_frame = Some(
      @dom.window().request_animation_frame(_ => {
        pending_frame = None
        if !stopped {
          reclaim_dialog_focus(dialog)
        }
      }),
    )
  }
  let observer = @dom.MutationObserver::new((_, _) => {
    reclaim_dialog_focus(dialog)
    schedule_reclaim()
  })
  observer.observe(
    dialog.as_node(),
    child_list=true,
    subtree=true,
    attributes=true,
    attribute_filter=["disabled", "hidden", "inert"],
  )
  let doc_target = @dom.document().as_event_target()
  let close_listener : (@dom.Event) -> Unit = event => {
    guard event.target().to_node() is Some(target_node) else { return }
    guard !dialog.as_node().is_same_node(target_node) else { return }
    reclaim_dialog_focus(dialog)
    schedule_reclaim()
  }
  doc_target.add_event_listener_with_options(
    "close",
    close_listener,
    capture=true,
  )
  () => {
    stopped = true
    if pending_frame is Some(id) {
      @dom.window().cancel_animation_frame(id)
      pending_frame = None
    }
    observer.disconnect()
    doc_target.remove_event_listener_with_options(
      "close",
      close_listener,
      capture=true,
    )
  }
}

///|
fn open_modal_cmd(
  content_id~ : String,
  initial_focus_id~ : String?,
  focus_guard~ : FocusGuard,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      guard focus_guard.active else { return }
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
      if focus_guard.disconnect is None {
        focus_guard.disconnect = Some(observe_modal_focus(dialog))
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
  focus_target~ : Ref[ReturnFocus],
  restore~ : Bool,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      let doc = @dom.document()
      // Close the outgoing native dialog immediately so the page is no longer
      // inert and focus returns before any replacement dialog's show_modal()
      // runs after_render (preserving the close-before-show invariant).
      if doc.get_element_by_id(content_id).to_option() is Some(el) &&
        el.to_html_element().bind(html => html.to_html_dialog_element())
        is Some(dialog) &&
        dialog.open() {
        dialog.close()
      }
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
    kind=@cmd.immediately,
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
fn backdrop_event_cmd(
  content_id~ : String,
  event : @dom.MouseEvent,
  emit : (Bool) -> @cmd.Cmd,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    scheduler => scheduler.add(emit(is_backdrop_event(content_id~, event))),
    kind=@cmd.immediately,
  )
}

///|
priv suberror ModalFocusGuardSub {
  ModalFocusGuardSub(FocusGuard)
}

///|
fn on_modal_focus_guard(key~ : String, focus_guard~ : FocusGuard) -> @sub.Sub {
  @sub.custom_sub(key, Local, ModalFocusGuardSub(focus_guard), (
    payload,
    _scheduler,
  ) => {
    guard payload is ModalFocusGuardSub(init_guard) else { return None }
    let mut cur_guard = init_guard
    Some({
      unload: _ => cur_guard.stop(),
      update_tagger: next_payload => {
        guard next_payload is ModalFocusGuardSub(next_guard) else { return }
        cur_guard = next_guard
      },
    })
  })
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
