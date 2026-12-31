// Keyboard and clipboard shortcuts for the folder picker, mounted only while
// the modal is open (via `ui/modal`'s `on_open_sub`) and gated by
// `@dismiss.is_top_modal(DialogId)` so stacked modals (such as SSH or Settings)
// and menus are never intercepted, while still working if browser focus falls
// back to `document.body` after a control is disabled or unmounted.
//
// Cmd/Ctrl+L opens the local path editor without involving the Host. Bare
// Enter confirms the current directory unless a focused control inside the
// dialog (Cancel, a breadcrumb, a folder row, an input) owns Enter. Pasting
// outside an input/textarea jumps directly to the pasted path.

///|
using @cmd {trait Scheduler}

///|
priv suberror ProjectPickerShortcuts {
  ProjectPickerShortcuts(@cmd.Emit[Msg])
}

///|
fn project_picker_shortcuts_loader(
  payload : Error,
  scheduler : &Scheduler,
) -> @sub.RunningSub? {
  match payload {
    ProjectPickerShortcuts(emit) => {
      let mut emit = emit
      let listeners = add_project_picker_listeners(
        () => scheduler.add(emit(Confirm)),
        () => scheduler.add(emit(EditPath)),
        text => {
          // `getData` answers "" when the clipboard holds no text; an empty
          // paste has no destination, and stray whitespace never names one.
          let path = text.trim()
          if !path.is_empty() {
            scheduler.add(emit(Navigate(path.to_owned())))
          }
        },
      )
      Some({
        unload: _ => listeners(),
        update_tagger: payload => {
          guard payload is ProjectPickerShortcuts(next) else { return }
          emit = next
        },
      })
    }
    _ => None
  }
}

///|
fn shortcuts_subscription(emit : @cmd.Emit[Msg]) -> @sub.Sub {
  @sub.custom_sub(
    "project-picker-shortcuts",
    @sub.Scope::Global,
    ProjectPickerShortcuts(emit),
    project_picker_shortcuts_loader,
  )
}

///|
fn add_project_picker_listeners(
  on_confirm : () -> Unit,
  on_edit_path : () -> Unit,
  on_paste : (String) -> Unit,
) -> () -> Unit {
  let keydown : @dom.Listener = event => {
    guard event.to_keyboard_event() is Some(key) else { return }
    if key.get_default_prevented() || key.is_composing() || key.repeat() {
      return
    }
    let action = if (key.meta_key() || key.ctrl_key()) &&
      !key.alt_key() &&
      !key.shift_key() &&
      key.key().equal_ignore_ascii_case("l") {
      on_edit_path
    } else {
      if key.ctrl_key() || key.meta_key() || key.alt_key() || key.shift_key() {
        return
      }
      match key.key() {
        "Enter" => {
          if picker_control_target(event, "button, a, input, select, textarea") {
            return
          }
          on_confirm
        }
        _ => return
      }
    }
    // With stacked dialogs and focus on the body, finding the top modal
    // can focus it. Only check matched shortcuts so Tab keeps its starting point.
    guard @dismiss.is_top_modal(DialogId) else { return }
    event.prevent_default()
    event.stop_propagation()
    action()
  }
  let paste : @dom.Listener = event => {
    if event.get_default_prevented() ||
      picker_control_target(event, "input, textarea") {
      return
    }
    guard @dismiss.is_top_modal(DialogId) else { return }
    event.prevent_default()
    event.stop_propagation()
    if clipboard_text(event).to_option() is Some(text) {
      on_paste(text)
    }
  }
  let target = @dom.document().as_event_target()
  target.add_event_listener("keydown", keydown)
  target.add_event_listener("paste", paste)
  () => {
    target.remove_event_listener("keydown", keydown)
    target.remove_event_listener("paste", paste)
  }
}

///|
fn picker_control_target(event : @dom.Event, selector : String) -> Bool {
  event.target().to_element() is Some(target) &&
  target.closest(selector) is Some(control) &&
  control.closest("#\{DialogId}") is Some(_)
}
