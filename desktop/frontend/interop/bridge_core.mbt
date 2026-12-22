// The engine-host calling core: one `bridge_request` for every frontend
// package that talks to a host, routed by channel. `Local` is the desktop
// window's injected `__MoonBit__.openseek` op; `Remote(id)` is currently a
// relay device reached over its WebSocket (docs/protocols/remote-protocol.md). The method
// names and payloads are identical either way — callers and reply decoders
// cannot tell the transports apart.

///|
priv suberror BridgeError {
  // The host returned a command-level failure. The detail is safe to show and
  // the caller knows the requested action did not succeed.
  BridgeRefused(String)
  // The call left this client and something went wrong after that: a reply
  // arrived that could not be read.
  BridgeError(String)
  // The socket closed while awaiting a reply; delivery remains unknown.
  BridgeDisconnected(String)
  // The call never left: no bridge, no such method, no open socket. Raised
  // strictly before anything is written to the transport, which is what lets
  // callers treat it as "nothing landed" rather than "unknown".
  BridgeUnsent(String)
  BridgeUnavailable
  BridgeMalformedReply(String)
  BridgeSshUnavailable
  BridgeSshReplyRetired
  BridgeConnectionDown
  BridgeConnectionClosed
  BridgeConnectionLost
  BridgeRequestFailed
}

///|
impl Show for BridgeError with fn output(self, logger) {
  match self {
    BridgeRefused(message)
    | BridgeError(message)
    | BridgeUnsent(message)
    | BridgeDisconnected(message) => logger.write_string(message)
    BridgeUnavailable =>
      logger.write_string(BridgeProblem::Unavailable.text(English))
    BridgeMalformedReply(op) =>
      logger.write_string(BridgeProblem::MalformedReply(op).text(English))
    BridgeSshUnavailable =>
      logger.write_string(BridgeProblem::SshUnavailable.text(English))
    BridgeSshReplyRetired =>
      logger.write_string(BridgeProblem::SshReplyRetired.text(English))
    BridgeConnectionDown =>
      logger.write_string(BridgeProblem::ConnectionDown.text(English))
    BridgeConnectionClosed =>
      logger.write_string(BridgeProblem::ConnectionClosed.text(English))
    BridgeConnectionLost =>
      logger.write_string(BridgeProblem::ConnectionLost.text(English))
    BridgeRequestFailed =>
      logger.write_string(BridgeProblem::RequestFailed.text(English))
  }
}

///|
/// `globalThis.__MoonBit__.openseek`, once the proton bridge is injected.
pub fn openseek_api() -> @js.Value? {
  guard moonbit_bridge_root() is Some(root) else { return None }
  js_prop(root, "openseek")
}

///|
/// Physical host transport identity, distinct from application-level readiness
/// counters (`connection_generation`). Re-firing `agent.connected` on the same
/// live transport preserves this identity; replacing a WebSocket or SSH session
/// always allocates a new one. `LocalBridge` represents the page-scoped
/// embedded bridge identity.
#derive(Eq, Hash, Debug)
pub(all) enum HostTransport {
  LocalBridge
  Ssh(epoch~ : Int32)
  WebSocket(id~ : Int32)
}

///|
/// Current live physical transport backing `channel`, if connected.
pub fn current_host_transport(channel : ChannelId) -> HostTransport? {
  match channel {
    Local => Some(LocalBridge)
    Remote(_) =>
      if is_native_ssh(channel) {
        current_ssh_epoch(channel).map(epoch => Ssh(epoch~))
      } else {
        current_ws_transport_id(channel).map(id => WebSocket(id~))
      }
  }
}

///|
async fn[Payload : ToJson, Reply : @json.FromJson] bridge_request_impl(
  channel : ChannelId,
  command : @commands.Command[Payload, Reply],
  payload : Payload,
  transport? : HostTransport,
) -> Reply {
  let op = command.name()
  let payload = @js.Value::from_json(payload.to_json())
  let reply = match (channel, transport) {
    (Local, None) | (Local, Some(LocalBridge)) => {
      guard openseek_api() is Some(api) && js_prop(api, op) is Some(_) else {
        raise BridgeUnavailable
      }
      wait_bridge_promise(js_method_promise(api, op, payload))
    }
    (Remote(_), None) =>
      if is_native_ssh(channel) {
        ssh_request(channel, op, payload)
      } else {
        ws_request(channel, op, payload)
      }
    (Remote(_), Some(Ssh(epoch~))) =>
      ssh_request(channel, op, payload, expected_epoch=epoch)
    (Remote(_), Some(WebSocket(id=expected_id))) =>
      ws_request(channel, op, payload, expected_id~)
    (_, Some(_)) =>
      raise BridgeUnsent("Host transport mismatch before request was sent")
  }
  decode_reply(op, reply)
}

///|
/// Call one typed Desktop command on a channel and wait for its concrete
/// reply. The command value fixes both generic types, so a caller cannot send
/// one command's payload under another command name or decode the wrong reply.
pub async fn[Payload : ToJson, Reply : @json.FromJson] bridge_request(
  channel : ChannelId,
  command : @commands.Command[Payload, Reply],
  payload : Payload,
) -> Reply {
  bridge_request_impl(channel, command, payload)
}

///|
/// Call one typed Desktop command pinned to an exact physical host transport.
/// Raises `BridgeUnsent` before writing if the channel has disconnected or
/// switched to a replacement transport, preventing stale PTY ops from crossing
/// sockets while keeping `bridge_failure` accurate (`Unsent`, not `Unknown`).
pub async fn[Payload : ToJson, Reply : @json.FromJson] bridge_request_on_transport(
  channel : ChannelId,
  transport : HostTransport,
  command : @commands.Command[Payload, Reply],
  payload : Payload,
) -> Reply {
  bridge_request_impl(channel, command, payload, transport~)
}

///|
/// Read a host reply as the command's concrete reply type. A missing reply
/// (`undefined` or `null`) stands for an empty object, so a command with a
/// field-less reply decodes like any other; anything unreadable is the
/// host's fault, named by the operation it answered.
fn[Reply : @json.FromJson] decode_reply(
  op : String,
  reply : @js.Value,
) -> Reply raise BridgeError {
  let json = if reply.is_undefined() || reply.is_null() {
    Json::empty_object()
  } else {
    reply.to_json() catch {
      _ => raise BridgeMalformedReply(op)
    }
  }
  @json.from_json(json) catch {
    _ => raise BridgeMalformedReply(op)
  }
}

///|
/// Keep the native handoff serialized even if a preceding request rejects.
fn js_ordered_method_promise(
  target : @js.Value,
  name : String,
  payload : @js.Value,
) -> @js.Promise[@js.Value] {
  let recover : () -> @js.Value = () => {
    @js.Value::cast_from((@js.Optional::undefined() : @js.Optional[Unit]))
  }
  let ready : @js.Value = ordered_method_tail.val.apply_with_string("catch", [
    recover,
  ])
  let invoke : () -> @js.Value = () => target.apply_with_string(name, [payload])
  let request : @js.Value = ready.apply_with_string("then", [invoke])
  ordered_method_tail.val = request.apply_with_string("catch", [recover])
  request.cast()
}

///|
/// The ordered-request lanes, keyed by the scope the ordering is about. This
/// transport-independent boundary is what makes the contract hold for remote
/// hosts: the wire protocol states that "responses may arrive out of order
/// relative to other requests — the `id` is the correlation", and the server
/// runs each request in its own task accordingly, so ordering can only be
/// established on the issuing side.
///
/// Most callers share one lane per host. A caller may name a narrower one
/// when its ordering is per-something-else and it would otherwise both wait
/// on and block work it has nothing to do with.
let ordered_request_lanes : Map[String, Lane] = Map([])

///|
fn ordered_request_lane(lane : String) -> Lane {
  ordered_request_lanes.get_or_init(lane, () => Lane())
}

///|
/// The lane a host's ordinary ordered requests share.
fn host_lane(channel : ChannelId) -> String {
  channel.uri_authority()
}

///|
/// A lane of its own for one session's engine commands — start, compact and
/// goal.
///
/// This mirrors the host, which claims a single per-session slot for exactly
/// those three. Sent concurrently they collide there: one is refused outright,
/// and even when both are accepted the order is whichever reply raced ahead —
/// so a prompt sent right after a goal can begin its turn before the goal is
/// injected, and a Clear sent over a Set can lose to the goal it was
/// cancelling. Issue order is the user's order, and the host cannot recover
/// it, so it has to be kept here.
///
/// Not the shared host lane: these can spawn an engine, and the file-panel
/// watcher and browser view ops would then queue behind a process start for
/// an ordering they never asked for.
pub fn session_command_lane(channel : ChannelId, session : String) -> String {
  "\{channel.uri_authority()}\u{0}session\u{0}\{session}"
}

///|
/// Hold a lane across a caller's whole sequence, for work whose ordering is
/// more than one request wide — the goal chain's create-then-bind-then-send,
/// where a lane around the final request alone still lets two preflights race
/// and deliver their goals in the order their *replies* arrived.
///
/// The lane is not reentrant, so work run here must issue its requests with
/// plain `bridge_request`: the lane is already held on their behalf.
pub async fn[T] in_ordered_lane(lane : String, work : async () -> T) -> T {
  ordered_request_lane(lane).run(work)
}

///|
/// Call one host method in the page's issue order, for callers whose requests
/// are desired state or ordered observations rather than independent queries:
/// the file-panel watcher (`watch(A)` then `unwatch`), file-stat snapshots,
/// and browser view ops (create-then-place, bounds-before-visibility).
/// Deliberately do not put a caller-side timeout around this lane: neither the
/// Proton promise nor an older remote RPC is cancelable, so releasing the lane
/// early would allow its successor to overtake an operation still applying.
pub async fn[Payload : ToJson, Reply : @json.FromJson] bridge_request_in_order(
  channel : ChannelId,
  command : @commands.Command[Payload, Reply],
  payload : Payload,
  lane? : String,
) -> Reply {
  ordered_request_lane(lane.unwrap_or(host_lane(channel))).run(() => {
    let op = command.name()
    let payload = @js.Value::from_json(payload.to_json())
    let reply = match channel {
      Local => {
        guard openseek_api() is Some(api) && js_prop(api, op) is Some(_) else {
          raise BridgeUnavailable
        }
        wait_bridge_promise(js_ordered_method_promise(api, op, payload))
      }
      Remote(_) =>
        if is_native_ssh(channel) {
          ssh_request(channel, op, payload)
        } else {
          ws_request(channel, op, payload)
        }
    }
    decode_reply(op, reply)
  })
}

///|
test "a lane key separates what must not share a lane" {
  // Start, compact and goal are ordered per session because the host serves
  // one at a time there — all three claim its single slot. Sharing the host
  // lane would order them against file and view ops too, which a command able
  // to spawn an engine would then hold up for an ordering nobody asked for.
  let here = ChannelId::Local
  assert_true(
    session_command_lane(here, "s-1") == session_command_lane(here, "s-1"),
  )
  assert_false(
    session_command_lane(here, "s-1") == session_command_lane(here, "s-2"),
  )
  assert_false(session_command_lane(here, "s-1") == host_lane(here))
  assert_false(
    session_command_lane(here, "s-1") ==
    session_command_lane(Remote("d"), "s-1"),
  )
  // A session id cannot be spelled to collide with another lane.
  assert_false(
    session_command_lane(here, "s-1") ==
    session_command_lane(here, "s-1\u{0}goal\u{0}s-1"),
  )
}

///|
test "a bridge refusal keeps its detail and is a definite refusal" {
  let error : Error = BridgeRefused("request failed: invalid model")
  assert_eq(bridge_error_text(error), "request failed: invalid model")
  assert_true(bridge_failure(error) is Refused)
}

///|
/// A user-facing message for a failed bridge call, preferring the JS
/// error's `message` over its stringified form.
pub fn bridge_error_text(error : Error) -> String {
  match error {
    BridgeRefused(message)
    | BridgeError(message)
    | BridgeUnsent(message)
    | BridgeDisconnected(message) => message
    BridgeUnavailable => BridgeProblem::Unavailable.text(English)
    BridgeMalformedReply(op) => BridgeProblem::MalformedReply(op).text(English)
    BridgeSshUnavailable => BridgeProblem::SshUnavailable.text(English)
    BridgeSshReplyRetired => BridgeProblem::SshReplyRetired.text(English)
    BridgeConnectionDown => BridgeProblem::ConnectionDown.text(English)
    BridgeConnectionClosed => BridgeProblem::ConnectionClosed.text(English)
    BridgeConnectionLost => BridgeProblem::ConnectionLost.text(English)
    BridgeRequestFailed => BridgeProblem::RequestFailed.text(English)
    @js.Error_(value) =>
      if js_prop(value, "message") is Some(message) &&
        (@js.Cast::into(message) : String?) is Some(text) &&
        !text.is_empty() {
        text
      } else {
        value.to_string()
      }
    _ => "\{error}"
  }
}

///|
pub fn bridge_problem(error : Error) -> BridgeProblem {
  let error = local_bridge_error(error).unwrap_or(error)
  match error {
    BridgeUnavailable => Unavailable
    BridgeMalformedReply(op) => MalformedReply(op)
    BridgeSshUnavailable => SshUnavailable
    BridgeSshReplyRetired => SshReplyRetired
    BridgeConnectionDown => ConnectionDown
    BridgeConnectionClosed => ConnectionClosed
    BridgeConnectionLost => ConnectionLost
    BridgeRequestFailed => RequestFailed
    _ => External(bridge_error_text(error))
  }
}

///|
/// What a failed bridge call says about the command it carried. The question
/// a caller actually has is not "did this error" but "could the host have
/// acted on it", and that has three answers, not two — collapsing `Unsent`
/// into `Unknown` makes callers hedge over an outcome that is not in doubt,
/// and hedging is what leaves an optimistic local state with nothing left to
/// resolve it.
pub(all) enum BridgeFailure {
  // The host answered, and the answer was no. Nothing landed.
  Refused
  // The call never reached a transport: no injected bridge, no such method,
  // no open socket. Nothing landed, and nothing is on its way.
  Unsent
  // It went out and the answer did not come back. The host may have acted;
  // only the durable record can say.
  Unknown
}

///|
/// Classify a failed bridge call. Browser JSON-RPC errors carry a marker set
/// by the response decoder; socket close / down errors do not. In the
/// embedded proton bridge, a present method's rejected promise is the direct
/// host answer.
///
/// The `openseek_api()` test is about *this* page having an embedded host,
/// which on its own says nothing about a request that went out over a socket
/// — a proton page drives remote channels too. It is sound only because
/// `ws_request` names its own failures before they get here, so a bare
/// `@js.Error_` reaching this point came from the local path.
pub fn bridge_failure(error : Error) -> BridgeFailure {
  let error = local_bridge_error(error).unwrap_or(error)
  match error {
    BridgeRefused(_) | BridgeRequestFailed => Refused
    BridgeUnsent(_)
    | BridgeUnavailable
    | BridgeSshUnavailable
    | BridgeConnectionDown => Unsent
    // A reply that arrived and could not be decoded, or a socket that died
    // under a request already sent: it went out, and the answer is what is
    // lost.
    BridgeError(_)
    | BridgeDisconnected(_)
    | BridgeMalformedReply(_)
    | BridgeSshReplyRetired
    | BridgeConnectionClosed
    | BridgeConnectionLost => Unknown
    @js.Error_(value) =>
      if openseek_api() is Some(_) || browser_rpc_error_is_definite(value) {
        Refused
      } else {
        Unknown
      }
    _ => Unknown
  }
}

///|
/// Whether a failed bridge call is a definitive host refusal — the two-state
/// view of `bridge_failure`, kept for the start and steer paths, whose
/// unconfirmed handling already does the conservative thing with `Unsent`.
pub fn bridge_error_is_definite(error : Error) -> Bool {
  bridge_failure(error) is Refused
}

///|
fn browser_rpc_error_is_definite(value : @js.Value) -> Bool {
  js_prop(value, "__openseek_rpc_rejection") is Some(marker) &&
  (@js.Cast::into(marker) : Bool?) is Some(true)
}

///|
let ordered_method_tail : Ref[@js.Value] = {
  let promise : @js.Value = @js.globalThis.get_with_string("Promise")
  Ref(promise.apply_with_string("resolve", ([] : FixedArray[@js.Value])))
}

///|
/// A transport loss, distinct from a host rejection or malformed reply.
/// Remote calls known not to have left can only have failed at the socket.
/// The connection owner already schedules reconnection; callers must not
/// restart that loop or replay a request whose delivery is unknown.
pub fn bridge_connection_lost(channel : ChannelId, error : Error) -> Bool {
  let error = local_bridge_error(error).unwrap_or(error)
  channel is Remote(_) &&
  (
    error is BridgeDisconnected(_) ||
    error is BridgeUnsent(_) ||
    error is BridgeUnavailable ||
    error is BridgeSshUnavailable ||
    error is BridgeConnectionDown ||
    error is BridgeConnectionClosed ||
    error is BridgeConnectionLost
  )
}
