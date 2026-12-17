///|
test "direct and command ticks reserve identical runs and launch options" {
  let entry = schedule_fixture("daily", 1000, Every(1))
  let entry = {
    ..entry,
    spec: { ..entry.spec, model: Some("custom"), timeout_minutes: 1440, },
  }
  let state : @schedules.SchedulesReply = { entries: [entry], runs: [], }
  let reply = tick_request(state, 1000)
  guard reply
    is {
      "version": 2,
      "start": [
        {
          "id": String(id),
          "session": String(session),
          "model": "custom",
          "task": "inspect the project",
          "name": "daily",
          "approval": "never",
          "max_steps": 1000,
          "deadline": 86401000,
          ..
        },
      ],
      "wake_at": 61000,
      ..
    } else {
    fail(reply.stringify())
  }
  let saved = changed_state(reply)
  assert_eq(saved.runs.length(), 1)
  assert_eq(saved.runs[0].id, id)
  assert_eq(saved.runs[0].workspace, session)
  assert_eq(saved.runs[0].session, session)
  assert_not_eq(id, session)
  guard @schedules.tick(state, 1000, (_, _) => {
      Some({ workspace: session, session, log_path: None, })
    })
    is (Some(direct), [launch]) else {
    fail("missing launch")
  }
  @debug.assert_eq(direct.runs[0], launch.run)
  @debug.assert_eq({ ..direct, runs: [{ ..launch.run, id, }], }, saved)
  assert_eq(launch.deadline, 86401000)
  assert_eq(launch.approval, "never")
  assert_eq(launch.max_steps, 1000)
  assert_eq(@schedules.wake_at(direct, 1000), Some(61000))
  let finished = @schedules.finish(saved, id, Succeeded, 2000).unwrap()
  let again = tick_request(finished, 61000)
  guard again
    is { "start": [{ "id": String(id2), "session": String(session2), .. }], .. } else {
    fail("missing next run")
  }
  assert_not_eq(id, id2)
  assert_not_eq(session, session2)
}

///|
test "manual requests wait at capacity and wake immediately after settlement" {
  let pending = schedule_fixture("queued", 90000, Every(1))
  let state : @schedules.SchedulesReply = {
    entries: [{ ..pending, run_requested: true, }],
    runs: [active("a"), active("b"), active("c"), active("d")],
  }
  assert_eq(@schedules.wake_at(state, 1000), Some(90000))
  let reply = finish_request(state, "run-a", {
    "task": { "status": "completed", "result": {} },
    "stop": "timeout",
  })
  assert_true(reply is { "release": ["run-a"], "wake_at": 2000, .. })
  let saved = changed_state(reply)
  assert_eq(saved.runs[0].status, Succeeded)
  assert_eq(@schedules.wake_at(saved, 2000), Some(2000))
}

///|
fn quota_task() -> Json {
  failed_task({
    "event": "turn_failed",
    "error": "quota",
    "http_status": 402,
    "error_code": "insufficient_credits",
  })
}

///|
test "a committed quota failure beats a late stop but a killed host reports the stop cause" {
  let state : @schedules.SchedulesReply = {
    entries: [schedule_fixture("a", 90000, Every(1))],
    runs: [active("a")],
  }
  for
    (cause, expected) in [
      ("cancel", @schedules.ScheduleRunStatus::Stopped),
      ("timeout", TimedOut),
      ("shutdown", Interrupted),
    ] {
    let finish = (task : Json) => {
      finish_request(state, "run-a", { "task": task, "stop": cause })
    }
    let killed = finish({ "status": "failed", "reason": "host exited" })
    assert_eq(changed_state(killed).runs[0].status, expected)
    let quota = finish(quota_task())
    assert_true(quota is { "wake_at": Null, .. })
    let paused = changed_state(quota)
    assert_eq(paused.runs[0].status, Failed("balance"))
    assert_eq(paused.entries[0].state, Paused(InsufficientCredits))
  }
}

///|
test "session-owned plans reject paths and identify operations requiring access" {
  let spec = schedule_fixture("a", 90000, Every(1)).spec
  let save = (spec : @schedules.ScheduleSpec) => {
    (
      {
        "version": 2,
        "op": "save",
        "state": { "entries": [], "runs": [] },
        "now": 1000,
        "payload": { "spec": spec.to_json(), "run_now": true },
      } : Json)
  }
  assert_rejected(save({ ..spec, workspace: Some("/workspace"), }))
  let reply = @schedules.apply(save(spec))
  assert_true(reply is { "requires_access": true, "wake_at": 1000, .. })
  let state = changed_state(reply)
  for
    (action, access) in [
      ("pause", false),
      ("stop", false),
      ("delete", false),
      ("run", true),
      ("resume", true),
    ] {
    let reply = @schedules.apply({
      "version": 2,
      "op": "action",
      "now": 1001,
      "state": state.to_json(),
      "payload": { "id": state.entries[0].id, "action": action },
    })
    guard reply is { "requires_access": required, .. } else {
      fail(reply.stringify())
    }
    assert_eq(required, Json(access))
  }
}

///|
test "recovery settles journaled turns before interrupting unresolved runs" {
  let entry = schedule_fixture("daily", 1000, Every(1))
  let state : @schedules.SchedulesReply = {
    entries: [entry],
    runs: [active("daily"), active("lost"), active("done")],
  }
  let reply = @schedules.apply({
    "version": 2,
    "op": "recover",
    "now": 2000,
    "state": state.to_json(),
    "outcomes": [
      { "run_id": "run-daily", "task": quota_task() },
      { "run_id": "run-done", "task": { "status": "completed", "result": {} } },
    ],
  })
  guard reply
    is {
      "start": [],
      "release": ["run-daily", "run-lost", "run-done"],
      "wake_at": Null,
      ..
    } else {
    fail(reply.stringify())
  }
  let saved = changed_state(reply)
  assert_eq(saved.entries[0].state, Paused(InsufficientCredits))
  assert_eq(saved.runs.map(run => run.status), [
    Failed("balance"),
    Interrupted,
    Succeeded,
  ])
  let late = finish_request(saved, "run-daily", { "stop": "cancel" })
  assert_true(
    late is { "change": { "status": "refused", .. }, "release": [], .. },
  )
}
