// Headless PTY session router, per-opening lifecycle tracker, cumulative ACK
// flow-control coordinator, and zero-update input writer.
//
// Key invariants:
// - Physical transports are explicitly registered under their owning
//   `Connection` (`live_transports`). Incoming notifications (`deliver_output`)
//   only look up live flags and never resurrect a disconnected transport.
// - `sessions` and `pending` are keyed by `(Connection, TransportId?, String)`
//   so two physical transports on the same connection can never cross-claim
//   each other's buffered data even when PTY ids repeat.
// - `disconnect(connection)` invalidates every transport flag owned by
//   `connection` regardless of whether sessions or writers were already removed.

///|
/// Desired input-writer projection for one live running session.
pub(all) struct InputWriterSpec {
  connection : Connection
  transport : TransportId?
  id : String
  accepting : Bool
}

///|
priv struct OpeningEntry {
  connection : Connection
  mut transport : TransportId?
  mut alive : Ref[Bool]?
  mut sent : Bool
}

///|
priv struct CancelledOpening {
  connection : Connection
  transport : TransportId?
  alive : Ref[Bool]
}

///|
priv struct SessionEntry {
  alive : Ref[Bool]
  on_output : (String, () -> Unit) -> Unit
}

///|
priv struct PendingChunk {
  sequence : Int32
  data : String
  alive : Ref[Bool]
}

///|
priv struct InputWriter {
  connection : Connection
  transport : TransportId?
  id : String
  alive : Ref[Bool]
  mut accepting : Bool
  mut queue : InputQueue
}

///|
struct Router {
  /// Per-connection table of live physical transport flags. Flipped to `false`
  /// and removed on disconnect so delayed ACKs, closes, and writers from a
  /// dead transport become strict no-ops with zero leaks.
  live_transports : Map[Connection, Map[TransportId, Ref[Bool]]]
  /// Fallback liveness flags for connections without a pinned `TransportId`.
  connection_liveness : Map[Connection, Ref[Bool]]
  openings : Map[String, OpeningEntry]
  cancelled_openings : Map[String, CancelledOpening]
  sessions : Map[(Connection, TransportId?, String), SessionEntry]
  pending : Map[(Connection, TransportId?, String), Array[PendingChunk]]
  input_writers : Map[String, InputWriter]
  mut projected_opening_channels : Array[Connection]
  emit_ack : (Connection, TransportId?, String, Int32) -> Unit
  emit_close : (Connection, TransportId?, String) -> Unit
}

///|
/// Create a standalone router with injectable transport callbacks.
fn Router::new(
  emit_ack~ : (Connection, TransportId?, String, Int32) -> Unit,
  emit_close~ : (Connection, TransportId?, String) -> Unit,
) -> Router {
  {
    live_transports: Map([]),
    connection_liveness: Map([]),
    openings: Map([]),
    cancelled_openings: Map([]),
    sessions: Map([]),
    pending: Map([]),
    input_writers: Map([]),
    projected_opening_channels: [],
    emit_ack,
    emit_close,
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
fn Router::register_liveness(
  self : Router,
  connection : Connection,
  transport : TransportId?,
) -> Ref[Bool] {
  match transport {
    Some(tid) => self.register_transport(connection, tid)
    None => self.connection_liveness.get_or_init(connection, () => Ref(true))
  }
}

///|
/// Look up an already-live transport flag without creating a new entry.
/// Disconnected transports return `None`, preventing late notifications from
/// resurrecting dead transport flags.
fn Router::lookup_liveness(
  self : Router,
  connection : Connection,
  transport : TransportId?,
) -> Ref[Bool]? {
  match transport {
    Some(tid) =>
      self.live_transports
      .get(connection)
      .bind(per_conn => per_conn.get(tid))
      .bind(flag => if flag.val { Some(flag) } else { None })
    None =>
      self.connection_liveness
      .get(connection)
      .bind(flag => if flag.val { Some(flag) } else { None })
  }
}

///|
fn Router::make_one_shot_ack(
  self : Router,
  connection : Connection,
  transport : TransportId?,
  alive : Ref[Bool],
  id : String,
  sequence : Int32,
) -> () -> Unit {
  let done = Ref(false)
  () => {
    if !done.val && alive.val {
      done.val = true
      (self.emit_ack)(connection, transport, id, sequence)
    }
  }
}

///|
fn Router::has_active_opening(
  self : Router,
  connection : Connection,
  transport : TransportId?,
) -> Bool {
  if self.projected_opening_channels.contains(connection) {
    return true
  }
  for _, entry in self.openings {
    if entry.connection == connection {
      let alive_ok = match entry.alive {
        Some(flag) => flag.val
        None => true
      }
      let transport_ok = match (entry.transport, transport) {
        (Some(expected), Some(actual)) => expected == actual
        _ => true
      }
      if alive_ok && transport_ok {
        return true
      }
    }
  }
  false
}

///|
fn Router::drop_pending_key(
  self : Router,
  key : (Connection, TransportId?, String),
) -> Unit {
  guard self.pending.get(key) is Some(chunks) else { return }
  self.pending.remove(key)
  for chunk in chunks {
    if chunk.alive.val {
      (self.emit_ack)(key.0, key.1, key.2, chunk.sequence)
    }
  }
}

///|
fn Router::prune_unclaimed(
  self : Router,
  connection : Connection,
  transport : TransportId?,
) -> Unit {
  guard !self.has_active_opening(connection, transport) else { return }
  let stale_pending : Array[(Connection, TransportId?, String)] = []
  for key, _ in self.pending {
    if key.0 == connection &&
      (transport is None || key.1 == transport || key.1 is None) {
      stale_pending.push(key)
    }
  }
  for key in stale_pending {
    self.drop_pending_key(key)
  }
}

///|
/// Register an opening attempt before any async handshake (`connect_cloud`) or
/// `terminal.open` RPC starts.
fn Router::begin_opening(
  self : Router,
  opening_id~ : String,
  connection~ : Connection,
  transport? : TransportId,
) -> Unit {
  let alive : Ref[Bool]? = match transport {
    Some(tid) => Some(self.register_transport(connection, tid))
    None => None
  }
  self.cancelled_openings.remove(opening_id)
  self.openings[opening_id] = {
    connection,
    transport,
    alive,
    sent: transport is Some(_),
  }
}

///|
/// Bind an opening's physical transport once (right before sending
/// `terminal.open`). Returns `false` if the opening was cancelled, disconnected,
/// or already bound to a different physical transport.
fn Router::mark_opening_sending(
  self : Router,
  opening_id~ : String,
  transport? : TransportId,
) -> Bool {
  guard self.openings.get(opening_id) is Some(entry) else { return false }
  match (entry.transport, transport) {
    (Some(existing), Some(next)) if existing != next => return false
    _ => ()
  }
  let bound_transport = match entry.transport {
    Some(_) => entry.transport
    None => transport
  }
  let alive = self.register_liveness(entry.connection, bound_transport)
  guard alive.val else {
    self.openings.remove(opening_id)
    return false
  }
  entry.transport = bound_transport
  entry.alive = Some(alive)
  entry.sent = true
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
  pty_id~ : String,
  resolved_transport? : TransportId,
) -> Bool {
  guard self.cancelled_openings.get(opening_id) is Some(cancelled) else {
    return false
  }
  self.cancelled_openings.remove(opening_id)
  let matches_original = match (cancelled.transport, resolved_transport) {
    (Some(expected), Some(actual)) => expected == actual
    _ => true
  }
  if cancelled.alive.val && matches_original {
    (self.emit_close)(cancelled.connection, cancelled.transport, pty_id)
    self.drop_pending_key((cancelled.connection, cancelled.transport, pty_id))
  }
  true
}

///|
/// Mark a tracked opening complete when the state layer accepts `Opened`.
pub fn Router::complete_opening(self : Router, opening_id~ : String) -> Unit {
  if self.openings.get(opening_id) is Some(entry) {
    self.openings.remove(opening_id)
    self.prune_unclaimed(entry.connection, entry.transport)
  }
}

///|
/// Reject/fail an active opening and release unclaimed pending chunks if no
/// other openings remain on that connection/transport.
fn Router::reject_opening(self : Router, opening_id~ : String) -> Unit {
  if self.openings.get(opening_id) is Some(entry) {
    self.openings.remove(opening_id)
    self.prune_unclaimed(entry.connection, entry.transport)
  } else {
    self.cancelled_openings.remove(opening_id)
  }
}

///|
/// Cancel an active opening.
///
/// - If `terminal.open` has not been sent yet (e.g. awaiting Cloud auth),
///   simply drops the opening so `mark_opening_sending` aborts before sending.
/// - If `terminal.open` was already sent, keeps a tombstone bound to the exact
///   original transport so a late reply closes the orphaned PTY safely.
fn Router::cancel_opening(self : Router, opening_id~ : String) -> Unit {
  guard self.openings.get(opening_id) is Some(entry) else { return }
  self.openings.remove(opening_id)
  if entry.sent {
    let alive = match entry.alive {
      Some(flag) => flag
      None => self.register_liveness(entry.connection, entry.transport)
    }
    if alive.val {
      self.cancelled_openings[opening_id] = {
        connection: entry.connection,
        transport: entry.transport,
        alive,
      }
    }
  }
  self.prune_unclaimed(entry.connection, entry.transport)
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
  connection~ : Connection,
  transport? : TransportId,
  id~ : String,
  sequence~ : Int32,
  data~ : String,
) -> Unit {
  let session_key = (connection, transport, id)
  let matched_session = match self.sessions.get(session_key) {
    Some(session) if session.alive.val => Some((transport, session))
    _ =>
      if transport is Some(_) {
        match self.sessions.get((connection, None, id)) {
          Some(session) if session.alive.val => Some((transport, session))
          _ => None
        }
      } else {
        None
      }
  }
  if matched_session is Some((ack_transport, session)) {
    let ack = self.make_one_shot_ack(
      connection,
      ack_transport,
      session.alive,
      id,
      sequence,
    )
    (session.on_output)(data, ack)
    return
  }
  // Only already-registered live transports may buffer pending output; a late
  // notification from a disconnected transport is silently ignored without
  // creating a fresh liveness entry.
  guard self.lookup_liveness(connection, transport) is Some(alive) else {
    // If an unclaimed output arrives on a brand-new live transport with no
    // sessions/openings registered yet, ACK once without leaking a flag.
    if transport is Some(tid) && connection.current_transport() == Some(tid) {
      (self.emit_ack)(connection, transport, id, sequence)
    }
    return
  }
  if self.has_active_opening(connection, transport) {
    let chunks = self.pending.get(session_key).unwrap_or([])
    chunks.push({ sequence, data, alive, })
    self.pending[session_key] = chunks
  } else {
    (self.emit_ack)(connection, transport, id, sequence)
  }
}

///|
/// Synchronously flush any chunks buffered for `(connection, transport, id)`
/// into `on_output` with one-shot ACK callbacks.
pub fn Router::flush_pending(
  self : Router,
  connection~ : Connection,
  transport? : TransportId,
  id~ : String,
  on_output~ : (String, () -> Unit) -> Unit,
) -> Unit {
  let matching : Array[(Connection, TransportId?, String)] = []
  for key, _ in self.pending {
    if key.0 == connection &&
      key.2 == id &&
      (transport is None || key.1 == transport) {
      matching.push(key)
    }
  }
  for key in matching {
    if self.pending.get(key) is Some(chunks) {
      self.pending.remove(key)
      for chunk in chunks {
        if chunk.alive.val {
          let ack = self.make_one_shot_ack(
            connection,
            key.1,
            chunk.alive,
            id,
            chunk.sequence,
          )
          on_output(chunk.data, ack)
        }
      }
    }
  }
}

///|
/// Drop and ACK buffered output for an unclaimed session on a live transport.
pub fn Router::drop_pending(
  self : Router,
  connection~ : Connection,
  transport? : TransportId,
  id~ : String,
) -> Unit {
  let matching : Array[(Connection, TransportId?, String)] = []
  for key, _ in self.pending {
    if key.0 == connection &&
      key.2 == id &&
      (transport is None || key.1 == transport) {
      matching.push(key)
    }
  }
  for key in matching {
    self.drop_pending_key(key)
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
    Some(tid) => {
      if self.live_transports.get(connection) is Some(per_conn) {
        if per_conn.get(tid) is Some(flag) {
          flag.val = false
          per_conn.remove(tid)
        }
        if per_conn.is_empty() {
          self.live_transports.remove(connection)
        }
      }
      self.openings.retain((_, entry) => {
        !(entry.connection == connection && entry.transport == Some(tid))
      })
      self.cancelled_openings.retain((_, entry) => {
        !(entry.connection == connection && entry.transport == Some(tid))
      })
      self.sessions.retain((key, _) => {
        !(key.0 == connection && key.1 == Some(tid))
      })
      self.pending.retain((key, _) => {
        !(key.0 == connection && key.1 == Some(tid))
      })
      self.input_writers.retain((_, writer) => {
        if writer.connection == connection && writer.transport == Some(tid) {
          writer.accepting = false
          false
        } else {
          true
        }
      })
    }
    None => {
      if self.connection_liveness.get(connection) is Some(flag) {
        flag.val = false
        self.connection_liveness.remove(connection)
      }
      if self.live_transports.get(connection) is Some(per_conn) {
        for _, flag in per_conn {
          flag.val = false
        }
        self.live_transports.remove(connection)
      }
      self.openings.retain((_, entry) => entry.connection != connection)
      self.cancelled_openings.retain((_, entry) => {
        entry.connection != connection
      })
      self.sessions.retain((key, _) => key.0 != connection)
      self.pending.retain((key, _) => key.0 != connection)
      self.projected_opening_channels = self.projected_opening_channels.filter(c => {
        c != connection
      })
      self.input_writers.retain((_, writer) => {
        if writer.connection == connection {
          writer.accepting = false
          false
        } else {
          true
        }
      })
    }
  }
}

///|
/// Project state-owned session bindings, opening channels, and input writers
/// into the router. Preserves live `InputWriter` instances in-place across
/// unrelated refreshes so in-flight writes keep their exact
/// `(connection, transport, id)` identity.
pub fn Router::sync_routes(
  self : Router,
  sessions~ : Map[
    (Connection, TransportId?, String),
    (String, (String, () -> Unit) -> Unit),
  ],
  opening_channels~ : Array[Connection],
  input_writers~ : Map[String, InputWriterSpec],
) -> Unit {
  self.sessions.clear()
  for key, spec in sessions {
    let (_, on_output) = spec
    let alive = self.register_liveness(key.0, key.1)
    self.sessions[key] = { alive, on_output, }
  }
  self.projected_opening_channels = opening_channels
  self.input_writers.retain((key, writer) => {
    match input_writers.get(key) {
      Some(spec) =>
        writer.alive.val &&
        writer.connection == spec.connection &&
        writer.transport == spec.transport &&
        writer.id == spec.id
      None => {
        writer.accepting = false
        false
      }
    }
  })
  for key, spec in input_writers {
    match self.input_writers.get(key) {
      Some(existing) if existing.alive.val &&
        existing.connection == spec.connection &&
        existing.transport == spec.transport &&
        existing.id == spec.id =>
        existing.accepting = spec.accepting && existing.queue.failure is None
      _ => {
        let alive = self.register_liveness(spec.connection, spec.transport)
        self.input_writers[key] = {
          connection: spec.connection,
          transport: spec.transport,
          id: spec.id,
          alive,
          accepting: spec.accepting,
          queue: InputQueue::empty(),
        }
      }
    }
  }
  let stale : Array[(Connection, TransportId?, String)] = []
  for key, _ in self.pending {
    if !self.has_active_opening(key.0, key.1) {
      stale.push(key)
    }
  }
  for key in stale {
    self.drop_pending_key(key)
  }
}

///|
fn Router::pump_input_writer(
  self : Router,
  key : String,
  writer : InputWriter,
  send : (@cmd.Cmd) -> Unit,
  on_paused : (String, String, InputWriteFailure) -> @cmd.Cmd,
  write_cmd? : (
    Router,
    String,
    InputWriter,
    InputBatch,
    (String, String, InputWriteFailure) -> @cmd.Cmd,
  ) -> @cmd.Cmd,
) -> Unit {
  guard writer.alive.val else { return }
  guard writer.queue.take_next_batch() is Some((batch, next_queue)) else {
    return
  }
  writer.queue = next_queue
  let build = write_cmd.unwrap_or(default_input_write_cmd)
  send(build(self, key, writer, batch, on_paused))
}

///|
fn default_input_write_cmd(
  host : Router,
  key : String,
  writer : InputWriter,
  batch : InputBatch,
  on_paused : (String, String, InputWriteFailure) -> @cmd.Cmd,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result = writer.connection.write_input(
        transport?=writer.transport,
        id=writer.id,
        chunk=batch.chunk,
      )
      host.settle_input(
        key~,
        writer~,
        token=batch.token,
        result~,
        send=cmd => scheduler.add(cmd),
        on_paused~,
      )
    })
    |> ignore
  })
}

///|
/// Settle one in-flight input batch. Synchronously stops accepting new input
/// on failure/connection-loss/overflow before dispatching `on_paused`.
fn Router::settle_input(
  self : Router,
  key~ : String,
  writer~ : InputWriter,
  token~ : String,
  result~ : Result[Unit, InputWriteFailure],
  send~ : (@cmd.Cmd) -> Unit,
  on_paused~ : (String, String, InputWriteFailure) -> @cmd.Cmd,
  write_cmd? : (
    Router,
    String,
    InputWriter,
    InputBatch,
    (String, String, InputWriteFailure) -> @cmd.Cmd,
  ) -> @cmd.Cmd,
) -> Unit {
  guard writer.alive.val &&
    self.input_writers.get(key) is Some(current) &&
    physical_equal(current, writer) &&
    writer.queue.active is Some(active) &&
    active.token == token else {
    return
  }
  writer.queue = writer.queue.clear_active()
  match result {
    Ok(_) =>
      if writer.queue.failure is None {
        self.pump_input_writer(key, writer, send, on_paused, write_cmd?)
      }
    Err(ConnectionLost) =>
      if writer.queue.failure is None {
        writer.accepting = false
        writer.queue = writer.queue.pause_reconnecting()
        send(on_paused(key, writer.id, ConnectionLost))
      }
    Err(failure) =>
      if writer.queue.failure is None {
        writer.accepting = false
        let reason = match failure {
          WriteFailed(message) => message
          BufferLimitExceeded => "buffer limit exceeded"
          ConnectionLost => ""
        }
        writer.queue = writer.queue.pause_failed(reason)
        send(on_paused(key, writer.id, failure))
      }
  }
}

///|
fn Router::try_dispatch_input_with(
  self : Router,
  key~ : String,
  data~ : String,
  binary~ : Bool,
  send~ : (@cmd.Cmd) -> Unit,
  on_paused~ : (String, String, InputWriteFailure) -> @cmd.Cmd,
  write_cmd? : (
    Router,
    String,
    InputWriter,
    InputBatch,
    (String, String, InputWriteFailure) -> @cmd.Cmd,
  ) -> @cmd.Cmd,
) -> Bool {
  guard !data.is_empty() else { return true }
  match self.input_writers.get(key) {
    // Already paused on this live writer: drop silently without bouncing back
    // to the state-backed update loop.
    Some(writer) if writer.alive.val && writer.queue.failure is Some(_) => true
    Some(writer) if writer.alive.val && writer.accepting => {
      match writer.queue.enqueue(data, binary~) {
        Err(failure) => {
          writer.accepting = false
          writer.queue = writer.queue.pause_failed(
            "buffer limit exceeded",
            keep_active=true,
          )
          send(on_paused(key, writer.id, failure))
        }
        Ok(next_queue) => {
          writer.queue = next_queue
          self.pump_input_writer(key, writer, send, on_paused, write_cmd?)
        }
      }
      true
    }
    _ => false
  }
}

///|
/// Route one keystroke or binary sequence through the headless input writer
/// when `key` owns a live writer. Returns `true` when handled (including
/// dropped while paused) and `false` when the caller should fall back to its
/// state-backed pre-open queue.
pub fn Router::try_dispatch_input(
  self : Router,
  key~ : String,
  data~ : String,
  binary~ : Bool,
  send~ : (@cmd.Cmd) -> Unit,
  on_paused~ : (String, String, InputWriteFailure) -> @cmd.Cmd,
) -> Bool {
  self.try_dispatch_input_with(key~, data~, binary~, send~, on_paused~)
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
  let connection = Connection::Host(channel)
  let transport = @interop.current_host_transport(channel).map(t => {
    TransportId::Host(t)
  })
  @cmd.custom_cmd(_ => {
    router.deliver_output(connection~, transport?, id~, sequence~, data~)
  })
}

///|
/// Deliver one incoming PTY output chunk pinned to a known physical transport
/// (such as Cloud WebSocket `CloudEvent::Output`).
pub fn Connection::deliver_output(
  self : Connection,
  transport~ : TransportId,
  id~ : String,
  sequence~ : Int32,
  data~ : String,
) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    router.deliver_output(connection=self, transport~, id~, sequence~, data~)
  })
}
