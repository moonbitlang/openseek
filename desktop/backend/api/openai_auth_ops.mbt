// The openai_auth.* op bodies: host-owned ChatGPT Plus/Pro OAuth PKCE sign-in,
// manual callback paste fallback, sign-out, and live model catalog refresh.
// Access and refresh tokens remain inside the locked 0600 store on disk and
// never cross into RPC replies or broadcasts.

///|
const OpenAIOAuthModelsRefreshTtlMs : Int64 = 300_000L

///|
priv struct OpenAIOAuthController {
  mut group : @async.TaskGroup?
  mut active_session : @openai_oauth.LoginSession?
  mut active_authorize_url : String?
  mut loopback_listening : Bool
  mut active_done : @async.Queue[Result[Unit, String]]?
  mut last_error : String?
  mut models_error : String?
  mut models_refresh_in_flight : Bool
  mut models_last_refreshed_ms : Int64
}

///|
fn OpenAIOAuthController::new() -> OpenAIOAuthController {
  {
    group: None,
    active_session: None,
    active_authorize_url: None,
    loopback_listening: false,
    active_done: None,
    last_error: None,
    models_error: None,
    models_refresh_in_flight: false,
    models_last_refreshed_ms: 0L,
  }
}

///|
fn OpenAIOAuthController::attach(
  self : OpenAIOAuthController,
  group : @async.TaskGroup,
) -> Unit {
  self.group = Some(group)
}

///|
fn to_protocol_model(
  model : @openai_oauth.ModelInfo,
) -> @protocol.OpenAIOAuthModelInfo {
  {
    slug: model.slug,
    display_name: model.display_name,
    description: model.description,
    context_window: model.context_window,
    default_reasoning_level: model.default_reasoning_level,
    supported_reasoning_levels: model.supported_reasoning_levels,
    supports_images: model.supports_images,
  }
}

///|
fn maybe_schedule_background_models_refresh(
  state : ApiState,
  store_path : String,
  has_cached_models~ : Bool,
) -> Unit {
  let ctrl = state.openai_auth
  guard ctrl.group is Some(group) && !ctrl.models_refresh_in_flight else {
    return
  }
  let now = @async.now()
  let stale = !has_cached_models ||
    ctrl.models_last_refreshed_ms == 0L ||
    now - ctrl.models_last_refreshed_ms >= OpenAIOAuthModelsRefreshTtlMs
  guard stale else { return }
  ctrl.models_refresh_in_flight = true
  group.spawn_bg(no_wait=true, allow_failure=true, () => {
    defer {
      ctrl.models_refresh_in_flight = false
    }
    let previous = @openai_oauth.load_cached_models(path=store_path) catch {
      _ => []
    }
    let had_error = ctrl.models_error is Some(_)
    try {
      let fresh = @openai_oauth.fetch_models(path=store_path)
      let still_signed_in = (@openai_oauth.status(path=store_path) catch {
          _ => @openai_oauth.AccountStatus::signed_out()
        }).signed_in
      if !still_signed_in {
        return
      }
      ctrl.models_last_refreshed_ms = @async.now()
      ctrl.models_error = None
      if fresh != previous || had_error {
        ignore(publish_openai_auth_changed(state))
      }
    } catch {
      err =>
        // Keep cached models quietly usable on transient offline failures;
        // surface an error only when no models are available yet.
        if previous.is_empty() {
          ctrl.models_error = Some("\{err}")
          ignore(publish_openai_auth_changed(state))
        }
    }
  })
}

///|
fn schedule_startup_openai_models_refresh(state : ApiState) -> Unit {
  let ctrl = state.openai_auth
  guard ctrl.group is Some(group) else { return }
  group.spawn_bg(no_wait=true, allow_failure=true, () => {
    let store_path = state.manager.openai_oauth_store_path() catch {
      _ => return
    }
    let account = @openai_oauth.status(path=store_path) catch { _ => return }
    if account.signed_in {
      let cached = @openai_oauth.load_cached_models(path=store_path) catch {
        _ => []
      }
      maybe_schedule_background_models_refresh(
        state,
        store_path,
        has_cached_models=!cached.is_empty(),
      )
    }
  })
}

///|
async fn openai_auth_status_payload(
  state : ApiState,
  schedule_refresh~ : Bool = false,
) -> @protocol.OpenAIOAuthStatusPayload {
  let ctrl = state.openai_auth
  let store_path = state.manager.openai_oauth_store_path() catch {
    err =>
      return {
        signed_in: false,
        account_id: None,
        email: None,
        plan_type: None,
        login_in_progress: ctrl.active_session is Some(_),
        authorize_url: ctrl.active_authorize_url,
        loopback_listening: ctrl.loopback_listening,
        models: [],
        models_error: ctrl.models_error,
        last_error: Some("\{err}"),
      }
  }
  let account = @openai_oauth.status(path=store_path) catch {
    _ => { signed_in: false, account_id: None, email: None, plan_type: None, }
  }
  let models : Array[@protocol.OpenAIOAuthModelInfo] = if account.signed_in {
    let cached = @openai_oauth.load_cached_models(path=store_path) catch {
      _ => []
    }
    if schedule_refresh {
      maybe_schedule_background_models_refresh(
        state,
        store_path,
        has_cached_models=!cached.is_empty(),
      )
    }
    cached.map(to_protocol_model)
  } else {
    []
  }
  {
    signed_in: account.signed_in,
    account_id: account.account_id,
    email: account.email,
    plan_type: account.plan_type,
    login_in_progress: ctrl.active_session is Some(_),
    authorize_url: ctrl.active_authorize_url,
    loopback_listening: ctrl.loopback_listening,
    models,
    models_error: ctrl.models_error,
    last_error: ctrl.last_error,
  }
}

///|
async fn publish_openai_auth_changed(
  state : ApiState,
  include_settings~ : Bool = false,
) -> @protocol.OpenAIOAuthStatusPayload {
  let payload = openai_auth_status_payload(state)
  state.hub.publish(OpenAIOAuthChanged(payload))
  if include_settings {
    if (Some(@engine.settings_status_changed(state.manager)) catch {
        _ => None
      })
      is Some(settings) {
      state.hub.publish(SettingsChanged(settings))
    }
  }
  payload
}

///|
async fn finish_openai_login_models_and_broadcast(
  state : ApiState,
  store_path : String,
) -> Unit {
  let ctrl = state.openai_auth
  try {
    ignore(@openai_oauth.fetch_models(path=store_path))
    ctrl.models_last_refreshed_ms = @async.now()
    ctrl.models_error = None
  } catch {
    err => ctrl.models_error = Some("\{err}")
  }
  ignore(publish_openai_auth_changed(state, include_settings=true))
}

///|
async fn openai_auth_login_start(
  state : ApiState,
) -> @protocol.OpenAIOAuthStatusPayload {
  let ctrl = state.openai_auth
  if ctrl.active_session is Some(_) {
    return openai_auth_status_payload(state)
  }
  let store_path = state.manager.openai_oauth_store_path() catch {
    err => raise @host.HostError("could not resolve OpenAI OAuth store: \{err}")
  }
  let session = @openai_oauth.LoginSession::new(store_path~) catch {
    err => raise @host.HostError("could not start OpenAI sign-in: \{err}")
  }
  let done : @async.Queue[Result[Unit, String]] = Queue(kind=Blocking(2))
  ctrl.active_session = Some(session)
  ctrl.active_authorize_url = Some(session.authorize_url())
  ctrl.loopback_listening = false
  ctrl.active_done = Some(done)
  ctrl.last_error = None
  ctrl.models_error = None
  let initial = publish_openai_auth_changed(state)
  if ctrl.group is Some(group) {
    group.spawn_bg(no_wait=true, allow_failure=true, () => {
      let mut settled : Result[Unit, String] = Ok(())
      try {
        let _ = session.wait_and_complete(bind_loopback=true, on_ready=(
          url,
          listening,
        ) => {
          if ctrl.active_session is Some(current) &&
            physical_equal(current, session) {
            ctrl.loopback_listening = listening
            group.spawn_bg(no_wait=true, allow_failure=true, () => {
              ignore(publish_openai_auth_changed(state))
              ignore(@platform.open_url(url) catch { _ => 1 })
            })
          }
        })
      } catch {
        err => settled = Err("\{err}")
      }
      let still_current = ctrl.active_session is Some(current) &&
        physical_equal(current, session)
      if still_current {
        ctrl.active_session = None
        ctrl.active_authorize_url = None
        ctrl.loopback_listening = false
        ctrl.active_done = None
        match settled {
          Ok(_) => {
            ctrl.last_error = None
            finish_openai_login_models_and_broadcast(state, store_path)
          }
          Err(msg) => {
            ctrl.last_error = Some(msg)
            ignore(publish_openai_auth_changed(state))
          }
        }
      }
      ignore(done.try_put(settled) catch { _ => false })
    })
  }
  initial
}

///|
async fn openai_auth_login_submit_callback(
  state : ApiState,
  payload : @protocol.OpenAIOAuthSubmitCallbackPayload,
) -> @protocol.OpenAIOAuthStatusPayload {
  let ctrl = state.openai_auth
  guard ctrl.active_session is Some(session) else {
    raise @host.HostError("no OpenAI sign-in is currently in progress")
  }
  if ctrl.group is Some(_) {
    session.submit_manual(payload.input) catch {
      err => raise @host.HostError("\{err}")
    }
    if ctrl.active_done is Some(done) {
      let outcome = @async.with_timeout_opt(30_000, () => done.get())
      if outcome is Some(Err(msg)) {
        raise @host.HostError(msg)
      }
    }
    return openai_auth_status_payload(state)
  }
  // Fallback when running without attached background service group (e.g. unit tests).
  let code = match
    @openai_oauth.parse_manual_input(
      payload.input,
      expected_state=session.state,
    ) {
    Granted(code) => code
    Denied(reason) =>
      raise @host.HostError("OpenAI sign-in was declined: \{reason}")
    Invalid(reason) => raise @host.HostError(reason)
  }
  let _ = session.complete_with_code(code) catch {
    err => raise @host.HostError("\{err}")
  }
  ctrl.active_session = None
  ctrl.active_authorize_url = None
  ctrl.loopback_listening = false
  ctrl.active_done = None
  ctrl.last_error = None
  finish_openai_login_models_and_broadcast(state, session.store_path)
  openai_auth_status_payload(state)
}

///|
async fn openai_auth_login_cancel(
  state : ApiState,
) -> @protocol.OpenAIOAuthStatusPayload {
  let ctrl = state.openai_auth
  let session = ctrl.active_session
  ctrl.active_session = None
  ctrl.active_authorize_url = None
  ctrl.loopback_listening = false
  ctrl.active_done = None
  ctrl.last_error = None
  if session is Some(session) {
    session.cancel()
  }
  publish_openai_auth_changed(state)
}

///|
async fn openai_auth_logout(
  state : ApiState,
) -> @protocol.OpenAIOAuthStatusPayload {
  let ctrl = state.openai_auth
  let session = ctrl.active_session
  ctrl.active_session = None
  ctrl.active_authorize_url = None
  ctrl.loopback_listening = false
  ctrl.active_done = None
  ctrl.last_error = None
  ctrl.models_error = None
  ctrl.models_last_refreshed_ms = 0L
  ctrl.models_refresh_in_flight = false
  if session is Some(session) {
    session.cancel()
  }
  let store_path = state.manager.openai_oauth_store_path() catch {
    err => raise @host.HostError("could not resolve OpenAI OAuth store: \{err}")
  }
  @openai_oauth.clear_credentials(path=store_path) catch {
    err => raise @host.HostError("could not remove OpenAI credentials: \{err}")
  }
  publish_openai_auth_changed(state, include_settings=true)
}

///|
async fn openai_auth_models_refresh(
  state : ApiState,
) -> @protocol.OpenAIOAuthStatusPayload {
  let ctrl = state.openai_auth
  let store_path = state.manager.openai_oauth_store_path() catch {
    err => raise @host.HostError("could not resolve OpenAI OAuth store: \{err}")
  }
  try {
    ignore(@openai_oauth.fetch_models(path=store_path))
    ctrl.models_last_refreshed_ms = @async.now()
    ctrl.models_error = None
  } catch {
    err => {
      let msg = "\{err}"
      ctrl.models_error = Some(msg)
      ignore(publish_openai_auth_changed(state))
      raise @host.HostError("could not load OpenAI models: \{msg}")
    }
  }
  publish_openai_auth_changed(state)
}
