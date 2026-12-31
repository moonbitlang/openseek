///|
test "downloads modal opens and closes via controlled state without native_dialog_ops" {
  let dispatch = test_dispatch()
  let relay = { ..test_model(), is_desktop: false, domestic_site: false, }
  assert_true(relay.show_app_downloads())
  assert_false(relay.downloads_open)
  assert_false(covering_overlay(relay))

  let (_, opened) = update(dispatch, OpenDownloads, relay)
  assert_true(opened.downloads_open)
  assert_true(opened.downloads is Loading)
  assert_true(opened.covering_tool_overlay())
  assert_true(covering_overlay(opened))
  assert_true(opened.quick_open_target() is None)
  // ui/modal owns native <dialog> showModal/close; root reconciliation must not
  // emit duplicate native_dialog_ops for the downloads modal.
  assert_true(native_dialog_ops(relay, opened).is_empty())

  // Opening Settings dismisses Download Apps via close_sidebar_tool_dialogs.
  let (_, with_settings) = update(dispatch, OpenSetup, opened)
  assert_true(with_settings.settings_open)
  assert_false(with_settings.downloads_open)

  let (_, closed) = update(dispatch, CloseDownloads, opened)
  assert_false(closed.downloads_open)
  assert_false(covering_overlay(closed))
  assert_true(native_dialog_ops(opened, closed).is_empty())
}

///|
test "OpenDownloads is ignored on desktop, Android app, and domestic web" {
  let dispatch = test_dispatch()
  let relay = { ..test_model(), is_desktop: false, domestic_site: false, }
  let desktop = { ..relay, is_desktop: true, }
  let android_app = { ..relay, is_android_app: true, }
  let domestic_web = { ..relay, domestic_site: true, }
  for blocked in [desktop, android_app, domestic_web] {
    assert_false(blocked.show_app_downloads())
    let (_, next) = update(dispatch, OpenDownloads, blocked)
    assert_false(next.downloads_open)
    assert_true(next.downloads is Idle)
  }
}

///|
test "add-device modal opens via controlled state, stacks above Settings, and respects domestic web" {
  let dispatch = test_dispatch()
  let relay = { ..test_model(), is_desktop: false, domestic_site: false, }
  let (_, settings_open) = update(dispatch, OpenSetup, relay)
  assert_true(settings_open.settings_open)
  assert_false(settings_open.adding_device)

  let (_, add_open) = update(dispatch, OpenAddDevice, settings_open)
  assert_true(add_open.settings_open)
  assert_true(add_open.adding_device)
  assert_true(add_open.downloads is Loading)
  assert_true(add_open.covering_tool_overlay())
  assert_true(covering_overlay(add_open))
  assert_true(add_open.quick_open_target() is None)
  assert_true(native_dialog_ops(settings_open, add_open).is_empty())

  // Closing Add Device returns to Settings without closing Settings.
  let (_, back_to_settings) = update(dispatch, CloseAddDevice, add_open)
  assert_true(back_to_settings.settings_open)
  assert_false(back_to_settings.adding_device)
  assert_true(native_dialog_ops(add_open, back_to_settings).is_empty())

  // Closing Settings while Add Device is open clears adding_device too.
  let (_, closed_all) = update(dispatch, CloseSettings, add_open)
  assert_false(closed_all.settings_open)
  assert_false(closed_all.adding_device)

  // Domestic web opens Add Device steps without fetching the downloads manifest.
  let domestic = { ..relay, domestic_site: true, }
  let (_, domestic_add) = update(dispatch, OpenAddDevice, domestic)
  assert_true(domestic_add.adding_device)
  assert_true(domestic_add.downloads is Idle)
}
