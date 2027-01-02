///|
fn project_model() -> Model {
  let base = integrated_cloud_model()
  let id = @workspace_types.ProjectId("one")
  let other = @workspace_types.ProjectId("two")
  let row = base.cloud.sessions[0]
  {
    ..base,
    cloud: {
      ..base.cloud,
      projects: [{ id, name: "Core", }, { id: other, name: "Core", }],
      sessions: [
        { ..row, location: Known(Project(id)), generating: true, },
        { ..row, id: "old", location: Known(Project(id)), archived: true, },
        { ..row, id: "other", location: Known(Project(other)), },
      ],
    },
  }
}

///|
fn cloud_project_row(root : String) -> @project.Id {
  @project.Id(source="cloud.projects", channel="fixture-user", root~)
}

///|
test "only the selected project can enable a fresh worktree on a Cloud draft" {
  let dispatch = test_dispatch()
  let (_, one) = update(
    dispatch,
    NewCloudProjectChat("fixture-user", "one"),
    project_model(),
  )
  guard one.cloud.creation is Some({ availability: Checking(first), .. }) else {
    fail("missing Git check")
  }
  let (_, two) = update(
    dispatch,
    NewCloudProjectChat("fixture-user", "two"),
    one,
  )
  guard two.cloud.creation is Some({ availability: Checking(second), .. }) else {
    fail("missing Git check after switching projects")
  }
  let (_, late) = update(
    dispatch,
    CloudAction(@cloud.WorktreeAvailability(3, first, Ok(true))),
    two,
  )
  assert_eq(late.cloud.draft_worktree_mode(), None)
  let (_, ready) = update(
    dispatch,
    CloudAction(@cloud.WorktreeAvailability(3, second, Ok(true))),
    late,
  )
  assert_eq(ready.cloud.draft_worktree_mode(), Some(false))
  let choose = SessionTray(ChooseWorktreeMode(true))
  let (_, fresh) = update(dispatch, choose, ready)
  assert_eq(fresh.cloud.draft_worktree_mode(), Some(true))
  let (_, back) = update(
    dispatch,
    NewCloudProjectChat("fixture-user", "one"),
    fresh,
  )
  assert_eq(back.cloud.draft_worktree_mode(), None)
  let (_, ignored) = update(dispatch, choose, back)
  assert_eq(ignored.cloud.draft_worktree_mode(), None)
}

///|
test "creating an empty Cloud project selects an unsent draft only after success" {
  let base = integrated_cloud_model()
  let (_, open) = update(test_dispatch(), EditCloudProjectName(None), base)
  let (_, blank) = update(test_dispatch(), SaveCloudProject, open)
  assert_true(blank.cloud.project_request is None)
  let (_, named) = update(
    test_dispatch(),
    CloudProjectNameChanged("Docs"),
    open,
  )
  let (_, pending) = update(test_dispatch(), SaveCloudProject, named)
  let request = pending.cloud.project_request.unwrap()
  let (_, duplicate) = update(test_dispatch(), SaveCloudProject, pending)
  assert_eq(duplicate.cloud.project_request, Some(request))
  let id = @workspace_types.ProjectId("docs")
  let reply = CloudAction(
    @cloud.ProjectReply(3, request, Ok(Saved({ id, name: "Docs", }))),
  )
  let (_, saved) = update(test_dispatch(), reply, pending)
  assert_true(saved.cloud_project_editor is None)
  assert_true(saved.cloud.sessions == base.cloud.sessions)
  assert_true(saved.cloud_draft_identity() is Some(_))
  assert_true(saved.cloud.draft_destination() == ExistingProject(id))
  assert_true(
    saved.chat_navigation_generation > base.chat_navigation_generation,
  )
  assert_eq(saved.cloud.project_name(id), Some("Docs"))
  let (_, switched) = update(
    test_dispatch(),
    CloudAction(@cloud.AccountChanged(Some("other"))),
    pending,
  )
  let (_, late) = update(test_dispatch(), reply, switched)
  assert_true(late.cloud == switched.cloud && late.cloud_project_editor is None)
}

///|
test "a late startup catalog keeps an empty project created during loading" {
  let base = integrated_cloud_model()
  let loading = {
    ..base.cloud,
    sessions: [],
    cached_catalog_pending: true,
    project_request: Some(1),
  }
  let fresh = @workspace_types.ProjectId("fresh")
  let (_, saved) = update(
    test_dispatch(),
    CloudAction(
      @cloud.ProjectReply(3, 1, Ok(Saved({ id: fresh, name: "New", }))),
    ),
    { ..base, cloud: loading, },
  )
  let (_, restored) = update(
    test_dispatch(),
    CloudAction(
      @cloud.CachedCatalog(3, [
        {
          session: "cached",
          title: Some("Old"),
          location: Some(Project("old", "Notes")),
        },
      ]),
    ),
    saved,
  )
  assert_eq(restored.cloud.project_name(fresh), Some("New"))
  assert_eq(
    restored.cloud.project_name(@workspace_types.ProjectId("old")),
    Some("Notes"),
  )
}

///|
test "rename preserves the selected chat, its project ID and same-name neighbors" {
  let base = project_model()
  let (_, open) = update(
    test_dispatch(),
    EditCloudProjectName(Some(cloud_project_row("one"))),
    base,
  )
  assert_true(open.cloud_project_editor is Some({ name: "Core", .. }))
  let (_, named) = update(
    test_dispatch(),
    CloudProjectNameChanged("New name"),
    open,
  )
  let (_, pending) = update(test_dispatch(), SaveCloudProject, named)
  let request = pending.cloud.project_request.unwrap()
  let (_, failed) = update(
    test_dispatch(),
    CloudAction(@cloud.ProjectReply(3, request, Err(Unreachable))),
    pending,
  )
  assert_true(
    failed.cloud_project_editor
    is Some({ name: "New name", error: Some(Unreachable), .. }),
  )
  assert_true(failed.cloud.projects == base.cloud.projects)
  let (_, retry) = update(test_dispatch(), SaveCloudProject, failed)
  let project = { ..base.cloud.projects[0], name: "New name", }
  let (_, saved) = update(
    test_dispatch(),
    CloudAction(
      @cloud.ProjectReply(
        3,
        retry.cloud.project_request.unwrap(),
        Ok(Saved(project)),
      ),
    ),
    retry,
  )
  assert_true(saved.cloud.projects == [project, base.cloud.projects[1]])
  assert_true(saved.cloud_identity() == base.cloud_identity())
  assert_true(saved.cloud.sessions == base.cloud.sessions)
}

///|
test "deleting a Cloud project confirms once and retires running and archived chats together" {
  let base = project_model()
  let (_, staged) = update(
    test_dispatch(),
    RequestCloudProjectDelete(cloud_project_row("one")),
    base,
  )
  assert_true(staged.delete_confirm is Open(CloudProjectDelete(..)))
  assert_true(staged.cloud.project_request is None)
  let (_, cancel) = update(test_dispatch(), CancelDeleteSession, staged)
  let (_, ignored) = update(
    test_dispatch(),
    ConfirmDeleteSession(cancel.delete_confirm),
    cancel,
  )
  assert_true(ignored.cloud == base.cloud)
  let (_, pending) = update(
    test_dispatch(),
    ConfirmDeleteSession(staged.delete_confirm),
    staged,
  )
  let request = pending.cloud.project_request.unwrap()
  let (_, failure) = update(
    test_dispatch(),
    CloudAction(@cloud.ProjectReply(3, request, Err(Unreachable))),
    pending,
  )
  assert_true(failure.cloud.sessions == base.cloud.sessions)
  assert_true(failure.cloud_identity() == base.cloud_identity())
  let id = base.cloud.projects[0].id
  let (_, deleted) = update(
    test_dispatch(),
    CloudAction(
      @cloud.ProjectReply(3, request, Ok(Removed(id, ["old", "cloud-a"]))),
    ),
    pending,
  )
  assert_true(deleted.cloud.projects == [base.cloud.projects[1]])
  assert_true(deleted.cloud.sessions is [{ id: "other", .. }])
  assert_true(deleted.cloud.retired.contains("old"))
  assert_false(deleted.cloud.conversations.contains("cloud-a"))
  assert_true(deleted.cloud_draft_identity() is Some(_))
  let (_, stale) = update(
    test_dispatch(),
    CloudAction(
      @cloud.Listed(
        3,
        base.cloud.list_request,
        base.cloud.sessions,
        projects=base.cloud.projects,
        allow_shell=None,
        etag=None,
        at_ms=0.0,
      ),
    ),
    deleted,
  )
  assert_true(stale.cloud.projects == deleted.cloud.projects)
}

///|
test "deleting the target of an unsent draft invalidates that draft" {
  let (_, draft) = update(
    test_dispatch(),
    NewCloudProjectChat("fixture-user", "one"),
    project_model(),
  )
  let (_, open) = update(
    test_dispatch(),
    RequestCloudProjectDelete(cloud_project_row("one")),
    draft,
  )
  let (_, pending) = update(
    test_dispatch(),
    ConfirmDeleteSession(open.delete_confirm),
    open,
  )
  let request = pending.cloud.project_request.unwrap()
  let (_, deleted) = update(
    test_dispatch(),
    CloudAction(
      @cloud.ProjectReply(
        3,
        request,
        Ok(Removed(draft.cloud.projects[0].id, [])),
      ),
    ),
    pending,
  )
  assert_true(deleted.cloud_draft_identity() != draft.cloud_draft_identity())
  assert_true(deleted.cloud.draft_destination() is Independent)
}

///|
test "one session ID resolves independently on this device, an SSH host and each Cloud account" {
  let base = project_model()
  let session = "cloud-a"
  let machine = @interop.ChannelId::Local
  let ssh = @interop.ChannelId::Remote("devbox")
  let store = ssh.test_resource("/Website")
  let id = @workspace_types.ProjectId("one")
  let tree = @workspace_types.WorktreeId("wt-1")
  let row = { ..base.cloud.sessions[0], location: Known(Worktree(id, tree)), }
  let model = {
    ..base,
    conversations: [
      empty_conversation(machine, session, machine.test_resource("/Website")),
      {
        ..empty_conversation(ssh, session, store),
        checkout: worktree_checkout(store, "wt-2"),
      },
    ],
    cloud: {
      ..base.cloud,
      sessions: [row, { ..row, id: "main", location: Known(Project(id)), }],
    },
  }
  assert_true(
    model.conversation_location(Host({ channel: machine, session, })) ==
    Some(Known(Project(@workspace_types.ProjectId("/Website")))),
  )
  assert_true(
    model.conversation_location(Host({ channel: ssh, session, })) ==
    Some(
      Known(
        Worktree(
          @workspace_types.ProjectId("/Website"),
          @workspace_types.WorktreeId("wt-2"),
        ),
      ),
    ),
  )
  assert_true(
    model.conversation_location(Cloud(account="fixture-user", session~)) ==
    Some(Known(Worktree(id, tree))),
  )
  assert_true(
    model.conversation_location(Cloud(account="other", session~)) is None,
  )
  let (groups, loose) = model.cloud_sidebar_groups()
  assert_true(loose.is_empty())
  let rows = groups[0].conversations
  assert_eq(rows.length(), 2)
  assert_eq(rows[0].label, rows[1].label)
  assert_eq(rows[0].title, rows[1].title)
}

///|
test "cloud project editor and folder picker project independently without root native_dialog_ops" {
  let base = integrated_cloud_model()
  assert_true(base.cloud_project_dialog_input() is None)
  assert_true(base.project_picker is None)

  let (_, cloud_open) = update(
    test_dispatch(),
    EditCloudProjectName(None),
    base,
  )
  assert_true(cloud_open.cloud_project_dialog_input() is Some(_))
  assert_true(cloud_open.project_picker is None)
  // ui/modal owns native <dialog> showModal/close for both modals.
  assert_true(native_dialog_ops(base, cloud_open).is_empty())

  let (_, cloud_closed) = update(
    test_dispatch(),
    CloseCloudProjectEditor,
    cloud_open,
  )
  assert_true(cloud_closed.cloud_project_dialog_input() is None)
  assert_true(native_dialog_ops(cloud_open, cloud_closed).is_empty())

  let (_, folder_open) = update(
    test_dispatch(),
    PickProject(@interop.ChannelId::Local),
    base,
  )
  assert_true(folder_open.project_picker is Some(_))
  assert_true(folder_open.cloud_project_dialog_input() is None)
  assert_true(native_dialog_ops(base, folder_open).is_empty())
}

///|
test "opening a Cloud conversation clears an active Cloud project editor" {
  let base = project_model()
  let (_, open) = update(test_dispatch(), EditCloudProjectName(None), base)
  let (_, named) = update(
    test_dispatch(),
    CloudProjectNameChanged("Notes"),
    open,
  )
  let (_, pending) = update(test_dispatch(), SaveCloudProject, named)
  let request = pending.cloud.project_request.unwrap()
  let (_, navigated) = update(
    test_dispatch(),
    OpenCloudConversation(account="fixture-user", session="other"),
    pending,
  )
  assert_true(navigated.cloud_project_editor is None)
  assert_true(navigated.cloud_project_dialog_input() is None)
  // A delayed save reply after navigating away updates the project catalog
  // without switching away from the opened Cloud conversation.
  let saved_id = @workspace_types.ProjectId("notes")
  let (_, late) = update(
    test_dispatch(),
    CloudAction(
      @cloud.ProjectReply(
        3,
        request,
        Ok(Saved({ id: saved_id, name: "Notes", })),
      ),
    ),
    navigated,
  )
  assert_true(late.cloud_project_editor is None)
  assert_eq(
    late.cloud_identity(),
    Some(@interop.Cloud(account="fixture-user", session="other")),
  )
  assert_eq(late.cloud.project_name(saved_id), Some("Notes"))
}
