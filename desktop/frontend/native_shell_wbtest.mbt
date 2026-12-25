///|
// language = javascript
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
    location: Known(
      Worktree(
        @workspace_types.ProjectId("p"),
        @workspace_types.WorktreeId("wt-1"),
      ),
    ),
    updated_at: Some(50),
  }
  let model = {
    ..base,
    cloud: {
      ..base.cloud,
      user_id: Some("account-a"),
      projects: [{ id: @workspace_types.ProjectId("p"), name: "Core", }],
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
test "legacy history stays searchable and only known independent chats appear outside projects" {
  let base = mobile_model("mac")
  let entries : Array[@protocol.CloudHistoryCacheEntry] = @json.from_json([
    {
      "session": "tree",
      "title": "Layout",
      "location": ["Worktree", "p", "Core", "wt-1"],
    },
    { "session": "legacy", "title": "Old chat" },
    { "session": "chat", "location": "Independent" },
    { "session": "project", "location": ["Project", "p", "Core"] },
  ])
  let state = {
    ..base.cloud,
    user_id: Some("account-a"),
    cached_catalog_pending: true,
  }
  let (cloud, _, _) = @cloud.update(
    state,
    CachedCatalog(state.epoch, entries),
    _ => @cmd.none,
    token="fixture",
    navigation=0,
  )
  let desktop = { ..base, cloud, }
  let rows = desktop.native_cloud_history_input().chats()
  assert_eq(rows.length(), 4)
  let (_, loose) = desktop.cloud_sidebar_groups()
  assert_eq(loose.map(pair => pair.1.id.conversation()), ["chat"])
  let (_, search, _) = desktop.session_search.update(Changed("Old chat"), [])
  let results = { ..desktop, session_search: search, }
    .sidebar_component_input()
    .search_results()
  assert_eq(results.map(id => id.conversation()), ["legacy"])
  let tree = rows.iter().find_first(row => row.id.session == "tree").unwrap()
  let chat = ToJson::to_json(tree)
  assert_true(chat is { "title": "Layout", .. })
  assert_false(chat is { "worktree": _, .. })
  assert_eq(tree.location.worktree_name(), Some("wt-1"))
  assert_eq(
    rows.filter(row => row.location.is_independent()).map(row => row.id.session),
    ["chat"],
  )
  assert_true(
    rows.any(row => {
      row.id.session == "project" &&
      row.project_id == Some("p") &&
      row.project_name == Some("Core")
    }),
  )
  assert_true(
    rows.any(row => row.id.session == "legacy" && row.title == "Old chat"),
  )
}

///|
test "mobile can still open independent history without any registered projects" {
  let base = mobile_model("mac")
  let channel : @interop.ChannelId = Remote("mac")
  let store = channel.test_resource("/host/conversation/workspaces")
  let model = base.replace_device({
    ..base.device_state(channel).unwrap(),
    project_catalog: Some(Ok(())),
    workspaces: [],
    conversation_workspace: Some(store),
    sessions: [pinned_work_session(store, "notes", "Notes", 1.0)],
  })
  let overview = model.sidebar_host_overview()
  assert_true(overview.groups.is_empty())
  let snapshot = model.native_workspaces_input(overview).snapshot({})
  assert_true(
    snapshot
    is Catalog(
      projects=[{ chats: [{ session: "notes", can_open: true, .. }], .. }],
      ..
    ),
  )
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
  let input = model.native_workspaces_input(model.sidebar_host_overview())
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

///|
test "native page lifecycle distinguishes cold vs warm loading, signIn, unavailable, and crash" {
  let previous_location : @js.Value = @js.globalThis.get_with_string("location")
  let previous_raf : @js.Value = @js.globalThis.get_with_string(
    "requestAnimationFrame",
  )
  defer {
    @js.globalThis.set_with_string("location", previous_location)
    @js.globalThis.set_with_string("requestAnimationFrame", previous_raf)
  }
  let href = "https://moonbit365.com/cloud"
  @js.globalThis.set_with_string(
    "location",
    @js.Value::from_json({ "href": href }),
  )
  let frames : Array[() -> Unit] = []
  @js.globalThis.set_with_string("requestAnimationFrame", (cb : @js.Value) => {
    frames.push(() => {
      let _ : @js.Value = cb.apply(([] : FixedArray[@js.Value]))
    })
  })
  let flush_frames = () => {
    while !frames.is_empty() {
      let pending = frames.copy()
      frames.clear()
      for cb in pending {
        cb()
      }
    }
  }
  let published : Array[Json] = []
  let lifecycle = NativePageLifecycle::new(json => published.push(json))

  // Cold loading before any chat has painted publishes inline: false right away.
  assert_eq(
    lifecycle.present(Loading, chat_visible=true, editor=false),
    Some("loading"),
  )
  assert_eq(published, [{ "href": href, "state": "loading", "inline": false }])

  // Painting a chat records the painted layout only after the paint frames run.
  assert_eq(lifecycle.present(Chat, chat_visible=true, editor=true), None)
  assert_eq(published.length(), 1)
  flush_frames()
  assert_eq(published[1], { "href": href, "state": "chat" })

  // Warm loading over a painted chat keeps inline: true and preserves layout.
  assert_eq(
    lifecycle.present(Loading, chat_visible=true, editor=false),
    Some("inline-editor"),
  )
  assert_eq(published[2], { "href": href, "state": "loading", "inline": true })

  // Checking is never inline and clears the painted chat state.
  assert_eq(
    lifecycle.present(Checking, chat_visible=true, editor=false),
    Some("loading"),
  )
  assert_eq(published[3], { "href": href, "state": "loading", "inline": false })

  // SignIn and Unavailable publish after paint with their domain payloads.
  assert_eq(lifecycle.present(SignIn, chat_visible=false, editor=false), None)
  flush_frames()
  assert_eq(published[4], { "href": href, "state": "signIn" })

  assert_eq(
    lifecycle.present(
      Unavailable("Route not found"),
      chat_visible=false,
      editor=false,
    ),
    Some("unavailable"),
  )
  flush_frames()
  assert_eq(published[5], {
    "href": href,
    "state": "unavailable",
    "reason": "Route not found",
  })

  // Crash publishes immediately, supersedes unpainted transitions, and deduplicates.
  assert_eq(lifecycle.present(Chat, chat_visible=true, editor=false), None)
  lifecycle.show_crash()
  flush_frames()
  lifecycle.show_crash()
  assert_eq(published.length(), 7)
  assert_eq(published[6], { "href": href, "state": "crashed" })
}

///|
test "GitHub import is scoped to the iOS drawer and its active cloud account" {
  let base = integrated_cloud_model()
  let model = {
    ..base,
    is_desktop: false,
    native_sidebar: true,
    console: { ..base.console, auth: AuthSignedIn(login="octocat", avatar=""), },
  }
  fn has_github(model : Model) -> Bool {
    model
    .native_sidebar_catalog()
    .unwrap()
    .actions()
    .any(action => action is Section("importGithub", _, ImportGithubRepository))
  }
  assert_true(has_github(model))
  assert_false(has_github({ ..model, is_android_app: true, }))
  assert_false(has_github({ ..model, cloud: @cloud.State::empty(), }))
}

///|
test "chat header and notifications rotate snapshots and reject stale owners or controls" {
  let dispatch = test_dispatch()
  let cloud_base = integrated_cloud_model()
  let model = {
    ..cloud_base,
    is_desktop: false,
    console: {
      ..cloud_base.console,
      auth: AuthSignedIn(login="octocat", avatar=""),
    },
  }
  guard model.native_chat_header() is Some(header) else {
    fail("expected native chat header")
  }
  let encoded = ToJson::to_json(ChatHeaderMenu::{ token: "tok-1", header, })
  guard encoded is { "token": String("tok-1"), "actions": Array(actions), .. } else {
    fail("expected encoded chat header menu")
  }
  assert_true(actions.any(item => item is { "id": String("export"), .. }))
  assert_true(actions.any(item => item is { "id": String("overview"), .. }))

  let (_, toggled) = update(
    dispatch,
    InvokeChatHeader(header, Overview(open=false)),
    model,
  )
  assert_true(toggled.overview_open)
  assert_true(toggled.native_chat_header() != Some(header))

  // Stale chat header owners cannot fire after state, epoch, navigation, or overlay changes.
  let (_, repeated) = update(
    dispatch,
    InvokeChatHeader(header, Overview(open=false)),
    toggled,
  )
  assert_true(repeated.overview_open)
  let (_, wrong_epoch) = update(
    dispatch,
    InvokeChatHeader(header, Overview(open=false)),
    { ..model, account_epoch: model.account_epoch + 1, },
  )
  assert_false(wrong_epoch.overview_open)
  let (_, wrong_nav) = update(
    dispatch,
    InvokeChatHeader(header, Overview(open=false)),
    {
      ..model,
      chat_navigation_generation: model.chat_navigation_generation + 1,
    },
  )
  assert_false(wrong_nav.overview_open)
  let (_, covered) = update(dispatch, OpenSettingsOverview, model)
  assert_true(covered.native_chat_header() is None)
  let (_, blocked) = update(
    dispatch,
    InvokeChatHeader(header, Overview(open=false)),
    covered,
  )
  assert_false(blocked.overview_open)

  // Notification snapshots mint fresh tokens and drop dismissed controls.
  let notified = {
    ..model,
    notifications: [
      { id: 1, message: Raw("First notice"), },
      { id: 2, message: Raw("Second notice"), },
    ],
  }
  guard notified.native_notifications() is Some(first_toasts) else {
    fail("expected native notifications")
  }
  let snap1 = NativePanel::Toasts(first_toasts).snapshot()
  assert_true(!snap1.token.is_empty())
  assert_true((snap1.resolve)("toast:999", None) is None)
  guard (snap1.resolve)("toast:1", None) is Some(Dispatch(dismiss_first)) else {
    fail("expected dismiss action for first toast")
  }
  let (_, after_first) = update(dispatch, dismiss_first, notified)
  guard after_first.native_notifications() is Some(second_toasts) else {
    fail("expected remaining toast")
  }
  let snap2 = NativePanel::Toasts(second_toasts).snapshot()
  assert_true(snap2.token != snap1.token)
  assert_true((snap2.resolve)("toast:1", None) is None)
  guard (snap2.resolve)("toast:2", None) is Some(Dispatch(dismiss_second)) else {
    fail("expected dismiss action for second toast")
  }
  let (_, after_second) = update(dispatch, dismiss_second, after_first)
  assert_true(after_second.native_notifications() is None)
}

///|
test "mobile workspaces preview preserves all unpinned slots after pinned chats" {
  let dispatch = test_dispatch()
  let base = mobile_model("mac")
  let channel : @interop.ChannelId = Remote("mac")
  let root = @resource.of_path(channel, "/lab").unwrap()
  let dev = {
    ..base.device_state(channel).unwrap(),
    project_catalog: Some(Ok(())),
    workspaces: [Workspace(root)],
    sessions: [
      pinned_work_session(root, "p1", "Pinned 1", 10.0),
      pinned_work_session(root, "p2", "Pinned 2", 20.0),
      pinned_work_session(root, "u1", "Unpinned 1", 80.0),
      pinned_work_session(root, "u2", "Unpinned 2", 70.0),
      pinned_work_session(root, "u3", "Unpinned 3", 60.0),
      pinned_work_session(root, "u4", "Unpinned 4", 50.0),
      pinned_work_session(root, "u5", "Unpinned 5", 40.0),
      pinned_work_session(root, "u6", "Unpinned 6", 30.0),
    ],
  }
  let mut model = base.replace_device(dev)
  for session in ["p1", "p2"] {
    let key = @conversation.Id(
      source=@conversation.OpenSeekLive,
      channel=channel.uri_authority(),
      conversation=session,
      root=root.path,
    ).key()
    let (_, next) = update(dispatch, ConversationPinToggled(key, true), model)
    model = next
  }
  let input = model.native_workspaces_input(model.sidebar_host_overview())
  guard input.snapshot(Map([])) is Catalog(projects=[project], ..) else {
    fail("expected workspace catalog with one project")
  }
  assert_eq(project.chats.map(chat => chat.session), [
    "p2", "p1", "u1", "u2", "u3", "u4", "u5",
  ])
  assert_true(project.has_more)

  let next_limit = @project.next_preview_limit(
    @project.PreviewLimit,
    input.projects[0].conversations,
  )
  let limits : Map[@project.Id, Int32] = Map([])
  limits[input.projects[0].id] = next_limit
  guard input.snapshot(limits) is Catalog(projects=[expanded], ..) else {
    fail("expected expanded workspace catalog")
  }
  assert_eq(expanded.chats.map(chat => chat.session), [
    "p2", "p1", "u1", "u2", "u3", "u4", "u5", "u6",
  ])
  assert_false(expanded.has_more)
}

///|
test "settingsEngine discards orphaned API keys on URL or back change and never echoes secrets" {
  let dispatch = test_dispatch()
  let secret = "sk-top-secret-999"
  let base = mobile_model("device-a").with_host_endpoint(
    provider=Custom,
    custom_api_url="https://old.example/v1",
    custom_key_saved=false,
  )
  let (_, opened) = update(dispatch, OpenSettingsAt(Engine), base)
  let generation = opened.focused_device().unwrap().connection_generation
  let initial_form = opened.native_engine().form(English)
  guard initial_form.resolve("key:custom", Some(secret)) is Some(type_key) else {
    fail("expected custom API key field action")
  }
  let (_, typed) = update(dispatch, type_key, opened)
  assert_eq(typed.setup_api_key, secret)
  let typed_form = typed.native_engine().form(English)
  assert_false(Json::array(typed_form.items).stringify().contains(secret))
  guard typed_form.resolve("saveKey", None) is Some(save_key) else {
    fail("expected enabled saveKey action")
  }

  // Save failure on the same endpoint restores the draft without echoing the secret.
  let (_, saving) = update(dispatch, save_key, typed)
  assert_eq(saving.setup_api_key, "")
  let (_, failed) = update(
    dispatch,
    FromDevice(
      Remote("device-a"),
      HostSettingsSaveFailed(
        "upstream failed",
        connection_generation=generation,
      ),
    ),
    saving,
  )
  assert_eq(failed.setup_api_key, secret)
  let failed_json = Json::array(failed.native_engine().form(English).items).stringify()
  assert_true(failed_json.contains("upstream failed"))
  assert_false(failed_json.contains(secret))

  // Replacing the Custom URL invalidates the staged key for the old endpoint.
  guard typed_form.resolve("url", Some("https://new.example/v1"))
    is Some(change_url) else {
    fail("expected custom endpoint URL action")
  }
  let (_, url_changed) = update(dispatch, change_url, typed)
  assert_eq(url_changed.setup_api_key, "")
  assert_true(
    url_changed.native_engine().form(English).resolve("saveKey", None) is None,
  )

  // Navigating back to settings overview discards orphaned keys and blocks late restore.
  let (_, left) = update(dispatch, OpenSettingsOverview, saving)
  assert_eq(left.setup_api_key, "")
  let (_, late_failed) = update(
    dispatch,
    FromDevice(
      Remote("device-a"),
      HostSettingsSaveFailed("late timeout", connection_generation=generation),
    ),
    left,
  )
  assert_eq(late_failed.setup_api_key, "")
  assert_false(
    Json::array(late_failed.native_engine().form(English).items)
    .stringify()
    .contains(secret),
  )
}
