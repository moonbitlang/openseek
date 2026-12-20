// Events emitted by a live engine-host connection. This package owns the
// transport lifecycle and wire-facing payload extraction; the parent
// frontend decides how each event changes application state.

///|
/// Where a connection hands raw terminal output. The transport listener calls
/// it directly instead of scheduling a command: Rabbita re-renders and diffs
/// the whole document after any scheduled command, and a busy terminal emits
/// output chunks at frame rate.
pub type TerminalOutputSink = (
  @interop.ChannelId,
  @protocol.TerminalOutputPayload,
) -> Unit

///|
/// One event observed from a local Proton host or remote relay device. The
/// parent frontend pattern-matches this value to apply application policy.
pub enum Event {
  Ssh(Json)
  Notification(
    channel~ : @interop.ChannelId,
    notification~ : @protocol.Notification,
  )
  Unavailable(channel~ : @interop.ChannelId, message~ : String)
  ChannelDown(channel~ : @interop.ChannelId, websocket_epoch~ : Int32)
  AccountUnauthorized(
    channel~ : @interop.ChannelId,
    websocket_epoch~ : Int32,
    token~ : String,
  )
  SystemAppearanceChanged
  BrowserEvent(payload~ : @protocol.BrowserEventPayload)
  MenuCommand(command_id~ : String)
  NotificationClicked(run_id~ : String)
}
