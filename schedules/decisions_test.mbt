///|
fn schedule_fixture(
  id : String,
  at : Int64,
  timing : @schedules.ScheduleTiming,
) -> @schedules.ScheduleEntry {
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
test "schedule recovery skips downtime without delaying a future deadline" {
  let future = schedule_fixture("future", 180000, Every(1))
  let missed = schedule_fixture("missed", 1000, Every(1))
  let once = schedule_fixture("once", 1000, Once(1000))
  let run : @schedules.ScheduleRun = {
    id: "r",
    schedule_id: "missed",
    name: "missed",
    workspace: "/workspace",
    session: "scheduled-r",
    started_at: 1000,
    finished_at: None,
    status: Running,
    log_path: Some("/runtime/r.log"),
  }
  let state = @schedules.recover(
    { entries: [future, missed, once], runs: [run], },
    120000,
  )
  assert_eq(state.entries[0].state, Active(next_at=180000))
  assert_eq(state.entries[1].state, Active(next_at=180000))
  assert_true(state.entries[2].state is Completed)
  assert_true(state.runs[0].status is Interrupted)
  assert_eq(state.runs[0].finished_at, Some(120000))
}

///|
fn active(id : String) -> @schedules.ScheduleRun {
  {
    id: "run-\{id}",
    schedule_id: id,
    name: id,
    workspace: "project",
    session: "session-\{id}",
    status: Running,
    started_at: 1000,
    finished_at: None,
    log_path: None,
  }
}

///|
test "tick agrees with the direct caller and keeps queued requests at capacity" {
  let entry = schedule_fixture("active", 10000, Every(1))
  let pending = {
    ..entry,
    id: "manual",
    state: Paused(Manual),
    run_requested: true,
  }
  let state : @schedules.SchedulesReply = {
    entries: [
      entry,
      { ..entry, id: "ready", },
      pending,
      { ..entry, id: "periodic", },
    ],
    runs: [active("active"), active("second"), active("third")],
  }
  let starts : Array[String] = []
  guard @schedules.take_due(state, 10000, e => {
      starts.push(e.id)
      true
    })
    is Some(next) else {
    fail("expected a decision")
  }
  assert_eq(starts, ["ready"])
  assert_true(next.entries[0].skipped is Some(PreviousRunActive))
  assert_true(next.entries[2].run_requested)
  assert_true(next.entries[3].skipped is Some(CapacityFull))
  let reply = @schedules.apply({
    "version": 1,
    "op": "tick",
    "now": 10000,
    "state": state.to_json(),
  })
  guard reply
    is {
      "change": { "state": updated, .. },
      "start": [
        {
          "schedule_id": "ready",
          "approval": "never",
          "max_steps": 1000,
          "timeout_minutes": 1,
          ..
        },
      ],
      "stop": [],
      ..
    } else {
    fail(reply.stringify())
  }
  @debug.assert_eq((@json.from_json(updated) : @schedules.SchedulesReply), next)
  let free = { ..next, runs: [], }
  guard @schedules.take_due(free, 10001, _ => true) is Some(manual) else {
    fail("manual start lost")
  }
  assert_false(manual.entries[2].run_requested)
  assert_true(manual.entries[2].state is Paused(Manual))
}

///|
test "finish pauses only the affected plan on a structured exhausted balance" {
  let entry = schedule_fixture("first", 62000, Every(1))
  let state : @schedules.SchedulesReply = {
    entries: [entry, { ..entry, id: "other", }],
    runs: [active("first")],
  }
  for
    (http, code, paused) in [
      (402, "insufficient_credits", true),
      (402, "five_hour_limit_reached", false),
      (429, "insufficient_credits", false),
      (500, "unknown", false),
    ] {
    let reply = @schedules.apply({
      "version": 1,
      "op": "finish",
      "now": 2000,
      "state": state.to_json(),
      "run_id": "run-first",
      "status": { "kind": "failed", "message": "insufficient_credits" },
      "failure": {
        "event": "turn_failed",
        "error": "model request failed",
        "http_status": http,
        "error_code": code,
        "extra": true,
      },
    })
    guard reply is { "change": { "state": updated, .. }, .. } else {
      fail(reply.stringify())
    }
    let next : @schedules.SchedulesReply = @json.from_json(updated)
    if paused {
      assert_true(next.entries[0].state is Paused(InsufficientCredits))
    } else {
      assert_true(next.entries[0].state is Active(next_at=62000))
    }
    assert_true(next.entries[1].state is Active(..))
    assert_eq(next.runs[0].finished_at, Some(2000))
    assert_true(@schedules.finish(next, "run-first", Succeeded, 3000) is None)
  }
}

///|
test "legacy text-only failure settles without a quota pause" {
  let state : @schedules.SchedulesReply = {
    entries: [schedule_fixture("a", 60000, Every(1))],
    runs: [active("a")],
  }
  let reply = @schedules.apply({
    "version": 1,
    "op": "finish",
    "now": 2000,
    "state": state.to_json(),
    "run_id": "run-a",
    "status": { "kind": "failed", "message": "insufficient_credits" },
    "failure": { "event": "turn_failed", "error": "insufficient_credits" },
  })
  guard reply is { "change": { "state": updated, .. }, .. } else {
    fail(reply.stringify())
  }
  let next : @schedules.SchedulesReply = @json.from_json(updated)
  assert_true(next.entries[0].state is Active(..))
  assert_eq(next.runs[0].finished_at, Some(2000))
}

///|
test "stop refers to the active execution even with prior history" {
  let run = active("a")
  let state : @schedules.SchedulesReply = {
    entries: [schedule_fixture("a", 60000, Every(1))],
    runs: [
      { ..run, id: "old", status: Succeeded, finished_at: Some(1001), },
      run,
    ],
  }
  let reply = @schedules.apply({
    "version": 1,
    "op": "action",
    "now": 1200,
    "state": state.to_json(),
    "payload": { "id": "a", "action": "stop" },
  })
  assert_true(reply is { "start": [], "stop": ["run-a"], .. })
}

///|
fn assert_rejected(request : Json) -> Unit raise {
  ignore(@schedules.apply(request)) catch {
    _ => return
  }
  fail("accepted invalid schedule request: \{request.stringify()}")
}

///|
test "malformed failures cannot settle a running execution" {
  let state : @schedules.SchedulesReply = {
    entries: [schedule_fixture("a", 60000, Every(1))],
    runs: [active("a")],
  }
  for
    failure in (
      [
        "bogus",
        { "event": "agent_finished", "answer": "done" },
        { "event": "turn_failed" },
        { "event": "turn_failed", "error": "failed", "http_status": "402" },
        { "event": "turn_failed", "error": "failed", "error_code": 42 },
        { "event": "turn_failed", "error": "failed", "http_status": -1 },
        { "event": "turn_failed", "error": "failed", "http_status": 99 },
        { "event": "turn_failed", "error": "failed", "http_status": 600 },
      ] : Array[Json]) {
    assert_rejected({
      "version": 1,
      "op": "finish",
      "now": 2000,
      "state": state.to_json(),
      "run_id": "run-a",
      "status": { "kind": "failed", "message": "failed" },
      "failure": failure,
    })
  }
}

///|
test "ambiguous snapshots fail before selecting starts or settling runs" {
  let entry = schedule_fixture("a", 1000, Every(1))
  let run = active("a")
  for
    state in (
      [
        { entries: [entry, entry], runs: [], },
        { entries: [entry], runs: [run, run], },
      ] : Array[@schedules.SchedulesReply]) {
    assert_rejected({
      "version": 1,
      "op": "tick",
      "now": 1000,
      "state": state.to_json(),
    })
  }
}

///|
test "apply rejects unknown operations and invalid times" {
  for
    request in (
      [
        {
          "version": 1,
          "op": "invalid",
          "now": 0,
          "state": { "entries": [], "runs": [] },
        },
        {
          "version": 1,
          "op": "tick",
          "now": 1.5,
          "state": { "entries": [], "runs": [] },
        },
        {
          "version": 2,
          "op": "recover",
          "now": 0,
          "state": { "entries": [], "runs": [] },
        },
      ] : Array[Json]) {
    assert_rejected(request)
  }
}

///|
test "save, pause, request once and recover through the command contract" {
  let spec = schedule_fixture("a", 0, Every(5)).spec
  let reply = @schedules.apply({
    "version": 1,
    "op": "save",
    "now": 1000,
    "new_id": "a",
    "state": { "entries": [], "runs": [] },
    "payload": { "spec": spec.to_json(), "run_now": false },
  })
  guard reply is { "change": { "state": saved, .. }, .. } else {
    fail(reply.stringify())
  }
  let state : @schedules.SchedulesReply = @json.from_json(saved)
  assert_eq(state.entries[0].id, "a")
  assert_eq(state.entries[0].state, Active(next_at=301000))
  let mut snapshot = saved
  for action in ["pause", "run"] {
    let change = @schedules.apply({
      "version": 1,
      "op": "action",
      "now": 2000,
      "state": snapshot,
      "payload": { "id": "a", "action": action },
    })
    guard change is { "change": { "state": next, .. }, .. } else {
      fail(change.stringify())
    }
    snapshot = next
  }
  let paused : @schedules.SchedulesReply = @json.from_json(snapshot)
  assert_true(paused.entries[0].state is Paused(Manual))
  assert_true(paused.entries[0].run_requested)
  let restarted = @schedules.apply({
    "version": 1,
    "op": "recover",
    "now": 500000,
    "state": snapshot,
  })
  guard restarted is { "change": { "state": recovered, .. }, "start": [], .. } else {
    fail(restarted.stringify())
  }
  let next : @schedules.SchedulesReply = @json.from_json(recovered)
  assert_true(next.entries[0].state is Paused(Manual))
  assert_false(next.entries[0].run_requested)
}

///|
fn edit(
  state : @schedules.SchedulesReply,
  spec : @schedules.ScheduleSpec,
  run_now~ : Bool = false,
) -> @schedules.SchedulesReply raise {
  guard @schedules.save(state, { id: Some("a"), spec, run_now, }, 2000, () => {
      fail("unexpected creation")
    })
    is Changed(next) else {
    fail("edit refused")
  }
  next
}

///|
test "a credit pause survives edits, timing changes and restart until explicitly resumed" {
  let entry = schedule_fixture("a", 60000, Every(1))
  guard @schedules.finish(
      { entries: [entry], runs: [active("a")], },
      "run-a",
      Failed("quota"),
      1500,
      failure=TurnFailed(
        error="quota",
        http_status=Some(402),
        error_code=Some("insufficient_credits"),
      ),
    )
    is Some(paused) else {
    fail("missing completion")
  }
  let renamed = edit(paused, { ..entry.spec, name: "renamed", })
  assert_eq(renamed.entries[0].state, Paused(InsufficientCredits))
  let retimed = edit(renamed, { ..renamed.entries[0].spec, timing: Every(2), })
  let restarted = @schedules.recover(@json.from_json(retimed.to_json()), 300000)
  assert_eq(restarted.entries[0].state, Paused(InsufficientCredits))
  assert_true(
    @schedules.take_due(restarted, 400000, _ => fail("unexpected start"))
    is None,
  )
  guard @schedules.action(restarted, { id: "a", action: Resume, }, 400000, _ => {
      ()
    })
    is Changed(resumed) else {
    fail("resume refused")
  }
  assert_eq(resumed.entries[0].state, Active(next_at=520000))
}

///|
test "manual runs and skip history survive edits without resuming a paused plan" {
  let entry = {
    ..schedule_fixture("a", 1000, Every(1)),
    skipped: Some(CapacityFull),
  }
  guard @schedules.action(
      { entries: [entry], runs: [], },
      { id: "a", action: Pause, },
      1500,
      _ => (),
    )
    is Changed(paused) else {
    fail("pause refused")
  }
  let queued = edit(paused, { ..entry.spec, timing: Every(2), }, run_now=true)
  let saved = edit(queued, { ..queued.entries[0].spec, name: "renamed", })
  assert_true(saved.entries[0].run_requested)
  assert_eq(saved.entries[0].skipped, Some(CapacityFull))
  let starts = []
  guard @schedules.take_due(saved, 3000, entry => {
      starts.push(entry.spec.name)
      true
    })
    is Some(next) else {
    fail("missing manual run")
  }
  assert_eq(starts, ["renamed"])
  assert_eq(next.entries[0].state, Paused(Manual))
  assert_false(next.entries[0].run_requested)
  assert_true(next.entries[0].skipped is None)
}

///|
test "an unchanged deadline remains due and a completed plan needs a new time" {
  let entry = schedule_fixture("a", 1000, Once(1000))
  let renamed = edit({ entries: [entry], runs: [], }, {
    ..entry.spec,
    name: "renamed",
  })
  assert_eq(renamed.entries[0].state, Active(next_at=1000))
  guard @schedules.take_due(renamed, 2000, _ => true) is Some(done) else {
    fail("lost pending deadline")
  }
  let saved = edit(done, { ..entry.spec, task: "updated", })
  assert_eq(saved.entries[0].state, Completed)
  // Even a clock correction cannot revive a consumed deadline.
  assert_true(
    @schedules.action(saved, { id: "a", action: Resume, }, 900, _ => ())
    is Refused(PastTime),
  )
  let retimed = edit(saved, { ..entry.spec, timing: Once(5000), })
  assert_eq(retimed.entries[0].state, Active(next_at=5000))
}

///|
test "a full tick advances an automatic deadline but leaves a manual request queued" {
  let entry = { ..schedule_fixture("a", 1000, Every(1)), run_requested: true, }
  let state : @schedules.SchedulesReply = {
    entries: [entry],
    runs: [active("b"), active("c"), active("d"), active("e")],
  }
  guard @schedules.take_due(state, 1000, _ => fail("capacity exceeded"))
    is Some(full) else {
    fail("deadline not advanced")
  }
  assert_true(full.entries[0].run_requested)
  assert_eq(full.entries[0].skipped, Some(CapacityFull))
  assert_eq(full.entries[0].state, Active(next_at=61000))
  guard @schedules.take_due({ ..full, runs: [], }, 2000, _ => true)
    is Some(free) else {
    fail("manual request lost")
  }
  assert_false(free.entries[0].run_requested)
  assert_eq(free.entries[0].state, Active(next_at=61000))
}

///|
test "unavailable workspaces leave the last slot for another plan in both interfaces" {
  let state : @schedules.SchedulesReply = {
    entries: [
      schedule_fixture("a", 1000, Every(1)),
      schedule_fixture("b", 1000, Every(1)),
    ],
    runs: [active("c"), active("d"), active("e")],
  }
  guard @schedules.take_due(state, 1000, entry => entry.id != "a") is Some(next) else {
    fail("missing decision")
  }
  assert_eq(next.entries[0].skipped, Some(WorkspaceUnavailable))
  let reply = @schedules.apply({
    "version": 1,
    "op": "tick",
    "now": 1000,
    "state": state.to_json(),
    "unavailable_schedule_ids": ["a"],
  })
  guard reply
    is {
      "change": { "state": updated, .. },
      "start": [{ "schedule_id": "b", .. }],
      ..
    } else {
    fail(reply.stringify())
  }
  @debug.assert_eq((@json.from_json(updated) : @schedules.SchedulesReply), next)
}

///|
test "reject incomplete or inconsistent plan states before ticking" {
  for
    (timing, state) in (
      [
        (Every(1), { "kind": "active" }),
        (Every(1), { "kind": "paused" }),
        (Every(1), { "kind": "paused", "reason": "unknown" }),
        (Every(1), { "kind": "completed" }),
        (Once(1000), { "kind": "active", "next_at": 2000 }),
      ] : Array[(@schedules.ScheduleTiming, Json)]) {
    let spec = schedule_fixture("a", 1000, timing).spec
    assert_rejected({
      "version": 1,
      "op": "tick",
      "now": 1000,
      "state": {
        "entries": [
          {
            "id": "a",
            "spec": spec.to_json(),
            "state": state,
            "run_requested": false,
          },
        ],
        "runs": [],
      },
    })
  }
}
