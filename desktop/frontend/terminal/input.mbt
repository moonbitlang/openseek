// Terminal UI input queue wrappers delegating pure FIFO storage and RPC
// writes to `@pty`.

///|
const InputBufferLimitMessage = "Terminal input buffer limit exceeded; queued input was discarded"

///|
fn pause_input_reason(failure : @pty.InputWriteFailure) -> String? {
  match failure {
    ConnectionLost => None
    BufferLimitExceeded => Some(InputBufferLimitMessage)
    WriteFailed(message) =>
      Some("Terminal write failed (delivery may be incomplete): " + message)
  }
}

///|
fn pause_input(
  dispatch : @cmd.Emit[Msg],
  tab : Tab,
  message : String,
) -> (@cmd.Cmd, Tab) {
  let message = "\{message}; input is paused. Close this terminal and open a new one."
  (
    dispatch(Notify(InputFailed(message~))),
    { ..tab, input: tab.input.pause_failed(message, keep_active=true), },
  )
}

///|
fn start_input(dispatch : @cmd.Emit[Msg], tab : Tab) -> (@cmd.Cmd, Tab) {
  guard tab.status is TabRunning && tab.id is Some(id) else {
    return (@cmd.none, tab)
  }
  guard tab.input.take_next_batch() is Some((batch, input)) else {
    return (@cmd.none, tab)
  }
  let tab = { ..tab, input, }
  (
    tab.workspace
    .channel()
    .send_input(transport?=tab.transport, id~, batch~, on_settled=failure => {
      dispatch(InputSettled(key=tab.key, id~, token=batch.token, failure~))
    }),
    tab,
  )
}

///|
fn queue_input(
  dispatch : @cmd.Emit[Msg],
  tab : Tab,
  data : String,
  binary : Bool,
) -> (@cmd.Cmd, Tab) {
  guard tab.input.failure() is None && !data.is_empty() else {
    return (@cmd.none, tab)
  }
  try tab.input.enqueue(data, binary~) catch {
    _ => pause_input(dispatch, tab, InputBufferLimitMessage)
  } noraise {
    input => start_input(dispatch, { ..tab, input, })
  }
}

///|
fn apply_input_failure(
  dispatch : @cmd.Emit[Msg],
  tab : Tab,
  failure : @pty.InputWriteFailure,
) -> (@cmd.Cmd, Tab) {
  match pause_input_reason(failure) {
    None => (@cmd.none, { ..tab, input: tab.input.pause_reconnecting(), })
    Some(message) =>
      if tab.input.failure() is Some(_) {
        (@cmd.none, tab)
      } else {
        pause_input(dispatch, tab, message)
      }
  }
}

///|
fn finish_input(
  dispatch : @cmd.Emit[Msg],
  state : State,
  key : String,
  id : String,
  token : String,
  failure : @pty.InputWriteFailure?,
) -> (@cmd.Cmd, State) {
  guard state.tab_by_key(key) is Some(tab) &&
    tab.id == Some(id) &&
    tab.input.active() is Some(batch) &&
    batch.token == token else {
    return (@cmd.none, state)
  }
  let tab = { ..tab, input: tab.input.clear_active(), }
  let (cmd, tab) = match failure {
    None => start_input(dispatch, tab)
    Some(failure) => apply_input_failure(dispatch, tab, failure)
  }
  (cmd, state.replace_tab(tab))
}
