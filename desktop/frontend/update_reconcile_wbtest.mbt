///|
test "ToggleSelectMenu closes ProjectMenu even with a non-empty filter query" {
  let dispatch = test_dispatch()
  let current = @interop.ChannelId::Local.test_project()
  let other = @interop.ChannelId::Local.test_resource("/work/beta")
  let base = test_model().with_dev(dev => {
    ..dev,
    projects: [current, other],
    active_project: Some(current),
  })
  let (_, opened) = update(
    dispatch,
    ToggleSelectMenu(ProjectMenu(query="")),
    base,
  )
  let (_, filtered) = update(dispatch, ProjectMenuQueryChanged("bet"), opened)
  assert_eq(filtered.project_menu_query(), "bet")
  let (_, closed) = update(
    dispatch,
    ToggleSelectMenu(ProjectMenu(query="")),
    filtered,
  )
  assert_true(closed.select_menu is None)
  assert_eq(closed.project_menu_query(), "")
  // Reopening starts with an empty query because query lives inside ProjectMenu.
  let (_, reopened) = update(
    dispatch,
    ToggleSelectMenu(ProjectMenu(query="")),
    closed,
  )
  assert_true(reopened.select_menu == Some(ProjectMenu(query="")))
  assert_eq(reopened.project_menu_query(), "")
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
  let meta : DeviceMeta = {
    id: "dev-1",
    name: "Remote Box",
    hostname: Some("remote.local"),
    online: true,
  }
  let confirming = {
    ..base,
    management_dialog: Some(Settings(General)),
    console: { ..base.console, device_removal: Confirming(meta), },
  }
  let (_, next) = update(dispatch, NewChat, confirming)
  assert_true(next.management_dialog is None)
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
    is [Close("api-setup-dialog"), Show("management-dialog")],
  )
  let meta : DeviceMeta = {
    id: "dev-1",
    name: "Remote Box",
    hostname: None,
    online: true,
  }
  let confirming = {
    ..settings,
    console: { ..settings.console, device_removal: Confirming(meta), },
  }
  let (_, closed_all) = update(dispatch, NewChat, confirming)
  assert_true(
    native_dialog_ops(confirming, closed_all)
    is [Close("remove-device-dialog"), Close("management-dialog")],
  )
  assert_true(
    native_dialog_ops(closed_all, confirming)
    is [Show("management-dialog"), Show("remove-device-dialog")],
  )
}
