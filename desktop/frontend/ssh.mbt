///|
fn pending_open_message(pending : SshPendingOpen) -> Msg {
  let channel : @interop.ChannelId = Remote(pending.host)
  match pending.target {
    Project(workspace) => NewChatIn(channel, workspace)
    Session(id, None) => OpenSession(channel, id)
    Session(id, Some(store)) => OpenSessionIn(channel, id, store)
    Archived(id, workspace) =>
      OpenArchivedSession(channel, session=id, workspace~)
    PickProject => PickProject(channel)
  }
}

///|
/// Opening a saved remote project or conversation owns connection startup.
/// Navigation retains the target and generation; SSH receives only a
/// declarative `ConnectionRequest?` and notifies readiness via `BridgeReady`.
fn ssh_open_target(msg : Msg, model : Model) -> (String, SshOpenTarget)? {
  guard model.is_desktop else { return None }
  let (channel, target) : (@interop.ChannelId, SshOpenTarget) = match msg {
    NewChatIn(channel, workspace) => (channel, Project(workspace))
    OpenSession(channel, id) => (channel, Session(id, None))
    OpenSessionIn(channel, id, store) => (channel, Session(id, Some(store)))
    OpenArchivedSession(channel, session~, workspace~) =>
      (channel, Archived(session, workspace))
    _ => return None
  }
  guard channel is Remote(id) &&
    @interop.is_native_ssh(channel) &&
    model.device_state(channel) is Some(_) &&
    !model.ssh_online(id) else {
    return None
  }
  Some((id, target))
}

///|
/// Record an offline SSH navigation intent in `AppNavigation`.
/// Reuses the active `request_id` when a connection demand for the same host
/// is already in flight so switching destination supersedes the target without
/// starting a duplicate connection attempt.
fn Model::request_ssh_open(
  self : Model,
  host : String,
  target : SshOpenTarget,
) -> Model {
  let nav = self.navigation
  let (request_id, next_ssh_request_id) = match nav.pending_ssh_open {
    Some(existing) if existing.host == host && existing.connect_active =>
      (existing.request_id, nav.next_ssh_request_id)
    _ => {
      let id = nav.next_ssh_request_id + 1
      (id, id)
    }
  }
  {
    ..self,
    navigation: {
      ..nav,
      next_ssh_request_id,
      pending_ssh_open: Some({
        request_id,
        host,
        target,
        generation: self.chat_navigation_generation,
        connect_active: true,
      }),
    },
  }
}

///|
fn Model::clear_pending_ssh_open(self : Model, host : String) -> Model {
  match self.navigation.pending_ssh_open {
    Some(pending) if pending.host == host =>
      { ..self, navigation: { ..self.navigation, pending_ssh_open: None, }, }
    _ => self
  }
}

///|
fn Model::clear_all_pending_ssh_open(self : Model) -> Model {
  match self.navigation.pending_ssh_open {
    Some(_) =>
      { ..self, navigation: { ..self.navigation, pending_ssh_open: None, }, }
    None => self
  }
}

///|
fn Model::clear_pending_ssh_pick(self : Model) -> Model {
  match self.navigation.pending_ssh_open {
    Some({ target: PickProject, .. }) =>
      { ..self, navigation: { ..self.navigation, pending_ssh_open: None, }, }
    _ => self
  }
}

///|
fn Model::deactivate_pending_ssh_connect(self : Model, host : String) -> Model {
  match self.navigation.pending_ssh_open {
    Some(pending) if pending.host == host && pending.connect_active =>
      {
        ..self,
        navigation: {
          ..self.navigation,
          pending_ssh_open: Some({ ..pending, connect_active: false, }),
        },
      }
    _ => self
  }
}

///|
/// Declarative SSH connection demand projected from `AppNavigation`.
fn Model::ssh_connection_request(self : Model) -> @ssh.ConnectionRequest? {
  match self.navigation.pending_ssh_open {
    Some({ request_id, host, connect_active: true, .. }) =>
      Some({ id: request_id, host, })
    _ => None
  }
}

///|
/// Monotonic generation of the Local desktop bridge while connected (`0` while
/// disconnected), driving declarative SSH profile loading in `@ssh.create`.
fn Model::local_ready_generation(self : Model) -> Int32 {
  guard self.is_desktop else { return 0 }
  match self.device_state(Local) {
    Some({ bridge: Connected, connection_generation, .. }) =>
      if connection_generation > 0 {
        connection_generation
      } else {
        1
      }
    _ => 0
  }
}

///|
fn save_ssh_projects(
  dispatch : @cmd.Emit[Msg],
  id : String,
  paths : Array[@common.Uri],
) -> @cmd.Cmd {
  @ssh.save_projects(id, paths, message => dispatch(HostActionFailed(message)))
}

///|
fn Model::with_ssh_online(
  self : Model,
  channel : @interop.ChannelId,
  online : Bool,
) -> Model {
  guard self.device_state(channel) is Some(dev) else { return self }
  self.replace_device({ ..dev, online, })
}

///|
fn Model::register_ssh(self : Model, profile : @protocol.SshProfile) -> Model {
  @interop.register_ssh_profile(profile)
  let channel : @interop.ChannelId = Remote(profile.id)
  let devices = if self.devices.any(device => device.channel == channel) {
    self.devices.map(device => {
      if device.channel == channel {
        {
          ..device,
          name: profile.display_label(),
          state: device.state.map(dev => {
            ..dev,
            online: dev.bridge is Connected,
          }),
        }
      } else {
        device
      }
    })
  } else {
    self.devices +
    [
      Device::active(
        {
          ..empty_device_state(channel, online=false),
          workspaces: profile.projects
          .map(@ssh.parse_projects)
          .unwrap_or([])
          .map(uri => Workspace(uri)),
        },
        name=profile.display_label(),
      ),
    ]
  }
  { ..self, devices, }
}

///|
/// Drop this computer's view of a removed host after the native owner has
/// committed removal and closed its connection. Remote data is never deleted.
fn forget_ssh(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  id : String,
) -> (@cmd.Cmd, Model) {
  let channel : @interop.ChannelId = Remote(id)
  @interop.set_ssh_epoch(channel, None)
  let next = {
    ..model.clear_pending_ssh_open(id),
    devices: model.devices.filter(dev => dev.channel != channel),
    conversations: model.conversations.filter(conv => conv.device != channel),
    project_picker: model.project_picker.filter(req => req.channel != channel),
    pending_project_adoption: model.pending_project_adoption.filter(pending => {
      pending.host() != Some(channel)
    }),
  }
  let (focus, next) = if model.focused == channel {
    focus_channel(dispatch, next, Local)
  } else {
    (@cmd.none, next)
  }
  (focus, next)
}

///|
fn update_ssh_event(
  dispatch : @cmd.Emit[Msg],
  event : @ssh.Event,
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard model.is_desktop else { return (@cmd.none, model) }
  match event {
    ModalOpenChanged(open) => (@cmd.none, { ..model, ssh_modal_open: open, })
    ProfileRegistered(profile) => (@cmd.none, model.register_ssh(profile))
    HostRemoved(id) => forget_ssh(dispatch, model, id)
    Notification(channel~, notification~) =>
      (bridge_notification(dispatch, channel, notification), model)
    BridgeReady(id) => {
      let channel : @interop.ChannelId = Remote(id)
      let (ready_cmd, model) = update_device_msg(
        dispatch,
        channel,
        BridgeReady,
        model,
      )
      let model = model.with_ssh_online(channel, true)
      match model.navigation.pending_ssh_open {
        Some(pending) if pending.host == id => {
          let model = model.clear_pending_ssh_open(id)
          let allowed = pending.generation == model.chat_navigation_generation &&
            (pending.target is PickProject || model.focused == channel)
          if allowed {
            let (open_cmd, opened) = update_msg(
              dispatch,
              pending_open_message(pending),
              model,
            )
            (@cmd.batch([ready_cmd, open_cmd]), opened)
          } else {
            (ready_cmd, model)
          }
        }
        _ => (ready_cmd, model)
      }
    }
    BridgeUnavailable(host=id, message~, cancelled~) => {
      let channel : @interop.ChannelId = Remote(id)
      let (cmd, model) = update_device_msg(
        dispatch,
        channel,
        BridgeUnavailable(message),
        model,
      )
      let model = model.with_ssh_online(channel, false)
      let model = if cancelled {
        model.clear_pending_ssh_open(id)
      } else {
        model.deactivate_pending_ssh_connect(id)
      }
      (cmd, model)
    }
    ConnectFailed(id) => (@cmd.none, model.deactivate_pending_ssh_connect(id))
    HostMismatched(id) => {
      let channel : @interop.ChannelId = Remote(id)
      let (cmd, model) = update_device_msg(
        dispatch,
        channel,
        HostMismatched,
        model,
      )
      (
        cmd,
        model.with_ssh_online(channel, false).deactivate_pending_ssh_connect(id),
      )
    }
    PickProjectRequested(id) => {
      let channel : @interop.ChannelId = Remote(id)
      if model.ssh_online(id) {
        update_msg(
          dispatch,
          PickProject(channel),
          model.clear_all_pending_ssh_open(),
        )
      } else {
        (@cmd.none, model.request_ssh_open(id, PickProject))
      }
    }
    PickProjectCancelled => (@cmd.none, model.clear_pending_ssh_pick())
  }
}

///|
/// The host channel currently in the user's foreground for SSH reconnect
/// authentication prompts: an open project picker takes precedence over the
/// underlying conversation focus without mutating `model.focused`.
fn Model::ssh_foreground_channel(self : Model) -> @interop.ChannelId {
  match self.project_picker {
    Some(req) => req.channel
    None => self.focused
  }
}

///|
fn Model::ssh_online(self : Model, id : String) -> Bool {
  self.device_state(Remote(id)) is Some({ bridge: Connected, .. })
}

///|
fn Model::ssh_online_hosts(self : Model) -> Map[String, Bool] {
  let map : Map[String, Bool] = Map([])
  for dev in self.devices {
    if dev.channel is Remote(id) && @interop.is_native_ssh(dev.channel) {
      map[id] = dev.state is Some({ bridge: Connected, .. })
    }
  }
  map
}
