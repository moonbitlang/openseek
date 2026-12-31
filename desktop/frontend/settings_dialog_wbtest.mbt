///|
test "settings_surface distinguishes Closed and Modal across desktop and incompatible states" {
  let closed = test_model()
  assert_true(closed.settings_surface() is Closed)
  let open = { ..closed, settings_open: true, }
  assert_true(open.settings_surface() is Modal)
  let incompatible = open.with_dev(dev => { ..dev, bridge: HostIncompatible, })
  assert_true(incompatible.settings_surface() is Modal)
  let incompatible_closed = closed.with_dev(dev => {
    ..dev,
    bridge: HostIncompatible,
  })
  assert_true(incompatible_closed.settings_surface() is Closed)
}

///|
test "settings_modal_dismissible yields to stacked child modals" {
  let base = { ..test_model(), settings_open: true, }
  assert_true(base.settings_modal_dismissible())

  let with_delete_chat = {
    ..base,
    delete_confirm: Open(
      CloudDelete(account="a", session="s1", title="Archived chat"),
    ),
  }
  assert_false(with_delete_chat.settings_modal_dismissible())
  let after_delete_chat_closed = {
    ..base,
    delete_confirm: Closed(
      CloudDelete(account="a", session="s1", title="Archived chat"),
    ),
  }
  assert_true(after_delete_chat_closed.settings_modal_dismissible())

  let with_remove_device = {
    ..base,
    console: {
      ..base.console,
      device_removal: Confirming(id="dev-1", name="Studio"),
    },
  }
  assert_false(with_remove_device.settings_modal_dismissible())

  let with_delete_account = {
    ..base,
    account_controls: {
      ..base.account_controls,
      deletion: Confirming(user_id="u1", login="octocat", error=None),
    },
  }
  assert_false(with_delete_account.settings_modal_dismissible())

  let with_deleting_account = {
    ..base,
    account_controls: {
      ..base.account_controls,
      deletion: Deleting(user_id="u1", login="octocat", token="tok"),
    },
  }
  assert_false(with_deleting_account.settings_modal_dismissible())

  let with_shortcuts = { ..base, keyboard_shortcuts_open: true, }
  assert_false(with_shortcuts.settings_modal_dismissible())

  let with_ssh = { ..base, ssh_modal_open: true, }
  assert_false(with_ssh.settings_modal_dismissible())
}

///|
test "web_remove_device_target mounts only during Confirming state" {
  let base = test_model()
  assert_eq(base.web_remove_device_target(), None)
  let confirming = {
    ..base,
    console: {
      ..base.console,
      device_removal: Confirming(id="dev-1", name="Studio"),
    },
  }
  assert_eq(confirming.web_remove_device_target(), Some("Studio"))
  let removing = {
    ..base,
    console: { ..base.console, device_removal: Removing("dev-1"), },
  }
  assert_eq(removing.web_remove_device_target(), None)
}

///|
test "web_delete_account_input projects Confirming error and Deleting busy state" {
  let base = test_model()
  assert_true(base.web_delete_account_input() is None)
  let confirming = {
    ..base,
    account_controls: {
      ..base.account_controls,
      deletion: Confirming(
        user_id="u1",
        login="octocat",
        error=Some(ReauthenticationRequired),
      ),
    },
  }
  assert_true(
    confirming.web_delete_account_input()
    is Some(
      {
        login: "octocat",
        error: Some(ReauthenticationRequired),
        deleting: false,
      },
    ),
  )
  let deleting = {
    ..base,
    account_controls: {
      ..base.account_controls,
      deletion: Deleting(user_id="u1", login="octocat", token="tok"),
    },
  }
  assert_true(
    deleting.web_delete_account_input()
    is Some({ login: "octocat", error: None, deleting: true, }),
  )
}

///|
test "web_api_setup_open tracks Open and Closing states" {
  let base = test_model()
  assert_false({ ..base, api_setup: Armed, }.web_api_setup_open())
  assert_true({ ..base, api_setup: Open, }.web_api_setup_open())
  assert_true({ ..base, api_setup: Closing, }.web_api_setup_open())
  assert_false({ ..base, api_setup: Dismissed, }.web_api_setup_open())
}

///|
test "migrated settings and api-setup ui/modal views construct valid Val[Html]" {
  let model = test_model()
  let state = @rabbita.Val::constant(model)
  let locale = @rabbita.Val::constant(@i18n.Locale::English)
  let device = focused_device_value(state)
  let api = api_settings_value(state, device)
  let emit = test_dispatch()
  let ssh = @ssh.create(
    desktop=true,
    locale~,
    focused=@rabbita.Val::constant(model.focused),
    online_hosts=@rabbita.Val::constant(Map([])),
    local_ready_gen=@rabbita.Val::constant(0),
    connection_request=@rabbita.Val::constant(None),
    on_event=_ => @cmd.none,
  )
  ignore(settings_dialog_view(state, device, api, locale, ssh, emit))
  ignore(remove_device_dialog_modal(state, locale, emit))
  ignore(delete_account_dialog_modal(state, locale, emit))
  ignore(api_setup_dialog_modal(state, api, emit))
}
