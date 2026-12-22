///|
const InstallationKey = "seekmoon.guest.installation.v1"

///|
fn Model::supports_guest(self : Model) -> Bool {
  self.is_domestic_web() &&
  self.is_relay_console() &&
  !self.is_android_app &&
  !native_mobile_shell()
}

///|
/// A signed-in relay account, excluding temporary guest credentials.
fn Model::relay_account(self : Model) -> @protocol.AccountSession? {
  if self.is_guest {
    None
  } else {
    self.account
  }
}

///|
fn Model::can_create_cloud_conversation(self : Model) -> Bool {
  (self.is_guest || self.cloud_account() is Some(_)) &&
  !self.cloud.creating_session() &&
  !self.account_controls.connecting
}

///|
async fn claim_guest() -> @protocol.AccountSession? {
  let installation = match @base_browser.local_storage_get(InstallationKey) {
    Ok(Some(id)) if !id.trim().is_empty() => id
    Ok(Some(_)) | Ok(None) => {
      let id = @repo_uuid.mint()
      guard @base_browser.local_storage_set(InstallationKey, id) is Ok(_) else {
        return None
      }
      id
    }
    Err(_) => return None
  }
  // The claim endpoint requires a cookie-free request, even on this origin.
  let request : @js.Promise[@js.Value] = @js.globalThis.apply_with_string(
    "fetch",
    [
      @js.Value::cast_from("/v1/auth/guest"),
      @js.Value::from_json({
        "method": "POST",
        "credentials": "omit",
        "headers": { "X-Guest-Installation": installation },
      }),
    ],
  )
  let response = request.wait()
  let status : Int32 = response.get_with_string("status")
  guard status == 200 || status == 201 else { return None }
  let body : @js.Promise[@js.Value] = response.apply_with_string(
    "json",
    ([] : FixedArray[@js.Value]),
  )
  Some(@json.from_json(body.wait().to_json()))
}

///|
fn start_guest(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  action : @composer.Action,
) -> (@cmd.Cmd, Model) {
  let owner = action.identity().owner
  guard model.is_guest &&
    !model.account_controls.connecting &&
    model.cloud_draft_identity() == Some(owner) &&
    model.cloud.can_send(owner.session()) else {
    return (@cmd.none, model)
  }
  let epoch = model.account_epoch + 1
  let command = @cmd.perform(
    session => dispatch(GuestLoaded(epoch, session, Some(action))),
    () => claim_guest() catch { _ => None },
  )
  (
    command,
    {
      ..model,
      account_epoch: epoch,
      account_controls: {
        ..model.account_controls,
        connecting: true,
        guest_unavailable: false,
      },
    },
  )
}

///|
fn guest_loaded(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  epoch : Int32,
  session : @protocol.AccountSession?,
  action : @composer.Action?,
) -> (@cmd.Cmd, Model) {
  guard epoch == model.account_epoch &&
    model.supports_guest() &&
    model.account is None else {
    return (@cmd.none, model)
  }
  if action is Some(_) && !model.account_controls.connecting {
    return (@cmd.none, model)
  }
  let submit = session is Some(_) &&
    action is Some(pending) &&
    model.cloud_draft_identity() == Some(pending.identity().owner)
  let (login, next) = account_loaded(
    dispatch,
    { ..model, cloud_new_session_pending: submit, },
    epoch,
    Ok(session),
    guest=session is Some(_),
  )
  let next = if session is None {
    {
      ..next,
      account_controls: { ..next.account_controls, guest_unavailable: true, },
    }
  } else {
    next
  }
  guard submit &&
    action is Some(action) &&
    next.cloud_draft_identity() is Some(owner) else {
    return (login, next)
  }
  let next = next.with_composer_draft_moved(model.cloud_draft_identity(), owner)
  let (send, next) = submit_cloud_draft(dispatch, next, owner, action)
  (@cmd.batch([login, send]), next)
}
