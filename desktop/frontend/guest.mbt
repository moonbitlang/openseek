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
/// Cloud uses the normal account session. Account settings and device sync
/// are only available after an explicit sign-in.
fn Model::signed_in_account(self : Model) -> @protocol.AccountSession? {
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
priv struct GuestPrompt {
  draft : @composer.Draft
  attachments : Array[@protocol.AttachmentSource]
}

///|
priv enum GuestClaim {
  SignedIn(@protocol.AccountSession)
  Guest(@protocol.AccountSession)
  Declined
}

///|
async fn claim_guest() -> @protocol.AccountSession? {
  // Another tab might have claimed since this page opened.
  if load_browser_account() is Ok(Some({ session, is_guest: true, })) {
    return Some(session)
  }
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
  owner : @interop.ConversationIdentity,
  draft : @composer.Draft,
  attachments : Array[@protocol.AttachmentSource],
) -> (@cmd.Cmd, Model) {
  guard model.is_guest &&
    !model.account_controls.connecting &&
    model.cloud_draft_identity() == Some(owner) &&
    model.cloud.can_send(owner.session()) &&
    (!draft.is_blank() || !attachments.is_empty()) else {
    return (@cmd.none, model)
  }
  let epoch = model.account_epoch + 1
  let prompt : GuestPrompt = { draft, attachments, }
  let command = @cmd.perform(
    claim => {
      match claim {
        SignedIn(account) => dispatch(GuestReplaced(epoch, account))
        Guest(session) =>
          dispatch(GuestLoaded(epoch, Some(session), Some(prompt)))
        Declined => dispatch(GuestLoaded(epoch, None, Some(prompt)))
      }
    },
    () => {
      if load_browser_account() is Ok(Some({ session, is_guest: false, })) {
        return SignedIn(session)
      }
      let session = claim_guest() catch { _ => None }
      // Another tab may have signed in while the claim request was in flight.
      if load_browser_account() is Ok(Some({ session, is_guest: false, })) {
        return SignedIn(session)
      }
      match session {
        Some(session) => Guest(session)
        None => Declined
      }
    },
  )
  (
    command,
    {
      ..model,
      account_epoch: epoch,
      account_controls: { ..model.account_controls, connecting: true, },
    },
  )
}

///|
fn guest_loaded(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  epoch : Int32,
  session : @protocol.AccountSession?,
  prompt : GuestPrompt?,
) -> (@cmd.Cmd, Model) {
  guard epoch == model.account_epoch &&
    model.supports_guest() &&
    model.signed_in_account() is None else {
    return (@cmd.none, model)
  }
  if prompt is Some(_) && !model.account_controls.connecting {
    return (@cmd.none, model)
  }
  let submit = prompt is Some(_) &&
    session is Some(_) &&
    model.cloud_draft_identity() is Some(_)
  let (login, next) = account_loaded(
    dispatch,
    { ..model, cloud_new_session_pending: submit, },
    epoch,
    Ok(session),
    guest=session is Some(_),
  )
  guard submit &&
    prompt is Some(prompt) &&
    next.cloud_draft_identity() is Some(owner) else {
    return (login, next)
  }
  let next = next.with_composer_draft_moved(model.cloud_draft_identity(), owner)
  let action : @cloud.Msg = if prompt.attachments.is_empty() {
    @cloud.Submit(owner, prompt.draft)
  } else {
    @cloud.SubmitAttachments(owner, prompt.draft, prompt.attachments)
  }
  let (send, next) = update_cloud(dispatch, action, next)
  (@cmd.batch([login, send]), next)
}
