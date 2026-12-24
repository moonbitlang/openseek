///|
test "ask_user definition exposes the protocol contract and safe flags" {
  let definition = @ask_user.definition(ask=_ => "question-1")
  assert_eq(definition.name, "ask_user")
  assert_eq(definition.description, @protocol.AskUserDescription)
  let JsonSchema(schema) = definition.schema
  assert_eq(schema, @protocol.ask_user_schema())
  assert_false(definition.is_control())
  assert_false(definition.is_concurrent_safe())
  assert_false(definition.is_program_callable())
  assert_false(definition.can_request_approval())
}

///|
async test "ask_user decodes payload, invokes callback, and returns receipt and brief" {
  let received : Array[@protocol.AskUserPayload] = []
  let tools = @agent_tool.Tools([
    @ask_user.definition(ask=payload => {
      received.push(payload)
      "question-abc"
    }),
  ])
  let call = @agent_tool.AgentToolCall::from_arguments("ask_user", {
    "questions": [
      {
        "id": "branch",
        "title": "Which branch?",
        "options": ["main", "release"],
      },
    ],
  })
  guard @agent_tool.execute_tool_call(call, tools) is Respond(output) else {
    fail("expected Respond")
  }
  assert_false(output.is_error)
  assert_eq(received.length(), 1)
  assert_eq(received[0].questions, [
    {
      id: "branch",
      title: "Which branch?",
      options: Some(["main", "release"]),
    },
  ])
  let expected = @protocol.question_receipt("question-abc")
  assert_eq(output.content, expected.stringify())
  assert_eq(output.data, Some(expected))
  assert_eq(output.brief, Some("ask_user Which branch?"))
}

///|
async test "ask_user summarizes multiple questions in brief" {
  let tools = @agent_tool.Tools([@ask_user.definition(ask=_ => "question-2")])
  let call = @agent_tool.AgentToolCall::from_arguments("ask_user", {
    "questions": [
      { "id": "q1", "title": "First question?" },
      { "id": "q2", "title": "Second question?" },
    ],
  })
  guard @agent_tool.execute_tool_call(call, tools) is Respond(output) else {
    fail("expected Respond")
  }
  assert_false(output.is_error)
  assert_eq(output.brief, Some("ask_user 2 questions · First question?"))
}

///|
async test "ask_user rejects malformed payloads without invoking callback" {
  let calls = Ref(0)
  let tools = @agent_tool.Tools([
    @ask_user.definition(ask=_ => {
      calls.val += 1
      "question-never"
    }),
  ])
  let invalid : Array[Json] = [
    {},
    { "questions": [] },
    { "questions": [{ "id": " ", "title": "Which?" }] },
    { "questions": [{ "id": "q", "title": " " }] },
    {
      "questions": [
        { "id": "dup", "title": "One?" },
        { "id": "dup", "title": "Two?" },
      ],
    },
    { "questions": [{ "id": "q", "title": "Which?", "options": ["ok", " "] }] },
  ]
  for arguments in invalid {
    let call = @agent_tool.AgentToolCall::from_arguments("ask_user", arguments)
    guard @agent_tool.execute_tool_call(call, tools) is Respond(output) else {
      fail("expected Respond")
    }
    assert_true(output.is_error, msg=arguments.stringify())
    assert_true(
      output.content.contains("invalid ask_user arguments"),
      msg=output.content,
    )
  }
  assert_eq(calls.val, 0)
}

///|
async test "ask_user surfaces callback failures as recoverable tool errors" {
  let tools = @agent_tool.Tools([
    @ask_user.definition(ask=_ => fail("question requires an active turn")),
  ])
  let call = @agent_tool.AgentToolCall::from_arguments("ask_user", {
    "questions": [{ "id": "q", "title": "Which?" }],
  })
  guard @agent_tool.execute_tool_call(call, tools) is Respond(output) else {
    fail("expected Respond")
  }
  assert_true(output.is_error)
  assert_true(output.content.contains("question requires an active turn"))
}
