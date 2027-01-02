///|
fn cloud_checkout_row(present : Bool) -> WorktreeRow {
  { name: "wt-1", present, path: None, sessions: ["cloud-a", "cloud-b"], }
}

///|
fn cloud_worktree_model() -> Model {
  let model = project_model()
  let row = {
    ..model.cloud.sessions[0],
    generating: false,
    location: Known(
      Worktree(
        @workspace_types.ProjectId("one"),
        @workspace_types.WorktreeId("wt-1"),
      ),
    ),
  }
  { ..model, cloud: { ..model.cloud, sessions: [row], }, }
}

///|
test "local, SSH and Cloud agree on missing and restored worktree access" {
  let id = "cloud-a"
  let model = cloud_worktree_model()
  let project = @workspace_types.ProjectId("one")
  for
    channel in [@interop.ChannelId::Local, @interop.ChannelId::Remote("devbox")] {
    let store = channel.test_resource("/proj")
    let root = channel.test_resource("/proj/.worktrees/wt-1")
    let dev = empty_device_state(channel).with_workspaces([store])
    let conv = {
      ..test_conversation(),
      device: channel,
      session_id: id,
      checkout: worktree_checkout(store, "wt-1"),
    }
    let mut model = {
      ..model,
      devices: [Device::active(dev)],
      conversations: [conv],
    }
    for present in [true, false, true] {
      let row = cloud_checkout_row(present)
      let (_, next) = update_device_msg(
        test_dispatch(),
        channel,
        WorktreesChanged([{ ..row, path: Some(root), }], workspace=store),
        model,
      )
      let registry = next
      .device_state(channel)
      .unwrap()
      .workspace(store)
      .unwrap().worktrees.unwrap()
      model = {
        ..next,
        cloud: { ..next.cloud, worktrees: Map([(project, registry)]), },
      }
      assert_eq(model.conversation_root(conv) == Some(root), present)
      assert_eq(model.cloud.can_launch(id), present)
      assert_eq(
        model.worktree_recovery(Host({ channel, session: id, })) is Some(_),
        !present,
      )
      assert_eq(model.cloud.checkout_missing(id), !present)
    }
  }
}

///|
test "a missing Cloud checkout blocks work until repair succeeds, even across late replies" {
  let retired = @terminal.Command::retire_session(
    channel=Cloud(account="fixture-user", session="cloud-a", epoch=3),
    session="cloud-a",
  )
  let mut closes = 0
  let dispatch = @cmd.Emit(msg => {
    if msg is TerminalCommand(command) && command == retired {
      closes += 1
    }
    @cmd.none
  })
  let id = "cloud-a"
  let (_, opening) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session=id),
    cloud_worktree_model(),
  )
  assert_eq(closes, 0)
  let reply = (model : Model, request : Int32, present : Bool) => {
    let rows = [cloud_checkout_row(present)]
    update(
      dispatch,
      CloudAction(@cloud.CheckoutLoaded(3, request, Ok(rows))),
      model,
    ).1
  }
  let request = opening.cloud.sequence
  let missing = reply(opening, request, false)
  assert_true(missing.cloud.checkout_missing(id))
  assert_eq(closes, 1)
  assert_false(missing.cloud.can_launch(id))
  assert_true(file_ctx(missing).root() is None)
  let (_, blocked) = update(dispatch, OpenFile("src/file.mbt"), missing)
  assert_true(@dock.active_file(blocked.dock_state()) is None)
  let (_, preview) = update(
    dispatch,
    OpenFile("scratch/artifact/page.html"),
    missing,
  )
  assert_true(preview.file_panel_visible())
  assert_true(file_ctx(preview).has_independent_preview())
  assert_true(file_ctx(preview).root() is None)
  assert_true(missing.quick_open_target() is None)
  assert_false(terminal_target(missing).readiness() is @terminal.Ready)
  guard missing.cloud_composer_input() is Some(input) else {
    fail("missing composer")
  }
  assert_true(
    input.presentation.context.any(item => {
      item is @composer.MissingWorktreeNoticeComponent(_)
    }),
  )
  let (_, repairing) = update_composer_action(
    dispatch,
    @composer.MissingWorktreeRebuildRequested(identity=input.identity),
    missing,
  )
  assert_true(repairing.cloud.sequence > request)
  assert_true(
    repairing.cloud_composer_input().unwrap().presentation.context.any(item => {
      item is @composer.MissingWorktreeNoticeComponent({ enabled: false, .. })
    }),
  )
  let stale = reply(repairing, request, true)
  assert_false(stale.cloud.can_launch(id))
  let repaired = reply(stale, repairing.cloud.sequence, true)
  assert_true(repaired.cloud.can_launch(id))
  assert_true(file_ctx(repaired).root() is Some(_))
  assert_true(repaired.quick_open_target() is Some(_))
  assert_true(terminal_target(repaired).readiness() is @terminal.Ready)
}

///|
fn Model::step_cloud(self : Model, message : Msg) -> Model {
  update(test_dispatch(), message, self).1
}

///|
fn Model::delete_reply(
  self : Model,
  removal : @protocol.CheckoutRemoval?,
) -> Msg {
  let id = "cloud-a"
  CloudAction(
    @cloud.DeleteChecked(
      self.cloud.epoch,
      id,
      self.cloud.deletions[id],
      removal,
    ),
  )
}

///|
test "a project confirmation supersedes a delayed checkout deletion preview" {
  let checking = cloud_worktree_model().step_cloud(
    DeleteCloudSession(
      account="fixture-user",
      session="cloud-a",
      confirmed=false,
    ),
  )
  let project = checking.step_cloud(
    RequestCloudProjectDelete(cloud_project_row("two")),
  )
  guard project.delete_confirm is Open(CloudProjectDelete(..)) else {
    fail("project not selected")
  }
  let late = project.step_cloud(checking.delete_reply(None))
  assert_true(late.delete_confirm == project.delete_confirm)
  let replacement = late.step_cloud(
    RequestCloudProjectDelete(cloud_project_row("one")),
  )
  assert_true(replacement.delete_confirm != project.delete_confirm)
  let stale = replacement.step_cloud(
    ConfirmDeleteSession(project.delete_confirm),
  )
  assert_true(stale.delete_confirm == replacement.delete_confirm)
  assert_true(stale.cloud.project_request is None)
  let confirmed = late.step_cloud(ConfirmDeleteSession(late.delete_confirm))
  assert_true(confirmed.cloud.project_request is Some(_))
  assert_true(confirmed.cloud.deletions.is_empty())
}

///|
test "Cloud archive uses the shared discard prompt only for the pending edit" {
  let id = "cloud-a"
  let saving = cloud_worktree_model().step_cloud(
    SetArchived(Cloud(account="fixture-user", session=id), true),
  )
  let request = saving.cloud.metadata_saves[id].request
  let refused = CloudAction(
    @cloud.ArchiveRefused(
      3,
      id,
      request,
      test_archive_refusal(dirty_paths=["draft"], dirty_path_count=1),
    ),
  )
  let staged = saving.step_cloud(refused)
  assert_true(
    staged.archive_confirm is Some({ owner: Cloud(session="cloud-a", ..), .. }),
  )
  // A newly-created checkout is already bound before its catalog row arrives.
  let project = @workspace_types.ProjectId("one")
  let fresh = {
    ..saving.cloud.sessions[0],
    location: Unresolved(Some(project)),
  }
  let cloud = {
    ..saving.cloud,
    sessions: [fresh],
    worktrees: Map([
      (project, { rows: [cloud_checkout_row(true)], generation: 1, }),
    ]),
  }
  let pending = { ..saving, cloud, }.step_cloud(refused)
  assert_true(pending.archive_confirm is Some(_))
  let cancelled = staged.step_cloud(CancelArchiveDiscard)
  assert_false(cancelled.cloud.is_archived(id))
  assert_true(cancelled.cloud.metadata_saves.is_empty())
  let confirmed = staged.step_cloud(
    ConfirmArchiveDiscard(staged.archive_confirm.unwrap()),
  )
  assert_true(confirmed.cloud.metadata_saves[id].request > request)
  let stale = confirmed.step_cloud(refused)
  assert_true(stale.archive_confirm is None)
}

///|
test "native confirmation of a new conversation cannot skip the checkout preview" {
  let model = cloud_worktree_model()
  let row = {
    ..model.cloud.sessions[0],
    location: Unresolved(Some(@workspace_types.ProjectId("one"))),
  }
  let model = { ..model, cloud: { ..model.cloud, sessions: [row], }, }
  let checking = model.step_cloud(
    DeleteCloudSession(account="fixture-user", session=row.id, confirmed=true),
  )
  let preview = checking.step_cloud(
    checking.delete_reply(
      Some({ worktree: "wt-1", dirty_paths: ["draft"], dirty_path_count: 1, }),
    ),
  )
  assert_true(
    preview.delete_confirm is Open(ChatDelete({ checkout: Some(_), .. })),
  )
}

///|
test "Cloud deletion asks again if another member left after the preview" {
  let id = "cloud-a"
  let checking = cloud_worktree_model().step_cloud(
    DeleteCloudSession(account="fixture-user", session=id, confirmed=false),
  )
  assert_true(checking.delete_confirm is Empty)
  let shared = checking.step_cloud(checking.delete_reply(None))
  assert_true(shared.delete_confirm is Open(ChatDelete({ checkout: None, .. })))
  let deleting = shared.step_cloud(ConfirmDeleteSession(shared.delete_confirm))
  let checkout : @protocol.CheckoutRemoval = {
    worktree: "wt-1",
    dirty_paths: ["draft"],
    dirty_path_count: 1,
  }
  let changed = deleting.step_cloud(deleting.delete_reply(Some(checkout)))
  let (message, enabled) = delete_prompt(
    English,
    changed.delete_confirm,
    changed.cloud,
  )
  assert_true(enabled && message.contains("draft") && !message.contains("wt-1"))
  let cancelled = changed.step_cloud(CancelDeleteSession)
  assert_true(cancelled.cloud.can_delete(id))
}
