// A JSON-RPC 2.0 client over an arbitrary message Transport.
//
// `Client::run` drives two internal tasks for the lifetime of the connection:
// a reader (`run_message_pump`) that owns `transport.recv` and routes each
// inbound reply to the waiting request's inbox, and a writer (`run_writer`)
// that owns `transport.send`, draining an outbox queue. Every outgoing message
// — a `request`, a `notify`, or the pump's answer to a peer request — is
// enqueued on the outbox, so the reader never blocks on a write (which would
// otherwise deadlock all routing under a backpressured duplex transport) and
// the transport only ever sees one sender.
//
// A `request` allocates a numeric id, registers a one-shot inbox under it,
// enqueues the request, and blocks on that inbox until the reader delivers its
// reply (or the client closes). Because the reader is the only reader, requests
// are fully concurrent and order-independent with no read lock.
//
// Spawn `client.run()` once on a task that outlives the requests (e.g.
// `group.spawn_bg(no_wait=true, () => client.run())`). Closing the client —
// via `close()`, end of stream, a failed send, or cancelling the `run()` task
// — cancels both internal tasks and fails every outstanding and future request
// with `Closed`. This client answers a peer `ping` with an empty result. When
// constructed with `inbound_capacity > 0`, peer notifications and non-ping
// requests are queued for `client.recv()` (returning `None` on close); with the
// default `inbound_capacity = 0`, notifications are dropped and non-ping
// requests receive "method not found". `request` has no built-in deadline — a
// caller that needs one wraps the call in `@async.with_timeout`.

///|
/// The message transport a `Client` speaks over. It owns framing and delivery,
/// exchanging whole JSON-RPC messages. `recv` yields `None` at end of stream.
/// `send` is called only by the writer task (a single sender). Cancellation of
/// the `Client::run` tasks unblocks any in-progress `recv`/`send`.
pub(open) trait Transport {
  /// Send one whole JSON-RPC message to the peer.
  async fn send(Self, Json) -> Unit
  /// Receive the next whole JSON-RPC message, or `None` once the stream ends.
  async fn recv(Self) -> Json?
  /// Optional background loop for transports that supervise their own tasks
  /// (e.g. HTTP POST exchanges). Defaults to a no-op; driven and cancelled
  /// together with the reader and writer inside `Client::run`.
  async fn run_forever(Self) -> Unit = _
}

///|
impl Transport with fn run_forever(_self) {
  ()
}

///|
/// Cap on the outbox so a peer flooding requests (each answered by the reader)
/// cannot grow it without bound while the writer is backpressured. Generous
/// enough that ordinary request/notify traffic never approaches it.
const OutboxCapacity : Int32 = 1024

///|
priv struct RequestDelivery {
  mut started : Bool
  mut cancelled : Bool
}

///|
priv enum Outgoing {
  Message(Json)
  Request(Json, RequestDelivery)
  Wake
}

///|
priv struct IoTasks {
  reader : @async.Task[Unit]
  writer : @async.Task[Unit]
  transport : @async.Task[Unit]
}

///|
/// A JSON-RPC client. Build it with `Client::Client`, run `client.run()` in a
/// background task, then issue `request`/`notify`. Requests may be concurrent;
/// replies are matched by id.
struct Client {
  transport : &Transport
  // One-shot inbox per outstanding request, keyed by its id. The reader delivers
  // each reply's outcome here; the owning request wakes and takes it. Because
  // the reader is the sole reader and MoonBit's async is cooperative, the plain
  // map and counter mutation below never race.
  pending : Map[Int32, @async.Queue[Result[Json, ResponseError]]]
  // Outgoing messages awaiting the writer, bounded (see OutboxCapacity) so a
  // flooding peer cannot grow it without bound. request/notify block when it is
  // full (natural backpressure); the reader's peer-request auto-replies are
  // dropped when full (see try_enqueue) so routing never blocks. The writer is
  // the only task that touches the wire.
  outbox : @async.Queue[Outgoing]
  // One cancellation per abandoned request that reached the transport. Kept
  // outside the bounded data queue so backpressure cannot drop cancellations.
  cancellations : Map[Int32, Unit]
  mut next_id : Int32
  // Set once the client is closing (EOF, a failed send, or a cancelled task);
  // later requests fail fast with `Closed`, and both tasks return.
  mut closed : Bool
  // Reader, writer, and optional transport tasks owned by `run()`. Installed
  // while `run()` is active so `close()` immediately unblocks any parked I/O.
  mut io : IoTasks?
  // Optional bounded queue for peer-initiated notifications and non-ping
  // requests, enabled when `inbound_capacity > 0`. Closed with `clear=true` on
  // `Client::close()`.
  inbound : @async.Queue[Message]?
  // Peer messages put on `inbound` so far; see `inbound_count`.
  mut inbound_count : Int64
  // Closed once in `Client::close()` to wake every `wait_closed()` caller.
  closed_signal : @async.Queue[Unit]
}

///|
/// Build a client over `transport`. Pure setup — no I/O and no background task.
/// The caller must spawn `run()` before issuing requests (see the module
/// comment). Set `inbound_capacity > 0` to receive peer notifications and
/// non-ping requests through `Client::recv()`. Closing the client makes
/// in-flight and later requests fail with `Closed`.
pub fn[T : Transport] Client::Client(
  transport : T,
  inbound_capacity~ : Int32 = 0,
) -> Client {
  let inbound : @async.Queue[Message]? = if inbound_capacity > 0 {
    Some(Queue(kind=Blocking(inbound_capacity)))
  } else {
    None
  }
  {
    transport: transport as &Transport,
    pending: Map([]),
    outbox: Queue(kind=Blocking(OutboxCapacity)),
    cancellations: Map([]),
    next_id: 1,
    closed: false,
    io: None,
    inbound,
    inbound_count: 0L,
    closed_signal: Queue(kind=Unbounded),
  }
}

///|
/// Issue a request and await its result. Concurrency-safe and order-independent:
/// many requests may be outstanding at once, and each reply is routed to its
/// request by id by the reader. Requires a running `client.run()`. Raises
/// `ResponseError::Failed` on a JSON-RPC error reply, or
/// `ResponseError::Closed` if the client closes before the reply arrives.
/// With `cancel_on_exit`, abandoning an outstanding request queues an MCP-style
/// cancellation notification. Transports may translate it into stream closure.
pub async fn Client::request(
  self : Client,
  method_~ : String,
  params~ : Json,
  cancel_on_exit~ : Bool = false,
) -> Json {
  guard !self.closed else { raise Closed }
  let id = self.next_id
  self.next_id += 1
  let inbox : @async.Queue[Result[Json, ResponseError]] = Queue(kind=Unbounded)
  self.pending.set(id, inbox)
  defer self.pending.remove(id)
  let mut completed = false
  let delivery : RequestDelivery = { started: false, cancelled: false, }
  defer (if cancel_on_exit && !completed && !self.closed {
    delivery.cancelled = true
    if delivery.started {
      self.cancellations[id] = ()
      // A full outbox already guarantees that the writer will wake. The token
      // carries no cancellation data, so failure to enqueue it loses nothing.
      (self.outbox.try_put(Wake) catch { _ => false }) |> ignore
    }
  })
  // Register the inbox before enqueuing so a concurrent close still delivers
  // `Closed` here rather than leaving us to block forever.
  self.outbox.put(Request(build_request(id, method_, params), delivery)) catch {
    _ => ()
  }
  let result = inbox.get()
  completed = true
  result.unwrap_or_error()
}

///|
/// Send a notification (no reply expected). Like `request`, it enqueues on the
/// outbox and so may block if the outbox is full (the writer is backpressured).
pub async fn Client::notify(
  self : Client,
  method_~ : String,
  params~ : Json,
) -> Unit {
  guard !self.closed else { return }
  self.enqueue(build_notification(method_, params))
}

///|
/// Receive the next peer-initiated notification or non-ping request, or `None`
/// once the client has closed. Requires constructing the client with
/// `inbound_capacity > 0`; otherwise waits until the client closes and returns
/// `None`.
pub async fn Client::recv(self : Client) -> Message? {
  match self.inbound {
    Some(queue) =>
      Some(queue.get()) catch {
        Closed => None
        error => raise error
      }
    None => {
      self.wait_closed()
      None
    }
  }
}

///|
/// How many peer messages have been made available to `recv` so far.
///
/// A reply goes straight to its waiting `request`, so it can overtake
/// notifications the peer sent before it. A caller for which that order
/// matters reads this count when the reply arrives and finishes that many
/// received messages first.
pub fn Client::inbound_count(self : Client) -> Int64 {
  self.inbound_count
}

///|
async fn Client::deliver(
  self : Client,
  queue : @async.Queue[Message],
  message : Message,
) -> Unit {
  queue.put(message) catch {
    // Closed: the client is shutting down and nobody will receive this.
    _ => return
  }
  self.inbound_count += 1
}

///|
/// Wait until the client closes (for any reason: peer EOF, transport error, or
/// local `close()`). Returns immediately if already closed.
pub async fn Client::wait_closed(self : Client) -> Unit {
  if self.closed {
    return
  }
  ignore(self.closed_signal.get()) catch {
    Closed => ()
    error => raise error
  }
}

///|
/// Answer a peer-initiated request with a successful result. Uses the client's
/// bounded outbox, so it may wait for writer backpressure but never writes
/// concurrently with another client task.
pub async fn Client::respond(
  self : Client,
  request : Request,
  result : Json,
) -> Unit {
  guard !self.closed else { return }
  self.enqueue(build_success_reply(request.id, result))
}

///|
/// Answer a peer-initiated request with a JSON-RPC error.
pub async fn Client::respond_error(
  self : Client,
  request : Request,
  code~ : Int32,
  message~ : String,
) -> Unit {
  guard !self.closed else { return }
  self.enqueue(build_error_reply(request.id, code, message))
}

///|
/// Enqueue one outgoing request/notification for the writer. Blocks only if the
/// outbox is full (the writer is backpressured); a closed outbox (the client is
/// shutting down) drops the message, since the owning request already fails via
/// its inbox.
async fn Client::enqueue(self : Client, message : Json) -> Unit {
  self.outbox.put(Message(message)) catch {
    _ => ()
  }
}

///|
/// Enqueue a reader-generated reply (a peer-request answer) without ever
/// blocking the reader: if the outbox is full (a flooding peer) or closed, drop
/// it. This keeps routing live and the outbox bounded.
fn Client::try_enqueue(self : Client, message : Json) -> Unit {
  (self.outbox.try_put(Message(message)) catch { _ => false }) |> ignore
}

///|
/// Run the client's reader and writer tasks until the transport ends, the
/// client is closed, or this task is cancelled. Spawn once on a task that
/// outlives the requests (e.g. `group.spawn_bg(no_wait=true, () => client.run())`).
///
/// Closes the client on every exit — end of stream, a failed send, or
/// cancellation — and waits for both internal tasks to stop before returning,
/// so a caller's `defer` can safely close underlying pipe or socket handles
/// once `run()` exits.
pub async fn Client::run(self : Client) -> Unit {
  if self.closed {
    return
  }
  defer {
    self.io = None
    self.close()
  }
  @async.with_task_group(io => {
    let transport = io.spawn(no_wait=true, allow_failure=true, () => {
      errdefer self.close()
      self.transport.run_forever()
    })
    let reader = io.spawn(allow_failure=true, () => self.run_message_pump())
    let writer = io.spawn(allow_failure=true, () => self.run_writer())
    self.io = Some({ reader, writer, transport, })
    if self.closed {
      reader.cancel()
      writer.cancel()
      transport.cancel()
    }
  })
}

///|
/// The writer task: the sole caller of `transport.send`, draining the outbox
/// until the client closes. A failed send closes the client (so a request never
/// waits on a reply to a message that could not be sent).
async fn Client::run_writer(self : Client) -> Unit {
  defer self.close()
  while !self.closed {
    // Snapshot before suspending: another request can cancel during send.
    let cancelled = self.cancellations.keys().to_array()
    for id in cancelled {
      self.cancellations.remove(id)
      self.transport.send(
        build_notification("notifications/cancelled", { "requestId": Json(id) }),
      ) catch {
        _ => return
      }
    }
    // A cancellation may have arrived while sending the preceding batch.
    if !self.cancellations.is_empty() {
      continue
    }
    let outgoing = self.outbox.get() catch {
      // Outbox closed: the client is shutting down.
      _ => break
    }
    let message = match outgoing {
      Wake => continue
      Message(message) => message
      Request(message, delivery) => {
        // An abandoned request which has not reached the wire needs neither
        // execution nor a cancellation. Never cancel before sending its ID.
        if delivery.cancelled {
          continue
        }
        delivery.started = true
        message
      }
    }
    self.transport.send(message) catch {
      _ => break
    }
  }
}

///|
/// The reader task: owns `transport.recv` and routes each inbound message until
/// the stream ends or the client closes. Closes the client on every exit — end
/// of stream, a transport error, or cancellation — so `is_closed` is always
/// truthful and no request is left hanging.
async fn Client::run_message_pump(self : Client) -> Unit {
  defer self.close()
  while !self.closed {
    if self.route_next() {
      break
    }
  }
}

///|
/// Read and route one inbound message (or, for a batch, each element). Returns
/// `true` once the transport has ended. Cancellation propagates.
async fn Client::route_next(self : Client) -> Bool {
  let message = self.transport.recv() catch { _ => return true }
  guard message is Some(message) else { return true }
  // A non-conformant peer may batch replies in a top-level array; route each so
  // the correlated requests are not left hanging.
  match message {
    Array(items) =>
      for item in items {
        self.dispatch(item)
      }
    _ => self.dispatch(message)
  }
  false
}

///|
/// Act on one classified message: deliver a reply to its request, answer a peer
/// request (via the outbox, never inline on the read path), or run the
/// notification handler.
async fn Client::dispatch(self : Client, message : Json) -> Unit {
  match classify_incoming(message) {
    // Deliver to whichever request owns this id, if any (a stale or unknown id
    // is dropped).
    Reply(reply_id, outcome) =>
      if self.pending.get(reply_id) is Some(target) {
        target.put(outcome)
      }
    IncomingRequest(request) =>
      if request.method_ == "ping" {
        self.try_enqueue(build_success_reply(request.id, Json::empty_object()))
      } else if self.inbound is Some(queue) {
        self.deliver(queue, Request(request))
      } else {
        self.try_enqueue(
          build_error_reply(request.id, MethodNotFound, "Method not found"),
        )
      }
    IncomingNotification(notification) =>
      if self.inbound is Some(queue) {
        self.deliver(queue, Notification(notification))
      }
    Unknown => ()
  }
}

///|
/// Mark the client closed, cancel its active reader/writer/transport tasks,
/// close the outbox and inbound queues, and fail every outstanding request with
/// `Closed`. Idempotent and synchronous, so it is safe to run during
/// cancellation unwind.
pub fn Client::close(self : Client) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  if self.io is Some(io) {
    io.reader.cancel()
    io.writer.cancel()
    io.transport.cancel()
  }
  self.outbox.close()
  if self.inbound is Some(queue) {
    queue.close(error=Closed)
  }
  self.cancellations.clear()
  for _, inbox in self.pending {
    inbox.close(error=Closed)
  }
  self.closed_signal.close(error=Closed)
}
