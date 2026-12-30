// Rabbita resource declarations for local Proton and remote WebSocket host
// connections. The payload carries only transport identity and an Event
// emitter, never parent-frontend model or message types.

///|
priv suberror BridgeSubscription {
  LocalBridge(dispatch~ : @cmd.Emit[Event])
  SshEvents(dispatch~ : @cmd.Emit[@protocol.SshEvent])
  RemoteBridge(
    dispatch~ : @cmd.Emit[Event],
    device_id~ : String,
    websocket_epoch~ : Int32,
    account~ : @protocol.AccountSession?,
  )
}

///|
/// Declare the desktop window's injected Proton connection.
pub fn local_connection(dispatch : @cmd.Emit[Event]) -> @sub.Sub {
  @sub.custom_sub(
    LocalBridgeKey,
    @sub.Global,
    LocalBridge(dispatch~),
    bridge_sub_loader,
  )
}

///|
/// Subscribe directly to native Proton SSH lifecycle events without routing
/// them through the root application bridge message loop.
pub fn ssh_events(dispatch : @cmd.Emit[@protocol.SshEvent]) -> @sub.Sub {
  @sub.custom_sub(
    SshEventsKey,
    @sub.Global,
    SshEvents(dispatch~),
    bridge_sub_loader,
  )
}

///|
/// Declare one remote device connection. Advancing either generation replaces
/// the socket; ordinary model changes only refresh the event emitter.
pub fn remote_connection(
  device_id~ : String,
  websocket_epoch~ : Int32,
  reconnect_attempt~ : Int32,
  dispatch~ : @cmd.Emit[Event],
  account~ : @protocol.AccountSession?,
) -> @sub.Sub {
  @sub.custom_sub(
    RemoteBridgeSub::subscription_key(
      device_id, websocket_epoch, reconnect_attempt,
    ),
    @sub.Global,
    RemoteBridge(dispatch~, device_id~, websocket_epoch~, account~),
    bridge_sub_loader,
  )
}

///|
fn bridge_sub_loader(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  match payload {
    LocalBridge(dispatch~) => {
      let running = LocalBridgeSub(dispatch)
      scheduler.add(running.install())
      Some({
        unload: _ => running.unload(),
        update_tagger: payload => {
          match payload {
            LocalBridge(dispatch=next) => running.update_dispatch(next)
            _ => ()
          }
        },
      })
    }
    SshEvents(dispatch~) => {
      let running = SshEventsSub(dispatch)
      running.install(scheduler)
      Some({
        unload: _ => running.unload(),
        update_tagger: payload => {
          match payload {
            SshEvents(dispatch=next) => running.update_dispatch(next)
            _ => ()
          }
        },
      })
    }
    RemoteBridge(dispatch~, device_id~, websocket_epoch~, account~) => {
      let running = RemoteBridgeSub(
        device_id, websocket_epoch, account, dispatch,
      )
      running.install(scheduler)
      Some({
        unload: _ => running.unload(),
        update_tagger: payload => {
          match payload {
            RemoteBridge(dispatch=next, ..) => running.update_dispatch(next)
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
