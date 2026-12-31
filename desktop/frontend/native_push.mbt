///|
priv suberror PushOwner {
  PushOwner((String, String)?)
}

///|
fn Model::push_owner(self : Model) -> (String, String)? {
  guard self.console.auth is AuthSignedIn(..) &&
    self.relay_account() is Some(account) else {
    return None
  }
  Some((account.user.user_id, self.account_epoch.to_string()))
}

///|
/// Advertise the account only after the endpoint can accept a cold-start tap.
fn native_push_subscription(model : Model, emit : @cmd.Emit[Msg]) -> @sub.Sub {
  @crash_page.until_crash("native-push", PushOwner(model.push_owner()), (
    payload,
    scheduler,
  ) => {
    guard payload is PushOwner(initial) else { return None }
    let mut owner = initial
    fn publish() {
      @mobile_shell.state(
        NativePush,
        owner.map_or(Json::null(), pair => {
          "account": pair.0,
          "scope": pair.1,
        }),
      )
    }
    let close = @mobile_shell.native_push.bind((command, finish) => {
      let action : Msg = match command.action {
        Device(device) => NativePush(Device(device))
        Open(path) => {
          guard @routes.parse(path)
            is Ok({ target: Session(_) | CloudSession(..) | Cloud, .. }) else {
            return false
          }
          NotificationLinkOpened(path)
        }
      }
      scheduler.add(
        emit(
          MobileAction(
            current => {
              current.push_owner() == Some((command.account, command.scope))
            },
            action,
            finish,
          ),
        ),
      )
      true
    })
    publish()
    Some({
      unload: _ => {
        close()
        @mobile_shell.state(NativePush, Json::null())
      },
      update_tagger: next => {
        if next is PushOwner(updated) && updated != owner {
          owner = updated
          publish()
        }
      },
    })
  })
}

///|
priv enum NativePushMsg {
  Device(@mobile_shell.PushDevice)
  Enable
  Settings
  Request(PushOperation)
  Reply(Int32, Result[Int32, Unit])
}

///|
#derive(Eq)
priv enum PushOperation {
  Register
  Remove
  Test
}

///|
#derive(Eq)
priv enum PushPhase {
  Idle
  Sending(
    op~ : PushOperation,
    device~ : @mobile_shell.PushDevice,
    locale~ : @i18n.Locale,
    registered~ : Bool,
  )
  Registered
}

///|
#derive(Eq)
priv struct NativePushState {
  device : @mobile_shell.PushDevice
  phase : PushPhase
  request : Int32
}

///|
fn NativePushState::initial(request~ : Int32 = 0) -> NativePushState {
  { device: Off, phase: Idle, request, }
}

///|
fn Model::with_push(self : Model, push : NativePushState) -> Model {
  { ..self, account_controls: { ..self.account_controls, native_push: push, }, }
}

///|
fn Model::push_event(self : Model, event : String) -> @cmd.Cmd {
  guard self.push_owner() is Some((account, scope)) else { return @cmd.none }
  @cmd.custom_cmd(_ => {
    @mobile_shell.event(NativePush, {
      "event": event,
      "account": account,
      "scope": scope,
    })
    |> ignore
  })
}

///|
/// Only a submission accepted from this client counts. Restoring a running
/// task or watching a prompt from another computer must not prompt for access.
fn submitted_task(msg : Msg, previous : Model, next : Model) -> Bool {
  match msg {
    CloudAction(@cloud.SendAccepted(epoch, id, request)) =>
      next.cloud.epoch == epoch &&
      next.cloud.conversations.get(id) is Some(chat) &&
      chat.send_request == request
    FromDevice(channel, Started(session~, run_id~, submission_id=Some(id), ..)) =>
      previous.find_conversation(channel, session)
      is Some({ run: Starting(submission_id=pending), .. }) &&
      pending == id &&
      next.find_conversation(channel, session)
      is Some({ run: Open(run_id=active, ..), .. }) &&
      active == run_id
    _ => false
  }
}

///|
fn sync_native_push(
  dispatch : @cmd.Emit[Msg],
  msg : Msg,
  previous : Model,
  model : Model,
) -> (@cmd.Cmd, Model) {
  let push = model.account_controls.native_push
  if model.account_epoch != previous.account_epoch ||
    model.account.map(a => a.token) != previous.account.map(a => a.token) {
    let reset = model.with_push(
      NativePushState::initial(request=push.request + 1),
    )
    // A refreshed bearer can leave the shell's account snapshot unchanged.
    if model.push_owner() is Some(owner) && previous.push_owner() == Some(owner) {
      return update_native_push(dispatch, reset, Device(push.device))
    }
    return (@cmd.none, reset)
  }
  if previous.locale != model.locale && push.phase is Registered {
    return update_native_push(dispatch, model, Request(Register))
  }
  if push.device is Off && submitted_task(msg, previous, model) {
    return (model.push_event("offer"), model)
  }
  (@cmd.none, model)
}

///|
fn update_native_push(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  msg : NativePushMsg,
) -> (@cmd.Cmd, Model) {
  guard model.relay_account() is Some(account) else {
    return (@cmd.none, model)
  }
  let push = model.account_controls.native_push
  // A quick retry can finish before the previous error would expire.
  let model = if msg is Device(Registering) || msg is Request(_) {
    {
      ..model,
      notifications: model.notifications.filter(t => !(t.message is Push(_))),
    }
  } else {
    model
  }
  match msg {
    Enable => (model.push_event("enable"), model)
    Settings => (model.push_event("settings"), model)
    Device(device) => {
      if push.phase is Sending(..) {
        return (@cmd.none, model.with_push({ ..push, device, }))
      }
      if device == push.device && push.phase is Registered {
        return (@cmd.none, model)
      }
      let next = model.with_push({ ..push, device, phase: Idle, })
      match device {
        Ready(..) => update_native_push(dispatch, next, Request(Register))
        Failed =>
          next.notify(
            dispatch,
            Push(@settings.text(model.locale, PushRegistrationFailed)),
          )
        _ => (@cmd.none, next)
      }
    }
    Request(op) => {
      guard push.device is Ready(environment~, token~) &&
        !(push.phase is Sending(..)) else {
        return (@cmd.none, model)
      }
      let request = push.request + 1
      let phase = PushPhase::Sending(
        op~,
        device=push.device,
        locale=model.locale,
        registered=push.phase is Registered,
      )
      let command = @cmd.attempt(
        (result : Result[Int32, Error]) => {
          dispatch(NativePush(Reply(request, result.map_err(_ => ()))))
        },
        () => apns_request(op, account.token, environment, token, model.locale),
      )
      (command, model.with_push({ ..push, request, phase, }))
    }
    Reply(request, result) => {
      guard request == push.request &&
        push.phase
        is Sending(op~, device=sent, locale~, registered=was_registered) else {
        return (@cmd.none, model)
      }
      if result is Ok(401) {
        return expire_account(dispatch, model)
      }
      if op is Remove && result is Ok(204) {
        return (
          model.push_event("disabled"),
          model.with_push(NativePushState::initial(request~)),
        )
      }
      if sent != push.device {
        return update_native_push(
          dispatch,
          model.with_push({ ..push, phase: Idle, }),
          Device(push.device),
        )
      }
      let registered = model.with_push({ ..push, phase: Registered, })
      let (cmd, next) = match (op, result) {
        (Register, Ok(204)) => (model.push_event("enabled"), registered)
        (Test, Ok(202)) =>
          registered.notify(
            dispatch,
            Push(@settings.text(model.locale, PushAccepted)),
          )
        _ => {
          // A failed locale update does not revoke the existing binding.
          let next = if !was_registered ||
            (op is Test && result is Ok(404 | 410)) {
            model.with_push({ ..push, phase: Idle, })
          } else {
            registered
          }
          let message : @settings.Message = match (op, result) {
            (Register, Ok(404)) => PushUnavailable
            (Register, Ok(409)) => PushLimit
            (_, Ok(429)) => PushRateLimited
            _ => PushFailure
          }
          let (notify, next) = next.notify(
            dispatch,
            Push(@settings.text(model.locale, message)),
          )
          if op is Register && !was_registered {
            (@cmd.batch([model.push_event("registrationFailed"), notify]), next)
          } else {
            (notify, next)
          }
        }
      }
      // Settle the current binding before sending a newer locale for it.
      if locale != model.locale &&
        next.account_controls.native_push.phase is Registered {
        let (sync, next) = update_native_push(dispatch, next, Request(Register))
        (@cmd.batch([cmd, sync]), next)
      } else {
        (cmd, next)
      }
    }
  }
}

///|
async fn apns_request(
  op : PushOperation,
  bearer : String,
  environment : String,
  token : String,
  locale : @i18n.Locale,
) -> Int32 {
  let (method_, path) : (@http.RequestMethod, String) = match op {
    Register => (Put, "/v2/push/apns/device")
    Remove => (Delete, "/v2/push/apns/device")
    Test => (Post, "/v2/push/apns/test")
  }
  let url = match @browser_chrome.resolve_browser_url(path) {
    Ok((url, _)) => url
    Err(message) => fail(message)
  }
  let body : Map[String, Json] = {
    "environment": environment,
    "device_token": token,
  }
  if op is Register {
    body["locale"] = Json(locale.tag())
  }
  let headers : Map[@http.CaseInsensitiveString, String] = {
    "Authorization": "Bearer " + bearer,
    "Content-Type": "application/json",
  }
  let (response, _) = @async.with_timeout(15000, () => {
    @http.request(url, method_, headers, Json::object(body).stringify())
  })
  response.code
}
