// The auth.* op bodies (docs/remote-protocol.md): they run the sign-in
// flows in `auth` and carry failures in `AuthActionReply::AuthError` so the
// local bridge cannot flatten a raised error into "op ext:openseek/… failed".
// They live here — not in `auth` — so `auth.changed` can go through the hub,
// and the relay actor (remote, which imports this package) stays cycle-free.

///|
/// The current status. The fallback `server_url` is the relay origin —
/// a SeekMoon-hosted service that no longer depends on the chat provider.
fn auth_status(state : ApiState) -> @protocol.AuthStatusPayload {
  state.auth.status(server_url=@engine.remote_server_base())
}

///|
/// Sign in to the fixed account issuer. An existing session is reused;
/// neither path enables remote access or registers a device.
async fn auth_connect(state : ApiState) -> @protocol.AuthConnectReply {
  let store = state.auth
  if store.signed_in() {
    return Connected(auth_status(state))
  }
  let server_url = @auth.AccountOrigin
  store.sign_in(server_url~) catch {
    @auth.SignInCancelled => return Cancelled
    @auth.SignInTimedOut => return TimedOut
    @auth.AuthError(message) => return Failed(message)
    error => return Failed("sign-in failed: \{error}")
  }
  state.hub.publish(AuthChanged(store.status()))
  let settings = @engine.settings_status_changed(state.manager) catch {
    _ => return Connected(auth_status(state))
  }
  state.hub.publish(SettingsChanged(settings))
  Connected(auth_status(state))
}

///|
/// Sign out: the durable local clear wins, the relay-side revoke is
/// best-effort, and the ordinary remote supervisor parks once poked.
async fn auth_disconnect(state : ApiState) -> @protocol.AuthActionReply {
  let store = state.auth
  // Publish the resulting state on success, failure, and cancellation alike;
  // sign_out serializes the local clear with persistence.
  let clients = state.cloud_clients.iter().collect()
  defer {
    for (account, client) in clients {
      if state.cloud_clients
        .get(account)
        .map_or(false, current => physical_equal(current, client)) &&
        store.account().map(account => account.token) != Some(client.token) {
        state.cloud_clients.remove(account)
      }
    }
    state.hub.publish(AuthChanged(store.status()))
  }
  store.sign_out() catch {
    @auth.AuthError(message) => return AuthError(message)
    error => return AuthError("sign-out failed: \{error}")
  }
  if (Some(@engine.settings_status_changed(state.manager)) catch { _ => None })
    is Some(settings) {
    state.hub.publish(SettingsChanged(settings))
  }
  AuthStatus(auth_status(state))
}

///|
/// Abort an in-flight sign-in; the pending `auth.connect` settles with
/// its own error. A no-op (current status) when nothing is in flight.
fn auth_cancel(state : ApiState) -> @protocol.AuthStatusPayload {
  ignore(state.auth.cancel_sign_in())
  auth_status(state)
}

///|
async fn remote_access_set(
  state : ApiState,
  payload : @protocol.RemoteAccessPayload,
) -> @protocol.AuthActionReply {
  defer state.publish(AuthChanged(state.auth.status()))
  state.auth.set_remote(payload.enabled) catch {
    @auth.AuthError(message) => return AuthError(message)
    error => return AuthError("\{error}")
  }
  AuthStatus(auth_status(state))
}
