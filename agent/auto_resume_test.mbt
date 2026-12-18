///|
fn sse_tool_call_with_args(
  id : String,
  name : String,
  arguments : String,
  total_tokens : Int32,
) -> String {
  (
    {
      "choices": [
        {
          "delta": {
            "tool_calls": [
              {
                "index": 0,
                "id": id,
                "type": "function",
                "function": { "name": name, "arguments": arguments },
              },
            ],
          },
        },
      ],
      "usage": usage_json(total_tokens),
    } : Json).stringify()
}

///|
async test "soft-ceiling tool batch checkpoints and auto-continues to finish" {
  @async.with_task_group() <| group => {
    let main_requests : Array[Json] = []
    let checkpoint_requests : Array[Json] = []
    let handle = request => {
      if is_checkpoint_request(request) {
        checkpoint_requests.push(request)
        Body(checkpoint_body("SOFT-RESUME-SUMMARY"))
      } else {
        main_requests.push(request)
        if main_requests.length() == 1 {
          Sse(sse_tool_call("call_1", "probe", 700_000))
        } else {
          Sse(sse_final("finished after soft checkpoint", 120_000))
        }
      }
    }
    guard auto_compact_test_server(group, handle) is Some(url) else { return }
    let session = @agent_session.Session(
      SessionId("soft-auto-resume"),
      system_prompt="system",
    )
    let result = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      client=Client(
        api_key="test-key",
        model=Deepseek(V4Flash),
        api_url=url,
        thinking=Max,
      ),
      session~,
      content=Content([Text("build the parser")]),
      append_item=(session, item) => session.append(item),
      tools=probe_tools(["raw-probe-output"]),
    )
    assert_eq(main_requests.length(), 2)
    assert_eq(checkpoint_requests.length(), 1)
    assert_eq(finished_answer(result), "finished after soft checkpoint")
    let second_body = main_requests[1].stringify()
    assert_true(second_body.contains("SOFT-RESUME-SUMMARY"))
    assert_true(second_body.contains(@agent_session.ContextContinuePrefix))
    // Covered pre-checkpoint raw task and tool result are folded away.
    assert_false(second_body.contains("build the parser"))
    assert_false(second_body.contains("raw-probe-output"))
    for event in result.events() {
      assert_false(event.item() is Terminal(ContextYield(_)))
    }
  }
}

///|
async test "hard-ceiling batch skip-closes, checkpoints, and auto-continues via run_turn_with_append" {
  @async.with_task_group() <| group => {
    let main_requests : Array[Json] = []
    let checkpoint_requests : Array[Json] = []
    let handle = request => {
      if is_checkpoint_request(request) {
        checkpoint_requests.push(request)
        Body(checkpoint_body("HARD-RESUME-SUMMARY"))
      } else {
        main_requests.push(request)
        if main_requests.length() == 1 {
          Sse(sse_tool_call("call_1", "probe", 900_000))
        } else {
          Sse(sse_final("recovered after hard skip", 100_000))
        }
      }
    }
    guard auto_compact_test_server(group, handle) is Some(url) else { return }
    let session = @agent_session.Session(
      SessionId("hard-auto-resume"),
      system_prompt="system",
    )
    let result = @agent.run_turn_with_append(
      client=Client(
        api_key="test-key",
        model=Deepseek(V4Flash),
        api_url=url,
        thinking=Max,
      ),
      session~,
      task="large task",
      append_item=(session, item) => session.append(item),
      max_context_continuations=1,
    )
    assert_eq(main_requests.length(), 2)
    assert_eq(checkpoint_requests.length(), 1)
    assert_eq(finished_answer(result), "recovered after hard skip")
    let second_body = main_requests[1].stringify()
    assert_true(second_body.contains("HARD-RESUME-SUMMARY"))
    assert_true(second_body.contains(@agent_session.ContextContinuePrefix))
  }
}

///|
async test "running batch budget stops mid-batch, checkpoints, and auto-continues" {
  @async.with_task_group() <| group => {
    let main_requests : Array[Json] = []
    let checkpoint_requests : Array[Json] = []
    let handle = request => {
      if is_checkpoint_request(request) {
        checkpoint_requests.push(request)
        Body(checkpoint_body("BUDGET-RESUME-SUMMARY"))
      } else {
        main_requests.push(request)
        if main_requests.length() == 1 {
          Sse(sse_tool_calls(flood_batch(6), 699_999))
        } else {
          Sse(sse_final("finished after budget checkpoint", 100_000))
        }
      }
    }
    guard auto_compact_test_server(group, handle) is Some(url) else { return }
    let session = @agent_session.Session(
      SessionId("budget-auto-resume"),
      system_prompt="system",
    )
    let result = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      client=Client(
        api_key="test-key",
        model=Deepseek(V4Flash),
        api_url=url,
        thinking=Max,
      ),
      session~,
      content=Content([Text("process batches")]),
      append_item=(session, item) => session.append(item),
      tools=flood_tools(59_000),
    )
    assert_eq(main_requests.length(), 2)
    assert_eq(checkpoint_requests.length(), 1)
    assert_eq(finished_answer(result), "finished after budget checkpoint")
    assert_true(main_requests[1].stringify().contains("BUDGET-RESUME-SUMMARY"))
  }
}

///|
async test "multi-cycle auto-resume chains checkpoints and yields once continuation budget exhausts" {
  @async.with_task_group() <| group => {
    let main_requests : Array[Json] = []
    let checkpoint_requests : Array[Json] = []
    let handle = request => {
      if is_checkpoint_request(request) {
        checkpoint_requests.push(request)
        Body(checkpoint_body("CYCLE-SUMMARY-\{checkpoint_requests.length()}"))
      } else {
        main_requests.push(request)
        Sse(sse_tool_call("call_\{main_requests.length()}", "probe", 900_000))
      }
    }
    guard auto_compact_test_server(group, handle) is Some(url) else { return }
    let session = @agent_session.Session(
      SessionId("multi-cycle-budget"),
      system_prompt="system",
    )
    let result = @agent.run_turn_in_scope(
      runtime=AgentRuntime(),
      scope=AgentTaskScope(group),
      client=Client(
        api_key="test-key",
        model=Deepseek(V4Flash),
        api_url=url,
        thinking=Max,
      ),
      session~,
      content=Content([Text("long grind")]),
      append_item=(session, item) => session.append(item),
      max_context_continuations=2,
      tools=probe_tools(["r1", "r2", "r3"]),
    )
    // Two continuations allow 3 context-window cycles; the 3rd ceiling crossing
    // checkpoints once more and then seals with ContextYield.
    assert_eq(main_requests.length(), 3)
    assert_eq(checkpoint_requests.length(), 3)
    assert_true(yield_notice(result).contains("[context ceiling]"))
    assert_eq(summary_before_terminal(result).content(), "CYCLE-SUMMARY-3")
    // Request 3 sees the second summary (which covered the first summary).
    let third_body = main_requests[2].stringify()
    assert_true(third_body.contains("CYCLE-SUMMARY-2"))
    assert_false(third_body.contains("CYCLE-SUMMARY-1"))
  }
}

///|
async test "pre-checkpoint and late steers survive into the auto-continued request" {
  @async.with_task_group() <| group => {
    let runtime = @agent_runtime.AgentRuntime()
    let main_requests : Array[Json] = []
    let checkpoint_requests : Array[Json] = []
    let handle = request => {
      if is_checkpoint_request(request) {
        checkpoint_requests.push(request)
        runtime.queue_steer(
          Prompt(Content([Text("late steer instruction")]), submission_id=None),
        )
        Body(checkpoint_body("STEERED-SUMMARY"))
      } else {
        main_requests.push(request)
        if main_requests.length() == 1 {
          // No-tool answer at the soft ceiling losing to an in-flight steer.
          runtime.queue_steer(
            Prompt(
              Content([Text("early steer instruction")]),
              submission_id=None,
            ),
          )
          Sse(sse_final("premature answer", 750_000))
        } else {
          Sse(sse_final("addressed both steers", 100_000))
        }
      }
    }
    guard auto_compact_test_server(group, handle) is Some(url) else { return }
    let session = @agent_session.Session(
      SessionId("steered-auto-resume"),
      system_prompt="system",
    )
    let result = @agent.run_turn_in_scope(
      runtime~,
      scope=AgentTaskScope(group),
      client=Client(
        api_key="test-key",
        model=Deepseek(V4Flash),
        api_url=url,
        thinking=Max,
      ),
      session~,
      content=Content([Text("initial task")]),
      append_item=(session, item) => session.append(item),
    )
    assert_eq(main_requests.length(), 2)
    assert_eq(checkpoint_requests.length(), 1)
    assert_eq(finished_answer(result), "addressed both steers")
    let second_body = main_requests[1].stringify()
    assert_true(second_body.contains("STEERED-SUMMARY"))
    assert_true(second_body.contains("early steer instruction"))
    assert_true(second_body.contains("late steer instruction"))
  }
}

///|
async test "standing goal and active plan checklist re-surface after checkpoint continuation" {
  @async.with_task_group() <| group => {
    let main_requests : Array[Json] = []
    let checkpoint_requests : Array[Json] = []
    let handle = request => {
      if is_checkpoint_request(request) {
        checkpoint_requests.push(request)
        Body(checkpoint_body("GOAL-PLAN-SUMMARY"))
      } else {
        main_requests.push(request)
        match main_requests.length() {
          1 =>
            Sse(
              sse_tool_call_with_args(
                "call_plan", "plan", "{\"steps\":[{\"title\":\"write parser\",\"status\":\"completed\"},{\"title\":\"run tests\",\"status\":\"in_progress\"}]}",
                750_000,
              ),
            )
          // Attempt to finish without confirming the standing goal: the
          // re-armed finish check intercepts it in the new context cycle.
          2 => Sse(sse_final("looks done", 120_000))
          _ =>
            Sse(
              (
                {
                  "choices": [
                    {
                      "delta": {
                        "tool_calls": [
                          {
                            "index": 0,
                            "id": "call_goal",
                            "type": "function",
                            "function": {
                              "name": "goal",
                              "arguments": "{\"status\":\"met\"}",
                            },
                          },
                          {
                            "index": 1,
                            "id": "call_finish",
                            "type": "function",
                            "function": {
                              "name": "finish",
                              "arguments": "{\"answer\":\"goal verified and met\"}",
                            },
                          },
                        ],
                      },
                    },
                  ],
                  "usage": usage_json(130_000),
                } : Json).stringify(),
            )
        }
      }
    }
    guard auto_compact_test_server(group, handle) is Some(url) else { return }
    let session = @agent_session.Session(
        SessionId("goal-plan-resume"),
        system_prompt="system",
      )
      .append(
        Runtime(
          RuntimeNotice("\{@agent_session.GoalPrefix}\nship full test suite"),
        ),
      )
      .append(Terminal(Finished("acknowledged")))
    let tools : @agent_tool.Tools = Tools([
      @plan.definition(),
      @goal.definition(),
      @finish.definition(),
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
      session~,
      content=Content([Text("start working")]),
      append_item=(session, item) => session.append(item),
      tools~,
    )
    assert_eq(main_requests.length(), 3)
    assert_eq(checkpoint_requests.length(), 1)
    assert_eq(finished_answer(result), "goal verified and met")
    assert_true(result.current_goal() is None)
    // Request 2 (right after the checkpoint) re-surfaces both the standing goal
    // reminder and the recorded plan checklist.
    let second_body = main_requests[1].stringify()
    assert_true(second_body.contains("GOAL-PLAN-SUMMARY"))
    assert_true(second_body.contains(@agent_session.ContextContinuePrefix))
    assert_true(second_body.contains(@agent_session.GoalReminderPrefix))
    assert_true(second_body.contains("ship full test suite"))
    assert_true(second_body.contains(@agent_session.PlanReminderPrefix))
    assert_true(second_body.contains("run tests"))
    // Request 3 proves finish_checked was re-armed for the new context cycle.
    let third_body = main_requests[2].stringify()
    assert_true(third_body.contains(@agent_session.GoalCheckPrefix))
  }
}
