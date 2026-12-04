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
      api_key="test-key",
      model=Deepseek(V4Flash),
      session=Session(SessionId("usage"), system_prompt="s"),
      content=Content([Text("go")]),
      append_item=(session, item) => session.append(item),
      max_steps=2,
      api_url=url,
      tools~,
    )
    // One usage per response, on the item that first records it: the
    // tool-call step and the final answer.
    let recorded : Array[Int32] = []
    let first_tokens : Array[Int64?] = []
    for event in result.events() {
      if event.item() is Assistant(message) && message.usage() is Some(usage) {
        recorded.push(usage.total_tokens)
        assert_true(message.started_at_ms() is Some(_))
        first_tokens.push(message.first_token_at_ms())
      }
    }
    assert_eq(recorded, [110, 220])
    // Tool-call delta with no content/reasoning emits no first_token_at_ms;
    // the streamed text answer records its first token timestamp.
    assert_true(first_tokens[0] is None)
    assert_true(first_tokens[1] is Some(_))
  }
}

///|
async test "stream retries increment telemetry, capture reason, and reset TTFB" {
  @async.with_task_group() <| group => {
    let mut requests = 0
    guard serve_chat_completions(
        group,
        "local TCP bind unavailable; skipping stream retry telemetry test",
        max_connections=2,
        (_request, _body, conn) => {
          requests += 1
          if requests == 1 {
            conn.send_response(503, "Service Unavailable", extra_headers={
              "Content-Type": "text/plain",
            })
            conn.text.write("temporary overload")
          } else {
            conn.send_response(200, "OK", extra_headers={
              "Content-Type": "text/event-stream",
            })
            conn.text.write(
              (
                #|data: {"choices":[{"delta":{"content":"recovered"}}],"usage":{"prompt_tokens":10,"completion_tokens":5,"total_tokens":15}}
                #|
                #|data: [DONE]
                #|
                #|
              ),
            )
          }
        },
      )
      is Some(url) else {
      return
    }
    let result = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      api_key="test-key",
      model=Deepseek(V4Flash),
      session=Session(SessionId("retry-telemetry"), system_prompt="s"),
      content=Content([Text("go")]),
      append_item=(session, item) => session.append(item),
      max_steps=1,
      api_url=url,
      retry_attempts=2,
      retry_backoff_ms=1,
    )
    let recorded : Array[(Int64?, Int64?, Int32?, String?)] = []
    for event in result.events() {
      if event.item() is Assistant(message) {
        recorded.push(
          (
            message.started_at_ms(),
            message.first_token_at_ms(),
            message.stream_retries(),
            message.stream_retry_reason(),
          ),
        )
      }
    }
    assert_eq(recorded.length(), 1)
    let (started, first_token, retries, reason) = recorded[0]
    assert_true(started is Some(_))
    assert_true(first_token is Some(_))
    assert_eq(retries, Some(1))
    assert_true(reason is Some(text) && text.contains("503"))
  }
}

///|
async test "finish control tool records request telemetry once without replay duplication" {
  @async.with_task_group() <| group => {
    guard serve_chat_completions(
        group,
        "local TCP bind unavailable; skipping finish replay suppression test",
        max_connections=2,
        (_request, _body, conn) => {
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          conn.text.write(
            (
              #|data: {"choices":[{"delta":{"reasoning_content":"think","tool_calls":[{"index":0,"id":"fin_1","type":"function","function":{"name":"finish","arguments":"{}"}}]}}],"usage":{"prompt_tokens":20,"completion_tokens":8,"total_tokens":28}}
              #|
              #|data: [DONE]
              #|
              #|
            ),
          )
        },
      )
      is Some(url) else {
      return
    }
    let tools = @agent_tool.Tools([
      AgentToolDefinition(
        name="finish",
        description="Finish the turn.",
        schema=JsonSchema({ "type": "object" }),
        execute=Sync(_args => @agent_tool.ToolAction::finish("all done")),
        control=true,
      ),
    ])
    let result = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      api_key="test-key",
      model=Deepseek(V4Flash),
      session=Session(SessionId("finish-telemetry"), system_prompt="s"),
      content=Content([Text("go")]),
      append_item=(session, item) => session.append(item),
      max_steps=1,
      api_url=url,
      tools~,
    )
    let assistants : Array[(Int64?, Int64?, Int32?)] = []
    for event in result.events() {
      if event.item() is Assistant(message) {
        assistants.push(
          (
            message.started_at_ms(),
            message.first_token_at_ms(),
            message.stream_retries(),
          ),
        )
      }
    }
    // `Control(Finish)` calls `finish_turn(..., answer_already_durable=true)`:
    // only the single tool-call Assistant message is emitted with telemetry.
    assert_eq(assistants.length(), 1)
    assert_true(assistants[0].0 is Some(_))
    assert_true(assistants[0].1 is Some(_))
    assert_eq(assistants[0].2, None)
  }
}

///|
async test "continue_into_goal_check preserves request telemetry on kept no-tool answers" {
  @async.with_task_group() <| group => {
    let mut requests = 0
    guard serve_chat_completions(
        group,
        "local TCP bind unavailable; skipping goal check telemetry test",
        max_connections=3,
        (_request, _body, conn) => {
          requests += 1
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          let text = if requests == 1 {
            "candidate answer"
          } else {
            "final checked"
          }
          conn.text.write(
            (
              $|data: {"choices":[{"delta":{"content":"\{text}"}}],"usage":{"prompt_tokens":20,"completion_tokens":5,"total_tokens":25}}
              $|
              $|data: [DONE]
              $|
              $|
            ),
          )
        },
      )
      is Some(url) else {
      return
    }
    let seed = @agent_session.Session(
      SessionId("goal-check-telemetry"),
      system_prompt="s",
    ).append(
      Runtime(RuntimeNotice("\{@agent_session.GoalPrefix}\nConfirm everything")),
    )
    let result = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      api_key="test-key",
      model=Deepseek(V4Flash),
      session=seed,
      content=Content([Text("finish task")]),
      append_item=(session, item) => session.append(item),
      max_steps=2,
      api_url=url,
    )
    let kept_telemetries : Array[(String, Int64?, Int64?)] = []
    for event in result.events() {
      if event.item() is Assistant(message) {
        kept_telemetries.push(
          (
            message.content(),
            message.started_at_ms(),
            message.first_token_at_ms(),
          ),
        )
      }
    }
    assert_eq(kept_telemetries.length(), 2)
    assert_eq(kept_telemetries[0].0, "candidate answer")
    assert_true(kept_telemetries[0].1 is Some(_))
    assert_true(kept_telemetries[0].2 is Some(_))
    assert_eq(kept_telemetries[1].0, "final checked")
    assert_true(kept_telemetries[1].1 is Some(_))
    assert_true(kept_telemetries[1].2 is Some(_))
  }
}
