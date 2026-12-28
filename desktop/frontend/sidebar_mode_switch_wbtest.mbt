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
test "cloud projects are identified by account and id, including empty and same-name projects" {
  let base = integrated_cloud_model()
  let first = @workspace_types.ProjectId("p1")
  let second = @workspace_types.ProjectId("p2")
  let empty = @workspace_types.ProjectId("empty")
  let sessions : Array[@cloud.Session] = [
    {
      location: Known(Worktree(first, @workspace_types.WorktreeId("wt-1"))),
      github_resource: Some(("moonbitlang/core", "release-0.6")),
      scheduled: false,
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
      location: Known(Standalone),
      github_resource: None,
      scheduled: false,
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
  sessions.push({
    ..sessions[0],
    id: "gh-2",
    location: Known(Project(second)),
    updated_at: Some(50.0),
  })
  sessions.push({
    ..sessions[1],
    id: "no-git",
    location: Known(Project(@workspace_types.ProjectId("notes"))),
  })
  let model = {
    ..base,
    cloud: {
      ..base.cloud,
      sessions,
      projects: [
        { id: first, name: "Core", },
        { id: second, name: "Core", },
        { id: @workspace_types.ProjectId("notes"), name: "Notes", },
        { id: empty, name: "New project", },
      ],
    },
  }
  let recent = []
  let (projects, loose) = model.cloud_sidebar_groups(recent~)
  assert_true(recent == model.cloud_chat_rows())
  assert_eq(projects.length(), 4)
  assert_eq(projects[0].label, "Core")
  assert_eq(projects[0].conversations.length(), 1)
  assert_eq(projects[1].label, "Notes")
  assert_eq(projects[2].label, "Core")
  assert_true(projects[0].id.key() != projects[2].id.key())
  assert_true(projects[3].conversations.is_empty())
  let row = projects[0].conversations[0]
  assert_eq(row.label, "Add binary search")
  assert_false(row.matches("wt-1"))
  assert_true({ ..row, label: "Notes on wt-1", }.matches("wt-1"))
  let (_, search, _) = model.session_search.update(Changed("binary search"), [])
  let matches = { ..model, session_search: search, }
    .sidebar_component_input()
    .search_results()
  assert_eq(matches.length(), 2)
  assert_true(matches.contains(row.id))
  assert_true(matches.contains(projects[2].conversations[0].id))
  let recent_row = recent[0].1
  let (_, editing) = update_msg(
    test_dispatch(),
    ConversationRenameRequested(
      id=recent_row.id,
      label=recent_row.label,
      scope=None,
    ),
    model,
  )
  assert_true(
    editing.conversation_rename is Some({ draft: "Add binary search", .. }),
  )
  assert_eq(loose.length(), 1)
  assert_eq(loose[0].1.label, "Weather today")
  let active = {
    ..model,
    selected_conversation: Some(
      CloudSelection(account="fixture-user", session="gh-1"),
    ),
  }
  let (_, inherited) = update(test_dispatch(), NewChatRequested, active)
  assert_true(inherited.cloud.draft_destination() == ExistingProject(first))
  let (_, draft) = update(
    test_dispatch(),
    NewCloudProjectChat("fixture-user", "p2"),
    model,
  )
  assert_true(draft.cloud.draft_destination() == ExistingProject(second))
  assert_true(draft.cloud.draft_github_resource() is None)
  let (_, stale) = update(
    test_dispatch(),
    NewCloudProjectChat("other", "p1"),
    draft,
  )
  assert_true(stale.cloud.draft_destination() == ExistingProject(second))
  let (_, independent) = start_independent_chat(test_dispatch(), draft)
  assert_true(independent.cloud.draft_destination() is Independent)
}

///|
test "signed-out unified sidebar omits the Cloud sign-in placeholder" {
  let signed_out = { ..work_after_cloud(), account: None, }
  let sections = signed_out.sidebar_component_input().sections
  assert_false(sections.any(section => section.id == "openseek.status"))
  assert_true(sections[0].entries[0] is @section.Project(_))
  let recent_model = {
    ..signed_out,
    display: { ..signed_out.display, work_sidebar_layout: RecentConversations, },
  }
  let recent_entries = recent_model.sidebar_component_input().sections[0].entries
  assert_false(recent_entries.any(entry => entry is @section.Placeholder(_)))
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
    location: Known(Standalone),
    github_resource: None,
    scheduled: false,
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
