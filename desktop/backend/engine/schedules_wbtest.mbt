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
    state: Active(next_at=at),
    run_requested: false,
    skipped: None,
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
    log_path: Some("/runtime/r.log"),
  }
  assert_eq(
    scheduled_session_result(run, exit_code=3),
    Failed("CLI exited with code 3; see the run log"),
  )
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
  assert_eq(launches[0].run.session, "scheduled-\{launches[0].run.id}")
  assert_true(launches[0].run.session != launches[1].run.session)
  assert_eq(service.take_due(at=160000).length(), 0)
  let state = service.list()
  assert_eq(state.runs.length(), 4)
  assert_true(state.entries.all(entry => entry.state == Active(next_at=220000)))
  let disk = @fsx.read_text(root.join("schedules/schedules.json"))
  assert_true(disk.contains(launches[0].run.id))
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
  assert_true(entry.state is Active(..))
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
  assert_true(paused.entries[0].state is Paused(Manual))
}

///|
async test "stop before spawn survives an unwritable snapshot" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedules-stop-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let service = Schedules(new_engine_manager("unused"), Some(root))
  ignore(service.list())
  let entry = schedule_fixture("p", 100000, Every(10))
  service.commit({ entries: [entry], runs: [], })
  let run = service.take_due(at=100000)[0].run
  // Force any atomic snapshot replacement to fail, even when running as root.
  let file = root.join("schedules/schedules.json")
  @fs.remove(file.to_string())
  @fsx.ensure_dir(file)
  ignore(changed(service.action({ id: "p", action: Stop, })))
  assert_true(service.stopped.contains(run.id))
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
  assert_eq(service.list().entries[0].state, Active(next_at=500000))
  // Stop before process spawn must be retained for the worker.
  let state = changed(service.action({ id: "p", action: Stop, }))
  assert_true(service.stopped.contains(state.runs[0].id))
  service.commit({ entries: [{ ..entry, state: Paused(Manual), }], runs: [], })
  ignore(service.action({ id: "p", action: Run, }))
  assert_eq(service.take_due(at=100000).length(), 1)
  assert_true(service.list().entries[0].state is Paused(Manual))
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
  assert_eq(renamed.entries[0].state, Active(next_at=deadline))
  assert_eq(renamed.entries[0].spec.name, "renamed")
  let retimed = changed(
    service.save({
      id: Some("hourly"),
      spec: { ..entry.spec, timing: Every(30), },
      run_now: false,
    }),
  )
  guard retimed.entries[0].state is Active(next_at~) else {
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
    state: Completed,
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
  // Without a home directory no automatic folder can be named.
  let service = Schedules(
    new_engine_manager("unused", workspaces=Registry(home=root)),
    Some(root),
  )
  ignore(service.list())
  let automatic = schedule_fixture("automatic", 100000, Every(10))
  let automatic = { ..automatic, spec: { ..automatic.spec, workspace: None, }, }
  let project = schedule_fixture("project", 100000, Every(10))
  service.commit({ entries: [automatic, project], runs: [], })
  let launches = service.take_due(at=100000, resolve_workspace=entry => {
    schedule_run_workspace_in(None, entry)
  })
  assert_eq(launches.length(), 1)
  assert_eq(launches[0].run.schedule_id, "project")
  let entries = service.list().entries
  assert_eq(entries[0].skipped, Some(WorkspaceUnavailable))
  assert_eq(entries[0].state, Active(next_at=100000L + 10 * 60000))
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
  assert_eq(service.list().entries[0].state, Active(next_at=260000))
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
  let workspaces = @workspaces.Registry(home=root.join("home"))
  let workspace = attach_run_workspace(workspaces, root)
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
      "-c",
      "commit.gpgsign=false",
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
    workspaces~,
    moonbit=source,
  )
  configure_custom_provider(manager)
  let service = Schedules(manager, Some(runtime))
  ignore(service.list())
  let now = @async.now()
  let entry = schedule_fixture("cli", now, Once(now))
  let entry = {
    ..entry,
    spec: {
      ..entry.spec,
      workspace: Some(workspace),
      task: "--literal prompt\nsecond line",
    },
  }
  service.commit({ entries: [entry], runs: [], })
  let launches = service.take_due(at=now)
  assert_eq(launches.length(), 1)
  let session_store = @store.SessionStore(workspace + "/.openseek")
  session_store.create(
    @agent_session.Session(
      SessionId(launches[0].run.session),
      system_prompt="test",
    ).append(Terminal(Finished("done"))),
  )
  service.execute(launches[0])
  let run = service.list().runs[0]
  assert_true(run.status is Succeeded)
  assert_true(run.finished_at is Some(_))
  let log = @fsx.read_text(Path(run.log_path.unwrap()))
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
  assert_eq(service.list().entries[1].state, automatic.state)
  let folder = @pathx.Absolute::parse_resource_path(first.run.workspace)
  assert_false(@fsx.is_dir(folder.to_path()))
  assert_false(folder.to_string().has_prefix(checkout.to_string()))
  assert_true(@gitx.is_linked_worktree(runtime.resolve()))
  let directory_notifications : Array[Array[String]] = []
  service.execute(first, on_workspaces=paths => {
    directory_notifications.push(paths.map(project => project.id.0))
  })
  assert_eq(directory_notifications.length(), 1)
  assert_true(
    directory_notifications[0].contains(
      @pathx.Path(@fs.realpath(folder.to_string())).resolve().resource_path(),
    ),
  )
  assert_true(@fsx.is_dir(folder.to_path()))
  assert_false(@gitx.is_linked_worktree(folder))
  assert_true(workspaces.registered_dir(folder) is Some(_))
  assert_true(
    @fsx.read_text(Path(first.run.log_path.unwrap())).contains("stderr marker"),
  )
  @fsx.write_text(folder.to_path().join("progress.txt"), "keep this progress")
  ignore(service.action({ id: automatic.id, action: Run, }))
  let second = service.take_due()[0]
  assert_eq(second.run.workspace, first.run.workspace)
  assert_true(second.run.session != first.run.session)
  service.execute(second)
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
  let workspaces = @workspaces.Registry(home=root.join("home"))
  let workspace = attach_run_workspace(workspaces, root)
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
    "#!/bin/sh\ntrap 'exit 0' TERM\nwhile :; do sleep 0.1; done\n",
    create_mode=CreateOrTruncate,
  )
  assert_eq(@process.run("chmod", ["+x", engine.to_string()]).exit_code, 0)
  let manager = new_engine_manager(
    engine.to_string(),
    runtime_dir=runtime,
    workspaces~,
  )
  configure_custom_provider(manager)
  let service = Schedules(manager, Some(runtime))
  ignore(service.list())
  let now = @async.now()
  let entry = schedule_fixture("cancel", now, Every(1))
  let entry = { ..entry, spec: { ..entry.spec, workspace: Some(workspace), }, }
  service.commit({ entries: [entry], runs: [], })
  let launches = service.take_due(at=now)
  let events : Array[EngineEvent] = []
  let unleased_commit = Ref(false)
  let sink = EventSink(event => {
    events.push(event)
    if event is SessionCommit(_) {
      try {
        let lease = manager.begin_record_op(launches[0].run.session)
        manager.end_record_op(launches[0].run.session, lease)
        unleased_commit.val = true
      } catch {
        _ => ()
      }
    }
  })
  @async.with_task_group(group => {
    let worker = group.spawn(() => service.execute(launches[0], sink~))
    @async.with_timeout(5000, () => {
      while !service.processes.contains(launches[0].run.id) {
        @async.sleep(10)
      }
    })
    let run = launches[0].run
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
  let timed = service.take_due(at=now + 60000)
  assert_eq(timed.length(), 1)
  service.execute({ ..timed[0], deadline: @async.now() + 500, })
  assert_true(service.list().runs[1].status is TimedOut)
  assert_true(service.processes.is_empty())

  // Simulate a CLI unwinding a tool's cleanup beyond the old one-second
  // outer deadline. Its cleanup must complete before the slot is released.
  @fs.write_text(
    engine.to_string(),
    "#!/bin/sh\ntrap 'sleep 2; echo cleanup-finished; exit 0' TERM\necho ready\nwhile :; do sleep 0.1; done\n",
    create_mode=CreateOrTruncate,
  )
  let cleanup = service.take_due(at=now + 120000)[0]
  @async.with_task_group(group => {
    let worker = group.spawn(() => service.execute(cleanup))
    @async.with_timeout(5000, () => {
      while !@fsx.read_text_if_exists(Path(cleanup.run.log_path.unwrap())).map_or(
              false,
              text => text.contains("ready"),
            ) {
        @async.sleep(10)
      }
    })
    ignore(service.action({ id: entry.id, action: Stop, }))
    @async.with_timeout(5000, () => worker.wait())
  })
  assert_true(service.list().runs[2].status is Stopped)
  assert_true(
    @fsx.read_text(Path(cleanup.run.log_path.unwrap())).contains(
      "cleanup-finished",
    ),
  )
}

///|
async test "schedule setup failure creates a readable diagnostic log" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedule-setup-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let service = Schedules(new_engine_manager("unused"), Some(root))
  ignore(service.list())
  let now = @async.now()
  let entry = schedule_fixture("setup", now, Once(now))
  service.commit({ entries: [entry], runs: [], })
  let launch = service.take_due(at=now)[0]
  let run = launch.run
  service.execute(launch)
  assert_true(service.list().runs[0].status is Failed(_))
  assert_true(@fsx.read_text(Path(run.log_path.unwrap())).contains("Failed:"))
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

///|
async test "migrate v1 schedules once and preserve pauses through edits and restart" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedules-v1-"))
  defer @fs.remove(root.to_string(), recursive=true)
  @fsx.ensure_dir(root.join("schedules"))
  let file = root.join("schedules/schedules.json")
  let spec = {
    ..schedule_fixture("old", 1000, Every(1)).spec,
    workspace: None,
  }
  let once = { ..spec, timing: Once(1000), }
  let deadline = @async.now() + 600000
  let old : Json = {
    "version": 1,
    "state": {
      "entries": [
        {
          "id": "paused",
          "spec": spec.to_json(),
          "enabled": false,
          "run_requested": false,
          "skipped": "automatic_folder_unavailable",
        },
        {
          "id": "once",
          "spec": once.to_json(),
          "enabled": false,
          "run_requested": false,
        },
        {
          "id": "live",
          "spec": spec.to_json(),
          "enabled": true,
          "run_requested": false,
          "next_at": deadline.to_double(),
        },
      ],
      "runs": [],
    },
  }
  @fsx.write_text(file, old.stringify())
  let service = Schedules(new_engine_manager("unused"), Some(root))
  let migrated = service.list()
  assert_eq(migrated.entries[0].state, Paused(Manual))
  assert_eq(migrated.entries[0].skipped, Some(WorkspaceUnavailable))
  assert_eq(migrated.entries[1].state, Completed)
  assert_eq(migrated.entries[2].state, Active(next_at=deadline))
  assert_true(@json.parse(@fsx.read_text(file)) is { "version": 2, .. })
  let saved = changed(
    service.save({
      id: Some("paused"),
      spec: { ..spec, name: "renamed", },
      run_now: false,
    }),
  )
  assert_eq(saved.entries[0].state, Paused(Manual))
  exit_host(service)
  let restarted = Schedules(new_engine_manager("unused"), Some(root))
  defer exit_host(restarted)
  @debug.assert_eq(restarted.list(), saved)
}
