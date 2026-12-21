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

///|
test "saved user citations render Office feedback inline and keep code feedback hover-only with literal script text" {
  let script = "<script>alert(1)</script>"
  let office_json : Json = {
    "schema": "office.selection.materialized.v1",
    "selection": { "text": "Revenue rose 12%", "pages": [2] },
    "source": { "file": "docs/report.pdf" },
    "comment": script,
  }
  let office : @mention_context.MentionRef = OfficeSelection(
    materialized=office_json.stringify(),
  )
  let office_plain_json : Json = {
    "schema": "office.selection.materialized.v1",
    "selection": { "text": "Revenue rose 12%", "pages": [2] },
    "source": { "file": "docs/report.pdf" },
  }
  let office_plain : @mention_context.MentionRef = OfficeSelection(
    materialized=office_plain_json.stringify(),
  )
  let code_citation : @mention_context.MentionRef = Annotation(
    file="src/main.mbt",
    start_line=10,
    end_line=12,
    quote="fn main {}",
    comment=script,
    side=WorkingRevision,
  )

  let office_encoded = @mention_context.encode([office], "")
  guard @mention_context.parse(office_encoded) is Some(parsed_office) else {
    fail("expected parsed Office citation")
  }
  assert_eq(parsed_office.mentions[0].comment(), Some(script))
  let (office_nodes, office_markdown) = user_text_nodes(
    locale=English,
    office_encoded,
    markdown=false,
  )
  assert_false(office_markdown)
  // One mention tray plus one inline feedback block for Office selection.
  assert_eq(office_nodes.length(), 2)

  let (plain_office_nodes, _) = user_text_nodes(
    locale=English,
    @mention_context.encode([office_plain], ""),
    markdown=false,
  )
  assert_eq(plain_office_nodes.length(), 1)

  let code_encoded = @mention_context.encode([code_citation], "")
  guard @mention_context.parse(code_encoded) is Some(parsed_code) else {
    fail("expected parsed code citation")
  }
  assert_eq(parsed_code.mentions[0].comment(), Some(script))
  let (code_nodes, code_markdown) = user_text_nodes(
    locale=English,
    code_encoded,
    markdown=false,
  )
  assert_false(code_markdown)
  // Code feedback stays hover-only in the chip title, never an inline body block.
  assert_eq(code_nodes.length(), 1)

  let (combined_nodes, combined_markdown) = user_text_nodes(
    locale=English,
    @mention_context.encode([office, code_citation], ""),
    markdown=false,
  )
  assert_false(combined_markdown)
  assert_eq(combined_nodes.length(), 2)

  let (with_task_nodes, with_task_markdown) = user_text_nodes(
    locale=English,
    @mention_context.encode([office, code_citation], "Please revise"),
    markdown=false,
  )
  assert_true(with_task_markdown)
  assert_eq(with_task_nodes.length(), 3)
  assert_eq(inline_code_nodes(script).length(), 1)

  let saved_items : Array[@transcript.TranscriptItem] = [
    {
      kind: User(
        content=Content([
          Text(@mention_context.encode([office, code_citation], "")),
        ]),
      ),
      ts: None,
      sequence: Some(1),
    },
  ]
  assert_false(
    saved_items_view(English, saved_items, _ => @cmd.none, preview=None, toggle=_ => {
      @cmd.none
    }) ==
    @html.nothing,
  )
}

///|
test "tool_result and mbtx PTC items preserve text-image-text content order" {
  let png_b64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg=="
  let png_url = "data:image/png;base64," + png_b64
  let assistant_item : @protocol.SessionItem = @json.from_json({
    "kind": "assistant",
    "payload": {
      "content": "",
      "tool_calls": [
        { "id": "c1", "name": "imageView", "arguments": "{\"path\":\"a.png\"}" },
        {
          "id": "c2",
          "name": "mbtx",
          "arguments": "{\"description\":\"Render chart\",\"source\":\"fn main {}\"}",
        },
      ],
    },
  })
  let image_result : @protocol.SessionItem = @json.from_json({
    "kind": "tool_result",
    "payload": {
      "tool_call_id": "c1",
      "tool_name": "imageView",
      "content": [
        { "type": "text", "text": "before" },
        { "type": "image", "media_type": "image/png", "data": png_b64 },
        { "type": "text", "text": "after" },
      ],
      "is_error": false,
      "brief": "Viewed a.png",
    },
  })
  let mbtx_result : @protocol.SessionItem = @json.from_json({
    "kind": "tool_result",
    "payload": {
      "tool_call_id": "c2",
      "tool_name": "mbtx",
      "content": [
        { "type": "text", "text": "step 1" },
        { "type": "image", "media_type": "image/png", "data": png_b64 },
        { "type": "text", "text": "step 2" },
      ],
      "is_error": false,
      "brief": "mbtx (exit=0)",
      "data": {
        "ptc_calls": [
          {
            "name": "edit",
            "arguments": { "path": "chart.mbt" },
            "status": "done",
            "result": { "content": "ok", "is_error": false },
          },
        ],
      },
    },
  })
  let items : Array[@transcript.TranscriptItem] = []
  assert_true(@transcript.apply_session_item(items, assistant_item, sequence=1))
  assert_true(@transcript.apply_session_item(items, image_result, sequence=2))
  assert_true(@transcript.apply_session_item(items, mbtx_result, sequence=3))
  guard items is [{ kind: Assistant(calls=[img_call, mbtx_call], ..), .. }] else {
    fail("expected one assistant row with two settled tool calls")
  }
  assert_true(
    img_call.outcome
    is Done(
      content=Content([Text("before"), ImageUrl(url~), Text("after")]),
      is_error=false,
      brief=Some("Viewed a.png"),
    ) &&
    url == png_url,
  )
  assert_true(
    mbtx_call.outcome
    is Done(
      content=Content([Text("step 1"), ImageUrl(url=mbtx_url), Text("step 2")]),
      is_error=false,
      brief=Some("mbtx (exit=0)"),
    ) &&
    mbtx_url == png_url,
  )
  assert_eq(mbtx_call.children.map(child => child.call_id), ["c2/ptc/0"])
  assert_true(tool_result_row_is_visible(img_call))
  assert_true(tool_result_row_is_visible(mbtx_call))
  assert_false(image_content_view(locale=English, png_url) == @html.nothing)
  assert_true(
    image_content_view(locale=English, "javascript:alert(1)") == @html.nothing,
  )
  let burst_keys = tool_run_views(
      locale=English,
      [img_call, mbtx_call],
      sequence=1,
    )
    .keys()
    .to_array()
  assert_eq(burst_keys, [
    "request\u{0}c1\u{0}0", "request\u{0}c2\u{0}1", "result\u{0}c1\u{0}0", "result\u{0}c2\u{0}1",
  ])
  let lone_keys = tool_run_views(locale=English, [mbtx_call], sequence=1)
    .keys()
    .to_array()
  assert_eq(lone_keys, ["request\u{0}c2\u{0}0", "result\u{0}c2\u{0}0"])
}

///|
test "tool_call_tabs_key keeps distinct radio group identities across calls" {
  let first = tool_call_tabs_key("call-1", Some(10))
  let second = tool_call_tabs_key("call-2", Some(10))
  assert_true(first.has_prefix("call-"))
  assert_true(second.has_prefix("call-"))
  assert_true(first != second)
  // A non-empty call id takes priority over the event sequence.
  assert_eq(tool_call_tabs_key("call-1", None), first)
  assert_eq(tool_call_tabs_key("call-1", Some(99)), first)
  // Legacy calls without an id fall back to sequence, then the empty hash.
  assert_eq(tool_call_tabs_key("", Some(1)), "sequence-1")
  assert_eq(tool_call_tabs_key("", Some(2)), "sequence-2")
  assert_eq(tool_call_tabs_key("", None), "call-\{"".hash()}")

  let dup : @transcript.ToolCall = {
    call_id: "dup",
    trace: None,
    children: [],
    name: "read",
    arguments: Some("{}"),
    outcome: Pending(output=None),
  }
  assert_true(
    tool_run_row_key(dup, 0, "request") != tool_run_row_key(dup, 1, "request"),
  )
  assert_true(
    tool_run_row_key(dup, 0, "request") != tool_run_row_key(dup, 0, "result"),
  )
}

///|
test "assistant_view keeps live thinking raw until reasoning_complete" {
  let reasoning = "Inspect [main.mbt](main.mbt):\n\n```\nfn main {\n  println(1)\n}\n```"
  let opened : Array[String] = []
  let on_open = path => {
    opened.push(path)
    @cmd.none
  }
  ignore(
    assistant_view(
      locale=English,
      on_open,
      reasoning~,
      live=true,
      reasoning_complete=false,
    ),
  )
  assert_true(opened.is_empty())
  ignore(
    assistant_view(
      locale=English,
      on_open,
      reasoning~,
      live=true,
      reasoning_complete=true,
    ),
  )
  assert_eq(opened, ["main.mbt"])
}
