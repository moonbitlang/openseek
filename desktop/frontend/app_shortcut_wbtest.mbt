///|
// Only event properties are needed to test shortcut selection without a DOM.
// language = javascript
extern "js" fn settings_shortcut_event(
  key : String,
  code : String,
  shift : Bool,
  repeat : Bool,
  is_apple : Bool,
) -> @dom.KeyboardEvent =
  #| (key, code, shiftKey, repeat, isApple) => ({
  #|   key, code, shiftKey, repeat,
  #|   metaKey: isApple, ctrlKey: !isApple,
  #|   altKey: false, isComposing: false,
  #| })

///|
test "settings shortcut follows the period character across keyboard layouts" {
  for is_apple in [true, false] {
    // US period, a shifted period on another key, and a relocated period.
    for
      (code, shift) in [
        ("Period", false),
        ("Semicolon", true),
        ("Slash", false),
      ] {
      let event = settings_shortcut_event(".", code, shift, false, is_apple)
      assert_true(app_shortcut_message(event, is_apple) is Some(OpenSetup))
    }
  }
}

///|
test "settings shortcut ignores other characters and held-key repeats" {
  for is_apple in [true, false] {
    for
      (key, code, shift, repeat) in [
        (";", "Period", false, false),
        (">", "Period", true, false),
        (".", "Period", false, true),
        (".", "Semicolon", true, true),
      ] {
      let event = settings_shortcut_event(key, code, shift, repeat, is_apple)
      assert_true(app_shortcut_message(event, is_apple) is None)
    }
  }
}

///|
test "keyboard shortcuts chord follows slash and question mark across layouts" {
  for is_apple in [true, false] {
    for
      (key, code, shift) in [
        ("/", "Slash", false),
        ("?", "Slash", true),
        ("/", "Digit7", true),
      ] {
      let event = settings_shortcut_event(key, code, shift, false, is_apple)
      assert_true(
        app_shortcut_message(event, is_apple) is Some(ToggleKeyboardShortcuts),
      )
    }
    let repeated = settings_shortcut_event("/", "Slash", false, true, is_apple)
    assert_true(app_shortcut_message(repeated, is_apple) is None)
  }
}

///|
test "keyboard shortcuts modal toggles cleanly, covers native browser views, and stacks above settings" {
  let base = test_model()
  assert_false(base.keyboard_shortcuts_open)
  assert_false(covering_overlay(base))
  let (_, opened) = update(test_dispatch(), ToggleKeyboardShortcuts, base)
  assert_true(opened.keyboard_shortcuts_open)
  assert_true(covering_overlay(opened))
  // ui/modal owns native <dialog> showModal/close; root reconciliation must not
  // emit duplicate native_dialog_ops for the shortcuts modal.
  assert_true(native_dialog_ops(base, opened).is_empty())
  let (_, closed) = update(test_dispatch(), ToggleKeyboardShortcuts, opened)
  assert_false(closed.keyboard_shortcuts_open)
  assert_true(native_dialog_ops(opened, closed).is_empty())
  // Opening from Settings keeps both dialogs open with Shortcuts above Settings.
  let (_, settings_open) = update(test_dispatch(), OpenSetup, base)
  let (_, nested) = update(
    test_dispatch(),
    OpenKeyboardShortcuts,
    settings_open,
  )
  assert_true(nested.settings_open)
  assert_true(nested.keyboard_shortcuts_open)
  assert_true(native_dialog_ops(settings_open, nested).is_empty())
  let (_, back_to_settings) = update(
    test_dispatch(),
    CloseKeyboardShortcuts,
    nested,
  )
  assert_true(back_to_settings.settings_open)
  assert_false(back_to_settings.keyboard_shortcuts_open)
  // Opening Settings while Shortcuts is already open dismisses Shortcuts first
  // so it never gets trapped beneath Settings and Settings' button stays live.
  let (_, reopen_setup) = update(test_dispatch(), OpenSetup, opened)
  assert_true(reopen_setup.settings_open)
  assert_false(reopen_setup.keyboard_shortcuts_open)
  let (_, reopened_from_settings) = update(
    test_dispatch(),
    OpenKeyboardShortcuts,
    reopen_setup,
  )
  assert_true(reopened_from_settings.keyboard_shortcuts_open)
  assert_true(
    native_dialog_ops(reopen_setup, reopened_from_settings).is_empty(),
  )
  // Quick Open does not open over Keyboard Shortcuts.
  assert_true(opened.quick_open_target() is None)
  // Blocking modals like API setup prevent opening Shortcuts over them.
  let blocked = { ..base, api_setup: Open, }
  let (_, still_blocked) = update(
    test_dispatch(),
    ToggleKeyboardShortcuts,
    blocked,
  )
  assert_false(still_blocked.keyboard_shortcuts_open)
}
