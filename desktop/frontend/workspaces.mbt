// The sidebar's project flow: `pick_project` opens the in-app folder
// chooser, `list_projects` reads the attached project directories back,
// and `add_project`/`remove_project` change the registry. Each durable
// mutation broadcasts its canonical updated list to every client while the
// host still holds the registry's serialization lock.

///|
fn fetch_projects(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  connection_generation : Int32,
  request_generation : Int32,
  previous_missing? : Array[@common.Uri],
  for_switch~ : Bool = false,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      fn failed(message : String) -> Unit {
        scheduler.add(
          dispatch(
            ProjectsLoadFailed(
              message~,
              connection_generation~,
              request_generation~,
            ),
          ),
        )
      }
      let reply = @interop.bridge_request(
        channel,
        @commands.workspace_list,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        error => {
          if !for_switch && @interop.bridge_connection_lost(channel, error) {
            return
          }
          WorkspaceError(@interop.bridge_error_text(error))
        }
      }
      // Decode the wire workspace paths into validated channel-scoped URIs.
      let (listed, missing_paths, chat_root, conversation_workspace, names) = match
        reply {
        Workspaces(
          listed,
          missing~,
          chat_root~,
          conversation_workspace~,
          names~,
        ) => (listed, missing, chat_root, conversation_workspace, names)
        WorkspaceError(message) => return failed(message)
      }
      let projects : Array[@common.Uri] = []
      let missing = []
      for path in listed {
        guard @resource.of_path(channel, path) is Some(resource) else {
          if for_switch {
            failed("Invalid project path in workspace.list")
          }
          return
        }
        projects.push(resource)
        if channel is (Local | Remote("host")) && missing_paths.contains(path) {
          missing.push(resource)
        }
      }
      // Returning from another app only needs a catalog refresh if a
      // directory was removed or restored while we were away.
      if previous_missing == Some(missing) {
        return
      }
      let chat_root : Result[@common.Uri, String]? = match chat_root {
        Some(Ready(path)) => {
          guard @resource.of_path(channel, path) is Some(root) else {
            if for_switch {
              failed("Invalid chat root in workspace.list")
            }
            return
          }
          Some(Ok(root))
        }
        Some(Failed(message)) => Some(Err(message))
        None => None
      }
      scheduler.add(
        dispatch(
          ProjectsLoaded(
            names~,
            projects,
            missing~,
            conversation_workspace=conversation_workspace.bind(path => {
              @resource.of_path(channel, path)
            }),
            connection_generation~,
            request_generation~,
            chat_root~,
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
fn add_project(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  path : String,
) -> @cmd.Cmd {
  project_action(
    dispatch,
    channel,
    @commands.workspace_add,
    { path, },
    report_added=true,
  )
}

///|
fn remove_project(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  path : String,
) -> @cmd.Cmd {
  project_action(dispatch, channel, @commands.workspace_remove, { path, })
}

///|
fn reorder_workspace_uris(
  uris : Array[@common.Uri],
  dragged : @common.Uri,
  target : @common.Uri,
  placement : @project.DropPlacement,
) -> Array[@common.Uri]? {
  guard dragged != target && uris.contains(dragged) && uris.contains(target) else {
    return None
  }
  let reordered : Array[@common.Uri] = []
  for uri in uris {
    if uri == dragged {
      continue
    }
    if uri == target {
      match placement {
        Before => {
          reordered.push(dragged)
          reordered.push(uri)
        }
        After => {
          reordered.push(uri)
          reordered.push(dragged)
        }
      }
    } else {
      reordered.push(uri)
    }
  }
  if reordered == uris {
    None
  } else {
    Some(reordered)
  }
}

///|
fn same_workspace_set(
  current : Array[@common.Uri],
  next : Array[@common.Uri],
) -> Bool {
  guard current.length() == next.length() else { return false }
  for uri in next {
    if !current.contains(uri) {
      return false
    }
  }
  true
}

///|
fn reorder_projects(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  paths : Array[String],
  connection_generation~ : Int32,
  request_generation~ : Int32,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request_in_order(
        channel,
        @commands.workspace_reorder,
        { paths, },
        lane="workspace.reorder:" + channel.uri_authority(),
      ) catch {
        error => {
          if @interop.bridge_connection_lost(channel, error) {
            return
          }
          WorkspaceError(@interop.bridge_error_text(error))
        }
      }
      if reply is WorkspaceError(message) {
        scheduler.add(
          dispatch(
            ProjectReorderFailed(
              message~,
              connection_generation~,
              request_generation~,
            ),
          ),
        )
      }
    })
    |> ignore
  })
}

///|
fn project_action(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  command : @commands.Command[
    @protocol.WorkspacePayload,
    @protocol.WorkspacesReply,
  ],
  payload : @protocol.WorkspacePayload,
  report_added~ : Bool = false,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      project_action_into(
        scheduler,
        dispatch,
        channel,
        command,
        payload,
        report_added~,
      )
    })
    |> ignore
  })
}

///|
async fn project_action_into(
  scheduler : &@cmd.Scheduler,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  command : @commands.Command[
    @protocol.WorkspacePayload,
    @protocol.WorkspacesReply,
  ],
  payload : @protocol.WorkspacePayload,
  report_added~ : Bool,
) -> Unit noraise {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  let reply = @interop.bridge_request(channel, command, payload) catch {
    error => {
      scheduler.add(dispatch(ProjectFailed(@interop.bridge_error_text(error))))
      return
    }
  }
  match reply {
    WorkspaceError(message) => scheduler.add(dispatch(ProjectFailed(message)))
    // Success is published to every client as canonical `workspace.changed`
    // from the registry commit seam. The RPC response carries no newer
    // ordering information and must not touch the fenced list state — but
    // for an add it is the one reply causally tied to our own commit, so
    // it alone may resolve which row a pending add-and-focus is about.
    Workspaces(listed, ..) =>
      if report_added {
        let committed : Array[@common.Uri] = []
        for path in listed {
          guard @resource.of_path(channel, path) is Some(resource) else {
            // An unreadable reply resolves nothing; the empty report lets
            // the pending focus stand down instead of waiting forever.
            scheduler.add(
              dispatch(ProjectAddCommitted(added=payload.path, paths=[])),
            )
            return
          }
          committed.push(resource)
        }
        scheduler.add(
          dispatch(ProjectAddCommitted(added=payload.path, paths=committed)),
        )
      }
  }
}

// Tests below cover the update handlers that place conversations into
// projects. Display labels are derived from resource URIs in `@resource`.

///|
test "missing local projects keep their row but cannot start drafts until restored" {
  let dispatch = test_dispatch()
  let gone = @interop.ChannelId::Local.test_project()
  let healthy = @interop.ChannelId::Local.test_resource("/other")
  fn listed(missing) {
    ProjectsLoaded(
      [gone, healthy],
      names=Map([(gone.path, "org/core")]),
      missing~,
      conversation_workspace=None,
      connection_generation=0,
      request_generation=0,
      chat_root=None,
    )
  }
  let (_, model) = update_dev(dispatch, listed([gone]), test_model())
  let rows = model.work_project_inputs(model.dev())
  assert_eq(model.dev().project_label(gone), "org/core")
  assert_true(rows[0].kind is MissingWorkspace && !rows[0].can_start)
  assert_true(rows[1].kind is Workspace && rows[1].can_start)
  assert_eq(model.dev().draft_store(), Some(healthy))
  assert_eq(model.dev().target_store(), Some(healthy))
  assert_eq(model.host_projects_for_channel(Local), [healthy])
  assert_true(
    model.composer_input().presentation.primary_action is Send(available=false),
  )
  let (_, blocked) = update(dispatch, NewChatIn(Local, Some(gone)), model)
  assert_eq(blocked.dev().active_store, model.dev().active_store)
  assert_eq(blocked.active_session, model.active_session)
  let (_, restored) = update_dev(dispatch, listed([]), model)
  assert_true(restored.work_project_inputs(restored.dev())[0].can_start)
  assert_true(
    restored.composer_input().presentation.primary_action
    is Send(available=true),
  )
  let (_, reordered) = update_dev(
    dispatch,
    ProjectsChanged([healthy, gone], chat_root=None, names={}),
    model,
  )
  assert_true(reordered.dev().project_missing(gone))
  assert_eq(reordered.dev().project_label(gone), "org/core")
  let (_, reopened) = open_registered_project(dispatch, reordered, Local, gone)
  assert_false(reopened.dev().project_missing(gone))
  assert_true(
    reopened.composer_input().presentation.primary_action
    is Send(available=true),
  )
  let (_, detached) = update_dev(
    dispatch,
    ProjectsChanged([healthy], chat_root=None, names={}),
    reordered,
  )
  assert_eq(detached.dev().workspace_uris(), [healthy])
}

///|
test "a project new chat rotates into that project" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/home/u/proj")
  let model = test_model().with_dev(dev => dev.with_workspaces([workspace]))
  let (_, chosen) = update(
    dispatch,
    NewChatIn(@interop.ChannelId::Local, Some(workspace)),
    model,
  )
  assert_eq(chosen.dev().active_store, Some(workspace))
  // The rotation lands like any other; the fresh conversation carries the
  // active workspace, and the next plain "New chat" stays there.
  let (_, rotated) = update(
    dispatch,
    SessionRotated({
      channel: @interop.ChannelId::Local,
      session: "desktop-ws",
    }),
    chosen,
  )
  assert_eq(rotated.active().checkout, project_checkout(workspace))
  inspect(rotated.active_session, content="desktop-ws")
  assert_eq(rotated.dev().active_store, Some(workspace))
}

///|
test "a rotation lands in the device's active project" {
  let dispatch = test_dispatch()
  let (_, next) = update(
    dispatch,
    SessionRotated({ channel: @interop.ChannelId::Local, session: "desktop-s", }),
    test_model().with_dev(dev => {
      ..dev,
      active_store: Some(@interop.ChannelId::Local.test_project()),
    }),
  )
  assert_eq(
    next.active().checkout,
    project_checkout(@interop.ChannelId::Local.test_project()),
  )
}

///|
test "detaching the active workspace opens the newest remaining conversation" {
  let dispatch = test_dispatch()
  let gone = @interop.ChannelId::Local.test_resource("/gone")
  let kept_workspace = @interop.ChannelId::Local.test_resource("/kept")
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: project_checkout(gone),
    })
    .with_dev(dev => {
      ..dev,
      active_store: Some(gone),
      sessions: [
        {
          id: "desktop-kept",
          title: Some("kept"),
          workspace: kept_workspace,
          workspace_name: "kept",
          updated_at_ms: None,
          model_settings: None,
          pull_requests: [],
        },
        {
          id: "desktop-test",
          title: Some("gone"),
          workspace: gone,
          workspace_name: "gone",
          updated_at_ms: None,
          model_settings: None,
          pull_requests: [],
        },
      ],
    })
  let (_, next) = update_dev(
    dispatch,
    ProjectsLoaded(
      names={},
      [kept_workspace],
      missing=[],
      conversation_workspace=None,
      connection_generation=0,
      request_generation=0,
      chat_root=None,
    ),
    model,
  )
  inspect(next.dev().workspaces.length(), content="1")
  inspect(next.dev().sessions_request_generation, content="1")
  inspect(next.dev().sessions.length(), content="1")
  inspect(next.active_session, content="desktop-kept")
  assert_eq(next.active().checkout, project_checkout(kept_workspace))
  assert_true(next.active().sync is Reloading(..))
  assert_true(next.find_conversation(Local, "desktop-test") is None)
  assert_eq(next.dev().active_store, Some(kept_workspace))
  // The handler is pure: replaying the same message from the same model makes
  // the same selection and starts the same generation.
  let (_, replayed) = update_dev(
    dispatch,
    ProjectsLoaded(
      names={},
      [kept_workspace],
      missing=[],
      conversation_workspace=None,
      connection_generation=0,
      request_generation=0,
      chat_root=None,
    ),
    model,
  )
  inspect(replayed.active_session, content="desktop-kept")
  inspect(replayed.transcript_request_generation, content="1")
  // A still-registered placement survives the same reply.
  let attached = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: project_checkout(kept_workspace),
    })
    .with_dev(dev => { ..dev, active_store: Some(kept_workspace), })
  let (_, kept) = update_dev(
    dispatch,
    ProjectsLoaded(
      names={},
      [kept_workspace],
      missing=[],
      conversation_workspace=None,
      connection_generation=0,
      request_generation=0,
      chat_root=None,
    ),
    attached,
  )
  inspect(kept.dev().sessions_request_generation, content="1")
  assert_eq(kept.active().checkout, project_checkout(kept_workspace))
  assert_eq(kept.dev().active_store, Some(kept_workspace))
}

///|
test "detaching the active workspace preserves a fallback worktree" {
  let dispatch = test_dispatch()
  let gone = @interop.ChannelId::Local.test_resource("/gone")
  let kept_project = @interop.ChannelId::Local.test_resource("/kept")
  let fallback = {
    ..empty_conversation(
      Local,
      "desktop-worktree",
      @interop.ChannelId::Local.test_project(),
    ),
    checkout: worktree_checkout(kept_project, "wt"),
  }
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: project_checkout(gone),
    })
    .replace_conversation(fallback)
    .with_dev(dev => {
      ..dev.with_workspaces([gone, kept_project]),
      active_store: Some(gone),
      sessions: [
        {
          id: fallback.session_id,
          title: Some("kept worktree"),
          workspace: kept_project,
          workspace_name: "kept",
          updated_at_ms: None,
          model_settings: None,
          pull_requests: [],
        },
        {
          id: "desktop-test",
          title: Some("gone"),
          workspace: gone,
          workspace_name: "gone",
          updated_at_ms: None,
          model_settings: None,
          pull_requests: [],
        },
      ],
    })
  let (_, next) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [kept_project], chat_root=None),
    model,
  )
  assert_eq(next.active_session, fallback.session_id)
  assert_eq(next.active().checkout, worktree_checkout(kept_project, "wt"))
  assert_eq(next.dev().active_store, Some(kept_project))
}

///|
test "detaching the last workspace leaves the app on onboarding" {
  let dispatch = test_dispatch()
  let gone = @interop.ChannelId::Local.test_resource("/gone")
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: project_checkout(gone),
    })
    .with_dev(dev => {
      ..dev.with_workspaces([gone]),
      active_store: Some(gone),
      sessions: [
        {
          id: "desktop-test",
          title: Some("gone"),
          workspace: gone,
          workspace_name: "gone",
          updated_at_ms: None,
          model_settings: None,
          pull_requests: [],
        },
      ],
    })
  let (_, detached) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [], chat_root=None),
    model,
  )
  inspect(detached.active_session, content="")
  inspect(detached.dev().sessions.length(), content="0")
  assert_true(detached.dev().active_store is None)
  assert_true(detached.conversations.is_empty())
  let (_, stale) = update(
    dispatch,
    sessions_loaded([
      {
        id: "desktop-test",
        title: Some("gone"),
        workspace: gone,
        workspace_name: "gone",
        updated_at_ms: None,
        model_settings: None,
        pull_requests: [],
      },
    ]),
    detached,
  )
  // The detach refresh advanced the session request generation, so a list
  // issued before the registry commit cannot resurrect the removed chat.
  inspect(stale.dev().sessions.length(), content="0")
  assert_true(stale.conversations.is_empty())
  // With no project left to hold a chat, a rotation has nowhere to land:
  // the app stays on onboarding until one is attached.
  let (_, rotated) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "desktop-fresh", }),
    stale,
  )
  inspect(rotated.active_session, content="")
  assert_true(rotated.active_conversation() is None)
  // Attaching one again is what ends onboarding: the registry snapshot asks
  // for a fresh session, and that rotation lands in the new project.
  let project = @interop.ChannelId::Local.test_resource("/attached")
  let (_, attached) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [project], chat_root=None),
    rotated,
  )
  assert_true(attached.active_conversation() is None)
  let (_, opened) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "desktop-attached", }),
    attached,
  )
  inspect(opened.active_session, content="desktop-attached")
  assert_eq(opened.active().checkout, project_checkout(project))
}

///|
test "an older workspace reply cannot replace a newer same-connection reply" {
  let dispatch = test_dispatch()
  let current = @interop.ChannelId::Local.test_resource("/current")
  let old = @interop.ChannelId::Local.test_resource("/old")
  let model = test_model().with_dev(dev => {
    ..dev,
    projects_request_generation: 2,
  })
  let (_, newest) = update_dev(
    dispatch,
    ProjectsLoaded(
      names={},
      [current],
      missing=[],
      conversation_workspace=None,
      connection_generation=0,
      request_generation=2,
      chat_root=None,
    ),
    model,
  )
  inspect(newest.dev().workspaces.length(), content="1")
  assert_eq(newest.dev().workspace_uris()[0], current)
  inspect(newest.dev().sessions_request_generation, content="1")
  let (_, stale) = update_dev(
    dispatch,
    ProjectsLoaded(
      names={},
      [old],
      missing=[],
      conversation_workspace=None,
      connection_generation=0,
      request_generation=1,
      chat_root=None,
    ),
    newest,
  )
  inspect(stale.dev().workspaces.length(), content="1")
  assert_eq(stale.dev().workspace_uris()[0], current)
  inspect(stale.dev().sessions_request_generation, content="1")
}

///|
test "a workspace commit broadcast supersedes list replies and refreshes sessions" {
  let dispatch = test_dispatch()
  let current = @interop.ChannelId::Local.test_resource("/current")
  let new_ = @interop.ChannelId::Local.test_resource("/new")
  let model = test_model().with_dev(dev => {
    ..dev.with_workspaces([current]),
    projects_request_generation: 2,
  })
  let (_, changed) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [new_], chat_root=None),
    model,
  )
  inspect(changed.dev().projects_request_generation, content="3")
  inspect(changed.dev().workspaces.length(), content="1")
  assert_eq(changed.dev().workspace_uris()[0], new_)
  inspect(changed.dev().sessions_request_generation, content="1")
  inspect(changed.dev().archived_request_generation, content="1")
  let (_, stale) = update_dev(
    dispatch,
    ProjectsLoaded(
      names={},
      [current],
      missing=[],
      conversation_workspace=None,
      connection_generation=0,
      request_generation=2,
      chat_root=None,
    ),
    changed,
  )
  assert_eq(stale.dev().workspace_uris()[0], new_)
}

///|
test "detaching a workspace prunes its archived rows" {
  let dispatch = test_dispatch()
  let kept = @interop.ChannelId::Local.test_resource("/kept")
  let gone = @interop.ChannelId::Local.test_resource("/gone")
  let kept_archived : @transcript.SessionListItem = {
    id: "kept-archived",
    title: Some("Kept"),
    workspace: kept,
    workspace_name: "kept",
    updated_at_ms: None,
    model_settings: None,
    pull_requests: [],
  }
  let gone_archived = { ..kept_archived, id: "gone-archived", workspace: gone, }
  let model = test_model().with_dev(dev => {
    ..dev.with_workspaces([kept, gone]),
    archived: [kept_archived, gone_archived],
  })
  let (_, changed) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [kept], chat_root=None),
    model,
  )
  assert_eq(changed.dev().archived.map(item => item.id), ["kept-archived"])
}

///|
test "workspace commit decoder carries the canonical registry list" {
  guard notification_msg(
      @interop.ChannelId::Local,
      @protocol.Notification::WorkspaceChanged({
        names: {},
        workspaces: ["/one", "/two"],
        chat_root: None,
      }),
    )
    is Some(FromDevice(_, ProjectsChanged(paths, chat_root=None, ..))) else {
    fail("expected a workspace change")
  }
  inspect(paths.length(), content="2")
  assert_eq(paths[1].path, "/two")
}

///|
test "opening a stored session joins its project and loaded worktree" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let model = test_model().with_dev(dev => {
    ..dev.with_workspaces([workspace]),
    sessions: [
      {
        id: "desktop-w",
        title: Some("in project"),
        workspace,
        workspace_name: "proj",
        updated_at_ms: None,
        model_settings: None,
        pull_requests: [],
      },
    ],
  })
  let (_, opening) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-w"),
    model,
  )
  assert_eq(opening.dev().active_store, Some(workspace))
  assert_true(
    opening.loading_conversation
    is Some({ channel: Local, session: "desktop-w", }),
  )
  let (_, loaded) = update_dev(
    dispatch,
    SessionLoaded(
      prediction=None,
      session="desktop-w",
      items=[],
      watermark=0,
      goal=None,
      user_submissions=[],
      goal_markers=[],
      generation=1,
    ),
    opening,
  )
  assert_eq(loaded.active().checkout, project_checkout(workspace))
  let bound = model.with_dev(dev => {
    dev.with_worktrees(
      workspace,
      [{ name: "feature", sessions: ["desktop-w"], path: None, present: true, }],
      generation=1,
    )
  })
  let (_, worktree_opening) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-w"),
    bound,
  )
  guard worktree_opening.find_conversation(Local, "desktop-w") is Some(pending) else {
    fail("expected the stored worktree conversation to be created")
  }
  assert_eq(pending.checkout, worktree_checkout(workspace, "feature"))
  assert_eq(worktree_opening.dev().active_store, Some(workspace))
  assert_true(
    worktree_opening.loading_conversation
    is Some({ channel: Local, session: "desktop-w", }),
  )
}

///|
test "the two full-screen pickers never share the screen" {
  let dispatch = test_dispatch()
  let base = { ..test_model(), is_desktop: true, }
  // The picker's capture-phase keys would claim Enter and Escape from a
  // palette that is painted on top of it, so opening one retires the other.
  let (_, searching) = update(
    dispatch,
    QuickOpenOpen(@quick_open.Symbols),
    base,
  )
  assert_true(searching.quick_open_open())
  let (_, browsing) = update(
    dispatch,
    PickProject(@interop.ChannelId::Local),
    searching,
  )
  assert_true(browsing.project_picker is Some(_))
  assert_false(browsing.quick_open_open())
  // The exclusion runs the other way as a refusal instead: the browse position
  // is worth more than a query the user can retype.
  let (_, still_browsing) = update(
    dispatch,
    QuickOpenOpen(@quick_open.Files),
    browsing,
  )
  assert_false(still_browsing.quick_open_open())
  assert_true(still_browsing.project_picker is Some(_))
}

///|
test "a picker message with no picker open is dropped" {
  let dispatch = test_dispatch()
  let (_, next) = update(
    dispatch,
    ProjectPicker(
      @project_picker.Msg::Loaded(
        channel=Local,
        location=@project_picker.Location::Directory("/home/u"),
        entries=[],
        generation=1,
      ),
    ),
    test_model(),
  )
  assert_true(next.project_picker is None)
}

///|
/// Test-only: the request fence currently expected by an open picker.
fn picker_generation(model : Model) -> Int32 raise {
  guard model.project_picker is Some(picker) else {
    fail("expected an open project picker")
  }
  picker.request_generation()
}

///|
test "a failed navigation keeps the listing and pops a toast" {
  let dispatch = test_dispatch()
  let (_, opened) = update(
    dispatch,
    PickProject(@interop.ChannelId::Local),
    test_model(),
  )
  let (_, loaded) = update(
    dispatch,
    ProjectPicker(
      @project_picker.Msg::Loaded(
        channel=Local,
        location=@project_picker.Location::Directory("/home/u"),
        entries=["proj"],
        generation=picker_generation(opened),
      ),
    ),
    opened,
  )
  let (_, failed) = update(
    dispatch,
    ProjectPicker(
      @project_picker.Msg::Failed(
        channel=Local,
        message="no such directory: /gone",
        generation=picker_generation(loaded),
      ),
    ),
    loaded,
  )
  guard failed.project_picker is Some(picker) else {
    fail("picker closed by a failed navigation")
  }
  guard loaded.project_picker is Some(before) else {
    fail("listing never landed")
  }
  // A failed navigation keeps the shown listing; the toast carries the
  // message.
  assert_true(picker == before)
  inspect(failed.notifications.length(), content="1")
  inspect(
    failed.notifications[0].message.text(English),
    content="Cannot open folder: no such directory: /gone",
  )
  // A failure answering a superseded navigation stays silent: its toast
  // would describe a browse the user has already replaced.
  let (_, stale) = update(
    dispatch,
    ProjectPicker(
      @project_picker.Msg::Failed(
        channel=Local,
        message="stale",
        generation=picker_generation(failed) + 1,
      ),
    ),
    failed,
  )
  inspect(stale.notifications.length(), content="1")
}

///|
test "confirming registers the browsed directory and closes the picker" {
  let dispatch = test_dispatch()
  let (_, opened) = update(
    dispatch,
    PickProject(@interop.ChannelId::Local),
    test_model(),
  )
  let (_, loaded) = update(
    dispatch,
    ProjectPicker(
      @project_picker.Msg::Loaded(
        channel=Local,
        location=@project_picker.Location::Directory("/home/u/proj"),
        entries=[],
        generation=picker_generation(opened),
      ),
    ),
    opened,
  )
  let (_, confirmed) = update(
    dispatch,
    ProjectPicker(@project_picker.Msg::Confirm),
    loaded,
  )
  assert_true(confirmed.project_picker is None)
  inspect(confirmed.dev().projects_request_generation, content="0")
  // Confirming before anything was browsed has nothing to register and
  // keeps the picker open.
  let (_, early) = update(
    dispatch,
    ProjectPicker(@project_picker.Msg::Confirm),
    opened,
  )
  assert_true(early.project_picker is Some(_))
}

///|
test "a project list failure preserves inventory and pending additions" {
  let dispatch = test_dispatch()
  let picked = @interop.ChannelId::Local.test_resource("/new-project")
  let model = confirmed_add(dispatch, picked).with_dev(dev => {
    ..dev,
    connection_generation: 2,
    projects_request_generation: 3,
  })
  assert_true(model.pending_project_adoption is Some(_))
  let message = ProjectsLoadFailed(
    message="workspace list is malformed",
    connection_generation=2,
    request_generation=3,
  )
  let (_, next) = update_dev(dispatch, message, model)
  let (_, repeated) = update_dev(dispatch, message, model)
  assert_true(next == repeated)
  assert_eq(next.notifications.length(), 1)
  assert_eq(
    next.notifications[0].message.text(English),
    "Workspace error: workspace list is malformed",
  )
  assert_true(
    next.dev() ==
    {
      ..model.dev(),
      project_catalog: Some(Err("workspace list is malformed")),
    },
  )
  assert_true(next.conversations == model.conversations)
  assert_true(next.pending_project_adoption == model.pending_project_adoption)
  // A superseded request or connection must not display an obsolete error.
  for (connection_generation, request_generation) in [(1, 3), (2, 2)] {
    let (_, stale) = update_dev(
      dispatch,
      ProjectsLoadFailed(
        message="obsolete failure",
        connection_generation~,
        request_generation~,
      ),
      model,
    )
    assert_true(stale == model)
  }
}

///|
test "a workspace failure pops a toast" {
  let dispatch = test_dispatch()
  let (_, next) = update_dev(
    dispatch,
    ProjectFailed("not a directory"),
    test_model(),
  )
  inspect(next.notifications.length(), content="1")
  inspect(
    next.notifications[0].message.text(English),
    content="Workspace error: not a directory",
  )
}

///|
test "the add-project chord opens the picker once and never restarts it" {
  let dispatch = test_dispatch()
  let (_, opened) = update(dispatch, AddProjectRequested, test_model())
  guard opened.project_picker is Some(_) else {
    fail("chord did not open the picker")
  }
  let (_, loaded) = update(
    dispatch,
    ProjectPicker(
      @project_picker.Msg::Loaded(
        channel=Local,
        location=@project_picker.Location::Directory("/home/u"),
        entries=["proj"],
        generation=picker_generation(opened),
      ),
    ),
    opened,
  )
  // The chord while the picker shows is a no-op: reopening would restart
  // browsing at the home directory underneath the user.
  let (_, repeated) = update(dispatch, AddProjectRequested, loaded)
  assert_true(repeated.project_picker == loaded.project_picker)
}

///|
/// Test-only: open the picker on Local, land one listing at `picked`, and
/// confirm it — the state every adoption scenario starts from.
fn confirmed_add(
  dispatch : @cmd.Emit[Msg],
  picked : @common.Uri,
  requested? : String,
) -> Model raise {
  let requested = requested.unwrap_or(picked.path)
  let (_, opened) = update(
    dispatch,
    PickProject(@interop.ChannelId::Local),
    test_model(),
  )
  let (_, loaded) = update(
    dispatch,
    ProjectPicker(
      @project_picker.Msg::Loaded(
        channel=Local,
        location=@project_picker.Location::Directory(requested),
        entries=[],
        generation=picker_generation(opened),
      ),
    ),
    opened,
  )
  let (_, confirmed) = update(
    dispatch,
    ProjectPicker(@project_picker.Msg::Confirm),
    loaded,
  )
  assert_true(confirmed.project_picker is None)
  confirmed
}

///|
test "a confirmed add keeps the raw host path for reply correlation" {
  let dispatch = test_dispatch()
  let picked = @interop.ChannelId::Local.test_resource("/C:/project")
  let confirmed = confirmed_add(dispatch, picked, requested="/C:/project")
  let (_, resolved) = update_dev(
    dispatch,
    ProjectAddCommitted(added="/C:/project", paths=[picked]),
    confirmed,
  )
  let (_, focused) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [picked], chat_root=None),
    resolved,
  )
  assert_eq(focused.dev().active_store, Some(picked))
}

///|
test "a confirmed add focuses the new project when its commit lands" {
  let dispatch = test_dispatch()
  let picked = @interop.ChannelId::Local.test_resource("/home/u/proj")
  let confirmed = confirmed_add(dispatch, picked)
  // The add's reply resolves which registry row is ours; the sidebar has
  // no such row yet, so nothing is focused.
  let (_, resolved) = update_dev(
    dispatch,
    ProjectAddCommitted(added=picked.path, paths=[picked]),
    confirmed,
  )
  assert_true(resolved.dev().active_store is None)
  // The commit broadcast brings the row: focus lands, the way the row's
  // own ＋ activates it.
  let (_, focused) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [picked], chat_root=None),
    resolved,
  )
  assert_eq(focused.dev().active_store, Some(picked))
  // The adoption is consumed: a later broadcast adding someone else's
  // project must not move the focus again.
  let other = @interop.ChannelId::Local.test_resource("/elsewhere")
  let (_, later) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [picked, other], chat_root=None),
    focused,
  )
  assert_eq(later.dev().active_store, Some(picked))
}

///|
test "a commit broadcast that beats the add reply still focuses" {
  let dispatch = test_dispatch()
  let picked = @interop.ChannelId::Local.test_resource("/home/u/proj")
  let confirmed = confirmed_add(dispatch, picked)
  // The broadcast arrives first: the row exists, but nothing has said it
  // is ours, so the pending stays and focus waits.
  let (_, arrived) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [picked], chat_root=None),
    confirmed,
  )
  assert_true(arrived.dev().active_store is None)
  let (_, focused) = update_dev(
    dispatch,
    ProjectAddCommitted(added=picked.path, paths=[picked]),
    arrived,
  )
  assert_eq(focused.dev().active_store, Some(picked))
}

///|
test "a confirmed add adopts the registry's canonical spelling" {
  let dispatch = test_dispatch()
  let picked = @interop.ChannelId::Local.test_resource("/tmp/x")
  let canonical = @interop.ChannelId::Local.test_resource("/private/tmp/x")
  let confirmed = confirmed_add(dispatch, picked)
  // The registry resolved the picked symlink: our reply's one unknown row
  // is still the directory the user chose.
  let (_, resolved) = update_dev(
    dispatch,
    ProjectAddCommitted(added=picked.path, paths=[canonical]),
    confirmed,
  )
  let (_, focused) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [canonical], chat_root=None),
    resolved,
  )
  assert_eq(focused.dev().active_store, Some(canonical))
}

///|
test "another client's commit cannot steal a pending focus" {
  let dispatch = test_dispatch()
  let picked = @interop.ChannelId::Local.test_resource("/home/u/proj")
  let other = @interop.ChannelId::Local.test_resource("/theirs")
  let confirmed = confirmed_add(dispatch, picked)
  // Someone else's commit broadcasts before our reply: it must neither
  // focus nor consume the pending.
  let (_, theirs) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [other], chat_root=None),
    confirmed,
  )
  assert_true(theirs.dev().active_store is None)
  // Our reply then lists both rows; the picked one is provably ours, and
  // its broadcast finishes the focus.
  let (_, resolved) = update_dev(
    dispatch,
    ProjectAddCommitted(added=picked.path, paths=[other, picked]),
    theirs,
  )
  assert_true(resolved.dev().active_store is None)
  let (_, focused) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [other, picked], chat_root=None),
    resolved,
  )
  assert_eq(focused.dev().active_store, Some(picked))
}

///|
test "an unattributable add reply stands the focus down" {
  let dispatch = test_dispatch()
  let picked = @interop.ChannelId::Local.test_resource("/tmp/x")
  let one = @interop.ChannelId::Local.test_resource("/private/tmp/x")
  let two = @interop.ChannelId::Local.test_resource("/theirs")
  let confirmed = confirmed_add(dispatch, picked)
  // Two unknown rows and no exact match: a concurrent commit landed with
  // ours, so neither row is provably the picked directory.
  let (_, stood_down) = update_dev(
    dispatch,
    ProjectAddCommitted(added=picked.path, paths=[one, two]),
    confirmed,
  )
  let (_, after) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [one, two], chat_root=None),
    stood_down,
  )
  assert_true(after.dev().active_store is None)
}

///|
test "post-commit catalog failure releases the previous draft without a late switch" {
  let dispatch = test_dispatch()
  let target = @interop.ChannelId::Local.test_resource("/new")
  let model = test_model()
  let (_, waiting) = open_registered_project(dispatch, model, Local, target)
  assert_true(waiting.composer_input().presentation.disabled)
  // A foreground check may skip its reply when the missing set is unchanged.
  // It must not invalidate the full list requested by the switch.
  let (_, foreground) = refresh_on_foreground(dispatch, waiting, now_ms=1000.0)
  let (_, missing) = update_dev(
    dispatch,
    ProjectsLoaded(
      names={},
      model.dev().workspace_uris(),
      missing=[],
      conversation_workspace=None,
      chat_root=None,
      connection_generation=waiting.dev().connection_generation,
      request_generation=waiting.dev().projects_request_generation,
    ),
    foreground,
  )
  assert_false(missing.composer_input().presentation.disabled)
  assert_eq(missing.notifications.length(), 1)
  let (_, failed) = update_dev(
    dispatch,
    ProjectsLoadFailed(
      message="offline",
      connection_generation=waiting.dev().connection_generation,
      request_generation=waiting.dev().projects_request_generation,
    ),
    waiting,
  )
  assert_false(failed.composer_input().presentation.disabled)
  assert_eq(failed.notifications.length(), 1)
  let (_, late) = update_dev(
    dispatch,
    ProjectsChanged(
      names={},
      model.dev().workspace_uris() + [target],
      chat_root=None,
    ),
    failed,
  )
  assert_eq(late.active_session, model.active_session)
  assert_true(late.dev().active_store != Some(target))
}

///|
test "a stale list read cannot eat a resolved focus" {
  let dispatch = test_dispatch()
  let picked = @interop.ChannelId::Local.test_resource("/home/u/proj")
  let confirmed = confirmed_add(dispatch, picked)
  let (_, resolved) = update_dev(
    dispatch,
    ProjectAddCommitted(added=picked.path, paths=[picked]),
    confirmed,
  )
  // A list request begun before our commit answers without the new row on
  // the old generation: the pending must survive it.
  let (_, raced) = update_dev(
    dispatch,
    ProjectsLoaded(
      names={},
      [],
      missing=[],
      conversation_workspace=None,
      connection_generation=0,
      request_generation=0,
      chat_root=None,
    ),
    resolved,
  )
  assert_true(raced.dev().active_store is None)
  let (_, focused) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [picked], chat_root=None),
    raced,
  )
  assert_eq(focused.dev().active_store, Some(picked))
}

///|
test "a superseded confirm's reply cannot resolve the newer pending" {
  let dispatch = test_dispatch()
  let first = @interop.ChannelId::Local.test_resource("/home/u/one")
  let second = @interop.ChannelId::Local.test_resource("/home/u/two")
  let confirmed_first = confirmed_add(dispatch, first)
  // The picker reopens and a second directory is confirmed while the
  // first add is still in flight: the pending now follows the second.
  let (_, reopened) = update(
    dispatch,
    PickProject(@interop.ChannelId::Local),
    confirmed_first,
  )
  let (_, listed) = update(
    dispatch,
    ProjectPicker(
      @project_picker.Msg::Loaded(
        channel=Local,
        location=@project_picker.Location::Directory(second.path),
        entries=[],
        generation=picker_generation(reopened),
      ),
    ),
    reopened,
  )
  let (_, confirmed_second) = update(
    dispatch,
    ProjectPicker(@project_picker.Msg::Confirm),
    listed,
  )
  // The first add's reply answers a confirm the user has moved past: it
  // must neither resolve nor clear the second's pending.
  let (_, ignored) = update_dev(
    dispatch,
    ProjectAddCommitted(added=first.path, paths=[first]),
    confirmed_second,
  )
  let (_, first_row) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [first], chat_root=None),
    ignored,
  )
  assert_true(first_row.dev().active_store is None)
  // The second's own reply resolves it, and its broadcast focuses it.
  let (_, resolved) = update_dev(
    dispatch,
    ProjectAddCommitted(added=second.path, paths=[first, second]),
    first_row,
  )
  let (_, focused) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [first, second], chat_root=None),
    resolved,
  )
  assert_eq(focused.dev().active_store, Some(second))
}

///|
test "a failed add leaves later project commits unfocused" {
  let dispatch = test_dispatch()
  let picked = @interop.ChannelId::Local.test_resource("/home/u/proj")
  let confirmed = confirmed_add(dispatch, picked)
  let (_, failed) = update_dev(dispatch, ProjectFailed("refused"), confirmed)
  // The refusal settled the pending focus; even the picked directory
  // arriving later (added by another client) must not steal the selection.
  let (_, after) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [picked], chat_root=None),
    failed,
  )
  assert_true(after.dev().active_store is None)
}

///|
test "a resolved add wins over the detach fallback in one snapshot" {
  let dispatch = test_dispatch()
  let gone = @interop.ChannelId::Local.test_resource("/gone")
  let picked = @interop.ChannelId::Local.test_resource("/home/u/proj")
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: project_checkout(gone),
    })
    .with_dev(dev => {
      ..dev.with_workspaces([gone]),
      active_store: Some(gone),
    })
  let (_, opened) = update(
    dispatch,
    PickProject(@interop.ChannelId::Local),
    model,
  )
  let (_, listed) = update(
    dispatch,
    ProjectPicker(
      @project_picker.Msg::Loaded(
        channel=Local,
        location=@project_picker.Location::Directory(picked.path),
        entries=[],
        generation=picker_generation(opened),
      ),
    ),
    opened,
  )
  let (_, confirmed) = update(
    dispatch,
    ProjectPicker(@project_picker.Msg::Confirm),
    listed,
  )
  let (_, resolved) = update_dev(
    dispatch,
    ProjectAddCommitted(added=picked.path, paths=[gone, picked]),
    confirmed,
  )
  // One snapshot detaches the active conversation's project and carries
  // the added row: the explicit add wins over fallback selection, and the
  // dead conversation leaves with its store.
  let (_, focused) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [picked], chat_root=None),
    resolved,
  )
  assert_eq(focused.dev().active_store, Some(picked))
  inspect(focused.active_session, content="")
  assert_true(focused.conversations.is_empty())
}

///|
test "confirm waits for an in-flight navigation" {
  let dispatch = test_dispatch()
  let picked = @interop.ChannelId::Local.test_resource("/home/u")
  let (_, opened) = update(
    dispatch,
    PickProject(@interop.ChannelId::Local),
    test_model(),
  )
  let (_, loaded) = update(
    dispatch,
    ProjectPicker(
      @project_picker.Msg::Loaded(
        channel=Local,
        location=@project_picker.Location::Directory(picked.path),
        entries=[],
        generation=picker_generation(opened),
      ),
    ),
    opened,
  )
  // A paste (or folder click) starts a navigation: the shown listing is
  // stale, so Enter right now must not attach the previous directory.
  let (_, navigating) = update(
    dispatch,
    ProjectPicker(@project_picker.Msg::Navigate("/home/u/proj")),
    loaded,
  )
  let (_, held) = update(
    dispatch,
    ProjectPicker(@project_picker.Msg::Confirm),
    navigating,
  )
  assert_true(held.project_picker is Some(_))
  assert_true(held.pending_project_adoption is None)
}

///|
/// Classification comes from the host's managed root, never a display name.
fn DeviceState::is_chat_workspace(
  self : DeviceState,
  path : @common.Uri,
) -> Bool {
  is_chat_workspace(self.channel, self.chat_root, path)
}

///|
fn is_chat_workspace(
  channel : @interop.ChannelId,
  chat_root : Result[@common.Uri, String]?,
  path : @common.Uri,
) -> Bool {
  guard chat_root is Some(Ok(root)) &&
    @resource.belongs_to(root, channel) &&
    @resource.belongs_to(path, channel) else {
    return false
  }
  path.path.has_prefix(root.path + "/")
}

///|
fn Model::awaited_project(
  self : Model,
  channel : @interop.ChannelId,
) -> @common.Uri? {
  match self.pending_project_adoption {
    Some(AwaitingCatalog(host, target)) if host == channel => Some(target)
    _ => None
  }
}

///|
// Both workspace.add and GitHub import commit before replying. The
// broadcast can arrive on either side of the reply, especially over SSH.
fn open_registered_project(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  channel : @interop.ChannelId,
  target : @common.Uri,
) -> (@cmd.Cmd, Model) {
  let cleared = { ..model, pending_project_adoption: None, }
  guard model.device_state(channel) is Some(dev) else {
    return (@cmd.none, cleared)
  }
  if dev.has_workspace(target) {
    // Registration or reopening verifies that the directory exists again.
    let dev = dev.map_workspace(target, ws => { ..ws, missing: false, })
    let (cmd, focused) = focus_added_project(
      dispatch,
      channel,
      target,
      cleared.replace_device(dev),
    )
    return (@cmd.batch([cmd, reveal_active_project()]), focused)
  }
  // Fence reads issued before the commit. A fresh list can finish the
  // switch even when an idempotent registration sends no broadcast.
  let generation = dev.projects_request_generation + 1
  (
    fetch_projects(
      dispatch,
      channel,
      dev.connection_generation,
      generation,
      for_switch=true,
    ),
    {
      ..model.replace_device({
        ..dev,
        projects_request_generation: generation,
        projects_before_list: None,
      }),
      pending_project_adoption: Some(AwaitingCatalog(channel, target)),
    },
  )
}

///|
fn adopt_picked_directory(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  path : String,
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard @resource.of_path(channel, path) is Some(picked) else {
    return model.notify_error(
      dispatch, "The selected folder returned an invalid path.",
    )
  }
  guard model.device_state(channel) is Some(dev) else {
    return (@cmd.none, model)
  }
  (
    add_project(dispatch, channel, path),
    {
      ..model,
      pending_project_adoption: Some(
        Registering(
          channel,
          requested=path,
          picked~,
          known=dev.workspace_uris(),
        ),
      ),
    },
  )
}

///|
test "reordering projects updates device order optimistically and guards invalid drops" {
  let dispatch = test_dispatch()
  let a = @interop.ChannelId::Local.test_resource("/work/a")
  let b = @interop.ChannelId::Local.test_resource("/work/b")
  let c = @interop.ChannelId::Local.test_resource("/work/c")
  let remote = @interop.ChannelId::Remote("ssh-1").test_resource("/work/remote")
  let base = test_model().with_dev(dev => {
    ..dev
    .with_workspaces([a, b, c])
    .with_worktrees(a, test_worktree_rows(), generation=2)
    .with_workspace_settings(a, true, generation=3),
    project_catalog: Some(Ok(())),
  })
  let gen_before = base.dev().projects_request_generation
  let sessions_gen = base.dev().sessions_request_generation

  // Move C before A optimistically while preserving each workspace's mirrors.
  let (_, moved) = update(dispatch, ReorderProject(Local, c, a, Before), base)
  assert_eq(moved.dev().workspace_uris(), [c, a, b])
  assert_eq(moved.dev().projects_request_generation, gen_before + 1)
  assert_eq(moved.dev().sessions_request_generation, sessions_gen)
  assert_true(moved.dev().workspace_settings_row(a) is Some(_))

  // A matching post-commit pure-reorder broadcast updates order without
  // re-fetching sessions or worktrees.
  let (_, echoed) = update_dev(
    dispatch,
    ProjectsChanged(names={}, [c, a, b], chat_root=None),
    moved,
  )
  assert_eq(echoed.dev().workspace_uris(), [c, a, b])
  assert_eq(echoed.dev().sessions_request_generation, sessions_gen)
  assert_eq(
    echoed.dev().worktrees_request_generation,
    moved.dev().worktrees_request_generation,
  )

  // Move C after B.
  let (_, moved_after) = update(
    dispatch,
    ReorderProject(Local, c, b, After),
    echoed,
  )
  assert_eq(moved_after.dev().workspace_uris(), [a, b, c])

  // No-op drops (same slot or same project) and cross-channel drops do not
  // mutate order or advance the generation token.
  let noop_gen = moved_after.dev().projects_request_generation
  let (_, same_slot) = update(
    dispatch,
    ReorderProject(Local, a, b, Before),
    moved_after,
  )
  assert_eq(same_slot.dev().projects_request_generation, noop_gen)
  let (_, cross_channel) = update(
    dispatch,
    ReorderProject(Local, a, remote, After),
    moved_after,
  )
  assert_eq(cross_channel.dev().projects_request_generation, noop_gen)

  // Offline devices refuse reorders until reconnected.
  let offline = moved_after.with_dev(dev => {
    ..dev,
    bridge: BridgeLost("offline"),
  })
  let (_, refused) = update(
    dispatch,
    ReorderProject(Local, c, a, Before),
    offline,
  )
  assert_eq(refused.dev().workspace_uris(), [a, b, c])
  assert_eq(refused.dev().projects_request_generation, noop_gen)
}

///|
test "failed project reorder surfaces notice and reconciles current generation only" {
  let dispatch = test_dispatch()
  let a = @interop.ChannelId::Local.test_resource("/work/a")
  let b = @interop.ChannelId::Local.test_resource("/work/b")
  let base = test_model().with_dev(dev => {
    ..dev.with_workspaces([a, b]),
    project_catalog: Some(Ok(())),
  })
  let (_, moved) = update(dispatch, ReorderProject(Local, b, a, Before), base)
  let reorder_gen = moved.dev().projects_request_generation

  // A failure for a superseded generation surfaces the notice without starting
  // a stale reconciliation read.
  let (_, stale_failed) = update_dev(
    dispatch,
    ProjectReorderFailed(
      message="stale failure",
      connection_generation=moved.dev().connection_generation,
      request_generation=reorder_gen - 1,
    ),
    moved,
  )
  assert_eq(stale_failed.dev().projects_request_generation, reorder_gen)

  // A failure for the current generation bumps the token to fetch canonical
  // disk order back from the host.
  let (_, failed) = update_dev(
    dispatch,
    ProjectReorderFailed(
      message="disk read-only",
      connection_generation=moved.dev().connection_generation,
      request_generation=reorder_gen,
    ),
    moved,
  )
  assert_eq(failed.dev().projects_request_generation, reorder_gen + 1)
  assert_true(!failed.notifications.is_empty())
}

///|
test "folded project preferences parse safely, stay bounded, and clear on detach" {
  let dispatch = test_dispatch()
  let a = @interop.ChannelId::Local.test_resource("/work/a")
  let b = @interop.ChannelId::Local.test_resource("/work/b")
  let key_a = @project.Id(
    source="openseek.projects",
    channel="local",
    root=a.path,
  ).key()
  let key_b = @project.Id(
    source="openseek.projects",
    channel="local",
    root=b.path,
  ).key()

  // Parser ignores non-strings, blanks, and duplicates while respecting cap.
  assert_eq(
    parse_string_list(
      "[\"\{key_a}\", \"\", 7, \"\{key_a}\", \"\{key_b}\"]",
      limit=2,
    ),
    [key_a, key_b],
  )
  assert_eq(parse_string_list("not json", limit=4), [])

  let base = test_model().with_dev(dev => dev.with_workspaces([a, b]))
  let (_, loaded) = update(dispatch, FoldedProjectsLoaded([key_b]), base)
  assert_false(loaded.same_workspace_overview(base))
  let inputs = loaded.work_project_inputs(loaded.dev())
  assert_false(inputs[0].initial_folded)
  assert_true(inputs[1].initial_folded)

  // Toggling fold updates the newest-first list and marks the row folded.
  let (_, folded_a) = update(dispatch, ProjectFoldToggled(key_a, true), loaded)
  assert_eq(folded_a.folded_projects, [key_a, key_b])

  // Unfolding removes the key.
  let (_, unfolded_a) = update(
    dispatch,
    ProjectFoldToggled(key_a, false),
    folded_a,
  )
  assert_eq(unfolded_a.folded_projects, [key_b])

  // Requesting detach does not speculatively erase fold state before the host
  // commits; only the committed registry snapshot clears it.
  let (_, detach_requested) = update(
    dispatch,
    RemoveProject(Local, b),
    unfolded_a,
  )
  assert_eq(detach_requested.folded_projects, [key_b])
  let (_, committed_detach) = update(
    dispatch,
    FromDevice(Local, ProjectsChanged(names={}, [a], chat_root=None)),
    detach_requested,
  )
  assert_eq(committed_detach.folded_projects, [])
}

///|
fn DeviceState::project_label(self : DeviceState, root : @common.Uri) -> String {
  self.project_names.get(root.path).unwrap_or_else(() => @resource.label(root))
}

///|
fn Model::host_project_label(self : Model, root : @common.Uri) -> String {
  self
  .focused_device()
  .map_or(@resource.label(root), dev => dev.project_label(root))
}

///|
test "missing directory after registration reports failed switch" {
  let dispatch = test_dispatch()
  let target = @interop.ChannelId::Local.test_resource("/home/u/new")
  let model = test_model()
  let (_, waiting) = open_registered_project(dispatch, model, Local, target)
  let (_, after) = update_dev(
    dispatch,
    ProjectsLoaded(
      names=Map([(target.path, "example/new")]),
      model.dev().workspace_uris() + [target],
      missing=[target],
      conversation_workspace=None,
      chat_root=None,
      connection_generation=waiting.dev().connection_generation,
      request_generation=waiting.dev().projects_request_generation,
    ),
    waiting,
  )
  assert_true(after.dev().project_missing(target))
  assert_true(after.pending_project_adoption is None)
  assert_true(after.active_session == model.active_session)
  assert_false(after.composer_input().presentation.disabled)
  assert_true(after.notifications.length() > 0)
}

///|
test "opening a GitHub project already attached by folder should retain its full name" {
  let dispatch = test_dispatch()
  let picked = @interop.ChannelId::Local.test_resource(
    "/home/u/.openseek/github-projects/key/core",
  )
  let confirmed = confirmed_add(dispatch, picked)
  let paths = confirmed.dev().workspace_uris() + [picked]
  let (_, arrived) = update_dev(
    dispatch,
    ProjectsChanged(names={}, paths, chat_root=None),
    confirmed,
  )
  let (_, registered) = update_dev(
    dispatch,
    ProjectAddCommitted(added=picked.path, paths~),
    arrived,
  )
  assert_true(registered.dev().has_workspace(picked))
  let (_, after) = open_github_project(dispatch, registered, Some(Local), {
    id: ProjectId(picked.path),
    name: "example/core",
  })
  assert_eq(after.dev().project_label(picked), "example/core")
}
