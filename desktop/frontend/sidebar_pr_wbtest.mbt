///|
fn sidebar_pr_fixture(
  number : Int32,
  state : String,
  draft~ : Bool = false,
) -> @protocol.GitPullRequest {
  {
    number,
    title: "PR #\{number}",
    state,
    draft,
    url: "https://github.com/moonbitlang/openseek/pull/\{number}",
    base: "main",
    additions: 1,
    deletions: 0,
    changed_files: 1,
    checks: None,
  }
}

///|
fn sidebar_pr_item(
  id : String,
  pull_requests : Array[String],
) -> @transcript.SessionListItem {
  {
    id,
    title: Some("Session \{id}"),
    workspace: @interop.ChannelId::Local.test_project(),
    workspace_name: "work",
    updated_at_ms: Some(1.0),
    model_settings: None,
    pull_requests,
  }
}

///|
test "sidebar PR badges aggregate multi-PR state by priority and show unknown until summarized" {
  let dispatch = test_dispatch()
  let pr_open = "https://github.com/moonbitlang/openseek/pull/101"
  let pr_draft = "https://github.com/moonbitlang/openseek/pull/102"
  let pr_merged = "https://github.com/moonbitlang/openseek/pull/103"
  let pr_closed = "https://github.com/moonbitlang/openseek/pull/104"
  let items = [
    sidebar_pr_item("s-none", []),
    sidebar_pr_item("s-merged-3", [pr_merged, pr_closed]),
    sidebar_pr_item("s-open-wins", [pr_merged, pr_open, pr_draft]),
    sidebar_pr_item("s-draft-wins", [pr_merged, pr_draft]),
    sidebar_pr_item("s-closed", [pr_closed]),
  ]
  let (_, loaded) = update_dev(
    dispatch,
    SessionsLoaded(items, connection_generation=0, request_generation=0),
    test_model(),
  )
  assert_true(loaded.sidebar_pull_request_badge(Local, "s-none") is None)
  // Before GitHub responds, sessions with PRs show an Unknown badge with the attached count.
  assert_eq(
    loaded
    .sidebar_pull_request_badge(Local, "s-open-wins")
    .map(b => (b.tone, b.count)),
    Some((@conversation.Unknown, 3)),
  )
  let summaries : Map[String, @protocol.GitPullRequest] = Map([
    (pr_open, sidebar_pr_fixture(101, "open")),
    (pr_draft, sidebar_pr_fixture(102, "open", draft=true)),
    (pr_merged, sidebar_pr_fixture(103, "merged")),
    (pr_closed, sidebar_pr_fixture(104, "closed")),
  ])
  let (_, summarized) = update(
    dispatch,
    Changes(BatchSummarized(None, Ok({ pull_requests: summaries, }))),
    loaded,
  )
  assert_eq(
    summarized
    .sidebar_pull_request_badge(Local, "s-open-wins")
    .map(b => (b.tone, b.count)),
    Some((@conversation.Open, 3)),
  )
  assert_eq(
    summarized
    .sidebar_pull_request_badge(Local, "s-draft-wins")
    .map(b => (b.tone, b.count)),
    Some((@conversation.Draft, 2)),
  )
  assert_eq(
    summarized
    .sidebar_pull_request_badge(Local, "s-merged-3")
    .map(b => (b.tone, b.count)),
    Some((@conversation.Merged, 2)),
  )
  assert_eq(
    summarized
    .sidebar_pull_request_badge(Local, "s-closed")
    .map(b => (b.tone, b.count)),
    Some((@conversation.Closed, 1)),
  )
}

///|
test "synced artifact changes update a sidebar row live and ignore branch-only attachments" {
  let dispatch = test_dispatch()
  let pr_url = "https://github.com/moonbitlang/openseek/pull/205"
  let items = [sidebar_pr_item("s-live", [])]
  let (_, loaded) = update_dev(
    dispatch,
    SessionsLoaded(items, connection_generation=0, request_generation=0),
    test_model(),
  )
  assert_true(loaded.sidebar_pull_request_badge(Local, "s-live") is None)
  let mixed : @protocol.SessionArtifacts = @json.from_json({
    "artifacts": [
      {
        "type": "branch",
        "url": "https://github.com/moonbitlang/openseek/tree/topic",
      },
      { "type": "pull_request", "url": pr_url },
    ],
  }) catch {
    error => abort(error.to_string())
  }
  let (_, synced) = update_dev(
    dispatch,
    SessionArtifactsSynced(session="s-live", Ok(mixed)),
    loaded,
  )
  assert_eq(
    synced
    .sidebar_pull_request_badge(Local, "s-live")
    .map(b => (b.tone, b.count)),
    Some((@conversation.Unknown, 1)),
  )
  let (_, resolved) = update(
    dispatch,
    Changes(
      BatchSummarized(
        None,
        Ok({
          pull_requests: Map([(pr_url, sidebar_pr_fixture(205, "merged"))]),
        }),
      ),
    ),
    synced,
  )
  assert_eq(
    resolved
    .sidebar_pull_request_badge(Local, "s-live")
    .map(b => (b.tone, b.count)),
    Some((@conversation.Merged, 1)),
  )
  // Removing all PRs clears the badge immediately.
  let (_, cleared) = update_dev(
    dispatch,
    SessionArtifactsSynced(
      session="s-live",
      Ok(@protocol.SessionArtifacts::empty()),
    ),
    resolved,
  )
  assert_true(cleared.sidebar_pull_request_badge(Local, "s-live") is None)
}

///|
test "session_component_input wires PR badge for conversations" {
  let dispatch = test_dispatch()
  let pr_url = "https://github.com/moonbitlang/openseek/pull/301"
  let items = [sidebar_pr_item("s-main", [pr_url])]
  let (_, loaded) = update_dev(
    dispatch,
    SessionsLoaded(items, connection_generation=0, request_generation=0),
    test_model(),
  )
  let (_, summarized) = update(
    dispatch,
    Changes(
      BatchSummarized(
        None,
        Ok({ pull_requests: Map([(pr_url, sidebar_pr_fixture(301, "open"))]), }),
      ),
    ),
    loaded,
  )
  let row = session_component_input(summarized, Local, "s-main", "Main chat")
  assert_eq(
    row.pull_request.map(b => (b.tone, b.count)),
    Some((@conversation.Open, 1)),
  )
}

///|
test "Cloud sidebar PR summaries stay scoped to their owning session and command name" {
  assert_eq(
    @commands.github_pull_request_summaries.name(),
    "github.pull_request_summaries",
  )
  let dispatch = test_dispatch()
  let pr_url = "https://github.com/moonbitlang/openseek/pull/401"
  let base = integrated_cloud_model()
  let cloud_a : @cloud.Session = {
    ..base.cloud.sessions[0],
    id: "cloud-a",
    pull_requests: [pr_url],
  }
  let cloud_b : @cloud.Session = {
    ..cloud_a,
    id: "cloud-b",
    title: Some("Other cloud"),
  }
  let (_, loaded) = update_dev(
    dispatch,
    SessionsLoaded(
      [sidebar_pr_item("s-local", [pr_url])],
      connection_generation=0,
      request_generation=0,
    ),
    { ..base, cloud: { ..base.cloud, sessions: [cloud_a, cloud_b], }, },
  )
  fn cloud_badge(
    model : Model,
    session : String,
  ) -> (@conversation.PullRequestTone, Int32)? {
    for entry in model.cloud_chat_rows() {
      if entry.1.id.conversation() == session {
        return entry.1.pull_request.map(b => (b.tone, b.count))
      }
    }
    None
  }
  assert_eq(cloud_badge(loaded, "cloud-a"), Some((@conversation.Unknown, 1)))
  assert_eq(cloud_badge(loaded, "cloud-b"), Some((@conversation.Unknown, 1)))
  assert_eq(
    loaded
    .sidebar_pull_request_badge(Local, "s-local")
    .map(b => (b.tone, b.count)),
    Some((@conversation.Unknown, 1)),
  )
  let (_, summarized_a) = update(
    dispatch,
    Changes(
      BatchSummarized(
        Some(@interop.Cloud(account="fixture-user", session="cloud-a")),
        Ok({
          pull_requests: Map([(pr_url, sidebar_pr_fixture(401, "merged"))]),
        }),
      ),
    ),
    loaded,
  )
  assert_eq(
    cloud_badge(summarized_a, "cloud-a"),
    Some((@conversation.Merged, 1)),
  )
  assert_eq(
    cloud_badge(summarized_a, "cloud-b"),
    Some((@conversation.Unknown, 1)),
  )
  assert_eq(
    summarized_a
    .sidebar_pull_request_badge(Local, "s-local")
    .map(b => (b.tone, b.count)),
    Some((@conversation.Unknown, 1)),
  )
  let (_, summarized_b) = update(
    dispatch,
    Changes(
      BatchSummarized(
        Some(@interop.Cloud(account="fixture-user", session="cloud-b")),
        Ok({ pull_requests: Map([(pr_url, sidebar_pr_fixture(401, "open"))]), }),
      ),
    ),
    summarized_a,
  )
  assert_eq(
    cloud_badge(summarized_b, "cloud-a"),
    Some((@conversation.Merged, 1)),
  )
  assert_eq(cloud_badge(summarized_b, "cloud-b"), Some((@conversation.Open, 1)))
}

///|
test "host_session_rows resolves PR badges from items and overrides without fallback scans" {
  let dispatch = test_dispatch()
  let pr_item = "https://github.com/moonbitlang/openseek/pull/501"
  let pr_override = "https://github.com/moonbitlang/openseek/pull/502"
  let items = [
    sidebar_pr_item("s-from-item", [pr_item]),
    sidebar_pr_item("s-overridden", [pr_item]),
    sidebar_pr_item("s-cleared", [pr_item]),
    sidebar_pr_item("s-empty", []),
  ]
  let (_, loaded) = update_dev(
    dispatch,
    SessionsLoaded(items, connection_generation=0, request_generation=0),
    test_model(),
  )
  let overridden = loaded.with_dev(dev => {
    ..dev,
    session_pull_requests: Map([
      ("s-overridden", [pr_override]),
      ("s-cleared", []),
    ]),
  })
  let (_, summarized) = update(
    dispatch,
    Changes(
      BatchSummarized(
        None,
        Ok({
          pull_requests: Map([
            (pr_item, sidebar_pr_fixture(501, "merged")),
            (pr_override, sidebar_pr_fixture(502, "open")),
          ]),
        }),
      ),
    ),
    overridden,
  )
  let project = sidebar_project_for_test(summarized)
  fn badge_for(id : String) -> (@conversation.PullRequestTone, Int32)? {
    for row in project.conversations {
      if row.id.conversation() == id {
        return row.pull_request.map(b => (b.tone, b.count))
      }
    }
    None
  }
  assert_eq(badge_for("s-from-item"), Some((@conversation.Merged, 1)))
  assert_eq(badge_for("s-overridden"), Some((@conversation.Open, 1)))
  assert_eq(badge_for("s-cleared"), None)
  assert_eq(badge_for("s-empty"), None)
}

///|
test "host_location_indexed matches host_location across worktree, project, and independent stores" {
  let project = @interop.ChannelId::Local.test_project()
  let independent = @common.Uri::file("/chats")
  let wt_rows : Array[WorktreeRow] = [
    {
      name: "wt-first",
      sessions: ["s-wt", "s-dup"],
      path: None,
      present: true,
    },
    { name: "wt-second", sessions: ["s-dup"], path: None, present: true, },
  ]
  let base = test_model().with_dev(dev => {
    let dev = dev.with_worktrees(project, wt_rows, generation=1)
    { ..dev, conversation_workspace: Some(independent), }
  })
  let dev = base.dev()
  let worktree_names = dev.worktree_name_index()
  for session in ["s-wt", "s-dup", "s-plain"] {
    assert_eq(
      host_location_indexed(dev, worktree_names, session, project, None),
      base.host_location(Local, session, project, None),
    )
  }
  assert_eq(
    host_location_indexed(dev, worktree_names, "s-wt", project, None).worktree_name(),
    Some("wt-first"),
  )
  assert_eq(
    host_location_indexed(dev, worktree_names, "s-dup", project, None).worktree_name(),
    Some("wt-first"),
  )
  assert_eq(
    host_location_indexed(dev, worktree_names, "s-plain", project, None).worktree_name(),
    None,
  )
  assert_eq(
    host_location_indexed(dev, worktree_names, "s-ind", independent, None),
    base.host_location(Local, "s-ind", independent, None),
  )
  assert_true(
    host_location_indexed(dev, worktree_names, "s-ind", independent, None).is_independent(),
  )
  // An open conversation with a local worktree binding preserves it even when
  // the registry has no entry for that session.
  let open_wt : Conversation = {
    ..base.active(),
    session_id: "s-local-wt",
    checkout: worktree_checkout(project, "wt-pending"),
  }
  assert_eq(
    host_location_indexed(
      dev,
      worktree_names,
      "s-local-wt",
      project,
      Some(open_wt),
    ),
    base.host_location(Local, "s-local-wt", project, Some(open_wt)),
  )
}
