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
/// Opaque handle to an opened PTY session pinned to its exact physical
/// transport. Produced only by `Connection::open_session` so resize, input,
/// close, and output routing cannot drift onto a replacement socket.
#derive(Eq, Hash, Debug)
struct Session {
  connection : Connection
  transport : TransportId
  id : String
}

///|
pub fn Session::connection(self : Session) -> Connection {
  self.connection
}

///|
pub fn Session::id(self : Session) -> String {
  self.id
}

///|
/// Whether this session matches an incoming exit notification on
/// `(connection, id)` (and exact `transport` when known, e.g. Cloud).
pub fn Session::matches(
  self : Session,
  connection~ : Connection,
  id~ : String,
  transport? : TransportId,
) -> Bool {
  self.connection == connection &&
  self.id == id &&
  (transport is None || transport == Some(self.transport))
}

///|
/// Construct a deterministic `Session` fixture for cross-package unit tests
/// without opening a live PTY.
pub fn Session::for_test(
  connection~ : Connection,
  id~ : String,
  transport_seq~ : Int32 = 0,
) -> Session {
  let transport = match connection {
    Host(Local) => TransportId::Host(LocalBridge)
    Host(Remote(_)) => TransportId::Host(WebSocket(id=transport_seq))
    Cloud(..) => TransportId::Cloud(transport_seq)
  }
  { connection, transport, id, }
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
pub(all) suberror InputWriteFailure {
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
/// Lifecycle notifications emitted by a Cloud terminal WebSocket. Output chunks
/// route directly into `router` without bouncing through UI state.
pub(all) enum CloudEvent {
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
          Some(socket.transport())
        } else {
          None
        }
      })
  }
}
