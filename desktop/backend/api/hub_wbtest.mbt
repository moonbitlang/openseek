///|
/// Build the `agent.event` notification carrying one engine event.
fn approval_event(
  session : String,
  run_id : String?,
  event : @wire.Event,
) -> @protocol.Notification {
  AgentEvent({ run_id, session, event, })
}

///|
/// Two ways a question dies without an answer, both of which must stop it
/// being offered to the next client that looks.
test "a question does not outlive the engine that asked it" {
  let hub = Hub::Hub()
  let ask = approval_event(
    "s1",
    Some("r1"),
    ApprovalRequested(
      id="ap-1",
      tool_name="mbtx",
      detail="run with no sandbox policy",
      body=None,
    ),
  )
  // A run that ended without resolving its question: the engine settles its
  // own on the way out, so reaching here means one that could not — a killed
  // process emits no `approval_resolved`.
  hub.publish(
    AgentStarted(@json.from_json({ "run_id": "r1", "session": "s1" })),
  )
  hub.publish(ask)
  hub.publish(
    AgentFinished(
      @json.from_json({
        "run_id": "r1",
        "session": "s1",
        "status": "finished",
        "terminal": true,
      }),
    ),
  )
  guard hub.runs().approvals is [] else {
    fail("a question outlived the run it belonged to")
  }
  // A new engine process: the reply queue the question was blocking on died
  // with the old one, so replaying it would offer an answer with nowhere to
  // go.
  hub.publish(ask)
  hub.engine_connected({ protocol: Some(@protocol.HostProtocolRevision), })
  guard hub.runs().approvals is [] else {
    fail("a question outlived the engine that asked it")
  }
}

///|
test "engine prediction is broadcast to both local and relay subscribers" {
  let hub = Hub::Hub()
  let desktop_client : @async.Queue[@protocol.Notification] = Queue(
    kind=Blocking(4),
  )
  let remote : @async.Queue[@protocol.Notification] = Queue(kind=Blocking(4))
  let desktop_subscription = hub.subscribe(
    desktop_client,
    map=value => Some(value),
    on_lag=sub => sub.close(),
  )
  defer desktop_subscription.close()
  let remote_subscription = hub.subscribe(remote, map=value => Some(value), on_lag=sub => {
    sub.close()
  })
  defer remote_subscription.close()
  let payload : @protocol.PredictionReadyPayload = {
    session: "s",
    prediction: {
      source_sequence: 2,
      outcome: Completed(text=Some("Commit"), input_tokens=1, output_tokens=2),
    },
  }
  let sink = hub.sink()
  sink(PredictionReady(payload))
  let expected = Some(@protocol.Notification::AgentPrediction(payload))
  assert_eq(desktop_client.try_get(), expected)
  assert_eq(remote.try_get(), expected)
  assert_eq(desktop_client.try_get(), None)
  assert_eq(remote.try_get(), None)
}

///|
async test "approval snapshot subscription and reply claim share one ordered state" {
  let hub = Hub::Hub()
  let stream : @async.Queue[@protocol.Notification] = Queue(kind=Blocking(16))
  let subscription = hub.subscribe(stream, map=value => Some(value), on_lag=sub => {
    sub.close()
  })
  defer subscription.close()
  let ask = approval_event(
    "s1",
    Some("r1"),
    ApprovalRequested(id="ap-1", tool_name="mbtx", detail="demo", body=None),
  )
  hub.publish(ask)
  let captured = hub.approval_snapshot()
  assert_eq(captured.generation, 1)
  assert_false(captured.approvals[0].answered)
  assert_true(stream.get() is AgentApprovals({ generation: 1, .. }))
  assert_true(stream.get() is AgentEvent(_))
  let sends = Ref(0)
  let send = (_ : @protocol.ApprovalPayload) => {
    sends.val += 1
    @protocol.ApprovalReply::{ delivered: true, }
  }
  assert_false(
    hub.answer_approval({ id: "ap-1", run_id: None, allow: true, }, send).delivered,
  )
  assert_false(
    hub.answer_approval(
      { id: "ap-1", run_id: Some("old-run"), allow: true, },
      send,
    ).delivered,
  )
  assert_false(
    hub.answer_approval({ id: "ap-1", run_id: Some("r1"), allow: true, }, _ => {
      delivered: false,
    }).delivered,
  )
  assert_eq(hub.approval_snapshot().generation, 1)
  assert_true(
    hub.answer_approval({ id: "ap-1", run_id: Some("r1"), allow: false, }, send).delivered,
  )
  assert_false(
    hub.answer_approval({ id: "ap-1", run_id: Some("r1"), allow: true, }, send).delivered,
  )
  assert_eq(sends.val, 1)
  assert_true(
    stream.get()
    is AgentApprovals({ generation: 2, approvals: [{ answered: true, .. }], }),
  )
  // A repeated engine announcement cannot unlock the already claimed request.
  hub.publish(ask)
  assert_eq(hub.approval_snapshot().generation, 2)
  assert_true(hub.approval_snapshot().approvals[0].answered)
  assert_false(captured.approvals[0].answered)
  hub.publish(
    approval_event(
      "s1",
      Some("old-run"),
      ApprovalResolved(id="ap-1", outcome="cancelled"),
    ),
  )
  assert_eq(hub.approval_snapshot().approvals.length(), 1)
  hub.publish(
    approval_event(
      "s1",
      Some("r1"),
      ApprovalResolved(id="ap-1", outcome="declined"),
    ),
  )
  assert_eq(hub.approval_snapshot().generation, 3)
  assert_true(hub.approval_snapshot().approvals.is_empty())
  assert_false(
    hub.answer_approval({ id: "ap-1", run_id: Some("r1"), allow: true, }, send).delivered,
  )
  assert_eq(sends.val, 1)
}

///|
test "a real engine connection retires old active runs before readiness" {
  let hub = Hub::Hub()
  let inbox : @async.Queue[@protocol.Notification] = Queue(kind=Blocking(8))
  let subscriber = hub.subscribe(inbox, map=value => Some(value), on_lag=sub => {
    sub.close()
  })
  defer subscriber.close()
  hub.publish(
    AgentStarted(@json.from_json({ "run_id": "r-old", "session": "s-old" })),
  )
  guard hub.runs().runs is [_] else {
    fail("expected one active run before reconnect")
  }
  hub.engine_connected({ protocol: Some(@protocol.HostProtocolRevision), })
  guard hub.runs().runs is [] else {
    fail("old active run survived a new engine pump")
  }
  guard inbox.try_get() is Some(started) else {
    fail("missing started notification")
  }
  assert_eq(started.wire_name(), "agent.started")
  guard inbox.try_get() is Some(connected) else {
    fail("missing connected notification")
  }
  assert_eq(connected.wire_name(), "agent.connected")
}

///|
test "an overflowing inbox can still recover the missed finish from runs" {
  let hub = Hub::Hub()
  let inbox : @async.Queue[@protocol.Notification] = Queue(kind=Blocking(1))
  let mut lagged = false
  let subscriber = hub.subscribe(inbox, map=value => Some(value), on_lag=_ => {
    lagged = true
  })
  defer subscriber.close()
  hub.publish(
    AgentStarted(
      @json.from_json({
        "run_id": "r-overflow",
        "session": "s-overflow",
        "submission_id": "sub-overflow",
      }),
    ),
  )
  hub.publish(
    AgentFinished(
      @json.from_json({
        "run_id": "r-overflow",
        "status": "finished",
        "exit_code": 0,
      }),
    ),
  )
  assert_true(lagged)
  assert_true(inbox.try_get() is Some(AgentStarted(_)))
  assert_true(inbox.try_get() is None)
  guard hub.runs(known=[
      {
        session: "s-overflow",
        run_id: Some("r-overflow"),
        submission_id: Some("sub-overflow"),
      },
    ]).settled
    is [settlement] else {
    fail("the missed finish was not retained for lifecycle resync")
  }
  assert_eq(settlement.status, "finished")
  assert_eq(settlement.exit_code, Some(0))
}

///|
test "an agent error does not retire a run before its finished boundary" {
  let hub = Hub::Hub()
  hub.publish(
    AgentStarted(@json.from_json({ "run_id": "r1", "session": "s1" })),
  )
  hub.publish(
    AgentError(@json.from_json({ "run_id": "r1", "message": "boom" })),
  )
  guard hub.runs().runs is [_] else {
    fail("agent.error retired a still-draining run")
  }
  hub.publish(
    AgentFinished(@json.from_json({ "run_id": "r1", "status": "failed" })),
  )
  guard hub.runs().runs is [] else {
    fail("agent.finished did not retire the run")
  }
}

///|
test "a normal terminal-backed finish is replayable only to a matching caller" {
  let hub = Hub::Hub()
  hub.publish(
    AgentStarted(
      @json.from_json({
        "run_id": "r-normal",
        "session": "s-normal",
        "submission_id": "sub-normal",
      }),
    ),
  )
  hub.publish(
    AgentFinished(
      @json.from_json({
        "run_id": "r-normal",
        "status": "finished",
        "exit_code": 0,
      }),
    ),
  )
  let reply = hub.runs(known=[
    {
      session: "s-normal",
      run_id: Some("r-normal"),
      submission_id: Some("sub-normal"),
    },
    // A second matching selector must not duplicate the ledger row.
    { session: "s-normal", run_id: None, submission_id: Some("sub-normal"), },
  ])
  guard reply.runs is [] && reply.settled is [settlement] else {
    fail("matching reconnect identity did not receive one settlement")
  }
  assert_eq(settlement.run_id, "r-normal")
  assert_eq(settlement.session, "s-normal")
  assert_eq(settlement.submission_id, Some("sub-normal"))
  assert_eq(settlement.status, "finished")
  assert_eq(settlement.exit_code, Some(0))

  let mismatched = hub.runs(known=[
    {
      session: "other-session",
      run_id: Some("r-normal"),
      submission_id: Some("sub-normal"),
    },
    { session: "s-normal", run_id: Some("other-run"), submission_id: None, },
    {
      session: "s-normal",
      run_id: None,
      submission_id: Some("other-submission"),
    },
    // A session alone is not an owner selector and must not expose that
    // session's process-lifetime completion history.
    { session: "s-normal", run_id: None, submission_id: None, },
  ])
  guard mismatched.settled is [] else {
    fail("a non-matching reconnect identity received a settlement")
  }
}

///|
/// A run that ended abnormally is as replayable as one that ended cleanly.
/// The host published that outcome; a reconnecting owner is entitled to it,
/// and how much the run wrote is a question the record answers when it is
/// read — not something the settlement has to prove first.
test "an abnormal finish is replayable to its own caller" {
  let hub = Hub::Hub()
  hub.publish(
    AgentStarted(
      @json.from_json({
        "run_id": "r-zero",
        "session": "s-zero",
        "submission_id": "sub-zero",
      }),
    ),
  )
  hub.publish(
    AgentFinished(
      @json.from_json({ "run_id": "r-zero", "status": "failed", "exit_code": 1 }),
    ),
  )
  guard hub.runs(known=[
      {
        session: "s-zero",
        run_id: Some("r-zero"),
        submission_id: Some("sub-zero"),
      },
    ]).settled
    is [settlement] else {
    fail("an abnormal finish was withheld from its own caller")
  }
  assert_eq(settlement.status, "failed")
  assert_eq(settlement.exit_code, Some(1))
  guard hub.runs(known=[
      {
        session: "other-session",
        run_id: Some("r-zero"),
        submission_id: Some("sub-zero"),
      },
    ]).settled
    is [] else {
    fail("a non-matching reconnect identity received a settlement")
  }
}

///|
test "a duplicate finish never downgrades a settlement" {
  let hub = Hub::Hub()
  hub.publish(
    AgentStarted(
      @json.from_json({
        "run_id": "r-dedup",
        "session": "s-dedup",
        "submission_id": "sub-dedup",
      }),
    ),
  )
  hub.publish(
    AgentFinished(
      @json.from_json({
        "run_id": "r-dedup",
        "status": "failed",
        "exit_code": 9,
      }),
    ),
  )
  // Finish is idempotent: a replay that carries less than the first one —
  // no exit code, no sequence — cannot erase what was already recorded.
  hub.publish(
    AgentFinished(@json.from_json({ "run_id": "r-dedup", "status": "failed" })),
  )
  let reply = hub.runs(known=[
    {
      session: "s-dedup",
      run_id: Some("r-dedup"),
      submission_id: Some("sub-dedup"),
    },
  ])
  guard reply.settled is [settlement] else {
    fail("deduplicated settlement missing")
  }
  assert_eq(settlement.exit_code, Some(9))
}

///|
async test "agent.runs keeps old requests compatible and decodes known selectors" {
  let state = ApiState::ApiState(engine="unused")
  let connection = @host.HostConnection()
  state.hub.publish(
    AgentStarted(
      @json.from_json({
        "run_id": "r-api",
        "session": "s-api",
        "submission_id": "sub-api",
      }),
    ),
  )
  state.hub.publish(
    AgentFinished(@json.from_json({ "run_id": "r-api", "status": "finished" })),
  )
  let mut runs_endpoint = None
  for endpoint in endpoints(state, connection) {
    if endpoint.name() == "agent.runs" {
      runs_endpoint = Some(endpoint)
      break
    }
  }
  guard runs_endpoint is Some(runs_endpoint) else {
    fail("agent.runs endpoint missing")
  }
  let legacy : @protocol.RunsReply = @json.from_json(
    runs_endpoint.invoke(Json::empty_object()),
  )
  guard legacy is { runs: [], settled: [], approvals: [], .. } else {
    fail("legacy agent.runs request changed shape")
  }
  let replay : @protocol.RunsReply = @json.from_json(
    runs_endpoint.invoke({
      "known": [
        { "session": "s-api", "run_id": "r-api", "submission_id": "sub-api" },
      ],
    }),
  )
  guard replay is { settled: [settlement], .. } else {
    fail("agent.runs did not decode the known selector")
  }
  assert_eq(settlement.run_id, "r-api")
}
