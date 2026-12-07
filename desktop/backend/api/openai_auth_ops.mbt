// Host-owned OpenAI (ChatGPT) OAuth PKCE login, logout, and model catalog sync.

///|
const OpenAIOAuthModelsRefreshTtlMs : Int64 = 300_000L

///|
const OpenAIOAuthCallbackWaitMs : Int32 = 35_000

///|
priv struct OpenAIOAuthController {
  lifecycle_lock : @async.Mutex
  mut group : @async.TaskGroup?
  mut auth_epoch : Int64
  mut active_session : @openai_oauth.LoginSession?
  mut active_task : @async.Task[Unit]?
  mut active_authorize_url : String?
  mut loopback_listening : Bool
  mut active_done : @async.Queue[Result[Unit, String]]?
  mut last_error : String?
  mut models_error : String?
  mut models_refresh_task : @async.Task[Unit]?
  mut models_refresh_epoch : Int64
  mut models_last_refreshed_ms : Int64
  mut logging_out : Bool
}

///|
fn OpenAIOAuthController::new() -> OpenAIOAuthController {
  {
    lifecycle_lock: Mutex(),
    group: None,
    auth_epoch: 0L,
    active_session: None,
    active_task: None,
    active_authorize_url: None,
    loopback_listening: false,
    active_done: None,
    last_error: None,
    models_error: None,
    models_refresh_task: None,
    models_refresh_epoch: 0L,
    models_last_refreshed_ms: 0L,
    logging_out: false,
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
  guard !ctrl.logging_out &&
    ctrl.group is Some(group) &&
    ctrl.models_refresh_task is None else {
    return
  }
  let now = @async.now()
  let stale = !has_cached_models ||
    ctrl.models_last_refreshed_ms == 0L ||
    now - ctrl.models_last_refreshed_ms >= OpenAIOAuthModelsRefreshTtlMs
  guard stale else { return }
  let epoch = ctrl.auth_epoch
  ctrl.models_refresh_epoch = epoch
  let task = group.spawn(no_wait=true, allow_failure=true, () => {
    defer (if ctrl.models_refresh_epoch == epoch {
      ctrl.models_refresh_task = None
    })
    let previous = @openai_oauth.load_cached_models(path=store_path) catch {
      _ => []
    }
    let had_error = ctrl.models_error is Some(_)
    try {
      let fresh = @openai_oauth.fetch_models(path=store_path)
      guard ctrl.auth_epoch == epoch else { return }
      if ctrl.models_refresh_epoch == epoch {
        ctrl.models_refresh_task = None
      }
      ctrl.models_last_refreshed_ms = @async.now()
      ctrl.models_error = None
      if fresh != previous || had_error || !has_cached_models {
        ignore(publish_openai_auth_changed(state))
      }
    } catch {
      err => {
        guard ctrl.auth_epoch == epoch else { return }
        if ctrl.models_refresh_epoch == epoch {
          ctrl.models_refresh_task = None
        }
        // Keep cached models quietly usable on transient offline failures;
        // surface an error only when no models are available yet.
        if previous.is_empty() {
          ctrl.models_error = Some("\{err}")
          ignore(publish_openai_auth_changed(state))
        }
      }
    }
  })
  ctrl.models_refresh_task = Some(task)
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
        models_loading: false,
        models_error: None,
        last_error: Some("\{err}"),
      }
  }
  let mut status_error : String? = None
  let account = @openai_oauth.status(path=store_path) catch {
    err => {
      status_error = Some("\{err}")
      @openai_oauth.AccountStatus::signed_out()
    }
  }
  let mut cache_error : String? = None
  let models : Array[@protocol.OpenAIOAuthModelInfo] = if account.signed_in {
    let cached = @openai_oauth.load_cached_models(path=store_path) catch {
      err => {
        cache_error = Some("\{err}")
        []
      }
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
  let models_error : String? = if account.signed_in {
    match cache_error {
      Some(_) => cache_error
      None => ctrl.models_error
    }
  } else {
    None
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
    models_loading: account.signed_in &&
    models.is_empty() &&
    ctrl.models_refresh_task is Some(_),
    models_error,
    last_error: match status_error {
      Some(_) => status_error
      None => ctrl.last_error
    },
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
async fn openai_auth_login_start(
  state : ApiState,
  local_browser~ : Bool = false,
) -> @protocol.OpenAIOAuthStatusPayload {
  let ctrl = state.openai_auth
  ctrl.lifecycle_lock.acquire()
  defer ctrl.lifecycle_lock.release()
  guard ctrl.group is Some(group) else {
    raise @host.HostError("OpenAI sign-in service is not started")
  }
  if ctrl.active_session is Some(_) {
    return openai_auth_status_payload(state)
  }
  let store_path = state.manager.openai_oauth_store_path() catch {
    err => raise @host.HostError("could not resolve OpenAI OAuth store: \{err}")
  }
  let session = @openai_oauth.LoginSession::new(store_path~) catch {
    err => raise @host.HostError("could not start OpenAI sign-in: \{err}")
  }
  let stale_refresh = ctrl.models_refresh_task
  ctrl.models_refresh_task = None
  if stale_refresh is Some(task) {
    task.cancel()
  }
  let done : @async.Queue[Result[Unit, String]] = Queue(kind=Blocking(2))
  ctrl.auth_epoch += 1L
  let epoch = ctrl.auth_epoch
  ctrl.active_session = Some(session)
  ctrl.active_authorize_url = Some(session.authorize_url())
  ctrl.loopback_listening = false
  ctrl.active_done = Some(done)
  ctrl.last_error = None
  ctrl.models_error = None
  // Spawn the login task synchronously before any `await` so cancellation,
  // logout, or a disconnect cannot leave `active_session` wedged.
  let task = group.spawn(no_wait=true, allow_failure=true, () => {
    let mut settled : Result[Unit, String] = Ok(())
    try {
      let _ = session.wait_and_complete(bind_loopback=true, on_ready=(
        url,
        listening,
      ) => {
        if ctrl.auth_epoch == epoch &&
          ctrl.active_session is Some(current) &&
          physical_equal(current, session) {
          ctrl.loopback_listening = listening
          group.spawn_bg(no_wait=true, allow_failure=true, () => {
            if ctrl.auth_epoch == epoch {
              ignore(publish_openai_auth_changed(state))
              if local_browser {
                ignore(@platform.open_url(url) catch { _ => 1 })
              }
            }
          })
        }
      })
    } catch {
      err => settled = Err("\{err}")
    }
    let still_current = ctrl.auth_epoch == epoch &&
      ctrl.active_session is Some(current) &&
      physical_equal(current, session)
    if still_current {
      ctrl.active_session = None
      ctrl.active_task = None
      ctrl.active_authorize_url = None
      ctrl.loopback_listening = false
      ctrl.active_done = None
      match settled {
        Ok(_) => {
          ctrl.last_error = None
          ctrl.models_error = None
          ctrl.models_last_refreshed_ms = 0L
        }
        Err(msg) => ctrl.last_error = Some(msg)
      }
    }
    // Schedule model sync before resolving `done` and publishing so the first
    // signed-in snapshot already reports `models_loading: true` and never
    // flashes an empty-models error while fetching.
    if still_current && settled is Ok(_) {
      maybe_schedule_background_models_refresh(
        state,
        store_path,
        has_cached_models=false,
      )
    }
    ignore(done.try_put(settled) catch { _ => false })
    if still_current {
      ignore(
        publish_openai_auth_changed(state, include_settings=settled is Ok(_)),
      )
    }
  })
  ctrl.active_task = Some(task)
  publish_openai_auth_changed(state)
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
  guard ctrl.group is Some(_) else {
    raise @host.HostError("OpenAI sign-in service is not started")
  }
  let done = ctrl.active_done
  session.submit_manual(payload.input) catch {
    err => raise @host.HostError("\{err}")
  }
  if done is Some(done) {
    match @async.with_timeout_opt(OpenAIOAuthCallbackWaitMs, () => done.get()) {
      Some(Ok(_)) => ()
      Some(Err(msg)) => raise @host.HostError(msg)
      None => raise @host.HostError("OpenAI sign-in timed out")
    }
  }
  openai_auth_status_payload(state)
}

///|
async fn cancel_active_login_and_wait(ctrl : OpenAIOAuthController) -> Unit {
  let session = ctrl.active_session
  let task = ctrl.active_task
  let done = ctrl.active_done
  ctrl.active_session = None
  ctrl.active_task = None
  ctrl.active_authorize_url = None
  ctrl.loopback_listening = false
  ctrl.active_done = None
  if session is Some(session) {
    session.cancel()
  }
  if done is Some(done) {
    ignore(
      done.try_put(Err("OpenAI sign-in was cancelled")) catch {
        _ => false
      },
    )
  }
  if task is Some(task) {
    task.cancel()
    task.wait() catch {
      _ => ()
    }
  }
}

///|
async fn openai_auth_login_cancel(
  state : ApiState,
) -> @protocol.OpenAIOAuthStatusPayload {
  let ctrl = state.openai_auth
  ctrl.lifecycle_lock.acquire()
  defer ctrl.lifecycle_lock.release()
  ctrl.auth_epoch += 1L
  ctrl.last_error = None
  cancel_active_login_and_wait(ctrl)
  publish_openai_auth_changed(state)
}

///|
async fn openai_auth_logout(
  state : ApiState,
) -> @protocol.OpenAIOAuthStatusPayload {
  let ctrl = state.openai_auth
  ctrl.lifecycle_lock.acquire()
  defer ctrl.lifecycle_lock.release()
  let store_path = state.manager.openai_oauth_store_path() catch {
    err => raise @host.HostError("could not resolve OpenAI OAuth store: \{err}")
  }
  ctrl.logging_out = true
  defer {
    ctrl.logging_out = false
  }
  ctrl.auth_epoch += 1L
  let refresh_task = ctrl.models_refresh_task
  ctrl.models_refresh_task = None
  cancel_active_login_and_wait(ctrl)
  if refresh_task is Some(task) {
    task.cancel()
    task.wait() catch {
      _ => ()
    }
  }
  @openai_oauth.clear_credentials(path=store_path) catch {
    err => raise @host.HostError("could not remove OpenAI credentials: \{err}")
  }
  ctrl.last_error = None
  ctrl.models_error = None
  ctrl.models_last_refreshed_ms = 0L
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
  let epoch = ctrl.auth_epoch
  try {
    ignore(@openai_oauth.fetch_models(path=store_path))
    if ctrl.auth_epoch == epoch {
      ctrl.models_last_refreshed_ms = @async.now()
      ctrl.models_error = None
    }
  } catch {
    err => if ctrl.auth_epoch == epoch { ctrl.models_error = Some("\{err}") }
  }
  publish_openai_auth_changed(state)
}
