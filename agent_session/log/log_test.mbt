///|
fn sample_session() -> @agent_session.Session {
  let s0 = @agent_session.Session(
    SessionId("demo"),
    system_prompt="You are a helpful agent.",
  )
  let s1 = s0.append(User(UserMessage(Content([Text("list the files")]))))
  let s2 = s1.append(
    Assistant(
      AssistantMessage(
        "I'll run ls.",
        tool_calls=[
          ToolCall(id="call_1", name="shell", arguments="{\"cmd\":\"ls\"}"),
        ],
        reasoning_content="The user wants a directory listing.",
      ),
    ),
  )
  let s3 = s2.append(
    Tool(
      ToolResult(tool_call_id="call_1", tool_name="shell", content=[
        Text("README.md\nsrc"),
      ]),
    ),
  )
  let s4 = s3.append(Runtime(RuntimeNotice("plan reminder: run tests")))
  s4.append(Terminal(Finished("Here are your files: README.md, src.")))
}

///|
fn events_jsonl(session : @agent_session.Session) -> String {
  let out = StringBuilder()
  for event in session.events() {
    out.write_string(ToJson::to_json(event).stringify())
    out.write_char('\n')
  }
  out.to_string()
}

///|
test "parse round-trips every event kind" {
  // Serializing the sample session and parsing it back recovers all five event
  // kinds (user, assistant-with-tool-call, tool, runtime, terminal) with no
  // errors and no partial tail.
  debug_inspect(
    @log.parse_events(events_jsonl(sample_session())),
    content=(
      #|{
      #|  header: None,
      #|  events: [
      #|    {
      #|      sequence: 1,
      #|      ts: 0,
      #|      item: User({ content: Content([Text("list the files")]), submission_id: None }),
      #|    },
      #|    {
      #|      sequence: 2,
      #|      ts: 0,
      #|      item: Assistant(
      #|        {
      #|          content: "I'll run ls.",
      #|          tool_calls: [{ id: "call_1", name: "shell", arguments: "{\"cmd\":\"ls\"}" }],
      #|          reasoning_content: Some("The user wants a directory listing."),
      #|          is_replay: None,
      #|          usage: None,
      #|          started_at_ms: None,
      #|          first_token_at_ms: None,
      #|          stream_retries: None,
      #|          stream_retry_reason: None,
      #|        },
      #|      ),
      #|    },
      #|    {
      #|      sequence: 3,
      #|      ts: 0,
      #|      item: Tool(
      #|        {
      #|          tool_call_id: "call_1",
      #|          tool_name: "shell",
      #|          content: Content([Text("README.md\nsrc")]),
      #|          is_error: false,
      #|          brief: None,
      #|          data: None,
      #|        },
      #|      ),
      #|    },
      #|    {
      #|      sequence: 4,
      #|      ts: 0,
      #|      item: Runtime({ content: "plan reminder: run tests" }),
      #|    },
      #|    {
      #|      sequence: 5,
      #|      ts: 0,
      #|      item: Terminal(Finished("Here are your files: README.md, src.")),
      #|    },
      #|  ],
      #|  errors: [],
      #|  partial_tail: false,
      #|}
    ),
  )
}

///|
test "parse tolerates a truncated final line" {
  // A half-written last line (a crash mid-append) is dropped, the preceding
  // events survive, and partial_tail flags the truncation.
  let text = "{\"sequence\":1,\"ts\":0,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":\"hi\"}}}\n{\"sequence\":2,\"ts\":0,\"item\":{\"kind\":\"assi"
  debug_inspect(
    @log.parse_events(text),
    content=(
      #|{
      #|  header: None,
      #|  events: [
      #|    {
      #|      sequence: 1,
      #|      ts: 0,
      #|      item: User({ content: Content([Text("hi")]), submission_id: None }),
      #|    },
      #|  ],
      #|  errors: [],
      #|  partial_tail: true,
      #|}
    ),
  )
}

///|
test "parse records a bad interior line without aborting" {
  // A corrupt interior line is recorded while the valid events on either side
  // still parse. We snapshot the surviving events and the error's line number
  // and original text, but not the parser's `message` — that wording belongs to
  // moonbitlang/core and should not be pinned here.
  let text = "{\"sequence\":1,\"ts\":0,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":\"hi\"}}}\nnot json at all\n{\"sequence\":2,\"ts\":0,\"item\":{\"kind\":\"terminal\",\"payload\":{\"kind\":\"finished\",\"message\":\"done\"}}}\n"
  let parsed = @log.parse_events(text)
  debug_inspect(
    parsed.events,
    content=(
      #|[
      #|  {
      #|    sequence: 1,
      #|    ts: 0,
      #|    item: User({ content: Content([Text("hi")]), submission_id: None }),
      #|  },
      #|  { sequence: 2, ts: 0, item: Terminal(Finished("done")) },
      #|]
    ),
  )
  debug_inspect(
    parsed.errors.map(e => (e.line_number, e.content)),
    content=(
      #|[(2, "not json at all")]
    ),
  )
  inspect(
    parsed.partial_tail,
    content=(
      #|false
    ),
  )
}

///|
test "parse lifts the header record from the first line" {
  // A session file as the store writes it: header line first, events after.
  let header : @log.SessionFileHeader = {
    id: "demo",
    system_prompt: "You are a helpful agent.",
  }
  let text = "\{Json(header).stringify()}\n\{events_jsonl(sample_session())}"
  let parsed = @log.parse_events(text)
  debug_inspect(
    parsed.header,
    content=(
      #|Some({ id: "demo", system_prompt: "You are a helpful agent." })
    ),
  )
  assert_eq(parsed.events.length(), 5)
  assert_eq(parsed.errors.length(), 0)
  // A header record is only recognized on the first content line; later
  // header-shaped lines are ordinary bad lines.
  let trailing = "\{events_jsonl(sample_session())}\{Json(header).stringify()}\n"
  let reparsed = @log.parse_events(trailing)
  debug_inspect(reparsed.header, content="None")
  assert_eq(reparsed.events.length(), 5)
  assert_eq(reparsed.errors.length(), 1)
}

///|
test "classify_header separates versions, headers, and non-headers" {
  debug_inspect(
    @log.classify_header({ "version": 1, "id": "demo", "system_prompt": "SYS" }),
    content=(
      #|Header({ id: "demo", system_prompt: "SYS" })
    ),
  )
  // A file written by a newer format is named as such, not misreported as
  // header-less.
  debug_inspect(
    @log.classify_header({ "version": 2, "whatever": "future shape" }),
    content="UnsupportedVersion(2)",
  )
  // An event record is structurally not a header.
  debug_inspect(
    @log.classify_header({
      "sequence": 1,
      "ts": 0,
      "item": { "kind": "user", "payload": { "content": "hi" } },
    }),
    content="NotHeader",
  )
  // A version-1 object missing required fields is malformed, not a header.
  debug_inspect(
    @log.classify_header({ "version": 1, "id": "demo" }),
    content="NotHeader",
  )
  // The tolerant parser records an unsupported-version first line as a bad
  // line rather than adopting it as the header.
  let parsed = @log.parse_events(
    (
      #|{"version":2,"id":"demo","system_prompt":"SYS"}
      #|
    ),
  )
  debug_inspect(parsed.header, content="None")
  assert_eq(parsed.errors.length(), 1)
}

///|
test "session from parse uses supplied header values" {
  let session = @log.session_from_parse(
    @log.parse_events(events_jsonl(sample_session())),
    id="demo",
    system_prompt="system",
  )
  assert_eq(session.id().value(), "demo")
  assert_eq(session.system_prompt(), "system")
  assert_eq(session.events().length(), 5)
}

///|
test "incremental log advance matches full parse across torn tails and small appends" {
  let header : @log.SessionFileHeader = { id: "demo", system_prompt: "SYS", }
  let body = ToJson::to_json(header).stringify() +
    "\n\n{bad line\n" +
    events_jsonl(sample_session())
  let full_bytes = @utf8.encode(body)
  let expected_full = @log.parse_events(body)
  let mut state = @log.IncrementalLog::new()
  // First read stops mid-line (inside event 2, plus a partial line without newline)
  let cut1 = body.length() / 2
  let chunk1 = full_bytes[:cut1].to_owned()
  let (s1, p1, fresh1) = state.advance(chunk1)
  state = s1
  assert_true(p1 == @log.parse_events(@utf8.decode_lossy(chunk1)))
  assert_true(p1.partial_tail)
  assert_eq(fresh1.length(), p1.events.length())
  // Next append extends by < 48 bytes from committed_bytes, still testing tail_anchor wrap
  let start2 = state.committed_bytes().to_int()
  let cut2 = if start2 + 12 < full_bytes.length() {
    start2 + 12
  } else {
    full_bytes.length()
  }
  let chunk2 = full_bytes[start2:cut2].to_owned()
  let (s2, p2, _) = state.advance(chunk2)
  state = s2
  assert_true(
    p2 == @log.parse_events(@utf8.decode_lossy(full_bytes[:cut2].to_owned())),
  )
  // Final append reads the rest from committed_bytes
  let start3 = state.committed_bytes().to_int()
  let chunk3 = full_bytes[start3:].to_owned()
  let (s3, p3, _) = state.advance(chunk3)
  state = s3
  assert_true(p3 == expected_full)
  assert_eq(state.committed_bytes(), full_bytes.length().to_int64())
  assert_eq(state.head_anchor(), full_bytes[:48].to_owned())
  assert_eq(
    state.tail_anchor(),
    full_bytes[full_bytes.length() - 48:].to_owned(),
  )
}

///|
test "IncrementalLog::advance_owned matches full parse without quadratic copies" {
  let body = events_jsonl(sample_session())
  let full_bytes = @utf8.encode(body)
  let expected = @log.parse_events(body)
  let mut owned = @log.IncrementalLog::new()
  // Empty chunk short-circuits cleanly.
  let (same, empty_parsed, fresh0) = owned.advance(b"")
  assert_true(fresh0.is_empty())
  assert_true(empty_parsed.events.is_empty())
  owned = same
  // Feed in 3 increments starting from each state's `committed_bytes()` boundary
  // through `advance_owned` and compare to `parse_events`.
  let c1 = full_bytes.length() / 3
  let c2 = full_bytes.length() * 2 / 3
  let (o1, _, _) = owned.advance_owned(full_bytes[:c1].to_owned())
  let off1 = o1.committed_bytes().to_int()
  let (o2, _, _) = o1.advance_owned(full_bytes[off1:c2].to_owned())
  let off2 = o2.committed_bytes().to_int()
  let (o3, final_parsed, _) = o2.advance_owned(full_bytes[off2:].to_owned())
  assert_true(final_parsed == expected)
  assert_eq(o3.committed_bytes(), full_bytes.length().to_int64())
  let (_, _, fresh_after) = o3.advance_owned(b"")
  assert_true(fresh_after.is_empty())
}
