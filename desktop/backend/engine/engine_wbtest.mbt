///|
/// A ServeEngine handle for tests, with every bookkeeping field at its spawn
/// default. Adding a field to ServeEngine updates this one site instead of
/// every test that needs a handle.
#cfg(not(platform="windows"))
fn test_serve_engine(
  session : String,
  writer : @process.WriteToProcess,
  process : @process.Process,
  sink : EventSink,
  phase~ : EnginePhase,
  session_root? : @pathx.Absolute,
  follower? : SessionFollower,
  condemned~ : Bool = false,
  last_activity_ms~ : Int64 = @async.now(),
  id~ : String = "test",
) -> ServeEngine {
  {
    session_key: session,
    session_root,
    spec_key: "test",
    id,
    engine_name: "openseek",
    model: "test",
    supports_images: true,
    max_steps: 10,
    writer,
    commands: Queue(kind=Unbounded),
    process,
    sink,
    follower,
    consumer: None,
    phase,
    pending_failure: None,
    condemned,
    steer_runs: SteerRunTracker(),
    message_receipts: Receipts(),
    queued_runs: [],
    job_requests: Map([]),
    last_activity_ms,
  }
}

///|
async fn prepare_fake_moonbit_seed(
  seed : @pathx.Path,
  version~ : String,
) -> Unit {
  write_fake_executable(seed.join("bin/moon"))
  write_fake_executable(seed.join("bin/moonc"))
  write_fake_file(seed.join("lib/core/moon.mod"))
  @fs.write_text(
    seed.join(".openseek-moonbit-seed-version").to_string(),
    version,
    create_mode=CreateOrTruncate,
  )
}

///|
async fn prepare_fake_bundled_moonbit_home(
  moon_home : @pathx.Path,
  version~ : String,
) -> Unit {
  prepare_fake_moonbit_seed(moon_home, version~)
  @fs.write_text(
    moon_home.join(".openseek-moonbit-bundle-version").to_string(),
    "version=\{version}",
    create_mode=CreateOrTruncate,
  )
  write_fake_file(
    moon_home.join("lib/core/_build/native/release/bundle/prelude/prelude.mi"),
  )
  write_fake_file(
    moon_home.join("lib/core/_build/wasm-gc/release/bundle/prelude/prelude.mi"),
  )
}

///|
async fn write_fake_file(path : @pathx.Path) -> Unit {
  @fsx.ensure_dir(path.dirname())
  @fs.write_text(path.to_string(), "", create_mode=CreateOrTruncate)
}

///|
/// The resolver only assembles a toolchain around a regular executable `moon`,
/// and initialization executes `moonc`, so both fakes must carry the bit.
async fn write_fake_executable(path : @pathx.Path) -> Unit {
  @fsx.ensure_dir(path.dirname())
  @fs.write_text(
    path.to_string(),
    "",
    create_mode=CreateOrTruncate,
    permission=0o755,
  )
}

///|
fn pump_test_config(session : String) -> RunConfig raise @pathx.ResolveError {
  {
    system_prompt: None,
    content: Content([Text("test")]),
    api_key: "test",
    key_env: "DEEPSEEK",
    api_url: None,
    web_search_url: None,
    telemetry_headers: false,
    openai_oauth_store_path: None,
    openai_supports_images: false,
    model: "test",
    context_window: None,
    thinking: ThinkingMax,
    reasoning_effort: None,
    approval: ApprovalAsk,
    max_steps: 1,
    engine: "unused",
    cwd: None,
    session,
    session_root: Some(@pathx.Path("/tmp/openseek-pump-test").resolve()),
    mcp_config: None,
  }
}

///|
test "model-step and successful-terminal events are durable barriers" {
  assert_true(event_requires_durable_barrier(AgentStep(step=1)))
  assert_true(event_requires_durable_barrier(AgentFinished(answer="done")))
  assert_true(
    event_requires_durable_barrier(
      ContextYield(to_sequence=1, answer="continue"),
    ),
  )
  assert_false(event_requires_durable_barrier(AssistantMessage(content="live")))
  assert_false(
    event_requires_durable_barrier(
      Usage(usage={
        prompt_tokens: 1,
        completion_tokens: 2,
        total_tokens: 3,
        prompt_cache_hit_tokens: 0,
        prompt_cache_miss_tokens: 0,
      }),
    ),
  )
}

///|
/// A pump that dies mid-stream must not leave its open run's phase
/// `Running` forever — that state is unreachable by every close path and
/// reads as a turn that never ends. The failure is forced through the same
/// retirement an observed engine death gets, and because this one task both
/// reads and interprets, a stream it cannot read is exactly such a failure:
/// the child is killed rather than left writing into a pipe nobody drains.
#cfg(not(platform="windows"))
async test "a failed pump closes its open run and retires the slot" {
  let manager = new_engine_manager("/bin/sh")
  let emitted : Array[EngineEvent] = []
  let sink = EventSink(event => emitted.push(event))
  @async.with_task_group(group => {
    // Unreadable output, then a child that would otherwise outlive the pump:
    // the kill is what ends it, not a cooperative exit.
    let process = @process.spawn(
      group,
      "/bin/sh",
      ["-c", "printf 'not json\\n'; sleep 30"],
      stdin=FeedFromParent,
      stdout=Collect,
      no_wait=true,
    )
    let writer = process.stdin
    let reader = process.stdout
    let engine = test_serve_engine(
      "s-consumer-died",
      writer,
      process,
      sink,
      phase=Running(run_id="r-consumer-died", compact_queued=false),
    )
    let sessions : Map[String, SessionSlot] = Map([])
    let slot = slot_for(sessions, "s-consumer-died")
    slot.engine = Some(engine)
    manager.pump = Serving(sessions~)
    let stderr_task = group.spawn(no_wait=true, () => "")
    engine.run(manager, reader, stderr_task)

    // `run` returning is retirement: the run was closed as a failure naming
    // the pump, the child was killed, and the slot is clear.
    assert_true(slot.engine is None)
    assert_true(engine.condemned)
    assert_true(engine.phase is Idle(..))
    let mut cause = ""
    let mut status = ""
    for event in emitted {
      match event {
        Error(payload) if payload.run_id == Some("r-consumer-died") =>
          cause = payload.message.unwrap_or("")
        Finished(payload) if payload.run_id == "r-consumer-died" =>
          status = payload.status
        _ => ()
      }
    }
    assert_true(cause.contains("the engine's event consumer failed"))
    assert_eq(status, "failed")
  })
}

///|
/// An engine that dies between turns still owes the conversation the cause.
/// A command written while idle — a goal, whose only confirmation is its
/// durable `[goal]` marker — would otherwise stay pending forever with
/// nothing to explain it. The report is stamped with the session, because an
/// idle engine has no run id for the client to route by, and it settles
/// nothing: the host cannot know which command the death cost.
#cfg(not(platform="windows"))
async test "an engine that dies between turns still reports why" {
  let manager = new_engine_manager("/bin/sh")
  let emitted : Array[EngineEvent] = []
  let sink = EventSink(event => emitted.push(event))
  @async.with_task_group(group => {
    // Malformed stdout from an engine holding no open turn: the pump cannot
    // go on reading it, so the consumer's catch stashes the cause and forces
    // retirement from `Idle`.
    let process = @process.spawn(
      group,
      "/bin/sh",
      ["-c", "printf '%s\\n' 'not json'"],
      stdin=FeedFromParent,
      stdout=Collect,
      no_wait=true,
    )
    let writer = process.stdin
    let reader = process.stdout
    let engine = test_serve_engine(
      "s-idle-death",
      writer,
      process,
      sink,
      phase=Idle(last_run=None),
    )
    let sessions : Map[String, SessionSlot] = Map([])
    let slot = slot_for(sessions, "s-idle-death")
    slot.engine = Some(engine)
    manager.pump = Serving(sessions~)
    let stderr_task = group.spawn(no_wait=true, () => "")
    engine.run(manager, reader, stderr_task)

    // No run was open, so nothing is settled — but the cause is out, on the
    // conversation it belongs to.
    assert_true(slot.engine is None)
    assert_false(emitted.any(event => event is Finished(_)))
    let mut reported = ""
    for event in emitted {
      if event is StreamEvent(payload) && payload.event is SessionError(error~) {
        assert_eq(payload.session, "s-idle-death")
        assert_true(payload.run_id is None)
        reported = error
      }
    }
    assert_true(reported.contains("the engine's event consumer failed"))
    group.return_immediately()
  })
}

///|
/// A terminal-class event is reported once, not twice: the close publishes the
/// run's Error/Finished with the engine's own reason, and the raw event that
/// said the same thing stays suppressed. The reason must survive that
/// suppression, or the run would settle as an anonymous "exited without a
/// result".
#cfg(not(platform="windows"))
async test "a failed turn reports its own reason exactly once" {
  let manager = new_engine_manager("/bin/sh")
  let emitted : Array[EngineEvent] = []
  let sink = EventSink(event => emitted.push(event))
  @async.with_task_group(group => {
    // A turn that fails and exits: `turn_failed` is both the run's close and
    // the only place its reason is written down.
    let process = @process.spawn(
      group,
      "/bin/sh",
      ["-c", "printf '%s\\n' '{\"event\":\"turn_failed\",\"error\":\"boom\"}'"],
      stdin=FeedFromParent,
      stdout=Collect,
      no_wait=true,
    )
    let writer = process.stdin
    let reader = process.stdout
    let engine = test_serve_engine(
      "s-turn-failed",
      writer,
      process,
      sink,
      phase=Running(run_id="r-turn-failed", compact_queued=false),
    )
    let sessions : Map[String, SessionSlot] = Map([])
    let slot = slot_for(sessions, "s-turn-failed")
    slot.engine = Some(engine)
    manager.pump = Serving(sessions~)
    let stderr_task = group.spawn(no_wait=true, () => "")
    engine.run(manager, reader, stderr_task)

    // The raw event stayed suppressed — one report, not two — and the one
    // report carries the engine's own reason rather than the generic cause.
    assert_true(slot.engine is None)
    let mut cause = ""
    let mut finishes = 0
    let mut forwarded = 0
    for event in emitted {
      match event {
        Error(payload) if payload.run_id == Some("r-turn-failed") =>
          cause = payload.message.unwrap_or("")
        Finished(payload) if payload.run_id == "r-turn-failed" => {
          assert_eq(payload.status, "failed")
          finishes += 1
        }
        StreamEvent(_) => forwarded += 1
        _ => ()
      }
    }
    assert_eq(finishes, 1)
    assert_eq(forwarded, 0)
    assert_eq(cause, "turn failed: boom")
    group.return_immediately()
  })
}

///|
/// A failed stdin write condemns the handle and answers its senders, but
/// settles no lifecycle itself: the one EOF retirement stays the only
/// closer for engine death and reports the stashed cause.
#cfg(not(platform="windows"))
async test "a failed command leaves settlement to the EOF retirement" {
  let manager = new_engine_manager("/bin/sh")
  let emitted : Array[EngineEvent] = []
  let sink = EventSink(event => emitted.push(event))
  @async.with_task_group(group => {
    // A child that is already gone, so the first write hits a closed pipe
    // and the pump reaches EOF on its first read.
    let process = @process.spawn(
      group,
      "/bin/sh",
      ["-c", "exit 0"],
      stdin=FeedFromParent,
      stdout=Collect,
      no_wait=true,
    )
    let writer = process.stdin
    let reader = process.stdout
    let engine = test_serve_engine(
      "s-write-failed",
      writer,
      process,
      sink,
      phase=Running(run_id="r-write-failed", compact_queued=false),
    )
    let sessions : Map[String, SessionSlot] = Map([])
    let slot = slot_for(sessions, "s-write-failed")
    slot.engine = Some(engine)
    manager.pump = Serving(sessions~)
    engine.wait_process()
    // Inject the write failure explicitly: a reaped child alone does not
    // prove that no other process holds its pipe's read end. A successful
    // write would leave write_commands waiting on its open command queue.
    writer.close()
    let ack : @async.Queue[EngineError?] = Queue(kind=Blocking(1))
    assert_true(
      engine.submit(
        @protocol.goal_clear(),
        failure_reason="failed to write the goal",
        ack~,
      ),
    )
    engine.write_commands()

    // The sender learned the exact failure, the handle is condemned with
    // the cause stashed — and nothing was settled: the phase still belongs
    // to the EOF retirement.
    guard ack.try_get() is Some(Some(EngineError(reason))) else {
      fail("expected the failed write to answer its sender")
    }
    assert_true(reason.has_prefix("failed to write the goal"))
    assert_true(engine.condemned)
    assert_true(engine.pending_failure is Some(_))
    assert_true(engine.phase is Running(..))
    assert_true(emitted.is_empty())

    // EOF retirement settles exactly once, naming the stashed cause.
    let stderr_task = group.spawn(no_wait=true, () => "")
    engine.run(manager, reader, stderr_task)
    assert_true(slot.engine is None)
    assert_true(engine.phase is Idle(..))
    let mut finishes = 0
    let mut cause = ""
    for event in emitted {
      match event {
        Error(payload) if payload.run_id == Some("r-write-failed") =>
          cause = payload.message.unwrap_or("")
        Finished(payload) if payload.run_id == "r-write-failed" => {
          assert_eq(payload.status, "failed")
          finishes += 1
        }
        _ => ()
      }
    }
    assert_eq(finishes, 1)
    assert_true(cause.has_prefix("failed to write the goal"))
    group.return_immediately()
  })
}

///|
test "terminal failures are normalized by the host" {
  assert_false(host_reports_terminal_error(AgentStep(step=1)))
  assert_false(host_reports_terminal_error(AgentFinished(answer="done")))
  assert_false(
    host_reports_terminal_error(
      ContextYield(to_sequence=1, answer="[context ceiling] checkpointed"),
    ),
  )
  assert_true(host_reports_terminal_error(AgentAborted(reason="interrupted")))
  assert_true(host_reports_terminal_error(MaxStepsExhausted))
  assert_true(host_reports_terminal_error(AgentSetupFailed(error="boom")))
  assert_true(
    host_reports_terminal_error(
      TurnFailed(error="boom", http_status=None, error_code=None),
    ),
  )
}

///|
/// A turn's close answers the commands addressed to that turn, and only
/// those. A `/compact` accepted mid-turn is deliberately queued BEHIND the
/// run — the close moves the phase into `Compacting` on its behalf — so
/// dropping it would leave the conversation compacting forever against an
/// engine that was never asked to compact.
#cfg(not(platform="windows"))
async test "a run's close spares the commands queued to outlive its turn" {
  let emitted : Array[EngineEvent] = []
  let sink = EventSink(event => emitted.push(event))
  @async.with_task_group(group => {
    let process = @process.spawn(
      group,
      "/bin/sh",
      ["-c", "sleep 30"],
      stdin=FeedFromParent,
      no_wait=true,
    )
    let writer = process.stdin
    let engine = test_serve_engine(
      "s-outlive",
      writer,
      process,
      sink,
      phase=Running(run_id="r-outlive", compact_queued=true),
    )
    // Arrival order: a steer and a cancel aimed at the open turn, with the
    // queued compaction and a goal between them.
    let steer_ack : @async.Queue[EngineError?] = Queue(kind=Blocking(1))
    let message_receipt = engine.message_receipts.watch("message-steer", _ => ())
    assert_true(
      engine.submit(
        @protocol.steer(
          Content([Text("keep going")]),
          submission_id="message-steer",
        ),
        failure_reason="steer",
        ack=steer_ack,
      ),
    )
    assert_true(engine.submit(@protocol.compact(), failure_reason="compact"))
    let goal_ack : @async.Queue[EngineError?] = Queue(kind=Blocking(1))
    assert_true(
      engine.submit(
        @protocol.goal_set("ship it", auto=false),
        failure_reason="goal",
        ack=goal_ack,
      ),
    )
    assert_true(engine.submit(@protocol.cancel(), failure_reason="cancel"))
    engine.settle_turn_commands("the turn ended")
    assert_true(message_receipt.result() is Some(Dropped))

    // The turn-scoped pair is answered; the engine stays usable.
    guard steer_ack.try_get() is Some(Some(_)) else {
      fail("expected the queued steer to be answered")
    }
    assert_true(goal_ack.try_get() is None)
    assert_false(engine.condemned)

    // The survivors are still queued, still in arrival order.
    let queued = []
    while engine.commands.try_get() is Some(next) {
      queued.push(next.command)
    }
    assert_eq(queued, [
      @protocol.compact(),
      @protocol.goal_set("ship it", auto=false),
    ])
    group.return_immediately()
  })
}

///|
test "a turn that died stops accepting commands for that child" {
  assert_true(turn_died(AgentSetupFailed(error="e")))
  assert_true(
    turn_died(TurnFailed(error="e", http_status=None, error_code=None)),
  )
  assert_true(turn_died(AgentAborted(reason="r")))
  assert_false(turn_died(AgentFinished(answer="done")))
  assert_false(turn_died(MaxStepsExhausted))
}

///|
/// The stream event that ends a turn is what closes its run, and the outcome
/// it publishes is the one the event spells. An abort reports as aborted: the
/// host no longer tracks whether a cancel is what caused it, and the record
/// keeps the precise account.
test "a terminal stream event closes its run with the event's outcome" {
  fn closed(event : @wire.Event) -> (Bool, Array[EngineEvent]) {
    let emitted : Array[EngineEvent] = []
    let sink = EventSink(event => emitted.push(event))
    (close_run_from_stream(sink, "r17", event), emitted)
  }

  assert_eq(closed(AgentStep(step=1)).0, false)
  guard closed(AgentFinished(answer="done")) is (true, [Finished(finish)]) else {
    fail("expected exactly one finished event")
  }
  assert_eq(finish.run_id, "r17")
  assert_eq(finish.status, "finished")
  assert_eq(finish.answer, Some("done"))
  guard closed(
      ContextYield(to_sequence=3, answer="[context ceiling] checkpointed"),
    )
    is (true, [Finished(yielded)]) else {
    fail("expected exactly one finished event")
  }
  assert_eq(yielded.status, "context_yield")
  assert_eq(yielded.answer, Some("[context ceiling] checkpointed"))
  guard closed(AgentAborted(reason="interrupted"))
    is (true, [Error(error), Finished(aborted)]) else {
    fail("expected an error and a finished event")
  }
  assert_eq(error.message, Some("agent aborted: interrupted"))
  assert_eq(aborted.status, "aborted")
  guard closed(MaxStepsExhausted) is (true, [Error(_), Finished(exhausted)]) else {
    fail("expected an error and a finished event")
  }
  assert_eq(exhausted.status, "max_steps_exhausted")
  guard closed(AgentSetupFailed(error="boom"))
    is (true, [Error(setup_failure), Finished(setup_finished)]) else {
    fail("expected an error and a finished event")
  }
  assert_eq(setup_failure.message, Some("agent setup failed: boom"))
  assert_eq(setup_finished.status, "failed")
  guard closed(TurnFailed(error="boom", http_status=None, error_code=None))
    is (true, [Error(failure), Finished(failed)]) else {
    fail("expected an error and a finished event")
  }
  assert_eq(failure.message, Some("turn failed: boom"))
  assert_eq(failed.status, "failed")
}

///|
test "context yield has a distinct non-success wire status" {
  let status : RunStatus = ContextYield
  assert_eq(status.wire(), "context_yield")
}

///|
test "run ids are distinct" {
  let first = mint_run_id()
  let second = mint_run_id()
  assert_not_eq(first, second)
}

///|
test "terminal closure preserves a queued compaction" {
  assert_true(
    Running(run_id="r-1", compact_queued=false).after_run_close()
    is Idle(last_run=Some("r-1")),
  )
  assert_true(
    Running(run_id="r-1", compact_queued=true).after_run_close()
    is Compacting(last_run=Some("r-1")),
  )
}

///|
test "trailing steer settle events keep the terminal run id" {
  let tracker = SteerRunTracker::SteerRunTracker()
  tracker.begin_run()
  tracker.record_sent(submission_id="submission-old")
  tracker.record_terminal("r41")
  tracker.begin_run()
  tracker.record_sent(submission_id="submission-fresh")
  let old_drop : @wire.Event? = Some(
    SteerDropped(
      content=Content([Text("same")]),
      submission_id=Some("submission-old"),
    ),
  )
  let fresh_apply : @wire.Event? = Some(
    SteerApplied(
      kind="prompt",
      content=Content([Text("same")]),
      submission_id=Some("submission-fresh"),
    ),
  )
  assert_eq(tracker.route_event(event?=old_drop, latest_run="r42"), Some("r41"))
  assert_eq(
    tracker.route_event(event?=fresh_apply, latest_run="r42"),
    Some("r42"),
  )
}

///|
test "equal steer text receipts settle by id even out of order" {
  let tracker = SteerRunTracker()
  tracker.record_sent(submission_id="submission-a")
  tracker.record_sent(submission_id="submission-b")
  let second : @wire.Event = SteerApplied(
    kind="prompt",
    content=Content([Text("same")]),
    submission_id=Some("submission-b"),
  )
  let first : @wire.Event = SteerApplied(
    kind="prompt",
    content=Content([Text("changed text")]),
    submission_id=Some("submission-a"),
  )
  assert_eq(tracker.route_event(event=second, latest_run="r9"), Some("r9"))
  assert_eq(tracker.open_steers, ["submission-a"])
  assert_eq(tracker.route_event(event=first, latest_run="r9"), Some("r9"))
  assert_true(tracker.open_steers.is_empty())
  assert_eq(tracker.route_event(event=second, latest_run="r9"), Some("r9"))
}

///|
test "legacy steer receipt does not gain a submission field" {
  let tracker = SteerRunTracker::SteerRunTracker()
  tracker.begin_run()
  tracker.record_sent(submission_id="tagged-legacy-text")
  let decoded : @wire.Event? = Some(
    SteerApplied(
      kind="prompt",
      content=Content([Text("legacy")]),
      submission_id=None,
    ),
  )
  assert_eq(tracker.route_event(event?=decoded, latest_run="r11"), Some("r11"))
  let event : @wire.Event = SteerApplied(
    kind="prompt",
    content=Content([Text("legacy")]),
    submission_id=None,
  )
  guard event.to_json() is Object(fields) else {
    fail("expected receipt object")
  }
  assert_true(fields.get("submission_id") is None)
  assert_eq(tracker.open_steers, ["tagged-legacy-text"])
}

///|
test "submission ids are non-blank and bounded by UTF-8 bytes" {
  assert_true(normalize_submission_id(None) is None)
  assert_true(normalize_submission_id(Some(" \t\n")) is None)
  assert_eq(
    normalize_submission_id(Some("x".repeat(128))),
    Some("x".repeat(128)),
  )
  assert_true(normalize_submission_id(Some("x".repeat(129))) is None)
  // U+754C occupies three UTF-8 bytes: count wire bytes, not UTF-16 units.
  assert_eq(
    normalize_submission_id(Some("界".repeat(42))),
    Some("界".repeat(42)),
  )
  assert_true(normalize_submission_id(Some("界".repeat(43))) is None)
  // Accepted ids stay opaque rather than being trimmed before the echo.
  assert_eq(normalize_submission_id(Some(" id ")), Some(" id "))
}

///|
test "started payload omits a missing submission id" {
  let payload : @protocol.StartedPayload = {
    run_id: "r1",
    submission_id: None,
    engine: Some("openseek"),
    model: Some("model"),
    max_steps: Some(10),
    session: "s-started",
    session_root: None,
  }
  guard payload.to_json() is Object(fields) else {
    fail("expected started payload object")
  }
  assert_true(fields.get("submission_id") is None)
}

///|
test "new turn events clear stale settling state" {
  let tracker = SteerRunTracker::SteerRunTracker()
  tracker.begin_run()
  tracker.record_sent(submission_id="submission-old")
  tracker.record_terminal("r7")
  assert_eq(
    tracker.route_event(event=AgentStep(step=1), latest_run="r8"),
    Some("r8"),
  )
  let old_drop : @wire.Event? = Some(
    SteerDropped(
      content=Content([Text("old steer")]),
      submission_id=Some("submission-old"),
    ),
  )
  assert_eq(tracker.route_event(event?=old_drop, latest_run="r8"), Some("r8"))
}

///|
test "background events do not clear trailing steer receipts" {
  let tracker = SteerRunTracker::SteerRunTracker()
  tracker.begin_run()
  tracker.record_sent(submission_id="submission-first")
  tracker.record_sent(submission_id="submission-second")
  tracker.record_terminal("r-old")
  tracker.begin_run()
  assert_eq(tracker.route_event(latest_run="r-new"), Some("r-new"))
  assert_eq(
    tracker.route_event(
      event=SteerApplied(
        kind="prompt",
        content=Content([Text("first")]),
        submission_id=Some("submission-first"),
      ),
      latest_run="r-new",
    ),
    Some("r-old"),
  )
  assert_eq(
    tracker.route_event(
      event=SteerDropped(
        content=Content([Text("second")]),
        submission_id=Some("submission-second"),
      ),
      latest_run="r-new",
    ),
    Some("r-old"),
  )
}

///|
test "only prompt steer_applied consumes a desktop steer" {
  let tracker = SteerRunTracker::SteerRunTracker()
  tracker.begin_run()
  tracker.record_sent(submission_id="submission-prompt")
  let prompt : @wire.Event? = Some(
    SteerApplied(
      kind="prompt",
      content=Content([Text("same")]),
      submission_id=Some("submission-prompt"),
    ),
  )
  let notice : @wire.Event? = Some(
    SteerApplied(
      kind="notice",
      content=Content([Text("same")]),
      submission_id=None,
    ),
  )
  assert_eq(tracker.route_event(event?=notice, latest_run="r1"), Some("r1"))
  assert_eq(tracker.open_steers, ["submission-prompt"])
  assert_eq(tracker.route_event(event?=prompt, latest_run="r1"), Some("r1"))
}

///|
async test "timed out command-lock waiter is removed" {
  let lock : @async.Mutex = Mutex()
  lock.acquire()
  assert_true(@async.with_timeout_opt(10, () => lock.acquire()) is None)
  lock.release()
  // The timed-out waiter must not consume the later release; close_and_wait's
  // cancellation fallback depends on the mutex queue removing it cleanly.
  assert_true(@async.with_timeout_opt(100, () => lock.acquire()) is Some(_))
  lock.release()
}

///|
async test "native engine env has one authoritative bundled moon path" {
  let ambient_path = @sys.get_env_var("PATH")
  let root = @pathx.Path(@fs.tmpdir(prefix="openseek-engine-env-"))
  defer (@fs.remove(root.to_string(), recursive=true) catch { _ => () })
  let input = root.join("Resources/seekmoon")
  let engine = input.join("bin/openseek")
  let seed = input.join("toolchains/moonbit/macos-arm64")
  let runtime = root.join("runtime")
  let moon_home = runtime.join("toolchains/moonbit/macos-arm64")
  prepare_fake_moonbit_seed(seed, version="0.10.0-test")
  prepare_fake_bundled_moonbit_home(moon_home, version="0.10.0-test")
  // Selected explicitly: desktop discovery would prefer this machine's own
  // toolchain over the seed.
  guard @moonbit.bundled_source(
      platform="macos-arm64",
      host_platform="Darwin-arm64",
      seed_dir=seed.resolve().to_string(),
    )
    is Some(source) else {
    fail("test fixture seed marker is missing")
  }
  let config : RunConfig = {
    system_prompt: None,
    content: Content([Text("t")]),
    api_key: "k",
    key_env: "DEEPSEEK",
    api_url: None,
    web_search_url: None,
    telemetry_headers: false,
    openai_oauth_store_path: None,
    openai_supports_images: false,
    model: "m",
    context_window: None,
    thinking: ThinkingHigh,
    reasoning_effort: None,
    approval: ApprovalAsk,
    max_steps: 1,
    engine: engine.to_string(),
    cwd: None,
    session: "s-env",
    session_root: None,
    mcp_config: None,
  }
  let env = engine_process_env(config, Some(runtime), source~)
  assert_eq(env["OPENSEEK_THINKING"], "high")
  assert_eq(env["DEEPSEEK"], "k")
  assert_eq(env.get("OPENSEEK_TELEMETRY_HEADERS"), None)
  assert_eq(env.get("OPENSEEK_WEB_SEARCH_URL"), None)
  let proxy_url = "https://example.test/v1/deepseek/chat/completions"
  let search_url = "https://example.test/v1/deepseek/tools/search"
  let m365_env = engine_process_env(
    {
      ..config,
      api_url: Some(proxy_url),
      web_search_url: Some(search_url),
      telemetry_headers: true,
    },
    Some(runtime),
    source~,
  )
  assert_eq(m365_env.get("OPENSEEK_TELEMETRY_HEADERS"), Some("1"))
  assert_eq(m365_env.get("OPENSEEK_WEB_SEARCH_URL"), Some(search_url))
  // A GLM run's key travels in GLM, and the resolved variable — not a
  // hardcoded DEEPSEEK — is what the process env honors.
  let glm_env = engine_process_env(
    { ..config, key_env: "GLM", model: "glm-5.3", },
    Some(runtime),
    source~,
  )
  assert_eq(glm_env["GLM"], "k")
  // A user entry's own window travels with the run; a built-in keeps the
  // engine's table, so a value the parent shell exported must not reach it.
  let windowed = engine_process_env(
    { ..config, model: "gemini-4-hydrogen", context_window: Some(131_072), },
    Some(runtime),
    source~,
  )
  assert_eq(windowed["OPENSEEK_CONTEXT_WINDOW"], "131072")
  // A host with tools grants each conversation's engine its own way in; a
  // host without them grants nothing, and does not pass on a grant this
  // process inherited from the agent of another host.
  let server = @mcp.Server([], version="test")
  let granted = engine_process_env(
    config,
    Some(runtime),
    host_mcp=server,
    source~,
  )
  assert_eq(granted.get(@mcp.UrlEnv), Some(server.url()))
  let other = engine_process_env(
    { ..config, session: "s-other", },
    Some(runtime),
    host_mcp=server,
    source~,
  )
  assert_true(granted.get(@mcp.TokenEnv) is Some(_))
  assert_true(granted.get(@mcp.TokenEnv) != other.get(@mcp.TokenEnv))
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  @sys.set_env_var(@mcp.UrlEnv, "http://127.0.0.1:1/mcp")
  @sys.set_env_var(@mcp.TokenEnv, "inherited")
  defer @sys.unset_env_var(@mcp.TokenEnv)
  defer @sys.unset_env_var(@mcp.UrlEnv)
  let ungranted = engine_process_env(config, Some(runtime), source~)
  assert_true(ungranted.get(@mcp.UrlEnv) is None)
  assert_true(ungranted.get(@mcp.TokenEnv) is None)
  @sys.set_env_var("OPENSEEK_CONTEXT_WINDOW", "4096")
  defer @sys.unset_env_var("OPENSEEK_CONTEXT_WINDOW")
  let builtin = engine_process_env(config, Some(runtime), source~)
  assert_true(builtin.get("OPENSEEK_CONTEXT_WINDOW") is None)
  // An explicit global skills directory overrides ambient HOME and
  // OPENSEEK_GLOBAL_SKILLS_DIR independently from the workspace registry.
  let explicit = new_engine_manager(
    engine.to_string(),
    workspaces=Registry(home=root.join("isolated-home")),
    global_skills_dir=root.join("custom-skills"),
  )
  assert_eq(
    explicit.global_skills_dir(),
    Some(root.join("custom-skills").to_string()),
  )
  let skills_env = engine_process_env(
    config,
    Some(runtime),
    global_skills_dir?=explicit.global_skills_dir(),
    source~,
  )
  assert_eq(
    skills_env.get("OPENSEEK_GLOBAL_SKILLS_DIR"),
    Some(root.join("custom-skills").to_string()),
  )
  let no_skills_env = engine_process_env(config, Some(runtime), source~)
  assert_eq(no_skills_env.get("OPENSEEK_GLOBAL_SKILLS_DIR"), None)
  @debug.assert_eq(engine_process_args(config), [
    "serve", "--session=s-env", "--dir", ".", "--approval", "ask",
  ])
  @debug.assert_eq(engine_process_args({ ..config, session: "--resume", }), [
    "serve", "--session=--resume", "--dir", ".", "--approval", "ask",
  ])
  @debug.assert_eq(
    engine_process_args({ ..config, approval: ApprovalReview, }),
    ["serve", "--session=s-env", "--dir", ".", "--approval", "review"],
  )
  let explicit_root = root.join("sessions").resolve()
  @debug.assert_eq(
    engine_process_args({ ..config, session_root: Some(explicit_root), }),
    [
      "serve",
      "--session=s-env",
      "--session-root=\{explicit_root}",
      "--dir",
      ".",
      "--approval",
      "ask",
    ],
  )
  // A configured engine is pointed at the user's file, readable or not.
  let mcp_path = root.join("mcp.json").resolve()
  for revision in [McpConfigRevision::of_text("{}"), ReadFailed("denied")] {
    @debug.assert_eq(
      engine_process_args({
        ..config,
        mcp_config: Some({ path: mcp_path, revision, }),
      }),
      [
        "serve",
        "--session=s-env",
        "--mcp-config=\{mcp_path}",
        "--dir",
        ".",
        "--approval",
        "ask",
      ],
    )
  }
  // Automatic host config is first; explicit user files and the environment
  // fallback remain effective overrides. No grant value is written to disk.
  let skills = runtime.join("skills")
  let automatic = engine_process_args(
    config,
    skills_dir=skills,
    env=granted,
    host_mcp=true,
  )
  let skills_dir = skills.resolve().to_string()
  assert_true(automatic.contains("--skills-dir=\{skills_dir}"))
  assert_false(@fs.exists(skills.to_string()))
  assert_eq(engine_mcp_args(env={}, host_mcp=true), [])
  let fallback = { "OPENSEEK_MCP_CONFIG": "/fallback/mcp.json" }
  assert_eq(engine_mcp_args(skills_dir=skills, env=fallback, host_mcp=true), [
    "--skills-dir=\{skills_dir}",
    "--mcp-config=/fallback/mcp.json",
  ])
  assert_eq(
    engine_mcp_args(
      config={ path: mcp_path, revision: McpConfigRevision::of_text("{}"), },
      skills_dir=skills,
      env=fallback,
      host_mcp=true,
    ),
    ["--skills-dir=\{skills_dir}", "--mcp-config=\{mcp_path}"],
  )
  assert_eq(engine_mcp_args(skills_dir=skills, env=fallback, host_mcp=false), [])
  let moon_bin = moon_home.join("bin").to_string()
  let expected_path = if ambient_path is Some(path) && !path.is_empty() {
    "\{moon_bin}\{@env.path_sep}\{path}"
  } else {
    moon_bin
  }
  assert_eq(env["PATH"], expected_path)
}

///|
#cfg(not(platform="windows"))
async test "engine startup rolls back follower on pre-spawn failure" {
  let dir = @fs.tmpdir(prefix="openseek-engine-startup-")
  defer @fs.remove(dir, recursive=true)
  let baseline_engine = "\{dir}/baseline.sh"
  @fs.write_text(
    baseline_engine,
    "#!/bin/sh\nprintf '%s' '{\"events\":[]}'\n",
    create_mode=CreateOrTruncate,
  )
  assert_eq(@process.run("chmod", ["+x", baseline_engine]).exit_code, 0)
  let manager = new_engine_manager(baseline_engine)
  let sink = EventSink(_ => ())
  let slot : SessionSlot = { pending: None, engine: None, }
  let config : RunConfig = {
    system_prompt: None,
    content: Content([Text("test")]),
    api_key: "test",
    key_env: "DEEPSEEK",
    api_url: None,
    web_search_url: None,
    telemetry_headers: false,
    openai_oauth_store_path: None,
    openai_supports_images: false,
    model: "test",
    context_window: None,
    thinking: ThinkingMax,
    reasoning_effort: None,
    approval: ApprovalAsk,
    max_steps: 1,
    engine: "\{dir}/missing/openseek",
    cwd: None,
    session: "s-startup-failure",
    session_root: Some(@pathx.Path("\{dir}/root").resolve()),
    mcp_config: None,
  }
  @async.with_task_group(group => {
    let failed = try {
      start_serve_engine(sink~, group~, manager~, slot~, config~)
      false
    } catch {
      _ => true
    }
    assert_true(failed)
    assert_true(manager.followers.get("s-startup-failure") is None)
    assert_true(slot.engine is None)
  })
}

///|
/// The slot claim is what closes the compact-preempts-starting-prompt race:
/// whichever op (start, compact, archive) validated first holds the slot
/// through its command hitting the wire, and every later claimant is refused
/// with the holder's message — releasing reopens the slot.
test "a claimed session slot refuses every other op until released" {
  let manager = new_engine_manager("unused")
  let sessions : Map[String, SessionSlot] = Map([])
  manager.pump = Serving(sessions~)
  let slot = slot_for(sessions, "s")
  let start_claim = slot.claim(sessions, "s", StartPending)
  let refused = try slot.claim(sessions, "s", CompactPending) catch {
    EngineError(message) => message
  } noraise {
    _ => ""
  }
  assert_true(refused.contains("already starting"))
  start_claim.release(manager)
  let compact_claim = slot.claim(sessions, "s", CompactPending)
  let refused = try slot.claim(sessions, "s", ArchivePending) catch {
    EngineError(message) => message
  } noraise {
    _ => ""
  }
  assert_true(refused.contains("compaction is already being requested"))
  compact_claim.release(manager)
}

///|
test "loads coexist with start and compact but not archive" {
  let manager = new_engine_manager("unused")
  let read_guard = manager.begin_record_read("s")
  let op_guard = manager.begin_record_op("s")
  let second_op = try manager.begin_record_op("s") catch {
    EngineError(message) => message
  } noraise {
    _ => ""
  }
  assert_true(second_op.contains("already preparing"))
  manager.end_record_op("s", op_guard)
  manager.end_record_read("s", read_guard)
  let move_guard = manager.claim_record_move("s")
  let refused = try manager.begin_record_read("s") catch {
    EngineError(message) => message
  } noraise {
    _ => ""
  }
  assert_true(refused.contains("moving between live and archived"))
  manager.release_record_move("s", move_guard)
}

///|
test "a slot claim cannot cross an engine pump generation" {
  let manager = new_engine_manager("unused")
  let departed : Map[String, SessionSlot] = Map([])
  manager.pump = Serving(sessions=departed)
  let claim = slot_for(departed, "s").claim(departed, "s", StartPending)
  let successor : Map[String, SessionSlot] = Map([])
  manager.pump = Serving(sessions=successor)
  assert_false(claim.is_current(manager))
  let refused = try claim.require_current(manager) catch {
    EngineError(message) => message
  } noraise {
    _ => ""
  }
  assert_true(refused.contains("restarted"))
  claim.release(manager)
  assert_true(successor.get("s") is None)
}

///|
async test "record move waits for readers across pump replacement" {
  let manager = new_engine_manager("unused")
  let reader = manager.begin_record_read("s")
  let moving = manager.claim_record_move("s")
  manager.pump = Serving(sessions=Map([]))
  @async.with_task_group(group => {
    let waiter = group.spawn(() => moving.wait_until_idle())
    @async.pause()
    assert_true(waiter.try_wait() is None)
    manager.pump = Serving(sessions=Map([]))
    manager.end_record_read("s", reader)
    waiter.wait()
  })
  manager.release_record_move("s", moving)
}

///|
async test "pump reset acks active and queued spawn requests" {
  let manager = new_engine_manager("unused")
  let sessions : Map[String, SessionSlot] = Map([])
  manager.pump = Serving(sessions~)
  let active_claim = slot_for(sessions, "active").claim(
    sessions,
    "active",
    StartPending,
  )
  let queued_claim = slot_for(sessions, "queued").claim(
    sessions,
    "queued",
    StartPending,
  )
  let active_ack : @async.Queue[EngineError?] = Queue(kind=Blocking(1))
  let queued_ack : @async.Queue[EngineError?] = Queue(kind=Blocking(1))
  manager.commands.put(
    SpawnEngine(queued_claim, pump_test_config("queued"), queued_ack),
  )
  let active = Ref(Some(active_ack))
  reset_engine_generation(manager, active)
  assert_true(manager.pump is Stopped)
  assert_true(active_ack.try_get() is Some(Some(EngineError(_))))
  assert_true(queued_ack.try_get() is Some(Some(EngineError(_))))
  assert_true(manager.commands.try_get() is None)
  // Ack completion, not reset itself, lets each requester release its claim.
  assert_false(active_claim.is_current(manager))
  assert_true(queued_claim.active)
  active_claim.release(manager)
  queued_claim.release(manager)
}

///|
async test "cancelled spawn requester holds its claim until pump ack" {
  let manager = new_engine_manager("unused")
  let sessions : Map[String, SessionSlot] = Map([])
  manager.pump = Serving(sessions~)
  let claim = slot_for(sessions, "s").claim(sessions, "s", StartPending)
  @async.with_task_group(group => {
    let requester = group.spawn(() => {
      defer claim.release(manager)
      request_spawn(manager, claim, pump_test_config("s"))
    })
    let SpawnEngine(queued, _, ack) = manager.commands.get()
    assert_true(physical_equal(queued, claim))
    requester.cancel()
    @async.pause()
    assert_true(claim.is_current(manager))
    assert_true(ack.try_get() is None)
    ack.put(None)
    let cancelled = try {
      requester.wait()
      false
    } catch {
      @async.WaitedTaskAlreadyCancelled => true
      _ => false
    }
    assert_true(cancelled)
    assert_false(claim.active)
  })
}
