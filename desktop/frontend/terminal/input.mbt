// Terminal UI input-pause messaging for failures reported by `@pty.Router`'s
// single headless `InputWriter`.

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
/// Preserve the first pause reason on a tab so a late `ConnectionLost` on an
/// in-flight batch never overwrites an earlier buffer-overflow or write error.
fn apply_input_failure(
  dispatch : @cmd.Emit[Msg],
  tab : Tab,
  failure : @pty.InputWriteFailure,
) -> (@cmd.Cmd, Tab) {
  guard tab.input_pause is None else { return (@cmd.none, tab) }
  match pause_input_reason(failure) {
    None => (@cmd.none, { ..tab, input_pause: Some(Reconnecting), })
    Some(message) => {
      let message = "\{message}; input is paused. Close this terminal and open a new one."
      (
        dispatch(Notify(InputFailed(message~))),
        { ..tab, input_pause: Some(Failed(message)), },
      )
    }
  }
}
