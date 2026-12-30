// Dialog-scoped keyboard and clipboard shortcuts for the folder picker.
// Attached directly to `<dialog id="project-picker-dialog">` rather than
// `document` so native top-layer inertness isolates stacked modals (such as
// the SSH dialog) without global capture listeners or race conditions.
//
// Cmd/Ctrl+L opens the local path editor without involving the Host. Bare
// Enter confirms the current directory unless a focused control inside the
// dialog (Cancel, a breadcrumb, a folder row, an input) owns Enter. Pasting
// outside an input/textarea jumps directly to the pasted path.

///|
fn dialog_keydown(emit : @cmd.Emit[Msg], key : @dom.KeyboardEvent) -> @cmd.Cmd {
  if key.get_default_prevented() || key.is_composing() || key.repeat() {
    return @cmd.none
  }
  let event = key.as_event()
  if (key.meta_key() || key.ctrl_key()) &&
    !key.alt_key() &&
    !key.shift_key() &&
    key.key().equal_ignore_ascii_case("l") {
    key.prevent_default()
    key.stop_propagation()
    return emit(EditPath)
  }
  if key.ctrl_key() || key.meta_key() || key.alt_key() || key.shift_key() {
    return @cmd.none
  }
  match key.key() {
    "Enter" => {
      if picker_control_target(event, "button, a, input, select, textarea") {
        return @cmd.none
      }
      key.prevent_default()
      key.stop_propagation()
      emit(Confirm)
    }
    _ => @cmd.none
  }
}

///|
fn dialog_paste(emit : @cmd.Emit[Msg], paste : @dom.ClipboardEvent) -> @cmd.Cmd {
  let event = paste.as_event()
  if paste.get_default_prevented() ||
    picker_control_target(event, "input, textarea") {
    return @cmd.none
  }
  paste.prevent_default()
  paste.stop_propagation()
  if clipboard_text(event).to_option() is Some(text) {
    // `getData` answers "" when the clipboard holds no text; an empty paste
    // has no destination, and stray whitespace never names one.
    let path = text.trim()
    if !path.is_empty() {
      return emit(Navigate(path.to_owned()))
    }
  }
  @cmd.none
}

///|
fn picker_control_target(event : @dom.Event, selector : String) -> Bool {
  event.target().to_element() is Some(target) &&
  target.closest(selector) is Some(control) &&
  control.closest("#\{DialogId}") is Some(_)
}
