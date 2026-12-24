// The session follower: the host's second reader of a conversation's durable
// record. While a desktop-managed engine can write to a session's store, one
// follower actor per session tails the record itself (`@session_record` —
// complete lines only, each event folded in once by its sequence) and
// broadcasts each newly committed event as a canonical `session.event`
// notification. Those commits, plus the `session.load` snapshot, are the
// durable transcript's only sources on the client; the live `agent.event`
// stream only settles transient stream and lifecycle state in commit-aware
// clients (docs/protocols/remote-protocol.md).
//
// The actor is the design's ordering backbone: every read of the record —
// watcher-less kicks, the poll fallback, a routed `session.load`, the final
// scan on engine exit, the archive drain — goes through one serial loop, so
// a session's commits reach the hub in sequence order and a stop
// acknowledgment really means "no scan is in flight and none will start".
// Followers run only while the host manages a writer for the session (the
// serve engine's lifetime, spawn to EOF); an idle session's `session.load`
// reads the record directly, one-shot.

///|
/// How often the actor re-checks the record without being kicked. Kicks from
/// the engine's own stdout events provide the low-latency wakeups (an append
/// is always accompanied by a nearby event — a behavioral invariant, not a
/// contract), so this poll is the safety net for an append whose event was lost
/// or reordered. A poll that finds nothing appended costs one stat and one
/// short read, so the fallback is cheap enough to keep on every live session.
const FollowerPollMs = 1000

///|
/// Load callers backpressure here instead of accumulating an unbounded
/// waiter array in the actor. The control inbox has one reserved logical
/// slot for each collapsed message kind (Kick, Load, Barrier, Stop), so Stop can
/// always be queued even when loads are saturated.
const FollowerLoadQueueSize = 32

///|
priv enum FollowerMsg {
  // Something may have been appended: read whatever is past the reader's
  // offset.
  Kick
  // A `session.load` routed through the actor: scan — broadcasting any fresh
  // commits — and reply with the whole transcript the reader now holds.
  Load
  // An engine-stream ordering barrier: broadcast every commit currently
  // readable, then acknowledge. The stdout consumer uses this before a new
  // model step or successful terminal event so those lifecycle boundaries
  // cannot overtake the durable events they delimit.
  Barrier(@async.Queue[String?])
  // Stop after a final scan. `writer_exited` is supplied only by a caller
  // that has crossed the process-exit barrier; it lets a brand-new session
  // with no record file retire as an empty drain. The completed generation
  // is a drain barrier: no scan is in flight and none will start, so the
  // record can be moved.
  Stop(writer_exited~ : Bool, generation~ : Int32)
}

///|
priv enum FollowerLoadReply {
  LoadOk(@protocol.SessionDocument)
  LoadFailed(String)
  // The follower was already draining; the caller waits/retries the actor.
  LoadStopped
}

///|
/// A queued load can be deactivated if its control message cannot be
/// scheduled. The actor still removes that bounded queue entry, but never
/// tries to answer an abandoned reply channel.
priv struct FollowerLoadRequest {
  reply : @async.Queue[FollowerLoadReply]
  mut active : Bool
}

///|
priv struct SessionFollower {
  session : String
  root : @pathx.Absolute
  inbox : @async.Queue[FollowerMsg]
  // Bounded load requests. One Load control message drains and answers a
  // whole batch from this queue with one snapshot.
  load_requests : @async.Queue[FollowerLoadRequest]
  // One queued Kick at a time: a delta storm collapses to a single pending
  // wakeup instead of an unbounded backlog of identical messages.
  mut kick_pending : Bool
  mut load_pending : Bool
  mut stopping : Bool
  mut retired : Bool
  // Stop callers poll a generation-stamped result, avoiding a consumable
  // one-shot ack (and an unbounded waiter collection). A failed final scan
  // completes the generation with an error and reactivates the actor.
  mut stop_generation : Int32
  mut completed_stop_generation : Int32
  mut completed_stop_error : String?
  mut stop_observers : Int32
  // The highest sequence already broadcast. Commits at or below it are old
  // news; the frontier only advances, so a scan can never re-broadcast — not
  // even when the reader replays a record that was repaired under it.
  mut watermark : Int32
  // Where this follower has read to, and the transcript it read. A scan is
  // this reader moving forward; a `session.load` is what it already holds.
  tail : @session_record.Tail
}

///|
/// The highest event sequence in a session document — what a snapshot's
/// watermark is. 0 for a record with no events.
fn session_max_sequence(session : @protocol.SessionDocument) -> Int32 {
  let mut max = 0
  for event in session.events.unwrap_or([]) {
    if event.sequence > max {
      max = event.sequence
    }
  }
  max
}

///|
/// One scan: read whatever the writer appended since the last one, broadcast
/// everything committed past the watermark, and advance it. Raises when the
/// record cannot be read — the watermark then stays put, so the next scan
/// retries the same span.
///
/// A scan broadcasts; it does not build a snapshot. Kicks and the poll ticker
/// run one per committed event, and a document costs a copy of the whole
/// transcript — the load path asks the reader for that separately, so this
/// path stays proportional to what was appended.
///
/// The reader may report a whole record again (it re-reads from the head when
/// the file was replaced under it); the watermark check here is what keeps
/// that from reaching clients twice.
async fn SessionFollower::scan(
  self : SessionFollower,
  sink : EventSink,
) -> Unit {
  // The root this follower reads from is the store half of the durable
  // identity — broadcast it so clients place the session without guessing.
  let session_root = self.root.resource_path()
  for event in self.tail.poll() {
    if event.sequence <= self.watermark {
      continue
    }
    sink(
      SessionCommit({
        session: self.session,
        sequence: event.sequence,
        event,
        session_root,
      }),
    )
    self.watermark = event.sequence
  }
}

///|
/// The actor. Baseline first: adopt the record's current frontier without
/// broadcasting — anything committed before this follower existed reaches
/// clients through `session.load`, not through a replay storm — then serve
/// the inbox serially until a Stop, with a poll ticker as the kick fallback.
/// The ready ack carries the baseline's outcome, so the spawn path waits for
/// it and refuses a frontier the baseline could not prove: an absent record
/// proves an empty history (a first turn baselines at 0), but one that
/// exists and cannot be read would broadcast its whole history as fresh
/// commits the moment it becomes readable.
async fn SessionFollower::run(
  self : SessionFollower,
  sink : EventSink,
  manager : EngineManager,
  ready : @async.Queue[String?],
) -> Unit {
  let follower = self
  // Cancellation can land during baseline, a blocking record read, or an
  // in-flight load generation. Every exit retires this exact identity and
  // completes queued readers with LoadStopped instead of stranding reply.get.
  defer retire_follower_actor(manager, follower)
  // This actor is a fire-and-forget background task, so a baseline failure
  // raised out of it would be swallowed silently and leave the spawn path
  // waiting forever. It travels through the ready ack instead.
  let baseline_failure : String? = try {
    ignore(follower.tail.poll())
    None
  } catch {
    // No record yet: this is a session's first turn, and watermark 0 is the
    // truth rather than a guess.
    @session_record.Absent(_) => None
    error => Some("\{error}")
  }
  follower.watermark = follower.tail.watermark()
  ready.put(baseline_failure)
  guard baseline_failure is None else { return }
  let mut retired_generation = 0
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, allow_failure=true, () => {
      for ;; {
        @async.sleep(FollowerPollMs)
        kick_follower_inbox(follower)
      }
    })
    for ;; {
      match follower.inbox.get() {
        Kick => {
          follower.kick_pending = false
          follower.scan(sink) catch {
            error =>
              if @xlog.debug() is Some(event) {
                event
                ..write_object_begin()
                ..write_object_field("event", "desktop_follower_scan_failed")
                ..write_object_field("session", follower.session)
                ..write_object_field("error", "\{error}")
                .write_object_end()
              }
          }
        }
        Load => {
          // The one path that pays for a snapshot: scan first, so the reply
          // carries every commit this generation just broadcast.
          let response = try {
            follower.scan(sink)
            LoadOk(follower.tail.document())
          } catch {
            error => LoadFailed("\{error}")
          }
          // Keep `load_pending` set while draining. Reply queues are fresh
          // Blocking(1) queues, so these puts do not suspend; every caller
          // that joined before the queue is observed empty receives this
          // one snapshot. A later caller queues the next Load generation.
          while (follower.load_requests.try_get() catch { _ => None })
                is Some(request) {
            if request.active {
              request.active = false
              request.reply.put(response)
            }
          }
          follower.load_pending = false
        }
        Barrier(reply) => {
          let failure = try {
            follower.scan(sink)
            None
          } catch {
            error => Some("\{error}")
          }
          reply.put(failure)
        }
        Stop(writer_exited~, generation~) => {
          let failure = try {
            // Everything the departed writer persisted is broadcast
            // before this generation can retire successfully.
            follower.scan(sink)
            None
          } catch {
            // A first prompt can be cancelled after a partial stdin write
            // but before the engine creates its durable record. Once the
            // caller has proved the writer exited, a record that was never
            // created and a zero watermark together prove there is no
            // durable tail to drain. Every other failure — a malformed
            // record, one that vanished after this follower read it, a
            // store root that is not a directory — keeps the follower
            // active for a later retry.
            @session_record.Absent(detail) =>
              if writer_exited && follower.watermark == 0 {
                None
              } else {
                Some(detail)
              }
            error => Some("\{error}")
          }
          if failure is Some(detail) {
            // A failed final scan is not a drain. Keep the actor installed
            // and polling, and publish the exact failure to every caller
            // waiting on this stop generation.
            follower.completed_stop_generation = generation
            follower.completed_stop_error = Some(detail)
            if follower.stop_observers == 0 {
              follower.stopping = false
            }
          } else {
            retired_generation = generation
            break
          }
        }
      }
    }
    group.return_immediately()
  })
  // Publish the successful generation before removing the identity. A stop
  // waiter can therefore distinguish this deliberate retirement from an
  // actor that vanished without completing its final scan.
  follower.completed_stop_generation = retired_generation
  follower.completed_stop_error = None
}

///|
/// Remove exactly this follower generation and make every queued caller
/// observe retirement. Closing is synchronous, so startup rollback can use
/// this from a cancellation path even when the follower task itself belongs
/// to a task group that is already being torn down. The identity check only
/// guards the manager entry; a stale actor is still closed without touching
/// the successor that replaced it.
fn retire_follower_actor(
  manager : EngineManager,
  follower : SessionFollower,
) -> Unit {
  if follower.retired {
    return
  }
  follower.retired = true
  if manager.followers.get(follower.session) is Some(current) &&
    physical_equal(current, follower) {
    manager.followers.remove(follower.session)
  }
  follower.inbox.close(clear=true)
  follower.load_requests.close()
  // Defensive completion for any request that crossed retirement. Normal
  // Stop ordering drains every pre-Stop Load first; startup cancellation can
  // happen earlier, so those readers get an explicit retry signal here.
  while (follower.load_requests.try_get() catch { _ => None }) is Some(request) {
    if request.active {
      request.active = false
      ignore(request.reply.try_put(LoadStopped) catch { _ => false })
    }
  }
}

///|
/// Queue a Kick, collapsing repeats while one is already pending. Safe to
/// call from anywhere; a closed inbox (the actor is retiring) refuses it
/// quietly.
fn kick_follower_inbox(follower : SessionFollower) -> Unit {
  if follower.stopping || follower.kick_pending {
    return
  }
  if (follower.inbox.try_put(Kick) catch { _ => false }) {
    follower.kick_pending = true
  }
}

///|
/// Wake `session`'s follower, if any — the engine consumer calls this on
/// every stdout event, which is what gives commits their low latency.
fn EngineManager::kick_follower(self : EngineManager, session : String) -> Unit {
  if self.followers.get(session) is Some(follower) {
    kick_follower_inbox(follower)
  }
}

///|
/// Make sure a follower is watching `config.session` before its engine can
/// write, and only return once its baseline scan is done. Runs inside the
/// pump's spawn path, so the follower task lives in the same task group as
/// the engines. The returned identity is present only when this call installed
/// a new follower; its caller owns startup rollback until the engine reader
/// and consumer have both been scheduled. A session root can still be absent
/// only when the durable store cannot be resolved; in that case there is no
/// record for a follower to scan.
async fn ensure_follower(
  sink~ : EventSink,
  group~ : @async.TaskGroup,
  manager~ : EngineManager,
  config~ : RunConfig,
) -> SessionFollower? {
  guard config.session_root is Some(root) else { return None }
  let session = config.session
  // A predecessor draining its final scan removes itself from the map when
  // done; wait for that rather than racing it with a second broadcaster for
  // the same session (per-session commit order is the design's backbone).
  while manager.followers.get(session) is Some(follower) {
    if !follower.stopping && follower.root == root {
      return None
    }
    // Join an in-flight drain, or retire an active follower attached to
    // another session root. A failed final scan propagates and prevents
    // a child for the new root from being spawned.
    stop_follower(manager, session, writer_exited=false)
  }
  let follower : SessionFollower = {
    session,
    root,
    inbox: Queue(kind=Blocking(4)),
    load_requests: Queue(kind=Blocking(FollowerLoadQueueSize)),
    kick_pending: false,
    load_pending: false,
    stopping: false,
    retired: false,
    stop_generation: 0,
    completed_stop_generation: 0,
    completed_stop_error: None,
    stop_observers: 0,
    watermark: 0,
    tail: Tail(root, session),
  }
  manager.followers[session] = follower
  let ready : @async.Queue[String?] = Queue(kind=Blocking(1))
  group.spawn_bg(no_wait=true, allow_failure=true, () => {
    follower.run(sink, manager, ready)
  })
  // The actor lives in the pump group rather than this caller's task, so
  // cancelling startup does not cancel it. Retire it synchronously on the way
  // out; waiting for a Stop would deadlock if the pump group is also exiting.
  let baseline_failure = {
    errdefer discard_follower_startup(manager, follower)
    ready.get()
  }
  if baseline_failure is Some(detail) {
    // The actor already retired itself on its way out; this only clears an
    // entry that retirement could have lost to an identity race.
    discard_follower_startup(manager, follower)
    raise EngineError("failed to baseline the session record: \{detail}")
  }
  Some(follower)
}

///|
/// Stop `session`'s follower and wait for its final scan to drain. This is
/// the barrier archive relies on: after it returns, no scan is in flight and
/// none will start, so the record directory can be moved without a late read
/// broadcasting from beyond the grave.
async fn stop_follower(
  manager : EngineManager,
  session : String,
  writer_exited~ : Bool,
) -> Unit {
  guard manager.followers.get(session) is Some(follower) else { return }
  stop_follower_instance(manager, follower, writer_exited~)
}

///|
/// Stop one captured follower generation, but only while it is still the
/// manager's current identity. EOF cleanup captures this before publishing
/// the engine-exit latch, so a delayed cleanup can never stop a successor.
async fn stop_follower_instance(
  manager : EngineManager,
  follower : SessionFollower,
  writer_exited~ : Bool,
) -> Unit {
  let session = follower.session
  guard manager.followers.get(session) is Some(current) &&
    physical_equal(current, follower) else {
    return
  }
  let generation = if follower.stopping {
    follower.stop_generation
  } else {
    // This flag is set before the first possible yield. No load/kick can
    // slip behind the drain request, and ensure_follower can never mistake
    // this generation for an active reusable actor.
    follower.stopping = true
    follower.stop_generation += 1
    let generation = follower.stop_generation
    let queued = follower.inbox.try_put(Stop(writer_exited~, generation~)) catch {
      _ => false
    }
    if !queued {
      follower.completed_stop_generation = generation
      follower.completed_stop_error = Some("follower control queue is closed")
      follower.stopping = false
      raise EngineError("follower control queue is closed")
    }
    generation
  }
  follower.stop_observers += 1
  defer {
    follower.stop_observers -= 1
    // Keep a failed generation closed while any of its callers still need
    // to observe the result. The last observer reactivates the actor, after
    // which a later lifecycle operation may start a fresh retry generation.
    if follower.stop_generation == generation &&
      follower.completed_stop_generation == generation &&
      follower.completed_stop_error is Some(_) &&
      follower.stop_observers == 0 {
      follower.stopping = false
    }
  }
  for ;; {
    if follower.completed_stop_generation == generation {
      if follower.completed_stop_error is Some(detail) {
        raise EngineError(detail)
      }
      return
    }
    guard manager.followers.get(session) is Some(current) &&
      physical_equal(current, follower) else {
      raise EngineError("follower retired without completing its final scan")
    }
    @async.sleep(10)
  }
}

///|
/// Roll back a follower initialized before process startup commits. No
/// prompt can have reached a child yet, hence no writer has a final commit
/// to scan; this is synchronous actor initialization cleanup, not a drain.
fn discard_follower_startup(
  manager : EngineManager,
  follower : SessionFollower,
) -> Unit {
  retire_follower_actor(manager, follower)
}

///|
/// Queue a bounded, coalesced snapshot request. When the request queue is
/// full, `put` backpressures this caller; Stop remains independent in the
/// four-slot control inbox and can always overtake load saturation after
/// the single pending Load generation.
async fn request_follower_load(follower : SessionFollower) -> FollowerLoadReply {
  if follower.stopping {
    return LoadStopped
  }
  let reply : @async.Queue[FollowerLoadReply] = Queue(kind=Blocking(1))
  let request : FollowerLoadRequest = { reply, active: true, }
  // The request must be present before its collapsed control signal. A full
  // queue backpressures here; once accepted, either the current Load scan
  // drains it or this caller schedules the next generation.
  follower.load_requests.put(request) catch {
    _ => return LoadStopped
  }
  if request.active && !follower.load_pending {
    follower.load_pending = true
    let queued = follower.inbox.try_put(Load) catch { _ => false }
    if !queued {
      follower.load_pending = false
      request.active = false
      return LoadStopped
    }
  }
  reply.get()
}

///|
/// Drain every durable event visible now through the follower's serialized
/// scan loop. Returning is an ordering proof: the sink received those commits
/// before the caller publishes the lifecycle event that follows this barrier.
async fn await_follower_barrier(follower : SessionFollower) -> Unit {
  if follower.stopping {
    raise EngineError("session follower is stopping")
  }
  let reply : @async.Queue[String?] = Queue(kind=Blocking(1))
  follower.inbox.put(Barrier(reply)) catch {
    _ => raise EngineError("session follower control queue is closed")
  }
  if reply.get() is Some(detail) {
    raise EngineError(detail)
  }
}

// The follower's pure core: the watermark a snapshot reports. Reading the
// record is `@session_record`'s own tested job; the actor around it
// (baseline, serial loop, stop drain) is exercised end to end against real
// records.
