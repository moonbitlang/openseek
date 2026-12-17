// The page's account layer: the relay session and the device roster. A
// browser console signs in against the relay, fetches the devices the
// account owns, and holds a channel to every online one, so the Work list
// shows all of them. The page works on the device its `/device/<id>/` route
// names; without one, it serves Cloud Chat until the user opens a device's
// project or conversation, which moves the page there in place. The roster
// verifies the page's device and reports its availability; it never makes
// the page fall through to another device. The desktop window owns its host outright, so it carries the same state already settled: it
// is signed in to its one device `local` from the first render
// (`local_console_state`) and never asks the relay anything.

///|
/// Who the relay says we are (`/v2/auth/me`), or the local Dev host.
#derive(Eq)
priv enum ConsoleAuth {
  // The check is in flight (or failed — the gate card shows the failure and
  // offers a retry).
  AuthChecking
  AuthSignedOut
  AuthSignedIn(login~ : String, avatar~ : String)
}

///|
/// The device roster's fetch lifecycle, separate from `auth` so a refresh
/// can reload the list without leaving the signed-in frame.
#derive(Eq)
priv enum RosterSync {
  RosterLoading
  RosterRefreshing
  RosterReady
  RosterFailed(@account_failure.Failure)
}

///|
fn RosterSync::loading(self : RosterSync) -> Bool {
  self is (RosterLoading | RosterRefreshing)
}

///|
/// One device entry as `/v2/devices` (or the local Dev roster) reports it on
/// the wire. Folded into `Model::devices` by `apply_roster`.
priv struct DeviceMeta {
  id : String
  name : String
  hostname : String?
  online : Bool
}

///|
#derive(Eq)
priv enum DeviceRemoval {
  Idle
  Confirming(id~ : String, name~ : String)
  Removing(String)
  Failed(@account_failure.Failure)
}

///|
/// A page's account state: fetched and verified in a browser console, fixed
/// from the start in the desktop window.
#derive(Eq)
priv struct ConsoleState {
  auth : ConsoleAuth
  device_removal : DeviceRemoval
  roster_sync : RosterSync
  // The newest device-roster request. Replies carry this generation so a
  // slower pre-mutation snapshot cannot overwrite a newer roster.
  roster_request_generation : Int32
  // The device the page works on: first the `/device/<id>/` path (or a
  // legacy `?device=`), then whichever device the user moves to in place.
  // Cloud Chat needs no host; a page never falls through to another roster
  // entry on its own.
  page_device : String?
  // The exact page-local pathname and query to restore after OAuth. Packaged
  // releases retain their versioned frontend instead of falling through to
  // the relay's current `/console/` bundle.
  login_return_to : String
  // A sign-out on the wire; gates the account buttons.
  busy : Bool
  // The last page-access failure: the local console's own `/v1/auth/me`
  // check or host sign-out. The relay's page sign-in is the Cloud account,
  // whose failures live in `Model.account_error`.
  access_error : @account_failure.Failure?
}

///|
fn empty_console_state(
  page_device : String?,
  login_return_to~ : String = "/console/",
) -> ConsoleState {
  {
    auth: AuthChecking,
    roster_sync: RosterLoading,
    roster_request_generation: 0,
    device_removal: Idle,
    page_device,
    login_return_to,
    busy: false,
    access_error: None,
  }
}

///|
/// The desktop window's console: the page owns its host outright, so there
/// is nobody to sign in to and nothing else to list. It starts where a
/// browser console ends up after sign-in and its first roster — signed in
/// with its one device `local` online — and never leaves that state.
fn local_console_state(login_return_to~ : String) -> ConsoleState {
  {
    auth: AuthSignedIn(login=@interop.LocalDeviceId, avatar=""),
    roster_sync: RosterReady,
    roster_request_generation: 0,
    device_removal: Idle,
    page_device: Some(@interop.LocalDeviceId),
    login_return_to,
    busy: false,
    access_error: None,
  }
}

///|
/// The same-origin OAuth entry that restores this browser page afterwards.
/// Both browser hosts use the independent account flow.
/// Encoding the complete return target keeps its path and query as one value.
fn ConsoleState::login_url(self : ConsoleState) -> String {
  "/v2/auth/login?prompt=select_account&return_to=\{@uri.encode_component(self.login_return_to)}"
}

///|
test "a Cloud route keeps the Chat list over the stored sidebar pick" {
  let model = {
    ..console_test_model(),
    console: empty_console_state(None, login_return_to="/cloud"),
    navigation: {
      ..console_test_model().navigation,
      location: Some({ device: None, target: Cloud, }),
    },
    sidebar_mode: ChatMode,
    sidebar_revealed: None,
  }
  let (_, next) = update(test_dispatch(), SidebarModeLoaded(WorkMode), model)
  assert_true(next.sidebar_mode is ChatMode)
}

///|
test "browser sign-in returns to the same versioned console URL" {
  let console = empty_console_state(
    Some("d_abc"),
    login_return_to="/console/releases/v0.1.16/index.html?device=d_abc&from=a%2Fb",
  )
  assert_eq(
    console.login_url(),
    "/v2/auth/login?prompt=select_account&return_to=%2Fconsole%2Freleases%2Fv0.1.16%2Findex.html%3Fdevice%3Dd_abc%26from%3Da%252Fb",
  )
}

///|
test "local Console sign-in uses the browser account flow" {
  let console = empty_console_state(
    Some("host"),
    login_return_to="/device/host/chat",
  )
  assert_eq(
    console.login_url(),
    "/v2/auth/login?prompt=select_account&return_to=%2Fdevice%2Fhost%2Fchat",
  )
}

///|
/// The console's account-level messages, wrapped as `Msg::Console`.
priv enum ConsoleMsg {
  // `/v1/auth/me` settled.
  MeLoaded(login~ : String, avatar~ : String)
  MeUnauthorized
  MeFailed(@account_failure.Failure)
  // The device roster settled.
  RosterLoaded(Array[DeviceMeta], generation~ : Int32)
  RosterUnauthorized(generation~ : Int32, token~ : String?)
  RosterFailed(message~ : @account_failure.Failure, generation~ : Int32)
  // The gate card's retry / the account row's refresh — re-runs the load.
  RefreshClicked
  RemoveDevice(String)
  CancelRemoveDevice
  ConfirmRemoveDevice
  DeviceRemoved(id~ : String, token~ : String)
  DeviceRemoveFailed(@account_failure.Failure, token~ : String)
  DeviceRemoveUnauthorized(token~ : String)
  SignOutClicked
  SignOutFailed(@account_failure.Failure, token~ : String?)
  SignOutDone(token~ : String?)
}

///|
fn update_console_msg(
  dispatch : @cmd.Emit[Msg],
  msg : ConsoleMsg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  match msg {
    MeLoaded(login~, avatar~) => {
      let generation = model.console.roster_request_generation + 1
      (
        fetch_console_roster(
          dispatch,
          generation,
          token?=if model.is_local_console() {
            None
          } else {
            model.account.map(account => account.token)
          },
        ),
        {
          ..model,
          console: {
            ..model.console,
            auth: AuthSignedIn(login~, avatar~),
            roster_sync: if model.console.roster_sync is RosterRefreshing {
              RosterRefreshing
            } else {
              RosterLoading
            },
            roster_request_generation: generation,
            access_error: None,
          },
        },
      )
    }
    MeUnauthorized => console_signed_out(dispatch, model)
    MeFailed(message) =>
      (
        @cmd.none,
        { ..model, console: { ..model.console, access_error: Some(message), }, },
      )
    RosterLoaded(metas, generation~) => {
      // A reply that outlived the session, or was overtaken by a later roster
      // request, must not resurrect stale device channels.
      guard model.console.auth is AuthSignedIn(..) &&
        generation == model.console.roster_request_generation else {
        return (@cmd.none, model)
      }
      apply_roster(dispatch, model, metas)
    }
    RosterUnauthorized(generation~, token~) => {
      if model.is_local_console() {
        guard generation == model.console.roster_request_generation &&
          token is None else {
          return (@cmd.none, model)
        }
        return console_signed_out(dispatch, model)
      }
      guard generation == model.console.roster_request_generation &&
        model.account.map(account => account.token) == token else {
        return (@cmd.none, model)
      }
      expire_account(dispatch, model)
    }
    RosterFailed(message~, generation~) => {
      guard model.console.auth is AuthSignedIn(..) &&
        generation == model.console.roster_request_generation else {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        {
          ..model,
          console: { ..model.console, roster_sync: RosterFailed(message), },
        },
      )
    }
    RemoveDevice(id) => {
      guard model.is_relay_console() &&
        !(model.console.device_removal is Removing(_)) &&
        model.account is Some(_) &&
        model.device_by_id(id) is Some(device) else {
        return (@cmd.none, model)
      }
      if device.is_online() || device.state is Some({ bridge: Connected, .. }) {
        (
          @cmd.none,
          {
            ..model,
            console: {
              ..model.console,
              device_removal: Confirming(id=device.id(), name=device.name),
            },
          },
        )
      } else {
        remove_console_device(dispatch, model, id)
      }
    }
    CancelRemoveDevice =>
      (
        @cmd.none,
        { ..model, console: { ..model.console, device_removal: Idle, }, },
      )
    ConfirmRemoveDevice => {
      guard model.console.device_removal is Confirming(id~, ..) else {
        return (@cmd.none, model)
      }
      remove_console_device(dispatch, model, id)
    }
    DeviceRemoved(id~, token~) => {
      guard model.account.map(account => account.token) == Some(token) else {
        return (@cmd.none, model)
      }
      let model = {
        ..model,
        console: {
          ..model.console,
          device_removal: Idle,
          roster_request_generation: model.console.roster_request_generation + 1,
        },
      }
      let remaining = model.devices.filter_map(device => {
        if device.id() == id {
          None
        } else {
          Some(device.to_meta())
        }
      })
      let (cmd, model) = apply_roster(dispatch, model, remaining)
      (
        @cmd.batch([
          cmd,
          fetch_console_roster(
            dispatch,
            model.console.roster_request_generation,
            token~,
          ),
        ]),
        model,
      )
    }
    DeviceRemoveFailed(failure, token~) => {
      guard model.account.map(account => account.token) == Some(token) else {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        {
          ..model,
          console: { ..model.console, device_removal: Failed(failure), },
        },
      )
    }
    DeviceRemoveUnauthorized(token~) => {
      guard model.account.map(account => account.token) == Some(token) else {
        return (@cmd.none, model)
      }
      expire_account(dispatch, model)
    }
    RefreshClicked => {
      let local_console = model.is_local_console()
      let epoch = model.account_epoch + (if local_console { 1 } else { 0 })
      (
        @cmd.batch([
          fetch_account(
            dispatch,
            false,
            epoch,
            local_console~,
            allow_guest=model.supports_guest(),
          ),
          if local_console {
            fetch_console_me(dispatch)
          } else {
            @cmd.none
          },
        ]),
        {
          ..model,
          account_epoch: epoch,
          console: {
            ..model.console,
            roster_sync: RosterRefreshing,
            roster_request_generation: model.console.roster_request_generation +
            1,
            access_error: None,
          },
          account_controls: { ..model.account_controls, error: None, },
        },
      )
    }
    SignOutClicked => {
      guard !model.console.busy else { return (@cmd.none, model) }
      (
        sign_out(dispatch),
        {
          ..model,
          console: { ..model.console, busy: true, access_error: None, },
        },
      )
    }
    SignOutFailed(message, token~) => {
      guard token == model.account.map(account => account.token) else {
        return (@cmd.none, model)
      }
      let console = { ..model.console, busy: false, }
      // A token names the Cloud account's sign-out; without one, the local
      // console signed out of its own host.
      (
        @cmd.none,
        if token is Some(_) {
          {
            ..model,
            console,
            account_controls: {
              ..model.account_controls,
              error: Some(message),
            },
          }
        } else {
          { ..model, console: { ..console, access_error: Some(message), }, }
        },
      )
    }
    SignOutDone(token~) => {
      guard token == model.account.map(account => account.token) else {
        return (@cmd.none, model)
      }
      // Signing out on purpose also stops this browser's pushes. The relay
      // dropped its row with the session; this drops the browser's side.
      // An expired sign-in keeps it, so signing in again resumes them.
      let (command, next) = console_signed_out(dispatch, model)
      (@cmd.batch([command, @web_push.forget()]), next)
    }
  }
}

///|
/// Fold one device-roster reply into the model. Every device the roster
/// grants keeps or gains a channel, so the Work list shows all of them; the
/// page works on `page_device`, and a missing, revoked, or offline target
/// never falls through to another device. A page opened without one (Cloud)
/// works on no device until the user opens one. A retired device loses its
/// state here;
/// if the same relay id is later re-added, its fresh WebSocket epoch also
/// rejects delayed callbacks from the retired connection.
fn apply_roster(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  metas : Array[DeviceMeta],
) -> (@cmd.Cmd, Model) {
  let commands : Array[@cmd.Cmd] = []
  let mut websocket_epoch = model.websocket_epoch
  let page_channel : @interop.ChannelId? = model.console.page_device.map(id => {
    @interop.ChannelId::of_device(id)
  })
  // Fold the snapshot into `devices` in relay order. A device missing from
  // `metas` is retired here: dropping it removes its conversations and unloads
  // its WebSocket subscription before update's commands run. An already-active
  // device keeps its reconnect loop when the advisory `online` flag drops; one
  // first listed while offline stays `state: None` until a later refresh sees
  // it online.
  let prior : Map[@interop.ChannelId, DeviceState] = Map([])
  for device in model.devices {
    if device.state is Some(dev) {
      prior[device.channel] = dev
    }
  }
  let seen : Set[@interop.ChannelId] = Set([])
  let active : Set[@interop.ChannelId] = Set([])
  let devices : Array[Device] = []
  for meta in metas {
    let channel = @interop.ChannelId::of_device(meta.id)
    if seen.contains(channel) {
      continue
    }
    seen.insert(channel)
    let state : DeviceState? = match prior.get(channel) {
      Some(dev) => {
        // Only an explicit refresh retries a rejected handshake. Keep healthy
        // sockets and their conversations in place and fence old retry callbacks.
        let updated = if model.console.roster_sync is RosterRefreshing &&
          meta.online {
          if dev.bridge is (HostIncompatible | BridgeLost(_)) ||
            (dev.bridge is Connecting && dev.reconnect_failures > 0) {
            websocket_epoch += 1
            {
              ..dev,
              online: true,
              bridge: Connecting,
              websocket_epoch,
              reconnect_attempt: 0,
              reconnect_failures: 0,
              reconnect_paused: false,
            }
          } else if dev.bridge is Connected &&
            dev.project_catalog is Some(Err(_)) {
            let generation = dev.projects_request_generation + 1
            commands.push(
              fetch_projects(
                dispatch,
                dev.channel,
                dev.connection_generation,
                generation,
              ),
            )
            {
              ..dev,
              online: true,
              projects_request_generation: generation,
              project_catalog: None,
            }
          } else {
            { ..dev, online: true, }
          }
        } else {
          { ..dev, online: meta.online, }
        }
        Some(updated)
      }
      None =>
        if meta.online {
          websocket_epoch += 1
          Some({ ..empty_device_state(channel, online=true), websocket_epoch, })
        } else {
          None
        }
    }
    if state is Some(_) {
      active.insert(channel)
    }
    devices.push({ channel, name: meta.name, hostname: meta.hostname, state, })
  }
  let conversations = model.conversations.filter(conv => {
    active.contains(conv.device)
  })
  // The browser's inert Local default is restored whenever its pinned target
  // has no active channel. The full console frame is gated then, so no UI
  // action can accidentally treat Local as a usable browser device.
  let focused = if page_channel is Some(channel) && active.contains(channel) {
    channel
  } else {
    @interop.ChannelId::Local
  }
  let refocused = focused != model.focused
  let reconciled = {
    ..model,
    devices,
    websocket_epoch,
    conversations,
    console: { ..model.console, roster_sync: RosterReady, },
  }
  // Use the same focus transition as a device-scoped action. Besides changing
  // the channel, it clears every focused-host mirror. Entering inert Local
  // after the target disappears performs only that reset; returning to the
  // target also refetches its settings, capabilities, and installed skills.
  let (focus_cmd, reconciled) = if refocused {
    focus_channel(dispatch, reconciled, focused)
  } else {
    (@cmd.none, reconciled)
  }
  commands.push(focus_cmd)
  let reconciled = if model.cloud_identity() is Some(_) ||
    model.cloud_draft_identity() is Some(_) {
    { ..reconciled, selected_conversation: model.selected_conversation, }
  } else {
    reconciled
  }
  (@cmd.batch(commands), reconciled)
}

///|
/// Test-only: a browser-console-shaped model, as `initial_model()` builds
/// in a browser before `/v2/auth/me` answers.
fn console_test_model() -> Model {
  {
    ..initial_model(desktop=false),
    devices: [],
    focused: @interop.ChannelId::Local,
    console: empty_console_state(Some("d_on")),
  }
}

///|
fn console_test_roster() -> Array[DeviceMeta] {
  [
    { id: "d_on", name: "Mac", hostname: Some("mac.local"), online: true, },
    { id: "d_off", name: "PC", hostname: None, online: false, },
  ]
}

///|
test "the account row stays the same when navigating between devices and Cloud" {
  let roster = [
    ..console_test_roster(),
    { id: "d_air", name: "Air", hostname: None, online: true, },
  ]
  let model = roster_test_model(Some("d_on"), roster)
  let model = {
    ..model,
    console: {
      ..model.console,
      auth: AuthSignedIn(login="octocat", avatar=""),
    },
  }
  guard model.sidebar_component_input().account is Some(account) else {
    fail("a signed-in browser page shows its account")
  }
  assert_eq(account.login, "octocat")
  let cloud = { ..model, console: { ..model.console, page_device: None, }, }
  guard cloud.sidebar_component_input().account is Some(account) else {
    fail("a Cloud page shows its account")
  }
  assert_eq(account.login, "octocat")
}

///|
/// A browser page signed in and given `metas` as its first roster.
fn roster_test_model(page_device : String?, metas : Array[DeviceMeta]) -> Model {
  let dispatch = test_dispatch()
  let model = {
    ..console_test_model(),
    console: empty_console_state(page_device),
  }
  let (_, signed) = update(
    dispatch,
    Console(MeLoaded(login="o", avatar="")),
    model,
  )
  let (_, listed) = update(
    dispatch,
    Console(RosterLoaded(metas, generation=1)),
    signed,
  )
  listed
}

///|
test "the roster connects every online device and the page works only on its own" {
  let metas : Array[DeviceMeta] = [
    { id: "d_one", name: "One", hostname: None, online: true, },
    { id: "d_two", name: "Two", hostname: None, online: true, },
    { id: "d_off", name: "Off", hostname: None, online: false, },
  ]
  // The Work list holds every online device; the page focuses its own.
  let page = roster_test_model(Some("d_two"), metas)
  assert_true(page.focused == Remote("d_two"))
  assert_true(page.device_state(Remote("d_one")) is Some(_))
  assert_true(page.device_state(Remote("d_off")) is None)
  // A Cloud page lists them too but works on none until the user opens one.
  let cloud = roster_test_model(None, metas)
  assert_true(cloud.focused == @interop.ChannelId::Local)
  assert_true(cloud.work_available() && !cloud.has_host())
  // An offline page device never falls through to an online one.
  let offline = roster_test_model(Some("d_off"), metas)
  assert_true(offline.focused == @interop.ChannelId::Local)
  assert_true(offline.is_console_gated())
}

///|
test "devices unify offline entries and active runtime state across roster refreshes" {
  let dispatch = test_dispatch()
  let initial : Array[DeviceMeta] = [
    { id: "d_box", name: "Box", hostname: Some("box.local"), online: false, },
  ]
  let offline = roster_test_model(Some("d_box"), initial)
  assert_eq(offline.devices.length(), 1)
  assert_false(offline.has_active_devices())
  assert_true(
    offline.device_by_id("d_box")
    is Some({ name: "Box", hostname: Some("box.local"), state: None, .. }),
  )
  assert_false(offline.device_by_id("d_box").unwrap().is_online())
  assert_true(offline.focused == Local)
  assert_true(offline.is_console_gated())
  assert_eq(offline.sidebar_component_input().notices, [
    shell_text(offline.locale, NoOnlineDevice),
  ])
  assert_true(
    offline
    .device_by_id("d_box")
    .unwrap()
    .workspace_device(offline.locale, online=false).project_notice
    is None,
  )
  // Coming online activates the device and focuses it.
  let came_online : Array[DeviceMeta] = [
    { id: "d_box", name: "Box", hostname: Some("box.local"), online: true, },
  ]
  let (_, active) = update(
    dispatch,
    Console(RosterLoaded(came_online, generation=1)),
    offline,
  )
  assert_true(active.has_active_devices())
  assert_true(active.focused == Remote("d_box"))
  assert_false(active.is_console_gated())
  guard active.device_state(Remote("d_box")) is Some(dev_online) else {
    fail("device should activate once online")
  }
  assert_true(dev_online.online)
  let epoch = dev_online.websocket_epoch
  // Dropping back to advisory `online: false` while renaming preserves runtime
  // state and reconnect identity instead of tearing the channel down.
  let blipped : Array[DeviceMeta] = [
    {
      id: "d_box",
      name: "Workstation",
      hostname: Some("ws.local"),
      online: false,
    },
  ]
  let (_, kept) = update(
    dispatch,
    Console(RosterLoaded(blipped, generation=1)),
    active,
  )
  assert_eq(kept.focused_device_name(), "Workstation")
  guard kept.device_by_id("d_box") is Some(device) &&
    device.state is Some(dev_blipped) else {
    fail("active device must keep its state when advisory online drops")
  }
  assert_eq(device.hostname, Some("ws.local"))
  assert_false(dev_blipped.online)
  assert_false(device.is_online())
  assert_eq(dev_blipped.websocket_epoch, epoch)
  assert_true(
    device.workspace_device(kept.locale, online=device.is_online()).project_notice
    is None,
  )
  assert_eq(
    device.settings_summary().connection_label(kept.locale),
    @settings.text(kept.locale, DeviceOffline),
  )
}

///|
test "a 401 anywhere signs the console out and drops every channel" {
  let dispatch = test_dispatch()
  let (_, signed) = update(
    dispatch,
    Console(MeLoaded(login="o", avatar="")),
    console_test_model(),
  )
  let (_, listed) = update(
    dispatch,
    Console(RosterLoaded(console_test_roster(), generation=1)),
    signed,
  )
  let (_, out) = update(dispatch, Console(MeUnauthorized), listed)
  assert_true(out.console.auth is AuthSignedOut)
  inspect(out.devices.length(), content="0")
  inspect(out.conversations.length(), content="0")
  assert_true(out.console.roster_sync is RosterLoading)
  // A roster reply that outlived the session must not resurrect channels.
  let (_, stale) = update(
    dispatch,
    Console(RosterLoaded(console_test_roster(), generation=1)),
    out,
  )
  inspect(stale.devices.length(), content="0")
}

///|
test "a revoked page device takes its settings and conversations with it" {
  let dispatch = test_dispatch()
  let model = {
    ..console_test_model(),
    console: empty_console_state(Some("d_a")),
  }
  let (_, signed) = update(
    dispatch,
    Console(MeLoaded(login="o", avatar="")),
    model,
  )
  let metas : Array[DeviceMeta] = [
    { id: "d_a", name: "A", hostname: None, online: true, },
    { id: "d_b", name: "B", hostname: None, online: true, },
  ]
  let (_, listed) = update(
    dispatch,
    Console(RosterLoaded(metas, generation=1)),
    signed,
  )
  assert_true(listed.focused == Remote("d_a"))
  let seeded = {
    ..listed
    .replace_conversation(
      empty_conversation(
        @interop.ChannelId::Remote("d_a"),
        "s1",
        @interop.ChannelId::Remote("d_a").test_project(),
      ),
    )
    .with_host_settings(mirror => {
      ..mirror.enqueue(settings_patch()).enqueue(settings_patch()),
      current: Some(
        host_settings(
          provider="custom",
          revision=7,
          custom_api_url="https://old.example/chat",
          has_deepseek_key=true,
          has_custom_key=true,
        ),
      ),
      deferred: Some(
        host_settings(provider="deepseek", revision=8, has_deepseek_key=true),
      ),
      error: None,
    }),
    setup_api_key: "old-device-key",
    installed_skills: [
      {
        id: "old-host",
        name: "old",
        description: "",
        source: "old/source@1.0.0",
        registry: Some({ module_name: "old/source", }),
        builtin: false,
        enabled: true,
      },
    ],
  }
  let survivor : Array[DeviceMeta] = [
    { id: "d_b", name: "B", hostname: None, online: true, },
  ]
  let (_, refreshed) = update(
    dispatch,
    Console(RosterLoaded(survivor, generation=1)),
    seeded,
  )
  assert_true(refreshed.focused == @interop.ChannelId::Local)
  assert_true(refreshed.device_state(Remote("d_a")) is None)
  assert_eq(refreshed.installed_skills.length(), 0)
  // The retired device's settings left with its device state.
  assert_false(refreshed.host_settings_loaded())
  assert_true(refreshed.host_settings_mirror() == HostSettingsMirror::loading())
  inspect(refreshed.setup_api_key, content="")
  inspect(
    refreshed.conversations
    .iter()
    .filter(conv => conv.device == Remote("d_a"))
    .count(),
    content="0",
  )
}

///|
test "an older roster reply cannot restore a device removed by a newer one" {
  let dispatch = test_dispatch()
  let model = {
    ..console_test_model(),
    console: empty_console_state(Some("d_a")),
  }
  let (_, signed) = update(
    dispatch,
    Console(MeLoaded(login="o", avatar="")),
    model,
  )
  let original : Array[DeviceMeta] = [
    { id: "d_a", name: "A", hostname: None, online: true, },
    { id: "d_b", name: "B", hostname: None, online: true, },
  ]
  let (_, listed) = update(
    dispatch,
    Console(RosterLoaded(original, generation=1)),
    signed,
  )
  // A fresh account check starts generation 2. Its authoritative roster
  // reply removes A.
  let (_, refreshing) = update(
    dispatch,
    Console(MeLoaded(login="o", avatar="")),
    listed,
  )
  let survivor : Array[DeviceMeta] = [
    { id: "d_b", name: "B", hostname: None, online: true, },
  ]
  let (_, current) = update(
    dispatch,
    Console(RosterLoaded(survivor, generation=2)),
    refreshing,
  )
  let (_, stale) = update(
    dispatch,
    Console(RosterLoaded(original, generation=1)),
    current,
  )
  inspect(stale.devices.length(), content="1")
  inspect(stale.devices[0].id(), content="d_b")
  assert_true(stale.device_state(Remote("d_a")) is None)
  assert_true(stale.focused == @interop.ChannelId::Local)
}

///|
test "opening another device's work moves the page onto that device" {
  let dispatch = test_dispatch()
  let metas : Array[DeviceMeta] = [
    { id: "d_a", name: "A", hostname: None, online: true, },
    { id: "d_b", name: "B", hostname: None, online: true, },
  ]
  // A sidebar row on another device.
  let page = roster_test_model(Some("d_a"), metas)
  let (_, opened) = update(dispatch, OpenSession(Remote("d_b"), "s-b"), page)
  assert_true(opened.focused == Remote("d_b"))
  assert_true(opened.navigation_location() is Some({ device: Some("d_b"), .. }))
  // Another device's route, as Back or a link reaches it, stays in the page;
  // one the account does not hold shows the device gate.
  let (_, routed) = apply_browser_navigation(
    dispatch,
    { path: @routes.device_entry_path("d_b"), },
    page,
  )
  assert_true(routed.focused == Remote("d_b"))
  let (_, missing) = apply_browser_navigation(
    dispatch,
    { path: @routes.device_entry_path("d_gone"), },
    routed,
  )
  assert_true(missing.is_console_gated())
  // An import from a Cloud page opens on the device it imported into.
  let cloud = roster_test_model(None, metas)
  guard cloud.device_state(Remote("d_b")) is Some(dev) else {
    fail("device B not held")
  }
  let (_, imported) = open_host_import(
    dispatch,
    @cmd.none,
    cloud,
    {
      channel: Remote("d_b"),
      connection_generation: dev.connection_generation,
      workspace: "/home/u/proj",
      worktree_of: None,
    },
    "imported",
  )
  assert_true(
    imported.navigation.location
    is Some({ device: Some("d_b"), target: Session("imported"), }),
  )
}

///|
test "a row click that raced its device's removal is dropped" {
  let dispatch = test_dispatch()
  let model = {
    ..console_test_model(),
    console: empty_console_state(Some("d_a")),
  }
  let (_, signed) = update(
    dispatch,
    Console(MeLoaded(login="o", avatar="")),
    model,
  )
  let metas : Array[DeviceMeta] = [
    { id: "d_a", name: "A", hostname: None, online: true, },
  ]
  let (_, listed) = update(
    dispatch,
    Console(RosterLoaded(metas, generation=1)),
    signed,
  )
  let (_, next) = update(dispatch, OpenSession(Remote("gone"), "s-x"), listed)
  assert_true(next.focused == Remote("d_a"))
  inspect(
    next.conversations
    .iter()
    .filter(conv => conv.device == Remote("gone"))
    .count(),
    content="0",
  )
}

///|
test "sign-out tears every channel down and returns to the gate" {
  let dispatch = test_dispatch()
  let (_, signed) = update(
    dispatch,
    Console(MeLoaded(login="o", avatar="")),
    console_test_model(),
  )
  let (_, listed) = update(
    dispatch,
    Console(RosterLoaded(console_test_roster(), generation=1)),
    signed,
  )
  let (_, out) = update(dispatch, Console(SignOutDone(token=None)), listed)
  assert_true(out.console.auth is AuthSignedOut)
  assert_false(out.console.busy)
  inspect(out.devices.length(), content="0")
  inspect(out.conversations.length(), content="0")
  inspect(out.active_session, content="")
  assert_true(out.focused == @interop.ChannelId::Local)
}

///|
test "a failed sign-out re-enables the account actions" {
  let dispatch = test_dispatch()
  let (_, signed) = update(
    dispatch,
    Console(MeLoaded(login="o", avatar="")),
    console_test_model(),
  )
  let (_, signing_out) = update(dispatch, Console(SignOutClicked), signed)
  let (_, failed_once) = update(
    dispatch,
    Console(SignOutFailed(Diagnostic("boom"), token=None)),
    signing_out,
  )
  let (_, failed_twice) = update(
    dispatch,
    Console(SignOutFailed(Diagnostic("boom"), token=None)),
    signing_out,
  )
  assert_false(failed_once.console.busy)
  assert_true(failed_once.console.access_error == Some(Diagnostic("boom")))
  assert_true(failed_once.console == failed_twice.console)
}

///|
test "a roster failure reports without leaving the signed-in frame" {
  let dispatch = test_dispatch()
  let (_, signed) = update(
    dispatch,
    Console(MeLoaded(login="o", avatar="")),
    console_test_model(),
  )
  let (_, failed) = update(
    dispatch,
    Console(RosterFailed(message=Diagnostic("boom"), generation=1)),
    signed,
  )
  assert_true(failed.console.auth is AuthSignedIn(..))
  assert_true(failed.console.roster_sync is RosterFailed(Diagnostic("boom")))
}

///|
/// The signed-out reset, from a 401 anywhere: the page's device channel closes,
/// and the account layer returns to the gate card. A fresh sign-in reconnects
/// through `apply_roster` and opens its first conversation once workspaces load.
fn console_signed_out(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  let (retire_command, model) = focus_channel(dispatch, model, Local)
  let retirements = model.composer_entry_changes.copy()
  for conversation in model.conversations {
    retirements.push(
      @composer.Retire(
        @interop.Host({
          channel: conversation.device,
          session: conversation.session_id,
        }),
      ),
    )
  }
  (
    retire_command,
    {
      ..model,
      composer_entry_changes: retirements,
      devices: [],
      focused: @interop.ChannelId::Local,
      active_session: "",
      loading_conversation: None,
      conversations: [],
      console: {
        ..model.console,
        auth: AuthSignedOut,
        roster_sync: RosterLoading,
        busy: false,
        access_error: None,
      },
    },
  )
}

///|
test "a roster 401 belongs to its request generation and captured account" {
  let model = {
    ..console_test_model(),
    account: Some({
      token: "ts_B",
      user: { user_id: "B", login: "bob", avatar_url: "", },
    }),
    console: {
      ..console_test_model().console,
      auth: AuthSignedIn(login="bob", avatar=""),
      roster_request_generation: 2,
    },
  }
  for (generation, token) in [(1, "ts_A"), (2, "ts_A"), (1, "ts_B")] {
    let (_, unchanged) = update(
      test_dispatch(),
      Console(RosterUnauthorized(generation~, token=Some(token))),
      model,
    )
    assert_true(unchanged.account == model.account)
    assert_true(unchanged.console.auth == model.console.auth)
    assert_true(unchanged.devices == model.devices)
  }
  let (_, expired) = update(
    test_dispatch(),
    Console(RosterUnauthorized(generation=2, token=Some("ts_B"))),
    model,
  )
  assert_true(expired.account is None)
  assert_true(expired.console.auth is AuthSignedOut)
}

///|
test "account changes retire focused host mirrors before the new roster answers" {
  let dispatch = test_dispatch()
  let channel = @interop.ChannelId::Remote("d_on")
  let root = channel.test_project()
  let (_, signed) = update(
    dispatch,
    Console(MeLoaded(login="alice", avatar="")),
    console_test_model(),
  )
  let (_, listed) = update(
    dispatch,
    Console(RosterLoaded(console_test_roster(), generation=1)),
    signed,
  )
  let old = {
    ..listed.with_host_settings(mirror => {
      ..mirror,
      current: Some(
        host_settings(
          provider="deepseek",
          revision=7,
          custom_api_url="https://old.example/chat",
          has_deepseek_key=true,
        ),
      ),
    }),
    account: Some({
      token: "ts_A",
      user: { user_id: "A", login: "alice", avatar_url: "", },
    }),
    installed_skills: [
      {
        id: "old",
        name: "old",
        description: "",
        source: "old/source@1.0.0",
        registry: None,
        builtin: false,
        enabled: true,
      },
    ],
    file_panel: {
      ..listed.file_panel,
      watching: Some({
        owner: { channel, session: "s1", },
        root,
        files: [],
        directories: [],
        recursive: false,
      }),
      watch_generation: 3,
    },
  }
  let account : @protocol.AccountSession = {
    token: "ts_B",
    user: { user_id: "B", login: "bob", avatar_url: "", },
  }
  let (_, pending) = account_loaded(
    dispatch,
    old,
    old.account_epoch,
    Ok(Some(account)),
  )
  assert_true(pending.account == Some(account))
  assert_true(pending.focused == Local)
  assert_true(pending.devices.is_empty() && pending.conversations.is_empty())
  assert_false(pending.host_settings_loaded())
  assert_true(pending.installed_skills.is_empty())
  assert_true(pending.file_panel.watching is None)
  assert_eq(pending.file_panel.watch_generation, 4)
  let (_, failed) = update(
    dispatch,
    Console(
      RosterFailed(
        message=Diagnostic("HTTP 503"),
        generation=pending.console.roster_request_generation,
      ),
    ),
    pending,
  )
  assert_true(failed.account == Some(account))
  assert_false(failed.host_settings_loaded())
  assert_true(failed.installed_skills.is_empty())
  assert_true(failed.file_panel.watching is None)
  // Refreshing the same credential does not discard host configuration.
  let (_, refreshed) = account_loaded(
    dispatch,
    old,
    old.account_epoch,
    Ok(old.account),
  )
  assert_true(refreshed.host_settings() is Some({ revision: 7, .. }))
}

///|
test "a late browser logout result cannot clear a newer account" {
  let account : @protocol.AccountSession = {
    token: "ts_B",
    user: { user_id: "B", login: "bob", avatar_url: "", },
  }
  let model = { ..console_test_model(), account: Some(account), }
  let (_, unchanged) = update(
    test_dispatch(),
    Console(SignOutDone(token=Some("ts_A"))),
    model,
  )
  assert_true(unchanged.account == Some(account))
  let (_, unchanged) = update(
    test_dispatch(),
    Console(SignOutFailed(Diagnostic("old failure"), token=Some("ts_A"))),
    model,
  )
  assert_true(unchanged.console.access_error is None)
  assert_true(unchanged.account_controls.error is None)
}

///|
fn remove_console_device(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  id : String,
) -> (@cmd.Cmd, Model) {
  guard model.account is Some(account) else { return (@cmd.none, model) }
  (
    revoke_console_device(dispatch, id, account.token),
    { ..model, console: { ..model.console, device_removal: Removing(id), }, },
  )
}
