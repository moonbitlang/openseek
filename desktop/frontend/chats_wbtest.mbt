///|
fn Model::archive_groups_for_test(
  self : Model,
  cloud_rows~ : Array[@conversation.Input] = [],
) -> Array[@archived_chats.Group] {
  archived_groups(
    self.devices.filter_map(Device::archive),
    self.focused,
    self.is_desktop,
    cloud_rows,
    self.locale,
  )
}

///|
test "archived families appear as one project row" {
  let archived_model = test_model().with_dev(dev => {
    ..dev,
    archived: [archived_item("chat"), archived_item("chat-sr-1")],
  })
  // The archived family is one row on the archived page, filed under the
  // project its record belongs to.
  guard archived_model.archive_groups_for_test()
    is [{ kind: Project(_), rows: [archived], }] else {
    fail("expected one archived parent conversation")
  }
  assert_eq(archived.id().conversation(), "chat")
  assert_true(
    archived.trailing is [@conversation.Restore(_), @conversation.Delete(_)],
  )
}

///|
test "Chats exclude retired local history and user named workspaces remain projects" {
  let channel = @interop.ChannelId::Local
  let root = channel.test_resource("/app-data/workspaces")
  let managed = channel.test_resource("/app-data/workspaces/Unnamed workspace")
  let named = channel.test_resource("/user/Unnamed workspace")
  let prefix_sibling = channel.test_resource(
    "/app-data/workspaces-other/project",
  )
  let model = test_model().with_dev(dev => {
    ..dev.with_workspaces([named, managed, prefix_sibling]),
    chat_root: Some(Ok(root)),
    active_store: Some(managed),
    archived: [
      {
        id: "archived-local",
        title: Some("Archived local chat"),
        workspace: managed,
        workspace_name: "Unnamed workspace",
        updated_at_ms: Some(1),
        model_settings: None,
        pull_requests: [],
      },
    ],
  })
  let model = model.replace_conversation({
    ..model.active(),
    checkout: project_checkout(managed),
  })
  assert_true(model.dev().is_chat_workspace(managed))
  assert_true(!model.dev().is_chat_workspace(named))
  assert_true(!model.dev().is_chat_workspace(prefix_sibling))
  let work_roots = model
    .work_overview_entries(model.dev())
    .filter_map(entry => {
      match entry {
        @section.Project(project) => Some(project.id.root())
        _ => None
      }
    })
  assert_eq(work_roots, [named.path, prefix_sibling.path])
  assert_true(model.archive_groups_for_test().is_empty())
}

///|
test "stale workspace snapshots cannot move Chats back into Projects" {
  let dispatch = test_dispatch()
  let root = @interop.ChannelId::Local.test_resource("/app-data/workspaces")
  let chat = @interop.ChannelId::Local.test_resource("/app-data/workspaces/one")
  let (_, changed) = update_dev(
    dispatch,
    ProjectsChanged([Workspace(chat)], chat_root=Some(Ok(root))),
    test_model(),
  )
  let (_, stale) = update_dev(
    dispatch,
    ProjectsLoaded(
      [Workspace(chat)],
      missing=[],
      conversation_workspace=None,
      chat_root=None,
      connection_generation=0,
      request_generation=0,
    ),
    changed,
  )
  assert_eq(stale.dev().chat_root, Some(Ok(root)))
}

///|
test "failed chat metadata preserves ordinary project snapshots and reports its own error" {
  let dispatch = test_dispatch()
  let project = @interop.ChannelId::Local.test_resource("/user/project")
  let (_, loaded) = update_dev(
    dispatch,
    ProjectsLoaded(
      [Workspace(project)],
      missing=[],
      conversation_workspace=None,
      chat_root=Some(Err("permission denied")),
      connection_generation=0,
      request_generation=0,
    ),
    test_model(),
  )
  assert_eq(loaded.dev().workspace_uris(), [project])
  assert_true(
    loaded.sidebar_component_input().notices.contains(
      "Chats storage unavailable: permission denied",
    ),
  )
  let added = @interop.ChannelId::Local.test_resource("/user/added")
  let (_, changed) = update_dev(
    dispatch,
    ProjectsChanged(
      [Workspace(project), Workspace(added)],
      chat_root=Some(Err("permission denied")),
    ),
    loaded,
  )
  assert_eq(changed.dev().workspace_uris(), [project, added])
  let (_, removed) = update_dev(
    dispatch,
    ProjectsChanged(
      [Workspace(added)],
      chat_root=Some(Err("permission denied")),
    ),
    changed,
  )
  assert_eq(removed.dev().workspace_uris(), [added])
  let (_, recovered) = update_dev(
    dispatch,
    ProjectsChanged(
      [Workspace(added)],
      chat_root=Some(
        Ok(@interop.ChannelId::Local.test_resource("/app-data/workspaces")),
      ),
    ),
    removed,
  )
  assert_true(recovered.sidebar_component_input().notices.is_empty())
}

///|
test "Host catalogs retain project history and exclude retired standalone history" {
  let dispatch = test_dispatch()
  let channel = @interop.ChannelId::Local
  let project = channel.test_project()
  let root = channel.test_resource("/app-data/workspaces")
  let retired = channel.test_resource("/app-data/workspaces/old")
  let (_, model) = update_dev(
    dispatch,
    ProjectsChanged(
      [Workspace(project), Workspace(retired)],
      chat_root=Some(Ok(root)),
    ),
    test_model(),
  )
  assert_eq(model.dev().workspace_uris(), [project])
  let ordinary : @transcript.SessionListItem = {
    id: "project-live",
    title: Some("Project history"),
    workspace: project,
    workspace_name: "project",
    updated_at_ms: None,
    model_settings: None,
    pull_requests: [],
  }
  let old = { ..ordinary, id: "retired-live", workspace: retired, }
  let (_, model) = update_dev(
    dispatch,
    SessionsLoaded(
      [ordinary, old],
      connection_generation=model.dev().connection_generation,
      request_generation=model.dev().sessions_request_generation,
    ),
    model,
  )
  assert_eq(model.dev().sessions.map(item => item.id), [ordinary.id])
  let archived = { ..ordinary, id: "project-archived", }
  let (_, model) = update_dev(
    dispatch,
    ArchivedLoaded(
      [archived, { ..old, id: "retired-archived", }],
      connection_generation=model.dev().connection_generation,
      request_generation=model.dev().archived_request_generation,
      fresh_session="archive-fallback",
    ),
    model,
  )
  assert_eq(model.dev().archived.map(item => item.id), [archived.id])
  assert_true(
    model.archive_groups_for_test()
    is [{ kind: Project(_), rows: [{ id, .. }], }] &&
    id.conversation() == archived.id,
  )
}

///|
test "restoring a Host session waits for workspace classification and reports its failure" {
  let model = {
    ..test_model().with_dev(dev => { ..dev, project_catalog: None, }),
    selected_conversation: None,
    loading_conversation: None,
    navigation: {
      ..AppNavigation::empty(),
      location: Some({ device: Some("host"), target: Session("desktop-test"), }),
      phase: Waiting,
    },
  }
  let (_, waiting) = activate_navigation(test_dispatch(), model)
  assert_true(waiting.navigation.phase is Waiting)
  assert_true(waiting.loading_conversation is None)
  let (_, failed) = update(
    test_dispatch(),
    FromDevice(
      Local,
      ProjectsLoadFailed(
        message="directory unavailable",
        connection_generation=0,
        request_generation=0,
      ),
    ),
    waiting,
  )
  assert_true(failed.navigation.phase is Failed("directory unavailable"))
  let (_, retry) = update(test_dispatch(), Navigation(Retry), failed)
  assert_true(retry.dev().project_catalog is None)
  assert_true(retry.navigation.phase is Waiting)
  assert_eq(retry.dev().projects_request_generation, 1)
}

///|
test "project broadcasts cannot supersede the host's independent conversation store" {
  let dispatch = test_dispatch()
  let channel = @interop.ChannelId::Local
  let group = channel.test_resource("/host/conversation/workspaces")
  let first = channel.test_resource("/first")
  let second = channel.test_resource("/second")
  let initial = test_model().with_dev(dev => {
    ..dev,
    project_catalog: None,
    connection_generation: 2,
    projects_request_generation: 1,
  })
  let (_, added) = update_dev(
    dispatch,
    ProjectsChanged([Workspace(first)], chat_root=None),
    initial,
  )
  let (_, latest) = update_dev(
    dispatch,
    ProjectsChanged([Workspace(first), Workspace(second)], chat_root=None),
    added,
  )
  fn listed(connection) {
    ProjectsLoaded(
      [],
      missing=[],
      conversation_workspace=Some(group),
      connection_generation=connection,
      request_generation=1,
      chat_root=None,
    )
  }
  let (_, old) = update_dev(dispatch, listed(1), latest)
  assert_true(old.dev().conversation_workspace is None)
  // A deep link must not restore history with a provisional project root.
  assert_true(old.dev().project_catalog is None)
  let (_, ready) = update_dev(dispatch, listed(2), old)
  assert_eq(ready.dev().workspace_uris(), [first, second])
  assert_eq(ready.dev().conversation_workspace, Some(group))
}

///|
test "startup and New default to independent conversations until a project is chosen" {
  let dispatch = test_dispatch()
  let channel = @interop.ChannelId::Local
  let group = channel.test_resource("/host/conversation/workspaces")
  let project = channel.test_project()
  let empty = { ..test_model(), active_session: "", conversations: [], }
  let ready = empty.with_dev(dev => {
    ..dev,
    conversation_workspace: Some(group),
  })
  let (_, requested) = update(dispatch, NewChatRequested, ready)
  assert_eq(requested.dev().active_store, Some(group))
  let (_, started) = update(
    dispatch,
    SessionRotated({ channel, session: "startup", }),
    ready,
  )
  assert_true(started.current_destination(cloud=false) is Some(Independent))
  let (_, reused) = update(dispatch, NewChatRequested, started)
  assert_eq(reused.active_session, "startup")
  let (_, chosen) = update(dispatch, NewChatIn(channel, Some(project)), reused)
  let (_, draft) = update(
    dispatch,
    SessionRotated({ channel, session: "project", }),
    chosen,
  )
  let (_, inherited) = update(dispatch, NewChatRequested, draft)
  assert_eq(inherited.active().store(), project)
  assert_eq(inherited.active_session, "project")
}

///|
test "independent conversations address their host group but only open their own folder" {
  let dispatch = test_dispatch()
  let channel = @interop.ChannelId::Local
  let group = channel.test_resource("/host/conversation/workspaces")
  let root = channel.test_resource("/host/conversation")
  let folder = channel.test_resource("/host/conversation/workspaces/original")
  let project = channel.test_project()
  let model = test_model().with_dev(dev => {
    ..dev,
    conversation_workspace: Some(group),
  })
  let (_, selected) = update(dispatch, SessionTray(ChooseNoProject), model)
  assert_eq(selected.dev().active_store, Some(group))
  assert_eq(model.dev().placement_for_store_root(root), Some(group))
  assert_eq(model.dev().workspace_uris(), [project])
  let (_, draft) = update(
    dispatch,
    SessionRotated({ channel, session: "one", }),
    selected,
  )
  assert_eq(draft.active().store(), group)
  assert_true(draft.active().project() is None)
  assert_false(draft.active().wants_fresh_worktree())
  assert_true(draft.worktree_control(draft.active()) is None)
  assert_true(draft.conversation_root(draft.active()) is None)
  let (_, ready) = update_dev(
    dispatch,
    ConversationDirectoryLoaded(
      session="one",
      generation=draft.dev().directory_generation,
      Available(None),
    ),
    draft,
  )
  assert_true(
    ready.conversation_placement(ready.active())
    is Some(@interop.Scratch(store=Some(store), root=None)) &&
    store == group,
  )
  // Setting a goal can allocate the first folder without starting a turn.
  let (_, accepted) = update_dev(
    dispatch,
    SessionCommandDelivered(
      session="one",
      id="set-goal",
      command=@wire.GoalSet(text="build", auto=false),
      delivery=@engine_session.Accepted,
      message=None,
    ),
    ready,
  )
  assert_true(accepted.dev().directory_for("one") is Some(Checking))
  let (_, switched) = update(
    dispatch,
    SessionRotated({ channel, session: "fork", }),
    ready,
  )
  let (_, stale) = update_dev(
    dispatch,
    ConversationDirectoryLoaded(
      session="one",
      generation=draft.dev().directory_generation,
      Available(Some(folder)),
    ),
    switched,
  )
  assert_true(stale.conversation_placement(stale.active()) is None)
  let (_, loaded) = update_dev(
    dispatch,
    ConversationDirectoryLoaded(
      session="fork",
      generation=switched.dev().directory_generation,
      Available(Some(folder)),
    ),
    stale,
  )
  assert_eq(loaded.conversation_root(loaded.active()), Some(folder))
  assert_eq(loaded.active().store(), group)
}

///|
test "a same-ID independent conversation cannot take over a project transcript" {
  let channel = @interop.ChannelId::Local
  let group = channel.test_resource("/host/conversation/workspaces")
  let root = channel.test_resource("/host/conversation")
  let dispatch = test_dispatch()
  let item = archived_item("desktop-test")
  let model = test_model().with_dev(dev => {
    ..dev,
    conversation_workspace: Some(group),
    sessions: [item, { ..item, workspace: group, }],
  })
  let (_, committed) = update_dev(
    dispatch,
    SessionCommitted(
      session=item.id,
      session_root=root,
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("independent")]),
        submission_id: None,
      }),
    ),
    model,
  )
  assert_eq(committed.active().watermark, 0)
  let (_, started) = update_dev(
    dispatch,
    Started(
      session=item.id,
      session_root=Some(root),
      run_id="independent",
      model=Deepseek(V4Pro),
      max_steps=1000,
      submission_id=None,
    ),
    committed,
  )
  assert_false(started.active().is_running())
  assert_eq(started.active().store(), item.workspace)
  let row = started.sidebar_host_overview().independent[0].1
  let (_, opened) = update(dispatch, conversation_open_message(row.id), started)
  assert_eq(opened.active().store(), group)
  assert_true(opened.active().sync is Reloading(..))
  let (_, listed) = update(dispatch, sessions_loaded([item]), opened)
  assert_eq(listed.active().store(), group)
}

///|
test "removing a project keeps independent history, archives and their deletion warning" {
  let channel = @interop.ChannelId::Local
  let group = channel.test_resource("/host/conversation/workspaces")
  let item = { ..archived_item("independent"), workspace: group, }
  let archived = { ..item, id: "independent-archive", }
  let model = test_model().with_dev(dev => {
    ..dev,
    conversation_workspace: Some(group),
    sessions: [item],
    archived: [archived],
  })
  let dispatch = test_dispatch()
  let (_, detached) = update_dev(
    dispatch,
    ProjectsChanged([], chat_root=None),
    model,
  )
  assert_true(detached.dev().workspace_uris().is_empty())
  let overview = detached.sidebar_host_overview()
  assert_true(overview.groups.is_empty())
  assert_eq(overview.independent.map(row => row.1.id.conversation()), [item.id])
  assert_eq(detached.dev().archived.map(row => row.id), [archived.id])
  let (_, opened) = update(
    dispatch,
    DeleteSession(
      channel,
      { session: archived.id, workspace: group, },
      ArchivedRecord,
    ),
    detached,
  )
  guard opened.delete_confirm is Open(HostDelete(confirm)) else {
    fail("expected confirmation")
  }
  assert_false(confirm.project)
  assert_false(confirm.message().contains("Files and Git branches remain"))
  // A revision 29 host can list the same record without advertising the
  // independent store in workspace.list.
  let (_, legacy) = update(
    dispatch,
    DeleteSession(
      channel,
      { session: archived.id, workspace: group, },
      ArchivedRecord,
    ),
    model.with_dev(dev => { ..dev, conversation_workspace: None, }),
  )
  guard legacy.delete_confirm is Open(HostDelete(warning)) else {
    fail("expected confirmation for an older host")
  }
  assert_eq(warning.message(), confirm.message())
}

///|
test "independent drafts expose attachment workspace before folder creation and refresh directory on upload" {
  let channel = @interop.ChannelId::Local
  let dispatch = test_dispatch()
  let group = channel.test_resource("/host/conversation/workspaces")
  let folder = channel.test_resource("/host/conversation/workspaces/one")
  let model = test_model()
    .with_host_endpoint(deepseek_key_saved=true)
    .with_dev(dev => { ..dev, conversation_workspace: Some(group), })
  let (_, selected) = update(dispatch, SessionTray(ChooseNoProject), model)
  let (_, draft) = update(
    dispatch,
    SessionRotated({ channel, session: "one", }),
    selected,
  )
  assert_true(draft.composer_input().root() is None)
  assert_eq(draft.composer_input().attachment_workspace(), Some(group))
  let (_, ready) = update_dev(
    dispatch,
    ConversationDirectoryLoaded(
      session="one",
      generation=draft.dev().directory_generation,
      Available(None),
    ),
    draft,
  )
  assert_true(ready.composer_input().root() is None)
  assert_eq(ready.composer_input().attachment_workspace(), Some(group))
  assert_true(
    ready.composer_input().presentation.primary_action
    is @composer.Send(available=true),
  )
  let (_, refreshing) = update(
    dispatch,
    ComposerAction(
      @composer.ConversationDirectoryRequested(
        identity=ready.composer_input().identity,
        recreate=false,
      ),
    ),
    ready,
  )
  assert_true(refreshing.dev().directory_for("one") is Some(Refreshing(None)))
  assert_eq(refreshing.composer_input().attachment_workspace(), Some(group))
  assert_true(
    refreshing.composer_input().presentation.primary_action
    is @composer.Send(available=true),
  )
  let (_, materialized) = update_dev(
    dispatch,
    ConversationDirectoryLoaded(
      session="one",
      generation=refreshing.dev().directory_generation,
      Available(Some(folder)),
    ),
    refreshing,
  )
  assert_eq(materialized.composer_input().root(), Some(folder))
  assert_eq(materialized.composer_input().attachment_workspace(), Some(group))
  // Background upload finishing while Cloud is selected fences an in-flight
  // initial `Checking` reply so returning to the Host draft refreshes `root`.
  let (_, bg_draft) = update(
    dispatch,
    SessionRotated({ channel, session: "bg", }),
    materialized,
  )
  let pre_upload_generation = bg_draft.dev().directory_generation
  assert_true(bg_draft.dev().directory_for("bg") is Some(Checking))
  let bg_identity = bg_draft.composer_input().identity
  let (_, on_cloud) = update(
    dispatch,
    SessionTray(ChooseCloudEnvironment),
    bg_draft,
  )
  let (_, invalidated) = update(
    dispatch,
    ComposerAction(
      @composer.ConversationDirectoryRequested(
        identity=bg_identity,
        recreate=false,
      ),
    ),
    on_cloud,
  )
  assert_true(invalidated.dev().directory_for("bg") is None)
  let (_, after_stale) = update_dev(
    dispatch,
    ConversationDirectoryLoaded(
      session="bg",
      generation=pre_upload_generation,
      Available(None),
    ),
    invalidated,
  )
  assert_true(after_stale.dev().directory_for("bg") is None)
  let (_, returned_host) = update(
    dispatch,
    OpenSession(channel, "bg"),
    after_stale,
  )
  assert_true(returned_host.dev().directory_for("bg") is Some(Checking))
  for bad in ([Missing, Unavailable("offline")] : Array[ConversationDirectory]) {
    let (_, checking_bad) = update(
      dispatch,
      SessionRotated({ channel, session: "broken", }),
      materialized,
    )
    let (_, broken) = update_dev(
      dispatch,
      ConversationDirectoryLoaded(
        session="broken",
        generation=checking_bad.dev().directory_generation,
        bad,
      ),
      checking_bad,
    )
    assert_true(broken.composer_input().attachment_workspace() is None)
  }
}
