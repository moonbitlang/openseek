///|
/// One effect as a short line, so a test reads as the sequence it checks.
fn Effect::line(self : Effect) -> String {
  match self {
    Append(Assistant(message)) => {
      let calls = message.tool_calls().map(call => call.id).join(",")
      "assistant[\{message.content()}|\{calls}]"
    }
    Append(Tool(result)) =>
      "tool[\{result.tool_call_id()}|\{result.content().text()}|\{result.is_error()}]"
    Append(Terminal(Finished(answer))) => "finished[\{answer}]"
    Append(Terminal(Interrupted(_))) => "interrupted"
    Append(Terminal(Failed(error))) => "failed[\{error}]"
    Append(_) => "other"
    Emit(_) => "-"
  }
}

///|
fn records(effects : Array[Effect]) -> Array[String] {
  effects.map(effect => effect.line()).filter(line => line != "-")
}

///|
fn report(
  id : String,
  status? : @acp.ToolStatus,
  kind? : String,
  content? : Array[@acp.ToolContent],
  terminal_output? : (String, Bool),
  raw_output? : Json,
) -> @acp.Update {
  ToolCall({
    id,
    name: None,
    title: None,
    kind,
    status,
    content,
    raw_input: None,
    raw_output,
    locations: [],
    terminal_output,
  })
}

///|
fn play(updates : Array[@acp.Update], ending : Ending) -> Array[String] {
  let turn = Turn()
  let out : Array[Effect] = []
  for update in updates {
    out.append(turn.update(update))
  }
  out.append(turn.finish(ending))
  records(out)
}

///|
test "overlapping calls are recorded one after the other" {
  // b starts and even finishes while a is still running.
  assert_eq(
    play(
      [
        MessageChunk("Looking."),
        report("a", status=InProgress),
        report("b", status=InProgress),
        report("b", status=Completed, content=[Text("B")]),
        report("a", status=Completed, content=[Text("A")]),
        MessageChunk("Done."),
      ],
      Finished,
    ),
    [
      "assistant[Looking.|a]", "tool[a|A|false]", "assistant[|b]", "tool[b|B|false]",
      "assistant[Done.|]", "finished[Done.]",
    ],
  )
}

///|
test "a running call is on record before its result arrives" {
  let turn = Turn()
  assert_eq(records(turn.update(report("a", status=InProgress))), [
    "assistant[|a]",
  ])
}

///|
test "text before a call is not the turn's answer" {
  assert_eq(
    play(
      [MessageChunk("I will check."), report("a", status=Completed)],
      Finished,
    ),
    ["assistant[I will check.|a]", "tool[a||false]", "finished[]"],
  )
}

///|
test "an edit waits for its diff, which cannot be added later" {
  let turn = Turn()
  assert_eq(records(turn.update(report("e", kind="edit", status=InProgress))), [])
  let diff : @acp.ToolContent = Diff(
    path="/w/f",
    old_text=Some("beta"),
    new_text="gamma",
  )
  let effects = turn.update(report("e", content=[diff]))
  guard effects is [Append(Assistant(message)), ..] &&
    message.tool_calls() is [call] else {
    fail("expected the edit to be recorded")
  }
  assert_eq(call.name, "edit")
  assert_true(
    @json.parse(call.arguments)
    is { "path": "/w/f", "old_string": "beta", "new_string": "gamma", .. },
  )
}

///|
test "command output wins over a bare exit code" {
  assert_eq(
    play(
      [
        report("x", status=InProgress),
        report("x", terminal_output=("2 ", true)),
        report("x", status=Completed, terminal_output=("lines", true), raw_output={
          "exit_code": 0,
        }),
      ],
      Finished,
    ),
    ["assistant[|x]", "tool[x|2 lines|false]", "finished[]"],
  )
}

///|
test "a cancelled turn leaves no call without a result" {
  let lines = play(
    [report("a", status=InProgress), report("b", status=InProgress)],
    Interrupted,
  )
  assert_eq(lines.length(), 5)
  assert_true(lines[1].has_prefix("tool[a|") && lines[1].has_suffix("|true]"))
  assert_true(lines[3].has_prefix("tool[b|") && lines[3].has_suffix("|true]"))
  assert_eq(lines[4], "interrupted")
}

///|
test "a refused grant says openseek refused it" {
  let turn = Turn()
  ignore(turn.update(report("a", status=InProgress)))
  turn.refuse("a", WiderGrant)
  assert_eq(records(turn.update(report("a", status=Failed))), [
    "tool[a|\{WiderGrant}|true]",
  ])
}

///|
test "the agent is not handed openseek's keys" {
  let env = agent_env({
    "PATH": "/bin",
    "OPENSEEK_CUSTOM_API_KEY": "secret",
    "DEEPSEEK": "secret",
    "OPENSEEK_DESKTOP_TOOLS_TOKEN": "secret",
  })
  assert_eq(env, { "PATH": "/bin" })
}

///|
/// A command left running in the background holds back the record of later
/// calls until the turn ends; what was said must keep its place among them.
test "the answer stays last when a call never finishes" {
  assert_eq(
    play(
      [
        report("server", status=InProgress),
        MessageChunk("Checking."),
        report("curl", status=Completed, content=[Text("ok")]),
        MessageChunk("It is up."),
      ],
      Finished,
    ),
    [
      "assistant[|server]", "tool[server|The turn ended before this call finished.|true]",
      "assistant[Checking.|curl]", "tool[curl|ok|false]", "assistant[It is up.|]",
      "finished[It is up.]",
    ],
  )
}

///|
test "a refusal is recorded even if the agent never closes the call" {
  let turn = Turn()
  ignore(turn.update(report("a", status=InProgress)))
  turn.refuse("a", WiderGrant)
  assert_eq(records(turn.finish(Interrupted)), [
    "tool[a|\{WiderGrant}|true]",
    "interrupted",
  ])
}

///|
test "a question without a diff shows the one reported with the call" {
  let turn = Turn()
  let diff : @acp.ToolContent = Diff(
    path="/w/f",
    old_text=Some("beta"),
    new_text="gamma",
  )
  ignore(
    turn.update(report("e", kind="edit", status=InProgress, content=[diff])),
  )
  guard report("e", kind="edit") is ToolCall(tool) else { fail("unreachable") }
  let option : @acp.PermissionOption = { id: "yes", name: "Yes", }
  let ask : @acp.PermissionAsk = {
    tool,
    allow_once: Some(option),
    reject_once: None,
  }
  guard permission_question(ask, option, call=turn.call("e")).body is Some(body) else {
    fail("expected the change to be shown")
  }
  assert_true(body.contains("beta") && body.contains("gamma"))
  assert_true(
    permission_question(ask, option, call=Call("e", text="", thought="")).body
    is Some(body) &&
    body.contains("did not say"),
  )
}

///|
test "a command's question shows everything that would widen it" {
  fn question(input : Json) -> String {
    guard report("x") is ToolCall(tool) else { return "" }
    let tool = { ..tool, raw_input: Some(input), }
    let option : @acp.PermissionOption = { id: "yes", name: "Yes", }
    let turn = Turn()
    ignore(turn.asked(tool))
    permission_question(
      { tool, allow_once: Some(option), reject_once: None, },
      option,
      call=turn.call("x"),
    ).body.unwrap_or("")
  }

  assert_eq(question({ "command": "ls", "cwd": "/w" }), "ls\n\nin /w")
  assert_true(
    question({
      "command": "ls",
      "cwd": "/w",
      "additionalPermissions": { "fileSystem": { "write": ["/etc"] } },
    }).contains("/etc"),
  )
}

///|
test "a call cut short keeps what it printed" {
  let lines = play(
    [
      report("x", status=InProgress),
      report("x", terminal_output=("1 test failed", true)),
    ],
    Interrupted,
  )
  assert_true(lines[1].contains("1 test failed"))
}

///|
/// Codex names an MCP tool's arguments with the call and asks by id alone.
test "a question without arguments shows the ones reported with the call" {
  let turn = Turn()
  guard report("m") is ToolCall(tool) else { fail("unreachable") }
  let arguments : Json = { "tool": "drop", "table": "users" }
  ignore(turn.update(ToolCall({ ..tool, raw_input: Some(arguments), })))
  ignore(turn.asked(tool))
  let option : @acp.PermissionOption = { id: "yes", name: "Yes", }
  let ask : @acp.PermissionAsk = {
    tool,
    allow_once: Some(option),
    reject_once: None,
  }
  assert_true(
    permission_question(ask, option, call=turn.call("m")).body is Some(body) &&
    body.contains("users"),
  )
}

///|
test "a question's text does not hide the command's output" {
  let turn = Turn()
  ignore(turn.update(report("x", status=InProgress)))
  guard report("x", content=[Text("Allow network access?")]) is ToolCall(tool) else {
    fail("unreachable")
  }
  ignore(turn.asked(tool))
  ignore(turn.update(report("x", terminal_output=("1 test failed", true))))
  let lines = records(turn.finish(Interrupted))
  assert_true(
    lines[0].contains("1 test failed") && !lines[0].contains("network"),
  )
}
