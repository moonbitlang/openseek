///|
fn minimal_test_input(
  items : Array[VisibleRow],
  streaming_response? : String,
  run? : @transcript.RunHeartbeat,
) -> Input {
  Input(
    minimal=true,
    source=OpenSeek,
    focused=@interop.ChannelId::Local,
    active_session="minimal-test",
    current_project=None,
    projects=[],
    can_choose_project=false,
    project_menu_open=false,
    project_query="",
    root=None,
    items~,
    run?,
    streaming_response~,
    streaming_identity="live",
  )
}

///|
test "minimal user boundaries group recorded and streaming assistant content" {
  let input = minimal_test_input(
    // Text-only turns use the same User variant with an empty attachment list.
    VisibleRow::history([
      {
        kind: User(content=Content([Text("First question")])),
        ts: None,
        sequence: Some(1),
      },
      {
        kind: Assistant(
          reasoning=None,
          prose=Some("Inspecting files"),
          calls=[
            {
              call_id: "read",
              trace: None,
              children: [],
              name: "read",
              arguments: None,
              outcome: Pending(output=None),
            },
          ],
          replay=false,
          finished=false,
          end_sequence=None,
        ),
        ts: None,
        sequence: Some(2),
      },
      {
        kind: User(content=Content([Text("Second question")])),
        ts: None,
        sequence: Some(3),
      },
    ]),
    streaming_response="Checking another file",
  )
  let blocks = input.minimal_blocks().to_array()
  assert_eq(blocks.length(), 4)
  assert_true(blocks[0].content is Item(item={ kind: User(..), .. }, ..))
  assert_true(
    blocks[1].content
    is Minimal(
      Messages(
        [
          { identity: "prose\u{0}s2", content: Prose(..), },
          {
            identity: "activity\u{0}prose\u{0}s2",
            content: Activity(_, live_run=None),
          },
        ],
      ),
    ),
  )
  assert_true(blocks[2].content is Item(item={ kind: User(..), .. }, ..))
  assert_true(
    blocks[3].content
    is Minimal(Messages([{ content: Prose(live=true, ..), .. }])),
  )
  // Subsequent deltas replace the text inside the same keyed message group.
  let updated = {
      ..input,
      streaming_response: Some("Checking another file now"),
    }
    .minimal_blocks()
    .to_array()
  assert_eq(blocks[3].key.wire(), updated[3].key.wire())
  let run : @transcript.RunHeartbeat = {
    stage: Working,
    step: Some(1),
    started_ms: None,
    tokens: 0,
  }
  let active_input = minimal_test_input([input.items[0], input.items[1]], run~)
  let active_blocks = active_input.minimal_blocks().to_array()
  assert_true(
    active_blocks[1].content
    is Minimal(
      Messages(
        [
          { identity: "prose\u{0}s2", content: Prose(..), },
          {
            identity: "activity\u{0}prose\u{0}s2",
            content: Activity(_, live_run=Some(_)),
          },
        ],
      ),
    ),
  )
  assert_true(active_blocks[1].has_live_minimal_process())
  // Streamed prose and explicit terminal events detach the live heartbeat while
  // keeping the activity group under the exact same boundary-anchored identity.
  for
    next in [
      { ..active_input, streaming_response: Some("Next step"), },
      {
        ..active_input,
        items: [
          ..active_input.items,
          {
            identity: "terminal",
            item: { kind: TurnEnd, ts: None, sequence: Some(3), },
            turn: None,
            streaming: false,
          },
        ],
      },
    ] {
    let next_blocks = next.minimal_blocks().to_array()
    assert_false(next_blocks[1].has_live_minimal_process())
    assert_true(
      next_blocks[1].content
      is Minimal(
        Messages(
          [
            { identity: "prose\u{0}s2", content: Prose(..), },
            {
              identity: "activity\u{0}prose\u{0}s2",
              content: Activity(_, live_run=None),
            },
            ..,
          ],
        ),
      ),
    )
  }
}

///|
test "minimal mbtx retains its description across completion and failure" {
  let call : @transcript.ToolCall = {
    trace: None,
    children: [],
    call_id: "script",
    name: "mbtx",
    arguments: Some("{\"description\":\"Check project details\"}"),
    outcome: Pending(output=None),
  }
  let pending = MinimalCall::from_tool(call)
  assert_eq(pending.caption, "Check project details")
  assert_true(pending.status is Pending)
  for failed in [false, true] {
    let completed = MinimalCall::from_tool({
      ..call,
      outcome: Done(
        content=Content([Text("output")]),
        is_error=failed,
        brief=Some(if failed { "mbtx (exit=1)" } else { "mbtx (exit=0)" }),
      ),
    })
    assert_eq(completed.caption, "Check project details")
    assert_false(completed.status is Pending)
    assert_eq(completed.status is Failed, failed)
  }
}

///|
test "minimal mbtx falls back safely without a usable description" {
  for
    arguments in [None, Some("{"), Some("{}"), Some("{\"description\":\" \"}")] {
    let call : @transcript.ToolCall = {
      trace: None,
      children: [],
      call_id: "script",
      name: "mbtx",
      arguments,
      outcome: Done(
        content=Content([Text("output")]),
        is_error=false,
        brief=Some("mbtx (exit=0)"),
      ),
    }
    assert_eq(MinimalCall::from_tool(call).caption, "mbtx (exit=0)")
    assert_eq(
      MinimalCall::from_tool({ ..call, outcome: Pending(output=None), }).caption,
      "mbtx",
    )
  }
}

///|
test "minimal descriptions share the card payload boundary" {
  let prefix = "{\"description\":\"Check project details\",\"source\":\""
  let suffix = "\"}"
  let padding = MAX_CARD_PAYLOAD_CHARS - prefix.length() - suffix.length()
  for extra in [0, 1] {
    let arguments = prefix + "x".repeat(padding + extra) + suffix
    assert_eq(arguments.length(), MAX_CARD_PAYLOAD_CHARS + extra)
    for name in ["mbtx", "read"] {
      let call : @transcript.ToolCall = {
        trace: None,
        children: [],
        call_id: name,
        name,
        arguments: Some(arguments),
        outcome: Pending(output=None),
      }
      assert_eq(
        MinimalCall::from_tool(call).caption,
        if extra == 0 {
          "Check project details"
        } else {
          name
        },
      )
      let completed = {
        ..call,
        outcome: Done(
          content=Content([Text("")]),
          is_error=false,
          brief=Some("Completed work"),
        ),
      }
      assert_eq(
        MinimalCall::from_tool(completed).caption,
        if name == "mbtx" && extra == 0 {
          "Check project details"
        } else {
          "Completed work"
        },
      )
    }
  }
}

///|
test "other minimal tools still prefer their result brief" {
  let call : @transcript.ToolCall = {
    trace: None,
    children: [],
    call_id: "read",
    name: "read",
    arguments: Some("{\"description\":\"Read project files\"}"),
    outcome: Done(
      content=Content([Text("output")]),
      is_error=false,
      brief=Some("Read moon.mod"),
    ),
  }
  let completed = MinimalCall::from_tool(call)
  assert_eq(completed.caption, "Read moon.mod")
  assert_eq(activity_summary_caption([Call(completed)]), "Read moon.mod")
}

///|
test "folded minimal summaries preview operations independent of their outcome" {
  let read : MinimalCall = {
    key: "read",
    tool_name: "read",
    image_urls: [],
    caption: "Read project files",
    status: Pending,
  }
  let script : MinimalCall = {
    key: "script",
    tool_name: "mbtx",
    image_urls: [],
    caption: "Check project details",
    status: Pending,
  }
  assert_true(latest_activity_call([Call(read), Call(script)]) == Some(script))
  assert_eq(
    activity_summary_caption([Call(read), Call(script)]),
    "Check project details",
  )
  let settled = { ..script, status: Succeeded, }
  for (name, brief) in [("edit", "Edited main.mbt"), ("plan", "Updated plan")] {
    let next = MinimalCall::from_tool({
      trace: None,
      children: [],
      call_id: name,
      name,
      arguments: None,
      outcome: Done(
        content=Content([Text("")]),
        is_error=false,
        brief=Some(brief),
      ),
    })
    assert_eq(activity_summary_caption([Call(settled), Call(next)]), brief)
  }
  for
    entries in [
      [MinimalActivity::Call(read), Call(settled)],
      [Call({ ..read, status: Succeeded, }), Call(settled)],
    ] {
    assert_eq(activity_summary_caption(entries), "Check project details")
  }
}

///|
test "tool group summaries preview all outcomes and track only pending status" {
  let pending : MinimalCall = {
    key: "pending",
    tool_name: "read",
    image_urls: [],
    caption: "Read project files",
    status: Pending,
  }
  // A recorded snapshot is neither a pending call nor a successful outcome.
  let snapshot = ToolStatus::from_outcome(Snapshot(content="Recorded output"))
  assert_true(snapshot is Snapshot)
  assert_false(has_pending_activity([Call({ ..pending, status: snapshot, })]))
  let failed = { ..pending, status: Failed, }
  let items : Array[MinimalActivity] = [Call(failed), Call(pending)]
  assert_eq(activity_summary_caption(items), "Read project files")
  assert_true(has_pending_activity(items))
  for count in 0..<=4 {
    let calls : Array[MinimalActivity] = []
    for index in 0..<count {
      calls.push(
        Call({
          ..pending,
          key: "op-\{index}",
          caption: "Operation \{index + 1}",
          status: if index == 3 {
            Failed
          } else {
            Succeeded
          },
        }),
      )
    }
    assert_eq(
      activity_summary_caption(calls),
      if count == 0 {
        "View activity"
      } else {
        "Operation \{count}"
      },
    )
  }
}

///|
test "background notices do not count as failed tools or replace pending descriptions" {
  let notice : MinimalActivity = Notice(
    identity="failed-notice",
    text="Background task failed",
    error=true,
  )
  assert_eq(activity_summary_caption([notice]), "View activity")
  assert_true(latest_activity_call([notice]) is None)
  assert_false(has_pending_activity([notice]))
  let call : MinimalCall = {
    key: "wait",
    tool_name: "job_wait",
    image_urls: [],
    caption: "Inspect the background task output",
    status: Pending,
  }
  assert_true(latest_activity_call([Call(call), notice]) == Some(call))
  assert_eq(
    activity_summary_caption([Call(call), notice]),
    "Inspect the background task output",
  )
}

///|
test "a minimal shell caption never repeats the command line brief" {
  // Codex briefs a command execution with the command itself; that is an
  // argument, so the caption falls back to the tool name instead.
  let call : @transcript.ToolCall = {
    trace: None,
    children: [],
    call_id: "cmd",
    name: "shell",
    arguments: None,
    outcome: Done(
      content=Content([Text("output")]),
      is_error=false,
      brief=Some("private command"),
    ),
  }
  assert_eq(MinimalCall::from_tool(call).caption, "shell")
}

///|
/// Minimal mode's finish line mirrors detailed mode: a finished answer carries
/// the item's own durable commit instant, so the completion stamp appears
/// beside the copy action that same rule withholds from anything else. Prose
/// still inside the process, and the live preview, carry none.
test "minimal prose keeps the durable completion stamp only when finished" {
  let input = Input(
    minimal=true,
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
          kind: Answer("the answer"),
          ts: Some(1_700_000_000_000.0),
          sequence: Some(7),
        },
        identity: "s7",
        turn: None,
        streaming: false,
      },
    ],
    streaming_response=None,
    streaming_identity="r1",
  )
  guard input.minimal_blocks().to_array()
    is [
      {
        content: Minimal(Messages([{ content: Prose(completed_at~, ..), .. }])),
        ..
      },
    ] else {
    fail("expected one finished minimal prose block")
  }
  assert_eq(completed_at, Some(1_700_000_000_000.0))
  // A preview that has not committed yet never claims a completion instant.
  let streaming = { ..input, items: [], streaming_response: Some("partial"), }
  guard streaming.minimal_blocks().to_array()
    is [
      {
        content: Minimal(
          Messages([{ content: Prose(completed_at~, live~, ..), .. }]),
        ),
        ..
      },
    ] else {
    fail("expected one live minimal prose block")
  }
  assert_eq(completed_at, None)
  assert_true(live)
}

///|
/// Minimal mode shows an answered turn as its answer alone: the interim prose
/// and tool calls leave the transcript once a final answer arrives, whether it
/// is finished assistant prose or a recorded answer. A turn that ends without
/// an answer keeps its work visible.
test "a final answer removes the preceding process from minimal mode" {
  let work : Array[VisibleRow] = VisibleRow::history([
    {
      kind: User(content=Content([Text("Compute fib(45)")])),
      ts: None,
      sequence: Some(1),
    },
    {
      kind: Assistant(
        reasoning=None,
        prose=Some("Probing timing APIs"),
        calls=[
          {
            call_id: "probe",
            trace: None,
            children: [],
            name: "mbtx",
            arguments: Some("{\"description\":\"Probe timing APIs\"}"),
            outcome: Done(
              content=Content([Text("output")]),
              is_error=true,
              brief=Some("mbtx (exit=1)"),
            ),
          },
        ],
        replay=false,
        finished=false,
        end_sequence=None,
      ),
      ts: None,
      sequence: Some(2),
    },
  ])
  let input = Input(
    minimal=true,
    source=OpenSeek,
    focused=@interop.ChannelId::Local,
    active_session="answered-test",
    current_project=None,
    projects=[],
    can_choose_project=false,
    project_menu_open=false,
    project_query="",
    root=None,
    items=work,
    streaming_response=None,
    streaming_identity="live",
  )
  let endings : Array[@transcript.TranscriptItem] = [
    {
      kind: Assistant(
        reasoning=None,
        prose=Some("fib(45) = 1134903170"),
        calls=[],
        replay=false,
        finished=true,
        end_sequence=None,
      ),
      ts: Some(1_700_000_000_000.0),
      sequence: Some(3),
    },
    { kind: Answer("fib(45) = 1134903170"), ts: None, sequence: Some(3), },
  ]
  for ending in endings {
    let answered = {
      ..input,
      items: [
        ..work,
        { identity: "ending", item: ending, turn: None, streaming: false, },
      ],
    }
    guard answered.minimal_blocks().to_array()
      is [
        { content: Item(item={ kind: User(..), .. }, ..), .. },
        {
          content: Minimal(
            Messages([{ content: Prose(text~, finished=true, ..), .. }]),
          ),
          ..
        },
      ] else {
      fail("expected the user message and its answer alone")
    }
    assert_eq(text, "fib(45) = 1134903170")
  }
  let stopped = {
    ..input,
    items: [
      ..work,
      {
        identity: "terminal",
        item: { kind: TurnEnd, ts: None, sequence: Some(3), },
        turn: None,
        streaming: false,
      },
    ],
  }
  assert_true(
    stopped.minimal_blocks().to_array()
    is [
      { content: Item(item={ kind: User(..), .. }, ..), .. },
      {
        content: Minimal(
          Messages(
            [
              { content: Prose(finished=false, ..), .. },
              { content: Activity(_, live_run=None), .. },
            ],
          ),
        ),
        ..
      },
    ],
  )
}

///|
test "minimal activity group keys anchor to non-activity boundaries" {
  let user : @transcript.TranscriptItem = {
    kind: User(content=Content([Text("Run")])),
    ts: None,
    sequence: Some(1),
  }
  let notice = (seq : Int32) => {
    (
      {
        kind: Notice(
          label="runtime notice",
          brief=Some("n\{seq}"),
          is_error=false,
          body=None,
        ),
        ts: None,
        sequence: Some(seq),
      } : @transcript.TranscriptItem)
  }
  assert_true(
    minimal_test_input(
      VisibleRow::history([
        user,
        notice(2),
        { kind: Summary("cp"), ts: None, sequence: Some(3), },
        notice(4),
        { kind: TurnEnd, ts: None, sequence: Some(5), },
        notice(6),
      ]),
    )
    .minimal_blocks()
    .to_array()[1].content
    is Minimal(
      Messages(
        [
          { identity: "activity", content: Activity(_, ..), },
          { identity: "summary\u{0}s3", content: ContextSummary(_), },
          { identity: "activity\u{0}summary\u{0}s3", content: Activity(_, ..), },
          { identity: "activity\u{0}turn\u{0}s5", content: Activity(_, ..), },
        ],
      ),
    ),
  )
}

///|
test "minimal calls extract supported image URLs from tool and PTC results" {
  let png = "data:image/png;base64,iVBORw0KGgo="
  let https_url = "https://example.com/chart.png"
  let tool_call : @transcript.ToolCall = {
    call_id: "img-tool",
    trace: None,
    children: [],
    name: "imageView",
    arguments: None,
    outcome: Done(
      content=Content([
        Text("before"),
        ImageUrl(url=png),
        ImageUrl(url="javascript:alert(1)"),
        ImageUrl(url="file:///tmp/secret.png"),
        ImageUrl(url="data:image/svg+xml;base64,PHN2Zz4="),
        ImageUrl(url=https_url),
        File(file_id="file-1"),
        Text("after"),
      ]),
      is_error=false,
      brief=Some("Rendered chart"),
    ),
  }
  let projected = MinimalCall::from_tool(tool_call)
  assert_eq(projected.image_urls, [png, https_url])
  assert_true(projected.status is Succeeded)
  for
    outcome in [
      @transcript.ToolOutcome::Pending(output=Some("partial")),
      Snapshot(content="Recorded output"),
      Done(
        content=Content([Text("tool failed")]),
        is_error=true,
        brief=Some("failed"),
      ),
    ] {
    let other = MinimalCall::from_tool({ ..tool_call, outcome, })
    assert_true(other.image_urls.is_empty())
  }
  let ptc_child : @transcript.ToolCall = {
    call_id: "ptc-1/ptc/0",
    trace: None,
    children: [],
    name: "imageView",
    arguments: Some("{}"),
    outcome: Done(
      content=Content([Text("chart"), ImageUrl(url=png)]),
      is_error=false,
      brief=Some("Inspect chart"),
    ),
  }
  let failed_child : @transcript.ToolCall = {
    call_id: "ptc-1/ptc/1",
    trace: None,
    children: [],
    name: "shell",
    arguments: Some("{}"),
    outcome: Done(
      content=Content([Text("exit 1")]),
      is_error=true,
      brief=Some("failed"),
    ),
  }
  let ptc_parent : @transcript.ToolCall = {
    call_id: "ptc-1",
    trace: None,
    children: [ptc_child, failed_child],
    name: "mbtx",
    arguments: Some("{\"description\":\"Generate plot\"}"),
    outcome: Done(
      content=Content([Text("done")]),
      is_error=false,
      brief=Some("mbtx (exit=0)"),
    ),
  }
  let blocks = minimal_test_input(
      VisibleRow::history([
        {
          kind: User(content=Content([Text("Plot data")])),
          ts: None,
          sequence: Some(1),
        },
        {
          kind: Assistant(
            reasoning=None,
            prose=None,
            calls=[ptc_parent],
            replay=false,
            finished=false,
            end_sequence=None,
          ),
          ts: None,
          sequence: Some(2),
        },
      ]),
    )
    .minimal_blocks()
    .to_array()
  guard blocks[1].content
    is Minimal(Messages([{ content: Activity(entries, ..), .. }])) else {
    fail("expected a single activity group for the PTC parent and its children")
  }
  guard entries is [Call(parent_row), Call(child_row), Call(failed_row)] else {
    fail("expected parent and two child minimal call entries")
  }
  assert_true(parent_row.image_urls.is_empty())
  assert_eq(child_row.image_urls, [png])
  assert_true(failed_row.image_urls.is_empty())
  assert_true(failed_row.status is Failed)
}

///|
test "minimal call keys stay stable when preceding PTC child rows are inserted" {
  let png = "data:image/png;base64,iVBORw0KGgo="
  let user : @transcript.TranscriptItem = {
    kind: User(content=Content([Text("Run script and show chart")])),
    ts: None,
    sequence: Some(1),
  }
  let image_call : @transcript.ToolCall = {
    call_id: "img-1",
    trace: None,
    children: [],
    name: "imageView",
    arguments: Some("{}"),
    outcome: Done(
      content=Content([ImageUrl(url=png)]),
      is_error=false,
      brief=Some("Show diagram"),
    ),
  }
  let ptc_pending : @transcript.ToolCall = {
    call_id: "ptc-1",
    trace: None,
    children: [],
    name: "mbtx",
    arguments: Some("{\"description\":\"Prepare data\"}"),
    outcome: Pending(output=None),
  }
  let before_blocks = minimal_test_input(
      VisibleRow::history([
        user,
        {
          kind: Assistant(
            reasoning=None,
            prose=None,
            calls=[ptc_pending, image_call],
            replay=false,
            finished=false,
            end_sequence=None,
          ),
          ts: None,
          sequence: Some(2),
        },
      ]),
    )
    .minimal_blocks()
    .to_array()
  guard before_blocks[1].content
    is Minimal(Messages([{ content: Activity(before_entries, ..), .. }])) else {
    fail("expected activity group before PTC completion")
  }
  let before_keys = before_entries.filter_map(entry => {
    if entry is Call(call) {
      Some(call.key)
    } else {
      None
    }
  })
  assert_eq(before_keys, ["s2\u{0}0\u{0}ptc-1", "s2\u{0}1\u{0}img-1"])
  let before_views = minimal_activity_views(locale=English, before_entries)
  assert_true(before_views.get("call\u{0}s2\u{0}1\u{0}img-1") is Some(_))

  let child = (index : Int32) => {
    (
      {
        call_id: "ptc-1/ptc/\{index}",
        trace: None,
        children: [],
        name: "read",
        arguments: Some("{}"),
        outcome: Done(
          content=Content([Text("ok")]),
          is_error=false,
          brief=Some("Read input \{index}"),
        ),
      } : @transcript.ToolCall)
  }
  let ptc_done : @transcript.ToolCall = {
    ..ptc_pending,
    children: [child(0), child(1)],
    outcome: Done(
      content=Content([Text("done")]),
      is_error=false,
      brief=Some("mbtx (exit=0)"),
    ),
  }
  let after_blocks = minimal_test_input(
      VisibleRow::history([
        user,
        {
          kind: Assistant(
            reasoning=None,
            prose=None,
            calls=[ptc_done, image_call],
            replay=false,
            finished=false,
            end_sequence=None,
          ),
          ts: None,
          sequence: Some(2),
        },
      ]),
    )
    .minimal_blocks()
    .to_array()
  guard after_blocks[1].content
    is Minimal(Messages([{ content: Activity(after_entries, ..), .. }])) else {
    fail("expected activity group after PTC completion")
  }
  let after_keys = after_entries.filter_map(entry => {
    if entry is Call(call) {
      Some(call.key)
    } else {
      None
    }
  })
  assert_eq(after_keys, [
    "s2\u{0}0\u{0}ptc-1", "s2\u{0}0\u{0}child\u{0}0\u{0}ptc-1/ptc/0", "s2\u{0}0\u{0}child\u{0}1\u{0}ptc-1/ptc/1",
    "s2\u{0}1\u{0}img-1",
  ])
  guard after_entries[3] is Call(settled_image) else {
    fail("expected image call after inserted PTC children")
  }
  assert_eq(settled_image.key, "s2\u{0}1\u{0}img-1")
  assert_eq(settled_image.image_urls, [png])
  let after_views = minimal_activity_views(locale=English, after_entries)
  assert_true(after_views.get("call\u{0}s2\u{0}1\u{0}img-1") is Some(_))
}
