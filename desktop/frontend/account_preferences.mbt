///|
#derive(Eq)
priv enum PrivacySetting {
  Improvement
  BackgroundAccess
}

///|
fn PrivacySetting::labels(
  self : PrivacySetting,
  preferences : AccountPreferences,
) -> (@settings.Message, @settings.Message)? {
  match self {
    Improvement => Some((HelpImproveSeekMoon, ContentImprovementDescription))
    BackgroundAccess if preferences.unavailable() => None
    BackgroundAccess =>
      Some((BackgroundAccessLabel, BackgroundAccessDescription))
  }
}

///|
fn AccountControls::setting(
  self : AccountControls,
  setting : PrivacySetting,
) -> AccountPreferences {
  match setting {
    Improvement => self.preferences
    BackgroundAccess => self.background_access
  }
}

///|
fn AccountControls::with_setting(
  self : AccountControls,
  setting : PrivacySetting,
  value : AccountPreferences,
) -> AccountControls {
  match setting {
    Improvement => { ..self, preferences: value, }
    BackgroundAccess => { ..self, background_access: value, }
  }
}

///|
#derive(Eq)
priv struct AccountPreferences {
  request : Int32
  value : Bool?
  pending : Bool
  error : @cloud_client.Failure?
}

///|
fn AccountPreferences::unavailable(self : AccountPreferences) -> Bool {
  self.error is Some(Http(404)) && self.value is None
}

///|
fn AccountPreferences::empty(request~ : Int32 = 0) -> AccountPreferences {
  { request, value: None, pending: false, error: None, }
}

///|
/// Read only the account setting; never infer consent from a missing field.
fn decode_account_preferences(
  json : Json,
) -> Bool raise @cloud_client.RequestError {
  match json {
    { "allow_content_improvement": True, .. } => true
    { "allow_content_improvement": False, .. } => false
    _ => raise @cloud_client.RequestError(Malformed)
  }
}

///|
fn request_account_preferences(
  setting : PrivacySetting,
  dispatch : @cmd.Emit[Msg],
  token : String,
  request : Int32,
  enabled : Bool?,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result : Result[Bool, @cloud_client.Failure] = try {
        let path = match setting {
          Improvement => "/v1/me/preferences"
          BackgroundAccess => "/v1/me/background-grant"
        }
        let body : Json? = enabled.map(value => {
          match setting {
            Improvement => { "allow_content_improvement": value }
            BackgroundAccess => { "enabled": value }
          }
        })
        let reply = @cloud_client.request(
          @cloud_client.cloud_origin,
          path,
          if enabled is Some(_) {
            Patch
          } else {
            Get
          },
          token~,
          body?,
        )
        match setting {
          Improvement => Ok(decode_account_preferences(reply))
          BackgroundAccess =>
            match reply {
              { "enabled": True, .. } => Ok(true)
              { "enabled": False, .. } => Ok(false)
              _ => Err(Malformed)
            }
        }
      } catch {
        @cloud_client.RequestError(error) => Err(error)
        _ => Err(Unreachable)
      }
      scheduler.add(
        dispatch(AccountPreferencesLoaded(setting, request, result)),
      )
    })
    |> ignore
  })
}

///|
/// Account changes invalidate every outstanding read/write, including A→B→A.
/// Opening Settings refreshes server-owned state; changing its category does not.
fn sync_account_preferences(
  dispatch : @cmd.Emit[Msg],
  previous : Model,
  model : Model,
) -> (@cmd.Cmd, Model) {
  let changed = previous.account_epoch != model.account_epoch ||
    previous.account.map(a => (a.user.user_id, a.token)) !=
    model.account.map(a => (a.user.user_id, a.token))
  let mut controls = model.account_controls
  let commands = []
  for setting in [Improvement, BackgroundAccess] {
    let previous_value = controls.setting(setting)
    let state = if changed {
      AccountPreferences::empty(request=previous_value.request + 1)
    } else {
      previous_value
    }
    if model.settings_dialog_open() &&
      !controls.connecting &&
      !controls.deletion.is_busy() &&
      !model.console.busy &&
      !state.pending &&
      (
        changed ||
        !previous.settings_dialog_open() ||
        (state.value is None && state.error is None)
      ) &&
      model.relay_account() is Some(account) {
      let request = state.request + 1
      commands.push(
        request_account_preferences(
          setting,
          dispatch,
          account.token,
          request,
          None,
        ),
      )
      controls = controls.with_setting(setting, {
        request,
        value: None,
        pending: true,
        error: None,
      })
    } else if changed {
      controls = controls.with_setting(setting, state)
    }
  }
  if !changed && commands.is_empty() {
    return (@cmd.none, model)
  }
  (@cmd.batch(commands), { ..model, account_controls: controls, })
}

///|
fn change_account_preferences(
  setting : PrivacySetting,
  dispatch : @cmd.Emit[Msg],
  model : Model,
  enabled : Bool,
) -> (@cmd.Cmd, Model) {
  let preferences = model.account_controls.setting(setting)
  guard model.relay_account() is Some(account) &&
    !model.account_controls.connecting &&
    !model.console.busy &&
    !preferences.pending &&
    preferences.value is Some(current) &&
    current != enabled else {
    return (@cmd.none, model)
  }
  let request = preferences.request + 1
  (
    request_account_preferences(
      setting,
      dispatch,
      account.token,
      request,
      Some(enabled),
    ),
    {
      ..model,
      account_controls: model.account_controls.with_setting(setting, {
        ..preferences,
        request,
        pending: true,
        error: None,
      }),
    },
  )
}

///|
fn account_preferences_loaded(
  setting : PrivacySetting,
  dispatch : @cmd.Emit[Msg],
  model : Model,
  request : Int32,
  result : Result[Bool, @cloud_client.Failure],
) -> (@cmd.Cmd, Model) {
  let preferences = model.account_controls.setting(setting)
  guard model.account is Some(_) &&
    preferences.pending &&
    preferences.request == request else {
    return (@cmd.none, model)
  }
  if result is Err(Unauthorized as error) {
    let (command, next) = expire_account(dispatch, model)
    return (
      command,
      {
        ..next,
        account_controls: {
          ..next.account_controls,
          error: Some(Cloud(error)),
        },
      },
    )
  }
  let preferences = match result {
    Ok(value) =>
      { ..preferences, value: Some(value), pending: false, error: None, }
    Err(error) => { ..preferences, pending: false, error: Some(error), }
  }
  (
    @cmd.none,
    {
      ..model,
      account_controls: model.account_controls.with_setting(
        setting, preferences,
      ),
    },
  )
}
