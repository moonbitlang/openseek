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
