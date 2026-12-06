///|
test "returning focus preserves browser geometry, annotation, and composer draft" {
  let dispatch = test_dispatch()
  let original = desktop_model()
  let original = original.replace_conversation({
    ..original.active(),
    task: "Keep this draft",
  })
  let (_, opened) = update(
    dispatch,
    ExternalLinkClicked("https://example.test"),
    original,
  )
  let (_, placed) = update(
    dispatch,
    Browser(PaneMeasured(rect={ x: 800, y: 100, width: 400, height: 600, })),
    opened,
  )
  let (_, selecting) = update(dispatch, Browser(Annotation(Start)), placed)
  let (_, blurred) = update(dispatch, WindowFocusChanged(false), selecting)
  let (_, focused) = update(dispatch, WindowFocusChanged(true), blurred)
  let (_, repeated) = update(dispatch, WindowFocusChanged(true), blurred)
  assert_true(focused == repeated)
  assert_true(focused.window_focused)
  assert_false(blurred.window_focused)
  assert_true(focused.browser_chrome == selecting.browser_chrome)
  assert_true(focused.browser_chrome.shown() == placed.browser_chrome.shown())
  assert_true(focused.browser_chrome.rect() == placed.browser_chrome.rect())
  assert_eq(focused.active().task, "Keep this draft")
}

///|
test "trajectory views open and reuse OpenSeek's built-in browser tab on HTTP bridge URLs" {
  let dispatch = test_dispatch()
  let original = desktop_model()
  let first_payload : @protocol.SessionTrajectoryPayload = {
    session: "s-run",
    workspace: "/work",
    title: "demo",
    archived: false,
    job_id: Some("bg-1"),
    job_started_at_ms: Some(100L),
  }
  let (_, opened) = update(
    dispatch,
    OpenTrajectoryBrowser(
      first_payload, "http://127.0.0.1:41234/#t=s-run&job=bg-1&start=100",
    ),
    original,
  )
  assert_true(opened.right_panel_open)
  guard @dock.active_browser(opened.dock_state()) is Some(tab_id) else {
    fail("expected built-in browser tab to open")
  }
  guard @preview.page(opened.preview, tab_id) is Some(page) else {
    fail("expected preview page state")
  }
  assert_eq(
    page.url,
    Some("http://127.0.0.1:41234/#t=s-run&job=bg-1&start=100"),
  )
  let second_payload : @protocol.SessionTrajectoryPayload = {
    ..first_payload,
    job_id: None,
    job_started_at_ms: None,
  }
  let (_, reused) = update(
    dispatch,
    OpenTrajectoryBrowser(second_payload, "http://127.0.0.1:41235/"),
    opened,
  )
  assert_eq(@dock.active_browser(reused.dock_state()), Some(tab_id))
  guard @preview.page(reused.preview, tab_id) is Some(updated_page) else {
    fail("expected reused preview page state")
  }
  assert_eq(updated_page.url, Some("http://127.0.0.1:41235/#t=s-run"))

  // Opening an https:// trajectory URL for the same session reuses the same tab.
  let (_, https_reused) = update(
    dispatch,
    OpenTrajectoryBrowser(second_payload, "https://bridge.example/"),
    reused,
  )
  assert_eq(@dock.active_browser(https_reused.dock_state()), Some(tab_id))

  // A different session (and prefix-colliding `s-run-2`) must open separate tabs.
  let other_payload = { ..first_payload, session: "s-run-2", }
  let (_, other_opened) = update(
    dispatch,
    OpenTrajectoryBrowser(other_payload, "https://bridge.example/"),
    https_reused,
  )
  guard @dock.active_browser(other_opened.dock_state()) is Some(other_tab_id) else {
    fail("expected second browser tab to open")
  }
  assert_true(other_tab_id != tab_id)
}

///|
test "sidebar trajectory dispatch passes normalized resource path instead of openseek URI" {
  let emitted : Array[Msg] = []
  let dispatch : @cmd.Emit[Msg] = Emit(msg => {
    emitted.push(msg)
    @cmd.none
  })
  let id = @conversation.Id(
    source=@conversation.OpenSeekLive,
    channel=@interop.ChannelId::Local.uri_authority(),
    conversation="chat-1",
    root="/work/project/../xiangshan-wave",
  )
  ignore(SidebarDispatcher::{ emit: dispatch, }.conversation_trajectory(id))
  guard emitted is [OpenSessionTrajectory(Local, payload)] else {
    fail("expected OpenSessionTrajectory for local conversation")
  }
  assert_eq(payload.session, "chat-1")
  assert_eq(payload.workspace, "/work/xiangshan-wave")
  assert_false(payload.archived)
}

///|
test "open trajectory browser opens loopback HTTP URL and reuses existing tab" {
  let dispatch = test_dispatch()
  let original = desktop_model()
  let first_payload : @protocol.SessionTrajectoryPayload = {
    session: "s-run",
    workspace: "/work/repo",
    title: "Run",
    archived: false,
    job_id: Some("bg-1"),
    job_started_at_ms: Some(100L),
  }
  let (_, opened) = update(
    dispatch,
    OpenTrajectoryBrowser(first_payload, "http://127.0.0.1:51234/"),
    original,
  )
  guard @dock.active_browser(opened.dock_state()) is Some(tab_id) else {
    fail("expected built-in browser tab to open")
  }
  guard @preview.page(opened.preview, tab_id) is Some(page) else {
    fail("expected preview page state")
  }
  assert_eq(
    page.url,
    Some("http://127.0.0.1:51234/#t=s-run&job=bg-1&start=100"),
  )
  let second_payload : @protocol.SessionTrajectoryPayload = {
    ..first_payload,
    job_id: None,
    job_started_at_ms: None,
  }
  let (_, reused) = update(
    dispatch,
    OpenTrajectoryBrowser(second_payload, "http://127.0.0.1:51234/"),
    opened,
  )
  assert_eq(@dock.active_browser(reused.dock_state()), Some(tab_id))
  guard @preview.page(reused.preview, tab_id) is Some(updated_page) else {
    fail("expected reused preview page state")
  }
  assert_eq(updated_page.url, Some("http://127.0.0.1:51234/#t=s-run"))
}

///|
test "browser job request switches to Jobs dock and focuses the named job" {
  let dispatch = test_dispatch()
  let original = begun_model()
  let session = original.active_session
  let (_, updated) = update(
    dispatch,
    BrowserJobRequested(session~, job="bg-1", generation="gen-1"),
    original,
  )
  assert_true(updated.right_panel_open)
  assert_true(updated.dock_state().active is Some(Jobs))
  assert_true(updated.jobs.history_expanded)
  assert_eq(updated.jobs.selected, Some(("gen-1", "bg-1")))
}

///|
test "/trace slash command advertises on local conversations and dispatches trajectory open" {
  let local_model = desktop_model()
  assert_true(
    local_model.composer_input().slash_commands
    .iter()
    .any(cmd => cmd.command == "trace"),
  )
  let seeded = local_model.replace_conversation({
    ..local_model.active(),
    task: "/trace",
  })
  guard trace_trajectory_payload(seeded) is Some(payload) else {
    fail("expected trace_trajectory_payload for local conversation")
  }
  assert_eq(payload.session, seeded.active().export_source("").session)
  assert_eq(payload.job_id, None)
  let (_, after_local) = run_slash_command(test_dispatch(), seeded, "trace")
  assert_eq(after_local.active().task, "")

  // Cloud conversations must not advertise or dispatch /trace, and remote device
  // conversations must reject /trace without clearing their composer draft.
  let cloud = integrated_cloud_model()
  assert_false(
    cloud.composer_input().slash_commands
    .iter()
    .any(cmd => cmd.command == "trace"),
  )
  assert_true(trace_trajectory_payload(cloud) is None)
  let (_, after_cloud) = run_slash_command(test_dispatch(), cloud, "trace")
  assert_eq(after_cloud.active_session, cloud.active_session)

  let remote_channel = @interop.ChannelId::Remote("device-1")
  let remote_conv = {
    ..seeded.active(),
    device: remote_channel,
    task: "/trace",
  }
  let remote_model = {
    ..seeded,
    focused: remote_channel,
    conversations: [remote_conv],
  }
  assert_false(
    remote_model.composer_input().slash_commands
    .iter()
    .any(cmd => cmd.command == "trace"),
  )
  assert_true(trace_trajectory_payload(remote_model) is None)
  let (_, after_remote) = run_slash_command(
    test_dispatch(),
    remote_model,
    "trace",
  )
  assert_eq(after_remote.active().task, "/trace")
}

///|
test "subagent BrowserJobRequested preserves Trajectory tab and View timeline returns directly" {
  let dispatch = test_dispatch()
  let original = { ..begun_model(), is_desktop: true, }
  let payload : @protocol.SessionTrajectoryPayload = {
    session: original.active_session,
    workspace: "/work/repo",
    title: "Run",
    archived: false,
    job_id: None,
    job_started_at_ms: None,
  }
  let (_, with_traj) = update(
    dispatch,
    OpenTrajectoryBrowser(payload, "http://127.0.0.1:51234/"),
    original,
  )
  guard @dock.active_browser(with_traj.dock_state()) is Some(traj_tab_id) else {
    fail("expected trajectory browser tab")
  }
  let (_, jumped) = update(
    dispatch,
    BrowserJobRequested(
      session="child-subagent-uuid",
      job="bg-sub",
      generation="gen-sub",
    ),
    with_traj,
  )
  // Stays anchored in the current dock so the Trajectory tab remains visible in the tab bar.
  assert_eq(jumped.active_session, original.active_session)
  assert_true(jumped.dock_state().active is Some(Jobs))
  assert_true(
    jumped.dock_state().tabs
    .iter()
    .any(tab => tab is Browser(id~) && id == traj_tab_id),
  )
  assert_true(
    jumped.jobs_owner() is Some(Host(_, scope)) &&
    scope.session == "child-subagent-uuid",
  )

  // Clicking header View timeline returns directly to the open Trajectory browser tab.
  let (_, returned) = update(dispatch, Jobs(OpenTrajectory(None, None)), jumped)
  assert_eq(@dock.active_browser(returned.dock_state()), Some(traj_tab_id))
  assert_true(returned.jobs_scope_override is None)
}

///|
test "BrowserJobRequested on unbegun chat resolves sidebar session scope instead of None" {
  let dispatch = test_dispatch()
  let original = desktop_model()
  assert_false(original.active().has_begun())
  let dev = original.device_state(Local).unwrap()
  let workspace = @resource.of_path(Local, "/work/other-repo").unwrap()
  let sidebar_item : @transcript.SessionListItem = {
    id: "sess-from-sidebar",
    title: Some("Sidebar run"),
    workspace,
    workspace_name: "other-repo",
    updated_at_ms: Some(20.0),
    model_settings: None,
    pull_requests: [],
  }
  let seeded = original.replace_device({ ..dev, archived: [sidebar_item], })
  let (_, jumped) = update(
    dispatch,
    BrowserJobRequested(
      session="sess-from-sidebar",
      job="bg-1",
      generation="gen-1",
    ),
    seeded,
  )
  assert_true(jumped.dock_state().active is Some(Jobs))
  assert_true(jumped.jobs.listing)
  assert_eq(jumped.jobs.selected, Some(("gen-1", "bg-1")))
  guard jumped.jobs_owner() is Some(Host(Local, scope)) else {
    fail("expected resolved Host JobsScope on unbegun chat")
  }
  assert_eq(scope.session, "sess-from-sidebar")
  assert_eq(scope.workspace, Some("/work/other-repo"))
  assert_true(scope.archived)
}
