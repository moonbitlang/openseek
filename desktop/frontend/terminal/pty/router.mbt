// Headless PTY session router, per-opening lifecycle tracker, cumulative ACK
// flow-control coordinator, and zero-update input writer.
//
// Key invariants:
// - Physical transports are explicitly registered under their owning
//   `Connection` (`live_transports`). Incoming notifications (`deliver_output`)
//   only look up live flags and never resurrect a disconnected transport.
// - `sessions` and `pending` are keyed directly by bound `Session` values so
//   two physical transports on the same connection can never cross-claim each
//   other's buffered data even when PTY ids repeat.
// - One `openings` table tracks `Preparing` -> `Sent` -> `Cancelled`, and
//   `claim_opening` / `discard_opening` atomically settle buffered chunks
//   before removing the opening and pruning unclaimed output.
// - `disconnect(connection)` invalidates every transport flag owned by
//   `connection` regardless of whether sessions or writers were already removed.

///|
/// Declarative projection of one active terminal tab into `Router`.
/// `Opening` tabs create a `Waiting` input writer that buffers pre-open
/// keystrokes and promotes in-place to `Running` when `terminal.open` succeeds.
pub(all) enum Route {
  Opening(key~ : String, connection~ : Connection, accepting_input~ : Bool)
  Running(
    key~ : String,
    session~ : Session,
    accepting_input~ : Bool,
    notify_accepted~ : Bool,
  )
}

///|
priv struct BoundTransport {
  connection : Connection
  transport : TransportId
  alive : Ref[Bool]
}

///|
priv enum Opening {
  /// Registered before an async handshake (`connect_cloud`) completes.
  Preparing(Connection)
  /// Bound to a live physical transport with `terminal.open` sent.
  Sent(BoundTransport)
  /// Cancelled after `terminal.open` was sent; waiting for a late reply to
  /// close the orphaned PTY on its exact original transport.
  Cancelled(BoundTransport)
}

///|
priv struct SessionEntry {
  key : String
  alive : Ref[Bool]
  on_output : (String, String, () -> Unit) -> Unit
}

///|
priv struct PendingChunk {
  sequence : Int32
  data : String
  alive : Ref[Bool]
}

///|
priv enum WriterPhase {
  Waiting(Connection)
  Running(Session, Ref[Bool])
}

///|
priv struct InputWriter {
  mut phase : WriterPhase
  mut accepting : Bool
  mut notify_accepted : Bool
  mut queue : InputQueue
}

///|
fn InputWriter::is_alive(self : InputWriter) -> Bool {
  match self.phase {
    Waiting(_) => true
    Running(_, alive) => alive.val
  }
}

///|
fn InputWriter::session_id(self : InputWriter) -> String? {
  match self.phase {
    Waiting(_) => None
    Running(session, _) => Some(session.id)
  }
}

///|
struct Router {
  /// Per-connection table of live physical transport flags. Flipped to `false`
  /// and removed on disconnect so delayed ACKs, closes, and writers from a
  /// dead transport become strict no-ops with zero leaks.
  live_transports : Map[Connection, Map[TransportId, Ref[Bool]]]
  openings : Map[String, Opening]
  sessions : Map[Session, SessionEntry]
  pending : Map[Session, Array[PendingChunk]]
  input_writers : Map[String, InputWriter]
  emit_ack : (Session, Int32) -> Unit
  emit_close : (Session) -> Unit
  emit_input : (
    Session,
    InputBatch,
    (InputWriteFailure?, (@cmd.Cmd) -> Unit) -> Unit,
  ) -> @cmd.Cmd
}

///|
/// Create a standalone router with injectable transport callbacks.
fn Router::new(
  emit_ack~ : (Session, Int32) -> Unit,
  emit_close~ : (Session) -> Unit,
  emit_input~ : (
    Session,
    InputBatch,
    (InputWriteFailure?, (@cmd.Cmd) -> Unit) -> Unit,
  ) -> @cmd.Cmd = fire_input_request,
) -> Router {
  {
    live_transports: Map([]),
    openings: Map([]),
    sessions: Map([]),
    pending: Map([]),
    input_writers: Map([]),
    emit_ack,
    emit_close,
    emit_input,
  }
}

///|
/// Default process-wide PTY router wired directly to the real bridge/Cloud
/// transport operations through the same callback interface as unit tests.
pub let router : Router = Router::new(
  emit_ack=fire_ack_request,
  emit_close=fire_close_request,
)

///|
/// Explicitly register a live physical transport under `connection`.
fn Router::register_transport(
  self : Router,
  connection : Connection,
  transport : TransportId,
) -> Ref[Bool] {
  let per_conn = self.live_transports.get_or_init(connection, () => Map([]))
  per_conn.get_or_init(transport, () => Ref(true))
}

///|
/// Look up an already-live transport flag without creating a new entry.
/// Disconnected transports return `None`, preventing late notifications from
/// resurrecting dead transport flags.
fn Router::lookup_liveness(
  self : Router,
  connection : Connection,
  transport : TransportId,
) -> Ref[Bool]? {
  self.live_transports
  .get(connection)
  .bind(per_conn => per_conn.get(transport))
  .bind(flag => if flag.val { Some(flag) } else { None })
}

///|
fn Router::make_one_shot_ack(
  self : Router,
  session : Session,
  alive : Ref[Bool],
  sequence : Int32,
) -> () -> Unit {
  let done = Ref(false)
  () => {
    if !done.val && alive.val {
      done.val = true
      (self.emit_ack)(session, sequence)
    }
  }
}

///|
fn Router::has_active_opening(
  self : Router,
  connection : Connection,
  transport : TransportId,
) -> Bool {
  for _, entry in self.openings {
    match entry {
      Preparing(owner) if owner == connection => return true
      Sent(bound) if bound.connection == connection &&
        bound.transport == transport &&
        bound.alive.val => return true
      _ => ()
    }
  }
  false
}

///|
fn Router::drop_pending_session(self : Router, session : Session) -> Unit {
  guard self.pending.get(session) is Some(chunks) else { return }
  self.pending.remove(session)
  for chunk in chunks {
    if chunk.alive.val {
      (self.emit_ack)(session, chunk.sequence)
    }
  }
}

///|
fn Router::flush_pending_session(
  self : Router,
  session : Session,
  on_output : (String, () -> Unit) -> Unit,
) -> Unit {
  guard self.pending.get(session) is Some(chunks) else { return }
  self.pending.remove(session)
  for chunk in chunks {
    if chunk.alive.val {
      let ack = self.make_one_shot_ack(session, chunk.alive, chunk.sequence)
      on_output(chunk.data, ack)
    }
  }
}

///|
fn Router::prune_unclaimed(
  self : Router,
  connection : Connection,
  transport : TransportId?,
) -> Unit {
  let stale : Array[Session] = []
  for session, _ in self.pending {
    if session.connection == connection &&
      (transport is None || Some(session.transport) == transport) &&
      !self.has_active_opening(session.connection, session.transport) {
      stale.push(session)
    }
  }
  for session in stale {
    self.drop_pending_session(session)
  }
}

///|
/// Register an opening attempt before any async handshake (`connect_cloud`) or
/// `terminal.open` RPC starts.
fn Router::begin_opening(
  self : Router,
  opening_id~ : String,
  connection~ : Connection,
) -> Unit {
  self.openings[opening_id] = Preparing(connection)
}

///|
/// Bind an opening's physical transport once (right before sending
/// `terminal.open`). Returns `false` if the opening was cancelled, disconnected,
/// or already bound.
fn Router::mark_opening_sending(
  self : Router,
  opening_id~ : String,
  transport~ : TransportId,
) -> Bool {
  guard self.openings.get(opening_id) is Some(Preparing(connection)) else {
    return false
  }
  let alive = self.register_transport(connection, transport)
  guard alive.val else {
    self.openings.remove(opening_id)
    return false
  }
  self.openings[opening_id] = Sent({ connection, transport, alive, })
  true
}

///|
/// If `opening_id` was cancelled after `terminal.open` was sent, close the
/// orphaned PTY on the exact original live transport (refusing mismatched
/// transport overrides) and release its pending chunks. Returns `true` when
/// the opening was already cancelled so the caller skips emitting `Opened`.
fn Router::reap_cancelled_opening(
  self : Router,
  opening_id~ : String,
  session~ : Session,
) -> Bool {
  guard self.openings.get(opening_id) is Some(Cancelled(bound)) else {
    return false
  }
  self.openings.remove(opening_id)
  if bound.alive.val &&
    bound.connection == session.connection &&
    bound.transport == session.transport {
    (self.emit_close)(session)
    self.drop_pending_session(session)
  }
  true
}

///|
/// Atomically flush buffered output for `session`, mark `opening_id` complete,
/// and prune remaining unclaimed output on that transport if no other openings
/// remain.
pub fn Router::claim_opening(
  self : Router,
  opening_id~ : String,
  session~ : Session,
  on_output~ : (String, () -> Unit) -> Unit,
) -> Unit {
  self.flush_pending_session(session, on_output)
  self.openings.remove(opening_id)
  self.prune_unclaimed(session.connection, Some(session.transport))
}

///|
/// Atomically drop and ACK buffered output for an early-exited or abandoned
/// session, mark `opening_id` complete, and prune remaining unclaimed output.
pub fn Router::discard_opening(
  self : Router,
  opening_id~ : String,
  session~ : Session,
) -> Unit {
  self.drop_pending_session(session)
  self.openings.remove(opening_id)
  self.prune_unclaimed(session.connection, Some(session.transport))
}

///|
/// Reject/fail an active opening and release unclaimed pending chunks if no
/// other openings remain on that connection/transport.
fn Router::reject_opening(self : Router, opening_id~ : String) -> Unit {
  guard self.openings.get(opening_id) is Some(entry) else { return }
  self.openings.remove(opening_id)
  match entry {
    Preparing(connection) => self.prune_unclaimed(connection, None)
    Sent(bound) => self.prune_unclaimed(bound.connection, Some(bound.transport))
    Cancelled(_) => ()
  }
}

///|
/// Cancel an active opening.
///
/// - If `terminal.open` has not been sent yet (`Preparing`), drops the opening
///   so `mark_opening_sending` aborts before sending.
/// - If `terminal.open` was already sent (`Sent`), transitions to `Cancelled`
///   bound to the exact original transport so a late reply closes the orphan.
fn Router::cancel_opening(self : Router, opening_id~ : String) -> Unit {
  guard self.openings.get(opening_id) is Some(entry) else { return }
  match entry {
    Preparing(connection) => {
      self.openings.remove(opening_id)
      self.prune_unclaimed(connection, None)
    }
    Sent(bound) => {
      if bound.alive.val {
        self.openings[opening_id] = Cancelled(bound)
      } else {
        self.openings.remove(opening_id)
      }
      self.prune_unclaimed(bound.connection, Some(bound.transport))
    }
    Cancelled(_) => ()
  }
}

///|
/// Cancel a tracked opening inside a Rabbita command (called on `TabClosed` or
/// `retire_missing_session`).
pub fn cancel_opening(opening_id~ : String) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => router.cancel_opening(opening_id~))
}

///|
/// Route one incoming PTY output chunk. Never resurrects a disconnected
/// transport's liveness flag.
fn Router::deliver_output(
  self : Router,
  session~ : Session,
  sequence~ : Int32,
  data~ : String,
) -> Unit {
  if self.sessions.get(session) is Some(entry) && entry.alive.val {
    let ack = self.make_one_shot_ack(session, entry.alive, sequence)
    (entry.on_output)(entry.key, data, ack)
    return
  }
  // Only already-registered live transports may buffer pending output; a late
  // notification from a disconnected transport is silently ignored without
  // creating a fresh liveness entry.
  guard self.lookup_liveness(session.connection, session.transport)
    is Some(alive) else {
    // If an unclaimed output arrives on a brand-new live transport with no
    // sessions/openings registered yet, ACK once without leaking a flag.
    if session.connection.current_transport() == Some(session.transport) {
      (self.emit_ack)(session, sequence)
    }
    return
  }
  if self.has_active_opening(session.connection, session.transport) {
    let chunks = self.pending.get(session).unwrap_or([])
    chunks.push({ sequence, data, alive, })
    self.pending[session] = chunks
  } else {
    (self.emit_ack)(session, sequence)
  }
}

///|
/// Drop and ACK buffered output for an unclaimed PTY id on `connection`
/// (scoped to `transport` when known).
pub fn Router::drop_pending(
  self : Router,
  connection~ : Connection,
  transport? : TransportId,
  id~ : String,
) -> Unit {
  let matching : Array[Session] = []
  for session, _ in self.pending {
    if session.matches(connection~, id~, transport?) {
      matching.push(session)
    }
  }
  for session in matching {
    self.drop_pending_session(session)
  }
}

///|
/// Retire a single physical transport (or every transport owned by `connection`
/// when `transport` is omitted). Flips all matching liveness flags to `false`
/// regardless of whether sessions or writers were already removed, so delayed
/// ACKs, closes, and writers become strict no-ops with zero table leaks.
pub fn Router::disconnect(
  self : Router,
  connection : Connection,
  transport? : TransportId,
) -> Unit {
  match transport {
    Some(tid) =>
      if self.live_transports.get(connection) is Some(per_conn) {
        if per_conn.get(tid) is Some(flag) {
          flag.val = false
          per_conn.remove(tid)
        }
        if per_conn.is_empty() {
          self.live_transports.remove(connection)
        }
      }
    None =>
      if self.live_transports.get(connection) is Some(per_conn) {
        for _, flag in per_conn {
          flag.val = false
        }
        self.live_transports.remove(connection)
      }
  }
  let matches_transport = (owner : Connection, tid : TransportId) => {
    owner == connection && (transport is None || transport == Some(tid))
  }
  self.openings.retain((_, entry) => {
    match entry {
      Preparing(owner) => !(owner == connection && transport is None)
      Sent(bound) | Cancelled(bound) =>
        !matches_transport(bound.connection, bound.transport)
    }
  })
  self.sessions.retain((session, _) => {
    !matches_transport(session.connection, session.transport)
  })
  self.pending.retain((session, _) => {
    !matches_transport(session.connection, session.transport)
  })
  self.input_writers.retain((_, writer) => {
    let should_drop = match writer.phase {
      Waiting(owner) => owner == connection && transport is None
      Running(session, _) =>
        matches_transport(session.connection, session.transport)
    }
    if should_drop {
      writer.accepting = false
      false
    } else {
      true
    }
  })
}

///|
/// Project state-owned active routes into the router. Preserves each tab's
/// single `InputWriter` across `Opening` -> `Running` promotion and unrelated
/// refreshes so pre-open input, interactive keystrokes, and hidden terminal
/// responses all share one FIFO queue without concurrent writers.
pub fn Router::sync_routes(
  self : Router,
  routes~ : Array[Route],
  send~ : (@cmd.Cmd) -> Unit,
  on_output~ : (String, String, () -> Unit) -> Unit,
  on_paused~ : (String, String?, InputWriteFailure) -> @cmd.Cmd,
) -> Unit {
  self.sessions.clear()
  let desired : Map[String, Route] = Map([])
  for route in routes {
    match route {
      Opening(key~, ..) => desired[key] = route
      Running(key~, session~, ..) => {
        let alive = self.register_transport(
          session.connection,
          session.transport,
        )
        self.sessions[session] = { key, alive, on_output, }
        desired[key] = route
      }
    }
  }
  self.input_writers.retain((key, writer) => {
    let keep = match desired.get(key) {
      Some(Opening(connection~, ..)) =>
        writer.phase is Waiting(existing) && existing == connection
      Some(Running(session~, ..)) =>
        match writer.phase {
          Waiting(existing) => existing == session.connection
          Running(existing, alive) => alive.val && existing == session
        }
      None => false
    }
    if !keep {
      writer.accepting = false
    }
    keep
  })
  for route in routes {
    match route {
      Opening(key~, connection~, accepting_input~) =>
        match self.input_writers.get(key) {
          Some(existing) =>
            existing.accepting = accepting_input &&
              existing.queue.failure is None
          None =>
            self.input_writers[key] = {
              phase: Waiting(connection),
              accepting: accepting_input,
              notify_accepted: false,
              queue: InputQueue::empty(),
            }
        }
      Running(key~, session~, accepting_input~, notify_accepted~) => {
        let alive = self.register_transport(
          session.connection,
          session.transport,
        )
        match self.input_writers.get(key) {
          Some(existing) => {
            existing.accepting = accepting_input &&
              existing.queue.failure is None
            existing.notify_accepted = notify_accepted
            if existing.phase is Waiting(_) {
              existing.phase = Running(session, alive)
              if existing.queue.failure is None {
                self.pump_input_writer(key, existing, send, on_paused)
              }
            }
          }
          None =>
            self.input_writers[key] = {
              phase: Running(session, alive),
              accepting: accepting_input,
              notify_accepted,
              queue: InputQueue::empty(),
            }
        }
      }
    }
  }
  let stale : Array[Session] = []
  for session, _ in self.pending {
    if !self.has_active_opening(session.connection, session.transport) {
      stale.push(session)
    }
  }
  for session in stale {
    self.drop_pending_session(session)
  }
}

///|
fn Router::pump_input_writer(
  self : Router,
  key : String,
  writer : InputWriter,
  send : (@cmd.Cmd) -> Unit,
  on_paused : (String, String?, InputWriteFailure) -> @cmd.Cmd,
) -> Unit {
  guard writer.phase is Running(session, alive) && alive.val else { return }
  guard writer.queue.take_next_batch() is Some((batch, next_queue)) else {
    return
  }
  writer.queue = next_queue
  send(
    (self.emit_input)(session, batch, (failure, next_send) => {
      self.settle_input(
        key~,
        writer~,
        token=batch.token,
        failure~,
        send=next_send,
        on_paused~,
      )
    }),
  )
}

///|
/// Settle one in-flight input batch. Synchronously stops accepting new input
/// on failure/connection-loss/overflow before dispatching `on_paused`.
fn Router::settle_input(
  self : Router,
  key~ : String,
  writer~ : InputWriter,
  token~ : String,
  failure~ : InputWriteFailure?,
  send~ : (@cmd.Cmd) -> Unit,
  on_paused~ : (String, String?, InputWriteFailure) -> @cmd.Cmd,
) -> Unit {
  guard writer.phase is Running(session, alive) &&
    alive.val &&
    self.input_writers.get(key) is Some(current) &&
    physical_equal(current, writer) &&
    writer.queue.active is Some(active) &&
    active.token == token else {
    return
  }
  writer.queue = writer.queue.clear_active()
  match failure {
    None =>
      if writer.queue.failure is None {
        self.pump_input_writer(key, writer, send, on_paused)
      }
    Some(ConnectionLost) =>
      if writer.queue.failure is None {
        writer.accepting = false
        writer.queue = writer.queue.pause_reconnecting()
        send(on_paused(key, Some(session.id), ConnectionLost))
      }
    Some(failure) =>
      if writer.queue.failure is None {
        writer.accepting = false
        let reason = match failure {
          WriteFailed(message) => message
          BufferLimitExceeded => "buffer limit exceeded"
          ConnectionLost => ""
        }
        writer.queue = writer.queue.pause_failed(reason)
        send(on_paused(key, Some(session.id), failure))
      }
  }
}

///|
/// Route one keystroke or binary sequence through the tab's single headless
/// `InputWriter` (from opening through running), bypassing the Rabbita root
/// update loop completely. Only semantic pause or one-shot post-reconnect
/// acceptance notifications emit commands back to the UI state machine.
pub fn Router::dispatch_input(
  self : Router,
  key~ : String,
  data~ : String,
  binary~ : Bool,
  send~ : (@cmd.Cmd) -> Unit,
  on_paused~ : (String, String?, InputWriteFailure) -> @cmd.Cmd,
  on_accepted~ : (Connection) -> @cmd.Cmd,
) -> Unit {
  guard !data.is_empty() else { return }
  guard self.input_writers.get(key) is Some(writer) else { return }
  guard writer.is_alive() && writer.accepting && writer.queue.failure is None else {
    return
  }
  try writer.queue.enqueue(data, binary~) catch {
    failure => {
      writer.accepting = false
      writer.queue = writer.queue.pause_failed(
        "buffer limit exceeded",
        keep_active=true,
      )
      send(on_paused(key, writer.session_id(), failure))
    }
  } noraise {
    next_queue => {
      writer.queue = next_queue
      if writer.phase is Running(session, _) {
        if writer.notify_accepted {
          writer.notify_accepted = false
          send(on_accepted(session.connection))
        }
        self.pump_input_writer(key, writer, send, on_paused)
      }
    }
  }
}

///|
/// Deliver one incoming Host PTY output chunk through `router`. Captures the
/// channel's physical `HostTransport` synchronously when the command is built
/// (at notification arrival), so replacing the socket before the command runs
/// cannot misattribute the chunk or ACK onto the replacement socket.
pub fn deliver_host_output(
  channel~ : @interop.ChannelId,
  id~ : String,
  sequence~ : Int32,
  data~ : String,
) -> @cmd.Cmd {
  guard @interop.current_host_transport(channel) is Some(host_transport) else {
    return @cmd.none
  }
  deliver_session_output(
    session={
      connection: Host(channel),
      transport: TransportId::Host(host_transport),
      id,
    },
    sequence~,
    data~,
  )
}

///|
fn deliver_session_output(
  session~ : Session,
  sequence~ : Int32,
  data~ : String,
) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => router.deliver_output(session~, sequence~, data~))
}
