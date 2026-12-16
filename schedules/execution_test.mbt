///|
test "direct and command ticks reserve identical runs and launch options" {
  let entry = schedule_fixture("daily", 1000, Every(1))
  let entry = {
    ..entry,
    spec: {
      ..entry.spec,
      workspace: None,
      model: Some("custom"),
      timeout_minutes: 1440,
    },
  }
  let state : @schedules.SchedulesReply = { entries: [entry], runs: [], }
  let reply = @schedules.apply({
    "version": 2,
    "now": 1000,
    "op": "tick",
    "state": state.to_json(),
  })
  guard reply
    is {
      "version": 2,
      "change": { "state": updated, .. },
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
  let saved : @schedules.SchedulesReply = @json.from_json(updated)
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
  let again = @schedules.apply({
    "version": 2,
    "now": 61000,
    "op": "tick",
    "state": finished.to_json(),
  })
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
  let reply = @schedules.apply({
    "version": 2,
    "op": "finish",
    "now": 2000,
    "state": state.to_json(),
    "run_id": "run-a",
    "outcome": {
      "task": { "status": "completed", "result": {} },
      "stop": "timeout",
    },
  })
  guard reply
    is {
      "release": ["run-a"],
      "wake_at": 2000,
      "change": { "state": raw, .. },
      ..
    } else {
    fail(reply.stringify())
  }
  let saved : @schedules.SchedulesReply = @json.from_json(raw)
  assert_eq(saved.runs[0].status, Succeeded)
  assert_eq(@schedules.wake_at(saved, 2000), Some(2000))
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
      @schedules.apply({
        "version": 2,
        "op": "finish",
        "now": 2000,
        "state": state.to_json(),
        "run_id": "run-a",
        "outcome": { "task": task, "stop": cause },
      })
    }
    let killed = finish({ "status": "failed", "reason": "host exited" })
    guard killed is { "change": { "state": raw, .. }, .. } else {
      fail(killed.stringify())
    }
    let saved : @schedules.SchedulesReply = @json.from_json(raw)
    assert_eq(saved.runs[0].status, expected)
    let quota = finish({
      "status": "failed",
      "result": {
        "reason": "balance",
        "failure": {
          "event": "turn_failed",
          "error": "quota",
          "http_status": 402,
          "error_code": "insufficient_credits",
        },
      },
    })
    guard quota is { "wake_at": Null, "change": { "state": paused, .. }, .. } else {
      fail(quota.stringify())
    }
    let paused : @schedules.SchedulesReply = @json.from_json(paused)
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
  assert_rejected(save(spec))
  let reply = @schedules.apply(save({ ..spec, workspace: None, }))
  guard reply
    is {
      "requires_access": true,
      "wake_at": 1000,
      "change": { "state": raw, .. },
      ..
    } else {
    fail(reply.stringify())
  }
  let state : @schedules.SchedulesReply = @json.from_json(raw)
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
      "state": raw,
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
      {
        "run_id": "run-daily",
        "task": {
          "status": "failed",
          "result": {
            "reason": "balance",
            "failure": {
              "event": "turn_failed",
              "error": "quota",
              "http_status": 402,
              "error_code": "insufficient_credits",
            },
          },
        },
      },
      { "run_id": "run-done", "task": { "status": "completed", "result": {} } },
    ],
  })
  guard reply
    is {
      "change": { "state": raw, .. },
      "start": [],
      "release": ["run-daily", "run-lost", "run-done"],
      "wake_at": Null,
      ..
    } else {
    fail(reply.stringify())
  }
  let saved : @schedules.SchedulesReply = @json.from_json(raw)
  assert_eq(saved.entries[0].state, Paused(InsufficientCredits))
  assert_eq(saved.runs.map(run => run.status), [
    Failed("balance"),
    Interrupted,
    Succeeded,
  ])
  let late = @schedules.apply({
    "version": 2,
    "op": "finish",
    "now": 3000,
    "state": raw,
    "run_id": "run-daily",
    "outcome": { "stop": "cancel" },
  })
  assert_true(
    late is { "change": { "status": "refused", .. }, "release": [], .. },
  )
}
