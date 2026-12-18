///|
fn pinned_work_session(
  workspace : @common.Uri,
  id : String,
  title : String,
  updated_at_ms : Double,
) -> @transcript.SessionListItem {
  {
    id,
    title: Some(title),
    workspace,
    workspace_name: workspace.path,
    updated_at_ms: Some(updated_at_ms),
    model_settings: None,
    pull_requests: [],
  }
}

///|
fn pinned_work_model() -> (Model, @common.Uri) {
  let base = test_model()
  let dev = base.device_state(Local).unwrap()
  let workspace = dev.workspaces[0].uri
  let sessions = [
    pinned_work_session(workspace, "s-old", "Old chat", 100.0),
    pinned_work_session(workspace, "s-mid", "Middle chat", 200.0),
    pinned_work_session(workspace, "s-new", "Newest chat", 300.0),
  ]
  (
    base.replace_device({ ..dev, sessions, active_project: Some(workspace), }),
    workspace,
  )
}

///|
test "pinned conversations sort ahead of unpinned rows and preserve recency within each group" {
  let (model, workspace) = pinned_work_model()
  let dev = model.device_state(Local).unwrap()
  let initial_ids = model.work_project_inputs(dev)[0].conversations.map(row => {
    row.id.conversation()
  })
  assert_eq(initial_ids, ["s-new", "s-mid", "s-old"])
  let old_key = @conversation.Id(
    source=@conversation.OpenSeekLive,
    channel=@interop.ChannelId::Local.uri_authority(),
    conversation="s-old",
    root=workspace.path,
  ).key()
  let mid_key = @conversation.Id(
    source=@conversation.OpenSeekLive,
    channel=@interop.ChannelId::Local.uri_authority(),
    conversation="s-mid",
    root=workspace.path,
  ).key()
  let (_, pinned_old) = update(
    test_dispatch(),
    ConversationPinToggled(old_key, true),
    model,
  )
  assert_false(pinned_old.same_workspace_overview(model))
  let dev_old = pinned_old.device_state(Local).unwrap()
  let rows_old = pinned_old.work_project_inputs(dev_old)[0].conversations
  assert_eq(rows_old.map(row => row.id.conversation()), [
    "s-old", "s-new", "s-mid",
  ])
  assert_eq(rows_old.map(row => row.pinned), [true, false, false])
  // Pinning a second, newer conversation keeps both pinned rows ahead of
  // unpinned rows while ordering pinned rows by recency.
  let (_, pinned_both) = update(
    test_dispatch(),
    ConversationPinToggled(mid_key, true),
    pinned_old,
  )
  let dev_both = pinned_both.device_state(Local).unwrap()
  let rows_both = pinned_both.work_project_inputs(dev_both)[0].conversations
  assert_eq(rows_both.map(row => row.id.conversation()), [
    "s-mid", "s-old", "s-new",
  ])
  assert_eq(rows_both.map(row => row.pinned), [true, true, false])
  // Project focus's Recent conversations group respects the same pin order.
  let focus_entries = pinned_both.work_focus_entries()
  guard focus_entries
    is [_, @section.ConversationGroup({ conversations: recent, .. })] else {
    fail("expected recent conversations group in focus entries")
  }
  assert_eq(recent.map(row => row.id.conversation()), [
    "s-mid", "s-old", "s-new",
  ])
  // Unpinning both restores the original recency order.
  let (_, unpinned_mid) = update(
    test_dispatch(),
    ConversationPinToggled(mid_key, false),
    pinned_both,
  )
  let (_, unpinned_all) = update(
    test_dispatch(),
    ConversationPinToggled(old_key, false),
    unpinned_mid,
  )
  let dev_final = unpinned_all.device_state(Local).unwrap()
  assert_eq(
    unpinned_all.work_project_inputs(dev_final)[0].conversations.map(row => {
      row.id.conversation()
    }),
    ["s-new", "s-mid", "s-old"],
  )
}

///|
test "pinned Cloud conversations float to the top of Chats" {
  let base = integrated_cloud_model()
  let first = base.cloud.sessions[0]
  let older : @cloud.Session = {
    ..first,
    id: "cloud-old",
    title: Some("Older cloud"),
    updated_at: Some(50),
  }
  let newer : @cloud.Session = {
    ..first,
    id: "cloud-new",
    title: Some("Newer cloud"),
    updated_at: Some(200),
  }
  let model = { ..base, cloud: { ..base.cloud, sessions: [older, newer], }, }
  let old_key = @conversation.Id(
    source=@conversation.CloudLive,
    channel="fixture-user",
    conversation="cloud-old",
  ).key()
  let (_, loaded) = update(
    test_dispatch(),
    PinnedConversationsLoaded([old_key]),
    model,
  )
  let sections = loaded.unified_sidebar_sections()
  let ids : Array[String] = []
  let flags : Array[Bool] = []
  for entry in sections[0].entries {
    if entry is @section.Project(project) && project.kind is @project.CloudChats {
      for row in project.conversations {
        ids.push(row.id.conversation())
        flags.push(row.pinned)
      }
    }
  }
  assert_eq(ids, ["cloud-old", "cloud-new"])
  assert_eq(flags, [true, false])
}

///|
test "pinned conversation storage parser deduplicates, ignores invalid items, and enforces cap" {
  assert_eq(
    parse_string_list(
      "[\"a\", \"\", 42, \"b\", \"a\", null]",
      limit=PinnedConversationsLimit,
    ),
    ["a", "b"],
  )
  assert_true(
    parse_string_list("not json", limit=PinnedConversationsLimit).is_empty(),
  )
  assert_true(
    parse_string_list("{}", limit=PinnedConversationsLimit).is_empty(),
  )
  let keys : Array[String] = [
    for index in 0..<(PinnedConversationsLimit + 5) => "conversation:k\{index}"
  ]
  let folded = keys.fold(init=[], (acc, key) => {
    string_list_with(acc, key, present=true, limit=PinnedConversationsLimit)
  })
  assert_eq(folded.length(), PinnedConversationsLimit)
  assert_eq(folded[0], "conversation:k\{PinnedConversationsLimit + 4}")
  assert_eq(
    parse_string_list(Json(folded).stringify(), limit=PinnedConversationsLimit),
    folded,
  )
  let removed = string_list_with(
    folded,
    folded[0],
    present=false,
    limit=PinnedConversationsLimit,
  )
  assert_eq(removed.length(), PinnedConversationsLimit - 1)
  assert_false(removed.contains(folded[0]))
}
