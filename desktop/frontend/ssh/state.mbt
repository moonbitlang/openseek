///|
#derive(Eq)
priv struct Env {
  desktop : Bool
  locale : @i18n.Locale
  focused : @interop.ChannelId
  online_hosts : Map[String, Bool]
}

///|
fn Env::is_online(self : Env, id : String) -> Bool {
  self.online_hosts.get(id).unwrap_or(false)
}

///|
fn update_model(
  model : Model,
  env : Env,
  msg : Msg,
  emit : @cmd.Emit[Msg],
  on_event : (Event) -> @cmd.Cmd,
) -> (Model, @cmd.Cmd) {
  guard env.desktop else { return (model, @cmd.none) }
  match msg {
    Load => (model, load_profiles(result => emit(Loaded(result))))
    Loaded(Err(message)) => ({ ..model, load_error: Some(message), }, @cmd.none)
    Loaded(Ok(profiles)) => {
      let mut next = { ..model, load_error: None, }
      let cmds : Array[@cmd.Cmd] = []
      for profile in profiles.hosts {
        if !next.removed_hosts.contains(profile.id) {
          @interop.register_ssh_profile(profile)
          next = next.register_profile(profile)
          cmds.push(on_event(ProfileRegistered(profile)))
        }
      }
      (next, @cmd.batch(cmds))
    }
    OpenAdd =>
      (
        { ..model.with_modal_reset(Some(Add)), return_details: None, },
        @cmd.none,
      )
    OpenDetails(id) => {
      let was_open = model.modal_open()
      let next = model.with_modal_reset(Some(Details(id)))
      let focus_cmd = if was_open {
        if next.authentication.contains(id) {
          reset_auth_input()
        } else {
          focus_element(DialogId)
        }
      } else {
        @cmd.none
      }
      (next, focus_cmd)
    }
    Close => {
      guard model.modal_open() && !model.busy else { return (model, @cmd.none) }
      if model.subview is ConfirmRemove(_) {
        return (
          { ..model, subview: Default, modal_error: None, },
          focus_element("ssh-remove"),
        )
      }
      // Auth input is DOM-only; never retain an unsubmitted secret across close.
      let clear_secret = clear_secret_cmd()
      let pending = model.visible_host()
      if pending is Some(id) &&
        model.connecting.contains(id) &&
        model.intents.get(id) == Some(DetailsConnect) {
        let (next, cmd) = update_model(
          model,
          env,
          Disconnect(id),
          emit,
          on_event,
        )
        return (next, @cmd.batch([clear_secret, cmd, focus_element(DialogId)]))
      }
      let was_picking = model.adding_host is Some(_) || model.modal_for_pick
      let next_modal = match model.return_details {
        Some(prev) => Some(ModalTarget::Details(prev))
        None => None
      }
      let next = { ..model.with_modal_reset(next_modal), return_details: None, }
      let cancel_pick = if was_picking {
        on_event(PickProjectCancelled)
      } else {
        @cmd.none
      }
      match pending {
        Some(id) if model.connecting.contains(id) => {
          let (disconnected, cmd) = update_model(
            next,
            env,
            Disconnect(id),
            emit,
            on_event,
          )
          (disconnected, @cmd.batch([clear_secret, cmd, cancel_pick]))
        }
        _ => (next, @cmd.batch([clear_secret, cancel_pick]))
      }
    }
    CommandChanged(value) =>
      ({ ..model, command: value, modal_error: None, }, @cmd.none)
    NameChanged(value) => ({ ..model, display_name: value, }, @cmd.none)
    StartRename => {
      guard !model.busy &&
        model.modal is Some(Details(id)) &&
        model.find_host(id) is Some(profile) else {
        return (model, @cmd.none)
      }
      (
        {
          ..model,
          subview: Renaming(id),
          command: profile.command,
          display_name: profile.display_label(),
          modal_error: None,
        },
        focus_element("ssh-display-name"),
      )
    }
    Save => {
      guard !model.busy else { return (model, @cmd.none) }
      let (editing_id, is_rename) = match (model.modal, model.subview) {
        (Some(Add), _) => (None, false)
        (Some(Details(_)), Renaming(id)) => (Some(id), true)
        _ => return (model, @cmd.none)
      }
      let profile = model.draft_profile(editing_id)
      ignore(@protocol.ssh_connection_arguments(profile.command)) catch {
        @protocol.SshCommandError(message) =>
          return ({ ..model, modal_error: Some(message), }, @cmd.none)
        error =>
          return ({ ..model, modal_error: Some(error.to_string()), }, @cmd.none)
      }
      let op_gen = model.op_gen + 1
      let cmd = save_profile_command(profile, result => {
        emit(SaveFinished(op_gen, is_rename, result))
      })
      ({ ..model, busy: true, op_gen, modal_error: None, }, cmd)
    }
    SaveFinished(gen, is_rename, result) => {
      guard model.busy && gen == model.op_gen else { return (model, @cmd.none) }
      match result {
        Err(message) =>
          ({ ..model, busy: false, modal_error: Some(message), }, @cmd.none)
        Ok(profile) => {
          guard !model.removed_hosts.contains(profile.id) else {
            return ({ ..model, busy: false, }, @cmd.none)
          }
          @interop.register_ssh_profile(profile)
          let registered = model.register_profile(profile)
          let notify = on_event(ProfileRegistered(profile))
          if is_rename {
            (
              {
                ..registered,
                busy: false,
                subview: Default,
                modal_error: None,
              },
              @cmd.batch([notify, focus_element(DialogId)]),
            )
          } else {
            let (connected, connect_cmd) = update_model(
              {
                ..registered,
                busy: false,
                modal_error: None,
                adding_host: Some(profile.id),
              },
              env,
              Connect(profile.id),
              emit,
              on_event,
            )
            (
              connected,
              @cmd.batch([
                notify,
                on_event(PickProjectRequested(profile.id)),
                connect_cmd,
              ]),
            )
          }
        }
      }
    }
    StartRemove(id) => {
      guard !model.busy && model.modal == Some(Details(id)) else {
        return (model, @cmd.none)
      }
      (
        { ..model, subview: ConfirmRemove(id), modal_error: None, },
        focus_element("ssh-remove-cancel"),
      )
    }
    CancelRemove => {
      guard !model.busy && model.subview is ConfirmRemove(_) else {
        return (model, @cmd.none)
      }
      (
        { ..model, subview: Default, modal_error: None, },
        focus_element("ssh-remove"),
      )
    }
    ConfirmRemove(id) => {
      guard !model.busy && model.subview == ConfirmRemove(id) else {
        return (model, @cmd.none)
      }
      let op_gen = model.op_gen + 1
      let cmd = remove_host_command(id, result => {
        emit(RemoveFinished(op_gen, id, result))
      })
      ({ ..model, busy: true, op_gen, modal_error: None, }, cmd)
    }
    RemoveFinished(gen, id, result) => {
      guard model.busy &&
        gen == model.op_gen &&
        model.subview == ConfirmRemove(id) else {
        return (model, @cmd.none)
      }
      match result {
        Err(message) =>
          ({ ..model, busy: false, modal_error: Some(message), }, @cmd.none)
        Ok(_) => {
          @interop.set_ssh_epoch(Remote(id), None)
          (model.forget(id), on_event(HostRemoved(id)))
        }
      }
    }
    ToggleReveal => {
      let key = model.active_auth_key()
      let revealed_for = if model.revealed_for == key { None } else { key }
      ({ ..model, revealed_for, }, @cmd.none)
    }
    SubmitAuth => {
      guard model.visible_host() is Some(id) &&
        model.authentication.get(id) is Some(auth) &&
        !auth.submitting &&
        model.attempts.get(id) is Some(attempt) else {
        return (model, @cmd.none)
      }
      let authentication = model.authentication.copy()
      authentication[id] = { ..auth, submitting: true, }
      let connecting = model.connecting.copy()
      connecting[id] = Authenticating
      (
        { ..model, authentication, connecting, revealed_for: None, },
        submit_auth_command(id, attempt, auth, (
          id,
          attempt,
          request_id,
          message,
        ) => emit(AuthFailed(id, attempt, request_id, message))),
      )
    }
    AuthFailed(id, attempt, request_id, message) => {
      guard model.attempts.get(id) == Some(attempt) &&
        model.authentication.get(id) is Some(auth) &&
        auth.request.request_id == request_id else {
        return (model, @cmd.none)
      }
      let (next, cmd) = disconnect_host(
        model,
        id,
        message~,
        cancelled=false,
        emit,
        on_event,
      )
      let host_errors = next.host_errors.copy()
      host_errors[id] = message
      ({ ..next, host_errors, }, cmd)
    }
    Failed(id, attempt, message) => {
      guard model.attempts.get(id) == Some(attempt) else {
        return (model, @cmd.none)
      }
      let authentication = model.authentication.copy()
      authentication.remove(id)
      let connecting = model.connecting.copy()
      connecting.remove(id)
      let host_errors = model.host_errors.copy()
      host_errors[id] = message
      let attempts = model.attempts.copy()
      attempts.remove(id)
      let intents = model.intents.copy()
      intents.remove(id)
      (
        { ..model, attempts, intents, connecting, host_errors, authentication, },
        on_event(ConnectFailed(id)),
      )
    }
    Connect(id) => {
      guard model.has_host(id) &&
        !model.connecting.contains(id) &&
        !env.is_online(id) else {
        return (model, @cmd.none)
      }
      let last_auth = model.last_auth.copy()
      last_auth.remove(id)
      let attempt = model.next_attempt + 1
      let attempts = model.attempts.copy()
      attempts[id] = attempt
      let intents = model.intents.copy()
      intents[id] = if model.adding_host == Some(id) ||
        (model.modal == Some(Details(id)) && model.modal_for_pick) {
        AddProject
      } else if model.details_host() == Some(id) {
        DetailsConnect
      } else if env.focused == Remote(id) {
        WorkspaceConnect
      } else {
        Background
      }
      let connecting = model.connecting.copy()
      connecting[id] = Connecting
      let host_errors = model.host_errors.copy()
      host_errors.remove(id)
      @interop.set_ssh_epoch(Remote(id), None)
      (
        {
          ..model,
          attempts,
          intents,
          last_auth,
          next_attempt: attempt,
          connecting,
          host_errors,
          modal_error: None,
        },
        connect_command(id, attempt~, (id, attempt, message) => {
          emit(Failed(id, attempt, message))
        }),
      )
    }
    Disconnect(id) =>
      disconnect_host(
        model,
        id,
        message="SSH disconnected",
        cancelled=true,
        emit,
        on_event,
      )
    SelectHost(id) => {
      if !env.is_online(id) {
        let staged = {
          ..model.with_modal_reset(Some(Details(id))),
          modal_for_pick: true,
          return_details: model.details_host(),
        }
        let (next, connect_cmd) = update_model(
          staged,
          env,
          Connect(id),
          emit,
          on_event,
        )
        return (
          next,
          @cmd.batch([on_event(PickProjectRequested(id)), connect_cmd]),
        )
      }
      let next = { ..model.with_modal_reset(None), return_details: None, }
      (next, on_event(PickProjectRequested(id)))
    }
    BridgeEvent(envelope) => {
      let { host_id: id, attempt, epoch, event, } = envelope
      guard model.attempts.get(id) == Some(attempt) else {
        return (model, @cmd.none)
      }
      let channel : @interop.ChannelId = Remote(id)
      if event is { "authentication": value, .. } &&
        model.connecting.contains(id) {
        let request : @protocol.SshAuthRequest = @json.from_json(value) catch {
          _ => return (model, @cmd.none)
        }
        if model.last_auth.get(id) is Some(last) && last >= request.request_id {
          return (model, @cmd.none)
        }
        let last_auth = model.last_auth.copy()
        last_auth[id] = request.request_id
        let authentication = model.authentication.copy()
        authentication[id] = { request, epoch, submitting: false, }
        let connecting = model.connecting.copy()
        connecting[id] = AuthenticationRequired
        let visible = model.visible_host() == Some(id)
        let open = !model.modal_open() &&
          model.intents.get(id) == Some(WorkspaceConnect)
        let next = if open {
          {
            ..model.with_modal_reset(Some(Details(id))),
            authentication,
            last_auth,
            connecting,
          }
        } else {
          {
            ..model,
            authentication,
            last_auth,
            connecting,
            revealed_for: if visible {
              None
            } else {
              model.revealed_for
            },
          }
        }
        return (next, if visible { reset_auth_input() } else { @cmd.none })
      }
      if event is { "authentication_submitted": Number(request_id, ..), .. } {
        guard model.authentication.get(id) is Some(auth) &&
          auth.request.request_id == request_id.to_int() else {
          return (model, @cmd.none)
        }
        let authentication = model.authentication.copy()
        authentication.remove(id)
        let connecting = model.connecting.copy()
        connecting[id] = Connecting
        return ({ ..model, authentication, connecting, }, @cmd.none)
      }
      if event is { "stage": String(stage), .. } &&
        model.connecting.contains(id) &&
        !model.authentication.contains(id) {
        let connecting = model.connecting.copy()
        connecting[id] = match stage {
          "downloading" => Downloading
          "installing" => Installing
          _ => Connecting
        }
        return ({ ..model, connecting, }, @cmd.none)
      }
      if event is { "method": "agent.connected", .. } {
        if !model.connecting.contains(id) &&
          @interop.current_ssh_epoch(channel) is None {
          return (model, @cmd.none)
        }
        if @interop.current_ssh_epoch(channel) is Some(current) &&
          current > epoch {
          return (model, @cmd.none)
        }
        let params = match event {
          { "params": params, .. } => params
          _ => Json::null()
        }
        let payload : @protocol.ConnectedPayload = @json.from_json(params) catch {
          _ => { protocol: None, }
        }
        let expected = @protocol.HostProtocolRevision
        if payload.protocol != Some(expected) {
          let host = model
            .find_host(id)
            .map(host => host.display_label())
            .unwrap_or(id)
          let message : Copy = match payload.protocol {
            Some(remote) if remote > expected =>
              ProtocolRequiresLocalUpdate(host, expected, remote)
            Some(remote) => ProtocolRequiresRemoteUpdate(host, expected, remote)
            None => ProtocolVersionMissing(host, expected)
          }
          let message = copy(env.locale, message)
          let (closed, close_cmd) = disconnect_host(
            model,
            id,
            message~,
            cancelled=false,
            emit,
            on_event,
          )
          let host_errors = closed.host_errors.copy()
          host_errors[id] = message
          return (
            { ..closed, host_errors, },
            @cmd.batch([close_cmd, on_event(HostMismatched(id))]),
          )
        }
        let was_intent = model.intents.get(id)
        @interop.set_ssh_epoch(channel, Some(epoch))
        let connecting = model.connecting.copy()
        connecting.remove(id)
        let authentication = model.authentication.copy()
        authentication.remove(id)
        let intents = model.intents.copy()
        intents.remove(id)
        let ready_base = { ..model, connecting, authentication, intents, }
        let closes_modal = match was_intent {
          Some(WorkspaceConnect) => model.modal == Some(Details(id))
          Some(AddProject) => model.visible_host() == Some(id)
          _ => false
        }
        let ready_model = if closes_modal {
          { ..ready_base.with_modal_reset(None), return_details: None, }
        } else {
          ready_base
        }
        return (ready_model, on_event(BridgeReady(id)))
      }
      if event is { "disconnected": String(message), .. } {
        if @interop.current_ssh_epoch(channel) is Some(current) &&
          current != epoch {
          return (model, @cmd.none)
        }
        let was_online = env.is_online(id)
        @interop.set_ssh_epoch(channel, None)
        let connecting = model.connecting.copy()
        connecting.remove(id)
        let host_errors = model.host_errors.copy()
        host_errors[id] = message
        let authentication = model.authentication.copy()
        authentication.remove(id)
        let attempts = model.attempts.copy()
        attempts.remove(id)
        let intents = model.intents.copy()
        intents.remove(id)
        let return_to_entry = !model.editor_open() &&
          model.modal == Some(Details(id)) &&
          model.connecting.contains(id) &&
          model.intents.get(id) == Some(AddProject)
        let next_base = {
          ..model,
          connecting,
          attempts,
          intents,
          authentication,
          host_errors,
          return_details: if return_to_entry {
            None
          } else {
            model.return_details
          },
        }
        let next = if return_to_entry {
          match model.return_details {
            Some(prev) => next_base.with_modal_reset(Some(Details(prev)))
            None => next_base.with_modal_reset(None)
          }
        } else if model.intents.get(id) == Some(WorkspaceConnect) &&
          model.modal == Some(Details(id)) {
          next_base.with_modal_reset(None)
        } else {
          next_base
        }
        let cmds : Array[@cmd.Cmd] = [
          on_event(BridgeUnavailable(host=id, message~, cancelled=false)),
        ]
        if return_to_entry {
          cmds.push(on_event(PickProjectCancelled))
        }
        if was_online {
          let online_hosts = env.online_hosts.copy()
          online_hosts[id] = false
          let (reconnecting, connect_cmd) = update_model(
            next,
            { ..env, online_hosts, },
            Connect(id),
            emit,
            on_event,
          )
          cmds.push(connect_cmd)
          return (reconnecting, @cmd.batch(cmds))
        }
        return (next, @cmd.batch(cmds))
      }
      guard @interop.current_ssh_epoch(channel) == Some(epoch) &&
        event is { "method": String(method_), "params": params, .. } &&
        @protocol.Notification::from_wire(method_, params) is Some(notification) else {
        return (model, @cmd.none)
      }
      (model, on_event(Notification(channel~, notification~)))
    }
  }
}

///|
fn disconnect_host(
  model : Model,
  id : String,
  message~ : String,
  cancelled~ : Bool,
  emit : @cmd.Emit[Msg],
  on_event : (Event) -> @cmd.Cmd,
) -> (Model, @cmd.Cmd) {
  guard model.attempts.get(id) is Some(attempt) else {
    return (model, @cmd.none)
  }
  let owns_modal = model.modal == Some(Details(id))
  let intents = model.intents.copy()
  intents.remove(id)
  let authentication = model.authentication.copy()
  authentication.remove(id)
  let attempts = model.attempts.copy()
  attempts.remove(id)
  let connecting = model.connecting.copy()
  connecting.remove(id)
  let host_errors = model.host_errors.copy()
  host_errors.remove(id)
  let next_base = {
    ..model,
    connecting,
    host_errors,
    modal_error: if owns_modal {
      None
    } else {
      model.modal_error
    },
    authentication,
    attempts,
    intents,
  }
  let next = if model.intents.get(id) == Some(WorkspaceConnect) && owns_modal {
    next_base.with_modal_reset(None)
  } else {
    next_base
  }
  @interop.set_ssh_epoch(Remote(id), None)
  (
    next,
    @cmd.batch([
      on_event(BridgeUnavailable(host=id, message~, cancelled~)),
      connect_command(id, disconnect=true, attempt~, (id, attempt, message) => {
        emit(Failed(id, attempt, message))
      }),
    ]),
  )
}

///|
/// Create the application-level SSH component in the current Rabbita scope and
/// return an opaque `Ssh` handle directly — no `Controller`, `Dispatch`, or
/// `children` nesting required.
///
/// - Subscribes directly to native Proton SSH events (`@bridge.ssh_events`).
/// - Mount `@ssh.overlay(ssh~, locale~, on_open_sub?)` unconditionally once at
///   the application root so the modal and the declarative `local_ready_gen` /
///   `connection_request` drivers stay active (see `README.md`).
pub fn create(
  desktop~ : Bool,
  locale~ : @rabbita.Val[@i18n.Locale],
  focused~ : @rabbita.Val[@interop.ChannelId],
  online_hosts~ : @rabbita.Val[Map[String, Bool]],
  local_ready_gen~ : @rabbita.Val[Int32],
  connection_request~ : @rabbita.Val[ConnectionRequest?],
  on_event~ : (Event) -> @cmd.Cmd,
) -> Ssh {
  let env = locale.map3(focused, online_hosts, (locale, focused, online_hosts) => Env::{
    desktop,
    locale,
    focused,
    online_hosts,
  })
  let (model, emit) = @rabbita.create_state_with_input(
    input=env,
    init=(_, _) => (Model::initial(), @cmd.none),
    update=(current, current_env, msg, emit) => {
      let (next, cmd) = update_model(current, current_env, msg, emit, on_event)
      let open_cmd = if current.modal_open() != next.modal_open() {
        on_event(ModalOpenChanged(next.modal_open()))
      } else {
        @cmd.none
      }
      (next, @cmd.batch([cmd, open_cmd]))
    },
    subscriptions=(_, _, emit) => {
      if desktop {
        @bridge.ssh_events(emit.map(value => BridgeEvent(value)))
      } else {
        @sub.none
      }
    },
  )
  let load_driver = if desktop {
    local_ready_gen.switch_by(by=gen => gen.to_string(), gen => {
      if gen > 0 {
        let (sig, _) = @rabbita.create_state_with_init(
          init=_ => ((), emit(Load)),
          update=(s, _ : Unit, _) => (s, @cmd.none),
        )
        sig
      } else {
        @rabbita.Val::constant(())
      }
    })
  } else {
    @rabbita.Val::constant(())
  }
  let connect_driver = if desktop {
    connection_request.switch_by(
      by=req => {
        match req {
          Some({ id, host, }) => "\{id}:\{host}"
          None => ""
        }
      },
      req => {
        match req {
          Some({ host, .. }) => {
            let (sig, _) = @rabbita.create_state_with_init(
              init=_ => ((), emit(Connect(host))),
              update=(s, _ : Unit, _) => (s, @cmd.none),
            )
            sig
          }
          None => @rabbita.Val::constant(())
        }
      },
    )
  } else {
    @rabbita.Val::constant(())
  }
  let effects = load_driver.map2(connect_driver, (_, _) => ())
  { model, online_hosts, emit, effects, }
}

///|
/// Narrow reactive per-host status list for menus such as the session tray.
/// Modal edits and unrelated fields are cut off by `Eq` on `Array[HostStatus]`.
pub fn Ssh::host_statuses(self : Ssh) -> @rabbita.Val[Array[HostStatus]] {
  self.model.map2(self.online_hosts, (m, online_hosts) => {
    m.hosts.map(host => {
      host,
      phase: m.connecting.get(host.id),
      online: online_hosts.get(host.id).unwrap_or(false),
    })
  })
}

///|
#derive(Eq)
priv struct NoticeProjection {
  online : Bool
  phase : ConnectionPhase?
  has_error : Bool
}

///|
/// Narrow reactive connection notice for the active channel (used by the
/// terminal panel when targeting an SSH workspace). Cuts off modal edits and
/// unrelated hosts before formatting localized text.
pub fn Ssh::connection_notice(
  self : Ssh,
  locale~ : @rabbita.Val[@i18n.Locale],
  channel~ : @rabbita.Val[@interop.ChannelId],
) -> @rabbita.Val[String?] {
  let projected : @rabbita.Val[NoticeProjection?] = self.model.map3(
    self.online_hosts,
    channel,
    (m, online_hosts, channel) => {
      match channel {
        Remote(id) if m.has_host(id) =>
          Some({
            online: online_hosts.get(id).unwrap_or(false),
            phase: m.connecting.get(id),
            has_error: m.host_errors.contains(id),
          })
        _ => None
      }
    },
  )
  projected.map2(locale, (notice, locale) => {
    notice.map(n => {
      format_connection_status(locale, n.online, n.phase, n.has_error)
    })
  })
}

///|
pub fn Ssh::open_add(self : Ssh) -> @cmd.Cmd {
  (self.emit)(OpenAdd)
}

///|
pub fn Ssh::open_details(self : Ssh, id : String) -> @cmd.Cmd {
  (self.emit)(OpenDetails(id))
}

///|
pub fn Ssh::select_host(self : Ssh, id : String) -> @cmd.Cmd {
  (self.emit)(SelectHost(id))
}
