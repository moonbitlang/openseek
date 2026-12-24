///|
#cfg(not(platform="windows"))
fn has_finished_run(events : Array[EngineEvent], run_id : String) -> Bool {
  events.any(event => event is Finished(payload) && payload.run_id == run_id)
}

///|
/// The shell a fake engine runs to commit one durable Terminal before it
/// echoes the matching `agent_finished` — the real engine's append-then-emit
/// order. The run settles on the stream event alone; this is what gives the
/// follower a real record to tail, so a fixture exercises both halves the way
/// a live engine does.
///
/// The child reads its store location and identity from explicit arguments, so
/// this needs no paths baked in. The
/// next sequence is the record's line count: the header occupies line one, so
/// the first turn commits sequence 1 and each later one advances.
#cfg(not(platform="windows"))
fn commit_terminal_sh() -> String {
  // `\{newline}` is the two characters a shell `printf` format needs, not an
  // actual line break.
  let newline = "\\n"
  let script =
    $|session=""
    $|session_root=""
    $|for argument in "$@"; do
    $|  case "$argument" in
    $|    --session=*) session="${argument#--session=}" ;;
    $|    --session-root=*) session_root="${argument#--session-root=}" ;;
    $|  esac
    $|done
    $|record="$session_root/sessions/$session/openseek_session-$session.jsonl"
    $|mkdir -p "$session_root/sessions/$session"
    $|if [ ! -f "$record" ]; then
    $|  printf '{"version":1,"id":"%s","system_prompt":""}\{newline}' "$session" > "$record"
    $|fi
    $|printf '{"sequence":%s,"item":{"kind":"terminal","payload":{"kind":"finished","message":"ok"}}}\{newline}' "$(grep -c '' "$record")" >> "$record"
    $|
  script
}

///|
/// A workspace fixture for the run tests: `<root>/ws` attached as the only
/// registered workspace in `workspaces`.
/// Every run belongs to a workspace now, so a test that starts one registers
/// a real directory rather than relying on the removed scratch fallback.
/// Returns the path to send as the start payload's workspace.
async fn attach_run_workspace(
  workspaces : @workspaces.Registry,
  root : @pathx.Path,
) -> String {
  let workspace = root.join("ws")
  @fsx.ensure_dir(workspace)
  guard workspaces.global_store_root() is Some(global) else {
    fail("expected a global store under HOME")
  }
  @fsx.ensure_dir(global.to_path())
  @fs.write_text(
    global.join("workspaces.json").to_string(),
    ({ "workspaces": [workspace.to_string()] } : Json).stringify(),
    create_mode=CreateOrTruncate,
  )
  workspace.to_string()
}

///|
/// Point the manager at a stub custom endpoint. Every run test needs a
/// configured provider before `start_run` will spawn a child.
#cfg(not(platform="windows"))
async fn configure_custom_provider(manager : EngineManager) -> Unit {
  ignore(
    update_settings(manager, {
      provider: Some("custom"),
      providers: Some({
        "custom": {
          api_url: Some("https://example.invalid/chat/completions"),
          api_key: None,
        },
      }),
    }),
  )
}

///|
/// Serve `actor` in `group` and wait until its pump accepts commands: the
/// first thing every run test does after building the manager.
#cfg(not(platform="windows"))
async fn serve_until_pumping(
  actor : EngineActor,
  manager : EngineManager,
  sink : EventSink,
  group~ : @async.TaskGroup,
) -> Unit {
  group.spawn_bg(no_wait=true, allow_failure=true, () => {
    actor.run(sink, _ => ())
  })
  while manager.pump is Stopped {
    @async.sleep(1)
  }
}

///|
/// The default `start.run` payload for these tests: only the task, the
/// conversation and its workspace vary. The optional client knobs stay unset,
/// so a run takes the host's own defaults.
#cfg(not(platform="windows"))
fn test_start_payload(
  task : String,
  session~ : String,
  workspace~ : String,
  submission_id? : String,
) -> @protocol.StartPayload {
  {
    system_prompt: None,
    images: [],
    task,
    submission_id,
    model: None,
    thinking: None,
    reasoning_effort: None,
    approval: None,
    max_steps: None,
    session,
    workspace,
  }
}

///|
#cfg(not(platform="windows"))
async test "start echoes the client submission id in Started" {
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let dir = @fs.tmpdir(prefix="openseek-start-submission-")
  defer @fs.remove(dir, recursive=true)
  let root : @pathx.Path = Path(dir)
  let workspaces = @workspaces.Registry(home=root.join("home"))
  let workspace = attach_run_workspace(workspaces, root)
  let engine = root.join("bin/engine.sh")
  let seed = root.join("bin/toolchains/moonbit/macos-arm64")
  let runtime = root.join("runtime")
  prepare_fake_moonbit_seed(seed, version="0.10.0-test")
  prepare_fake_bundled_moonbit_home(
    runtime.join("toolchains/moonbit/macos-arm64"),
    version="0.10.0-test",
  )
  @fs.write_text(
    engine.to_string(),
    "#!/bin/sh\nif [ \"$1\" = \"sessions\" ]; then printf '%s' '{\"events\":[]}'; exit 0; fi\nprintf '%s' \"$(command -v moon)\" > selected-moon.tmp\nmv selected-moon.tmp selected-moon\nwhile IFS= read -r line; do :; done\n",
    create_mode=CreateOrTruncate,
  )
  assert_eq(@process.run("chmod", ["+x", engine.to_string()]).exit_code, 0)
  let selected_seed = root.join("explicit seed")
  let selected_home = runtime.join("toolchains/moonbit/linux-x64")
  prepare_fake_moonbit_seed(selected_seed, version="explicit-test")
  prepare_fake_bundled_moonbit_home(selected_home, version="explicit-test")
  guard @moonbit.bundled_source(
      platform="linux-x64",
      host_platform="Linux-x86_64",
      seed_dir=selected_seed.resolve().to_string(),
    )
    is Some(source) else {
    fail("test fixture seed marker is missing")
  }
  let actor = new_engine_actor(
    engine.to_string(),
    runtime_dir=runtime,
    workspaces~,
    moonbit=source,
  )
  let manager = actor.manager()
  configure_custom_provider(manager)
  let emitted : Array[EngineEvent] = []
  // Starts are durable now, so each test owns a fresh conversation record
  // instead of sharing a fixed id across test processes.
  let session = "s-\{mint_run_id()}"
  let sink = EventSink(event => emitted.push(event))
  @async.with_task_group(group => {
    serve_until_pumping(actor, manager, sink, group~)
    ignore(
      start_run(
        sink,
        manager,
        test_start_payload(
          "hello",
          session~,
          workspace~,
          submission_id="submission-start",
        ),
      ),
    )
    let mut echoed : String? = None
    for event in emitted {
      if event is Started(payload) {
        echoed = payload.submission_id
      }
    }
    assert_eq(echoed, Some("submission-start"))
    let marker = @pathx.Path(workspace).join("selected-moon")
    @async.with_timeout(5000, () => {
      while !@fsx.exists(marker) {
        @async.sleep(5)
      }
    })
    assert_eq(
      @fsx.read_text(marker),
      selected_home.resolve().join("bin/moon").to_string(),
    )
    group.return_immediately()
  })
}

///|
/// A goal is the one command with no lifecycle event behind it, so its reply
/// is only truthful if it waits for the writer. Both halves matter: the reply
/// must arrive when the command reaches stdin — otherwise the op hangs — and
/// must not arrive when it does not.
#cfg(not(platform="windows"))
async test "native commands share writer delivery and preserve turn ownership" {
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let dir = @fs.tmpdir(prefix="openseek-goal-ack-")
  defer @fs.remove(dir, recursive=true)
  let root : @pathx.Path = Path(dir)
  let workspaces = @workspaces.Registry(home=root.join("home"))
  let workspace = attach_run_workspace(workspaces, root)
  let engine = root.join("bin/engine.sh")
  let seed = root.join("bin/toolchains/moonbit/macos-arm64")
  let runtime = root.join("runtime")
  let received = root.join("received")
  let launch_args = root.join("launch-args")
  prepare_fake_moonbit_seed(seed, version="0.10.0-test")
  prepare_fake_bundled_moonbit_home(
    runtime.join("toolchains/moonbit/macos-arm64"),
    version="0.10.0-test",
  )
  // Echoes every command it reads back into a file, so the test can check the
  // goal really left the host rather than only that the op returned.
  @fs.write_text(
    engine.to_string(),
    "#!/bin/sh\nif [ \"$1\" = \"sessions\" ]; then printf '%s' '{\"events\":[]}'; exit 0; fi\nfor arg in \"$@\"; do case \"$arg\" in --system-prompt-file=*) printf '%s\\n' \"${arg#--system-prompt-file=}\" >> '\{launch_args}';; esac; done\nwhile IFS= read -r line; do printf '%s\\n' \"$line\" >> '\{received}'; done\n",
    create_mode=CreateOrTruncate,
  )
  assert_eq(@process.run("chmod", ["+x", engine.to_string()]).exit_code, 0)
  let actor = new_engine_actor(
    engine.to_string(),
    runtime_dir=runtime,
    workspaces~,
  )
  let manager = actor.manager()
  configure_custom_provider(manager)
  let session = "s-\{mint_run_id()}"
  let active : Ref[String?] = Ref(None)
  let sink = EventSink(event => {
    if event is Started(payload) {
      active.val = Some(payload.run_id)
    }
  })
  @async.with_task_group(group => {
    serve_until_pumping(actor, manager, sink, group~)
    let custom_prompt = "  Custom instructions\n中文\n"
    let settings : @protocol.SessionCommandSettings = {
      system_prompt: Some(custom_prompt),
      session,
      model: None,
      thinking: None,
      reasoning_effort: None,
      approval: None,
      max_steps: None,
      workspace,
    }
    for
      command in (
        [
          GoalSet(text="keep the build green", auto=false),
          GoalClear,
          JobsSnapshot(request_id="native-request"),
        ] : Array[@wire.Command]) {
      assert_true(
        session_command(sink, manager, { settings, command, run_id: None, }).accepted,
      )
    }
    assert_true(
      session_command(sink, manager, {
        settings,
        run_id: None,
        command: Prompt(
          content=Content([Text("native prompt")]),
          submission_id=Some("native-prompt"),
        ),
      }).accepted,
    )
    let run_id = active.val.unwrap()
    for (scope, target) in [(session, "old-run"), ("other-session", run_id)] {
      let refused = try {
        ignore(
          session_command(sink, manager, {
            settings: { ..settings, session: scope, },
            run_id: Some(target),
            command: Cancel,
          }),
        )
        false
      } catch {
        EngineError(_) => true
        _ => false
      }
      assert_true(refused)
    }
    assert_true(
      session_command(sink, manager, {
        settings,
        run_id: Some(run_id),
        command: Steer(
          content=Content([Text("native steer")]),
          submission_id=Some("native-steer"),
        ),
      }).accepted,
    )
    assert_true(
      session_command(sink, manager, {
        settings,
        run_id: Some(run_id),
        command: Cancel,
      }).accepted,
    )
    assert_true(
      session_command(sink, manager, {
        settings,
        run_id: Some(run_id),
        command: Compact,
      }).accepted,
    )
    let refused = try {
      ignore(
        session_command(sink, manager, {
          settings,
          command: Compact,
          run_id: None,
        }),
      )
      false
    } catch {
      EngineError(_) => true
      _ => false
    }
    assert_true(refused)
    // The reply already means the bytes left this host, so the child has them
    // or is about to; only its append is asynchronous.
    assert_true(
      @async.with_timeout_opt(3000, () => {
        while !@fsx.exists(received) ||
              !@fs.read_text(received.to_string()).contains(
                "\"command\":\"compact\"",
              ) {
          @async.sleep(1)
        }
      })
      is Some(_),
    )
    assert_true(
      @fs.read_text(received.to_string()).contains("keep the build green"),
    )
    let lines = [
      for line in @fs.read_text(received.to_string()).trim().split("\n") => {
        @json.parse(line)
      }
    ]
    assert_eq(lines.length(), 7)
    assert_true(lines[1] is { "command": "goal", "action": "clear", .. })
    assert_true(
      lines[2]
      is { "command": "jobs_snapshot", "request_id": "native-request", .. },
    )
    assert_true(
      lines[3] is { "command": "prompt", "submission_id": "native-prompt", .. },
    )
    assert_true(
      lines[4] is { "command": "steer", "submission_id": "native-steer", .. },
    )
    assert_true(lines[5] is { "command": "cancel", .. })
    assert_true(lines[6] is { "command": "compact", .. })
    // A goal and a first prompt can each create the session's engine. Both
    // must preserve the draft's creation choice through the shared command API.
    assert_true(
      session_command(sink, manager, {
        settings: { ..settings, session: "\{session}-prompt", },
        run_id: None,
        command: Prompt(
          content=Content([Text("first native prompt")]),
          submission_id=Some("first-native-prompt"),
        ),
      }).accepted,
    )
    @async.with_timeout(3000, () => {
      while !@fsx.exists(launch_args) ||
            @fsx.read_text(launch_args).trim().split("\n").count() < 2 {
        @async.sleep(1)
      }
    })
    let launches = @fsx.read_text(launch_args).trim().split("\n").collect()
    assert_eq(launches.length(), 2)
    for path in launches {
      assert_eq(@fsx.read_text(Path(path.to_owned())), custom_prompt)
    }
    group.return_immediately()
  })
}

///|
/// The other half: a command discarded before it could be written answers its
/// sender rather than leaving it waiting for an acknowledgement that can no
/// longer come. This is what a queued goal hits when an earlier write fails or
/// the child exits.
#cfg(not(platform="windows"))
async test "a discarded command answers its sender" {
  @async.with_task_group(group => {
    let process = @process.spawn(
      group,
      "/bin/sh",
      ["-c", "sleep 30"],
      stdin=FeedFromParent,
      cancel_handler=@process.graceful_cancel(timeout=10),
      no_wait=true,
    )
    let writer = process.stdin
    let engine = test_serve_engine(
      "s-discard",
      writer,
      process,
      EventSink(_ => ()),
      phase=Idle(last_run=None),
    )
    let ack : @async.Queue[EngineError?] = Queue(kind=Blocking(1))
    assert_true(
      engine.submit(
        @protocol.goal_clear(),
        failure_reason="failed to write the goal",
        ack~,
      ),
    )
    engine.discard_commands("the engine exited")
    guard ack.try_get() is Some(Some(EngineError(reason))) else {
      fail("expected the discarded command to answer its sender")
    }
    assert_eq(reason, "the engine exited")
    // Discarding also condemns the engine, in the same synchronous step.
    assert_true(engine.condemned)
    assert_false(
      engine.submit(@protocol.goal_clear(), failure_reason="unreachable"),
    )
    group.return_immediately()
  })
}

///|
#cfg(not(platform="windows"))
async test "setup failure retires the writer before an immediate next start" {
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let dir = @fs.tmpdir(prefix="openseek-setup-failed-seam-")
  defer @fs.remove(dir, recursive=true)
  let root : @pathx.Path = Path(dir)
  let workspaces = @workspaces.Registry(home=root.join("home"))
  let workspace = attach_run_workspace(workspaces, root)
  let engine = root.join("bin/engine.sh")
  let seed = root.join("bin/toolchains/moonbit/macos-arm64")
  let runtime = root.join("runtime")
  let count = root.join("count")
  let old_done = root.join("old-done")
  let overlapped = root.join("overlapped")
  prepare_fake_moonbit_seed(seed, version="0.10.0-test")
  prepare_fake_bundled_moonbit_home(
    runtime.join("toolchains/moonbit/macos-arm64"),
    version="0.10.0-test",
  )
  @fs.write_text(
    engine.to_string(),
    "#!/bin/sh\nif [ \"$1\" = \"sessions\" ]; then printf '%s' '{\"events\":[]}'; exit 0; fi\nn=0\nif [ -f '\{count}' ]; then n=$(cat '\{count}'); fi\nn=$((n + 1))\nprintf '%s' \"$n\" > '\{count}'\nif [ \"$n\" -eq 1 ]; then\n  IFS= read -r line || exit 0\n  printf '%s\\n' '{\"event\":\"agent_setup_failed\",\"error\":\"boom\"}'\n  sleep 1\n  printf '%s\\n' '{\"event\":\"turn_failed\",\"error\":\"append failed\"}'\n  printf '' > '\{old_done}'\n  exit 0\nfi\nif [ ! -f '\{old_done}' ]; then printf '' > '\{overlapped}'; fi\nwhile IFS= read -r line; do\n\{commit_terminal_sh()}  printf '%s\\n' '{\"event\":\"agent_finished\",\"answer\":\"ok\"}'\ndone\n",
    create_mode=CreateOrTruncate,
  )
  assert_eq(@process.run("chmod", ["+x", engine.to_string()]).exit_code, 0)
  let actor = new_engine_actor(
    engine.to_string(),
    runtime_dir=runtime,
    workspaces~,
  )
  let manager = actor.manager()
  configure_custom_provider(manager)
  let emitted : Array[EngineEvent] = []
  let session = "s-\{mint_run_id()}"
  let sink = EventSink(event => emitted.push(event))
  @async.with_task_group(group => {
    serve_until_pumping(actor, manager, sink, group~)
    let first = start_run(
        sink,
        manager,
        test_start_payload("first", session~, workspace~),
      ).run_id
    assert_true(
      @async.with_timeout_opt(3000, () => {
        while !has_finished_run(emitted, first) {
          @async.sleep(1)
        }
      })
      is Some(_),
    )
    // The run settled on the event that ended its turn, not on the child's
    // exit: the engine is still draining here, but no longer live, so nothing
    // can address it — including a Stop aimed at the run that just closed.
    if manager.serving().get(session) is Some(slot) {
      assert_true(slot.live() is None)
    }
    assert_true(cancel_run(manager, { run_id: Some(first), }).run_id is None)
    let second = start_run(
      sink,
      manager,
      test_start_payload("second", session~, workspace~),
    )
    assert_eq(second.status, "accepted")
    assert_true(@fsx.exists(old_done))
    assert_false(@fsx.exists(overlapped))
    // The spawn counter is written before the fake engine commits its
    // terminal record. Wait for that append to finish before cancelling the
    // shell, or its mkdir child can race recursive workspace cleanup.
    assert_true(
      @async.with_timeout_opt(3000, () => {
        while !has_finished_run(emitted, second.run_id) {
          @async.sleep(1)
        }
      })
      is Some(_),
    )
    assert_eq(@fs.read_text(count.to_string()), "2")
    // Let the second run finish before teardown: its engine commits its
    // terminal record under the workspace, and a commit still in flight would
    // race the recursive removal of the test directory.
    assert_true(
      @async.with_timeout_opt(3000, () => {
        while !has_finished_run(emitted, second.run_id) {
          @async.sleep(1)
        }
      })
      is Some(_),
    )
    let first_finishes = emitted.count_if(event => {
      event is Finished(payload) && payload.run_id == first
    })
    assert_eq(first_finishes, 1)
    assert_true(has_finished_run(emitted, second.run_id))
    group.return_immediately()
  })
}

///|
/// The prompt is far larger than the pipe buffer and the child never reads,
/// so the write is still in flight when the child dies. Submission itself
/// never waits for it — that is what removed the cancel-after-public window
/// this test used to cover — and the run is still settled exactly once,
/// whether the writer's failure or the consumer's EOF gets there first.
#cfg(not(platform="windows"))
async test "a prompt bigger than the pipe still settles exactly once" {
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let dir = @fs.tmpdir(prefix="openseek-backpressured-command-")
  defer @fs.remove(dir, recursive=true)
  let root : @pathx.Path = Path(dir)
  let workspaces = @workspaces.Registry(home=root.join("home"))
  let workspace = attach_run_workspace(workspaces, root)
  let engine = root.join("bin/engine.sh")
  let seed = root.join("bin/toolchains/moonbit/macos-arm64")
  let runtime = root.join("runtime")
  prepare_fake_moonbit_seed(seed, version="0.10.0-test")
  prepare_fake_bundled_moonbit_home(
    runtime.join("toolchains/moonbit/macos-arm64"),
    version="0.10.0-test",
  )
  // Deliberately never read stdin, then die with the prompt still half
  // written: the JSONL frame on the wire is partial, so the handle must
  // become unusable and the run must be reported as failed.
  @fs.write_text(
    engine.to_string(),
    "#!/bin/sh\nif [ \"$1\" = \"sessions\" ]; then printf '%s' '{\"events\":[]}'; exit 0; fi\nsleep 1\n",
    create_mode=CreateOrTruncate,
  )
  assert_eq(@process.run("chmod", ["+x", engine.to_string()]).exit_code, 0)
  let actor = new_engine_actor(
    engine.to_string(),
    runtime_dir=runtime,
    workspaces~,
  )
  let manager = actor.manager()
  configure_custom_provider(manager)
  let emitted : Array[EngineEvent] = []
  let session = "s-\{mint_run_id()}"
  let started : Ref[String?] = Ref(None)
  let sink = EventSink(event => {
    if event is Started(payload) {
      started.val = Some(payload.run_id)
    }
    emitted.push(event)
  })
  @async.with_task_group(group => {
    serve_until_pumping(actor, manager, sink, group~)
    // Returns without waiting for the 4MB to reach the child.
    let reply = start_run(
      sink,
      manager,
      test_start_payload("x".repeat(4_000_000), session~, workspace~),
    )
    assert_eq(reply.status, "accepted")
    assert_eq(started.val, Some(reply.run_id))
    let run_id = reply.run_id
    assert_true(
      @async.with_timeout_opt(10_000, () => {
        while !has_finished_run(emitted, run_id) {
          @async.sleep(1)
        }
      })
      is Some(_),
    )
    // Both the writer's failed write and the consumer's EOF want to settle
    // this run; they share the engine's phase, so only one of them does.
    let finishes = emitted.count_if(event => {
      event is Finished(payload) && payload.run_id == run_id
    })
    assert_eq(finishes, 1)
    assert_true(open_run_engine(manager, run_id~) is None)
    group.return_immediately()
  })
}

///|
#cfg(not(platform="windows"))
async test "named session retries after its first prompt creates no record" {
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let dir = @fs.tmpdir(prefix="openseek-first-prompt-retry-")
  defer @fs.remove(dir, recursive=true)
  let root : @pathx.Path = Path(dir)
  let workspaces = @workspaces.Registry(home=root.join("home"))
  let engine = root.join("bin/engine.sh")
  let seed = root.join("bin/toolchains/moonbit/macos-arm64")
  let runtime = root.join("runtime")
  let workspace = attach_run_workspace(workspaces, root)
  // The conversation's record lives in its workspace's in-project store.
  let store = root.join("ws/.openseek")
  let count = root.join("serve-count")
  let first_ready = root.join("first-ready")
  let session = "s-\{mint_run_id()}"
  prepare_fake_moonbit_seed(seed, version="0.10.0-test")
  prepare_fake_bundled_moonbit_home(
    runtime.join("toolchains/moonbit/macos-arm64"),
    version="0.10.0-test",
  )
  // No first-turn record exists to read. The first serve process creates only
  // the session directory, never reads stdin, and dies with the large prompt's
  // JSONL frame still partial. The successor accepts a normal prompt and
  // finishes it.
  @fs.write_text(
    engine.to_string(),
    "#!/bin/sh\nif [ \"$1\" = \"sessions\" ]; then\n  printf '%s\\n' 'session record does not exist' >&2\n  exit 7\nfi\nn=0\nif [ -f '\{count}' ]; then n=$(cat '\{count}'); fi\nn=$((n + 1))\nprintf '%s' \"$n\" > '\{count}'\nif [ \"$n\" -eq 1 ]; then\n  mkdir -p '\{store}/sessions/\{session}'\n  printf '' > '\{first_ready}'\n  exec sleep 1\nfi\nwhile IFS= read -r line; do\n\{commit_terminal_sh()}  printf '%s\\n' '{\"event\":\"agent_finished\",\"answer\":\"ok\"}'\ndone\n",
    create_mode=CreateOrTruncate,
  )
  assert_eq(@process.run("chmod", ["+x", engine.to_string()]).exit_code, 0)
  let actor = new_engine_actor(
    engine.to_string(),
    runtime_dir=runtime,
    workspaces~,
  )
  let manager = actor.manager()
  configure_custom_provider(manager)
  let emitted : Array[EngineEvent] = []
  let started : Ref[String?] = Ref(None)
  let sink = EventSink(event => {
    if event is Started(payload) {
      started.val = Some(payload.run_id)
    }
    emitted.push(event)
  })
  @async.with_task_group(group => {
    serve_until_pumping(actor, manager, sink, group~)
    let first = start_run(
      sink,
      manager,
      test_start_payload("x".repeat(4_000_000), session~, workspace~),
    )
    assert_eq(first.status, "accepted")
    assert_eq(started.val, Some(first.run_id))
    assert_true(
      @async.with_timeout_opt(3000, () => {
        while !@fsx.exists(first_ready) {
          @async.sleep(1)
        }
      })
      is Some(_),
    )
    assert_true(@fsx.is_dir(store.join("sessions").join(session)))
    assert_false(
      @fsx.exists(@session_record.record_path(store.resolve(), session)),
    )
    let first_run_id = first.run_id
    assert_true(
      @async.with_timeout_opt(10_000, () => {
        while !has_finished_run(emitted, first_run_id) {
          @async.sleep(1)
        }
      })
      is Some(_),
    )
    assert_true(
      @async.with_timeout_opt(10_000, () => {
        while manager.followers.get(session) is Some(_) {
          @async.sleep(1)
        }
      })
      is Some(_),
    )

    let second = start_run(
      sink,
      manager,
      test_start_payload("retry", session~, workspace~),
    )
    assert_eq(second.status, "accepted")
    let second_run_id = second.run_id
    assert_true(
      @async.with_timeout_opt(3000, () => {
        while !has_finished_run(emitted, second_run_id) {
          @async.sleep(1)
        }
      })
      is Some(_),
    )
    assert_eq(@fs.read_text(count.to_string()), "2")
    group.return_immediately()
  })
}

///|
#cfg(not(platform="windows"))
async test "session load preserves a future item without hiding known events" {
  let dir = @fs.tmpdir(prefix="openseek-load-future-item-")
  defer @fs.remove(dir, recursive=true)
  let workspaces = @workspaces.Registry(home=Path("\{dir}/global"))
  // A hint-less load resolves the store from where the record actually
  // lives, so the record goes in an attached workspace's own store.
  ignore(attach_run_workspace(workspaces, Path(dir)))
  write_session_record(
    @pathx.Path("\{dir}/ws/.openseek").resolve(),
    "s-future",
    [
      session_user_event(1, "question"),
      "{\"sequence\":2,\"item\":{\"kind\":\"future_item\",\"payload\":{\"value\":42}}}",
      "{\"sequence\":3,\"item\":{\"kind\":\"assistant\",\"payload\":{\"content\":\"answer\"}}}",
    ],
  )
  // The engine path is never resolved: an idle conversation's transcript is
  // read in this process.
  let reply = load_session(
    new_engine_manager("\{dir}/engine.sh", workspaces~),
    { session: "s-future", workspace: None, },
  )
  guard reply.session.events is Some(events) else {
    fail("expected session events")
  }
  assert_eq(events.length(), 3)
  assert_true(events[1].item is Unknown(_))
  assert_eq(reply.watermark, Some(3))
}

///|
#cfg(not(platform="windows"))
async test "archived session load reads without restoring the record" {
  let dir = @fs.tmpdir(prefix="openseek-load-archived-")
  defer @fs.remove(dir, recursive=true)
  let workspaces = @workspaces.Registry(home=Path("\{dir}/global"))
  // A hint-less load resolves the store from where the record actually
  // lives, so the record goes in an attached workspace's own store.
  ignore(attach_run_workspace(workspaces, Path(dir)))
  let store = "\{dir}/ws/.openseek"
  write_session_record(
    @pathx.Path("\{store}/archived").resolve(),
    "s-archived",
    [
      session_user_event(1, "question"),
      "{\"sequence\":2,\"item\":{\"kind\":\"assistant\",\"payload\":{\"content\":\"answer\"}}}",
    ],
  )
  let manager = new_engine_manager("\{dir}/engine.sh", workspaces~)
  let reply = load_archived_session(manager, {
    session: "s-archived",
    workspace: None,
  })
  guard reply.session.events is Some(events) else {
    fail("expected archived session events")
  }
  assert_eq(events.length(), 2)
  assert_eq(reply.watermark, Some(2))
  assert_true(@fsx.is_dir(Path("\{store}/archived/sessions/s-archived")))
  assert_false(@fsx.exists(Path("\{store}/sessions/s-archived")))
  assert_true(manager.record_guards.is_empty())
}

///|
#cfg(not(platform="windows"))
async test "load rejects a detached workspace hint instead of probing global" {
  let dir = @fs.tmpdir(prefix="openseek-load-detached-")
  defer @fs.remove(dir, recursive=true)
  let marker = "\{dir}/engine-ran"
  let engine = "\{dir}/engine.sh"
  let workspaces = @workspaces.Registry(home=Path(dir))
  @fsx.ensure_dir(Path("\{dir}/sessions/s-detached"))
  @fs.write_text(
    engine,
    "#!/bin/sh\nprintf '' > '\{marker}'\nprintf '%s' '{\"events\":[]}'\n",
    create_mode=CreateOrTruncate,
  )
  assert_eq(@process.run("chmod", ["+x", engine]).exit_code, 0)
  let manager = new_engine_manager(engine, workspaces~)
  let detail = try {
    ignore(
      load_session(manager, {
        session: "s-detached",
        workspace: Some("\{dir}/detached-workspace"),
      }),
    )
    "no error"
  } catch {
    EngineError(detail) => detail
    error => "\{error}"
  }
  assert_true(detail.contains("not a registered workspace"))
  assert_false(@fsx.exists(Path(marker)))
}

///|
#cfg(not(platform="windows"))
async test "workspace detach refuses a running conversation without hiding it" {
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  // The registry canonicalizes workspace paths, so build the fixture from
  // the tmpdir's physical spelling (`/tmp` is a symlink on macOS).
  let root : @pathx.Path = Path(
    @fs.realpath(@fs.tmpdir(prefix="openseek-detach-running-")),
  )
  defer @fs.remove(root.to_string(), recursive=true)
  let global_store = root.join("global")
  let workspace = root.join("workspace")
  let engine = root.join("bin/engine.sh")
  let runtime = root.join("runtime")
  let workspaces = @workspaces.Registry(home=global_store)
  @fsx.ensure_dir(workspace)
  prepare_fake_moonbit_seed(
    root.join("bin/toolchains/moonbit/macos-arm64"),
    version="0.10.0-test",
  )
  prepare_fake_bundled_moonbit_home(
    runtime.join("toolchains/moonbit/macos-arm64"),
    version="0.10.0-test",
  )
  @fs.write_text(
    engine.to_string(),
    "#!/bin/sh\nif [ \"$1\" = \"sessions\" ]; then printf '%s' '{\"events\":[]}' ; exit 0; fi\nwhile IFS= read -r line; do sleep 30; done\n",
    create_mode=CreateOrTruncate,
  )
  assert_eq(@process.run("chmod", ["+x", engine.to_string()]).exit_code, 0)
  let actor = new_engine_actor(
    engine.to_string(),
    runtime_dir=runtime,
    workspaces~,
  )
  let manager = actor.manager()
  configure_custom_provider(manager)
  let sink = EventSink(_ => ())
  @async.with_task_group(group => {
    serve_until_pumping(actor, manager, sink, group~)
    ignore(attach_workspace(manager, workspace.to_string(), _ => ()))
    let reply = start_run(
      sink,
      manager,
      test_start_payload(
        "keep running",
        session="s-detach-running",
        workspace=workspace.to_string(),
      ),
    )
    assert_eq(reply.status, "accepted")
    let committed : Ref[Bool] = Ref(false)
    let detail = try {
      ignore(
        detach_workspace(manager, workspace.to_string(), _ => {
          committed.val = true
        }),
      )
      "no error"
    } catch {
      EngineError(detail) => detail
      error => "\{error}"
    }
    assert_true(detail.contains("still running"))
    assert_false(committed.val)
    guard workspace.to_absolute() is Some(workspace_path) else {
      fail("expected an absolute workspace fixture")
    }
    assert_true(workspaces.registered().contains(workspace_path))
    group.return_immediately()
  })
}

///|
#cfg(not(platform="windows"))
async test "workspace detach drains an idle writer and its follower first" {
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  // The registry canonicalizes workspace paths, so build the fixture from
  // the tmpdir's physical spelling (`/tmp` is a symlink on macOS).
  let root : @pathx.Path = Path(
    @fs.realpath(@fs.tmpdir(prefix="openseek-detach-idle-")),
  )
  defer @fs.remove(root.to_string(), recursive=true)
  let global_store = root.join("global")
  let workspace = root.join("workspace")
  let engine = root.join("bin/engine.sh")
  let runtime = root.join("runtime")
  let exited = root.join("writer-exited")
  let workspaces = @workspaces.Registry(home=global_store)
  @fsx.ensure_dir(workspace)
  prepare_fake_moonbit_seed(
    root.join("bin/toolchains/moonbit/macos-arm64"),
    version="0.10.0-test",
  )
  prepare_fake_bundled_moonbit_home(
    runtime.join("toolchains/moonbit/macos-arm64"),
    version="0.10.0-test",
  )
  @fs.write_text(
    engine.to_string(),
    "#!/bin/sh\nif [ \"$1\" = \"sessions\" ]; then printf '%s' '{\"events\":[]}' ; exit 0; fi\nwhile IFS= read -r line; do\n\{commit_terminal_sh()}  printf '%s\\n' '{\"event\":\"agent_finished\",\"answer\":\"ok\"}'\ndone\nprintf '' > '\{exited}'\n",
    create_mode=CreateOrTruncate,
  )
  assert_eq(@process.run("chmod", ["+x", engine.to_string()]).exit_code, 0)
  let actor = new_engine_actor(
    engine.to_string(),
    runtime_dir=runtime,
    workspaces~,
  )
  let manager = actor.manager()
  configure_custom_provider(manager)
  let events : Array[EngineEvent] = []
  let sink = EventSink(event => events.push(event))
  @async.with_task_group(group => {
    serve_until_pumping(actor, manager, sink, group~)
    ignore(attach_workspace(manager, workspace.to_string(), _ => ()))
    let reply = start_run(
      sink,
      manager,
      test_start_payload(
        "finish",
        session="s-detach-idle",
        workspace=workspace.to_string(),
      ),
    )
    let run_id = reply.run_id
    assert_true(
      @async.with_timeout_opt(3000, () => {
        while !has_finished_run(events, run_id) {
          @async.sleep(1)
        }
      })
      is Some(_),
    )
    let committed : Ref[Bool] = Ref(false)
    let detached = detach_workspace(manager, workspace.to_string(), _ => {
      committed.val = true
    })
    assert_true(committed.val)
    assert_true(
      detached is Workspaces([], chat_root=None, conversation_workspace=None),
    )
    assert_true(@fsx.exists(exited))
    assert_true(manager.followers.get("s-detach-idle") is None)
    guard manager.pump is Serving(sessions~) else {
      fail("engine pump stopped during detach")
    }
    assert_true(sessions.get("s-detach-idle") is None)
    group.return_immediately()
  })
}

///|
/// Both refusals land before the op can touch an engine, so no fake one is
/// needed — reaching a live engine is precisely what they must prevent.
async test "a goal request is refused before it can reach the wrong engine" {
  let manager = new_engine_manager("/nonexistent/engine")
  async fn refusal(command : @wire.Command) -> String {
    try {
      ignore(
        session_command(EventSink(_ => ()), manager, {
          command,
          run_id: None,
          settings: {
            system_prompt: None,
            session: "s-goal",
            model: None,
            thinking: None,
            reasoning_effort: None,
            approval: None,
            max_steps: None,
            workspace: "/project",
          },
        }),
      )
      "no error"
    } catch {
      EngineError(detail) => detail
      error => "\{error}"
    }
  }
  assert_true(
    refusal(GoalSet(text="ship it", auto=true)).contains(
      "autonomous goal continuation is not supported yet",
    ),
  )
  assert_true(
    refusal(GoalSet(text="  ", auto=false)).contains(
      "goal text must not be empty",
    ),
  )
  assert_false(
    refusal(GoalSet(text="ship it", auto=false)).contains("not supported yet"),
  )
}
