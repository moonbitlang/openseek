///|
/// One durable event line, as the store writes them.
#cfg(not(platform="windows"))
fn session_user_event(sequence : Int32, content : String) -> String {
  "{\"sequence\":\{sequence},\"item\":{\"kind\":\"user\",\"payload\":{\"content\":\"\{content}\"}}}"
}

///|
/// Stand in for the engine: write `session`'s record under `root` in the
/// store's own form, a header line followed by one line per event.
#cfg(not(platform="windows"))
async fn write_session_record(
  root : @pathx.Absolute,
  session : String,
  events : Array[String],
) -> Unit {
  let path = @session_record.record_path(root, session)
  @fsx.ensure_dir(path.dirname())
  let text = StringBuilder()
  text <+ "{\"version\":1,\"id\":\"\{session}\",\"system_prompt\":\"\"}\n"
  for event in events {
    text.write_string(event)
    text <+ "\n"
  }
  @fs.write_text(
    path.to_string(),
    text.to_string(),
    create_mode=CreateOrTruncate,
  )
}

///|
/// A record no reader can make sense of: present, so this is not an absent
/// record, but headed by a line that is not a header.
#cfg(not(platform="windows"))
async fn write_damaged_record(root : @pathx.Absolute, session : String) -> Unit {
  let path = @session_record.record_path(root, session)
  @fsx.ensure_dir(path.dirname())
  @fs.write_text(
    path.to_string(),
    "{\"not\":\"a header\"}\n",
    create_mode=CreateOrTruncate,
  )
}

///|
/// A config for a follower with no engine behind it. Every test below hands
/// `engine` a path that is never created, let alone spawned: a follower reads
/// the record itself, and the path only fills the field a run config has.
#cfg(not(platform="windows"))
fn follower_test_config(
  engine : String,
  session : String,
  root : @pathx.Absolute,
) -> RunConfig {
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
    engine,
    cwd: None,
    session,
    session_root: Some(root),
    mcp_config: None,
  }
}

///|
/// Install one test follower for `session` under `root`. The identity
/// `ensure_follower` answers with is only present when this call installed a
/// new follower; every test below reads the follower map instead.
#cfg(not(platform="windows"))
async fn install_test_follower(
  engine : String,
  session : String,
  root : @pathx.Absolute,
  sink~ : EventSink,
  group~ : @async.TaskGroup,
  manager~ : EngineManager,
) -> Unit {
  ignore(
    ensure_follower(
      sink~,
      group~,
      manager~,
      config=follower_test_config(engine, session, root),
    ),
  )
}

///|
fn follower_state_fixture(
  session : String,
) -> SessionFollower raise @pathx.ResolveError {
  let root : @pathx.Absolute = @pathx.Path("/tmp/follower-state-fixture").resolve()
  {
    session,
    root,
    inbox: Queue(kind=Blocking(4)),
    load_requests: Queue(kind=Blocking(1)),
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
}

///|
test "session_max_sequence is the snapshot's watermark" {
  let session : @protocol.SessionDocument = {
    version: None,
    id: Some("s"),
    system_prompt: None,
    events: Some([
      {
        sequence: 5,
        ts: None,
        item: User({ content: Content([Text("five")]), submission_id: None, }),
      },
      {
        sequence: 9,
        ts: None,
        item: User({ content: Content([Text("nine")]), submission_id: None, }),
      },
      {
        sequence: 7,
        ts: None,
        item: User({ content: Content([Text("seven")]), submission_id: None, }),
      },
    ]),
  }
  inspect(session_max_sequence(session), content="9")
  inspect(session_max_sequence({ ..session, events: Some([]), }), content="0")
}

///|
#cfg(not(platform="windows"))
async test "a follower barrier broadcasts the durable tail before returning" {
  let dir = @fs.tmpdir(prefix="openseek-follower-barrier-")
  defer @fs.remove(dir, recursive=true)
  let engine = "\{dir}/engine.sh"
  let session = "s-barrier"
  let root : @pathx.Absolute = @pathx.Path("\{dir}/root").resolve()
  write_session_record(root, session, [])
  let manager = new_engine_manager(engine)
  let emitted : Array[EngineEvent] = []
  let sink = EventSink(event => emitted.push(event))
  @async.with_task_group(group => {
    install_test_follower(engine, session, root, sink~, group~, manager~)
    guard manager.followers.get(session) is Some(follower) else {
      fail("expected follower")
    }
    write_session_record(root, session, [session_user_event(1, "before")])
    await_follower_barrier(follower)
    guard emitted is [SessionCommit({ sequence: 1, .. })] else {
      fail("expected the barrier to broadcast the committed event")
    }
    stop_follower(manager, session, writer_exited=true)
    group.return_immediately()
  })
}

///|
/// The baseline refuses to guess. With an existing record it cannot read,
/// the spawn fails loudly with the cause instead of starting at watermark 0
/// — which would rebroadcast the whole history as fresh commits on the
/// first successful scan. An absent record is the legitimate first-turn
/// case and baselines at 0.
#cfg(not(platform="windows"))
async test "an unreadable existing record refuses the spawn baseline" {
  let dir = @fs.tmpdir(prefix="openseek-follower-baseline-")
  defer @fs.remove(dir, recursive=true)
  let engine = "\{dir}/engine.sh"
  let root : @pathx.Absolute = @pathx.Path("\{dir}/root").resolve()
  let manager = new_engine_manager(engine)
  let sink = EventSink(_ => ())
  @async.with_task_group(group => {
    // No record file: absence is proof, so the follower installs at the
    // proven-empty watermark and the first turn can run.
    install_test_follower(engine, "s-baseline", root, sink~, group~, manager~)
    guard manager.followers.get("s-baseline") is Some(follower) else {
      fail("expected a follower for the record-less first turn")
    }
    assert_eq(follower.watermark, 0)
    discard_follower_startup(manager, follower)

    // A record that exists and cannot be read refuses the spawn instead,
    // and leaves no follower installed.
    write_damaged_record(root, "s-baseline")
    let detail = try {
      install_test_follower(engine, "s-baseline", root, sink~, group~, manager~)
      "no error"
    } catch {
      EngineError(detail) => detail
      error => "\{error}"
    }
    assert_true(detail.contains("failed to baseline the session record"))
    assert_true(manager.followers.get("s-baseline") is None)
    group.return_immediately()
  })
}

///|
#cfg(not(platform="windows"))
async test "failed final scan keeps the follower active and propagates" {
  let dir = @fs.tmpdir(prefix="openseek-follower-stop-")
  defer @fs.remove(dir, recursive=true)
  let engine = "\{dir}/engine.sh"
  let root : @pathx.Absolute = @pathx.Path("\{dir}/root").resolve()
  // The record must be readable while the follower baselines — a spawn over
  // one that is not is refused outright. Damaging it afterwards is the case
  // this test is about: a record that goes bad under a live follower.
  write_session_record(root, "s-fail", [])
  let manager = new_engine_manager(engine)
  let sink = EventSink(_ => ())
  @async.with_task_group(group => {
    install_test_follower(engine, "s-fail", root, sink~, group~, manager~)
    guard manager.followers.get("s-fail") is Some(follower) else {
      fail("expected follower")
    }
    write_damaged_record(root, "s-fail")
    let detail = try {
      stop_follower(manager, "s-fail", writer_exited=true)
      "no error"
    } catch {
      EngineError(detail) => detail
      error => "\{error}"
    }
    assert_true(detail.contains("session record"))
    assert_true(
      manager.followers.get("s-fail") is Some(current) &&
      physical_equal(current, follower),
    )
    assert_false(follower.stopping)
    group.return_immediately()
  })
}

///|
/// A first prompt cancelled before the engine created its record leaves a
/// session with nothing to drain. Once the caller has proved the writer is
/// gone, that absence is a successful drain rather than a failure to retry
/// forever.
#cfg(not(platform="windows"))
async test "an absent record retires as an empty drain" {
  let dir = @fs.tmpdir(prefix="openseek-follower-durable-absent-")
  defer @fs.remove(dir, recursive=true)
  let engine = "\{dir}/engine.sh"
  let session = "s-durable-absent"
  let root : @pathx.Absolute = @pathx.Path("\{dir}/root").resolve()
  // No record at all: the writer was cancelled before creating one.
  let manager = new_engine_manager(engine)
  let sink = EventSink(_ => ())
  @async.with_task_group(group => {
    install_test_follower(engine, session, root, sink~, group~, manager~)
    guard manager.followers.get(session) is Some(follower) else {
      fail("expected follower")
    }
    stop_follower(manager, session, writer_exited=true)
    assert_true(follower.retired)
    assert_true(manager.followers.get(session) is None)
    group.return_immediately()
  })
}

///|
#cfg(not(platform="windows"))
async test "the drain that finally succeeds broadcasts what it could not read" {
  let dir = @fs.tmpdir(prefix="openseek-follower-durable-tail-")
  defer @fs.remove(dir, recursive=true)
  let engine = "\{dir}/engine.sh"
  let session = "s-durable-tail"
  let root : @pathx.Absolute = @pathx.Path("\{dir}/root").resolve()
  write_session_record(root, session, [])
  let manager = new_engine_manager(engine)
  let emitted : Array[EngineEvent] = []
  let sink = EventSink(event => emitted.push(event))
  @async.with_task_group(group => {
    install_test_follower(engine, session, root, sink~, group~, manager~)
    guard manager.followers.get(session) is Some(_) else {
      fail("expected follower")
    }
    write_damaged_record(root, session)
    stop_follower(manager, session, writer_exited=true) catch {
      EngineError(detail) => assert_true(detail.contains("session record"))
      error => raise error
    }

    // The writer's last commit is only readable on the retry, so the drain
    // that succeeds is also the one that broadcasts it.
    write_session_record(root, session, [session_user_event(1, "done")])
    stop_follower(manager, session, writer_exited=true)
    let relevant = emitted.filter(event => {
      event is SessionCommit(payload) && payload.session == session
    })
    guard relevant is [SessionCommit({ sequence: 1, session_root, .. })] else {
      fail("expected exactly one rooted commit")
    }
    assert_eq(session_root, root.resource_path())
    group.return_immediately()
  })
}

///|
/// A run ends on the stream event that says so, and on nothing else. A child
/// that committed a Terminal but died before emitting the matching event
/// still settles as a failure: the record is the transcript, not the
/// lifecycle, and the host only knows what it was told.
#cfg(not(platform="windows"))
async test "a committed terminal does not settle a run the stream never ended" {
  let dir = @fs.tmpdir(prefix="openseek-eof-durable-close-")
  defer @fs.remove(dir, recursive=true)
  let session = "s-eof-close"
  let root : @pathx.Absolute = @pathx.Path("\{dir}/root").resolve()
  write_session_record(root, session, [])
  let manager = new_engine_manager("\{dir}/engine.sh")
  let emitted : Array[EngineEvent] = []
  let sink = EventSink(event => emitted.push(event))
  @async.with_task_group(group => {
    install_test_follower(
      "\{dir}/engine.sh",
      session,
      root,
      sink~,
      group~,
      manager~,
    )
    guard manager.followers.get(session) is Some(follower) else {
      fail("expected follower")
    }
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
      session,
      writer,
      process,
      sink,
      phase=Running(run_id="r-eof", compact_queued=false),
      session_root=root,
      follower~,
    )
    let sessions : Map[String, SessionSlot] = Map([])
    let slot = slot_for(sessions, session)
    slot.engine = Some(engine)
    manager.pump = Serving(sessions~)
    // The turn committed its Terminal before the child died — the order a
    // real engine appends in — so the final drain broadcasts it.
    write_session_record(root, session, [
      "{\"sequence\":7,\"item\":{\"kind\":\"terminal\",\"payload\":{\"kind\":\"interrupted\",\"message\":\"cancelled\"}}}",
    ])
    let stderr_task = group.spawn(no_wait=true, () => "")
    engine.run(manager, reader, stderr_task)

    // The commit reaches clients as a transcript event, and the run settles
    // as the death it was — the record's `interrupted` does not become the
    // run's status.
    assert_true(engine.phase is Idle(last_run=Some("r-eof")))
    assert_true(slot.engine is None)
    assert_true(emitted.any(event => event is SessionCommit(_)))
    let mut settlements = 0
    for event in emitted {
      if event is Finished(payload) {
        assert_eq(payload.run_id, "r-eof")
        assert_eq(payload.status, "failed")
        settlements += 1
      }
    }
    assert_eq(settlements, 1)
    group.return_immediately()
  })
}

///|
#cfg(not(platform="windows"))
async test "abrupt EOF leaves a failed drain for a later caller to retry" {
  let dir = @fs.tmpdir(prefix="openseek-follower-abrupt-eof-")
  defer @fs.remove(dir, recursive=true)
  let engine_path = "\{dir}/engine.sh"
  let session = "s-abrupt-eof"
  let root : @pathx.Absolute = @pathx.Path("\{dir}/root").resolve()
  write_session_record(root, session, [])
  let manager = new_engine_manager(engine_path)
  let emitted : Array[EngineEvent] = []
  let sink = EventSink(event => emitted.push(event))
  @async.with_task_group(group => {
    install_test_follower(engine_path, session, root, sink~, group~, manager~)
    guard manager.followers.get(session) is Some(follower) else {
      fail("expected follower")
    }
    let process = @process.spawn(
      group,
      "/bin/sh",
      ["-c", "exit 7"],
      stdin=FeedFromParent,
      stdout=Collect,
      no_wait=true,
    )
    let writer = process.stdin
    let reader = process.stdout
    let engine = test_serve_engine(
      session,
      writer,
      process,
      sink,
      phase=Running(run_id="r-abrupt-eof", compact_queued=false),
      session_root=root,
      follower~,
    )
    let sessions : Map[String, SessionSlot] = Map([])
    let slot = slot_for(sessions, session)
    slot.engine = Some(engine)
    manager.pump = Serving(sessions~)
    let stderr_task = group.spawn(no_wait=true, () => "")
    // The record is unreadable at EOF, so the drain this engine's exit runs
    // cannot complete and the actor has to stay behind.
    write_damaged_record(root, session)
    engine.run(manager, reader, stderr_task)

    // `run` returning is retirement: the dead handle left its slot, and its
    // run was closed without a record position it could not read.
    assert_true(slot.engine is None)
    let finishes = emitted.count_if(event => {
      event is Finished(payload) && payload.run_id == "r-abrupt-eof"
    })
    assert_eq(finishes, 1)
    // The follower outlived the engine precisely so a later caller can drain
    // it; once the record is readable again, that retry retires it.
    assert_true(
      manager.followers.get(session) is Some(current) &&
      physical_equal(current, follower),
    )
    write_session_record(root, session, [])
    stop_follower(manager, session, writer_exited=true)
    assert_true(follower.retired)
    group.return_immediately()
  })
}

///|
#cfg(not(platform="windows"))
async test "workspace detach drains an orphaned pending follower before commit" {
  let dir = @fs.tmpdir(prefix="openseek-detach-orphan-follower-")
  defer @fs.remove(dir, recursive=true)
  let global_root : @pathx.Absolute = @pathx.Path("\{dir}/global").resolve()
  let workspace : @pathx.Absolute = @pathx.Path("\{dir}/workspace").resolve()
  let workspaces = @workspaces.Registry(home=global_root.to_path())
  let root = @workspaces.store_root(workspace)
  let engine_path = "\{dir}/engine.sh"
  let session = "s-detach-orphan"
  @fsx.ensure_dir(workspace.to_path())
  let manager = new_engine_manager(engine_path, workspaces~)
  ignore(attach_workspace(manager, workspace.to_string(), _ => ()))
  write_session_record(root, session, [])
  let sessions : Map[String, SessionSlot] = Map([])
  manager.pump = Serving(sessions~)
  let emitted : Array[EngineEvent] = []
  let sink = EventSink(event => emitted.push(event))
  @async.with_task_group(group => {
    install_test_follower(engine_path, session, root, sink~, group~, manager~)
    guard manager.followers.get(session) is Some(follower) else {
      fail("expected follower")
    }
    write_damaged_record(root, session)
    stop_follower(manager, session, writer_exited=true) catch {
      EngineError(detail) => assert_true(detail.contains("session record"))
      error => raise error
    }
    assert_false(follower.retired)

    // The detach below drains the orphan, so the record has to be readable
    // again by then.
    write_session_record(root, session, [session_user_event(1, "tail")])
    // The drain has to finish before the workspace's removal is committed:
    // once the store is gone, nothing could read what the writer left.
    let mut drained_before_commit : Bool = false
    let detached = detach_workspace(manager, workspace.to_string(), _ => {
      drained_before_commit = follower.retired &&
        emitted.any(event => event is SessionCommit({ sequence: 1, .. }))
    })
    assert_true(drained_before_commit)
    assert_true(
      detached is Workspaces([], chat_root=None, conversation_workspace=None),
    )
    assert_true(manager.followers.get(session) is None)
    group.return_immediately()
  })
}

///|
#cfg(not(platform="windows"))
async test "workspace detach refuses an idle engine whose follower cannot drain" {
  let dir = @fs.tmpdir(prefix="openseek-detach-follower-stop-")
  defer @fs.remove(dir, recursive=true)
  let workspace : @pathx.Absolute = @pathx.Path("\{dir}/workspace").resolve()
  let root = @workspaces.store_root(workspace)
  let engine_path = "\{dir}/engine.sh"
  let session = "s-detach-fail"
  // Readable at baseline, damaged once the follower is watching: a spawn
  // over an unreadable record is refused before it gets this far.
  write_session_record(root, session, [])
  let manager = new_engine_manager(engine_path)
  let sink = EventSink(_ => ())
  @async.with_task_group(group => {
    install_test_follower(engine_path, session, root, sink~, group~, manager~)
    guard manager.followers.get(session) is Some(follower) else {
      fail("expected follower")
    }
    write_damaged_record(root, session)
    // The real EOF consumer reaches this state after its first failed final
    // scan: the child is gone and the consumer with it, but the follower is
    // still live. Detach must retry it and propagate the failure again — so
    // the fixture's child exits on its own and its close barrier is the
    // process task, exactly as it would be in production.
    let process = @process.spawn(
      group,
      "/bin/sh",
      ["-c", "exit 0"],
      stdin=FeedFromParent,
      no_wait=true,
    )
    let writer = process.stdin
    let engine = test_serve_engine(
      session,
      writer,
      process,
      sink,
      phase=Idle(last_run=Some("r-detach-fail")),
      session_root=root,
      follower~,
      condemned=true,
    )
    let sessions : Map[String, SessionSlot] = Map([])
    let slot = slot_for(sessions, session)
    slot.engine = Some(engine)
    manager.pump = Serving(sessions~)
    let detail = try {
      manager.close_engines_for_workspace(workspace)
      "no error"
    } catch {
      EngineError(detail) => detail
      error => "\{error}"
    }
    assert_true(detail.contains("session record"))
    assert_true(
      manager.followers.get(session) is Some(current) &&
      physical_equal(current, follower),
    )
    assert_false(follower.stopping)
    discard_follower_startup(manager, follower)
    group.return_immediately()
  })
}

///|
#cfg(not(platform="windows"))
async test "record stat failure is not mistaken for an empty final drain" {
  let dir = @fs.tmpdir(prefix="openseek-follower-stat-")
  defer @fs.remove(dir, recursive=true)
  let engine = "\{dir}/engine.sh"
  let root : @pathx.Absolute = @pathx.Path("\{dir}/root").resolve()
  // Opening the pinned record beneath a regular file deterministically raises
  // ENOTDIR. That failure must complete Stop as failed and leave the actor
  // installed, never masquerade as the ENOENT of a record never created.
  // The follower baselines over a real record first — the spawn path refuses
  // a record it cannot read — and the directory turns into a file after.
  write_session_record(root, "s-stat", [])
  let manager = new_engine_manager(engine)
  let sink = EventSink(_ => ())
  @async.with_task_group(group => {
    install_test_follower(engine, "s-stat", root, sink~, group~, manager~)
    guard manager.followers.get("s-stat") is Some(follower) else {
      fail("expected follower")
    }
    let record = @session_record.record_path(root, "s-stat")
    let session_dir = record.dirname()
    @fs.remove(session_dir.to_string(), recursive=true)
    @fs.write_text(
      session_dir.to_string(),
      "file",
      create_mode=CreateOrTruncate,
    )
    let detail = try {
      stop_follower(manager, "s-stat", writer_exited=true)
      "no error"
    } catch {
      EngineError(detail) => detail
      error => "\{error}"
    }
    // The reader takes the record's lock first, so ENOTDIR surfaces there —
    // still the failure this test is about, and still not the ENOENT that
    // would prove no record was ever created.
    assert_true(detail.contains("Not a directory"))
    assert_true(
      manager.followers.get("s-stat") is Some(current) &&
      physical_equal(current, follower),
    )
    assert_false(follower.stopping)
    discard_follower_startup(manager, follower)
    group.return_immediately()
  })
}

///|
#cfg(not(platform="windows"))
async test "root change retires the old follower before installing another" {
  let dir = @fs.tmpdir(prefix="openseek-follower-root-")
  defer @fs.remove(dir, recursive=true)
  let engine = "\{dir}/engine.sh"
  let manager = new_engine_manager(engine)
  let sink = EventSink(_ => ())
  let root_a : @pathx.Absolute = @pathx.Path("\{dir}/a").resolve()
  let root_b : @pathx.Absolute = @pathx.Path("\{dir}/b").resolve()
  // The same session id under two stores: installing the second follower
  // drains the first, which needs a readable record of its own.
  write_session_record(root_a, "s-root", [])
  write_session_record(root_b, "s-root", [])
  @async.with_task_group(group => {
    install_test_follower(engine, "s-root", root_a, sink~, group~, manager~)
    guard manager.followers.get("s-root") is Some(first) else {
      fail("expected first follower")
    }
    install_test_follower(engine, "s-root", root_b, sink~, group~, manager~)
    guard manager.followers.get("s-root") is Some(second) else {
      fail("expected replacement follower")
    }
    assert_false(physical_equal(first, second))
    assert_eq(second.root.to_string(), root_b.to_string())
    discard_follower_startup(manager, second)
  })
}

///|
#cfg(not(platform="windows"))
async test "one Load control message answers a bounded request batch" {
  let dir = @fs.tmpdir(prefix="openseek-follower-load-")
  defer @fs.remove(dir, recursive=true)
  let engine = "\{dir}/engine.sh"
  let root : @pathx.Absolute = @pathx.Path("\{dir}/root").resolve()
  write_session_record(root, "s-load", [session_user_event(1, "hello")])
  let manager = new_engine_manager(engine)
  let sink = EventSink(_ => ())
  @async.with_task_group(group => {
    install_test_follower(engine, "s-load", root, sink~, group~, manager~)
    guard manager.followers.get("s-load") is Some(follower) else {
      fail("expected follower")
    }
    let replies : Array[@async.Queue[FollowerLoadReply]] = []
    for _ in 0..<8 {
      let reply : @async.Queue[FollowerLoadReply] = Queue(kind=Blocking(1))
      replies.push(reply)
      follower.load_requests.put({ reply, active: true, })
    }
    follower.load_pending = true
    assert_true(follower.inbox.try_put(Load))
    // One scan answers the whole batch: every caller receives the very same
    // snapshot value, not one read each.
    let mut shared : @protocol.SessionDocument? = None
    for reply in replies {
      guard reply.get() is LoadOk(document) else { fail("expected a snapshot") }
      match shared {
        None => shared = Some(document)
        Some(first) => assert_true(physical_equal(first, document))
      }
    }
    guard shared is Some(document) else { fail("expected a snapshot") }
    assert_eq(session_max_sequence(document), 1)
    discard_follower_startup(manager, follower)
  })
}

///|
test "startup rollback closes waiters and preserves a successor identity" {
  let manager = new_engine_manager("unused")
  let abandoned = follower_state_fixture("s-startup")
  let reply : @async.Queue[FollowerLoadReply] = Queue(kind=Blocking(1))
  let request : FollowerLoadRequest = { reply, active: true, }
  assert_true(abandoned.load_requests.try_put(request))
  manager.followers["s-startup"] = abandoned
  discard_follower_startup(manager, abandoned)
  assert_true(manager.followers.get("s-startup") is None)
  assert_false(request.active)
  assert_true(reply.try_get() is Some(LoadStopped))
  assert_false(abandoned.inbox.try_put(Kick) catch { _ => false })

  let stale = follower_state_fixture("s-startup")
  let successor = follower_state_fixture("s-startup")
  manager.followers["s-startup"] = successor
  discard_follower_startup(manager, stale)
  assert_true(
    manager.followers.get("s-startup") is Some(current) &&
    physical_equal(current, successor),
  )
  assert_true(successor.inbox.try_put(Kick))
}

///|
test "pump reset completes every queued follower load" {
  let manager = new_engine_manager("unused")
  let follower = follower_state_fixture("s-reset")
  let reply : @async.Queue[FollowerLoadReply] = Queue(kind=Blocking(1))
  let request : FollowerLoadRequest = { reply, active: true, }
  assert_true(follower.load_requests.try_put(request))
  manager.followers["s-reset"] = follower
  manager.pump = Serving(sessions=Map([]))
  reset_engine_generation(manager, Ref(None))
  assert_true(manager.pump is Stopped)
  assert_true(manager.followers.get("s-reset") is None)
  assert_false(request.active)
  assert_true(reply.try_get() is Some(LoadStopped))
}

///|
async test "identity-scoped stop never retires a successor" {
  let manager = new_engine_manager("unused")
  let departed = follower_state_fixture("s-exit")
  let successor = follower_state_fixture("s-exit")
  manager.followers["s-exit"] = successor
  stop_follower_instance(manager, departed, writer_exited=false)
  assert_true(
    manager.followers.get("s-exit") is Some(current) &&
    physical_equal(current, successor),
  )
  assert_false(successor.stopping)
  assert_true(successor.inbox.try_get() is None)
}

///|
#cfg(not(platform="windows"))
async test "cancelling follower baseline removes its startup identity" {
  let dir = @fs.tmpdir(prefix="openseek-follower-cancel-")
  defer @fs.remove(dir, recursive=true)
  let engine = "\{dir}/engine.sh"
  let root : @pathx.Absolute = @pathx.Path("\{dir}/root").resolve()
  // A record long enough that its baseline spans many reads, so the cancel
  // below lands inside one instead of racing a read that already finished.
  write_session_record(
    root,
    "s-cancel",
    Array::makei(12_000, index => session_user_event(index + 1, "line")),
  )
  let manager = new_engine_manager(engine)
  let sink = EventSink(_ => ())
  @async.with_task_group(group => {
    let startup = group.spawn(() => {
      install_test_follower(engine, "s-cancel", root, sink~, group~, manager~)
    })
    while manager.followers.get("s-cancel") is None {
      @async.pause()
    }
    startup.cancel()
    let cancelled = try {
      startup.wait()
      false
    } catch {
      @async.WaitedTaskAlreadyCancelled => true
      _ => false
    }
    assert_true(cancelled)
    assert_true(manager.followers.get("s-cancel") is None)
    group.return_immediately()
  })
}

///|
async test "load request is queued before its collapsed control message" {
  let follower = follower_state_fixture("s-order")
  @async.with_task_group(group => {
    let caller = group.spawn(() => request_follower_load(follower))
    assert_true(follower.inbox.get() is Load)
    let request = follower.load_requests.get()
    assert_true(request.active)
    request.active = false
    request.reply.put(
      LoadOk({ version: None, id: None, system_prompt: None, events: Some([]), }),
    )
    assert_true(caller.wait() is LoadOk(_))
  })
}

///|
async test "backpressured load schedules the next control generation" {
  let follower = follower_state_fixture("s-backpressure")
  let placeholder : @async.Queue[FollowerLoadReply] = Queue(kind=Blocking(1))
  follower.load_requests.put({ reply: placeholder, active: false, })
  follower.load_pending = true
  @async.with_task_group(group => {
    let caller = group.spawn(() => request_follower_load(follower))
    @async.pause()
    // Freeing the sole request slot accepts and wakes the blocked caller.
    // Model the previous Load generation finishing before that caller runs.
    ignore(follower.load_requests.get())
    follower.load_pending = false
    assert_true(follower.inbox.get() is Load)
    let request = follower.load_requests.get()
    assert_true(request.active)
    request.active = false
    request.reply.put(
      LoadOk({ version: None, id: None, system_prompt: None, events: Some([]), }),
    )
    assert_true(caller.wait() is LoadOk(_))
  })
}

///|
async test "stop requires its generation proof when follower identity vanishes" {
  let manager = new_engine_manager("unused")
  let follower = follower_state_fixture("s-stop-proof")
  manager.followers["s-stop-proof"] = follower
  @async.with_task_group(group => {
    let caller = group.spawn(() => {
      try {
        stop_follower(manager, "s-stop-proof", writer_exited=false)
        "no error"
      } catch {
        EngineError(detail) => detail
        error => "\{error}"
      }
    })
    guard follower.inbox.get() is Stop(..) else { fail("expected Stop") }
    manager.followers.remove("s-stop-proof")
    let detail = caller.wait()
    assert_true(detail.contains("without completing"))

    let completed = follower_state_fixture("s-stop-complete")
    manager.followers["s-stop-complete"] = completed
    let successful = group.spawn(() => {
      stop_follower(manager, "s-stop-complete", writer_exited=false)
      true
    })
    guard completed.inbox.get() is Stop(generation=completed_generation, ..) else {
      fail("expected second Stop")
    }
    completed.completed_stop_generation = completed_generation
    completed.completed_stop_error = None
    manager.followers.remove("s-stop-complete")
    assert_true(successful.wait())
  })
}
