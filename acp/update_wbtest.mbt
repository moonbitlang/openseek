///|
/// Lines below are trimmed from real `agy acp` and `codex-acp` sessions.
test "message and thought chunks carry their text" {
  assert_eq(
    Update::parse({
      "sessionUpdate": "agent_message_chunk",
      "messageId": "step-7",
      "content": { "type": "text", "text": "DONE" },
    }),
    MessageChunk("DONE"),
  )
  assert_eq(
    Update::parse({
      "sessionUpdate": "agent_thought_chunk",
      "content": { "type": "text", "text": "hm" },
    }),
    ThoughtChunk("hm"),
  )
}

///|
test "an agy edit carries its diff" {
  let update = Update::parse({
    "sessionUpdate": "tool_call_update",
    "toolCallId": "call_1",
    "name": "edit_file",
    "status": "completed",
    "kind": "edit",
    "title": "File hello.txt",
    "rawInput": { "Path": "/w/hello.txt" },
    "rawOutput": {},
    "content": [
      {
        "type": "diff",
        "path": "/w/hello.txt",
        "newText": "gamma\n",
        "oldText": "beta\n",
      },
    ],
  })
  guard update is ToolCall(call) else { fail("expected a tool call") }
  assert_eq(call.name, Some("edit_file"))
  assert_eq(call.status, Some(Completed))
  assert_eq(
    call.content,
    Some([
      Diff(path="/w/hello.txt", old_text=Some("beta\n"), new_text="gamma\n"),
    ]),
  )
}

///|
test "codex command output is read from its terminal metadata" {
  let update = Update::parse({
    "sessionUpdate": "tool_call_update",
    "toolCallId": "exec-1",
    "status": "completed",
    "_meta": {
      "terminal_output_delta": {
        "data": "2 hello.txt\n",
        "terminal_id": "exec-1",
      },
      "terminal_exit": { "exit_code": 0 },
    },
  })
  guard update is ToolCall(call) else { fail("expected a tool call") }
  assert_eq(call.terminal_output, Some(("2 hello.txt\n", true)))
  assert_eq(call.content, None)
}

///|
test "an update this client does not know is ignored" {
  assert_eq(
    Update::parse({ "sessionUpdate": "usage_update", "used": 1, "size": 2 }),
    Ignored,
  )
  assert_eq(Update::parse(null), Ignored)
}

///|
fn ask_with(options : Json) -> PermissionAsk raise {
  guard PermissionAsk::parse({
      "sessionId": "s",
      "toolCall": { "toolCallId": "c", "title": "rm x" },
      "options": options,
    })
    is Some(ask) else {
    fail("expected a permission question")
  }
  ask
}

///|
test "a permission answer only ever picks a one-time option" {
  let ask = ask_with([
    { "optionId": "always", "name": "Always", "kind": "allow_always" },
    { "optionId": "once", "name": "Allow", "kind": "allow_once" },
    { "optionId": "no", "name": "Deny", "kind": "reject_once" },
  ])
  assert_true(
    ask.wire_answer(AllowOnce)
    is { "outcome": { "outcome": "selected", "optionId": "once", .. }, .. },
  )
  assert_true(
    ask.wire_answer(RejectOnce) is { "outcome": { "optionId": "no", .. }, .. },
  )
  // Only a standing grant on offer: allowing once must not become always.
  let standing = ask_with([
    { "optionId": "always", "name": "Always", "kind": "allow_always" },
  ])
  assert_true(
    standing.wire_answer(AllowOnce)
    is { "outcome": { "outcome": "cancelled", .. }, .. },
  )
}

///|
/// What Codex offers when it wants wider permissions: both "once" options
/// last for the whole turn.
test "several one-time options are not a question a yes can answer" {
  let ask = ask_with([
    { "optionId": "turn", "name": "For this turn", "kind": "allow_once" },
    { "optionId": "strict", "name": "Turn, strict", "kind": "allow_once" },
    { "optionId": "no", "name": "No", "kind": "reject_once" },
  ])
  assert_eq(ask.allow_once, None)
  assert_true(
    ask.wire_answer(AllowOnce)
    is { "outcome": { "outcome": "cancelled", .. }, .. },
  )
}
