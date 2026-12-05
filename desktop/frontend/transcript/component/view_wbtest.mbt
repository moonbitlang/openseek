///|
fn stream_keys(input : Input) -> Array[String] {
  stream_blocks(input).to_array().map(block => block.key.wire())
}

///|
test "a Cloud transcript cannot read an absolute image from the local host" {
  let owner : ImageOwner = { channel: None, session: "cloud", root: None, }
  assert_true(owner.read_target("/Users/me/private.png") is None)
  let emit : @cmd.Emit[Msg] = _ => @cmd.none
  let (cache, _) = ImageCache::empty().begin_read(
    owner, "/Users/me/private.png", emit,
  )
  assert_true(cache.0.is_empty())
}

///|
test "empty transcript title names its project when available" {
  assert_eq(empty_title(Some("openseek")), "What should we build in openseek?")
  assert_eq(empty_title(None), "What should we build?")
}

///|
test "transcript stream children use stable typed keys in display order" {
  let call : @transcript.ToolCall = {
    call_id: "c1",
    trace: None,
    children: [],
    name: "shell",
    arguments: Some("{}"),
    outcome: Pending(output=None),
  }
  let response : @transcript.TranscriptItem = {
    kind: Assistant(
      end_sequence=None,
      reasoning=None,
      prose=Some("I will check it."),
      calls=[call],
      replay=false,
      finished=false,
    ),
    ts: None,
    sequence: Some(42),
  }
  let input = Input(
    source=OpenSeek,
    focused=@interop.ChannelId::Local,
    active_session="desktop-test",
    current_project=None,
    projects=[],
    can_choose_project=false,
    project_menu_open=false,
    project_query="",
    root=None,
    items=[
      {
        item: {
          kind: User(content=Content([Text("question")])),
          ts: None,
          sequence: Some(41),
        },
        identity: "s41",
        turn: None,
        streaming: false,
      },
      { item: response, identity: "s42", turn: None, streaming: false, },
    ],
    streaming_response=Some("partial answer"),
    streaming_identity="r7",
  )
  let keys = stream_keys(input)
  assert_eq(keys, ["row\u{0}s41", "row\u{0}s42", "live\u{0}r7"])
  // The result filling the call, and the durable reasoning the same event
  // turns out to carry, change the response's node, never its identity: the
  // browser-owned disclosures inside it survive both.
  let settled = {
    ..input,
    items: [
      input.items[0],
      {
        item: {
          ..response,
          kind: Assistant(
            end_sequence=None,
            reasoning=Some("thinking"),
            prose=Some("I will check it."),
            calls=[
              {
                ..call,
                outcome: Done(
                  content=Content([Text("output")]),
                  is_error=false,
                  brief=None,
                ),
              },
            ],
            replay=false,
            finished=false,
          ),
        },
        identity: "s42",
        turn: None,
        streaming: false,
      },
    ],
  }
  assert_eq(stream_keys(settled), keys)
}

///|
test "the live response is one node, replaced by the durable one" {
  let user : VisibleRow = {
    item: {
      kind: User(content=Content([Text("question")])),
      ts: None,
      sequence: Some(1),
    },
    identity: "s1",
    turn: None,
    streaming: false,
  }
  let live_input = Input(
    source=OpenSeek,
    focused=@interop.ChannelId::Local,
    active_session="desktop-test",
    current_project=None,
    projects=[],
    can_choose_project=false,
    project_menu_open=false,
    project_query="",
    root=None,
    items=[user],
    streaming_response=None,
    streaming_reasoning="next thought",
    streaming_identity="r7",
  )
  let live_keys = stream_keys(live_input)
  assert_eq(live_keys, ["row\u{0}s1", "live\u{0}r7"])
  // The answer streaming after the thought joins the same node.
  let answering = { ..live_input, streaming_response: Some("partial"), }
  assert_eq(stream_keys(answering), live_keys)
  // The durable commit is its own node; the preview is gone with the run.
  let settled = {
    ..live_input,
    items: [
      user,
      {
        item: {
          kind: Assistant(
            end_sequence=None,
            reasoning=Some("next thought"),
            prose=Some("answer"),
            calls=[],
            replay=false,
            finished=false,
          ),
          ts: None,
          sequence: Some(2),
        },
        identity: "s2",
        turn: None,
        streaming: false,
      },
    ],
    streaming_reasoning: None,
  }
  assert_eq(stream_keys(settled), ["row\u{0}s1", "row\u{0}s2"])
}

///|
test "a streaming delta changes only the live block" {
  let input = Input(
    source=OpenSeek,
    focused=@interop.ChannelId::Local,
    active_session="desktop-test",
    current_project=None,
    projects=[],
    can_choose_project=false,
    project_menu_open=false,
    project_query="",
    root=None,
    items=[
      {
        item: {
          kind: User(content=Content([Text("question")])),
          ts: Some(1.0e12),
          sequence: Some(1),
        },
        identity: "s1",
        turn: None,
        streaming: false,
      },
      {
        item: {
          kind: Assistant(
            end_sequence=None,
            reasoning=Some("thinking"),
            prose=Some("I will check it."),
            calls=[],
            replay=false,
            finished=false,
          ),
          ts: None,
          sequence: Some(2),
        },
        identity: "s2",
        turn: None,
        streaming: false,
      },
    ],
    streaming_response=Some("partial"),
    streaming_identity="r7",
  )
  let before = stream_blocks(input).to_array()
  let after = stream_blocks({
    ..input,
    streaming_response: Some("partial answer"),
  }).to_array()
  assert_eq(after.length(), before.length())
  let changed = [
    for index, block in before if block != after[index] => block.key.wire()
  ]
  assert_eq(changed, ["live\u{0}r7"])
}

///|
test "transcript stream section key scopes equal session ids by channel" {
  let local_input = Input(
    source=OpenSeek,
    focused=@interop.ChannelId::Local,
    active_session="desktop-test",
    current_project=None,
    projects=[],
    can_choose_project=false,
    project_menu_open=false,
    project_query="",
    root=None,
    items=[],
    streaming_response=None,
    streaming_identity="idle",
  )
  let remote = {
    ..local_input,
    focused: Some(@interop.ChannelId::Remote("device-a")),
  }
  assert_eq(
    TranscriptSectionKey::stream(local_input).wire(),
    "stream\u{0}openseek\u{0}local\u{0}desktop-test",
  )
  assert_eq(
    TranscriptSectionKey::stream(remote).wire(),
    "stream\u{0}openseek\u{0}remote.device-a\u{0}desktop-test",
  )
  // A block's memoized branch is scoped the same way: the same key in another
  // stream is another branch.
  assert_eq(
    stream_blocks(local_input).to_array().map(block => block.branch_key()),
    ["stream\u{0}openseek\u{0}local\u{0}desktop-test\u{0}empty"],
  )
  assert_eq(stream_blocks(remote).to_array().map(block => block.branch_key()), [
    "stream\u{0}openseek\u{0}remote.device-a\u{0}desktop-test\u{0}empty",
  ])
}

///|
test "tool output truncation keeps the head and tail around a skip marker" {
  let short = "a\nb\nc"
  inspect(truncate_output(short), content="a\nb\nc")
  let lines = [ for index in 0..<200 => "line \{index}" ]
  let clamped = [..truncate_output(lines.join("\n")).split("\n")]
  inspect(clamped.length(), content="101")
  inspect(clamped[0], content="line 0")
  inspect(clamped[59], content="line 59")
  inspect(clamped[60], content="⋯ 100 lines skipped ⋯")
  inspect(clamped[61], content="line 160")
  inspect(clamped[100], content="line 199")
  let one_line = "x".repeat(30_000)
  let bounded = truncate_output(one_line)
  assert_true(bounded.has_prefix("x".repeat(12_000)))
  assert_true(bounded.has_suffix("x".repeat(8_000)))
  assert_true(bounded.contains("10000 UTF-16 code units skipped"))
}
