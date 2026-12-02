///|
fn sample_tool_call() -> @deepseek.ToolCall {
  ToolCall(id="call_1", name="read", arguments="{\"path\":\"README.md\"}")
}

///|
test "session append assigns monotonic sequence numbers immutably" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
  let next = session.append(User(UserMessage(Content([Text("hello")]))))
  assert_eq(session.events().length(), 0)
  assert_eq(next.events().length(), 1)
  assert_eq(next.events()[0].sequence(), 1)
  let after = next.append(Terminal(Finished("done")))
  assert_eq(after.events()[1].sequence(), 2)
  assert_eq(after.last_sequence(), 2)
}

///|
test "session append_event returns the durable event" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
  let (next, event) = session.append_event(
    User(UserMessage(Content([Text("hello")]))),
  )
  assert_eq(session.events().length(), 0)
  assert_eq(next.events().length(), 1)
  assert_eq(event.sequence(), 1)
  assert_true(event.item() is User(_))
  assert_eq(next.events()[0].sequence(), event.sequence())
}

///|
test "event timestamps round trip through JSON" {
  // Key order is pinned because the store's event_log_length/hash markers
  // cover the exact serialized text.
  let stamped = @agent_session.Session(SessionId("s1"), system_prompt="p").append(
    User(UserMessage(Content([Text("hello")]))),
    unix_ms=1781144351123L,
  )
  let line = ToJson::to_json(stamped.events()[0]).stringify()
  assert_eq(
    line,
    (
      #|{"sequence":1,"ts":1781144351123,"item":{"kind":"user","payload":{"content":"hello"}}}
    ),
  )
  let decoded : @agent_session.SessionEvent = @json.from_json(@json.parse(line))
  assert_eq(decoded.unix_ms(), 1781144351123L)

  // Without a clock (purely in-memory appends), the stamp is the 0 sentinel.
  let unstamped = @agent_session.Session(SessionId("s2"), system_prompt="p").append(
    User(UserMessage(Content([Text("hi")]))),
  )
  assert_eq(unstamped.events()[0].unix_ms(), 0L)
}

///|
test "assistant checkpoint replay provenance is durable and sparse" {
  let ordinary = @agent_session.AssistantMessage("answer")
  assert_false(ordinary.is_replay())
  assert_false(ToJson::to_json(ordinary).stringify().contains("is_replay"))
  let replay = @agent_session.AssistantMessage(
    "answer",
    reasoning_content="thought",
    is_replay=true,
  )
  assert_true(replay.is_replay())
  let decoded : @agent_session.AssistantMessage = @json.from_json(
    ToJson::to_json(replay),
  )
  assert_true(decoded.is_replay())
  assert_eq(decoded.reasoning_content(), Some("thought"))
}

///|
test "assistant usage is durable, sparse, and optional in older logs" {
  // A message from a log written before usage was recorded still decodes.
  let older : @agent_session.AssistantMessage = @json.from_json(
    @json.parse("{\"content\":\"answer\",\"tool_calls\":[]}"),
  )
  assert_eq(older.usage(), None)
  assert_false(ToJson::to_json(older).stringify().contains("usage"))
  let line = "{\"content\":\"answer\",\"tool_calls\":[],\"usage\":{\"prompt_tokens\":100,\"completion_tokens\":10,\"total_tokens\":110,\"prompt_cache_hit_tokens\":60,\"prompt_cache_miss_tokens\":40}}"
  let recorded : @agent_session.AssistantMessage = @json.from_json(
    @json.parse(line),
  )
  assert_eq(
    recorded.usage(),
    Some({
      prompt_tokens: 100,
      completion_tokens: 10,
      total_tokens: 110,
      prompt_cache_hit_tokens: 60,
      prompt_cache_miss_tokens: 40,
    }),
  )
  let round_trip : @agent_session.AssistantMessage = @json.from_json(
    ToJson::to_json(recorded),
  )
  assert_eq(round_trip, recorded)
}

///|
test "ToolResult brief round-trips when present" {
  let with_brief = @agent_session.ToolResult(
    tool_call_id="call_2",
    tool_name="shell",
    content=[Text("exit=0\na\nb")],
    brief="ran ls → 2 files",
  )
  let decoded : @agent_session.ToolResult = @json.from_json(
    ToJson::to_json(with_brief),
  )
  guard decoded.brief() is Some(text) else { fail("brief should round-trip") }
  assert_eq(text, "ran ls → 2 files")
}

///|
test "session projects to DeepSeek chat messages" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("inspect")]))))
    .append(
      Assistant(
        AssistantMessage(
          "",
          tool_calls=[sample_tool_call()],
          reasoning_content="need file",
        ),
      ),
    )
    .append(
      Tool(
        ToolResult(tool_call_id="call_1", tool_name="read", content=[
          Text("README"),
        ]),
      ),
    )
    .append(Terminal(Finished("done")))
  // The projection is the documented contract: a leading System message, the
  // user/assistant/tool turns, and a trailing Assistant message carrying the
  // finish text. The snapshot pins every field of every message.
  debug_inspect(
    session.chat_messages(),
    content=(
      #|[
      #|  {
      #|    role: System,
      #|    content: Content([Text("system")]),
      #|    tool_calls: [],
      #|    reasoning_content: None,
      #|  },
      #|  {
      #|    role: User,
      #|    content: Content([Text("inspect")]),
      #|    tool_calls: [],
      #|    reasoning_content: None,
      #|  },
      #|  {
      #|    role: Assistant,
      #|    content: Content([Text("")]),
      #|    tool_calls: [{ id: "call_1", name: "read", arguments: "{\"path\":\"README.md\"}" }],
      #|    reasoning_content: Some("need file"),
      #|  },
      #|  {
      #|    role: Tool("call_1"),
      #|    content: Content([Text("README")]),
      #|    tool_calls: [],
      #|    reasoning_content: None,
      #|  },
      #|  {
      #|    role: Assistant,
      #|    content: Content([Text("done")]),
      #|    tool_calls: [],
      #|    reasoning_content: None,
      #|  },
      #|]
    ),
  )
}

///|
test "session JSON round trips typed events" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("hello")]))))
    .append(
      Runtime(RuntimeNotice("\{@agent_session.PlanReminderPrefix}\nrun tests")),
    )
    .append(
      Summary(
        SessionSummary(
          content="we inspected files",
          from_sequence=1,
          to_sequence=2,
        ),
      ),
    )
    .append(Terminal(Finished("done")))
  let encoded = Json(session)
  let decoded : @agent_session.Session = @json.from_json(encoded)
  assert_eq(decoded.id().value(), "s1")
  assert_eq(decoded.system_prompt(), "system")
  assert_eq(decoded.events().length(), 4)
  assert_eq(decoded.events()[3].sequence(), 4)
  guard decoded.events()[2].item() is Summary(summary) else {
    fail("expected summary")
  }
  assert_eq(summary.from_sequence(), 1)
  assert_eq(summary.to_sequence(), 2)
  assert_eq(summary.content(), "we inspected files")
}

///|
test "projection closes unresolved historical tool calls" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(Assistant(AssistantMessage("", tool_calls=[sample_tool_call()])))
    .append(User(UserMessage(Content([Text("continue")]))))
  let messages = session.chat_messages()
  assert_eq(messages.length(), 4)
  assert_true(messages[1].role is Assistant)
  assert_eq(messages[1].tool_calls.length(), 1)
  assert_true(messages[2].role is Tool("call_1"))
  assert_true(messages[2].content.contains("previous agent process exited"))
  assert_true(messages[3].role is User)
  assert_eq(messages[3].content.text(), "continue")
}

///|
test "projection skips context-yield terminals" {
  // The full ceiling-yield shape: work, preserved steer, checkpoint
  // summary, synthetic yield terminal. The resumed model context must be
  // [system, summary, steer] — the yield status is run metadata, not an
  // assistant answer, and must never read as the reply to the steer.
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("build everything")]))))
    .append(User(UserMessage(Content([Text("preserved steer")]))))
    .append(
      Summary(
        SessionSummary(content="checkpoint", from_sequence=1, to_sequence=1),
      ),
    )
    .append(
      Terminal(
        ContextYield(
          "\{@agent_session.ContextYieldAnswerPrefix} continue in a new turn",
        ),
      ),
    )
  let messages = session.chat_messages()
  assert_eq(messages.length(), 3)
  assert_true(messages[1].content.contains("checkpoint"))
  assert_true(messages[2].role is User)
  assert_eq(messages[2].content.text(), "preserved steer")
}

///|
test "projection does not repeat a reasoning-bearing final answer" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("question")]))))
    .append(
      Assistant(
        AssistantMessage("answer", reasoning_content="consider the options"),
      ),
    )
    .append(Terminal(Finished("answer")))
  let messages = session.chat_messages()
  assert_eq(messages.length(), 3)
  assert_true(messages[1].role is User)
  assert_true(messages[2].role is Assistant)
  assert_eq(messages[2].content.text(), "answer")
  assert_eq(messages[2].reasoning_content, Some("consider the options"))
}

///|
test "projection does not repeat a plain final preserved as an assistant" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("question")]))))
    .append(Assistant(AssistantMessage("answer")))
    .append(Terminal(Finished("answer")))
  let messages = session.chat_messages()
  assert_eq(messages.length(), 3)
  assert_true(messages[1].role is User)
  assert_true(messages[2].role is Assistant)
  assert_eq(messages[2].content.text(), "answer")
}

///|
test "projection skips compacted assistant tool results" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("inspect")]))))
    .append(Assistant(AssistantMessage("", tool_calls=[sample_tool_call()])))
    .append(
      Tool(
        ToolResult(tool_call_id="call_1", tool_name="read", content=[
          Text("README"),
        ]),
      ),
    )
    .append(
      Summary(
        SessionSummary(
          content="assistant inspected README",
          from_sequence=2,
          to_sequence=2,
        ),
      ),
    )
  let messages = session.chat_messages()
  assert_eq(messages.length(), 3)
  assert_true(messages[1].role is User)
  assert_eq(messages[1].content.text(), "inspect")
  assert_true(messages[2].role is User)
  assert_true(messages[2].content.contains("assistant inspected README"))
}

///|
test "summary events compact covered model context" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("old user")]))))
    .append(Assistant(AssistantMessage("old assistant")))
    .append(User(UserMessage(Content([Text("recent user")]))))
    .append(
      Summary(
        SessionSummary(
          content="old user and assistant discussed README",
          from_sequence=1,
          to_sequence=2,
        ),
      ),
    )
  assert_eq(session.events().length(), 4)
  let messages = session.chat_messages()
  assert_eq(messages.length(), 3)
  assert_true(messages[1].role is User)
  assert_true(messages[1].content.contains("[conversation summary]"))
  assert_false(messages[1].content.contains("old user\n"))
  assert_true(messages[1].content.contains("old user and assistant"))
  assert_true(messages[2].role is User)
  assert_eq(messages[2].content.text(), "recent user")
}

///|
test "summary appended mid-turn projects before the uncovered tail" {
  // The stage-one auto-compaction shape: the summary event lands after the
  // active turn's task but covers only the prior turn, so projection must
  // put its text where the prior turn stood, ahead of the task.
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("prior task")]))))
    .append(Terminal(Finished("prior answer")))
    .append(User(UserMessage(Content([Text("active task")]))))
    .append(
      Summary(
        SessionSummary(
          content="prior turn recap",
          from_sequence=1,
          to_sequence=2,
        ),
      ),
    )
    .append(Assistant(AssistantMessage("working on it")))
  let messages = session.chat_messages()
  assert_eq(messages.length(), 4)
  assert_true(messages[1].role is User)
  assert_true(messages[1].content.contains("prior turn recap"))
  assert_true(messages[2].role is User)
  assert_eq(messages[2].content.text(), "active task")
  assert_true(messages[3].role is Assistant)
  assert_eq(messages[3].content.text(), "working on it")
}

///|
test "later summary supersedes earlier summary in model context" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("first")]))))
    .append(
      Summary(
        SessionSummary(content="first summary", from_sequence=1, to_sequence=1),
      ),
    )
    .append(
      Summary(
        SessionSummary(
          content="superseding summary",
          from_sequence=1,
          to_sequence=2,
        ),
      ),
    )
  let messages = session.chat_messages()
  assert_eq(messages.length(), 2)
  assert_true(messages[1].content.contains("superseding summary"))
  assert_false(messages[1].content.contains("first summary"))
}

///|
test "compact validates and appends summary event" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("first")]))))
    .append(Assistant(AssistantMessage("second")))
  let compacted = session.compact(
    content="first two events",
    from_sequence=1,
    to_sequence=2,
  )
  assert_eq(compacted.events().length(), 3)
  guard compacted.events()[2].item() is Summary(summary) else {
    fail("expected summary")
  }
  assert_eq(summary.content(), "first two events")
  assert_eq(summary.from_sequence(), 1)
  assert_eq(summary.to_sequence(), 2)
  try session.compact(content="", from_sequence=1, to_sequence=2) catch {
    error => assert_true("\{error}".contains("content must not be empty"))
  } noraise {
    _ => fail("empty summary accepted")
  }
}

///|
test "summary_item validates without appending" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("first")]))))
    .append(Assistant(AssistantMessage("second")))
  let item = session.summary_item(
    content="first two events",
    from_sequence=1,
    to_sequence=2,
  )
  assert_true(item is Summary(_))
  assert_eq(session.events().length(), 2)
  try session.summary_item(content="x", from_sequence=1, to_sequence=3) catch {
    error => assert_true("\{error}".contains("exceeds last sequence"))
  } noraise {
    _ => fail("out-of-range summary accepted")
  }
}

///|
test "generated session ids stamp the launcher prefix and UTC wall clock" {
  assert_eq(
    @agent_session.SessionId::generated(prefix="cli", now_ms=0).value(),
    "cli-19700101-000000-000",
  )
  // 2026-06-11T08:15:00.042Z, cross-checked against python datetime
  assert_eq(
    @agent_session.SessionId::generated(prefix="tui", now_ms=1781165700042).value(),
    "tui-20260611-081500-042",
  )
  // A salt keeps two same-millisecond launches apart.
  assert_eq(
    @agent_session.SessionId::generated(
      prefix="cli",
      now_ms=1781165700042,
      salt="1a2b3c4d",
    ).value(),
    "cli-20260611-081500-042-1a2b3c4d",
  )
}

///|
test "a compacted-over set marker re-arms the turn-start reminder" {
  // A fresh set normally rides the next request verbatim, so no reminder —
  // but a summary covering the marker removes that verbatim text from the
  // projection, and the cadence must re-surface the goal instead of
  // trusting the lossy summary.
  let session = @agent_session.Session(SessionId("s1"), system_prompt="sys")
    .append(User(UserMessage(Content([Text("task")]))))
    .append(
      Runtime(RuntimeNotice("\{@agent_session.GoalPrefix}\nbig objective")),
    )
    .append(
      Summary(SessionSummary(content="folded", from_sequence=1, to_sequence=2)),
    )
  guard session.current_goal() is Some(goal) else { fail("goal must stand") }
  assert_true(goal.answered_since_set())
}

///|
test "a summary of later events leaves a fresh set marker verbatim" {
  // The marker stays in the projection (the summary's range starts after
  // it), so the fresh-set suppression still applies: no extra reminder.
  let session = @agent_session.Session(SessionId("s2"), system_prompt="sys")
    .append(User(UserMessage(Content([Text("task one")]))))
    .append(User(UserMessage(Content([Text("task two")]))))
    .append(
      Runtime(RuntimeNotice("\{@agent_session.GoalPrefix}\nbig objective")),
    )
    .append(
      Summary(SessionSummary(content="folded", from_sequence=1, to_sequence=2)),
    )
  guard session.current_goal() is Some(goal) else { fail("goal must stand") }
  assert_false(goal.answered_since_set())
}

///|
test "a blocked marker pauses the standing goal without clearing it" {
  let session = @agent_session.Session(SessionId("s3"), system_prompt="sys")
    .append(
      Runtime(RuntimeNotice("\{@agent_session.GoalPrefix}\nbig objective")),
    )
    .append(Terminal(Finished("earlier")))
    .append(
      Runtime(RuntimeNotice("\{@agent_session.GoalBlockedPrefix}\nneeds a key")),
    )
  guard session.current_goal() is Some(goal) else { fail("goal must stand") }
  assert_true(goal.blocked())
  // A NEWER set resets the pause.
  let session = session.append(
    Runtime(RuntimeNotice("\{@agent_session.GoalPrefix}\nnew objective")),
  )
  guard session.current_goal() is Some(goal) else { fail("goal must stand") }
  assert_false(goal.blocked())
}

///|
test "durable content replays mixed content without provider IDs" {
  let parts : Array[@protocol.ContentPart] = [
    Text("before"),
    Image(
      @agent_session.Image::from_base64(
        media_type="image/png",
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==",
      ),
    ),
    Text("after"),
  ]
  let user = @agent_session.UserMessage(Content(parts))
  let expected = @agent_session.to_deepseek_parts(user.content())
  let session = @agent_session.Session(
    SessionId("mixed"),
    system_prompt="system",
  ).append(User(user))
  let decoded : @agent_session.SessionEvent = @json.from_json(
    Json(session.events()[0]),
  )
  let resumed = @agent_session.Session(
    SessionId("resumed"),
    system_prompt="system",
  ).append(decoded.item())
  let messages = resumed.chat_messages()
  assert_eq(messages[1].content.0, expected)
}

///|
/// Two finished turns, a goal marker and a summary recorded between turns,
/// and a third turn still in flight: the turns end at sequences 3 and 6, and
/// the unfinished one opens at 8.
fn fork_sample() -> @agent_session.Session raise {
  @agent_session.Session(SessionId("origin"), system_prompt="system")
  .append(User(UserMessage(Content([Text("first")]))))
  .append(Runtime(RuntimeNotice("mid-turn reminder")))
  .append(Terminal(Finished("one")))
  .append(Runtime(RuntimeNotice("[goal]\nship it")))
  .append(User(UserMessage(Content([Text("second")]))))
  .append(Terminal(Finished("two")))
  .compact(content="the first turn", from_sequence=1, to_sequence=3)
  .append(User(UserMessage(Content([Text("third")]))))
  .append(Runtime(RuntimeNotice("mid-turn reminder")))
}

///|
fn fork_sequences(session : @agent_session.Session) -> Array[Int32] {
  session.events().map(event => event.sequence()).to_array()
}

///|
fn fork_refused(session : @agent_session.Session, through? : Int32) -> Bool {
  try
    session.fork(SessionId("fork"), system_prompt="fork system", through?)
  catch {
    _ => true
  } noraise {
    _ => false
  }
}

///|
test "a fork carries everything short of the turn still in flight" {
  let origin = fork_sample()
  let fork = origin.fork(SessionId("fork"), system_prompt="fork system")
  assert_eq(fork.id().value(), "fork")
  // The prompt is the fork's own; the original keeps the one it was made with.
  assert_eq(fork.system_prompt(), "fork system")
  assert_eq(origin.system_prompt(), "system")
  // The summary recorded after the last finished turn belongs to the fork;
  // the prompt that opened the unfinished turn, and what followed, do not.
  assert_eq(fork_sequences(fork), [1, 2, 3, 4, 5, 6, 7])
  assert_eq(fork.last_sequence(), 7)
  assert_true(fork.events()[6].item() is Summary(_))
  // The original is untouched, and the fork grows on from its own tail.
  assert_eq(origin.last_sequence(), 9)
  let next = fork.append(User(UserMessage(Content([Text("another way")]))))
  assert_eq(next.last_sequence(), 8)
}

///|
test "a fork can stop at the end of any finished turn" {
  let origin = fork_sample()
  fn through(sequence : Int32) -> Array[Int32] raise {
    fork_sequences(
      origin.fork(
        SessionId("fork"),
        system_prompt="fork system",
        through=sequence,
      ),
    )
  }

  assert_eq(through(3), [1, 2, 3])
  assert_eq(through(6), [1, 2, 3, 4, 5, 6])
  // A sequence inside a turn, between turns, or past the log ends no turn.
  for sequence in [2, 4, 7, 42] {
    assert_true(fork_refused(origin, through=sequence))
  }
}

///|
test "a fork needs something that precedes the unfinished turn" {
  let empty = @agent_session.Session(
    SessionId("origin"),
    system_prompt="system",
  )
  assert_true(fork_refused(empty))
  let first_turn = empty.append(User(UserMessage(Content([Text("first")]))))
  assert_true(fork_refused(first_turn))
  // A goal set before the first prompt is already a state worth copying.
  let goal_only = empty.append(Runtime(RuntimeNotice("[goal]\nship it")))
  assert_eq(
    fork_sequences(
      goal_only.fork(SessionId("fork"), system_prompt="fork system"),
    ),
    [1],
  )
}

///|
test "prune metadata projects head, marker, and tail while keeping raw events" {
  let long_output = String::make(10_000, 'x')
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("inspect file")]))))
    .append(
      Assistant(
        AssistantMessage("", tool_calls=[
          ToolCall(id="c1", name="read", arguments="{\"path\":\"a.mbt\"}"),
        ]),
      ),
    )
    .append(
      Tool(
        ToolResult(tool_call_id="c1", tool_name="read", content=[
          Text(long_output),
        ]),
      ),
    )
  let entries = @agent_session.collect_prunable_entries(
    session,
    up_to_sequence=session.last_sequence(),
  )
  assert_eq(entries.length(), 1)
  let pruned = session.prune(entries)
  // Raw tool event remains intact.
  guard pruned.events()[2].item() is Tool(raw_tool) else {
    fail("expected Tool event")
  }
  assert_eq(raw_tool.content().text().char_length(), 10_000)
  // Projected chat message is bounded with re-read marker.
  let messages = pruned.chat_messages()
  let projected_tool = messages[3].content.text()
  assert_true(projected_tool.contains("[truncated "))
  assert_true(projected_tool.contains("read(a.mbt)"))
  assert_true(projected_tool.contains("re-read needed lines/pages"))
  assert_true(projected_tool.char_length() < 6_000)
  // JSON round-trip preserves Prune items.
  let decoded : @agent_session.Session = @json.from_json(@json.to_json(pruned))
  assert_eq(decoded.chat_messages()[3].content.text(), projected_tool)
}

///|
test "compaction_cutoff_sequence retains newest tail aligned on tool pairs" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("task")]))))
    .append(
      Assistant(
        AssistantMessage("", tool_calls=[
          ToolCall(id="c1", name="read", arguments="{}"),
        ]),
      ),
    )
    .append(
      Tool(
        ToolResult(tool_call_id="c1", tool_name="read", content=[
          Text(String::make(400, 'a')),
        ]),
      ),
    )
    .append(
      Assistant(
        AssistantMessage("", tool_calls=[
          ToolCall(id="c2", name="read", arguments="{}"),
        ]),
      ),
    )
    .append(
      Tool(
        ToolResult(tool_call_id="c2", tool_name="read", content=[
          Text(String::make(250, 'b')),
        ]),
      ),
    )
  // 250 'b' chars ~= 84 tokens; tail budget 60 on 300-token window keeps c2
  // (assistant seq 4 + tool seq 5), cutting off at sequence 3.
  let cutoff = @agent_session.compaction_cutoff_sequence(
    session,
    context_window=300,
    tail_share_percent=20,
  )
  assert_eq(cutoff, Some(3))
}

///|
test "chat_messages_with_prunes ignores summaries past up_to_sequence" {
  let session = @agent_session.Session(
      SessionId("up-to-seq-summary"),
      system_prompt="system",
    )
    .append(User(UserMessage(Content([Text("first task")]))))
    .append(Assistant(AssistantMessage("first reply")))
    .append(User(UserMessage(Content([Text("second task")]))))
    .compact(content="summary of 1..2", from_sequence=1, to_sequence=2)
  let prefix = session.chat_messages_with_prunes(Map([]), up_to_sequence=3)
  assert_eq(prefix.length(), 4)
  assert_eq(prefix[1].content.text(), "first task")
  assert_eq(prefix[2].content.text(), "first reply")
  assert_eq(prefix[3].content.text(), "second task")
}

///|
test "compaction_cutoff_sequence never splits before a surviving summary" {
  let session = @agent_session.Session(
      SessionId("cutoff-after-summary"),
      system_prompt="system",
    )
    .append(User(UserMessage(Content([Text("early task")]))))
    .append(Assistant(AssistantMessage("early reply")))
    .compact(content=String::make(300, 's'), from_sequence=1, to_sequence=2)
    .append(User(UserMessage(Content([Text("tiny tail")]))))
  let cutoff = @agent_session.compaction_cutoff_sequence(
    session,
    context_window=300,
    tail_share_percent=20,
  )
  assert_eq(cutoff, None)
}

///|
test "goal anchor preserves covered goal and plan without anchoring raw user prompts" {
  let plain = @agent_session.Session(
      SessionId("anchor-no-goal"),
      system_prompt="system",
    )
    .append(User(UserMessage(Content([Text("random opener")]))))
    .append(Assistant(AssistantMessage("reply")))
    .compact(content="summary", from_sequence=1, to_sequence=2)
  assert_false(plain.has_goal_anchor())
  let with_goal = @agent_session.Session(
      SessionId("anchor-with-goal"),
      system_prompt="system",
    )
    .append(User(UserMessage(Content([Text("random opener")]))))
    .append(Runtime(RuntimeNotice("[goal]\nship feature")))
    .append(
      Assistant(
        AssistantMessage("", tool_calls=[
          ToolCall(id="p1", name="plan", arguments="{\"steps\":[\"step 1\"]}"),
        ]),
      ),
    )
    .append(
      Tool(
        ToolResult(tool_call_id="p1", tool_name="plan", content=[Text("ok")]),
      ),
    )
    .compact(content="summary", from_sequence=1, to_sequence=4)
  assert_true(with_goal.has_goal_anchor())
  let messages = with_goal.chat_messages()
  assert_eq(messages.length(), 3)
  assert_true(messages[1].content.contains("[goal anchor]"))
  assert_true(
    messages[1].content.contains("Standing goal (active): ship feature"),
  )
  assert_true(messages[1].content.contains("Latest plan: [\"step 1\"]"))
  assert_false(messages[1].content.contains("random opener"))
}
