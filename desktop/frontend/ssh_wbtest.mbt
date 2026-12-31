///|
test "removing SSH host retires only that host's device, conversations, and pending navigation" {
  let dispatch = test_dispatch()
  let profile : @protocol.SshProfile = {
    id: "ssh-remove-test",
    command: "ssh build",
    projects: None,
    display_name: None,
  }
  let other = { ..profile, id: "ssh-remove-other", command: "ssh other", }
  let channel : @interop.ChannelId = Remote(profile.id)
  for focused in [channel, @interop.Local, @interop.Remote(other.id)] {
    let base = { ..test_model(), is_desktop: true, }
      .register_ssh(profile)
      .register_ssh(other)
    let local_conversations = base.conversations
    let base = base.replace_device({
      ..empty_device_state(channel),
      bridge: Connected,
      workspaces: [Workspace(channel.test_project())],
    })
    let base = {
      ..base,
      focused,
      conversations: local_conversations +
      [empty_conversation(channel, "remote", channel.test_project())],
    }
    @interop.set_ssh_epoch(channel, Some(7))
    let (_, removed) = update(dispatch, SshEvent(HostRemoved(profile.id)), base)
    assert_true(removed.device_state(channel) is None)
    assert_true(removed.device_state(Local) == base.device_state(Local))
    assert_true(
      removed.device_state(Remote(other.id)) ==
      base.device_state(Remote(other.id)),
    )
    assert_true(removed.conversations == local_conversations)
    assert_false(removed.devices.any(host => host.id() == profile.id))
    assert_eq(removed.focused, if focused == channel { Local } else { focused })
    assert_eq(@interop.current_ssh_epoch(channel), None)
    assert_true(@interop.is_native_ssh(channel))
  }
}

///|
test "SSH bridge readiness and disconnect update only the remote device" {
  let dispatch = test_dispatch()
  let profile : @protocol.SshProfile = {
    id: "ssh-ready-test",
    command: "ssh build",
    projects: None,
    display_name: None,
  }
  let channel : @interop.ChannelId = Remote(profile.id)
  let root = channel.test_project()
  let base = { ..test_model(), is_desktop: true, }.register_ssh(profile)
  let base = base.replace_device({
    ..base.device_state(channel).unwrap(),
    workspaces: [Workspace(root)],
  })
  let local_device = base.device_state(Local)
  let (_, connected) = update(dispatch, SshEvent(BridgeReady(profile.id)), base)
  assert_true(connected.ssh_online(profile.id))
  assert_true(connected.device_by_id(profile.id).unwrap().is_online())
  assert_eq(connected.focused, Local)
  assert_true(connected.device_state(Local) == local_device)
  let (_, offline) = update(
    dispatch,
    SshEvent(
      BridgeUnavailable(
        host=profile.id,
        message="connection lost",
        cancelled=false,
      ),
    ),
    connected,
  )
  assert_false(offline.ssh_online(profile.id))
  assert_true(
    offline.device_state(channel)
    is Some({ bridge: BridgeLost("connection lost"), workspaces: [saved], .. }) &&
    saved.uri == root,
  )
}

///|
test "disconnect cancels a pending SSH project switch before the reconnect catalog" {
  let dispatch = test_dispatch()
  let channel : @interop.ChannelId = Remote("ssh-switch")
  let old = channel.test_project()
  let target = channel.test_resource("/work/new")
  let model = {
    ..test_model(),
    is_desktop: true,
    focused: channel,
    devices: [
      Device::active({
        ..empty_device_state(channel),
        bridge: Connected,
        workspaces: [Workspace(old)],
        project_catalog: Some(Ok(())),
        active_store: Some(old),
      }),
    ],
    active_session: "previous",
    conversations: [empty_conversation(channel, "previous", old)],
  }
  let (_, waiting) = open_registered_project(
    dispatch,
    model,
    channel,
    Workspace(target),
  )
  assert_true(waiting.composer_input().presentation.disabled)
  let (_, lost) = update(
    dispatch,
    FromDevice(channel, BridgeUnavailable("lost")),
    waiting,
  )
  assert_true(lost.pending_project_adoption is None)
  assert_eq(lost.notifications.length(), 1)
  let (_, ready) = update(dispatch, FromDevice(channel, BridgeReady), lost)
  let dev = ready.device_state(channel).unwrap()
  let (_, restored) = update(
    dispatch,
    FromDevice(
      channel,
      ProjectsLoaded(
        [Workspace(old), Workspace(target)],
        missing=[],
        chat_root=None,
        conversation_workspace=None,
        connection_generation=dev.connection_generation,
        request_generation=dev.projects_request_generation,
      ),
    ),
    ready,
  )
  assert_eq(restored.active_session, "previous")
  assert_eq(restored.device_state(channel).unwrap().active_store, Some(old))
  assert_false(restored.composer_input().presentation.disabled)
}

///|
test "SSH modal stacks above project picker while preserving the open request" {
  let dispatch = test_dispatch()
  let (_, picker) = update(dispatch, PickProject(Local), {
    ..test_model(),
    is_desktop: true,
  })
  assert_true(picker.project_picker is Some(_))
  let (_, opened) = update(dispatch, SshEvent(ModalOpenChanged(true)), picker)
  assert_true(opened.project_picker == picker.project_picker)
  assert_true(opened.ssh_modal_open)
  assert_true(opened.covering_tool_overlay())
  let (_, closed) = update(dispatch, SshEvent(ModalOpenChanged(false)), opened)
  assert_true(closed.project_picker == picker.project_picker)
  assert_false(closed.ssh_modal_open)
}

///|
test "renaming SSH preserves connected projects and host ordering" {
  let profile : @protocol.SshProfile = {
    id: "ssh-rename-test",
    command: "ssh -F '/tmp/config file' build",
    projects: None,
    display_name: None,
  }
  let second = { ..profile, id: "ssh-second-test", command: "ssh second", }
  let channel : @interop.ChannelId = Remote(profile.id)
  let model = { ..test_model(), is_desktop: true, }
    .register_ssh(profile)
    .register_ssh(second)
  let root = channel.test_project()
  let model = model.replace_device({
    ..empty_device_state(channel),
    bridge: Connected,
    workspaces: [Workspace(root)],
  })
  let renamed = { ..profile, display_name: Some("Build server"), }
  let (_, saved) = update(
    test_dispatch(),
    SshEvent(ProfileRegistered(renamed)),
    model,
  )
  assert_true(saved.device_state(channel) == model.device_state(channel))
  assert_eq(saved.focused, model.focused)
  let projects : Array[@project.Input] = []
  for entry in saved.work_overview_entries(saved.device_state(channel).unwrap()) {
    if entry is @section.Project(project) {
      projects.push(project)
    }
  }
  assert_eq(projects.length(), 1)
  assert_eq(projects[0].label, @resource.label(root))
  assert_true(
    projects[0].host is Some({ name: "Build server", online: true, ssh: true, }),
  )
  assert_true(
    saved.device_by_id(profile.id)
    is Some({ name: "Build server", state: Some({ online: true, .. }), .. }),
  )
}

///|
test "SSH host mismatch marks remote channel incompatible without affecting Local" {
  let dispatch = test_dispatch()
  let id = "ssh-incompatible"
  let channel : @interop.ChannelId = Remote(id)
  let base = {
    ..{ ..test_model(), is_desktop: true, }.register_ssh({
      id,
      command: "ssh demo",
      projects: None,
      display_name: None,
    }),
    focused: channel,
  }
  let (_, rejected) = update(dispatch, SshEvent(HostMismatched(id)), base)
  assert_true(rejected.host_incompatible())
  assert_false(rejected.ssh_online(id))
  assert_true(rejected.device_state(Local) == base.device_state(Local))
  let (_, ready) = update(dispatch, SshEvent(BridgeReady(id)), rejected)
  assert_true(ready.ssh_online(id))
  assert_false(ready.host_incompatible())
}

///|
test "GitHub login can only refresh its own host on the original connection" {
  let dispatch = test_dispatch()
  let remote : @interop.ChannelId = Remote("github-ssh")
  let dev = { ..empty_device_state(remote), bridge: Connected, }
  let owner = dev.connector_owner()
  let model = integrated_cloud_model()
  let base = { ..model, devices: model.devices + [Device::active(dev)], }
  let (_, waiting) = update_connectors(dispatch, base, owner, Connect("github"))
  let reply : @connectors.Msg = Received(1, Some("github"), {
    authorization: None,
    error: None,
    connectors: [
      {
        id: "github",
        name: "github",
        skill: "github",
        source: "github",
        auth: "oauth",
        connected: true,
        error: None,
      },
    ],
  })
  for host in [None, Some(@interop.ChannelId::Local), Some(remote)] {
    let picker = {
      ..GithubPicker::fresh(waiting, host),
      connector_id: Some("github"),
    }
    let current = { ..waiting, github_import: Some(picker), }
    let (_, ready) = update_connectors(dispatch, current, owner, reply)
    assert_eq(ready.github_import.unwrap().loading_repos, host == Some(remote))
    assert_true(ready.cloud_connectors == base.cloud_connectors)
    assert_true(ready.device_state(Local) == base.device_state(Local))
  }
  // An unrelated login in settings may have the same server name.
  let picker = {
    ..GithubPicker::fresh(waiting, Some(remote)),
    connector_id: Some("other:github"),
  }
  let (_, unchanged) = update_connectors(
    dispatch,
    { ..waiting, github_import: Some(picker), },
    owner,
    reply,
  )
  assert_false(unchanged.github_import.unwrap().loading_repos)
  let reconnected = waiting.replace_device({
    ..waiting.device_state(remote).unwrap(),
    connection_generation: 1,
  })
  let (_, ignored) = update_connectors(dispatch, reconnected, owner, reply)
  assert_true(ignored == reconnected)
}

///|
test "offline SSH navigation reuses in-flight connection, supersedes target, and fences leaving" {
  let dispatch = test_dispatch()
  let id = "open-project"
  let channel : @interop.ChannelId = Remote(id)
  let project_a = channel.test_project()
  let project_b = @common.Uri::parse(
    "openseek://remote.open-project/second",
    strict=true,
  )
  let profile : @protocol.SshProfile = {
    id,
    command: "ssh build",
    display_name: None,
    projects: Some([project_a.to_string(), project_b.to_string()]),
  }
  let base = { ..test_model(), is_desktop: true, }.register_ssh(profile)
  assert_eq(base.device_state(channel).unwrap().workspace_uris(), [
    project_a, project_b,
  ])
  assert_false(base.ssh_online(id))
  assert_true(sidebar_project_for_test({ ..base, focused: channel, }).can_start)
  // First offline open issues request id 1.
  let (_, first) = update(dispatch, NewChatIn(channel, Some(project_a)), base)
  assert_eq(first.focused, channel)
  assert_true(first.ssh_connection_request() == Some({ id: 1, host: id, }))
  // Switching destination on the same host while connecting reuses request id 1
  // and supersedes target to project_b.
  let (_, second) = update(dispatch, NewChatIn(channel, Some(project_b)), first)
  assert_true(second.ssh_connection_request() == Some({ id: 1, host: id, }))
  let (_, ready) = update(dispatch, SshEvent(BridgeReady(id)), second)
  assert_true(ready.ssh_online(id))
  assert_true(ready.ssh_connection_request() is None)
  assert_eq(ready.focused_device().unwrap().active_store, Some(project_b))
  // Leaving to Local before readiness fences late BridgeReady from stealing navigation.
  let (_, left) = update(dispatch, NewChatIn(Local, None), second)
  let (_, late_ready) = update(dispatch, SshEvent(BridgeReady(id)), left)
  assert_eq(late_ready.focused, Local)
  assert_true(late_ready.navigation.pending_ssh_open is None)
  // Cached project parsing handles invalid URIs safely.
  assert_eq(@ssh.parse_projects(["not a URI"]), [])
  assert_eq(@ssh.parse_projects([]), [])
}

///|
test "failed offline SSH open allows retry while explicit cancel or Add Project clears pending nav" {
  let dispatch = test_dispatch()
  let id = "retry-cancel-open"
  let channel : @interop.ChannelId = Remote(id)
  let project = channel.test_project()
  let base = { ..test_model(), is_desktop: true, }.register_ssh({
    id,
    command: "ssh build",
    display_name: None,
    projects: Some([project.to_string()]),
  })
  let (_, connecting) = update(
    dispatch,
    NewChatIn(channel, Some(project)),
    base,
  )
  assert_true(connecting.ssh_connection_request() == Some({ id: 1, host: id, }))
  // Connect failure deactivates request (no auto-retry loop) while preserving destination.
  let (_, failed) = update(dispatch, SshEvent(ConnectFailed(id)), connecting)
  assert_true(failed.ssh_connection_request() is None)
  assert_true(failed.navigation.pending_ssh_open is Some(_))
  // Manual retry succeeding resumes original destination.
  let (_, retried_ready) = update(dispatch, SshEvent(BridgeReady(id)), failed)
  assert_eq(retried_ready.focused_device().unwrap().active_store, Some(project))
  // Clicking project again after failure allocates a fresh request id (2).
  let (_, re_requested) = update(
    dispatch,
    NewChatIn(channel, Some(project)),
    failed,
  )
  assert_true(
    re_requested.ssh_connection_request() == Some({ id: 2, host: id, }),
  )
  // Explicit cancel clears pending navigation completely so late BridgeReady cannot revive it.
  let (_, cancelled) = update(
    dispatch,
    SshEvent(
      BridgeUnavailable(host=id, message="SSH disconnected", cancelled=true),
    ),
    connecting,
  )
  assert_true(cancelled.ssh_connection_request() is None)
  assert_true(cancelled.navigation.pending_ssh_open is None)
  let (_, late) = update(dispatch, SshEvent(BridgeReady(id)), cancelled)
  assert_eq(late.focused_device().unwrap().active_store, None)
  // Add Project (PickProjectRequested) supersedes prior pending navigation.
  let (_, superseded) = update(
    dispatch,
    SshEvent(PickProjectRequested(id)),
    failed,
  )
  assert_true(
    superseded.navigation.pending_ssh_open
    is Some({ host, target: PickProject, .. }) &&
    host == id,
  )
}

///|
test "opening an offline SSH conversation defers its read and never steals later navigation" {
  let dispatch = test_dispatch()
  for leave in [false, true] {
    let id = if leave { "open-session-leave" } else { "open-session" }
    let channel : @interop.ChannelId = Remote(id)
    let project = channel.test_project()
    let base = { ..test_model(), is_desktop: true, }.register_ssh({
      id,
      command: "ssh build",
      display_name: None,
      projects: None,
    })
    let base = {
      ..base,
      conversations: base.conversations +
      [
        {
          ..empty_conversation(channel, "saved", project),
          sync: ReloadFailed(generation=1, buffered=[]),
        },
      ],
    }
    let (_, connecting) = update(dispatch, OpenSession(channel, "saved"), base)
    assert_true(connecting.loading_conversation is None)
    assert_true(
      connecting.ssh_connection_request() == Some({ id: 1, host: id, }),
    )
    let waiting = if leave {
      update(dispatch, OpenSetup, connecting).1
    } else {
      connecting
    }
    let (_, ready) = update(dispatch, SshEvent(BridgeReady(id)), waiting)
    assert_true(ready.ssh_online(id))
    assert_true(ready.navigation.pending_ssh_open is None)
    if leave {
      assert_true(ready.settings_open && ready.settings_section is General)
      assert_true(ready.loading_conversation is Some({ session: "saved", .. }))
    } else {
      assert_eq(ready.active_session, "saved")
      assert_true(
        ready.loading_conversation
        is Some({ channel: owner, session: "saved", }) &&
        owner == channel,
      )
    }
    @interop.set_ssh_epoch(channel, None)
  }
}

///|
test "SSH project cache cannot replace a live registry" {
  let dispatch = test_dispatch()
  let id = "cached-projects"
  let channel : @interop.ChannelId = Remote(id)
  let cached : @protocol.SshProfile = {
    id,
    command: "ssh build",
    display_name: None,
    projects: Some([channel.test_project().to_string()]),
  }
  let base = { ..test_model(), is_desktop: true, }.register_ssh({
    id,
    command: "ssh build",
    display_name: None,
    projects: None,
  })
  let (_, ready) = update(dispatch, SshEvent(BridgeReady(id)), base)
  let (_, late) = update(dispatch, SshEvent(ProfileRegistered(cached)), ready)
  assert_eq(late.device_state(channel).unwrap().workspace_uris(), [])
  @interop.set_ssh_epoch(channel, None)
}

///|
test "auth submission failure preserves pending offline SSH destination for retry" {
  let dispatch = test_dispatch()
  let id = "auth-retry-open"
  let channel : @interop.ChannelId = Remote(id)
  let project = channel.test_project()
  let base = { ..test_model(), is_desktop: true, }.register_ssh({
    id,
    command: "ssh build",
    display_name: None,
    projects: Some([project.to_string()]),
  })
  let (_, connecting) = update(
    dispatch,
    NewChatIn(channel, Some(project)),
    base,
  )
  assert_true(connecting.ssh_connection_request() == Some({ id: 1, host: id, }))
  // AuthFailed emits BridgeUnavailable(..., cancelled=false), which deactivates
  // the in-flight request without discarding the pending navigation target.
  let (_, auth_failed) = update(
    dispatch,
    SshEvent(
      BridgeUnavailable(host=id, message="auth RPC failed", cancelled=false),
    ),
    connecting,
  )
  assert_true(auth_failed.ssh_connection_request() is None)
  assert_true(auth_failed.navigation.pending_ssh_open is Some(_))
  // Retrying the connection and reaching readiness resumes the original project.
  let (_, ready) = update(dispatch, SshEvent(BridgeReady(id)), auth_failed)
  assert_eq(ready.focused_device().unwrap().active_store, Some(project))
  assert_true(ready.navigation.pending_ssh_open is None)
}

///|
test "opening SSH modal does not cancel pending local project adoption or push history" {
  let dispatch = test_dispatch()
  let old = @interop.Local.test_project()
  let target = @interop.Local.test_resource("/work/added-local")
  let base = {
    ..test_model(),
    is_desktop: true,
    focused: Local,
    devices: [
      Device::active({
        ..empty_device_state(Local),
        bridge: Connected,
        workspaces: [Workspace(old)],
        project_catalog: Some(Ok(())),
        active_store: Some(old),
      }),
    ],
    active_session: "previous",
    conversations: [empty_conversation(Local, "previous", old)],
    navigation: {
      ..AppNavigation::empty(),
      location: Some({ device: Some("local"), target: Session("previous"), }),
      phase: Active,
    },
  }
  assert_true(base.navigation.location is Some(_))
  let (_, adopting) = open_registered_project(
    dispatch,
    base,
    Local,
    Workspace(target),
  )
  assert_true(adopting.pending_project_adoption is Some(_))
  let before_revision = adopting.navigation.revision
  // Opening any SSH modal (Add Host, Details, or auto-opened auth) is an
  // overlay rather than a route navigation and must not cancel adoption.
  let (_, modal_opened) = update(
    dispatch,
    SshEvent(ModalOpenChanged(true)),
    adopting,
  )
  assert_true(modal_opened.ssh_modal_open)
  assert_true(modal_opened.pending_project_adoption is Some(_))
  assert_eq(modal_opened.navigation.revision, before_revision)
  // Sanity check: an actual navigation visit with an active location does clear adoption.
  let (_, navigated) = update(
    dispatch,
    OpenSession(Local, "previous"),
    modal_opened,
  )
  assert_true(navigated.pending_project_adoption is None)
  assert_true(navigated.navigation.revision > before_revision)
}

///|
test "cross-host PickProjectRequested supersedes host A offline open and opens B picker from Local focus" {
  let dispatch = test_dispatch()
  let host_a = "host-a"
  let host_b = "host-b"
  let channel_a : @interop.ChannelId = Remote(host_a)
  let channel_b : @interop.ChannelId = Remote(host_b)
  let project_a = channel_a.test_project()
  let base = { ..test_model(), is_desktop: true, }
    .register_ssh({
      id: host_a,
      command: "ssh a",
      display_name: None,
      projects: Some([project_a.to_string()]),
    })
    .register_ssh({
      id: host_b,
      command: "ssh b",
      display_name: None,
      projects: None,
    })
  // Start offline open on host A.
  let (_, opening_a) = update(
    dispatch,
    NewChatIn(channel_a, Some(project_a)),
    base,
  )
  assert_true(
    opening_a.ssh_connection_request() == Some({ id: 1, host: host_a, }),
  )
  // User switches back to Local focus (e.g. via Settings) and requests Add Project on offline host B.
  let on_local = { ..opening_a, focused: Local, }
  let (_, picking_b) = update(
    dispatch,
    SshEvent(PickProjectRequested(host_b)),
    on_local,
  )
  assert_true(
    picking_b.ssh_connection_request() == Some({ id: 2, host: host_b, }),
  )
  // Host A finishes connecting first: its old pending open was superseded, so project_a is NOT opened.
  let (_, ready_a) = update(dispatch, SshEvent(BridgeReady(host_a)), picking_b)
  assert_eq(ready_a.device_state(channel_a).unwrap().active_store, None)
  assert_eq(ready_a.focused, Local)
  // Host B finishes connecting while Local is focused: Root opens B's project
  // picker without disrupting Local focus until a project is actually adopted.
  let (_, ready_b) = update(dispatch, SshEvent(BridgeReady(host_b)), ready_a)
  assert_eq(ready_b.focused, Local)
  assert_true(ready_b.project_picker is Some(req) && req.channel == channel_b)
  assert_true(ready_b.navigation.pending_ssh_open is None)
}

///|
test "opening/closing local picker or PickProjectCancelled clears pending SSH PickProject and remote pick closes Settings" {
  let dispatch = test_dispatch()
  let host_b = "host-b-picker"
  let channel_b : @interop.ChannelId = Remote(host_b)
  let base = { ..test_model(), is_desktop: true, focused: Local, }.register_ssh({
      id: host_b,
      command: "ssh b",
      display_name: None,
      projects: None,
    },
  )
  // Opening Settings over an existing local picker, then succeeding on remote PickProject,
  // closes Settings and replaces the picker with the remote channel.
  let (_, local_picker) = update(dispatch, PickProject(Local), base)
  let (_, with_settings) = update(dispatch, OpenSetup, local_picker)
  assert_true(with_settings.settings_open)
  let (_, picking_b) = update(
    dispatch,
    SshEvent(PickProjectRequested(host_b)),
    with_settings,
  )
  let (_, ready_b) = update(dispatch, SshEvent(BridgeReady(host_b)), picking_b)
  assert_false(ready_b.settings_open)
  assert_eq(ready_b.focused, Local)
  assert_true(ready_b.project_picker is Some(req) && req.channel == channel_b)
  // PickProjectCancelled clears pending PickProject so a subsequent reconnect does not open Picker.
  let (_, cancelled_b) = update(
    dispatch,
    SshEvent(PickProjectCancelled),
    picking_b,
  )
  assert_true(cancelled_b.navigation.pending_ssh_open is None)
  // User explicitly opening and closing local picker also clears pending PickProject.
  let (_, reopened_local) = update(dispatch, PickProject(Local), picking_b)
  assert_true(reopened_local.navigation.pending_ssh_open is None)
  let (_, closed_local) = update(
    dispatch,
    ProjectPickerEvent(
      @project_picker.Event::Closed(
        seq=reopened_local.project_picker.unwrap().seq,
      ),
    ),
    reopened_local,
  )
  assert_true(closed_local.project_picker is None)
  let (_, late_ready) = update(
    dispatch,
    SshEvent(BridgeReady(host_b)),
    closed_local,
  )
  assert_eq(late_ready.focused, Local)
  assert_true(late_ready.project_picker is None)
}

///|
test "retrying after protocol mismatch during Add Host resumes PickProject on readiness" {
  let dispatch = test_dispatch()
  let id = "proto-retry-pick"
  let channel : @interop.ChannelId = Remote(id)
  let base = { ..test_model(), is_desktop: true, focused: Local, }.register_ssh({
      id,
      command: "ssh proto",
      display_name: None,
      projects: None,
    },
  )
  let (_, picking) = update(dispatch, SshEvent(PickProjectRequested(id)), base)
  assert_true(picking.ssh_connection_request() == Some({ id: 1, host: id, }))
  // Protocol mismatch emits BridgeUnavailable(cancelled=false) + HostMismatched,
  // deactivating auto-connect while keeping PickProject pending for manual retry.
  let (_, unavail) = update(
    dispatch,
    SshEvent(
      BridgeUnavailable(host=id, message="protocol mismatch", cancelled=false),
    ),
    picking,
  )
  let (_, mismatched) = update(dispatch, SshEvent(HostMismatched(id)), unavail)
  assert_true(mismatched.ssh_connection_request() is None)
  assert_true(
    mismatched.navigation.pending_ssh_open
    is Some({ host, target: PickProject, .. }) &&
    host == id,
  )
  // After upgrading remote and retrying, BridgeReady opens ProjectPicker
  // without disrupting Local focus until a directory is confirmed.
  let (_, ready) = update(dispatch, SshEvent(BridgeReady(id)), mismatched)
  assert_eq(ready.focused, Local)
  assert_true(ready.project_picker is Some(req) && req.channel == channel)
  assert_true(ready.navigation.pending_ssh_open is None)
}

///|
test "confirming a remote picker with no matching remote session keeps the add pending" {
  let dispatch = test_dispatch()
  let id = "ssh-pick-empty"
  let channel : @interop.ChannelId = Remote(id)
  let base = {
    ..test_model(),
    is_desktop: true,
    navigation: {
      ..AppNavigation::empty(),
      location: Some({ device: Some("local"), target: Session("desktop-test"), }),
      phase: Active,
    },
  }.register_ssh({
    id,
    command: "ssh empty",
    display_name: None,
    projects: None,
  })
  let base = base.replace_device({
    ..base.device_state(channel).unwrap(),
    bridge: Connected,
    online: true,
    project_catalog: Some(Ok(())),
  })
  let (_, opened) = update(dispatch, SshEvent(PickProjectRequested(id)), base)
  let (_, confirmed) = update(
    dispatch,
    ProjectPickerEvent(
      @project_picker.Event::Picked(
        seq=picker_seq(opened),
        channel~,
        path="/work/new",
      ),
    ),
    opened,
  )
  assert_true(confirmed.project_picker is None)
  assert_true(
    confirmed.pending_project_adoption
    is Some(Registering(host, requested="/work/new")) &&
    host == channel,
  )
}

///|
test "opening SSH project picker from an active local session preserves the session on cancel and switches focus on confirm" {
  let dispatch = test_dispatch()
  let id = "ssh-pick-adopt"
  let channel : @interop.ChannelId = Remote(id)
  let local_project = @interop.ChannelId::Local.test_resource("/local/proj")
  let existing_remote = channel.test_resource("/work/existing")
  let session = "previous"
  let local_conv = empty_conversation(Local, session, local_project)
  let base = {
      ..test_model(),
      is_desktop: true,
      focused: Local,
      active_session: session,
      selected_conversation: Some(
        HostSelection({
          channel: Local,
          session,
          workspace: local_project,
          record: LiveRecord,
        }),
      ),
      conversations: [local_conv],
      navigation: {
        ..test_model().navigation,
        location: Some({ device: Some("local"), target: Session(session), }),
        phase: Active,
      },
    }
    .with_dev(dev => {
      ..dev.with_workspaces([local_project]),
      active_store: Some(local_project),
    })
    .register_ssh({
      id,
      command: "ssh adopt",
      display_name: None,
      projects: None,
    })
  let base = base.replace_device({
    ..base.device_state(channel).unwrap(),
    bridge: Connected,
    online: true,
    workspaces: [Workspace(existing_remote)],
    sessions: [
      {
        id: session,
        title: Some("Remote twin"),
        workspace: existing_remote,
        workspace_name: "existing",
        updated_at_ms: None,
        model_settings: None,
        pull_requests: [],
      },
    ],
    project_catalog: Some(Ok(())),
  })
  // Opening the picker on the online SSH host leaves the active local session
  // and navigation untouched, while treating the picker's host as foreground
  // for SSH reconnect authentication.
  let (_, opened) = update(dispatch, SshEvent(PickProjectRequested(id)), base)
  assert_eq(opened.focused, Local)
  assert_eq(opened.ssh_foreground_channel(), channel)
  assert_eq(opened.active_session, session)
  assert_true(opened.navigation.phase is Active)
  assert_true(
    opened.navigation.location is Some({ target: Session(id), .. }) &&
    id == session,
  )
  guard opened.project_picker is Some(req) else {
    fail("expected SSH project picker to open")
  }
  assert_eq(req.channel, channel)
  // Cancelling returns seamlessly to the existing local session.
  let (_, cancelled) = update(
    dispatch,
    ProjectPickerEvent(@project_picker.Event::Closed(seq=req.seq)),
    opened,
  )
  assert_true(cancelled.project_picker is None)
  assert_eq(cancelled.focused, Local)
  assert_eq(cancelled.ssh_foreground_channel(), Local)
  assert_eq(cancelled.active_session, session)
  assert_true(cancelled.navigation.phase is Active)
  assert_true(
    cancelled.navigation.location is Some({ target: Session(id), .. }) &&
    id == session,
  )
  // Confirming registers the picked directory and switches focus to the SSH
  // host once the workspace commit and catalog update land.
  let picked = channel.test_resource("/work/new")
  let (_, confirmed) = update(
    dispatch,
    ProjectPickerEvent(
      @project_picker.Event::Picked(seq=req.seq, channel~, path=picked.path),
    ),
    opened,
  )
  assert_true(confirmed.project_picker is None)
  assert_true(confirmed.pending_project_adoption is Some(_))
  let (_, committed) = update(
    dispatch,
    FromDevice(
      channel,
      ProjectAddCommitted(requested=picked.path, Workspace(picked)),
    ),
    confirmed,
  )
  let (_, focused) = update(
    dispatch,
    FromDevice(
      channel,
      ProjectsChanged(
        [Workspace(existing_remote), Workspace(picked)],
        chat_root=None,
      ),
    ),
    committed,
  )
  assert_eq(focused.focused, channel)
  assert_eq(focused.device_state(channel).unwrap().active_store, Some(picked))
  // The same adoption also preserves the picked workspace when the prior
  // local session route is Waiting (e.g. a pending reload/retry) at the moment
  // the catalog update triggers `NewChatIn`.
  let waiting_committed = {
    ..committed,
    navigation: { ..committed.navigation, phase: Waiting, },
  }
  assert_true(waiting_committed.navigation.phase is Waiting)
  let (_, waiting_focused) = update(
    dispatch,
    FromDevice(
      channel,
      ProjectsChanged(
        [Workspace(existing_remote), Workspace(picked)],
        chat_root=None,
      ),
    ),
    waiting_committed,
  )
  let (_, rotated) = update(
    dispatch,
    Navigation(
      SessionReady(
        { channel, session: "fresh-new", },
        revision=waiting_focused.navigation.revision,
      ),
    ),
    waiting_focused,
  )
  assert_eq(rotated.focused, channel)
  assert_eq(rotated.active_session, "fresh-new")
  assert_eq(rotated.device_state(channel).unwrap().active_store, Some(picked))
  assert_eq(rotated.active_conversation().map(c => c.store()), Some(picked))
}

///|
test "switching from a draft to a projectless host still reconciles navigation to ChatNew" {
  let dispatch = test_dispatch()
  let host_a = "d_a"
  let host_b = "d_b"
  let channel_a : @interop.ChannelId = Remote(host_a)
  let channel_b : @interop.ChannelId = Remote(host_b)
  let project_a = channel_a.test_resource("/work/a")
  let draft_id = "draft-a"
  let draft = {
    ..empty_conversation(channel_a, draft_id, project_a),
    task: "unsent text",
    composer_draft_present: true,
  }
  let base = {
    ..test_model(),
    is_desktop: false,
    console: { ..test_model().console, page_device: Some(host_a), },
    focused: channel_a,
    active_session: draft_id,
    selected_conversation: Some(
      HostSelection({
        channel: channel_a,
        session: draft_id,
        workspace: project_a,
        record: LiveRecord,
      }),
    ),
    devices: [
      Device::active({
        ..empty_device_state(channel_a),
        bridge: Connected,
        online: true,
        workspaces: [Workspace(project_a)],
        project_catalog: Some(Ok(())),
        active_store: Some(project_a),
      }),
      Device::active({
        ..empty_device_state(channel_b),
        bridge: Connected,
        online: true,
        workspaces: [],
        project_catalog: Some(Ok(())),
      }),
    ],
    conversations: [draft],
    navigation: {
      ..test_model().navigation,
      location: Some({ device: Some(host_a), target: ChatDraft(draft_id), }),
      phase: Active,
    },
  }
  let (_, switched) = update(
    dispatch,
    SessionTray(ChooseSshEnvironment(host_b)),
    base,
  )
  assert_eq(switched.focused, channel_b)
  assert_eq(switched.console.page_device, Some(host_b))
  assert_true(
    switched.navigation.location
    is Some({ device: Some(dev), target: ChatNew, }) &&
    dev == host_b,
  )
  assert_false(switched.navigation.new_chat_requested)
  // Switching to a host whose active_store is marked missing (so
  // target_store() is None and no rotation is scheduled) must also recover
  // navigation instead of staying on the prior host's draft.
  let missing_local = @interop.ChannelId::Local.test_resource("/local/gone")
  let healthy_local = @interop.ChannelId::Local.test_resource("/local/ok")
  let local_dev = {
    ..empty_device_state(Local).with_catalog(
      [Workspace(missing_local), Workspace(healthy_local)],
      missing=[missing_local],
    ),
    bridge: Connected,
    online: true,
    project_catalog: Some(Ok(())),
    active_store: Some(missing_local),
  }
  let with_missing_local = {
    ..base,
    is_desktop: true,
    console: { ..base.console, page_device: Some("local"), },
    devices: [Device::active(local_dev), ..base.devices],
    navigation: {
      ..base.navigation,
      location: Some({ device: Some("local"), target: ChatDraft(draft_id), }),
      phase: Active,
    },
  }
  let (_, to_local) = update(
    dispatch,
    SessionTray(ChooseLocalEnvironment),
    with_missing_local,
  )
  assert_eq(to_local.focused, Local)
  assert_true(to_local.navigation.location is Some({ target: ChatNew, .. }))
  assert_true(to_local.navigation.phase is PreparingNew)
  assert_eq(
    to_local.device_state(Local).unwrap().active_store,
    Some(healthy_local),
  )
}
