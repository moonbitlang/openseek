// Engine operations behind the extension ops: prompt submission, cancel/steer
// for open runs, and the one-shot session-store queries.

///|
/// Submit one prompt to the conversation's serve engine, spawning or
/// replacing the process first when the config demands it. Only this
/// conversation must be idle — other sessions' engines run their own turns
/// concurrently. Returns as soon as the prompt is queued for the engine's
/// writer; the engine's consumer task reports progress and completion through
/// events, exactly as the frontend already expects. The op rejects only for
/// failures before the run's Started event goes out. Everything after that —
/// including a stdin write that fails — is reported through the run's error
/// and finished events, never as both an event and a rejection.
pub async fn start_run(
  sink : EventSink,
  manager : EngineManager,
  payload : @protocol.StartPayload,
) -> @protocol.StartReply {
  // Read the user's MCP configuration before the lifecycle lock, never under
  // it: the lock serializes every conversation's placement, and a slow home
  // directory must not hold all of them up.
  let mcp_config = resolved_mcp_config(manager.workspaces)
  manager.workspace_lifecycle_lock.acquire()
  let mut placement_locked = true
  defer (if placement_locked { manager.workspace_lifecycle_lock.release() })
  // Acquire the persistent record lease from the request's canonical key
  // before run_config probes live/workspace stores. Otherwise an unarchive
  // can move the record between that probe and the archived check, leaving a
  // stale global session_root that forks the conversation.
  let key = payload.session.trim().to_owned()
  // The record lease is acquired before `run_config`, so reject a blank key
  // here as well as at that standalone config boundary. There is no shared
  // empty-session engine slot in the desktop host.
  guard !key.is_empty() else {
    raise EngineError("session id must not be empty")
  }
  let record_guard = manager.begin_record_op(key)
  defer manager.end_record_op(key, record_guard)
  let config = run_config(manager, payload, mcp_config?)
  @session_store.ensure_not_archived(key, workspaces=manager.workspaces)
  let sessions = manager.serving()
  let slot = slot_for(sessions, key)
  // Busy-ness is a property of the handle, not of admission: a condemned
  // engine whose turn has not settled yet still owns this conversation's
  // durable record, so this reads the slot rather than `live`.
  if slot.engine is Some(engine) {
    match engine.phase {
      Running(..) =>
        raise EngineError(
          "an OpenSeek run is still active in this conversation",
        )
      // A prompt accepted now would queue behind the compaction, where a
      // Stop (which cancels only the compaction) could not reach it.
      Compacting(..) =>
        raise EngineError(
          "this conversation is compacting; wait for it to finish",
        )
      Idle(..) => ()
    }
  }
  let claim = slot.claim(sessions, key, StartPending)
  defer claim.release(manager)
  // The visible slot claim now bridges every suspension through the prompt
  // write. Detach will refuse it, so unrelated sessions can leave this short
  // global placement critical section and continue concurrently.
  placement_locked = false
  manager.workspace_lifecycle_lock.release()
  ensure_run_cwd(manager, config)
  let need_spawn = if slot.live() is Some(live) {
    live.spec_key != engine_fingerprint(config)
  } else {
    true
  }
  if need_spawn {
    request_spawn(manager, claim, config)
  }
  claim.require_current(manager)
  guard slot.live() is Some(live) else {
    raise EngineError("engine failed to start")
  }
  // The cwd/spawn waits above are suspension points: a compaction accepted
  // during one of them holds the engine now, and the Running transition
  // below would silently clobber it. Re-check on the engine this run will
  // actually use.
  match live.phase {
    Compacting(..) =>
      raise EngineError(
        "this conversation is compacting; wait for it to finish",
      )
    Running(..) =>
      raise EngineError(
        "this conversation resumed a queued follow-up; wait for it to finish",
      )
    Idle(..) => ()
  }
  let run_id = mint_run_id()
  // The normalized tag rides the wire command so the engine records it on the
  // durable User item this prompt appends. That is what lets a client
  // recognize its own prompt in the record — the host itself never reads it
  // back.
  let submission_id = normalize_submission_id(payload.submission_id)
  let command = @protocol.prompt(config.content, submission_id?)
  // Submitting, opening the run and announcing it are one synchronous step,
  // with no suspension since the claim check above. That is what makes the
  // ordering hold without a lock: no other request can interleave a command
  // between the prompt and the phase it opens, a remote peer that steers on
  // seeing Started necessarily lands behind the complete prompt, and this
  // task cannot be cancelled after Started is public.
  guard live.submit(command, failure_reason="engine write failed") else {
    raise EngineError("engine changed before the prompt was submitted")
  }
  live.open_run(sink, run_id, submission_id)
  { run_id, status: "accepted", exit_code: 0, }
}

///|
/// A fresh run id backed by the shared UUID source. The `r` prefix remains
/// engine protocol syntax; UUID formatting and entropy ownership belong to the
/// shared package.
fn mint_run_id() -> String raise EngineError {
  let id = @uuid.mint() catch {
    error => raise EngineError("cannot mint a run id: \{error}")
  }
  "r\{id}"
}

///|
/// Cancel an open turn by asking its serve engine to interrupt it — the
/// process itself stays alive for the next prompt. The run is addressed by
/// id across all conversations; the reply names the run the cancel reached,
/// which is the only way a caller that omitted the id learns which one that
/// was.
///
/// Nothing open to cancel is an answer, not a failure: a Stop racing a turn
/// that just ended is ordinary, and the caller wanted the run over either
/// way. A cancel that could not be written is the real failure — the turn is
/// still running and nobody asked it to stop.
pub fn cancel_run(
  manager : EngineManager,
  payload : @protocol.CancelPayload,
) -> @protocol.CancelReply raise EngineError {
  guard open_run_engine(manager, run_id?=payload.run_id) is Some(live) &&
    live.phase is Running(run_id~, ..) else {
    return { run_id: None, }
  }
  guard live.submit(
    @protocol.cancel(),
    failure_reason="failed to write cancellation to the engine",
  ) else {
    raise EngineError("the cancellation could not be written to the engine")
  }
  // The phase stays Running: the turn is not over until the engine says so,
  // and its terminal event is what closes the run. A compaction queued behind
  // the dying turn survives too — cancel only aborts the active turn, so the
  // queued command still runs and the phase must still route the terminal
  // event into Compacting.
  { run_id: Some(run_id), }
}

///|
/// Standalone folders are created at first use. Only the explicit recovery
/// operation may replace a missing one.
async fn ensure_run_cwd(manager : EngineManager, config : RunConfig) -> Unit {
  if @session_store.conversation_scope(manager.workspaces) is Some(scope) &&
    config.session_root == Some(scope.root) {
    return
  }
  if config.cwd is Some(cwd) {
    @fsx.ensure_dir(cwd) catch {
      error =>
        raise EngineError("failed to create working directory \{cwd}: \{error}")
    }
  }
}

///|
/// Ask the pump to spawn (or replace) this conversation's serve engine and
/// wait for its ack; the spawn failure, if any, is re-raised here.
async fn request_spawn(
  manager : EngineManager,
  claim : PendingClaim,
  config : RunConfig,
) -> Unit {
  let ack : @async.Queue[EngineError?] = Queue(kind=Blocking(1))
  @async.protect_from_cancel(() => {
    claim.require_current(manager)
    // The bounded actor mailbox may backpressure here. The identity-bearing
    // claim remains visible while it waits; a restarted generation rejects
    // the stale epoch, and permanent actor shutdown closes the queue.
    manager.commands.put(SpawnEngine(claim, config, ack)) catch {
      _ => raise EngineError("engine host stopped before spawn was accepted")
    }
    if ack.get() is Some(error) {
      raise error
    }
  })
  // The shield resumes normally even if cancellation arrived while waiting.
  // Observe that pending cancellation before the caller can proceed.
  @async.pause()
}

///|
/// Ask a conversation's serve engine to compact its history: summarize the
/// turns so far into a checkpoint and drop the raw events behind it, shrinking
/// the context the next prompt carries. Addressed by session id, not run id —
/// compaction is normally requested while the engine sits idle between turns.
/// A conversation with no live engine (resumed after a restart, or whose
/// process died between turns) gets one spawned on the durable session first,
/// exactly as the next prompt would. The engine reports the real progress
/// (started/finished/failed) through its event stream; this op only confirms
/// the command reached a live engine.
async fn submit_compaction(
  manager : EngineManager,
  payload : @protocol.SessionCommandSettings,
) -> Unit {
  // Read the user's MCP configuration before the lifecycle lock, never under
  // it: the lock serializes every conversation's placement, and a slow home
  // directory must not hold all of them up.
  let mcp_config = resolved_mcp_config(manager.workspaces)
  manager.workspace_lifecycle_lock.acquire()
  let mut placement_locked = true
  defer (if placement_locked { manager.workspace_lifecycle_lock.release() })
  let session = payload.session.trim().to_owned()
  let record_guard = manager.begin_record_op(session)
  defer manager.end_record_op(session, record_guard)
  @session_store.ensure_not_archived(session, workspaces=manager.workspaces)
  let sessions = manager.serving()
  let slot = slot_for(sessions, session)
  // Claim before anything else — even with a live engine. A start between
  // its validation and the prompt hitting the wire has claimed the slot but
  // not yet flipped the engine to Running; a compact accepted in that window
  // would mark the engine Compacting under the starting prompt and preempt
  // it at start_run's phase re-check.
  let claim = slot.claim(sessions, session, CompactPending)
  defer claim.release(manager)
  placement_locked = false
  manager.workspace_lifecycle_lock.release()
  // A changed model, reasoning choice, or endpoint replaces an idle engine
  // before the compaction. During a turn the compact command must stay behind
  // that turn on its current process; do not resolve new endpoint settings in
  // that active path, because they do not configure the process accepting the
  // queued command. The next start applies the new fingerprint after both
  // settle.
  let replacement = match slot.live() {
    None => Some(session_command_config(manager, payload, mcp_config?))
    Some(live) =>
      match live.phase {
        Idle(..) => {
          let config = session_command_config(manager, payload, mcp_config?)
          if live.spec_key != engine_fingerprint(config) {
            Some(config)
          } else {
            None
          }
        }
        Running(..) | Compacting(..) => None
      }
  }
  if replacement is Some(config) {
    ensure_run_cwd(manager, config)
    request_spawn(manager, claim, config)
    claim.require_current(manager)
  }
  guard slot.live() is Some(live) else {
    raise EngineError("engine failed to start")
  }
  // Deciding the phase this command implies is also how it is admitted, so
  // there is exactly one place that classifies the current phase instead of
  // the two matching ones a lock-then-revalidate shape needed.
  let compacting_phase = match live.phase {
    Compacting(..) =>
      raise EngineError("this conversation is already compacting")
    Running(compact_queued=true, ..) =>
      raise EngineError(
        "a compaction is already queued behind the running turn",
      )
    Running(..) if !live.queued_runs.is_empty() =>
      raise EngineError("cannot compact while follow-up messages are queued")
    // Sent mid-turn, the command queues behind the open run; the flag makes
    // the turn's terminal event land in Compacting so nothing slips into the
    // gap before the engine's own compaction_started.
    Running(run_id~, compact_queued=false) =>
      Running(run_id~, compact_queued=true)
    Idle(last_run~) => Compacting(last_run~)
  }
  // Submitting and entering the phase are one synchronous step, so the
  // classification above still holds and the consumer sees the new phase
  // before any event the command can produce.
  guard live.submit(
    @protocol.compact(),
    failure_reason="failed to write the compaction command",
  ) else {
    raise EngineError("engine changed before compaction was submitted")
  }
  live.phase = compacting_phase
}

///|
/// Native commands share the existing per-session writer and lifecycle checks.
/// Turn commands delegate to their existing admission operations.
pub async fn session_command(
  sink : EventSink,
  manager : EngineManager,
  payload : @protocol.SessionCommandPayload,
) -> @protocol.SessionCommandReply {
  let settings = payload.settings
  match payload.command {
    Compact => {
      submit_compaction(manager, settings)
      { accepted: true, }
    }
    GoalSet(text~, auto~) => {
      guard !auto else {
        raise EngineError("autonomous goal continuation is not supported yet")
      }
      guard !text.is_blank() else {
        raise EngineError("goal text must not be empty")
      }
      submit_session_command(
        manager,
        settings,
        GoalSet(text=text.trim().to_owned(), auto=false),
      )
    }
    Prompt(content~, submission_id~) => {
      let reply = start_run(sink, manager, {
        system_prompt: settings.system_prompt,
        session: settings.session,
        task: content.text(),
        images: command_images(content),
        submission_id,
        model: settings.model,
        thinking: settings.thinking,
        reasoning_effort: settings.reasoning_effort,
        approval: settings.approval,
        max_steps: settings.max_steps,
        workspace: settings.workspace,
      })
      { accepted: reply.status == "accepted", }
    }
    Steer(content~, submission_id~) => {
      require_command_run(manager, payload)
      let reply = steer_run(manager, {
        text: content.text(),
        images: command_images(content),
        submission_id,
        run_id: payload.run_id,
      })
      guard reply.steered else {
        raise EngineError("the engine did not accept steering")
      }
      { accepted: true, }
    }
    Cancel => {
      require_command_run(manager, payload)
      let reply = cancel_run(manager, { run_id: payload.run_id, })
      guard reply.run_id is Some(_) else {
        raise EngineError("the target turn has ended")
      }
      { accepted: true, }
    }
    ApprovalDecision(id~, allow~) => {
      require_command_run(manager, payload)
      let reply = approve_run(manager, { id, allow, run_id: payload.run_id, })
      guard reply.delivered else {
        raise EngineError("the approval is no longer pending")
      }
      { accepted: true, }
    }
    command => submit_session_command(manager, settings, command)
  }
}

///|
fn command_images(content : @wire.Content) -> Array[String] {
  content
  .iter()
  .filter_map(part => {
    match part {
      Image(image) => Some(image.data_url())
      _ => None
    }
  })
  .collect()
}

///|
fn require_command_run(
  manager : EngineManager,
  payload : @protocol.SessionCommandPayload,
) -> Unit raise EngineError {
  guard payload.run_id is Some(run_id) &&
    open_run_engine(manager, run_id~) is Some(live) &&
    live.session_key == payload.settings.session.trim().to_owned() else {
    raise EngineError("the target turn is not running in this conversation")
  }
}

///|
async fn submit_session_command(
  manager : EngineManager,
  settings : @protocol.SessionCommandSettings,
  command : @wire.Command,
) -> @protocol.SessionCommandReply {
  // Read the user's MCP configuration before the lifecycle lock, never under
  // it: the lock serializes every conversation's placement, and a slow home
  // directory must not hold all of them up.
  let mcp_config = resolved_mcp_config(manager.workspaces)
  manager.workspace_lifecycle_lock.acquire()
  let mut placement_locked = true
  defer (if placement_locked { manager.workspace_lifecycle_lock.release() })
  let session = settings.session.trim().to_owned()
  // Checked before the slot lookup, not inside the spawn path: an engine
  // already accepting on this key skips `session_command_config` and its guard. Reject
  // malformed requests at the public operation boundary as well.
  guard !session.is_empty() else {
    raise EngineError("session id must not be empty")
  }
  let record_guard = manager.begin_record_op(session)
  defer manager.end_record_op(session, record_guard)
  @session_store.ensure_not_archived(session, workspaces=manager.workspaces)
  let sessions = manager.serving()
  let slot = slot_for(sessions, session)
  // Claim before looking at the engine, exactly as submit_compaction does: this op
  // may have to spawn one, and a start accepted during that wait could replace
  // the live process and lose the command in the dying engine's stdin.
  let claim = slot.claim(sessions, session, CommandPending)
  defer claim.release(manager)
  placement_locked = false
  manager.workspace_lifecycle_lock.release()
  // A goal sent while idle observes the selected engine settings immediately.
  // Mid-turn and queued-compaction goals stay on the current process because
  // replacing it would destroy the operation they are ordered behind. New
  // endpoint settings are therefore not resolved in that active path; the
  // next idle start applies their fingerprint.
  let replacement = match slot.live() {
    None => Some(session_command_config(manager, settings, mcp_config?))
    Some(live) =>
      match live.phase {
        Idle(..) => {
          let config = session_command_config(manager, settings, mcp_config?)
          if live.spec_key != engine_fingerprint(config) {
            Some(config)
          } else {
            None
          }
        }
        Running(..) | Compacting(..) => None
      }
  }
  if replacement is Some(config) {
    ensure_run_cwd(manager, config)
    request_spawn(manager, claim, config)
    claim.require_current(manager)
  }
  guard slot.live() is Some(live) else {
    raise EngineError("engine failed to start")
  }
  // Session commands have no chatting lifecycle to report an unwritten
  // command. Confirm the writer handoff, never infer native completion from it.
  let ack : @async.Queue[EngineError?] = Queue(kind=Blocking(1))
  guard live.submit(
    command,
    failure_reason="failed to write the session command",
    ack~,
  ) else {
    raise EngineError("engine changed before the session command was submitted")
  }
  // Affordable precisely because nothing above went public: no phase
  // transition, no event. A cancellation landing on this wait leaves nothing
  // to unwind, which is why a prompt cannot do the same.
  if ack.get() is Some(error) {
    raise error
  }
  { accepted: true, }
}

///|
/// Inject steering input into an open turn, addressed by run id: the text
/// rides that serve engine's lossless steering queue and is folded into the
/// conversation at the turn's next step boundary, where the engine echoes it
/// back as a `steer_applied` event (or `steer_dropped` if it raced the turn's
/// end). Empty input is refused; image-only input is an ordinary prompt.
pub fn steer_run(
  manager : EngineManager,
  payload : @protocol.SteerPayload,
) -> @protocol.SteerReply {
  guard !payload.text.is_blank() || !payload.images.is_empty() else {
    return { steered: false, run_id: None, }
  }
  guard open_run_engine(manager, run_id?=payload.run_id) is Some(live) &&
    live.phase is Running(run_id~, ..) else {
    return { steered: false, run_id: None, }
  }
  if !payload.images.is_empty() && !live.supports_images {
    return { steered: false, run_id: Some(run_id), }
  }
  let content = prompt_content(payload.text, payload.images) catch {
    _ => return { steered: false, run_id: Some(run_id), }
  }
  let submission_id = normalize_submission_id(payload.submission_id)
  guard live.submit(
    @protocol.steer(content, submission_id?),
    failure_reason="failed to write steering to the engine",
  ) else {
    return { steered: false, run_id: Some(run_id), }
  }
  // Recorded in the same synchronous step as the submission, so the entry
  // exists before any event this steer can produce and a terminal event that
  // arrives first can still pin it to the finishing run. Identity, not text,
  // drives rollback so equal steering strings retain distinct submission ids.
  //
  // Once submitted the steer is provisionally accepted even if the writer
  // later fails: a complete frame may already be in the pipe and can still
  // produce a durable User plus steer_applied before EOF. The client keeps
  // exact-id ownership, and the trailing receipt or Finished/durable recovery
  // settles it without restoring a duplicate draft.
  live.steer_runs.record_sent(submission_id?)
  { steered: true, run_id: Some(run_id), }
}

///|
/// Mutate the currently running turn's in-memory follow-up queue. Queued text
/// stays in the Desktop controller and reaches the serve process only when it
/// is promoted to an ordinary prompt or explicitly steered into the open turn.
pub fn queue_run(
  manager : EngineManager,
  payload : @protocol.QueuePayload,
) -> @protocol.QueueReply raise EngineError {
  let id = match payload.action {
    QueueAdd(id~, ..)
    | QueueEdit(id~, ..)
    | QueueWithdraw(id~)
    | QueueSteer(id~) => id.trim().to_owned()
  }
  guard !id.is_empty() else { return { accepted: false, } }
  guard open_run_engine(manager, run_id=payload.run_id) is Some(live) else {
    return { accepted: false, }
  }
  match payload.action {
    QueueAdd(text~, images~, ..) => {
      guard !(live.phase is Running(compact_queued=true, ..)) else {
        return { accepted: false, }
      }
      if !images.is_empty() && !live.supports_images {
        return { accepted: false, }
      }
      let content = prompt_content(text, images) catch {
        _ => return { accepted: false, }
      }
      guard !text.is_blank() || !images.is_empty() else {
        return { accepted: false, }
      }
      guard !live.queued_runs.any(queued => queued.id == id) else {
        return { accepted: false, }
      }
      live.queued_runs.push({ id, run_id: mint_run_id(), content, })
    }
    QueueEdit(text~, images~, ..) => {
      if !images.is_empty() && !live.supports_images {
        return { accepted: false, }
      }
      let content = prompt_content(text, images) catch {
        _ => return { accepted: false, }
      }
      guard !text.is_blank() || !images.is_empty() else {
        return { accepted: false, }
      }
      guard live.queued_runs.search_by(queued => queued.id == id) is Some(index) else {
        return { accepted: false, }
      }
      let queued = live.queued_runs[index]
      live.queued_runs[index] = { ..queued, content, }
    }
    QueueWithdraw(..) => {
      guard live.queued_runs.search_by(queued => queued.id == id) is Some(index) else {
        return { accepted: false, }
      }
      ignore(live.queued_runs.remove(index))
    }
    QueueSteer(..) => {
      guard live.queued_runs.search_by(queued => queued.id == id) is Some(index) else {
        return { accepted: false, }
      }
      let queued = live.queued_runs[index]
      guard live.submit(
        @protocol.steer(queued.content, submission_id=id),
        failure_reason="failed to write steering to the engine",
      ) else {
        return { accepted: false, }
      }
      // The ordinary steer receipt carries this queue id, keeping the
      // transient Steering row attached to the exact promoted input.
      live.steer_runs.record_sent(submission_id=id)
      ignore(live.queued_runs.remove(index))
    }
  }
  { accepted: true, }
}

///|
/// Answer a permission question the engine is blocked on, addressed by the id
/// its `approval_requested` event carried.
///
/// Modelled on `steer_run` and different from it in one way that matters: a
/// steer is optional input, while this releases a tool that is ALREADY running
/// and waiting. Everything that would defer it — a closed engine, a run that
/// has since ended, a run id that does not match — reports `delivered: false`
/// instead, because the caller is showing a prompt and needs to know it is
/// dead rather than pending.
pub fn approve_run(
  manager : EngineManager,
  payload : @protocol.ApprovalPayload,
) -> @protocol.ApprovalReply {
  guard !payload.id.is_blank() else { return { delivered: false, } }
  guard open_run_engine(manager, run_id?=payload.run_id) is Some(live) else {
    return { delivered: false, }
  }
  guard live.submit(
    @protocol.approval(payload.id, allow=payload.allow),
    failure_reason="failed to write the approval decision to the engine",
  ) else {
    return { delivered: false, }
  }
  { delivered: true, }
}

///|
/// Run the bundled engine with `args` and return its stdout. A non-zero exit
/// is reported through stderr's content so the frontend sees the engine's own
/// message rather than a bare exit code when one is available.
async fn engine_stdout(manager : EngineManager, args : Array[String]) -> String {
  let engine = manager.engine
  let env = @sys.get_env_vars()
  manager.bundled_resources.apply_to_env(env)
  let result = @processx.collect_output_no_stdin(
    engine,
    args,
    extra_env=env,
    inherit_env=false,
  ) catch {
    error => raise EngineError("failed to run engine: \{error}")
  }
  let code = result.exit_code
  if code != 0 {
    let detail = (result.stderr_text() catch { _ => "" }).trim().to_owned()
    raise EngineError(
      if detail.is_empty() {
        "engine exited with code \{code}"
      } else {
        detail
      },
    )
  }
  result.stdout_text() catch {
    _ => raise EngineError("engine wrote malformed output")
  }
}

///|
/// List projects in registration order, then independent conversations
/// when present. A group whose listing fails
/// reports the failure in its `error` field rather than failing the whole
/// reply.
pub async fn list_sessions(manager : EngineManager) -> @protocol.SessionsReply {
  session_listing_groups(manager.workspaces, archived=false)
}

///|
/// Give one exact live conversation a durable display title without rewriting
/// its append-only transcript. Placement and record-operation guards keep the
/// sidecar write from racing archive, detach, or another preparatory operation.
pub async fn rename_session(
  manager : EngineManager,
  payload : @protocol.SessionRenamePayload,
) -> Unit {
  let session = payload.session.trim().to_owned()
  let title = payload.title.trim().to_owned()
  guard !session.is_empty() else {
    raise EngineError("session id must not be empty")
  }
  guard !title.is_empty() else { raise EngineError("title must not be empty") }
  manager.workspace_lifecycle_lock.acquire()
  let mut placement_locked = true
  defer (if placement_locked { manager.workspace_lifecycle_lock.release() })
  let scope = @session_store.Scope::for_workspace(
    payload.workspace,
    workspaces=manager.workspaces,
  )
  let record_guard = manager.begin_record_op(session)
  defer manager.end_record_op(session, record_guard)
  placement_locked = false
  manager.workspace_lifecycle_lock.release()
  let store = @store.SessionStore(scope.root.to_string())
  let id : @agent_session.SessionId = SessionId(session)
  ignore(store.set_title(id, title)) catch {
    error => raise EngineError("session rename failed: \{error}")
  }
}

///|
pub async fn load_session(
  manager : EngineManager,
  payload : @protocol.LoadSessionPayload,
) -> @protocol.LoadSessionReply {
  let session = payload.session.trim().to_owned()
  guard !session.is_empty() else {
    raise EngineError("session id must not be empty")
  }
  // The reader lease is manager-global rather than per pump generation: a
  // sessions-show started under generation A remains visible to generation
  // B's archive after a host restart.
  let record_guard = manager.begin_record_read(session)
  defer manager.end_record_read(session, record_guard)
  // The client's workspace hint says which store to read. A
  // detached workspace is rejected instead of silently probing another
  // store, which could return a different history for the same session id.
  let root = if payload.workspace is Some(hint) && !hint.is_blank() {
    Some(
      @session_store.Scope::for_workspace(hint, workspaces=manager.workspaces).root,
    )
  } else {
    @session_store.root_of(session, workspaces=manager.workspaces)
  }
  guard root is Some(root) else {
    raise EngineError(
      "no attached workspace holds this conversation; attach its project first",
    )
  }
  // A followed session (a live engine is writing to it) is read through its
  // follower actor: the snapshot then comes out of the same serial loop
  // that broadcasts `session.event` commits, so the two can never disagree
  // about what has been committed. The reply's watermark tells the client
  // which commits its snapshot already contains.
  if follower_snapshot(manager, session, root) is Some(document) {
    return loaded_session_reply(root, session, document)
  }
  // A record that moved to an archived twin is a different answer than one
  // that was never written: say so, rather than reporting this store's
  // emptiness for a conversation that does have durable content elsewhere.
  if !@fsx.is_dir(root.join("sessions").join(session).to_path()) &&
    @session_store.archived_root_of(session, workspaces=manager.workspaces)
    is Some(_) {
    raise EngineError("this conversation is archived; unarchive it first")
  }
  let document = @session_record.read_document(root, session) catch {
    // No record here yet. That is this conversation's answer, not a failed
    // read: a turn that died before the engine created the record leaves
    // exactly this state, and a client told "load failed" can only retry a
    // read that will keep failing.
    @session_record.Absent(_) => return empty_session_reply(session)
    error => raise EngineError("session load failed: \{error}")
  }
  loaded_session_reply(root, session, document)
}

///|
/// The reply for a read `document`: its watermark plus any prediction
/// recorded at exactly that watermark.
async fn loaded_session_reply(
  root : @pathx.Absolute,
  session : String,
  document : @protocol.SessionDocument,
) -> @protocol.LoadSessionReply {
  let watermark = session_max_sequence(document)
  {
    session: document,
    watermark: Some(watermark),
    prediction: load_prediction(root, session, watermark),
  }
}

///|
/// The transcript of a conversation with no durable content: what a store
/// holds for a session whose first turn has not committed anything.
fn empty_session_reply(session : String) -> @protocol.LoadSessionReply {
  {
    session: {
      version: None,
      id: Some(session),
      system_prompt: None,
      events: Some([]),
    },
    watermark: Some(0),
    prediction: None,
  }
}

///|
/// Read a durable transcript from a store's archived twin without moving it
/// back into the live store. The same manager-global reader lease used by
/// `load_session` makes an archive/unarchive rename wait for this snapshot.
pub async fn load_archived_session(
  manager : EngineManager,
  payload : @protocol.LoadSessionPayload,
) -> @protocol.LoadSessionReply {
  let session = payload.session.trim().to_owned()
  guard !session.is_empty() else {
    raise EngineError("session id must not be empty")
  }
  let record_guard = manager.begin_record_read(session)
  defer manager.end_record_read(session, record_guard)
  // A workspace hint selects that store's archived twin. Without
  // one, find the archived record across all attached stores and the global
  // store, matching the placement rules of the archived index.
  let root = if payload.workspace is Some(hint) && !hint.is_blank() {
    let scope = @session_store.Scope::for_workspace(
      hint,
      workspaces=manager.workspaces,
    )
    Some(@session_store.archived_root(scope.root))
  } else {
    @session_store.archived_root_of(session, workspaces=manager.workspaces).map(
      @session_store.archived_root,
    )
  }
  guard root is Some(root) else {
    if @session_store.live_root_of(session, workspaces=manager.workspaces)
      is Some(_) {
      raise EngineError("this conversation is not archived")
    }
    raise EngineError(
      "no archived record for this conversation in the global store or any attached workspace",
    )
  }
  if !@fsx.is_dir(root.join("sessions").join(session).to_path()) {
    if @session_store.live_root_of(session, workspaces=manager.workspaces)
      is Some(_) {
      raise EngineError("this conversation is not archived")
    }
    raise EngineError("no archived record for this conversation")
  }
  let document = @session_record.read_document(root, session) catch {
    error => raise EngineError("archived session load failed: \{error}")
  }
  loaded_session_reply(root, session, document)
}

///|
/// Read a followed session's snapshot through its actor; `None` when the
/// session has no live follower (idle sessions read the store directly).
async fn follower_snapshot(
  manager : EngineManager,
  session : String,
  root : @pathx.Absolute,
) -> @protocol.SessionDocument? {
  for ;; {
    guard manager.followers.get(session) is Some(follower) else { return None }
    // Session ids can exist in several stores. Never return a snapshot from
    // a follower attached to a different root than the requested record.
    if follower.root != root {
      return None
    }
    if follower.stopping {
      // Do not bypass an in-flight final scan with a direct read. Success
      // retires the actor; failure reactivates it, and the load then retries
      // through the actor.
      @async.sleep(10)
      continue
    }
    match request_follower_load(follower) {
      LoadOk(document) => return Some(document)
      LoadStopped => continue
      LoadFailed(detail) => raise EngineError("session load failed: \{detail}")
    }
  }
}

///|
pub async fn list_workspaces(
  manager : EngineManager,
) -> @protocol.WorkspacesReply {
  Workspaces(
    manager.workspaces.registered().map(path => path.resource_path()),
    chat_root=None,
    conversation_workspace=@session_store.conversation_scope(manager.workspaces).map(scope => {
        scope.workspace.resource_path()
      },
    ),
  )
}

///|
pub async fn attach_workspace(
  manager : EngineManager,
  path : String,
  on_committed : (Array[String]) -> Unit,
) -> @protocol.WorkspacesReply {
  let absolute = @pathx.Absolute::parse_resource_path(path)
  let paths = manager.workspaces.add(absolute.0, paths => {
    on_committed(paths.map(path => path.resource_path()))
  })
  Workspaces(
    paths.map(path => path.resource_path()),
    chat_root=None,
    conversation_workspace=None,
  )
}

///|
pub async fn detach_workspace(
  manager : EngineManager,
  path : String,
  on_committed : (Array[String]) -> Unit,
) -> @protocol.WorkspacesReply {
  let absolute = @pathx.Absolute::parse_resource_path(path)
  manager.workspace_lifecycle_lock.acquire()
  defer manager.workspace_lifecycle_lock.release()
  let workspace = manager.workspaces.expanded_path(absolute.0)
  manager.close_engines_for_workspace(workspace)
  let paths = manager.workspaces.remove(absolute.0, paths => {
    on_committed(paths.map(path => path.resource_path()))
  })
  Workspaces(
    paths.map(path => path.resource_path()),
    chat_root=None,
    conversation_workspace=None,
  )
}

///|
pub async fn reorder_workspaces(
  manager : EngineManager,
  paths : Array[String],
  on_committed : (Array[String]) -> Unit,
) -> @protocol.WorkspacesReply {
  let raw_paths : Array[String] = []
  for path in paths {
    raw_paths.push(@pathx.Absolute::parse_resource_path(path).0)
  }
  let updated = manager.workspaces.reorder(raw_paths, ordered => {
    on_committed(ordered.map(path => path.resource_path()))
  })
  Workspaces(
    updated.map(path => path.resource_path()),
    chat_root=None,
    conversation_workspace=None,
  )
}
