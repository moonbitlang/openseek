///|
test "reopening the same loading file counts as an open even with unchanged dock tabs" {
  for base in [desktop_model(), integrated_cloud_model()] {
    guard base.ready_workspace_root() is Some(root) else {
      fail("missing workspace")
    }
    let file = @resource.join_relative(root, Relative("pending.mbt"))
    let dispatch = test_dispatch()
    let (_, first) = open_editor_resource(dispatch, base, file, None)
    let closed = { ..first, right_panel_open: false, }
    let (_, next) = open_editor_resource(
      dispatch,
      closed,
      file,
      Some(@common.Range(2, 3, 2, 3)),
    )
    assert_eq(@dock.active_file(next.dock_state()), Some(file))
    assert_true(next.file_panel.docs[file].state is TabLoading)
    assert_true(next.opened_editor_since(closed))
    assert_false(closed.begin_editor_navigation().opened_editor_since(closed))
    let (_, toggled) = update(dispatch, ToggleRightPanel, closed)
    assert_true(toggled.right_panel_open)
    assert_false(toggled.opened_editor_since(closed))
  }
}

///|
test "a hidden sidebar reveals a first submission once and drops it on navigation" {
  let dispatch = test_dispatch()
  let draft = test_model().with_sidebar_open(false)
  let (_, empty) = update(dispatch, Send, draft)
  assert_true(empty.sidebar.pending_reveal is None)
  let (_, sent) = update(
    dispatch,
    Send,
    draft.replace_conversation({ ..draft.active(), task: "first prompt", }),
  )
  assert_false(sent.sidebar_open())
  assert_true(
    sent.sidebar.pending_reveal is Some(row) &&
    sent.conversation_selection().unwrap().matches_id(row),
  )
  let (_, opened) = update(dispatch, ToggleSidebar, sent)
  assert_true(opened.sidebar_open())
  assert_true(opened.sidebar.pending_reveal is None)
  let idle = opened
    .with_sidebar_open(false)
    .replace_conversation({
      ..opened.active(),
      run: NoRun(ended=Some(RunFinished(Completed))),
      pending_prompt: None,
      task: "second prompt",
    })
  let (_, again) = update(dispatch, Send, idle)
  assert_true(again.active().run is Starting(..))
  assert_true(again.sidebar.pending_reveal is None)
  let (_, left) = update(
    dispatch,
    OpenSessionIn(sent.focused, "other", sent.active().store()),
    sent,
  )
  assert_true(left.sidebar.pending_reveal is None)
}

///|
test "only a foreground Cloud creation can request a sidebar reveal" {
  let dispatch = test_dispatch()
  let (_, draft) = update(
    dispatch,
    CloudAction(@cloud.Create),
    integrated_cloud_model().with_sidebar_open(false),
  )
  let sending = submit_blank_cloud(draft)
  assert_true(sending.sidebar.pending_reveal is None)
  let reply = CloudAction(
    @cloud.Created(
      sending.cloud.epoch,
      sending.cloud.creation.unwrap().request,
      "new-cloud",
    ),
  )
  let (_, created) = update(dispatch, reply, sending)
  assert_true(
    created.sidebar.pending_reveal is Some(id) &&
    id.source() == @conversation.CloudLive &&
    id.conversation() == "new-cloud",
  )
  let (_, switched) = update(
    dispatch,
    OpenCloudConversation(account="fixture-user", session="cloud-a"),
    sending,
  )
  let (_, late) = update(dispatch, reply, switched)
  assert_true(late.sidebar.pending_reveal is None)
}

///|
test "artifact followup modal counts as a covering overlay and hides native browser views" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("http://127.0.0.1:5173/"),
    model,
  )
  let rect : @preview.Rect = { x: 480, y: 46, width: 640, height: 700, }
  let (_, shown) = update(dispatch, Browser(PaneMeasured(rect~)), model)
  assert_eq(shown.browser_chrome.shown(), Some(1))
  let slot = shown.transcript_slot().map(slot => slot.key()).unwrap_or("")
  let (_, covered) = update(
    dispatch,
    ArtifactFollowupRequested(
      slot~,
      prompt="Follow up",
      title="Artifact",
      snapshot=None,
    ),
    shown,
  )
  assert_true(covered.artifact_followup is Some(_))
  assert_true(covering_overlay(covered))
  assert_true(desired_browser_view(covered) is None)
  assert_true(covered.browser_chrome.shown() is None)
  let (_, dismissed) = update(dispatch, ArtifactFollowupDismissed, covered)
  assert_true(dismissed.artifact_followup is None)
  let (_, restored) = update(dispatch, Browser(PaneMeasured(rect~)), dismissed)
  assert_eq(restored.browser_chrome.shown(), Some(1))
}

///|
test "navigating away from Settings also cancels a pending device removal dialog" {
  let dispatch = test_dispatch()
  let base = test_model()
  let confirming = {
    ..base,
    settings_open: true,
    console: {
      ..base.console,
      device_removal: Confirming(id="dev-1", name="Remote Box"),
    },
  }
  let (_, next) = update(dispatch, NewChat, confirming)
  assert_true(!next.settings_open)
  assert_true(next.console.device_removal is Idle)
}

///|
test "ApiSetupState preserves dismissal across closes until a usable endpoint re-arms it" {
  assert_true(ApiSetupState::Open.close() is Armed)
  assert_true(ApiSetupState::Armed.close() is Armed)
  assert_true(ApiSetupState::Dismissed.close() is Dismissed)
  let dispatch = test_dispatch()
  let keyless = test_model().with_host_endpoint(deepseek_key_saved=false)
  let open = keyless.settle_api_setup()
  assert_true(open.api_setup is Open)
  let (_, dismissed) = update(dispatch, DismissApiSetup, open)
  assert_true(dismissed.api_setup is Dismissed)
  let (_, settings) = update(dispatch, OpenSetup, dismissed)
  assert_true(settings.api_setup is Dismissed)
  assert_true(settings.reset_api_setup().api_setup is Dismissed)
  let ready = settings
    .with_host_endpoint(deepseek_key_saved=true)
    .settle_api_setup()
  assert_true(ready.api_setup is Armed)
}

///|
test "expanding the right panel on narrow closes only the drawer and keeps desktop sidebar preference" {
  let dispatch = test_dispatch()
  let wide = {
    ..test_model(),
    narrow: false,
    right_panel_open: true,
    right_panel_expanded: false,
  }.with_sidebar_open(true)
  let (_, narrow) = update(dispatch, ViewportResized(width=390), wide)
  let (_, drawer_open) = update(dispatch, ToggleSidebar, narrow)
  assert_true(drawer_open.sidebar.desktop_open)
  assert_true(drawer_open.sidebar.drawer_open)
  let (_, expanded) = update(dispatch, ToggleRightPanelExpanded, drawer_open)
  assert_false(expanded.sidebar.drawer_open)
  assert_true(expanded.sidebar.desktop_open)
  let (_, back_wide) = update(dispatch, ViewportResized(width=1280), expanded)
  assert_true(back_wide.sidebar_open())
}

///|
test "native_dialog_ops closes outgoing dialogs before showing replacements and preserves nesting" {
  let dispatch = test_dispatch()
  let open_setup = { ..test_model(), api_setup: Open, }
  let (_, settings) = update(dispatch, OpenSetup, open_setup)
  assert_true(
    native_dialog_ops(open_setup, settings)
    is [Close("api-setup-dialog"), Show("settings-dialog")],
  )
  let confirming = {
    ..settings,
    console: {
      ..settings.console,
      device_removal: Confirming(id="dev-1", name="Remote Box"),
    },
  }
  let (_, closed_all) = update(dispatch, NewChat, confirming)
  assert_true(
    native_dialog_ops(confirming, closed_all)
    is [Close("remove-device-dialog"), Close("settings-dialog")],
  )
  assert_true(
    native_dialog_ops(closed_all, confirming)
    is [Show("settings-dialog"), Show("remove-device-dialog")],
  )
}

///|
test "migrated confirmation and detail modals do not emit native_dialog_ops" {
  let dispatch = test_dispatch()
  let base = test_model()
  // 1. delete_confirm (including stacked on top of settings-dialog)
  let settings = { ..base, settings_open: true, }
  let delete_open = {
    ..settings,
    delete_confirm: Open(
      CloudDelete(account="fixture-user", session="cloud-a", title="Cloud chat"),
    ),
  }
  assert_true(delete_open.web_delete_open())
  assert_true(delete_open.delete_dialog_input() is Some(_))
  assert_true(native_dialog_ops(settings, delete_open).is_empty())
  let delete_closed = {
    ..delete_open,
    delete_confirm: delete_open.delete_confirm.close(),
  }
  assert_false(delete_closed.web_delete_open())
  assert_true(delete_closed.delete_dialog_input() is None)
  assert_true(native_dialog_ops(delete_open, delete_closed).is_empty())
  // 2. archive_confirm
  let archive_open = {
    ..base,
    archive_confirm: Some({
      channel: Local,
      session: "desktop-test",
      refusal: {
        worktree: "wt-1",
        dirty_paths: ["src/main.mbt"],
        dirty_path_count: 1,
      },
    }),
  }
  assert_true(covering_overlay(archive_open))
  assert_true(native_dialog_ops(base, archive_open).is_empty())
  assert_true(native_dialog_ops(archive_open, base).is_empty())
  // 3. cloud_subagents
  let subagents_open = {
    ..base,
    cloud_subagents: Some({
      owner: Cloud(account="fixture-user", session="cloud-a"),
      epoch: 1,
      child: "cloud-a-sr-1",
      content: None,
      preview: None,
    }),
  }
  assert_true(covering_overlay(subagents_open))
  assert_true(native_dialog_ops(base, subagents_open).is_empty())
  assert_true(native_dialog_ops(subagents_open, base).is_empty())
  // 4. artifact_followup
  let slot = base.transcript_slot().map(slot => slot.key()).unwrap_or("")
  let (_, followup_open) = update(
    dispatch,
    ArtifactFollowupRequested(
      slot~,
      prompt="Follow up",
      title="Artifact",
      snapshot=None,
    ),
    base,
  )
  assert_true(
    followup_open.artifact_followup_dialog_input()
    is Some({ can_send: true, .. }),
  )
  assert_true(native_dialog_ops(base, followup_open).is_empty())
  let (_, followup_closed) = update(
    dispatch,
    ArtifactFollowupDismissed,
    followup_open,
  )
  assert_true(followup_closed.artifact_followup_dialog_input() is None)
  assert_true(native_dialog_ops(followup_open, followup_closed).is_empty())
  // 5. self_update restart confirm
  let (_, downloaded) = update(
    dispatch,
    SelfUpdate(
      CheckFinished(
        result=Available(
          version="0.2.0",
          installable=true,
          unavailable_reason=None,
        ),
        explicit=false,
      ),
    ),
    base,
  )
  let (_, staged) = update(
    dispatch,
    SelfUpdate(Downloaded(version="0.2.0")),
    downloaded,
  )
  let busy = staged.replace_conversation({
    ..staged.active(),
    run: Starting(submission_id="sub-1"),
  })
  let (_, restart_open) = update(dispatch, SelfUpdate(ActionClicked), busy)
  assert_true(restart_open.self_update.confirming_restart())
  assert_true(covering_overlay(restart_open))
  assert_true(native_dialog_ops(busy, restart_open).is_empty())
  let (_, restart_closed) = update(
    dispatch,
    SelfUpdate(CancelRestart),
    restart_open,
  )
  assert_false(restart_closed.self_update.confirming_restart())
  assert_true(native_dialog_ops(restart_open, restart_closed).is_empty())
}
