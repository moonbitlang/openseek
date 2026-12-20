// Rabbita resource declarations for local Proton and remote WebSocket host
// connections. The payload carries only transport identity, an Event emitter,
// and the terminal output sink, never parent-frontend model or message types.

///|
priv suberror BridgeSubscription {
  LocalBridge(
    dispatch~ : @cmd.Emit[Event],
    terminal_output~ : TerminalOutputSink,
  )
  RemoteBridge(
    dispatch~ : @cmd.Emit[Event],
    terminal_output~ : TerminalOutputSink,
    device_id~ : String,
    websocket_epoch~ : Int32,
    account~ : @protocol.AccountSession?,
  )
}

///|
/// Declare the desktop window's injected Proton connection. Terminal output
/// goes to `terminal_output`; every other notification is an `Event`.
pub fn local_connection(
  dispatch : @cmd.Emit[Event],
  terminal_output~ : TerminalOutputSink,
) -> @sub.Sub {
  @sub.custom_sub(
    LocalBridgeKey,
    @sub.Global,
    LocalBridge(dispatch~, terminal_output~),
    bridge_sub_loader,
  )
}

///|
/// Declare one remote device connection. Advancing either generation replaces
/// the socket; ordinary model changes only refresh the event emitter. Terminal
/// output goes to `terminal_output`; every other notification is an `Event`.
pub fn remote_connection(
  device_id~ : String,
  websocket_epoch~ : Int32,
  reconnect_attempt~ : Int32,
  dispatch~ : @cmd.Emit[Event],
  terminal_output~ : TerminalOutputSink,
  account~ : @protocol.AccountSession?,
) -> @sub.Sub {
  @sub.custom_sub(
    RemoteBridgeSub::subscription_key(
      device_id, websocket_epoch, reconnect_attempt,
    ),
    @sub.Global,
    RemoteBridge(
      dispatch~,
      terminal_output~,
      device_id~,
      websocket_epoch~,
      account~,
    ),
    bridge_sub_loader,
  )
}

///|
fn bridge_sub_loader(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  match payload {
    LocalBridge(dispatch~, terminal_output~) => {
      let running = LocalBridgeSub(dispatch, terminal_output)
      scheduler.add(running.install())
      Some({
        unload: _ => running.unload(),
        update_tagger: payload => {
          match payload {
            LocalBridge(dispatch~, terminal_output~) =>
              running.update_dispatch(dispatch, terminal_output)
            _ => ()
          }
        },
      })
    }
    RemoteBridge(
      dispatch~,
      terminal_output~,
      device_id~,
      websocket_epoch~,
      account~,
    ) => {
      let running = RemoteBridgeSub(
        device_id, websocket_epoch, account, dispatch, terminal_output,
      )
      running.install(scheduler)
      Some({
        unload: _ => running.unload(),
        update_tagger: payload => {
          match payload {
            RemoteBridge(dispatch~, terminal_output~, ..) =>
              running.update_dispatch(dispatch, terminal_output)
            _ => ()
          }
        },
      })
    }
    _ => None
  }
}

///|
test "bridge identity changes only when its resource must restart" {
  let remote = RemoteBridgeSub::subscription_key("device-a", 0, 0)
  assert_eq(RemoteBridgeSub::subscription_key("device-a", 0, 0), remote)
  assert_not_eq(RemoteBridgeSub::subscription_key("device-a", 0, 1), remote)
  assert_not_eq(RemoteBridgeSub::subscription_key("device-a", 1, 0), remote)
}
