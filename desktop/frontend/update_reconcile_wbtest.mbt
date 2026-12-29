///|
test "reopening the same loading file counts as an open even with unchanged dock tabs" {
  for base in [desktop_model(), integrated_cloud_model()] {
    guard base.ready_workspace_root() is Some(root) else {
      fail("missing workspace")
    }
    let file = @resource.join_relative(root, Relative("pending.mbt"))
    let dispatch = test_dispatch()
    let (_, first) = open_editor_resource(
      dispatch,
      base,
      file,
      None,
      editor_open=EditorOpen::new(),
    )
    let closed = { ..first, right_panel_open: false, }
    let editor_open = EditorOpen::new()
    let (_, next) = open_editor_resource(
      dispatch,
      closed,
      file,
      Some(@common.Range(2, 3, 2, 3)),
      editor_open~,
    )
    assert_eq(@dock.active_file(next.dock_state()), Some(file))
    assert_true(next.file_panel.docs[file].state is TabLoading)
    assert_true(editor_open.matches_active_file(next))
    let other = @resource.join_relative(root, Relative("other.mbt"))
    let changed = next.with_dock_state(
      @dock.open_file(next.dock_state(), other),
    )
    assert_false(editor_open.matches_active_file(changed))
    let toggle_open = EditorOpen::new()
    let (_, toggled) = update_msg(
      dispatch,
      ToggleRightPanel,
      closed,
      editor_open=toggle_open,
    )
    assert_true(toggled.right_panel_open)
    assert_true(toggle_open.target is None)
  }
}

///|
test "a queued preview marks the document only when reconciliation opens it" {
  let dispatch = test_dispatch()
  let base = desktop_model()
  let msg = PreviewOpenRequested(
    Local(session=base.active_session, workspace="/work", path="queued.mbt"),
  )
  let editor_open = EditorOpen::new()
  let (_, queued) = update_msg(dispatch, msg, base, editor_open~)
  assert_true(editor_open.target is None)
  let (_, opened) = reconcile_update(
    dispatch,
    msg,
    base,
    queued,
    navigates=false,
    editor_open~,
  )
  assert_eq(
    @dock.active_file(opened.dock_state()),
    Some(base.test_file("queued.mbt")),
  )
  assert_true(editor_open.matches_active_file(opened))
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
