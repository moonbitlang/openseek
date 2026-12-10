///|
test "management dialogs preserve the work destination" {
  let dispatch = test_dispatch()
  let initial = { ..test_model(), is_desktop: true, }
  let (_, initial) = update(dispatch, ToggleSidebar, initial)
  let (_, settings) = update(dispatch, OpenSetup, initial)
  let (_, skills) = update(dispatch, OpenSkills, settings)
  assert_true(settings.settings_open && settings.settings_section is General)
  assert_true(skills.skills_dialog_open)
  assert_true(skills.navigation == initial.navigation)
  let (_, conversation) = update(dispatch, CloseSkills, skills)
  assert_true(conversation.screen is Chat)
  assert_false(conversation.sidebar_tool_dialog_open())
  assert_eq(conversation.active_session, "desktop-test")
  let (_, home) = apply_browser_navigation(
    dispatch,
    { path: "/cloud", },
    initial,
  )
  let (_, rotated) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "desktop-test", }),
    home,
  )
  assert_true(rotated.cloud_selected() && rotated.cloud_identity() is None)
  assert_true(rotated.selected_conversation is None)
  let (_, rotated_again) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "desktop-test", }),
    home,
  )
  assert_true(rotated.navigation == rotated_again.navigation)
  assert_true(home.selected_conversation is None)
}

///|
test "deep link waits for successful catalogs and does not confuse failure with absence" {
  let dispatch = test_dispatch()
  let model = {
    ..test_model(),
    navigation: {
      ..AppNavigation::empty(),
      location: Some({ device: Some("local"), target: Session("missing"), }),
      phase: Waiting,
    },
  }
  let (_, waiting) = activate_navigation(dispatch, model)
  assert_true(waiting.navigation.phase is Waiting)
  let (_, failed) = activate_navigation(dispatch, {
    ..model,
    navigation: {
      ..model.navigation,
      sessions: Some(Err("offline")),
      archived: Some(Ok(())),
    },
  })
  assert_true(failed.navigation.phase is Failed("offline"))
  let (_, missing) = activate_navigation(dispatch, {
    ..model,
    navigation: {
      ..model.navigation,
      sessions: Some(Ok(())),
      archived: Some(Ok(())),
    },
  })
  assert_true(missing.navigation.phase is Missing)
  let model = {
    ..model,
    navigation: { ..model.navigation, sessions: Some(Ok(())), },
  }
  let dev = model.dev()
  let failure = ArchivedFailed(
    message="Archive unavailable",
    connection_generation=dev.connection_generation,
    request_generation=dev.archived_request_generation,
  )
  let (_, failed) = update_dev(dispatch, failure, model)
  let (_, repeated) = update_dev(dispatch, failure, model)
  assert_true(failed.navigation.phase is Failed("Archive unavailable"))
  assert_true(failed.navigation == repeated.navigation)
  assert_true(failed.dev().archived == model.dev().archived)
  for
    stale in [
      ArchivedFailed(
        message="Old request",
        connection_generation=dev.connection_generation,
        request_generation=dev.archived_request_generation - 1,
      ),
      ArchivedFailed(
        message="Old connection",
        connection_generation=dev.connection_generation - 1,
        request_generation=dev.archived_request_generation,
      ),
    ] {
    let (_, ignored) = update_dev(dispatch, stale, model)
    assert_true(ignored.navigation == model.navigation)
  }
}

///|
test "returning to a cached conversation fences a slower foreground read" {
  let dispatch = test_dispatch()
  let base = { ..test_model().with_listed(["second"]), is_desktop: true, }
  let base = {
    ..base,
    conversations: base.conversations.map(conv => {
      ..conv,
      task: "Retained draft",
    }),
  }
  let (_, base) = update(dispatch, ToggleSidebar, base)
  let (_, reading) = update(dispatch, OpenSession(Local, "second"), base)
  let (_, back) = update(dispatch, OpenSession(Local, "desktop-test"), reading)
  assert_eq(back.active_session, "desktop-test")
  assert_true(back.loading_conversation is None)
  let (_, settled) = update_dev(
    dispatch,
    SessionLoaded(
      session="second",
      items=[],
      watermark=0,
      goal=None,
      goal_markers=[],
      prediction=None,
      generation=1,
    ),
    back,
  )
  assert_eq(settled.active_session, "desktop-test")
  assert_true(settled.navigation.location == back.navigation.location)
}

///|
test "background rotations do not replace an explicit management destination" {
  let dispatch = test_dispatch()
  let (_, settings) = update(dispatch, OpenSetup, {
    ..test_model(),
    is_desktop: true,
  })
  let (_, late) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "late", }),
    settings,
  )
  assert_true(late.settings_open && late.settings_section is General)
}

///|
test "allocated drafts cannot overtake a newer navigation intent" {
  let dispatch = test_dispatch()
  let (_, settings) = update(dispatch, OpenSetup, {
    ..running_model(),
    is_desktop: true,
  })
  let (_, first) = update(dispatch, NewChat, settings)
  let first_revision = first.navigation.revision
  let (_, second) = update(dispatch, NewChat, first)
  let (_, stale) = update(
    dispatch,
    Navigation(
      SessionReady(
        { channel: Local, session: "stale", },
        revision=first_revision,
      ),
    ),
    second,
  )
  assert_true(stale.navigation == second.navigation)
  assert_true(stale.find_conversation(Local, "stale") is None)
}

///|
test "workspace drafts share one route per workspace and drop empty husks on leave" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_project()
  let other_workspace = @interop.ChannelId::Local.test_resource(
    "/other-project",
  )
  let base = {
    ..test_model().with_dev(dev => {
      ..dev.with_workspaces([workspace, other_workspace]),
      active_project: Some(workspace),
    }),
    is_desktop: true,
  }
  let (_, blank) = update(dispatch, ToggleSidebar, base)
  assert_true(
    blank.navigation.location is Some({ target: ChatDraft(path), .. }) &&
    path == workspace.path,
  )
  let (_, duplicate) = update(dispatch, NewChat, blank)
  assert_true(duplicate.navigation == blank.navigation)
  assert_eq(duplicate.active_session, blank.active_session)
  let identity : @composer.Identity = {
    owner: @interop.Host({ channel: Local, session: blank.active_session, }),
    archive_generation: 0,
  }
  let action = ComposerAction(
    @composer.DraftPresenceChanged(identity~, present=true, cleared_source=None),
  )
  let (_, draft) = update(dispatch, action, blank)
  let (_, repeated) = update(dispatch, action, blank)
  assert_true(draft.navigation == repeated.navigation)
  assert_true(draft.navigation.location == blank.navigation.location)
  // Re-triggering NewChat while on this workspace's draft reuses it in place.
  let (_, still_same) = update(dispatch, NewChat, draft)
  assert_eq(still_same.active_session, draft.active_session)
  assert_true(still_same.navigation == draft.navigation)
  // Switching to another workspace's draft keeps the first workspace's non-empty
  // draft in memory and addresses the second workspace separately.
  let (_, switching) = update(
    dispatch,
    NewChatIn(Local, Some(other_workspace)),
    draft,
  )
  let (_, other_draft) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "other-draft", }),
    switching,
  )
  assert_true(
    other_draft.navigation.location is Some({ target: ChatDraft(path), .. }) &&
    path == other_workspace.path,
  )
  assert_true(other_draft.find_conversation(Local, "desktop-test") is Some(_))
  // Returning to the first workspace reuses its draft without rotating.
  let (_, returned) = update(
    dispatch,
    NewChatIn(Local, Some(workspace)),
    other_draft,
  )
  assert_eq(returned.active_session, "desktop-test")
  assert_true(
    returned.navigation.location is Some({ target: ChatDraft(path), .. }) &&
    path == workspace.path,
  )
  // Clearing the draft keeps its workspace route on screen, and leaving drops
  // the empty husk instead of stranding an empty conversation in memory.
  let (_, cleared) = update(
    dispatch,
    ComposerAction(
      @composer.DraftPresenceChanged(
        identity~,
        present=false,
        cleared_source=None,
      ),
    ),
    returned,
  )
  assert_true(cleared.navigation.location == returned.navigation.location)
  assert_true(
    cleared.active_conversation() is Some(conv) && !conv.worth_keeping(),
  )
  let (_, left) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "other", }),
    cleared,
  )
  assert_true(left.find_conversation(Local, "desktop-test") is None)
}

///|
test "unknown workspace draft route falls back to the active workspace draft" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_project()
  let unknown : @routes.Location = {
    device: Some("local"),
    target: ChatDraft("/not-registered"),
  }
  let base = {
    ..test_model(),
    is_desktop: true,
    conversations: test_model().conversations.map(conv => {
      ..conv,
      task: "Keep existing input",
    }),
    navigation: {
      ..AppNavigation::empty(),
      location: Some(unknown),
      phase: Waiting,
    },
  }
  let (_, resolved) = activate_navigation(dispatch, base)
  assert_true(resolved.navigation.phase is Active)
  assert_true(
    resolved.navigation.location is Some({ target: ChatDraft(path), .. }) &&
    path == workspace.path,
  )
  assert_eq(resolved.active_session, "desktop-test")
  assert_true(
    resolved.active_conversation() is Some(conv) &&
    conv.task == "Keep existing input",
  )
}

///|
test "workspace draft route creates a fresh draft on reload when none is cached" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_project()
  let other = @interop.ChannelId::Local.test_resource("/other-project")
  let base = {
    ..test_model().with_dev(dev => {
      ..dev.with_workspaces([workspace, other]),
      active_project: Some(workspace),
    }),
    is_desktop: true,
    conversations: test_model().conversations.map(conv => {
      ..conv,
      task: "Keep workspace A draft",
    }),
    navigation: {
      ..AppNavigation::empty(),
      location: Some({ device: Some("local"), target: ChatDraft(other.path), }),
      phase: Waiting,
    },
  }
  let (_, pending) = activate_navigation(dispatch, base)
  assert_true(pending.navigation.phase is PreparingNew)
  assert_eq(pending.dev().active_project, Some(other))
  let (_, fresh) = update(
    dispatch,
    Navigation(
      SessionReady(
        { channel: Local, session: "fresh", },
        revision=pending.navigation.revision,
      ),
    ),
    pending,
  )
  assert_true(fresh.navigation.phase is Active)
  assert_true(
    fresh.navigation.location is Some({ target: ChatDraft(path), .. }) &&
    path == other.path,
  )
  assert_eq(fresh.active_session, "fresh")
  assert_true(fresh.active_conversation() is Some(conv) && conv.draft_empty())
  assert_true(
    fresh.find_conversation(Local, "desktop-test") is Some(conv) &&
    conv.task == "Keep workspace A draft",
  )
}

///|
test "blank draft addressing does not turn an explicit visit into replacement" {
  let observed : NavigationObservation = {
    location: Some({ device: Some("local"), target: ChatDraft("draft"), }),
    user_visit: false,
    session_rotated: false,
    explicit: false,
    repeat_visit: false,
    detached_draft: false,
    retired: [],
    promotion: None,
    durable: [],
  }
  let navigation = {
    ..AppNavigation::empty(),
    location: Some({ device: Some("local"), target: ChatNew, }),
  }
  assert_true(observed.addresses_blank(navigation))
  assert_true(observed.addresses_blank(navigation))
  assert_false({ ..observed, user_visit: true, }.addresses_blank(navigation))
  assert_false(
    { ..observed, session_rotated: true, }.addresses_blank(navigation),
  )
}

///|
test "startup rotation before project catalog arrives preserves requested draft route" {
  let dispatch = test_dispatch()
  let proj_a = @interop.ChannelId::Local.test_resource("/project-a")
  let proj_b = @interop.ChannelId::Local.test_resource("/project-b")
  let waiting = {
    ..test_model().with_dev(dev => {
      ..dev.with_workspaces([]),
      active_project: None,
      project_catalog: None,
    }),
    conversations: [],
    active_session: "",
    selected_conversation: None,
    navigation: {
      ..AppNavigation::empty(),
      location: Some({ device: Some("local"), target: ChatDraft(proj_b.path), }),
      phase: Waiting,
    },
  }
  // An early startup rotation before workspace.list returns must not overwrite
  // the requested project B draft route with ChatNew.
  let (_, after_rotation) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "early-startup", }),
    waiting,
  )
  assert_true(
    after_rotation.navigation.location is Some({ target: ChatDraft(path), .. }) &&
    path == proj_b.path,
  )
  assert_true(after_rotation.navigation.phase is Waiting)
  // Once the catalog arrives, activation targets project B instead of project A.
  let (_, loaded) = update_dev(
    dispatch,
    ProjectsLoaded(
      [proj_a, proj_b],
      connection_generation=0,
      request_generation=0,
      chat_root=None,
    ),
    after_rotation,
  )
  assert_true(
    loaded.navigation.location is Some({ target: ChatDraft(path), .. }) &&
    path == proj_b.path,
  )
  assert_eq(loaded.dev().active_project, Some(proj_b))
}

///|
test "background conversation start in the same workspace does not promote visible draft route" {
  let workspace = @interop.ChannelId::Local.test_project()
  let bg = empty_conversation(Local, "background-session", workspace)
  let previous = {
    ..test_model(),
    conversations: [test_conversation(), bg],
    active_session: "desktop-test",
    navigation: {
      ..AppNavigation::empty(),
      location: Some({
        device: Some("local"),
        target: ChatDraft(workspace.path),
      }),
      phase: Active,
    },
  }
  let next = previous.replace_conversation({
    ..bg,
    messages: [
      {
        kind: User(content=Content([Text("From another client")])),
        ts: None,
        sequence: Some(1),
      },
    ],
  })
  let observed = observe_navigation(
    FromDevice(Local, BridgeReady),
    previous,
    next,
  )
  assert_true(observed.durable.is_empty())
}

///|
test "rejected first prompt keeps its own session, worktree binding, and sidebar row" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_project()
  let starting = {
    ..test_conversation(),
    checkout_location: Worktree(project=workspace, name="wt-1"),
    run: Starting(submission_id="sub-1"),
    composer_draft_present: true,
    pending_prompt: Some({
      submission_id: "sub-1",
      draft: "First prompt",
      mentions: [],
      images: [],
    }),
  }
  let newer = {
    ..empty_conversation(Local, "desktop-newer", workspace),
    task: "Second draft",
    composer_draft_present: true,
  }
  let model = {
    ..test_model(),
    conversations: [starting, newer],
    active_session: starting.session_id,
    navigation: {
      ..AppNavigation::empty(),
      location: Some({
        device: Some("local"),
        target: Session(starting.session_id),
      }),
      phase: Active,
    },
  }
  let (_, rejected) = model.reject_start(
    dispatch,
    Local,
    starting.session_id,
    "sub-1",
    "host refused start",
  )
  guard rejected.find_conversation(Local, starting.session_id) is Some(kept) else {
    fail("expected rejected session to remain intact")
  }
  assert_true(kept.has_begun())
  assert_eq(kept.worktree_name(), Some("wt-1"))
  assert_eq(kept.task, "First prompt")
  assert_true(kept.composer_draft_present)
  // The newer workspace draft stays distinct and is the only draft returned.
  guard rejected.workspace_draft(Local, workspace) is Some(draft) else {
    fail("expected newer workspace draft")
  }
  assert_eq(draft.session_id, newer.session_id)
  assert_eq(draft.task, "Second draft")
  // The rejected session remains reachable in the sidebar and keeps its Session URL.
  let rows : Array[(RowStamp, @conversation.Input)] = []
  rejected.push_group_component_inputs(
    rows,
    rejected.dev(),
    workspace,
    listed=_ => false,
    archived=_ => false,
  )
  assert_true(rows.any(row => row.1.id().conversation() == starting.session_id))
  assert_false(rows.any(row => row.1.id().conversation() == newer.session_id))
  assert_true(
    rejected.navigation_location()
    is Some({ target: Session("desktop-test"), .. }),
  )
}

///|
test "StartUndelivered session is never reused as the workspace draft" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_project()
  let starting = {
    ..test_conversation(),
    run: Starting(submission_id="sub-1"),
    pending_prompt: Some({
      submission_id: "sub-1",
      draft: "Uncertain prompt",
      mentions: [],
      images: [],
    }),
  }
  let base = test_model().replace_conversation(starting)
  let (_, uncertain) = update_dev(
    dispatch,
    StartUndelivered(
      session=starting.session_id,
      submission_id="sub-1",
      message="lost reply",
    ),
    base,
  )
  assert_true(uncertain.workspace_draft(Local, workspace) is None)
  let (_, requested) = update(dispatch, NewChat, uncertain)
  assert_true(requested.navigation.new_chat_requested)
}

///|
test "NewChatIn clears a failed stored-session load covering the active draft" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_project()
  let draft = {
    ..test_conversation(),
    task: "Unsent work",
    composer_draft_present: true,
  }
  let failed_load = {
    ..test_model().replace_conversation(draft),
    active_session: draft.session_id,
    selected_conversation: Some(
      HostSelection({
        channel: Local,
        session: "stored-missing",
        workspace,
        record: LiveRecord,
      }),
    ),
    loading_conversation: None,
    conversation_load_failure: Some({
      target: {
        channel: Local,
        session: "stored-missing",
        workspace,
        record: LiveRecord,
      },
      message: "load failed",
    }),
    navigation: {
      ..AppNavigation::empty(),
      location: Some({
        device: Some("local"),
        target: Session("stored-missing"),
      }),
      phase: Active,
    },
  }
  let (_, recovered) = update(
    dispatch,
    NewChatIn(Local, Some(workspace)),
    failed_load,
  )
  assert_true(recovered.conversation_load_failure is None)
  assert_eq(recovered.active_session, draft.session_id)
  assert_true(
    recovered.conversation_selection().map(s => s.session) ==
    Some(draft.session_id),
  )
}

///|
test "finished shell command keeps its conversation in the sidebar when output is held" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_project()
  let base = test_model()
  let (_, submitted) = submit_shell_command(
    dispatch,
    base,
    base.active(),
    "moon test",
  )
  let shell_id = submitted.active().shell_commands[0].id
  let (_, finished) = shell_command_finished(
    dispatch,
    submitted,
    shell_id,
    Some(0),
    "ok",
    false,
  )
  assert_true(finished.active().has_begun())
  assert_true(finished.workspace_draft(Local, workspace) is None)
  let rows : Array[(RowStamp, @conversation.Input)] = []
  finished.push_group_component_inputs(
    rows,
    finished.dev(),
    workspace,
    listed=_ => false,
    archived=_ => false,
  )
  assert_true(rows.any(row => row.1.id().conversation() == "desktop-test"))
}

///|
test "pending feedback retains an otherwise empty draft until settled" {
  let dispatch = test_dispatch()
  let base = test_model()
  let identity : @composer.Identity = {
    owner: @interop.Host({ channel: Local, session: base.active_session, }),
    archive_generation: 0,
  }
  let (_, submitted) = base.submit_feedback(dispatch, identity, "req-1", "help")
  assert_true(submitted.active().worth_keeping())
  let (_, failed) = update(
    dispatch,
    ComposerCommandResult(
      @composer.FeedbackSettled(
        identity,
        "req-1",
        Err(Diagnostic("network error")),
      ),
    ),
    submitted,
  )
  assert_true(failed.active().pending_feedback is None)
  assert_true(failed.active().composer_draft_present)
  assert_true(failed.active().worth_keeping())
  let (_, succeeded) = update(
    dispatch,
    ComposerCommandResult(@composer.FeedbackSettled(identity, "req-1", Ok(()))),
    submitted,
  )
  assert_true(succeeded.active().pending_feedback is None)
  assert_false(succeeded.active().worth_keeping())
}

///|
test "relay device disappearing and returning re-resolves secondary workspace draft" {
  let dispatch = test_dispatch()
  let channel : @interop.ChannelId = Remote("d_on")
  let proj_a = channel.test_resource("/project-a")
  let proj_b = channel.test_resource("/project-b")
  let online = {
    ..console_test_model(),
    devices: [
      {
        ..empty_device_state(channel).with_workspaces([proj_a, proj_b]),
        bridge: Connected,
        project_catalog: Some(Ok(())),
        active_project: Some(proj_b),
      },
    ],
    focused: channel,
    conversations: [empty_conversation(channel, "draft-b", proj_b)],
    active_session: "draft-b",
    navigation: {
      ..AppNavigation::empty(),
      location: Some({ device: Some("d_on"), target: ChatDraft(proj_b.path), }),
      phase: Active,
    },
  }
  // Device disappears from roster: conversations drop and route enters Waiting.
  let (_, dropped) = apply_roster(dispatch, online, [])
  assert_true(dropped.navigation.phase is Waiting)
  assert_true(
    dropped.navigation.location is Some({ target: ChatDraft(path), .. }) &&
    path == proj_b.path,
  )
  // Device returns and an early startup rotation fires before catalog loads.
  let (_, returned) = apply_roster(dispatch, dropped, [
    { id: "d_on", name: "Host", hostname: Some("host"), online: true, },
  ])
  let (_, after_rotation) = update(
    dispatch,
    SessionRotated({ channel, session: "early-startup", }),
    returned,
  )
  assert_true(
    after_rotation.navigation.location is Some({ target: ChatDraft(path), .. }) &&
    path == proj_b.path,
  )
  assert_true(after_rotation.navigation.phase is Waiting)
}

///|
test "missing draft redirect ignores stale detached active_project without recursing" {
  let dispatch = test_dispatch()
  let detached = @interop.ChannelId::Local.test_resource("/detached")
  let surviving = @interop.ChannelId::Local.test_resource("/surviving")
  let with_surviving = {
    ..test_model().with_dev(dev => {
      ..dev.with_workspaces([surviving]),
      active_project: Some(detached),
    }),
    conversations: [],
    active_session: "",
    selected_conversation: None,
    navigation: {
      ..AppNavigation::empty(),
      location: Some({
        device: Some("local"),
        target: ChatDraft(detached.path),
      }),
      phase: Waiting,
    },
  }
  let (_, redirected) = activate_navigation(dispatch, with_surviving)
  assert_true(
    redirected.navigation.location is Some({ target: ChatDraft(path), .. }) &&
    path == surviving.path,
  )
  let with_none = {
    ..with_surviving.with_dev(dev => dev.with_workspaces([])),
    navigation: {
      ..AppNavigation::empty(),
      location: Some({
        device: Some("local"),
        target: ChatDraft(detached.path),
      }),
      phase: Waiting,
    },
  }
  let (_, onboarding) = activate_navigation(dispatch, with_none)
  assert_true(onboarding.navigation.location is Some({ target: ChatNew, .. }))
  assert_true(onboarding.navigation.phase is Active)
}

///|
test "detaching a draft's workspace reconciles the URL to the fallback session or ChatNew" {
  let dispatch = test_dispatch()
  let proj_a = @interop.ChannelId::Local.test_resource("/project-a")
  let proj_b = @interop.ChannelId::Local.test_resource("/project-b")
  let session_b : @transcript.SessionListItem = {
    id: "session-b",
    title: Some("B"),
    workspace: proj_b,
    workspace_name: proj_b.path,
    updated_at_ms: Some(10.0),
    model_settings: None,
    pull_requests: [],
  }
  let base = {
    ..test_model()
    .with_dev(dev => {
      ..dev.with_workspaces([proj_a, proj_b]),
      active_project: Some(proj_a),
      sessions: [session_b],
    })
    .replace_conversation({
      ..test_conversation(),
      checkout_location: Project(root=proj_a),
    }),
    navigation: {
      ..AppNavigation::empty(),
      location: Some({ device: Some("local"), target: ChatDraft(proj_a.path), }),
      phase: Active,
    },
  }
  let (_, fell_back) = update_dev(
    dispatch,
    ProjectsChanged([proj_b], chat_root=None),
    base,
  )
  assert_eq(fell_back.active_session, "session-b")
  assert_true(
    fell_back.navigation.location is Some({ target: Session("session-b"), .. }),
  )
  // Detaching the final project with no fallback sessions moves to ChatNew.
  let only_a = {
    ..base.with_dev(dev => { ..dev.with_workspaces([proj_a]), sessions: [], }),
  }
  let (_, emptied) = update_dev(
    dispatch,
    ProjectsChanged([], chat_root=None),
    only_a,
  )
  assert_true(emptied.navigation.location is Some({ target: ChatNew, .. }))
}

///|
fn deletion_key(session : String) -> ArchiveRecordKey {
  { session, workspace: @interop.ChannelId::Local.test_project(), }
}

///|
/// A page showing `shown` from `record`'s store, with `sessions` live and
/// `archived` rows listed in the fixture project.
fn deletion_model(
  shown : String,
  record~ : ConversationRecord = LiveRecord,
  sessions~ : Array[String] = [],
  archived~ : Array[String] = [],
  desktop~ : Bool = false,
) -> Model raise {
  let location : @routes.Location = {
    device: Some("local"),
    target: Session(shown),
  }
  {
    ..test_model()
    .replace_conversation({
      ..empty_conversation(
        @interop.ChannelId::Local,
        shown,
        @interop.ChannelId::Local.test_project(),
      ),
      record,
    })
    .with_dev(dev => {
      ..dev,
      sessions: sessions.map(placed_archived_item),
      archived: archived.map(placed_archived_item),
    }),
    is_desktop: desktop,
    active_session: shown,
    navigation: {
      ..AppNavigation::empty(),
      location: Some(location),
      phase: Active,
    },
  }
}

///|
/// Click Delete on `key`'s row and confirm the dialog. A live row first gets
/// the host's answer about what goes with it.
fn confirm_host_delete(
  model : Model,
  key : ArchiveRecordKey,
  record~ : ConversationRecord = LiveRecord,
) -> Model {
  let dispatch = test_dispatch()
  let (_, asked) = update(
    dispatch,
    DeleteSession(@interop.ChannelId::Local, key, record),
    model,
  )
  let staged = if record is LiveRecord {
    update_dev(dispatch, DeleteChecked(key~, checkout=None), asked).1
  } else {
    asked
  }
  update(dispatch, ConfirmDeleteSession, staged).1
}

///|
/// The host's `session.changed` deletion of `key`.
fn announce_deletion(model : Model, key : ArchiveRecordKey) -> Model {
  update_dev(
    test_dispatch(),
    SessionsChanged(change="deleted", key~, fresh_session=Some("fresh")),
    model,
  ).1
}

///|
fn shows_new_draft(model : Model) -> Bool {
  let workspace = @interop.ChannelId::Local.test_project().path
  model.navigation.location is Some({ target: ChatDraft(path), .. }) &&
  path == workspace &&
  model.navigation.phase is Active &&
  model.navigation_location() == model.navigation.location
}

///|
test "deleting the shown conversation from this page returns to a draft" {
  let dispatch = test_dispatch()
  let key = deletion_key("desktop-test")
  // The browser page and the desktop window share this navigation.
  for desktop in [false, true] {
    let live = deletion_model("desktop-test", sessions=[key.session], desktop~)
    let own = announce_deletion(confirm_host_delete(live, key), key)
    assert_true(shows_new_draft(own))
    assert_eq(own.active_session, "fresh")
    assert_true(own.active_conversation() is Some(conv) && conv.draft_empty())
  }
  // An archived delete is announced while the host commits it, usually
  // before its reply, which the announcement then makes stale.
  let archived = confirm_host_delete(
    deletion_model("desktop-test", record=ArchivedRecord, archived=[key.session]),
    key,
    record=ArchivedRecord,
  )
  let dev = archived.dev()
  let reply_at = request_generation => {
    ArchivedDeleted(
      key~,
      sessions=[key.session],
      items=[],
      connection_generation=dev.connection_generation,
      request_generation~,
      fresh_session="fresh",
    )
  }
  let reply = reply_at(dev.archived_request_generation)
  let announced = announce_deletion(archived, key)
  assert_true(shows_new_draft(announced))
  let (_, late) = update_dev(dispatch, reply, announced)
  assert_true(late.navigation == announced.navigation)
  // The reply can also arrive first.
  let (_, replied) = update_dev(dispatch, reply, archived)
  assert_true(shows_new_draft(replied))
  // A stale reply the update discards moves nothing.
  let stale = reply_at(dev.archived_request_generation - 1)
  assert_true(
    observe_navigation(on_home(stale), archived, archived).retired.is_empty(),
  )
}

///|
test "a deletion this page did not confirm keeps the unavailable target" {
  let dispatch = test_dispatch()
  let key = deletion_key("desktop-test")
  let base = deletion_model("desktop-test", sessions=[key.session])
  let kept = (model : Model) => {
    model.navigation.location == base.navigation.location
  }
  // Another client deletes it with no delete from this page, while this
  // page only asks what a delete would remove, or after this page's own
  // delete was refused.
  assert_true(kept(announce_deletion(base, key)))
  let (_, asked) = update(
    dispatch,
    DeleteSession(@interop.ChannelId::Local, key, LiveRecord),
    base,
  )
  assert_true(kept(announce_deletion(asked, key)))
  let (_, refused) = update_dev(
    dispatch,
    DeleteFailed("busy", deleting=Some(key)),
    confirm_host_delete(base, key),
  )
  assert_true(refused.deletes_in_flight.is_empty())
  assert_true(kept(announce_deletion(refused, key)))
  // The host deletes a family from one store only: a child archived apart
  // from its live parent is not part of the parent's delete.
  let parent = deletion_key("desktop-parent")
  let child = deletion_key("desktop-parent-sr-1")
  let apart = confirm_host_delete(
    deletion_model(
      child.session,
      record=ArchivedRecord,
      sessions=[parent.session],
      archived=[child.session],
    ),
    parent,
  )
  let elsewhere = announce_deletion(apart, child)
  assert_true(elsewhere.navigation.location == apart.navigation.location)
}

///|
test "each confirmed delete settles only itself" {
  let dispatch = test_dispatch()
  let key = deletion_key("desktop-test")
  let other = deletion_key("desktop-other")
  let base = deletion_model("desktop-test", sessions=[
    key.session,
    other.session,
  ])
  // A later click on another chat does not take over the confirmed delete.
  let (_, asked_other) = update(
    dispatch,
    DeleteSession(@interop.ChannelId::Local, other, LiveRecord),
    confirm_host_delete(base, key),
  )
  assert_true(shows_new_draft(announce_deletion(asked_other, key)))
  // Deleting the same chat twice: the first one's refusal ends only itself.
  let twice = confirm_host_delete(confirm_host_delete(base, key), key)
  assert_eq(twice.deletes_in_flight.length(), 2)
  let (_, refused) = update_dev(
    dispatch,
    DeleteFailed("busy", deleting=Some(key)),
    twice,
  )
  let own = announce_deletion(refused, key)
  assert_true(shows_new_draft(own))
  assert_true(own.deletes_in_flight.is_empty())
  // A delete the host stops ends that request and asks again.
  let (_, stopped) = update_dev(
    dispatch,
    DeleteStopped(key~, checkout={
      worktree: "wt-1",
      dirty_paths: [],
      dirty_path_count: 0,
    }),
    confirm_host_delete(base, key),
  )
  assert_true(stopped.deletes_in_flight.is_empty())
  assert_true(
    stopped.delete_confirm is Open(HostDelete({ key: k, .. })) && k == key,
  )
  // A refused check ends no delete and leaves the latest click's question
  // out, so its dialog still opens.
  let mut asked = base
  for clicked in [key, other, key] {
    asked = update(
        dispatch,
        DeleteSession(@interop.ChannelId::Local, clicked, LiveRecord),
        asked,
      ).1
  }
  let (_, late) = update_dev(
    dispatch,
    DeleteFailed("busy", deleting=None),
    asked,
  )
  let (_, staged) = update_dev(
    dispatch,
    DeleteChecked(key~, checkout=None),
    late,
  )
  assert_true(
    staged.delete_confirm is Open(HostDelete({ key: k, .. })) && k == key,
  )
}

///|
test "deleting a family from this page retires its shown descendant" {
  let dispatch = test_dispatch()
  let parent = deletion_key("desktop-parent")
  let child = deletion_key("desktop-parent-sr-1")
  // The child was opened from a transcript link before the catalog listed
  // it; the host still deletes it with its parent.
  let confirmed = confirm_host_delete(
    deletion_model(child.session, sessions=[parent.session]),
    parent,
  )
  // A catalog read can land after the host removed the records but before
  // it announces them, one descendant at a time before the parent.
  let dev = confirmed.dev()
  let (_, refreshed) = update_dev(
    dispatch,
    SessionsLoaded(
      [],
      connection_generation=dev.connection_generation,
      request_generation=dev.sessions_request_generation,
    ),
    confirmed,
  )
  let child_gone = announce_deletion(refreshed, child)
  assert_true(shows_new_draft(child_gone))
  let parent_gone = announce_deletion(child_gone, parent)
  assert_true(parent_gone.deletes_in_flight.is_empty())
  assert_true(parent_gone.navigation == child_gone.navigation)
  // Descent follows the `-sr-N` and `-sc-<token>` structure, not a textual
  // prefix.
  assert_true(
    is_family_descendant("desktop-parent-sc-0a1b2c3d-sr-1", "desktop-parent"),
  )
  assert_false(
    is_family_descendant("desktop-parent-sc-other", "desktop-parent"),
  )
  assert_true(
    is_family_descendant("desktop-parent-sr-1-sr-2", "desktop-parent"),
  )
  assert_false(
    is_family_descendant("desktop-parent-sr-other", "desktop-parent"),
  )
  assert_false(is_family_descendant("desktop-parent-copy", "desktop-parent"))
  assert_false(is_family_descendant("desktop-parent", "desktop-parent"))
}

///|
test "deleting a conversation from this page retires its shown side chat" {
  let parent = deletion_key("desktop-parent")
  let side_chat = deletion_key("desktop-parent-sc-0a1b2c3d")
  let confirmed = confirm_host_delete(
    deletion_model(side_chat.session, sessions=[
      parent.session,
      side_chat.session,
    ]),
    parent,
  )
  // The host deletes the side chat with its conversation: this page asked
  // for that, so it moves on to a new draft.
  let side_chat_gone = announce_deletion(confirmed, side_chat)
  assert_true(shows_new_draft(side_chat_gone))
  let parent_gone = announce_deletion(side_chat_gone, parent)
  assert_true(parent_gone.deletes_in_flight.is_empty())
}

///|
test "opening a settings entry preserves work navigation" {
  let model = { ..test_model(), is_desktop: true, }
  let (_, opened) = update(test_dispatch(), OpenSettingsAt(Engine), model)
  assert_true(opened.settings_open && opened.settings_section is Engine)
  assert_true(opened.screen == model.screen)
  assert_true(opened.navigation_location() == model.navigation_location())
}

///|
test "device-less data settings is a management dialog" {
  let model = test_model()
  let model = { ..model, console: { ..model.console, page_device: None, }, }
  let (_, opened) = update(test_dispatch(), OpenSettingsAt(Data), model)
  assert_true(opened.settings_open && opened.settings_section is Data)
  assert_true(opened.navigation_location() == model.navigation_location())
  let (_, closed) = update(test_dispatch(), CloseSettings, opened)
  assert_true(!closed.settings_open)
  assert_true(closed.screen == model.screen)
}
