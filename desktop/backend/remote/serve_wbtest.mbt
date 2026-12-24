///|
async test "readiness precedes the first forwarded hub notification" {
  let state = @api.ApiState(engine="unused")
  let subscription = WsClientActor(state).open_subscription(on_overflow=() => ())
  defer subscription.notifications.close()
  state.publish(
    SessionEvent({
      session: "session-1",
      sequence: 1,
      event: {
        sequence: 1,
        ts: None,
        item: User({ content: Content([Text("test")]), submission_id: None, }),
      },
      session_root: "/sessions/global",
    }),
  )
  guard subscription.out.get() is Notify(readiness) else {
    fail("expected readiness notification")
  }
  assert_eq(readiness.wire_name(), "agent.connected")
  guard subscription.out.get() is Notify(forwarded) else {
    fail("expected forwarded notification")
  }
  assert_eq(forwarded.wire_name(), "session.event")
}

///|
async test "a full outbound queue rejects responses and retires its subscription" {
  let out : @async.Queue[Outgoing] = Queue(kind=Blocking(1))
  enqueue_outgoing(out, Response(null))
  try enqueue_outgoing(out, Response(null)) catch {
    SlowClient(_) => ()
    error => raise error
  } noraise {
    _ => fail("a full outbound queue accepted another response")
  }
  let state = @api.ApiState(engine="unused")
  let mut disconnected = false
  let subscription = WsClientActor(state).open_subscription(on_overflow=() => {
    disconnected = true
  })
  defer subscription.notifications.close()
  // Readiness already occupies one slot. Overflow must wake the writer with
  // a connection failure, without escaping into the hub publisher.
  for _ in 0..<OutboundQueueCapacity {
    state.publish(
      AgentConnected({ protocol: Some(@protocol.HostProtocolRevision), }),
    )
  }
  assert_true(disconnected)
  try subscription.out.get() catch {
    SlowClient(_) => ()
    error => raise error
  } noraise {
    _ => fail("overflow did not close the stalled client's outbound queue")
  }
  state.publish(
    AgentConnected({ protocol: Some(@protocol.HostProtocolRevision), }),
  )
}

///|
test "classify accepts client notifications" {
  let message : Json = {
    "jsonrpc": "2.0",
    "method": "client.notice",
    "params": { "value": true },
  }
  match classify(message.stringify()) {
    ClientNotification => ()
    _ => fail("expected a client notification")
  }
}

///|
test "classify enforces the JSON-RPC 2.0 request envelope" {
  for
    message in [
      Json({ "id": Json(1), "method": Json("session.list") }),
      { "jsonrpc": "1.0", "id": 1, "method": "session.list" },
      { "jsonrpc": "2.0", "id": true, "method": "session.list" },
      { "jsonrpc": "2.0", "id": {}, "method": "session.list" },
      { "jsonrpc": "2.0", "id": [], "method": "session.list" },
    ] {
    assert_true(classify(message.stringify()) is Invalid)
  }
  for id in [Json("request-1"), Json(1), null] {
    let message : Json = {
      "jsonrpc": "2.0",
      "id": id,
      "method": "session.list",
    }
    match classify(message.stringify()) {
      Request(actual_id, method_, Object(params)) => {
        assert_eq(actual_id, id)
        assert_eq(method_, "session.list")
        assert_eq(params.length(), 0)
      }
      _ => fail("expected a valid request")
    }
  }
}

///|
test "classify rejects non-object catalog parameters" {
  let request : Json = {
    "jsonrpc": "2.0",
    "id": "request-1",
    "method": "update.apply",
    "params": [],
  }
  match classify(request.stringify()) {
    InvalidParams(id) => assert_eq(id, Json("request-1"))
    _ => fail("expected invalid method parameters")
  }
  let notification : Json = {
    "jsonrpc": "2.0",
    "method": "client.notice",
    "params": [],
  }
  // Notifications never receive responses, including when this catalog
  // cannot consume their parameters.
  assert_true(classify(notification.stringify()) is ClientNotification)
}

///|
test "remote delivery drops notifications without a session" {
  let started_notification : @protocol.Notification = AgentStarted({
    run_id: "run-ephemeral",
    submission_id: None,
    engine: None,
    model: None,
    max_steps: None,
    session: "",
    session_root: None,
  })
  assert_true(notification_for_client(started_notification) is None)
  let event : @protocol.AgentEventPayload = {
    run_id: None,
    session: "",
    event: ToolResult(
      tool_call_id="call-1",
      tool_name="read",
      is_error=false,
      content="ephemeral result",
      brief=None,
    ),
  }
  let notification : @protocol.Notification = AgentEvent({ ..event, })
  assert_true(notification_for_client(notification) is None)
}

///|
test "remote delivery omits only canonical transcript duplicates" {
  let events : Array[@wire.Event] = [
    ToolResult(
      tool_call_id="call-1",
      tool_name="read",
      is_error=false,
      content="result",
      brief=None,
    ),
    AutoCompactionFinished(from_sequence=1, to_sequence=2, summary="summary"),
    AgentFinished(answer="answer"),
    ContextYield(to_sequence=2, answer="answer"),
  ]
  for event in events {
    let frame : @protocol.Notification = AgentEvent({
      run_id: None,
      session: "session-1",
      event,
    })
    assert_true(notification_for_client(frame) is None)
  }
}

///|
test "remote delivery retains streaming runtime and error events" {
  let events : Array[@wire.Event] = [
    AgentStep(step=1),
    AssistantDelta(content="delta"),
    ReasoningDelta(content="live reasoning"),
    ReasoningMessage(content="reasoning"),
    Usage(usage={
      prompt_tokens: 1,
      completion_tokens: 2,
      total_tokens: 3,
      prompt_cache_hit_tokens: 0,
      prompt_cache_miss_tokens: 1,
    }),
    ToolCallDecodeError(
      tool_call_id="call-1",
      tool_name="read",
      error="bad arguments",
    ),
    BackgroundNotice(content="notice"),
    GoalUpdated(goal=Some("goal")),
    SteerApplied(
      kind="prompt",
      content=Content([Text("steered")]),
      submission_id=None,
    ),
    SteerDropped(content=Content([Text("late")]), submission_id=None),
    AgentAborted(reason="cancelled"),
    MaxStepsExhausted,
    AgentSetupFailed(error="setup failed"),
    CompactionStarted(from_sequence=1, to_sequence=2),
    CompactionFailed(error="compact failed"),
  ]
  for event in events {
    let frame : @protocol.Notification = AgentEvent({
      run_id: None,
      session: "session-1",
      event,
    })
    assert_true(notification_for_client(frame) is Some(_))
  }
  assert_true(
    notification_for_client(
      SessionEvent({
        session: "session-1",
        sequence: 1,
        event: {
          sequence: 1,
          ts: None,
          item: User({ content: Content([Text("test")]), submission_id: None, }),
        },
        session_root: "/sessions/global",
      }),
    )
    is Some(_),
  )
}

///|
test "remote lifecycle frames keep state without transcript text" {
  fn expect_notification(
    value : @protocol.Notification?,
  ) -> @protocol.Notification raise {
    guard value is Some(notification) else { fail("expected a notification") }
    notification
  }

  let started = expect_notification(
    notification_for_client(
      AgentStarted({
        run_id: "run-1",
        submission_id: None,
        engine: None,
        model: None,
        max_steps: None,
        session: "session-1",
        session_root: None,
      }),
    ),
  )
  assert_eq(started.params(), { "run_id": "run-1", "session": "session-1" })
  let finished = expect_notification(
    notification_for_client(
      AgentFinished({
        run_id: "run-1",
        status: "finished",
        answer: Some("large answer"),
        exit_code: None,
      }),
    ),
  )
  assert_eq(finished.params(), {
    "run_id": "run-1",
    "status": "finished",
    "answer": "large answer",
  })
  fn client_frame(event : @wire.Event) -> @protocol.Notification raise {
    expect_notification(
      notification_for_client(
        AgentEvent({ run_id: None, session: "session-1", event, }),
      ),
    )
  }

  let compacted = client_frame(
    CompactionFinished(from_sequence=1, to_sequence=2, summary="large summary"),
  )
  assert_eq(compacted.params(), {
    "session": "session-1",
    "event": {
      "event": "compaction_finished",
      "from_sequence": 1,
      "to_sequence": 2,
      "summary": "",
    },
  })
  let settled_events : Array[@wire.Event] = [
    ReasoningMessage(content="large content"),
    AssistantMessage(content="large content"),
  ]
  for event in settled_events {
    let settled = client_frame(event)
    let event_name = match event {
      ReasoningMessage(..) => "reasoning_message"
      AssistantMessage(..) => "assistant_message"
      _ => fail("expected a semantic message")
    }
    assert_eq(settled.params(), {
      "session": "session-1",
      "event": { "event": Json(event_name), "content": "" },
    })
  }
}
