///|
async test "each provider response's usage is recorded on its assistant item" {
  @async.with_task_group() <| group => {
    let mut requests = 0
    guard serve_chat_completions(
        group,
        "local TCP bind unavailable; skipping usage record test",
        max_connections=2,
        (_request, _body, conn) => {
          requests += 1
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          if requests == 1 {
            conn.text.write(
              (
                #|data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","type":"function","function":{"name":"probe","arguments":"{}"}}]}}],"usage":{"prompt_tokens":100,"completion_tokens":10,"total_tokens":110,"prompt_cache_hit_tokens":60,"prompt_cache_miss_tokens":40}}
                #|
                #|
              ),
            )
          } else {
            conn.text.write(
              (
                #|data: {"choices":[{"delta":{"content":"done"}}],"usage":{"prompt_tokens":200,"completion_tokens":20,"total_tokens":220,"prompt_cache_hit_tokens":150,"prompt_cache_miss_tokens":50}}
                #|
                #|
              ),
            )
          }
          conn.text.write("data: [DONE]\n\n")
        },
      )
      is Some(url) else {
      return
    }
    let tools = @agent_tool.Tools([
      AgentToolDefinition(
        name="probe",
        description="Probe tool.",
        schema=JsonSchema({ "type": "object" }),
        execute=Sync(_args => @agent_tool.respond("ok")),
      ),
    ])
    let result = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      client=Client(
        api_key="test-key",
        model=Deepseek(V4Flash),
        api_url=url,
        thinking=Max,
      ),
      session=Session(SessionId("usage"), system_prompt="s"),
      content=Content([Text("go")]),
      append_item=(session, item) => session.append(item),
      max_steps=2,
      tools~,
    )
    // One usage per response, on the item that first records it: the
    // tool-call step and the final answer.
    let recorded : Array[Int32] = []
    for event in result.events() {
      if event.item() is Assistant(message) && message.usage() is Some(usage) {
        recorded.push(usage.total_tokens)
      }
    }
    assert_eq(recorded, [110, 220])
  }
}

///|
async test "a terminal failure keeps attempts, never their partial messages or tools" {
  @async.with_task_group() <| group => {
    let mut requests = 0
    guard serve_chat_completions(
        group,
        "local TCP bind unavailable; skipping failed usage test",
        max_connections=3,
        (_request, _body, conn) => {
          requests += 1
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          let chunk = match requests {
            1 =>
              (
                #|{"choices":[{"finish_reason":"insufficient_system_resource"}]}
              )
            2 =>
              (
                #|{"choices":[{"finish_reason":"insufficient_system_resource"}],"usage":{"total_tokens":0}}
              )
            _ =>
              (
                #|{"choices":[{"delta":{"content":"discard","tool_calls":[{"index":0,"id":"fail","function":{"name":"probe","arguments":"{}"}}]},"finish_reason":"content_filter"}],"usage":{"prompt_tokens":100,"completion_tokens":10,"total_tokens":110}}
              )
          }
          conn.text.write("data: \{chunk}\n\n")
        },
      )
      is Some(url) else {
      return
    }
    let mut executed = false
    let tools = @agent_tool.Tools([
      AgentToolDefinition(
        name="probe",
        description="Probe tool.",
        schema=JsonSchema({ "type": "object" }),
        execute=Sync(_args => {
          executed = true
          @agent_tool.respond("ok")
        }),
      ),
    ])
    let mut saved = @agent_session.Session(
      SessionId("failed-usage"),
      system_prompt="s",
    )
    try
      @agent.run_turn_in_scope(
        runtime=AgentRuntime(),
        scope=AgentTaskScope(group),
        client=Client(
          api_key="test-key",
          api_url=url,
          retry_attempts=4,
          retry_backoff_ms=1,
        ),
        session=saved,
        content=Content([Text("go")]),
        append_item=(session, item) => {
          saved = session.append(item)
          saved
        },
        tools~,
        max_steps=1,
      )
    catch {
      error => assert_true("\{error}".contains("finish_reason=content_filter"))
    } noraise {
      _ => fail("expected a content filter failure")
    }
    assert_eq(requests, 3)
    assert_false(executed)
    let restored : @agent_session.Session = @json.from_json(
      ToJson::to_json(saved),
    )
    let events = restored.events()
    assert_eq(events.length(), 2)
    assert_true(events[0].item() is User(_))
    assert_true(events[1].item() is Terminal(Failed(_)))
    assert_true(
      events[1].failed_attempts()
      is [None, Some({ total_tokens: 0, .. }), Some({ total_tokens: 110, .. })],
    )
    assert_false(
      restored
      .chat_messages()
      .any(msg => msg.content.text().contains("discard")),
    )
  }
}
