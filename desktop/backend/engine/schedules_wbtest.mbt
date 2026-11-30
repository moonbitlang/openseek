///|
fn schedule_fixture(
  id : String,
  at : Int64,
  timing : @protocol.ScheduleTiming,
) -> @protocol.ScheduleEntry {
  {
    id,
    spec: {
      name: id,
      task: "inspect the project",
      workspace: Some("/workspace"),
      model: None,
      timing,
      timeout_minutes: 1,
    },
    enabled: true,
    run_requested: false,
    skipped: None,
    next_at: Some(at),
  }
}

///|
/// The state a change produced, failing the test when the host refused it.
fn changed(
  reply : @protocol.ScheduleChangeReply,
) -> @protocol.SchedulesReply raise {
  guard reply is Changed(state) else {
    fail("the host refused the schedule change: \{reply.to_json().stringify()}")
  }
  state
}

///|
/// End a host's hold on the store, the way the operating system does when
/// the process exits.
///
/// Closing the file is not enough here. The lock belongs to the open file,
/// not to this descriptor, and tests running beside this one start child
/// processes: a child being started holds a copy of every descriptor until
/// its exec closes them, and the lock with it. A real owner's exit can leave
/// the lock held for those few milliseconds too, which is why a host asks
/// again on its next call; a test asks once, so it releases the lock itself.
fn exit_host(service : Schedules) -> Unit {
  if service.ownership is Some(file) {
    file.unlock()
    file.close()
    service.ownership = None
  }
}

///|
async test "a scheduled run that left no session reports its exit code" {
  let folder = @fs.tmpdir(prefix="schedules-no-session-")
  defer @fs.remove(folder, recursive=true)
  let run : @protocol.ScheduleRun = {
    id: "r",
    schedule_id: "s",
    name: "s",
    // The run record holds a resource path (`/c:/…` on Windows), not a
    // native one.
    workspace: @pathx.Path(@fs.realpath(folder)).resolve().resource_path(),
    session: "scheduled-r",
    started_at: 1000,
    finished_at: None,
    status: Running,
    log_path: "/runtime/r.log",
  }
  assert_eq(
    scheduled_session_result(run, exit_code=3),
    Failed("CLI exited with code 3; see the run log"),
  )
}

///|
test "schedule recovery skips downtime without delaying a future deadline" {
  let future = schedule_fixture("future", 180000, Every(1))
  let missed = schedule_fixture("missed", 1000, Every(1))
  let once = schedule_fixture("once", 1000, Once(1000))
  let run : @protocol.ScheduleRun = {
    id: "r",
    schedule_id: "missed",
    name: "missed",
    workspace: "/workspace",
    session: "scheduled-r",
    started_at: 1000,
    finished_at: None,
    status: Running,
    log_path: "/runtime/r.log",
  }
  let state = recover_schedules(
    { entries: [future, missed, once], runs: [run], },
    120000,
  )
  assert_eq(state.entries[0].next_at, Some(180000))
  assert_eq(state.entries[1].next_at, Some(180000))
  assert_eq(state.entries[2].next_at, None)
  assert_false(state.entries[2].enabled)
  assert_true(state.runs[0].status is Interrupted)
  assert_eq(state.runs[0].finished_at, Some(120000))
}

///|
async test "schedule tick persists independent runs and caps concurrency without overlap" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedules-tick-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let service = Schedules(new_engine_manager("unused"), Some(root))
  ignore(service.list())
  service.commit({
    entries: [
      for i in 0..<6 => schedule_fixture("p\{i}", 100000, Every(1))
    ],
    runs: [],
  })
  let launches = service.take_due(at=100000)
  assert_eq(launches.length(), 4)
  assert_eq(launches[0].1.session, "scheduled-\{launches[0].1.id}")
  assert_true(launches[0].1.session != launches[1].1.session)
  assert_eq(service.take_due(at=160000).length(), 0)
  let state = service.list()
  assert_eq(state.runs.length(), 4)
  assert_true(state.entries.all(entry => entry.next_at == Some(220000)))
  let disk = @fsx.read_text(root.join("schedules/schedules.json"))
  assert_true(disk.contains(launches[0].1.id))
  exit_host(service)
  let restarted = Schedules(new_engine_manager("unused"), Some(root))
  let recovered = restarted.list()
  assert_eq(recovered.runs.length(), 4)
  assert_true(recovered.runs.all(run => run.status is Interrupted))
  assert_eq(restarted.take_due().length(), 0)
}

///|
/// Host processes of one user share the store. The lock that marks its owner
/// belongs to the open file, so a second `Schedules` over the same directory
/// meets it exactly as a second process would.
async test "a second host reads the owner's schedules and neither runs nor changes them" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedules-two-hosts-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let owner = Schedules(new_engine_manager("unused"), Some(root))
  ignore(owner.list())
  owner.commit({
    entries: [schedule_fixture("due", 100000, Every(1))],
    runs: [],
  })
  let other = Schedules(new_engine_manager("unused"), Some(root))
  assert_eq(other.list().entries.map(entry => entry.id), ["due"])
  // The entry is due for both; only the owner starts it.
  assert_eq(other.take_due(at=100000).length(), 0)
  assert_eq(owner.take_due(at=100000).length(), 1)
  assert_true(
    other.action({ id: "due", action: Pause, }) is Refused(ForeignOwner),
  )
  // Looking did not end the owner's run, in the file or in the owner.
  guard other.list().runs is [seen] else {
    fail("the second host does not see the owner's run")
  }
  assert_true(seen.status is Running)
  guard owner.list() is { entries: [entry], runs: [run], } else {
    fail("the owner lost its schedule or its run")
  }
  assert_true(entry.enabled)
  assert_true(run.status is Running)
}

///|
async test "a host takes over the store once its owner has exited" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedules-takeover-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let owner = Schedules(new_engine_manager("unused"), Some(root))
  ignore(owner.list())
  owner.commit({
    entries: [schedule_fixture("due", 100000, Every(1))],
    runs: [],
  })
  let other = Schedules(new_engine_manager("unused"), Some(root))
  assert_eq(owner.take_due(at=100000).length(), 1)
  assert_eq(other.take_due(at=100000).length(), 0)
  exit_host(owner)
  // The run belonged to a process that is gone; the new owner settles it as
  // it would after a restart, and may now change the schedule.
  guard other.list().runs is [left] else {
    fail("the new owner lost the previous owner's run")
  }
  assert_true(left.status is Interrupted)
  let paused = changed(other.action({ id: "due", action: Pause, }))
  assert_false(paused.entries[0].enabled)
}

///|
async test "schedule Run now preserves a paused plan and its future interval" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedules-manual-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let service = Schedules(new_engine_manager("unused"), Some(root))
  ignore(service.list())
  let entry = schedule_fixture("p", 500000, Every(10))
  service.commit({ entries: [entry], runs: [], })
  ignore(service.action({ id: "p", action: Run, }))
  assert_eq(service.take_due(at=100000).length(), 1)
  assert_eq(service.list().entries[0].next_at, Some(500000))
  // Stop before process spawn must be retained for the worker.
  let state = changed(service.action({ id: "p", action: Stop, }))
  assert_true(service.stopped.contains(state.runs[0].id))
  service.commit({
    entries: [{ ..entry, enabled: false, next_at: None, }],
    runs: [],
  })
  ignore(service.action({ id: "p", action: Run, }))
  assert_eq(service.take_due(at=100000).length(), 1)
  assert_false(service.list().entries[0].enabled)
  assert_eq(service.list().entries[0].next_at, None)
}

///|
async test "editing a schedule keeps its deadline unless its timing changes" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedules-edit-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let service = Schedules(new_engine_manager("unused"), Some(root))
  ignore(service.list())
  // Five minutes away on an hourly plan: no recomputed deadline lands there.
  let deadline = @async.now() + 5 * 60000
  let entry = schedule_fixture("hourly", deadline, Every(60))
  let entry = { ..entry, spec: { ..entry.spec, workspace: None, }, }
  service.commit({ entries: [entry], runs: [], })
  let renamed = changed(
    service.save({
      id: Some("hourly"),
      spec: { ..entry.spec, name: "renamed", task: "inspect again", },
      run_now: false,
    }),
  )
  assert_eq(renamed.entries[0].next_at, Some(deadline))
  assert_eq(renamed.entries[0].spec.name, "renamed")
  let retimed = changed(
    service.save({
      id: Some("hourly"),
      spec: { ..entry.spec, timing: Every(30), },
      run_now: false,
    }),
  )
  guard retimed.entries[0].next_at is Some(next_at) else {
    fail("a retimed interval schedule has a deadline")
  }
  assert_true(next_at > deadline)
}

///|
async test "schedule changes the user can correct are refused with a reason" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedules-refused-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let service = Schedules(new_engine_manager("unused"), Some(root))
  ignore(service.list())
  let entry = schedule_fixture("p", 500000, Every(10))
  let entry = { ..entry, spec: { ..entry.spec, workspace: None, }, }
  let passed = schedule_fixture("passed", 1, Once(1))
  let passed = {
    ..passed,
    spec: { ..passed.spec, workspace: None, },
    enabled: false,
    next_at: None,
  }
  service.commit({ entries: [entry, passed], runs: [], })
  assert_true(
    service.action({ id: "gone", action: Pause, }) is Refused(Missing),
  )
  assert_true(
    service.save({ id: Some("gone"), spec: entry.spec, run_now: false, })
    is Refused(Missing),
  )
  assert_true(
    service.save({ id: None, spec: passed.spec, run_now: false, })
    is Refused(PastTime),
  )
  assert_true(
    service.action({ id: "passed", action: Resume, }) is Refused(PastTime),
  )
  assert_true(
    service.save({
      id: None,
      spec: { ..entry.spec, workspace: Some(root.resolve().resource_path()), },
      run_now: false,
    })
    is Refused(UnattachedProject),
  )
  ignore(changed(service.action({ id: "p", action: Run, })))
  assert_true(
    service.action({ id: "p", action: Run, }) is Refused(AlreadyQueued),
  )
  assert_eq(service.take_due(at=100000).length(), 1)
  assert_true(
    service.action({ id: "p", action: Run, }) is Refused(AlreadyRunning),
  )
  assert_true(
    service.save({ id: Some("p"), spec: entry.spec, run_now: true, })
    is Refused(AlreadyRunning),
  )
  assert_true(
    service.action({ id: "p", action: Delete, }) is Refused(StopBeforeDelete),
  )
  // Refusals leave the store as it was.
  assert_eq(service.list().entries.length(), 2)
}

///|
async test "a schedule that cannot start does not hold back the others" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedules-isolated-"))
  defer @fs.remove(root.to_string(), recursive=true)
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  // Without a home directory no automatic folder can be named.
  let previous_home = @sys.get_env_var("HOME")
  let previous_profile = @sys.get_env_var("USERPROFILE")
  @sys.unset_env_var("HOME")
  @sys.unset_env_var("USERPROFILE")
  defer {
    if previous_home is Some(value) {
      @sys.set_env_var("HOME", value)
    }
    if previous_profile is Some(value) {
      @sys.set_env_var("USERPROFILE", value)
    }
  }
  let service = Schedules(new_engine_manager("unused"), Some(root))
  ignore(service.list())
  let automatic = schedule_fixture("automatic", 100000, Every(10))
  let automatic = { ..automatic, spec: { ..automatic.spec, workspace: None, }, }
  let project = schedule_fixture("project", 100000, Every(10))
  service.commit({ entries: [automatic, project], runs: [], })
  let launches = service.take_due(at=100000)
  assert_eq(launches.length(), 1)
  assert_eq(launches[0].0.id, "project")
  let entries = service.list().entries
  assert_eq(entries[0].skipped, Some(AutomaticFolderUnavailable))
  assert_eq(entries[0].next_at, Some(100000L + 10 * 60000))
  assert_eq(entries[1].skipped, None)
}

///|
async test "schedule sleep gap skips old ticks and corrupt persistence is never erased" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedules-recovery-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let service = Schedules(new_engine_manager("unused"), Some(root))
  ignore(service.list())
  service.commit({
    entries: [schedule_fixture("old", 1000, Every(1))],
    runs: [],
  })
  assert_eq(service.take_due(at=200000).length(), 0)
  assert_eq(service.list().entries[0].next_at, Some(260000))
  let path = root.join("schedules/schedules.json")
  @fs.write_text(path.to_string(), "broken", create_mode=CreateOrTruncate)
  exit_host(service)
  let other = Schedules(new_engine_manager("unused"), Some(root))
  let failed = try {
    ignore(other.list())
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  assert_eq(@fsx.read_text(path), "broken")
}

///|
#cfg(not(platform="windows"))
async test "scheduled CLI writes bounded-memory logs and settles an independent run" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedules-cli-"))
  defer @fs.remove(root.to_string(), recursive=true)
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let previous_home = @sys.get_env_var("HOME")
  @sys.set_env_var("HOME", root.join("home").to_string())
  defer restore_home_env(previous_home)
  let workspace = attach_run_workspace(root)
  let engine = root.join("bin/engine.sh")
  let repository = root.join("repository")
  assert_eq(
    @process.run("git", ["init", "--quiet", repository.to_string()]).exit_code,
    0,
  )
  assert_eq(
    @process.run("git", [
      "-C",
      repository.to_string(),
      "-c",
      "user.name=Test",
      "-c",
      "user.email=test@example.test",
      "commit",
      "--quiet",
      "--allow-empty",
      "-m",
      "fixture",
    ]).exit_code,
    0,
  )
  let checkout = root.join("checkout")
  assert_eq(
    @process.run("git", [
      "-C",
      repository.to_string(),
      "worktree",
      "add",
      "--quiet",
      "--detach",
      checkout.to_string(),
    ]).exit_code,
    0,
  )
  let runtime = checkout.join("runtime")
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
    "#!/bin/sh\nprintf '%s\\n' \"$@\"\nprintf 'moon=%s\\n' \"$(command -v moon)\"\nprintf 'stderr marker\\n' >&2\nexit 0\n",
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
  let manager = new_engine_manager(
    engine.to_string(),
    runtime_dir=runtime,
    moonbit=source,
  )
  configure_custom_provider(manager)
  let service = Schedules(manager, Some(runtime))
  ignore(service.list())
  let entry = schedule_fixture("cli", 100000, Once(100000))
  let entry = {
    ..entry,
    spec: {
      ..entry.spec,
      workspace: Some(workspace),
      task: "--literal prompt\nsecond line",
    },
  }
  service.commit({ entries: [entry], runs: [], })
  let launches = service.take_due(at=100000)
  assert_eq(launches.length(), 1)
  let session_store = @store.SessionStore(workspace + "/.openseek")
  session_store.create(
    @agent_session.Session(
      SessionId(launches[0].1.session),
      system_prompt="test",
    ).append(Terminal(Finished("done"))),
  )
  service.execute(launches[0].0, launches[0].1)
  let run = service.list().runs[0]
  assert_true(run.status is Succeeded)
  assert_true(run.finished_at is Some(_))
  let log = @fsx.read_text(Path(run.log_path))
  // The CLI's output follows the run's header instead of replacing it.
  assert_true(
    log.has_prefix("Starting scheduled task\nrun\n--session=scheduled-"),
  )
  assert_true(log.contains("--approval=never\n"))
  assert_true(log.contains("--literal prompt\nsecond line"))
  assert_true(log.contains("stderr marker"))
  assert_true(
    log.contains("moon=" + selected_home.resolve().join("bin/moon").to_string()),
  )

  let automatic = changed(
      service.save({
        id: None,
        spec: {
          ..entry.spec,
          name: "Automatic",
          workspace: None,
          timing: Every(30),
        },
        run_now: true,
      }),
    ).entries[1]
  assert_true(automatic.run_requested)
  let first = service.take_due()[0]
  assert_eq(service.list().entries[1].next_at, automatic.next_at)
  let folder = @pathx.Absolute::parse_resource_path(first.1.workspace)
  assert_false(@fsx.is_dir(folder.to_path()))
  assert_false(folder.to_string().has_prefix(checkout.to_string()))
  assert_true(@gitx.is_linked_worktree(runtime.resolve()))
  let directory_notifications : Array[Array[String]] = []
  service.execute(first.0, first.1, on_workspaces=paths => {
    directory_notifications.push(paths)
  })
  assert_eq(directory_notifications.length(), 1)
  assert_true(
    directory_notifications[0].contains(
      @pathx.Path(@fs.realpath(folder.to_string())).resolve().resource_path(),
    ),
  )
  assert_true(@fsx.is_dir(folder.to_path()))
  assert_false(@gitx.is_linked_worktree(folder))
  assert_true(@workspaces.registered_dir(folder) is Some(_))
  assert_true(@fsx.read_text(Path(first.1.log_path)).contains("stderr marker"))
  @fsx.write_text(folder.to_path().join("progress.txt"), "keep this progress")
  ignore(service.action({ id: automatic.id, action: Run, }))
  let second = service.take_due()[0]
  assert_eq(second.1.workspace, first.1.workspace)
  assert_true(second.1.session != first.1.session)
  service.execute(second.0, second.1)
  assert_eq(
    @fsx.read_text(folder.to_path().join("progress.txt")),
    "keep this progress",
  )
}

///|
#cfg(not(platform="windows"))
async test "scheduled run Stop and timeout reap CLI processes" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedules-cancel-"))
  defer @fs.remove(root.to_string(), recursive=true)
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let previous_home = @sys.get_env_var("HOME")
  @sys.set_env_var("HOME", root.join("home").to_string())
  defer restore_home_env(previous_home)
  let workspace = attach_run_workspace(root)
  let engine = root.join("bin/engine.sh")
  let runtime = root.join("runtime")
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
    "#!/bin/sh\nexec sleep 30\n",
    create_mode=CreateOrTruncate,
  )
  assert_eq(@process.run("chmod", ["+x", engine.to_string()]).exit_code, 0)
  let manager = new_engine_manager(engine.to_string(), runtime_dir=runtime)
  configure_custom_provider(manager)
  let service = Schedules(manager, Some(runtime))
  ignore(service.list())
  let entry = schedule_fixture("cancel", 100000, Every(1))
  let entry = { ..entry, spec: { ..entry.spec, workspace: Some(workspace), }, }
  service.commit({ entries: [entry], runs: [], })
  let launches = service.take_due(at=100000)
  let events : Array[EngineEvent] = []
  let unleased_commit = Ref(false)
  let sink = EventSink(event => {
    events.push(event)
    if event is SessionCommit(_) {
      try {
        let lease = manager.begin_record_op(launches[0].1.session)
        manager.end_record_op(launches[0].1.session, lease)
        unleased_commit.val = true
      } catch {
        _ => ()
      }
    }
  })
  @async.with_task_group(group => {
    let worker = group.spawn(() => {
      service.execute(launches[0].0, launches[0].1, sink~)
    })
    @async.with_timeout(5000, () => {
      while !service.processes.contains(launches[0].1.id) {
        @async.sleep(10)
      }
    })
    let run = launches[0].1
    let store = @store.SessionStore(workspace + "/.openseek")
    store.create(
      @agent_session.Session(SessionId(run.session), system_prompt="test").append(
        Terminal(Finished("tail proof")),
      ),
    )
    @async.with_timeout(5000, () => {
      while !events.any(event => event is SessionCommit(_)) {
        @async.sleep(10)
      }
    })
    let loaded = load_session(manager, {
      session: run.session,
      workspace: Some(workspace),
      defer_images: None,
    })
    assert_true(loaded.watermark is Some(n) && n > 0)
    let blocked = try {
      let lease = manager.begin_record_op(run.session)
      manager.end_record_op(run.session, lease)
      false
    } catch {
      _ => true
    }
    assert_true(blocked)
    let commits_before_stop = events.length()
    ignore(
      store.append(
        store.load(SessionId(run.session)),
        Terminal(Finished("last commit before stop")),
      ),
    )
    ignore(service.action({ id: entry.id, action: Stop, }))
    @async.with_timeout(5000, () => worker.wait())
    assert_true(events.length() > commits_before_stop)
    assert_false(unleased_commit.val)
    assert_false(manager.followers.contains(run.session))
  })
  assert_true(service.list().runs[0].status is Stopped)
  assert_true(service.processes.is_empty())
  let timed = service.take_due(at=160000)
  assert_eq(timed.length(), 1)
  service.execute(timed[0].0, timed[0].1, timeout_ms=500)
  assert_true(service.list().runs[1].status is TimedOut)
  assert_true(service.processes.is_empty())

  // Simulate a CLI unwinding a tool's cleanup beyond the old one-second
  // outer deadline. Its cleanup must complete before the slot is released.
  @fs.write_text(
    engine.to_string(),
    "#!/bin/sh\ntrap 'sleep 2; echo cleanup-finished; exit 0' TERM\necho ready\nwhile :; do sleep 0.1; done\n",
    create_mode=CreateOrTruncate,
  )
  let cleanup = service.take_due(at=220000)[0]
  @async.with_task_group(group => {
    let worker = group.spawn(() => service.execute(cleanup.0, cleanup.1))
    @async.with_timeout(5000, () => {
      while !@fsx.read_text_if_exists(Path(cleanup.1.log_path)).map_or(false, text => {
              text.contains("ready")
            }) {
        @async.sleep(10)
      }
    })
    ignore(service.action({ id: entry.id, action: Stop, }))
    @async.with_timeout(5000, () => worker.wait())
  })
  assert_true(service.list().runs[2].status is Stopped)
  assert_true(
    @fsx.read_text(Path(cleanup.1.log_path)).contains("cleanup-finished"),
  )
}

///|
async test "schedule setup failure creates a readable diagnostic log" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedule-setup-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let service = Schedules(new_engine_manager("unused"), Some(root))
  ignore(service.list())
  let entry = schedule_fixture("setup", 100000, Once(100000))
  service.commit({ entries: [entry], runs: [], })
  let (entry, run) = service.take_due(at=100000)[0]
  service.execute(entry, run)
  assert_true(service.list().runs[0].status is Failed(_))
  assert_true(@fsx.read_text(Path(run.log_path)).contains("Failed:"))
}

///|
test "scheduled run status reads the turn outcome whatever the exit code" {
  assert_eq(schedule_run_status(Some(Finished("done")), exit_code=0), Succeeded)
  // The CLI exits 1 for an incomplete turn; the reason comes from the session.
  assert_eq(
    schedule_run_status(Some(MaxStepsExhausted), exit_code=1),
    Failed("max steps exhausted"),
  )
  assert_eq(
    schedule_run_status(Some(Aborted("gave up")), exit_code=1),
    Failed("gave up"),
  )
  assert_eq(
    schedule_run_status(Some(Interrupted("cancelled")), exit_code=1),
    Interrupted,
  )
  assert_true(
    schedule_run_status(Some(ContextYield("[context ceiling] x")), exit_code=1)
    is Failed(_),
  )
  // No terminal: only the exit code is left to report.
  assert_eq(
    schedule_run_status(None, exit_code=3),
    Failed("CLI exited with code 3; see the run log"),
  )
  assert_eq(
    schedule_run_status(None, exit_code=0),
    Failed("CLI exited without a completed session; see the run log"),
  )
}
