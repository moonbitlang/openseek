///|
async fn tool_batch_test_server(group : @async.TaskGroup) -> String? {
  let mut requests = 0
  serve_chat_completions(
    group,
    "local TCP bind unavailable; skipping tool batch test",
    max_connections=2,
    (request, request_body, conn) => {
      requests += 1
      assert_eq(request.path, "/chat/completions")
      conn.send_response(200, "OK", extra_headers={
        "Content-Type": "text/event-stream",
      })
      if requests == 1 {
        assert_true(request_body.contains("\"name\":\"first_test\""))
        assert_true(request_body.contains("\"name\":\"second_test\""))
        conn.text.write(
          (
            #|data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_first","type":"function","function":{"name":"first_test","arguments":"{}"}},{"index":1,"id":"call_second","type":"function","function":{"name":"second_test","arguments":"{}"}}]}}]}
            #|
            #|
          ),
        )
      } else {
        assert_true(request_body.contains("first-result"))
        assert_true(request_body.contains("second-result"))
        conn.text.write(
          (
            #|data: {"choices":[{"delta":{"content":"done"}}]}
            #|
            #|
          ),
        )
      }
      conn.text.write("data: [DONE]\n\n")
    },
  )
}

///|
async test "agent executes each normal tool call in a response batch" {
  @async.with_task_group() <| group => {
    guard tool_batch_test_server(group) is Some(url) else { return }
    let runtime = @agent_runtime.AgentRuntime()
    let scope = @agent_runtime.AgentTaskScope(group)
    let session = @agent_session.Session(
      SessionId("tool-batch-test"),
      system_prompt="system",
    )
    let mut first_called = false
    let mut second_called = false
    let tools = @agent_tool.Tools([
      AgentToolDefinition(
        name="first_test",
        description="First batch test tool.",
        schema=JsonSchema({ "type": "object" }),
        execute=Sync(_args => {
          first_called = true
          @agent_tool.respond("first-result")
        }),
      ),
      AgentToolDefinition(
        name="second_test",
        description="Second batch test tool.",
        schema=JsonSchema({ "type": "object" }),
        execute=Sync(_args => {
          second_called = true
          @agent_tool.respond("second-result")
        }),
      ),
    ])
    let result = @agent.run_turn_in_scope(
      runtime~,
      scope~,
      client=Client(
        api_key="test-key",
        model=Deepseek(V4Flash),
        api_url=url,
        thinking=Max,
      ),
      session~,
      content=Content([Text("run both tools")]),
      append_item=(session, item) => session.append(item),
      max_steps=2,
      tools~,
    )
    assert_true(first_called)
    assert_true(second_called)
    let events = result.events()
    assert_eq(events.length(), 6)
    assert_true(events[0].item() is User(_))
    guard events[1].item() is Assistant(message) else {
      fail("expected assistant tool-call event")
    }
    assert_eq(message.tool_calls().length(), 2)
    guard events[2].item() is Tool(first_result) else {
      fail("expected first tool result")
    }
    assert_eq(first_result.tool_call_id(), "call_first")
    assert_eq(first_result.content().text(), "first-result")
    guard events[3].item() is Tool(second_result) else {
      fail("expected second tool result")
    }
    assert_eq(second_result.tool_call_id(), "call_second")
    assert_eq(second_result.content().text(), "second-result")
    guard events[4].item() is Assistant(final_response) else {
      fail("expected durable final response")
    }
    assert_eq(final_response.content(), "done")
    guard events[5].item() is Terminal(Finished(answer)) else {
      fail("expected finished terminal")
    }
    assert_eq(answer, "done")
  }
}

///|
/// A stand-in that answers every request with a single `tool_name` call
/// (id `call_id`), after checking the request advertised that tool.
async fn one_tool_call_server(
  group : @async.TaskGroup,
  skip_message : String,
  tool_name~ : String,
  call_id~ : String,
) -> String? {
  serve_chat_completions(group, skip_message, max_connections=1, (
    _request,
    request_body,
    conn,
  ) => {
    assert_true(request_body.contains("\"name\":\"\{tool_name}\""))
    conn.send_response(200, "OK", extra_headers={
      "Content-Type": "text/event-stream",
    })
    conn.text.write(
      "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"\{call_id}\",\"type\":\"function\",\"function\":{\"name\":\"\{tool_name}\",\"arguments\":\"{}\"}}]}}]}\n\n",
    )
    conn.text.write("data: [DONE]\n\n")
  })
}

///|
async test "max-step exhaustion preserves continued session state" {
  @async.with_task_group() <| group => {
    guard one_tool_call_server(
        group,
        "local TCP bind unavailable; skipping max-step exhaustion test",
        tool_name="continue_test",
        call_id="call_continue",
      )
      is Some(url) else {
      return
    }
    let runtime = @agent_runtime.AgentRuntime()
    let scope = @agent_runtime.AgentTaskScope(group)
    let session = @agent_session.Session(
      SessionId("max-step-exhaustion-test"),
      system_prompt="system",
    )
    let tools = @agent_tool.Tools([
      AgentToolDefinition(
        name="continue_test",
        description="Force the agent loop to continue.",
        schema=JsonSchema({ "type": "object" }),
        execute=Sync(_args => @agent_tool.respond("continue-result")),
      ),
    ])
    let result = @agent.run_turn_in_scope(
      runtime~,
      scope~,
      client=Client(
        api_key="test-key",
        model=Deepseek(V4Flash),
        api_url=url,
        thinking=Max,
      ),
      session~,
      content=Content([Text("run one tool then exhaust")]),
      append_item=(session, item) => session.append(item),
      max_steps=1,
      tools~,
    )
    let events = result.events()
    assert_eq(events.length(), 4)
    assert_true(events[0].item() is User(_))
    guard events[1].item() is Assistant(message) else {
      fail("expected assistant tool-call event")
    }
    assert_eq(message.tool_calls().length(), 1)
    guard events[2].item() is Tool(tool_result) else {
      fail("expected tool result")
    }
    assert_eq(tool_result.tool_call_id(), "call_continue")
    assert_eq(tool_result.content().text(), "continue-result")
    assert_true(events[3].item() is Terminal(MaxStepsExhausted))
  }
}

///|
async test "agent failure terminal uses the latest persisted session" {
  @async.with_task_group() <| group => {
    guard one_tool_call_server(
        group,
        "local TCP bind unavailable; skipping append failure test",
        tool_name="ok_test",
        call_id="call_ok",
      )
      is Some(url) else {
      return
    }
    let runtime = @agent_runtime.AgentRuntime()
    let scope = @agent_runtime.AgentTaskScope(group)
    let initial = @agent_session.Session(
      SessionId("append-failure-test"),
      system_prompt="system",
    )
    let mut persisted = initial
    let mut rejected_tool_result = false
    let tools = @agent_tool.Tools([
      AgentToolDefinition(
        name="ok_test",
        description="Produce a normal response after the assistant tool call.",
        schema=JsonSchema({ "type": "object" }),
        execute=Sync(_args => @agent_tool.respond("ok-result")),
      ),
    ])
    let _ = @agent.run_turn_in_scope(
      runtime~,
      scope~,
      client=Client(
        api_key="test-key",
        model=Deepseek(V4Flash),
        api_url=url,
        thinking=Max,
      ),
      session=initial,
      content=Content([Text("run the append failure tool")]),
      append_item=(session, item) => {
        assert_eq(session.events().length(), persisted.events().length())
        if item is Tool(_) && !rejected_tool_result {
          rejected_tool_result = true
          fail("persist tool result failed")
        }
        let next = session.append(item)
        persisted = next
        next
      },
      max_steps=1,
      tools~,
    ) catch {
      error => {
        assert_true("\{error}".contains("persist tool result failed"))
        assert_true(rejected_tool_result)
        let events = persisted.events()
        assert_eq(events.length(), 3)
        assert_true(events[0].item() is User(_))
        guard events[1].item() is Assistant(message) else {
          fail("expected persisted assistant tool call")
        }
        assert_eq(message.tool_calls().length(), 1)
        guard events[2].item() is Terminal(Failed(message)) else {
          fail("expected persisted failure terminal")
        }
        assert_true(message.contains("persist tool result failed"))
        return
      }
    }
    fail("expected append failure")
  }
}

///|
async test "malformed and non-object tool call arguments normalize on replay without altering execution or durable history" {
  let valid_raw = " { \"b\" : 2 , \"a\" : \"ok\" } "
  let malformed_raw = "{\"kind\":\"review\":"
  let non_object_raw = "[]"
  @async.with_task_group() <| group => {
    let mut requests = 0
    let second_request : Ref[Json?] = Ref(None)
    let first_chunk : Json = {
      "choices": [
        {
          "delta": {
            "content": "dispatching batch",
            "reasoning_content": "check all units",
            "tool_calls": [
              {
                "index": 0,
                "id": "call_valid",
                "type": "function",
                "function": { "name": "valid_tool", "arguments": valid_raw },
              },
              {
                "index": 1,
                "id": "call_bad",
                "type": "function",
                "function": { "name": "bad_tool", "arguments": malformed_raw },
              },
              {
                "index": 2,
                "id": "call_arr",
                "type": "function",
                "function": {
                  "name": "array_tool",
                  "arguments": non_object_raw,
                },
              },
            ],
          },
        },
      ],
    }
    guard serve_chat_completions(
        group,
        "local TCP bind unavailable; skipping malformed tool call test",
        max_connections=2,
        (_request, request_body, conn) => {
          requests += 1
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          if requests == 1 {
            conn.text.write("data: \{first_chunk.stringify()}\n\n")
          } else {
            second_request.val = Some(@json.parse(request_body))
            conn.text.write(
              "data: {\"choices\":[{\"delta\":{\"content\":\"recovered\"}}]}\n\n",
            )
          }
          conn.text.write("data: [DONE]\n\n")
        },
      )
      is Some(url) else {
      return
    }
    @emit.open()
    defer @emit.close()
    ignore(drain_emitted())
    let mut valid_calls = 0
    let mut bad_calls = 0
    let array_arg_seen : Ref[Json?] = Ref(None)
    let tools = @agent_tool.Tools([
      AgentToolDefinition(
        name="valid_tool",
        description="Valid tool.",
        schema=JsonSchema({ "type": "object" }),
        execute=Sync(_args => {
          valid_calls += 1
          @agent_tool.respond("valid-ok")
        }),
      ),
      AgentToolDefinition(
        name="bad_tool",
        description="Must not execute on malformed JSON.",
        schema=JsonSchema({ "type": "object" }),
        execute=Sync(_args => {
          bad_calls += 1
          @agent_tool.respond("should-not-run")
        }),
      ),
      AgentToolDefinition(
        name="array_tool",
        description="Records the raw parsed JSON value.",
        schema=JsonSchema({ "type": "object" }),
        execute=Sync(args => {
          array_arg_seen.val = Some(args)
          @agent_tool.respond("array-seen")
        }),
      ),
    ])
    let session = @agent_session.Session(
      SessionId("malformed-batch"),
      system_prompt="system",
    )
    let result = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      api_key="test-key",
      model=Deepseek(V4Flash),
      session~,
      content=Content([Text("run mixed batch")]),
      append_item=(session, item) => session.append(item),
      max_steps=2,
      api_url=url,
      tools~,
    )
    assert_eq(requests, 2)
    assert_eq(valid_calls, 1)
    assert_eq(bad_calls, 0)
    assert_eq(array_arg_seen.val, Some(Json::array([])))

    // Exactly one decode error event was emitted for this turn's malformed call.
    // Filter by call id because the protocol sink is shared with concurrently
    // running tests in the same binary.
    let decode_events = drain_emitted().filter(entry => {
      entry
      is { "event": "tool_call_decode_error", "tool_call_id": "call_bad", .. }
    })
    assert_eq(decode_events.length(), 1)
    guard decode_events[0]
      is {
        "tool_call_id": "call_bad",
        "tool_name": "bad_tool",
        "error": String(emitted_error),
        ..
      } else {
      fail("unexpected decode error event: \{decode_events[0].stringify()}")
    }
    assert_true(emitted_error.contains("bad_tool arguments are not valid JSON"))
    assert_false(emitted_error.contains("Failure("))

    // The actual second HTTP request carries normalized "{}" for malformed and
    // non-object calls while keeping the valid object byte-for-byte unchanged.
    guard second_request.val is Some({ "messages": Array(messages), .. }) else {
      fail("expected second request messages")
    }
    assert_true(
      messages[2]
      is {
        "role": "assistant",
        "content": "dispatching batch",
        "reasoning_content": "check all units",
        "tool_calls": [
          {
            "id": "call_valid",
            "function": { "name": "valid_tool", "arguments": actual_valid, .. },
            ..
          },
          {
            "id": "call_bad",
            "function": { "name": "bad_tool", "arguments": "{}", .. },
            ..
          },
          {
            "id": "call_arr",
            "function": { "name": "array_tool", "arguments": "{}", .. },
            ..
          },
        ],
        ..
      } &&
      actual_valid == Json::string(valid_raw),
    )
    assert_true(
      messages[3]
      is {
        "role": "tool",
        "tool_call_id": "call_valid",
        "content": "valid-ok",
        ..
      },
    )
    guard messages[4]
      is {
        "role": "tool",
        "tool_call_id": "call_bad",
        "content": String(bad_result),
        ..
      } else {
      fail("expected decode error tool message")
    }
    assert_true(bad_result.contains("bad_tool arguments are not valid JSON"))
    assert_true(bad_result.contains("The tool did not run."))
    assert_true(bad_result.contains("shown as {} in model history"))
    assert_false(bad_result.contains("Failure("))
    assert_true(
      messages[5]
      is {
        "role": "tool",
        "tool_call_id": "call_arr",
        "content": "array-seen",
        ..
      },
    )

    // Durable assistant event still holds all three original raw argument strings.
    guard result.events()[1].item() is Assistant(durable) else {
      fail("expected durable assistant event")
    }
    assert_eq(durable.tool_calls().map(call => call.arguments), [
      valid_raw, malformed_raw, non_object_raw,
    ])
    assert_true(result.last_terminal() is Some(Finished("recovered")))
  }
}

///|
async test "malformed finish tool call fails decode instead of finishing early" {
  let malformed_finish = "{\"answer\":"
  @async.with_task_group() <| group => {
    let mut requests = 0
    let second_request : Ref[Json?] = Ref(None)
    let first_chunk : Json = {
      "choices": [
        {
          "delta": {
            "tool_calls": [
              {
                "index": 0,
                "id": "call_finish_bad",
                "type": "function",
                "function": { "name": "finish", "arguments": malformed_finish },
              },
            ],
          },
        },
      ],
    }
    guard serve_chat_completions(
        group,
        "local TCP bind unavailable; skipping malformed finish test",
        max_connections=2,
        (_request, request_body, conn) => {
          requests += 1
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/event-stream",
          })
          if requests == 1 {
            conn.text.write("data: \{first_chunk.stringify()}\n\n")
          } else {
            second_request.val = Some(@json.parse(request_body))
            conn.text.write(
              "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call_finish_ok\",\"type\":\"function\",\"function\":{\"name\":\"finish\",\"arguments\":\"{\\\"answer\\\":\\\"final answer\\\"}\"}}]}}]}\n\n",
            )
          }
          conn.text.write("data: [DONE]\n\n")
        },
      )
      is Some(url) else {
      return
    }
    let tools = @agent_tool.Tools([@finish.definition()])
    let session = @agent_session.Session(
      SessionId("malformed-finish"),
      system_prompt="system",
    )
    let result = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      api_key="test-key",
      model=Deepseek(V4Flash),
      session~,
      content=Content([Text("finish carefully")]),
      append_item=(session, item) => session.append(item),
      max_steps=3,
      api_url=url,
      tools~,
    )
    assert_eq(requests, 2)
    guard second_request.val is Some({ "messages": Array(messages), .. }) else {
      fail("expected second request after malformed finish")
    }
    assert_true(
      messages[2]
      is {
        "role": "assistant",
        "tool_calls": [
          {
            "id": "call_finish_bad",
            "function": { "name": "finish", "arguments": "{}", .. },
            ..
          },
        ],
        ..
      },
    )
    assert_true(result.last_terminal() is Some(Finished("final answer")))
  }
}
