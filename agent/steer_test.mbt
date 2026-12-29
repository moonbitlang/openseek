///|
/// A one-request DeepSeek stand-in for steering tests: asserts the request
/// carries both the original task and the steered text as user messages, then
/// streams a plain content answer so the turn finishes without tool calls.
async fn steer_test_server(group : @async.TaskGroup) -> String? {
  serve_chat_completions(
    group,
    "local TCP bind unavailable; skipping steer test",
    max_connections=1,
    (request, request_body, conn) => {
      assert_eq(request.path, "/chat/completions")
      assert_true(request_body.contains("do the task"))
      assert_true(request_body.contains("also rename the file"))
      // The prebuilt registry reached the request: the standard tools ride
      // along even though the caller, not the turn, constructed them.
      assert_true(request_body.contains("\"name\":\"mbtx\""))
      conn.send_response(200, "OK", extra_headers={
        "Content-Type": "text/event-stream",
      })
      conn.text.write(
        "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}\n\n",
      )
      conn.text.write("data: [DONE]\n\n")
    },
  )
}

///|
async test "queued steering is folded in at the next step boundary" {
  @async.with_task_group() <| group => {
    guard steer_test_server(group) is Some(url) else { return }
    let runtime = @agent_runtime.AgentRuntime()
    let scope = @agent_runtime.AgentTaskScope(group)
    // Steer before the turn starts: the loop drains the steering queue at
    // its first step boundary, so the steered text must reach the model
    // alongside the task (the mock server asserts both are in the body).
    runtime.queue_steer(
      Prompt(
        Content([Text("also rename the file")]),
        submission_id=Some("steer-1"),
      ),
    )
    runtime.queue_steer(
      Prompt(
        Content([Text("also rename the file")]),
        submission_id=Some("steer-2"),
      ),
    )
    let session = @agent_session.Session(
      SessionId("steer-test"),
      system_prompt="system",
    )
    // The registry is built once by the caller, the way a serve-mode engine
    // shares it across turns.
    let tools = @agent.build_tools(runtime, scope)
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
      content=Content([Text("do the task")]),
      append_item=(session, item) => session.append(item),
      max_steps=2,
      tools~,
    )
    // The steered text is durably part of the conversation: task, two identical steers,
    // final response, then the terminal seal.
    let events = result.events()
    assert_eq(events.length(), 5)
    guard events[0].item() is User(task) else { fail("expected task event") }
    assert_eq(task.content().text(), "do the task")
    guard events[1].item() is User(steer) else { fail("expected steer event") }
    assert_eq(steer.content().text(), "also rename the file")
    assert_eq(steer.submission_id(), Some("steer-1"))
    guard events[2].item() is User(second) else {
      fail("expected second steer")
    }
    assert_eq(second.content(), steer.content())
    assert_eq(second.submission_id(), Some("steer-2"))
    guard events[3].item() is Assistant(response) else {
      fail("expected durable final response")
    }
    assert_eq(response.content(), "ok")
    guard events[4].item() is Terminal(Finished(answer)) else {
      fail("expected finished terminal")
    }
    assert_eq(answer, "ok")
  }
}

///|
/// Exercise input on either side of the model's plain-text reply.
async fn check_steer_on_final_reply(
  text : String,
  submission_id? : String,
  expected~ : Array[String],
  question_inputs? : Set[String],
) -> Unit {
  @async.with_task_group() <| group => {
    let runtime = @agent_runtime.AgentRuntime()
    let input : @agent_runtime.SteerInput = Prompt(
      Content([Text(text)]),
      submission_id~,
    )
    let bodies = []
    guard goal_check_test_server(
        group,
        bodies,
        [final_answer_payload("draft answer"), final_answer_payload("done")],
        on_request=() => {
          if bodies.length() == 1 && question_inputs is None {
            runtime.queue_steer(input)
          }
        },
      )
      is Some(url) else {
      return
    }
    let result = @agent.run_turn_in_scope(
      runtime~,
      scope=AgentTaskScope(group),
      client=Client(
        api_key="test-key",
        model=Deepseek(V4Flash),
        api_url=url,
        thinking=Max,
      ),
      session=Session(SessionId("steer"), system_prompt="system"),
      content=Content([Text("do the task")]),
      question_inputs?,
      append_item=(session, item) => {
        if question_inputs is Some(_) &&
          item is Assistant(draft) &&
          draft.content() == "draft answer" {
          group.spawn_bg(() => {
            @async.pause()
            runtime.queue_steer(input)
          })
        }
        session.append(item)
      },
      max_steps=3,
    )
    assert_eq(bodies.length(), 2)
    for fragment in expected {
      assert_true(bodies[1].contains(fragment), msg=fragment)
    }
    assert_true(bodies[1].contains("draft answer"))
    let events = result.events()
    assert_eq(events.length(), 5)
    assert_true(events[0].item() is User(_))
    assert_true(
      events[1].item() is Assistant(draft) && draft.content() == "draft answer",
    )
    guard events[2].item() is User(steer) else { fail("expected steer") }
    assert_eq(steer.content().text(), text)
    assert_eq(steer.submission_id(), submission_id)
    assert_true(
      events[3].item() is Assistant(answer) && answer.content() == "done",
    )
    assert_true(events[4].item() is Terminal(Finished("done")))
  }
}

///|
async test "a steer racing the final call keeps the turn alive" {
  check_steer_on_final_reply("actually, make it rhyme", expected=[
    "actually, make it rhyme",
  ])
}

///|
async test "inject racing the final call keeps the turn alive" {
  let context =
    #|<user_shell_command>
    #|<command>
    #|ls
    #|</command>
    #|<result>
    #|exit=0
    #|_build
    #|</result>
    #|</user_shell_command>
  check_steer_on_final_reply(context, submission_id="command-context", expected=[
    "<user_shell_command>", "<command>", "exit=0", "_build",
  ])
}

///|
async test "plain text waits for a question reply and then finishes normally" {
  @async.with_timeout(5000, () => {
    check_steer_on_final_reply(
      "release",
      submission_id="q-result",
      expected=["release"],
      question_inputs=Set(["q-result"]),
    )
  })
}

///|
async test "blank steering input is dropped at the boundary" {
  @async.with_task_group() <| group => {
    guard steer_test_server(group) is Some(url) else { return }
    let runtime = @agent_runtime.AgentRuntime()
    let scope = @agent_runtime.AgentTaskScope(group)
    runtime.queue_steer(Prompt(Content([Text("   ")]), submission_id=None))
    runtime.queue_steer(
      Prompt(Content([Text("also rename the file")]), submission_id=None),
    )
    let session = @agent_session.Session(
      SessionId("steer-blank"),
      system_prompt="system",
    )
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
      content=Content([Text("do the task")]),
      append_item=(session, item) => session.append(item),
      max_steps=2,
    )
    // The blank steer left no trace; only the real one was applied.
    assert_eq(result.events().length(), 4)
  }
}

///|
/// Every line the in-process protocol sink is holding, popped and parsed as
/// JSON. The engine writes only valid JSON, so an unparsable line fails the
/// test. (`poll_line` is the sink's in-process read side, live only between
/// `open` and `close`; the CLI drains to stdout instead, so a process uses
/// only one.)
fn drain_emitted() -> Array[Json] raise {
  let entries = []
  while @emit.poll_line() is Some(line) {
    entries.push(@json.parse(line))
  }
  entries
}

///|
fn log_event(entry : Json) -> String {
  match entry {
    { "event": String(event), .. } => event
    _ => ""
  }
}

///|
async fn reasoning_log_test_server(
  group : @async.TaskGroup,
) -> (String, Ref[Int32])? {
  let hits : Ref[Int32] = { val: 0, }
  let url = serve_chat_completions(
    group,
    "local TCP bind unavailable; skipping reasoning log test",
    max_connections=2,
    (_request, _body, conn) => {
      hits.val += 1
      conn.send_response(200, "OK", extra_headers={
        "Content-Type": "text/event-stream",
      })
      if hits.val == 1 {
        // The first attempt dies after visible output; the agent's retry
        // boundary must keep that fragment transient.
        conn.text.write(
          "data: {\"choices\":[{\"delta\":{\"content\":\"discarded\"}}],\"usage\":{\"prompt_tokens\":173,\"completion_tokens\":9,\"total_tokens\":182}}\n\n",
        )
        return
      }
      conn.text.write(
        "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"stream-retry:\"}}]}\n\n",
      )
      conn.text.write(
        "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"reasoning-proof\"}}]}\n\n",
      )
      conn.text.write(
        "data: {\"choices\":[{\"delta\":{\"content\":\"done\"}}],\"usage\":{\"prompt_tokens\":3,\"completion_tokens\":5,\"total_tokens\":8,\"prompt_cache_hit_tokens\":1,\"prompt_cache_miss_tokens\":2}}\n\n",
      )
      conn.text.write("data: [DONE]\n\n")
    },
  )
  url.map(url => (url, hits))
}

///|
async test "streaming reasoning deltas survive a stream retry and stay transient" {
  @async.with_task_group() <| group => {
    guard reasoning_log_test_server(group) is Some((url, hits)) else { return }
    // The sink is process-global and drops events until opened: open it for
    // this turn and close it after, so the other tests in this binary never
    // accumulate lines. Drop whatever an earlier open left, so the capture
    // below is exactly this turn's events.
    @emit.open()
    defer @emit.close()
    ignore(drain_emitted())
    let session = @agent_session.Session(
      SessionId("reasoning-log-test"),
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
      task="do the task",
      append_item=(session, item) => session.append(item),
      max_steps=1,
    )
    let events = result.events()
    assert_eq(events.length(), 3)
    assert_true(events[0].item() is User(_))
    guard events[1].item() is Assistant(message) else {
      fail("expected a durable reasoning-bearing assistant response")
    }
    assert_eq(message.content(), "done")
    assert_eq(message.reasoning_content(), Some("stream-retry:reasoning-proof"))
    assert_eq(message.usage().map(u => u.total_tokens), Some(8))
    assert_true(
      events[1].failed_attempts() is [Some({ total_tokens: 182, .. })],
    )
    guard events[2].item() is Terminal(Finished("done")) else {
      fail("expected a completed one-step turn")
    }
    // The events this turn reported, read back off the protocol sink.
    let entries = drain_emitted()
    let event_names = entries.map(log_event)
    assert_eq(
      entries
      .filter(entry => {
        entry
        is {
          "event": String("usage"),
          "usage": {
            "prompt_tokens": Number(173, ..),
            "total_tokens": Number(182, ..),
            ..
          },
          ..
        }
      })
      .length(),
      1,
    )
    // The first connection cannot finish, so two hits prove the agent opted
    // into the retry. Its "discarded" delta went out live, yet the three
    // durable events above show it never became a session item. The sink is
    // shared with concurrently running tests, so assertions below pick this
    // turn's events out by their unique content.
    assert_eq(hits.val, 2)
    assert_true(
      entries.any(entry => {
        entry
        is {
          "event": String("stream_retry"),
          "attempt": Number(2, ..),
          "max_attempts": Number(8, ..),
          ..
        }
      }),
    )
    assert_true(
      entries.any(entry => {
        entry
        is {
          "event": String("assistant_delta"),
          "content": String("discarded"),
          ..
        }
      }),
    )
    assert_true(event_names.contains("reasoning_message"))
    assert_true(event_names.contains("assistant_delta"))
    assert_true(event_names.contains("assistant_message"))
    let reasoning_deltas : Array[String] = []
    for entry in entries {
      if entry
        is {
          "event": String("reasoning_delta"),
          "content": String(content),
          ..
        } &&
        (content == "stream-retry:" || content == "reasoning-proof") {
        reasoning_deltas.push(content)
      }
    }
    assert_eq(reasoning_deltas.join(""), "stream-retry:reasoning-proof")
  }
}

///|
async fn notice_test_server(
  group : @async.TaskGroup,
  runtime : @agent_runtime.AgentRuntime,
  notice : String,
  finish_first~ : Bool = false,
) -> String? {
  let mut requests = 0
  serve_chat_completions(
    group,
    "local TCP bind unavailable; skipping notice test",
    max_connections=2,
    (_request, request_body, conn) => {
      requests += 1
      conn.send_response(200, "OK", extra_headers={
        "Content-Type": "text/event-stream",
      })
      if requests == 1 {
        // A background job finishes mid-turn and pushes a notice.
        runtime.queue_steer(Notice(notice))
        if finish_first {
          conn.text.write(
            "data: \{sse_tool_call("call_finish", "finish_test", 100_000)}\n\n",
          )
        } else {
          conn.text.write(
            "data: {\"choices\":[{\"delta\":{\"content\":\"draft\"}}]}\n\n",
          )
        }
      } else {
        // The notice was delivered to the model as user-role content.
        assert_true(request_body.contains(notice))
        conn.text.write(
          "data: {\"choices\":[{\"delta\":{\"content\":\"done\"}}]}\n\n",
        )
      }
      conn.text.write("data: [DONE]\n\n")
    },
  )
}

///|
async test "a background notice steer is applied as a runtime notice" {
  @async.with_task_group() <| group => {
    let runtime = @agent_runtime.AgentRuntime()
    let notice = "background job bg-1 finished (exit=0): `ls`"
    guard notice_test_server(group, runtime, notice) is Some(url) else {
      return
    }
    let scope = @agent_runtime.AgentTaskScope(group)
    let session = @agent_session.Session(
      SessionId("notice"),
      system_prompt="system",
    )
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
      content=Content([Text("do a task")]),
      append_item=(session, item) => session.append(item),
      max_steps=10,
    )
    // The notice persists as a RuntimeNotice (not a user message), so on resume
    // it renders as a system notice rather than user input.
    let notices = [
      for event in result.events() if event.item() is Runtime(n) &&
      n.content() == notice => n.content()
    ]
    assert_eq(notices.length(), 1)
    let finals = [
      for event in result.events() if event.item() is Assistant(message) &&
      message.content() == "done" => message
    ]
    // Runtime notices have no durable User boundary, so the response they
    // trigger is kept explicitly instead of existing only as a terminal.
    assert_eq(finals.length(), 1)
    assert_false(finals[0].is_replay())
  }
}

///|
async test "a runtime notice after a completion preserves the follow-up step" {
  @async.with_task_group() <| group => {
    let runtime = @agent_runtime.AgentRuntime()
    let notice = "background job bg-2 finished (exit=0): `moon test`"
    guard notice_test_server(group, runtime, notice, finish_first=true)
      is Some(url) else {
      return
    }
    let tools = @agent_tool.Tools([
      AgentToolDefinition(
        name="finish_test",
        description="Finish stand-in.",
        schema=JsonSchema({ "type": "object" }),
        execute=Sync(_args => @agent_tool.ToolAction::finish("first answer")),
      ),
    ])
    let result = @agent.run_turn_in_scope(
      runtime~,
      scope=AgentTaskScope(group),
      client=Client(
        api_key="test-key",
        model=Deepseek(V4Flash),
        api_url=url,
        thinking=Max,
      ),
      session=Session(
        SessionId("notice-after-completion"),
        system_prompt="system",
      ),
      content=Content([Text("do a task")]),
      append_item=(session, item) => session.append(item),
      max_steps=3,
      tools~,
    )
    let events = result.events()
    let completions = events
      .iter()
      .filter(event => {
        event.item() is Tool(tool) && tool.tool_name() == "finish_test"
      })
      .count()
    assert_eq(completions, 1)
    guard events[events.length() - 2].item() is Assistant(message) else {
      fail("expected explicit follow-up step before its terminal")
    }
    assert_eq(message.content(), "done")
    assert_false(message.is_replay())
    assert_true(
      events.peek() is Some(last) && last.item() is Terminal(Finished("done")),
    )
  }
}
