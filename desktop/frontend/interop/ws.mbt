// The browser transport: JSON-RPC 2.0 over one WebSocket per device
// channel (docs/protocols/remote-protocol.md). Requests are correlated by a
// client-scoped id against the session's pending map; notifications go to
// the handler installed with that connection. Sockets are JS objects, so
// the registry lives here as module state rather than in the Elm model.

///|
/// One live (or connecting) WebSocket session.
pub struct RpcSession {
  socket : @js.Value
  // id → the promise/resolve/reject record of the awaiting request.
  pending : Map[Int32, @js.Value]
  mut next_id : Int32
  mut open_ : Bool
}

///|
/// A JSON-RPC peer over an existing socket. The owner controls authentication
/// and connection lifetime; request correlation and notification decoding are shared.
pub fn RpcSession::RpcSession(socket : @js.Value) -> RpcSession {
  { socket, pending: Map([]), next_id: 1, open_: false, }
}

///|
pub fn RpcSession::authenticated(self : RpcSession) -> Unit {
  self.open_ = true
}

///|
pub fn RpcSession::receive(
  self : RpcSession,
  event : @js.Value,
  notification : (@protocol.Notification) -> Unit,
) -> Unit {
  handle_message(self, event, notification)
}

///|
pub fn RpcSession::close(self : RpcSession) -> Unit {
  self.open_ = false
  reject_all(self, Closed)
  self.socket.set_with_string(
    "onmessage",
    (@js.Optional::undefined() : @js.Optional[Unit]),
  )
  self.socket.set_with_string(
    "onopen",
    (@js.Optional::undefined() : @js.Optional[Unit]),
  )
  let _ : @js.Value = self.socket.apply_with_string(
    "close",
    ([] : FixedArray[@js.Value]),
  )
}

///|
pub async fn[Payload : ToJson, Reply : @json.FromJson] RpcSession::request(
  self : RpcSession,
  command : @commands.Command[Payload, Reply],
  payload : Payload,
) -> Reply {
  decode_reply(
    command.name(),
    self.request_raw(command.name(), @js.Value::from_json(payload.to_json())),
  )
}

///|
priv struct WsEntry {
  transport_id : Int32
  session : RpcSession
}

///|
/// Monotonic identifier assigned to each WebSocket connection opened by
/// `ws_connect`. Survives device removal/re-addition so a replacement socket
/// never inherits a retired socket's identity, while repeated `agent.connected`
/// readiness notices on the same live socket preserve the same id.
let next_ws_transport_id : Ref[Int32] = Ref(0)

///|
/// Every live (or connecting) WebSocket session, one per device channel,
/// paired with its monotonic physical transport id.
/// Empty before `ws_connect` (and forever on a proton page, which never
/// calls it).
let channels : Map[ChannelId, WsEntry] = Map([])

///|
/// Build a deferred promise without `Promise.withResolvers`, which older
/// WebKit versions (including mobile Safari before 17.4) do not provide.
/// The Promise constructor itself is available on every browser we support.
// language = javascript
pub extern "js" fn new_deferred() -> @js.Value =
  #| () => {
  #|   let resolve;
  #|   let reject;
  #|   const promise = new Promise((resolvePromise, rejectPromise) => {
  #|     resolve = resolvePromise;
  #|     reject = rejectPromise;
  #|   });
  #|   return { promise, resolve, reject };
  #| }

///|
/// The page's own origin with the WebSocket scheme — `wss://host` for an
/// `https:` page, `ws://host` otherwise; `None` outside a browser page.
pub fn page_ws_origin() -> String? {
  guard js_prop(@js.globalThis, "location") is Some(location) else {
    return None
  }
  guard (
      @js.Cast::into((location.get_with_string("host") : @js.Value)) : String?)
    is Some(host) &&
    !host.is_empty() else {
    return None
  }
  let protocol : String? = @js.Cast::into(
    (location.get_with_string("protocol") : @js.Value),
  )
  let scheme = if protocol is Some("https:") { "wss://" } else { "ws://" }
  Some(scheme + host)
}

///|
/// A device's protocol WebSocket URL: same origin, the relay's
/// `/v2/devices/<device>/ws` ticket route. The local Dev console
/// connects directly to its v1 route without credentials or a ticket.
fn ws_url(device : String, ticket? : String) -> String? {
  guard page_ws_origin() is Some(origin) else { return None }
  let version = if ticket is Some(_) { "v2" } else { "v1" }
  let url = "\{origin}/\{version}/devices/\{device}/ws"
  Some(
    match ticket {
      Some(ticket) => url + "?ticket=" + @uri.encode_component(ticket)
      None => url
    },
  )
}

///|
/// Open (or replace) the connection to one device. `on_notification`
/// receives every notification this host pushes; `on_down` fires once when
/// the socket closes for any reason — the caller owns backoff and calls
/// `ws_connect` again. Requests issued while down fail fast with a
/// user-facing message.
pub fn ws_connect(
  device : String,
  ticket? : String,
  on_notification~ : (@protocol.Notification) -> Unit,
  on_down~ : () -> Unit,
) -> Unit {
  guard ws_url(device, ticket?) is Some(url) else {
    on_down()
    return
  }
  let channel = Remote(device)
  // Replacing the registry entry alone leaves the previous socket's
  // `onmessage` callback alive. Retire it first so at most one connection can
  // forward notifications or hold pending requests for this device.
  ws_close(channel)
  let ctor : @js.Value = @js.globalThis.get_with_string("WebSocket")
  let socket : @js.Value = ctor.new([url])
  let session = RpcSession(socket)
  next_ws_transport_id.val += 1
  let transport_id = next_ws_transport_id.val
  channels[channel] = { transport_id, session, }
  socket.set_with_string("onopen", (_event : @js.Value) => {
    if channels.get(channel) is Some(current) &&
      physical_equal(current.session, session) {
      session.open_ = true
    }
  })
  socket.set_with_string("onmessage", (event : @js.Value) => {
    guard channels.get(channel) is Some(current) &&
      physical_equal(current.session, session) else {
      return
    }
    handle_message(session, event, on_notification)
  })
  socket.set_with_string("onclose", (_event : @js.Value) => {
    session.open_ = false
    reject_all(session, Lost)
    // Only the channel's current session reports down — a replaced socket's
    // late close must not double-trigger that channel's reconnect loop.
    if channels.get(channel) is Some(current) &&
      physical_equal(current.session, session) {
      channels.remove(channel)
      on_down()
    }
  })
}

///|
/// Close a channel's connection and forget it, failing its in-flight
/// requests. Removing the registry entry before closing makes the socket's
/// own `onclose` a no-op (its identity check fails), so `on_down` never
/// fires and nothing schedules a reconnect — this is how a retired device's
/// channel is stopped for good.
pub fn ws_close(channel : ChannelId) -> Unit {
  guard channels.get(channel) is Some(entry) else { return }
  channels.remove(channel)
  entry.session.close()
}

///|
fn current_ws_transport_id(channel : ChannelId) -> Int32? {
  channels
  .get(channel)
  .bind(entry => {
    if entry.session.open_ {
      Some(entry.transport_id)
    } else {
      None
    }
  })
}

///|
/// Send one request over a channel's connection and wait for its reply.
async fn ws_request(
  channel : ChannelId,
  op : String,
  payload : @js.Value,
) -> @js.Value {
  guard channels.get(channel) is Some(entry) && entry.session.open_ else {
    raise BridgeConnectionDown
  }
  entry.session.request_raw(op, payload)
}

///|
/// Send one request pinned to an exact WebSocket transport instance so a late
/// ACK, resize, input, or close never lands on a replacement socket. Fails
/// with `BridgeUnsent` before writing anything when the transport has changed.
async fn ws_request_on_transport(
  channel : ChannelId,
  transport_id : Int32,
  op : String,
  payload : @js.Value,
) -> @js.Value {
  guard channels.get(channel) is Some(entry) &&
    entry.transport_id == transport_id &&
    entry.session.open_ else {
    raise BridgeUnsent("WebSocket transport retired before request was sent")
  }
  entry.session.request_raw(op, payload)
}

///|
async fn RpcSession::request_raw(
  session : RpcSession,
  op : String,
  payload : @js.Value,
) -> @js.Value {
  guard session.open_ else { raise BridgeConnectionDown }
  let id = session.next_id
  session.next_id += 1
  let frame = @js.Object::new()
  frame["jsonrpc"] = "2.0"
  frame["id"] = id
  frame["method"] = op
  frame["params"] = payload
  let text = json_text(frame.to_value())
  let deferred = new_deferred()
  session.pending[id] = deferred
  // A caller-side timeout cancels the waiter while the socket can remain
  // healthy. Retire that resolver on every exit so a peer's eventual late
  // reply cannot leak the pending table or settle an abandoned task.
  defer remove_pending_if_same(session, id, deferred)
  @js.Error_::wrap(
    () => session.socket.apply_with_string("send", [@js.Value::cast_from(text)]),
    map_ok=_ => (),
  ) catch {
    error => {
      // `send` can throw synchronously after insertion but before a promise
      // waiter exists. Remove only our still-current resolver: an exotic
      // synchronous response may already have settled/replaced this id.
      remove_pending_if_same(session, id, deferred)
      // Nothing was transmitted — `send` throws before it queues anything —
      // so this is a call that never left, not an unknown outcome.
      raise BridgeUnsent(bridge_error_text(error))
    }
  }
  let promise : @js.Promise[@js.Value] = @js.Value::cast(
    (deferred.get_with_string("promise") : @js.Value),
  )
  wait_bridge_promise(promise) catch {
    error => raise ws_reply_failure(error)
  }
}

///|
fn local_bridge_error(error : Error) -> Error? {
  guard error is @js.Error_(value) &&
    js_prop(value, "__openseek_bridge_problem") is Some(tag_value) &&
    (@js.Cast::into(tag_value) : String?) is Some(tag) else {
    return None
  }
  let lost = js_prop(value, "__openseek_connection_lost") is Some(marker) &&
    (@js.Cast::into(marker) : Bool?) is Some(true)
  match tag {
    "connection-closed" if lost => Some(BridgeConnectionClosed)
    "connection-lost" if lost => Some(BridgeConnectionLost)
    "request-failed" if browser_rpc_error_is_definite(value) =>
      Some(BridgeRequestFailed)
    _ => None
  }
}

///|
/// How a rejected reply is reported. `handle_message` marks a peer's own
/// JSON-RPC error; `reject_all` does not, because a socket that dies under an
/// in-flight request is not an answer to it. Name that difference here rather
/// than leaving it to be re-derived downstream from ambient state: a proton
/// page drives remote channels too, so "this page has an embedded host" says
/// nothing about a request that went out over a socket.
fn ws_reply_failure(error : Error) -> Error {
  let error = local_bridge_error(error).unwrap_or(error)
  match error {
    BridgeUnavailable
    | BridgeMalformedReply(_)
    | BridgeSshUnavailable
    | BridgeSshReplyRetired
    | BridgeConnectionDown
    | BridgeConnectionClosed
    | BridgeConnectionLost
    | BridgeRequestFailed => return error
    _ => ()
  }
  if error is @js.Error_(value) &&
    js_prop(value, "__openseek_connection_lost") is Some(marker) &&
    (@js.Cast::into(marker) : Bool?) is Some(true) {
    return BridgeDisconnected(bridge_error_text(error))
  }
  guard error is @js.Error_(value) && browser_rpc_error_is_definite(value) else {
    return BridgeError(bridge_error_text(error))
  }
  error
}

///|
fn remove_pending_if_same(
  session : RpcSession,
  id : Int32,
  deferred : @js.Value,
) -> Unit {
  if session.pending.get(id) is Some(current) &&
    physical_equal(current, deferred) {
    session.pending.remove(id)
  }
}

///|
/// Route one inbound frame: a response settles its pending request; a
/// notification goes to the handler. Anything else is a peer bug and is
/// dropped.
fn handle_message(
  session : RpcSession,
  event : @js.Value,
  on_notification : (@protocol.Notification) -> Unit,
) -> Unit {
  guard js_prop(event, "data") is Some(data) &&
    (@js.Cast::into(data) : String?) is Some(text) else {
    return
  }
  let envelope = @js.Value::from_json_string(text) catch { _ => return }
  if js_prop(envelope, "method") is Some(method_value) {
    guard (@js.Cast::into(method_value) : String?) is Some(method_) else {
      return
    }
    let params = match js_prop(envelope, "params") {
      Some(params) => params.to_json() catch { _ => return }
      None => Json::empty_object()
    }
    guard params is Object(_) else { return }
    guard @protocol.Notification::from_wire(method_, params)
      is Some(notification) else {
      return
    }
    on_notification(notification)
    return
  }
  guard js_prop(envelope, "id") is Some(id_value) &&
    (@js.Cast::into(id_value) : Int32?) is Some(id) else {
    return
  }
  // A reply for a request this session no longer tracks (settled twice, or
  // raced a reconnect) has no one waiting.
  guard session.pending.get(id) is Some(deferred) else { return }
  session.pending.remove(id)
  match js_prop(envelope, "error") {
    Some(error_value) => {
      let (message, problem_tag) = match
        (error_value.to_json() catch { _ => null }) {
        { "message": String(message), .. } => (message, None)
        _ =>
          (BridgeProblem::RequestFailed.text(English), Some("request-failed"))
      }
      // Mark a peer JSON-RPC error separately from a socket loss. Both reject
      // the same JS promise, but submission recovery must restore a draft only
      // when the host definitively answered this exact request.
      settle(
        deferred,
        "reject",
        js_error(message, rpc_rejection=true, problem_tag?),
      )
    }
    None => {
      let result = match js_prop(envelope, "result") {
        Some(result) => result
        // A result-less success settles as an empty object, which the typed
        // response adapter decodes for acknowledgement-only methods.
        None => @js.Object::new().to_value()
      }
      settle(deferred, "resolve", result)
    }
  }
}

///|
priv enum SocketEnd {
  Closed
  Lost
}

///|
/// Fail every in-flight request — the socket is gone; callers surface the
/// message wherever the op's error lands.
fn reject_all(session : RpcSession, end : SocketEnd) -> Unit {
  let (problem, problem_tag) = match end {
    Closed => (BridgeProblem::ConnectionClosed, "connection-closed")
    Lost => (BridgeProblem::ConnectionLost, "connection-lost")
  }
  for _, deferred in session.pending {
    settle(
      deferred,
      "reject",
      js_error(
        problem.text(English),
        rpc_rejection=false,
        connection_lost=true,
        problem_tag~,
      ),
    )
  }
  session.pending.clear()
}

///|
fn settle(deferred : @js.Value, way : String, value : @js.Value) -> Unit {
  let _ : @js.Value = deferred.apply_with_string(way, [value])
}

///|
fn js_error(
  message : String,
  rpc_rejection~ : Bool,
  connection_lost~ : Bool = false,
  problem_tag? : String,
) -> @js.Value {
  let ctor : @js.Value = @js.globalThis.get_with_string("Error")
  let error : @js.Value = ctor.new([message])
  if rpc_rejection {
    error.set_with_string("__openseek_rpc_rejection", true)
  }
  if connection_lost {
    error.set_with_string("__openseek_connection_lost", true)
  }
  if problem_tag is Some(tag) {
    error.set_with_string("__openseek_bridge_problem", tag)
  }
  error
}

///|
/// `JSON.stringify(value)` — request payloads are plain data objects, so
/// the round trip through text is lossless.
fn json_text(value : @js.Value) -> String {
  let json : @js.Value = @js.globalThis.get_with_string("JSON")
  let text : @js.Value = json.apply_with_string("stringify", [value])
  match (@js.Cast::into(text) : String?) {
    Some(text) => text
    None => "{}"
  }
}

///|
test "synchronous send cleanup removes only its own pending resolver" {
  let socket = @js.Object::new().to_value()
  let original = @js.Object::new().to_value()
  let replacement = @js.Object::new().to_value()
  let session : RpcSession = {
    socket,
    pending: { 7: original },
    next_id: 8,
    open_: true,
  }
  remove_pending_if_same(session, 7, replacement)
  assert_true(session.pending.get(7) is Some(_))
  remove_pending_if_same(session, 7, original)
  assert_true(session.pending.get(7) is None)
}

///|
test "only marked browser RPC errors are definitive refusals" {
  let ctor : @js.Value = @js.globalThis.get_with_string("Error")
  let transport : @js.Value = ctor.new(["connection lost"])
  let rejected : @js.Value = ctor.new(["host refused"])
  rejected.set_with_string("__openseek_rpc_rejection", true)
  assert_false(browser_rpc_error_is_definite(transport))
  assert_true(browser_rpc_error_is_definite(rejected))
  assert_false(bridge_error_is_definite(BridgeError("bridge unavailable")))
}

///|
/// Throw the original JS value so Error_::wrap preserves its rejection metadata.
// language = javascript
extern "js" fn js_throw(value : @js.Value) -> @js.Value =
  #| (value) => { throw value; }

///|
fn js_raised(value : @js.Value) -> Error {
  @js.Error_::wrap(() => js_throw(value), map_ok=_ => ()) catch {
    error => return error
  }
  BridgeError("nothing was thrown")
}

///|
test "a socket that dies under a sent request is not a refusal" {
  // `reject_all` rejects with a connection-loss marker, and the classifier's "this
  // page has an embedded host" shortcut would otherwise read that as the
  // host's own answer — a proton page drives remote channels too, and under
  // that reading a lost socket would hand a goal's draft back while the
  // remote host still commits its marker.
  //
  // The shortcut only fires on a page that *has* an embedded host, so stand
  // one up: without it this passes whether or not the transport names its own
  // failures, and proves nothing.
  let previous : @js.Value = @js.globalThis.get_with_string("__MoonBit__")
  let root = @js.Object::new()
  root["openseek"] = @js.Object::new().to_value()
  @js.globalThis.set_with_string("__MoonBit__", root.to_value())
  defer @js.globalThis.set_with_string("__MoonBit__", previous)
  assert_true(openseek_api() is Some(_))
  let lost = ws_reply_failure(
    js_raised(
      js_error(
        "MoonBit 365 connection lost",
        rpc_rejection=false,
        connection_lost=true,
      ),
    ),
  )
  assert_true(bridge_failure(lost) is Unknown)
  assert_true(bridge_connection_lost(Remote("device"), lost))
  assert_false(bridge_connection_lost(Local, lost))
  assert_true(bridge_connection_lost(Remote("device"), BridgeUnsent("down")))
  assert_false(bridge_connection_lost(Local, BridgeUnsent("missing bridge")))
  assert_false(
    bridge_connection_lost(Remote("device"), BridgeError("Malformed reply")),
  )
  // A peer's own JSON-RPC error is the one remote failure that *is* an
  // answer, and it stays one.
  let refused = ws_reply_failure(
    js_raised(js_error("host refused", rpc_rejection=true)),
  )
  assert_true(bridge_failure(refused) is Refused)
  assert_false(bridge_connection_lost(Remote("device"), refused))
}

///|
test "a call that never left is not the same as one that went unanswered" {
  // The distinction callers actually need. Both are "not a refusal", so the
  // two-state view says the same thing about them — and a caller holding
  // optimistic state then has to keep waiting on a command that provably
  // never reached anything.
  assert_true(bridge_failure(BridgeUnavailable) is Unsent)
  assert_true(bridge_failure(BridgeConnectionDown) is Unsent)
  // A reply that arrived and could not be decoded went out: the host acted,
  // and it is its answer that was lost.
  assert_true(bridge_failure(BridgeMalformedReply("agent.command")) is Unknown)
  // Neither is a refusal, which is what keeps the start and steer paths
  // behaving exactly as before.
  for error in [BridgeUnavailable, BridgeMalformedReply("agent.command")] {
    assert_false(bridge_error_is_definite(error))
  }
}

///|
test "account tickets use v2 while the local Dev console keeps its v1 socket" {
  let previous : @js.Value = @js.globalThis.get_with_string("location")
  defer @js.globalThis.set_with_string("location", previous)
  let location = @js.Value::from_json({
    "host": "relay.test",
    "protocol": "https:",
  })
  @js.globalThis.set_with_string("location", location)
  assert_eq(
    ws_url("device-a", ticket="wst_+/="),
    Some("wss://relay.test/v2/devices/device-a/ws?ticket=wst_%2B%2F%3D"),
  )
  assert_eq(ws_url("host"), Some("wss://relay.test/v1/devices/host/ws"))
}

///|
test "ws_connect allocates monotonic WebSocket transport ids and ws_close clears callbacks" {
  let previous_ws : @js.Value = @js.globalThis.get_with_string("WebSocket")
  let previous_loc : @js.Value = @js.globalThis.get_with_string("location")
  let created : Array[@js.Value] = []
  let mock_ws : (@js.Value) -> @js.Value = _url => {
    let ws = @js.Object::new()
    ws["closed"] = false
    ws["close"] = @js.Value::cast_from(() => ws["closed"] = true)
    let value = ws.to_value()
    created.push(value)
    value
  }
  let make_ctor : ((@js.Value) -> @js.Value) -> @js.Value = fn(f) {
    make_mock_ws_ctor(f)
  }
  @js.globalThis.set_with_string("WebSocket", make_ctor(mock_ws))
  @js.globalThis.set_with_string(
    "location",
    @js.Value::from_json({ "host": "relay.test", "protocol": "https:" }),
  )
  let channel = ChannelId::Remote("ws-connect-transport-test")
  defer {
    ws_close(channel)
    @js.globalThis.set_with_string("WebSocket", previous_ws)
    @js.globalThis.set_with_string("location", previous_loc)
  }
  ws_connect("ws-connect-transport-test", on_notification=_ => (), on_down=() => {
    ()
  })
  assert_eq(created.length(), 1)
  // Before onopen fires, transport is not live yet.
  assert_eq(current_host_transport(channel), None)
  let ws_a = created[0]
  let _ : @js.Value = ws_a.apply_with_string("onopen", [
    @js.Object::new().to_value(),
  ])
  guard current_host_transport(channel) is Some(WebSocket(id=id_a)) else {
    fail("expected live WebSocket transport id after onopen")
  }
  // Repeated reads on the same live socket preserve the exact transport id.
  assert_eq(current_host_transport(channel), Some(WebSocket(id=id_a)))
  // Closing removes the entry and clears callbacks on the retired socket.
  ws_close(channel)
  assert_eq(current_host_transport(channel), None)
  assert_true((ws_a.get_with_string("onmessage") : @js.Value).is_undefined())
  assert_true((ws_a.get_with_string("onopen") : @js.Value).is_undefined())
  // Reconnecting through ws_connect allocates a strictly newer monotonic id.
  ws_connect("ws-connect-transport-test", on_notification=_ => (), on_down=() => {
    ()
  })
  assert_eq(created.length(), 2)
  let ws_b = created[1]
  let _ : @js.Value = ws_b.apply_with_string("onopen", [
    @js.Object::new().to_value(),
  ])
  guard current_host_transport(channel) is Some(WebSocket(id=id_b)) else {
    fail("expected live replacement WebSocket transport id")
  }
  assert_true(id_b > id_a)
}

///|
// language = javascript
extern "js" fn make_mock_ws_ctor(f : (@js.Value) -> @js.Value) -> @js.Value =
  #| (f) => function MockWebSocket(url) { return f(url); }
