///|
extern "js" fn mobile_shell_fixture() -> String =
  #|() => process.getBuiltinModule('node:fs').readFileSync('mobile_shell/fixtures/protocol.json', 'utf8')

///|
fn mobile_shell_examples() -> Map[String, Json] raise {
  @json.from_json(@json.parse(mobile_shell_fixture()))
}

///|
fn mobile_model(device : String) -> Model {
  let base = roster_test_model(Some(device), [
    { id: device, name: "Test Mac", hostname: None, online: true, },
  ])
  let dev = base.device_state(Remote(device)).unwrap()
  {
    ..base.replace_device({ ..dev, bridge: Connected, }),
    account: Some(account_error_test_account("account-a")),
    account_checked: true,
    account_epoch: 7,
  }
}

///|
test "mobile history selects by ID and rejects an action after sign-out" {
  let examples = mobile_shell_examples()
  let base = mobile_model("device-a")
  let first = {
    ..integrated_cloud_model().cloud.sessions[0],
    id: "11111111-1111-4111-8111-111111111111",
    title: Some("Review"),
    updated_at: Some(100),
  }
  let other = {
    ..first,
    id: "22222222-2222-4222-8222-222222222222",
    updated_at: Some(50),
  }
  let model = {
    ..base,
    cloud: {
      ..base.cloud,
      user_id: Some("account-a"),
      sessions: [other, { ..first, id: "archived", archived: true, }, first],
    },
    selected_conversation: Some(
      CloudSelection(account="account-a", session=first.id),
    ),
  }
  let input = model.native_cloud_history_input()
  guard examples["history"]
    is { "data": { "account": String(account), "chats": chats, .. }, .. } else {
    fail("missing Cloud history example")
  }
  assert_eq(input.account, Some(account))
  let rows = input.chats()
  assert_eq(ToJson::to_json(rows), chats)
  let id = rows[1].id
  assert_true(
    examples["open"] is { "data": data, .. } && data == ToJson::to_json(id),
  )
  assert_true(model.can_open_native_history(id.account, id.session))
  assert_false(model.can_open_native_history(id.account, "archived"))
  let (_, next) = update(
    test_dispatch(),
    OpenCloudConversation(account=id.account, session=id.session),
    model,
  )
  assert_eq(next.native_cloud_history_input().chats().map(row => row.current), [
    false, true,
  ])
  let signed_out = {
    ..next,
    console: { ..next.console, auth: AuthSignedOut, },
  }
  assert_true(signed_out.native_cloud_history_input().chats().is_empty())
  assert_false(signed_out.can_open_native_history(id.account, id.session))
}

///|
test "mobile workspaces project the connected device and its openable preview" {
  let examples = mobile_shell_examples()
  let base = mobile_model("mac")
  let channel : @interop.ChannelId = Remote("mac")
  let root = @resource.of_path(channel, "/lab").unwrap()
  let dev = {
    ..base.device_state(channel).unwrap(),
    project_catalog: Some(Ok(())),
    workspaces: [Workspace(root)],
    sessions: Array::makei(6, i => {
      pinned_work_session(
        root,
        "s" + (i + 1).to_string(),
        "Notes",
        (6 - i).to_double(),
      )
    }),
  }
  let model = base.replace_device(dev)
  let input = model.native_workspaces_input(model.work_project_inputs(dev))
  guard examples["workspaces"] is { "data": expected, .. } else {
    fail("missing workspaces example")
  }
  assert_eq(
    input.snapshot({}).encode(scope=input.account_epoch.to_string()),
    expected,
  )
}

///|
test "native settings commands resolve on the displayed form and expire with it" {
  let examples = mobile_shell_examples()
  let dispatch = test_dispatch()
  let (_, overview) = update(
    dispatch,
    OpenSettingsOverview,
    mobile_model("device-a"),
  )
  let nav : NativePanel = Navigation(
    overview.native_settings_navigation().unwrap(),
  )
  guard examples["openDevices"] is { "action": String(section), .. } &&
    (nav.snapshot().resolve)(section, None) is Some(Dispatch(select_devices)) else {
    fail("the settings overview must accept the shared remote section")
  }
  let (_, devices) = update(dispatch, select_devices, overview)
  let form : NativePanel = Devices(devices.native_settings_devices().unwrap())
  guard examples["removeDevice"] is { "action": String(id), .. } &&
    (form.snapshot().resolve)(id, None) is Some(Dispatch(remove)) else {
    fail("the displayed device must accept the shared removal action")
  }
  let (_, confirm) = update(dispatch, remove, devices)
  assert_true(confirm.console.device_removal is Confirming(id="device-a", ..))
  assert_true(confirm.native_settings_devices() is None)
  let (_, stale) = update(dispatch, remove, overview)
  assert_true(stale.console.device_removal is Idle)
  let (_, switched) = update(dispatch, remove, {
    ..devices,
    account_epoch: devices.account_epoch + 1,
  })
  assert_true(switched.console.device_removal is Idle)
}

///|
test "appearance only accepts options offered by the current settings form" {
  let base = mobile_model("device-a")
  let model = {
    ..base,
    native_sidebar: true,
    display: { ..base.display, app_font_size: Some(AppFontSize(15)), },
  }
  let dispatch = test_dispatch()
  let (_, opened) = update(dispatch, OpenSettingsAt(Appearance), model)
  let form = opened.native_settings_appearance().unwrap()
  assert_true(form.action("sidebarLayout:recent") is None)
  assert_true(form.action("fontSize:999") is None)
  assert_true(form.action("transcriptView:unknown") is None)
  let (_, docked) = update(
    dispatch,
    form.action("fileTreeLayout:bottom-panel").unwrap(),
    opened,
  )
  assert_true(docked.display.tree_layout is BottomPanel)
  let (_, detailed) = update(
    dispatch,
    docked
    .native_settings_appearance()
    .unwrap()
    .action("transcriptView:detail")
    .unwrap(),
    docked,
  )
  assert_false(detailed.display.minimal_transcript)
  let (_, closed) = update(dispatch, CloseSettings, detailed)
  assert_true(closed.native_settings_appearance() is None)
}
