///|
fn work_after_cloud() -> Model raise {
  let model = integrated_cloud_model()
    .with_active_store(Some(@interop.ChannelId::Local.test_project()))
    .with_listed(["desktop-test"])
  let (_, model) = update(
    test_dispatch(),
    OpenSession(Local, "desktop-test"),
    model,
  )
  model.replace_conversation({
    ..model.active(),
    task: "half-written follow-up",
    run: Starting(submission_id="in-flight"),
  })
}

///|
test "Work layout selection is a display preference, not navigation" {
  let work = work_after_cloud()
  assert_true(work.display.work_sidebar_layout is BrowseByProject)
  let (_, changed) = update(
    test_dispatch(),
    WorkSidebarLayoutChanged("recent"),
    { ..work, select_menu: Some(OpenSeekModelMenu), },
  )
  assert_true(changed.display.work_sidebar_layout is RecentConversations)
  assert_true(changed.select_menu is None)
  assert_true(changed.navigation.location == work.navigation.location)
}

///|
test "unified sidebar groups Cloud GitHub repositories separately from no-project chats" {
  let base = integrated_cloud_model()
  let sessions : Array[@cloud.Session] = [
    {
      github_resource: Some(("moonbitlang/core", "release-0.6")),
      pull_requests: [],
      id: "gh-1",
      title: Some("Add binary search"),
      updated_at: Some(200.0),
      generating: false,
      archived: false,
      approval: "auto",
      model: @deepseek.V4Flash,
      thinking: @protocol.ThinkingHigh,
    },
    {
      github_resource: None,
      pull_requests: [],
      id: "loose-1",
      title: Some("Weather today"),
      updated_at: Some(150.0),
      generating: false,
      archived: false,
      approval: "auto",
      model: @deepseek.V4Flash,
      thinking: @protocol.ThinkingHigh,
    },
  ]
  let model = { ..base, cloud: { ..base.cloud, sessions, }, }
  let (repos, loose) = model.cloud_sidebar_groups()
  assert_eq(repos.length(), 1)
  assert_eq(repos[0].label, "moonbitlang/core")
  assert_eq(repos[0].conversations[0].label, "Add binary search")
  assert_eq(loose.length(), 1)
  assert_eq(loose[0].1.label, "Weather today")
  let (_, draft) = update(
    test_dispatch(),
    NewCloudRepoChat("moonbitlang/core"),
    model,
  )
  assert_eq(
    draft.cloud.draft_github_resource(),
    Some(("moonbitlang/core", "release-0.6")),
  )
}

///|
test "signed-out unified sidebar places Cloud sign-in hint at the very top" {
  let signed_out = { ..work_after_cloud(), account: None, }
  let sections = signed_out.sidebar_component_input().sections
  let browse_entries = sections[0].entries
  assert_true(
    browse_entries[0] is @section.Placeholder({ id: "cloud-sign-in", .. }),
  )
  assert_true(sections[1].entries[0] is @section.Project(_))
  let recent_model = {
    ..signed_out,
    display: { ..signed_out.display, work_sidebar_layout: RecentConversations, },
  }
  let recent_entries = recent_model.sidebar_component_input().sections[0].entries
  assert_true(
    recent_entries[0] is @section.Placeholder({ id: "cloud-sign-in", .. }),
  )
}

///|
test "independent sessions share one timeline across hosts and cloud, outside projects" {
  let group = @interop.ChannelId::Local.test_resource(
    "/host/conversation/workspaces",
  )
  let base_signed_in = work_after_cloud().with_dev(dev => {
    ..dev,
    conversation_workspace: Some(group),
    sessions: [
      ..dev.sessions,
      {
        ..archived_item("new-local"),
        workspace: group,
        updated_at_ms: Some(400.0),
      },
      {
        ..archived_item("old-local"),
        workspace: group,
        updated_at_ms: Some(100.0),
      },
    ],
  })
  let cloud_session : @cloud.Session = {
    github_resource: None,
    pull_requests: [],
    id: "cloud-top-1",
    title: Some("Top Cloud chat"),
    updated_at: Some(300.0),
    generating: false,
    archived: false,
    approval: "auto",
    model: @deepseek.V4Flash,
    thinking: @protocol.ThinkingHigh,
  }
  let signed_in = {
    ..base_signed_in,
    cloud: { ..base_signed_in.cloud, sessions: [cloud_session], },
  }
  let sections = signed_in.sidebar_component_input().sections
  assert_eq(sections.map(s => s.id), [
    "openseek.projects", "openseek.conversations",
  ])
  assert_true(
    sections[0].entries is [@section.Project({ kind: @project.Workspace, .. })],
  )
  let rows = sections[1].entries.map(entry => entry.conversations()[0])
  assert_eq(rows.map(row => row.id.conversation()), [
    "new-local", "cloud-top-1", "old-local",
  ])
  assert_true(
    rows.map(row => row.origin) is [Some(Local(_)), Some(Cloud), Some(Local(_))],
  )
}
