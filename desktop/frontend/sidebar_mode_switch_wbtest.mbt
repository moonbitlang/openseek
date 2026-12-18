///|
fn work_after_cloud() -> Model raise {
  let model = integrated_cloud_model()
    .with_active_project(Some(@interop.ChannelId::Local.test_project()))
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
  let model = { ..base, cloud: { ..base.cloud, sessions, }, }
  let (repos, loose) = model.cloud_sidebar_groups()
  assert_eq(repos.length(), 1)
  assert_eq(repos[0].label, "moonbitlang/core")
  assert_eq(repos[0].conversations[0].label, "Add binary search")
  assert_true(loose is Some(_))
  assert_eq(loose.unwrap().conversations.length(), 1)
  assert_eq(loose.unwrap().conversations[0].label, "Weather today")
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
  let browse_entries = signed_out.sidebar_component_input().sections[0].entries
  assert_true(browse_entries.length() >= 2)
  assert_true(
    browse_entries[0] is @section.Placeholder({ id: "cloud-sign-in", .. }),
  )
  assert_true(browse_entries[1] is @section.Project(_))
  let recent_model = {
    ..signed_out,
    display: { ..signed_out.display, work_sidebar_layout: RecentConversations, },
  }
  let recent_entries = recent_model.sidebar_component_input().sections[0].entries
  assert_true(
    recent_entries[0] is @section.Placeholder({ id: "cloud-sign-in", .. }),
  )

  // Signing in replaces the top sign-in prompt in-place with Cloud conversation
  // groups ahead of local projects instead of burying Cloud groups at the bottom.
  let base_signed_in = work_after_cloud()
  let cloud_session : @cloud.Session = {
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
  let signed_in_entries = signed_in.sidebar_component_input().sections[0].entries
  assert_true(signed_in_entries.length() >= 2)
  assert_true(
    signed_in_entries[0]
    is @section.Project(
      { kind: @project.CloudGithub | @project.CloudChats, .. },
    ),
  )
  assert_true(
    signed_in_entries[signed_in_entries.length() - 1]
    is @section.Project({ kind: @project.Workspace, .. }),
  )
}
