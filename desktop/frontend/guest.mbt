///|
const GuestKey = "seekmoon.guest.v1"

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
async fn claim_guest() -> @protocol.AccountSession? {
  // Another tab might have claimed since this page opened.
  if load_browser_account(key=GuestKey) is Ok(Some(session)) {
    return Some(session)
  }
  let installation = match @base_browser.local_storage_get(InstallationKey) {
    Ok(Some(id)) => id
    Ok(None) => {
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
  guard (response.get_with_string("status") : Int32) == 201 else { return None }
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
) -> (@cmd.Cmd, Model) {
  guard model.is_guest &&
    !model.account_controls.connecting &&
    model.cloud_draft_identity() == Some(owner) &&
    model.cloud.can_send(owner.session()) &&
    !draft.is_blank() &&
    draft.images.is_empty() else {
    return (@cmd.none, model)
  }
  let epoch = model.account_epoch + 1
  let command = @cmd.perform(
    session => {
      // Storage events can arrive after a click or an in-flight claim.
      if another_tab_signed_in() {
        @cmd.none
      } else {
        dispatch(GuestLoaded(epoch, session, Some(draft)))
      }
    },
    () => {
      if load_browser_account() is Ok(Some(_)) {
        return None
      }
      claim_guest() catch {
        _ => None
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
  draft : @composer.Draft?,
) -> (@cmd.Cmd, Model) {
  guard epoch == model.account_epoch &&
    model.supports_guest() &&
    model.signed_in_account() is None else {
    return (@cmd.none, model)
  }
  if draft is Some(_) && !model.account_controls.connecting {
    return (@cmd.none, model)
  }
  let submit = draft is Some(_) &&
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
    draft is Some(prompt) &&
    next.cloud_draft_identity() is Some(owner) else {
    return (login, next)
  }
  let next = next.with_composer_draft_moved(model.cloud_draft_identity(), owner)
  let (send, next) = update_cloud(dispatch, @cloud.Submit(owner, prompt), next)
  (@cmd.batch([login, send]), next)
}

///|
/// Leave the old conversation behind when another tab signs in. Never
/// submit its pending prompt under the new identity.
fn another_tab_signed_in() -> Bool {
  guard load_browser_account() is Ok(Some(_)) else { return false }
  @dom.window().load_url("/cloud")
  true
}

///|
priv suberror AccountStorage {
  AccountStorage
}

///|
fn Model::account_storage_subscription(self : Model) -> @sub.Sub {
  guard self.is_guest else { return @sub.batch([]) }
  @sub.custom_sub("account-storage", Global, AccountStorage, (_, _) => {
    let window = @dom.window().as_event_target()
    let listener : @dom.Listener = event => {
      let key : @js.Nullable[String] = @js.Value::cast_from(event).get_with_string(
        "key",
      )
      if key.to_option() == Some(BrowserAccountKey) {
        ignore(another_tab_signed_in())
      }
    }
    window.add_event_listener("storage", listener)
    Some({
      unload: _ => window.remove_event_listener("storage", listener),
      update_tagger: _ => (),
    })
  })
}
