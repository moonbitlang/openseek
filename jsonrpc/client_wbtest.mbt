// Round-trip tests over in-memory transports (queues), so the client is
// exercised with no framing and no process.

///|
/// A `Transport` backed by two queues: `inbound` carries peer->client messages
/// the client reads, `outbound` collects client->peer messages the fake peer
/// reads.
struct FakeTransport {
  inbound : @async.Queue[Json]
  outbound : @async.Queue[Json]
}

///|
impl Transport for FakeTransport with fn send(self, message) {
  self.outbound.put(message)
}

///|
impl Transport for FakeTransport with fn recv(self) {
  Some(self.inbound.get()) catch {
    _ => None
  }
}

///|
fn new_transport() -> FakeTransport {
  { inbound: Queue(kind=Unbounded), outbound: Queue(kind=Unbounded), }
}

///|
/// A `Transport` whose `send` always fails and whose `recv` blocks until
/// cancelled, to exercise the close-on-send path and reader wake-up.
struct SendFailTransport {
  inbound : @async.Queue[Json]
}

///|
impl Transport for SendFailTransport with fn send(self, _message) {
  ignore(self.inbound)
  fail("send failed")
}

///|
impl Transport for SendFailTransport with fn recv(self) {
  Some(self.inbound.get()) catch {
    _ => None
  }
}

///|
/// Spawn the client's reader/writer runner task.
fn spawn_client(group : @async.TaskGroup, client : Client) -> Unit {
  group.spawn_bg(no_wait=true, allow_failure=true, () => client.run())
}

///|
/// The client most tests below start from: a queue transport plus the two
/// standing tasks (reader and writer) the client requires, spawned on `group`.
/// Tests that must install a handler before the reader starts, or that own the
/// pump handle themselves, build their client inline instead.
fn new_client(group : @async.TaskGroup) -> (FakeTransport, Client) {
  let transport = new_transport()
  let client = Client::Client(transport)
  spawn_client(group, client)
  (transport, client)
}

///|
/// The raw id of a request, or `Null` if it somehow has none.
fn id_of(request : Json) -> Json {
  match request {
    { "id": id, .. } => id
    _ => null
  }
}

///|
/// Build a success reply echoing a request's id, tagging the result with the
/// request's method so a test can tell replies apart regardless of order.
fn reply_for(request : Json) -> Json {
  let method_ = match request {
    { "method": String(method_), .. } => method_
    _ => ""
  }
  { "jsonrpc": "2.0", "id": id_of(request), "result": { "method": method_ } }
}

///|
/// Build a JSON-RPC error reply echoing a request's id.
fn error_for(request : Json, code : Int32, message : String) -> Json {
  {
    "jsonrpc": "2.0",
    "id": id_of(request),
    "error": { "code": Json(code.to_double()), "message": message },
  }
}

///|
/// Issue a request expected to fail, rendering the outcome as a comparable
/// string — so an unexpected success is a readable assertion rather than a
/// hang. Cancellation signals propagate past these ordinary error handlers.
async fn request_outcome(client : Client, method_ : String) -> String {
  try {
    client.request(method_~, params=Json::empty_object()) |> ignore
    "no error raised"
  } catch {
    Failed(code~, message~, data=_) => "failed \{code} \{message}"
    Closed => "closed"
    _ => "other error"
  }
}

///|
async test "concurrent requests each get their own reply even when answered out of order" {
  @async.with_task_group(group => {
    let (transport, client) = new_client(group)
    // Fake peer: take both requests, then answer them in reverse arrival order.
    group.spawn_bg(no_wait=true, allow_failure=true, () => {
      let first_seen = transport.outbound.get()
      let second_seen = transport.outbound.get()
      transport.inbound.put(reply_for(second_seen))
      transport.inbound.put(reply_for(first_seen))
    })
    let first = group.spawn(() => {
      client.request(method_="first", params=Json::empty_object())
    })
    let second = group.spawn(() => {
      client.request(method_="second", params=Json::empty_object())
    })
    assert_true(first.wait() is { "method": "first", .. })
    assert_true(second.wait() is { "method": "second", .. })
  })
}

///|
/// Regression guard: with several requests outstanding and only one answered,
/// the answered request's reply must come back promptly (no read-lock starving).
async test "a delivered reply never waits behind other outstanding requests" {
  @async.with_task_group(group => {
    let (transport, client) = new_client(group)
    group.spawn_bg(no_wait=true, allow_failure=true, () => {
      client.request(method_="first", params=null) |> ignore
    })
    group.spawn_bg(no_wait=true, allow_failure=true, () => {
      client.request(method_="second", params=null) |> ignore
    })
    let third = group.spawn(() => client.request(method_="third", params=null))
    let mut third_request = null
    for _ in 0..<3 {
      let sent = transport.outbound.get()
      if sent is { "method": "third", .. } {
        third_request = sent
      }
    }
    transport.inbound.put(reply_for(third_request))
    assert_true(third.wait() is { "method": "third", .. })
  })
}

///|
async test "a request raises Failed on a JSON-RPC error reply" {
  @async.with_task_group(group => {
    let (transport, client) = new_client(group)
    group.spawn_bg(no_wait=true, allow_failure=true, () => {
      transport.inbound.put(error_for(transport.outbound.get(), -32601, "nope"))
    })
    let outcome = request_outcome(client, "tools/call")
    assert_eq(outcome, "failed -32601 nope")
  })
}

///|
/// A malformed peer that puts both `result` and `error` in one reply: the error
/// must win so a failure is never masked as success.
async test "a reply with both result and error surfaces the error" {
  @async.with_task_group(group => {
    let (transport, client) = new_client(group)
    group.spawn_bg(no_wait=true, allow_failure=true, () => {
      let request = transport.outbound.get()
      transport.inbound.put({
        "jsonrpc": "2.0",
        "id": id_of(request),
        "result": { "ignored": true },
        "error": { "code": -32000, "message": "both" },
      })
    })
    let outcome = request_outcome(client, "x")
    assert_eq(outcome, "failed -32000 both")
  })
}

///|
/// A reply carrying `error: null` next to a result is a success, not a failure.
async test "a reply with a null error alongside a result succeeds" {
  @async.with_task_group(group => {
    let (transport, client) = new_client(group)
    group.spawn_bg(no_wait=true, allow_failure=true, () => {
      let request = transport.outbound.get()
      transport.inbound.put({
        "jsonrpc": "2.0",
        "id": id_of(request),
        "result": { "value": 7 },
        "error": null,
      })
    })
    let result = client.request(method_="probe", params=Json::empty_object())
    assert_true(result is { "value": Number(7, ..), .. })
  })
}

///|
/// A non-conformant peer batching two replies in one array must not wedge the
/// correlated requests.
async test "a batched array reply routes each element" {
  @async.with_task_group(group => {
    let (transport, client) = new_client(group)
    group.spawn_bg(no_wait=true, allow_failure=true, () => {
      let first = transport.outbound.get()
      let second = transport.outbound.get()
      transport.inbound.put([reply_for(first), reply_for(second)])
    })
    let a = group.spawn(() => {
      client.request(method_="a", params=Json::empty_object())
    })
    let b = group.spawn(() => {
      client.request(method_="b", params=Json::empty_object())
    })
    assert_true(a.wait() is { "method": "a", .. })
    assert_true(b.wait() is { "method": "b", .. })
  })
}

///|
async test "peer notifications are delivered by recv" {
  @async.with_task_group(group => {
    let transport = new_transport()
    let client = Client::Client(transport, inbound_capacity=4)
    spawn_client(group, client)
    group.spawn_bg(no_wait=true, allow_failure=true, () => {
      let request = transport.outbound.get()
      transport.inbound.put({
        "jsonrpc": "2.0",
        "method": "notifications/message",
        "params": { "text": "hello" },
      })
      transport.inbound.put(reply_for(request))
    })
    client.request(method_="ping", params=Json::empty_object()) |> ignore
    guard client.recv() is Some(Notification(notification)) else {
      fail("expected a notification")
    }
    assert_eq(notification.method_name(), "notifications/message")
    assert_true(notification.params() is { "text": "hello", .. })
  })
}

///|
/// A stray reply for an id we never issued is dropped, and the client stays
/// usable for the real request.
async test "a reply for an unknown id is dropped and the client stays usable" {
  @async.with_task_group(group => {
    let (transport, client) = new_client(group)
    group.spawn_bg(no_wait=true, allow_failure=true, () => {
      let request = transport.outbound.get()
      transport.inbound.put({
        "jsonrpc": "2.0",
        "id": 9999,
        "result": Json::empty_object(),
      })
      transport.inbound.put(reply_for(request))
    })
    let result = client.request(method_="real", params=Json::empty_object())
    assert_true(result is { "method": "real", .. })
  })
}

///|
/// A peer `ping` request is answered with an empty success (this client serves
/// no other method).
async test "a peer ping is answered with an empty success" {
  @async.with_task_group(group => {
    let (transport, _) = new_client(group)
    transport.inbound.put({ "jsonrpc": "2.0", "id": 42, "method": "ping" })
    let reply = transport.outbound.get()
    assert_true(reply is { "id": Number(42, ..), "result": _, .. })
    assert_true(!(reply is { "error": _, .. }))
  })
}

///|
async test "a peer method has no owner until a request handler is installed" {
  @async.with_task_group(group => {
    let (transport, _) = new_client(group)
    transport.inbound.put({
      "jsonrpc": "2.0",
      "id": 41,
      "method": "item/tool/requestUserInput",
    })
    let reply = transport.outbound.get()
    assert_true(
      reply
      is {
        "id": Number(41, ..),
        "error": {
          "code": Number(-32601, ..),
          "message": "Method not found",
          ..
        },
        ..
      },
    )
  })
}

///|
async test "an accepted peer request can be answered asynchronously" {
  @async.with_task_group(group => {
    let transport = new_transport()
    let client = Client::Client(transport, inbound_capacity=1)
    spawn_client(group, client)
    transport.inbound.put({
      "jsonrpc": "2.0",
      "id": 43,
      "method": "item/commandExecution/requestApproval",
      "params": { "reason": "needs approval" },
    })
    guard client.recv() is Some(Request(request)) else {
      fail("expected a peer request")
    }
    assert_eq(request.method_name(), "item/commandExecution/requestApproval")
    assert_true(request.params() is { "reason": "needs approval", .. })
    client.respond(request, { "decision": "decline" })
    let reply = transport.outbound.get()
    assert_true(
      reply
      is { "id": Number(43, ..), "result": { "decision": "decline", .. }, .. },
    )
  })
}

///|
async test "a full inbound queue applies backpressure without dropping notifications or requests" {
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      let transport = new_transport()
      let client = Client::Client(transport, inbound_capacity=1)
      spawn_client(group, client)
      // Send two notifications and one request into a 1-slot inbound queue;
      // backpressure must preserve all three in order once the consumer drains.
      transport.inbound.put({
        "jsonrpc": "2.0",
        "method": "notifications/first",
        "params": Json::empty_object(),
      })
      transport.inbound.put({
        "jsonrpc": "2.0",
        "method": "notifications/second",
        "params": Json::empty_object(),
      })
      transport.inbound.put({
        "jsonrpc": "2.0",
        "id": 44,
        "method": "item/tool/requestUserInput",
        "params": Json::empty_object(),
      })
      guard client.recv() is Some(Notification(first)) else {
        fail("expected first notification")
      }
      assert_eq(first.method_name(), "notifications/first")
      guard client.recv() is Some(Notification(second)) else {
        fail("expected second notification")
      }
      assert_eq(second.method_name(), "notifications/second")
      guard client.recv() is Some(Request(req)) else {
        fail("expected peer request")
      }
      assert_eq(req.method_name(), "item/tool/requestUserInput")
      client.respond(req, { "ok": true })
      let reply = transport.outbound.get()
      assert_true(
        reply is { "id": Number(44, ..), "result": { "ok": True, .. }, .. },
      )
      assert_false(client.is_closed())
    })
  })
}

///|
async test "a request fails with Closed when the transport ends without a reply" {
  @async.with_task_group(group => {
    let (transport, client) = new_client(group)
    // The peer consumes the request but ends the stream without answering.
    group.spawn_bg(no_wait=true, allow_failure=true, () => {
      transport.outbound.get() |> ignore
      transport.inbound.close()
    })
    let outcome = request_outcome(client, "ping")
    assert_eq(outcome, "closed")
    assert_true(client.is_closed())
  })
}

///|
/// A failed send closes the client and unblocks the parked reader, so `run()`
/// returns and the in-flight request fails with `Closed`.
async test "a failed send closes the client and stops both tasks" {
  @async.with_task_group(group => {
    let client = Client::Client(SendFailTransport::{
      inbound: Queue(kind=Unbounded),
    })
    let runner = group.spawn(() => client.run())
    let outcome = request_outcome(client, "ping")
    assert_eq(outcome, "closed")
    assert_true(client.is_closed())
    runner.wait()
  })
}

///|
/// Regression guard: cancelling the runner must close the client (not leave a
/// zombie whose `is_closed` lies) and fail every in-flight request with `Closed`.
async test "cancelling the reader closes the client and fails in-flight requests" {
  @async.with_task_group(group => {
    let transport = new_transport()
    let client = Client::Client(transport)
    // Reader with nothing to read (peer never answers); writer drains sends.
    let runner = group.spawn(() => client.run())
    let request = group.spawn(() => request_outcome(client, "ping"))
    runner.cancel()
    assert_eq(request.wait(), "closed")
    assert_true(client.is_closed())
  })
}

///|
async test "a request after close raises Closed and notify is a no-op" {
  let transport = new_transport()
  let client = Client::Client(transport)
  client.close()
  assert_true(client.is_closed())
  let outcome = request_outcome(client, "ping")
  assert_eq(outcome, "closed")
  // notify after close must not raise.
  client.notify(
    method_="notifications/initialized",
    params=Json::empty_object(),
  )
}

///|
async test "notify enqueues an id-less message the writer sends" {
  @async.with_task_group(group => {
    let (transport, client) = new_client(group)
    client.notify(
      method_="notifications/initialized",
      params=Json::empty_object(),
    )
    let sent = transport.outbound.get()
    assert_true(sent is { "method": "notifications/initialized", .. })
    assert_true(!(sent is { "id": _, .. }))
  })
}

///|
/// The peer ending the stream wakes `wait_closed()`, preserves notifications
/// buffered before EOF for `recv()` to drain, and then makes `recv()` return
/// `None`.
async test "wait_closed wakes and recv drains buffered notifications before returning None" {
  @async.with_task_group(group => {
    let transport = new_transport()
    let client = Client::Client(transport, inbound_capacity=4)
    let closed = group.spawn(() => client.wait_closed())
    transport.inbound.put({
      "jsonrpc": "2.0",
      "method": "notifications/final",
      "params": { "code": 0 },
    })
    transport.inbound.close()
    client.run_message_pump()
    closed.wait()
    guard client.recv() is Some(Notification(notification)) else {
      fail("expected buffered notification before EOF")
    }
    assert_eq(notification.method_name(), "notifications/final")
    assert_true(client.recv() is None)
  })
}

///|
struct RunFailTransport {
  inbound : @async.Queue[Json]
  outbound : @async.Queue[Json]
}

///|
impl Transport for RunFailTransport with fn send(self, message) {
  self.outbound.put(message)
}

///|
impl Transport for RunFailTransport with fn recv(self) {
  Some(self.inbound.get()) catch {
    _ => None
  }
}

///|
impl Transport for RunFailTransport with fn run_forever(_self) {
  @async.pause()
  fail("background loop failed")
}

///|
/// A failing `Transport::run_forever` must close the client and fail in-flight
/// requests immediately rather than leaving them waiting until an outer timeout.
async test "a failing transport run_forever closes the client and settles requests" {
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      let client = Client::Client(RunFailTransport::{
        inbound: Queue(kind=Unbounded),
        outbound: Queue(kind=Unbounded),
      })
      let runner = group.spawn(() => client.run())
      let outcome = request_outcome(client, "ping")
      assert_eq(outcome, "closed")
      assert_true(client.is_closed())
      runner.wait()
    })
  })
}
