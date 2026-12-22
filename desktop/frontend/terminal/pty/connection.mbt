// Headless PTY transport identities, structured errors, and event types.
// Completely independent of terminal UI, xterm handles, and localization.

///|
/// Active Cloud account credentials and epoch used to authenticate and scope
/// Cloud terminal WebSocket connections.
#derive(Eq, Debug)
pub(all) struct CloudAccount {
  account : String
  token : String
  epoch : Int32
}

///|
/// Logical PTY connection ownership, independent of tabs and xterm widgets.
#derive(Eq, Hash, Debug)
pub(all) enum Connection {
  Host(@interop.ChannelId)
  Cloud(account~ : String, session~ : String, epoch~ : Int32)
}

///|
/// Opaque physical transport instance backing a `Connection`.
///
/// Unlike application-level readiness counters (`connection_generation`), this
/// stays unchanged when `agent.connected` re-fires on the same live socket and
/// always advances when a socket or SSH connection is replaced (including after
/// device removal and re-addition). Kept opaque so external packages cannot
/// forge physical transport identities.
#derive(Eq, Hash, Debug)
enum TransportId {
  Host(@interop.HostTransport)
  Cloud(Int32)
}

///|
/// Structured classification of a failed `terminal.open` call, preserving the
/// bridge's `Refused` / `Unsent` / `Unknown` distinction without embedding UI
/// copy in the PTY layer.
#derive(Eq, Debug)
pub(all) enum OpenFailure {
  Refused(String)
  Unsent(String)
  Unknown(String)
  CloudUnavailable(String?)
}

///|
/// Optional detail text carried by an `OpenFailure`. `None` indicates a
/// generic Cloud connection failure that the UI layer should localize.
pub fn OpenFailure::detail(self : OpenFailure) -> String? {
  match self {
    Refused(message) | Unsent(message) | Unknown(message) => Some(message)
    CloudUnavailable(reason) => reason
  }
}

///|
/// Whether the request may have reached the host before failing (so a `!`
/// command cannot safely be treated as guaranteed-unstarted).
pub fn OpenFailure::is_uncertain(self : OpenFailure) -> Bool {
  self is Unknown(_)
}

///|
/// Keep transport loss distinct from write rejections and local buffer limits.
#derive(Eq, Debug)
pub(all) enum InputWriteFailure {
  ConnectionLost
  WriteFailed(String)
  BufferLimitExceeded
}

///|
#derive(Eq, Debug)
pub(all) enum InputPause {
  Reconnecting
  Failed(String)
}

///|
/// Notifications emitted by a Cloud terminal WebSocket, parameterized so the
/// PTY transport never depends on UI message types.
pub(all) enum CloudEvent {
  Output(
    connection~ : Connection,
    transport~ : TransportId,
    id~ : String,
    sequence~ : Int32,
    data~ : String,
  )
  Exited(
    connection~ : Connection,
    transport~ : TransportId,
    id~ : String,
    code~ : Int32,
  )
  Disconnected(
    connection~ : Connection,
    transport~ : TransportId,
    authenticated~ : Bool,
    reason~ : String?,
  )
}

///|
/// Current live physical transport backing `self`, if connected.
fn Connection::current_transport(self : Connection) -> TransportId? {
  match self {
    Host(channel) => @interop.current_host_transport(channel).map(t => Host(t))
    Cloud(..) =>
      cloud_sockets
      .get(self)
      .bind(socket => {
        if socket.authenticated {
          Some(Cloud(socket.transport_id))
        } else {
          None
        }
      })
  }
}
