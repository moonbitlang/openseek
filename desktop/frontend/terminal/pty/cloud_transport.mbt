///|
let next_cloud_transport_id : Ref[Int32] = Ref(0)

///|
priv struct CloudSocket {
  transport_id : Int32
  rpc : @interop.RpcSession
  ready : @js.Value
  mut authenticated : Bool
  mut failure : String?
}

///|
let cloud_sockets : Map[Connection, CloudSocket] = Map([])

///|
let cloud_account : Ref[CloudAccount?] = Ref(None)

///|
priv suberror CloudTerminalUnavailable {
  CloudTerminalUnavailable(String?)
}

///|
impl Show for CloudTerminalUnavailable with fn output(self, logger) {
  let CloudTerminalUnavailable(reason) = self
  logger.write_string(reason.unwrap_or("cloud terminal unavailable"))
}

///|
fn set_cloud_account(access : CloudAccount?) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    let replaced = cloud_account.val.map(value => (value.account, value.epoch)) !=
      access.map(value => (value.account, value.epoch))
    cloud_account.val = access
    if replaced {
      let entries = cloud_sockets.to_array()
      cloud_sockets.clear()
      for entry in entries {
        let (connection, socket) = entry
        router.disconnect(
          connection,
          transport=TransportId::Cloud(socket.transport_id),
        )
        let _ : @js.Value = socket.ready.apply_with_string("resolve", [false])
        socket.rpc.close()
      }
    }
  })
}

///|
/// Publish the signed-in Cloud account to the PTY layer, closing existing
/// sockets when the account identity or epoch changes.
pub fn CloudAccount::sync(self : CloudAccount) -> @cmd.Cmd {
  set_cloud_account(Some(self))
}

///|
/// Clear the active Cloud account on sign-out and close all open Cloud sockets.
pub fn CloudAccount::clear() -> @cmd.Cmd {
  set_cloud_account(None)
}

///|
fn cloud_socket_is_current(
  connection : Connection,
  socket : CloudSocket,
) -> Bool {
  cloud_sockets
  .get(connection)
  .map_or(false, current => physical_equal(current, socket))
}

///|
fn close_cloud_socket(
  on_event : (CloudEvent) -> @cmd.Cmd,
  scheduler : &@cmd.Scheduler,
  connection : Connection,
  socket : CloudSocket,
) -> Unit {
  guard cloud_socket_is_current(connection, socket) else { return }
  cloud_sockets.remove(connection)
  let transport = TransportId::Cloud(socket.transport_id)
  router.disconnect(connection, transport~)
  let _ : @js.Value = socket.ready.apply_with_string("resolve", [false])
  socket.rpc.close()
  scheduler.add(
    on_event(
      Disconnected(
        connection~,
        transport~,
        authenticated=socket.authenticated,
        reason=socket.failure,
      ),
    ),
  )
}

///|
async fn connect_cloud(
  on_event : (CloudEvent) -> @cmd.Cmd,
  scheduler : &@cmd.Scheduler,
  connection : Connection,
) -> (@interop.RpcSession, TransportId) {
  guard connection is Cloud(account~, session~, epoch~) &&
    cloud_account.val
    is Some({ account: current, token, epoch: current_epoch, }) &&
    current == account &&
    current_epoch == epoch else {
    raise CloudTerminalUnavailable(None)
  }
  let socket = cloud_sockets.get_or_init(connection, () => {
    let origin = @cloud_client.cloud_origin
      .replace(old="https://", new="wss://")
      .replace(old="http://", new="ws://")
    let url = "\{origin}/v1/sessions/\{@uri.encode_component(session)}/terminal"
    let ctor : @js.Value = @js.globalThis.get_with_string("WebSocket")
    let ws : @js.Value = ctor.new([url])
    next_cloud_transport_id.val += 1
    let transport_id = next_cloud_transport_id.val
    let transport = TransportId::Cloud(transport_id)
    let socket = {
      transport_id,
      rpc: @interop.RpcSession(ws),
      ready: @interop.new_deferred(),
      authenticated: false,
      failure: None,
    }
    ws.set_with_string("onopen", (_ : @js.Value) => {
      if cloud_socket_is_current(connection, socket) {
        let frame : Json = { "type": "auth", "token": token }
        let _ : @js.Value = ws.apply_with_string("send", [
          @js.Value::cast_from(frame.stringify()),
        ])
      }
    })
    ws.set_with_string("onmessage", (event : @js.Value) => {
      guard cloud_socket_is_current(connection, socket) else { return }
      if !socket.authenticated {
        let text : String? = @js.Cast::into(
          (event.get_with_string("data") : @js.Value),
        )
        let frame : Json = text
          .bind(text => Some(@json.parse(text)) catch { _ => None })
          .unwrap_or(null)
        if frame is { "type": String("authenticated"), .. } {
          socket.authenticated = true
          socket.rpc.authenticated()
          ignore(router.register_transport(connection, transport))
          let _ : @js.Value = socket.ready.apply_with_string("resolve", [true])
        } else {
          if frame
            is { "type": String("error"), "message": String(message), .. } &&
            !message.is_blank() {
            socket.failure = Some(message)
          }
          close_cloud_socket(on_event, scheduler, connection, socket)
        }
      } else {
        socket.rpc.receive(event, notification => {
          let command = match notification {
            TerminalOutput(payload) =>
              on_event(
                Output(
                  connection~,
                  transport~,
                  id=payload.id,
                  sequence=payload.sequence,
                  data=payload.data,
                ),
              )
            TerminalExit(payload) =>
              on_event(
                Exited(
                  connection~,
                  transport~,
                  id=payload.id,
                  code=payload.code,
                ),
              )
            _ => @cmd.none
          }
          scheduler.add(command)
        })
      }
    })
    ws.set_with_string("onclose", (_ : @js.Value) => {
      close_cloud_socket(on_event, scheduler, connection, socket)
    })
    socket
  })
  let ready : @js.Promise[Bool] = socket.ready.get_with_string("promise")
  guard ready.wait() && cloud_socket_is_current(connection, socket) else {
    raise CloudTerminalUnavailable(socket.failure)
  }
  (socket.rpc, TransportId::Cloud(socket.transport_id))
}

///|
async fn[Payload : ToJson, Reply : @json.FromJson] terminal_request(
  connection : Connection,
  transport : TransportId?,
  command : @commands.Command[Payload, Reply],
  payload : Payload,
) -> Reply {
  match (connection, transport) {
    (Host(channel), Some(Host(host_transport))) =>
      @interop.bridge_request_on_transport(
        channel, host_transport, command, payload,
      )
    (Host(channel), None) => @interop.bridge_request(channel, command, payload)
    (Host(_), Some(Cloud(_))) => raise CloudTerminalUnavailable(None)
    (Cloud(..), Some(Cloud(transport_id))) => {
      guard cloud_sockets.get(connection) is Some(socket) &&
        socket.transport_id == transport_id &&
        socket.authenticated else {
        raise CloudTerminalUnavailable(None)
      }
      socket.rpc.request(command, payload)
    }
    (Cloud(..), None) => {
      guard cloud_sockets.get(connection) is Some(socket) &&
        socket.authenticated else {
        raise CloudTerminalUnavailable(None)
      }
      socket.rpc.request(command, payload)
    }
    (Cloud(..), Some(Host(_))) => raise CloudTerminalUnavailable(None)
  }
}

///|
fn connection_lost(
  connection : Connection,
  transport : TransportId?,
  error : Error,
) -> Bool {
  match connection {
    Host(channel) => @interop.bridge_connection_lost(channel, error)
    Cloud(..) => {
      let transport_alive = match (cloud_sockets.get(connection), transport) {
        (Some(socket), Some(Cloud(tid))) => socket.transport_id == tid
        (Some(_), None) => true
        _ => false
      }
      !transport_alive || error is CloudTerminalUnavailable(_)
    }
  }
}
