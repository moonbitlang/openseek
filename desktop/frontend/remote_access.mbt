// The native host's presentation-only remote-access mirror. Account sign-in
// and the independent device toggle share Settings; credentials are retrieved
// only through this window's account.session endpoint. These operations never
// target a focused remote computer. auth.changed refreshes the status mirror.

///|
/// Project the shared auth status used by both replies and broadcasts.
fn RemoteAccess::from_status(
  payload : @protocol.AuthStatusPayload,
) -> RemoteAccess {
  {
    connected: payload.connected,
    managed_by_env: payload.managed_by_env.unwrap_or(false),
    device_url: payload.device.map(device => device.url),
  }
}

///|
/// Seed (or refresh) the mirror. A failed or malformed reply leaves the
/// current mirror in place — `auth.changed` corrects it on the next move.
fn fetch_remote_status(dispatch : @cmd.Emit[Msg]) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let status = @interop.bridge_request(
        Local,
        @commands.auth_status,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        _ => return
      }
      scheduler.add(
        dispatch(RemoteStatusLoaded(RemoteAccess::from_status(status))),
      )
    })
    |> ignore
  })
}

///|
/// Run the loopback sign-in. The reply arrives only after the user's
/// browser round-trip, minutes later at the worst — the section shows an
/// in-progress state the whole while.
fn connect_remote(
  dispatch : @cmd.Emit[Msg],
  epoch : Int32,
  rejected_token? : String,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = try {
        // auth.connect reuses a stored account. Clear the rejected credential
        // before opening sign-in, leaving a newer host account alone.
        if rejected_token is Some(token) &&
          @interop.bridge_request(
            Local,
            @commands.account_session,
            @protocol.NoPayload,
          ).session
          is Some(account) &&
          account.token == token {
          if @interop.bridge_request(
              Local,
              @commands.auth_disconnect,
              @protocol.NoPayload,
            )
            is AuthError(message) {
            scheduler.add(
              dispatch(AccountLoaded(epoch, Err(Diagnostic(message)))),
            )
            return
          }
        }
        @interop.bridge_request(
          Local,
          @commands.auth_connect,
          @protocol.NoPayload,
        )
      } catch {
        error => {
          scheduler.add(
            dispatch(
              AccountLoaded(epoch, Err(Bridge(@interop.bridge_problem(error)))),
            ),
          )
          return
        }
      }
      match reply {
        Connected(_) => scheduler.add(fetch_desktop_account(dispatch, epoch))
        Cancelled => scheduler.add(dispatch(AccountLoginCancelled(epoch)))
        TimedOut => scheduler.add(dispatch(AccountLoginTimedOut(epoch)))
        Failed(message) =>
          scheduler.add(
            dispatch(AccountLoaded(epoch, Err(Diagnostic(message)))),
          )
      }
    })
    |> ignore
  })
}

///|
/// Abort a waiting sign-in. Retry waits for both this acknowledgement and
/// the original connect reply so cancellation cannot affect the next attempt.
fn cancel_remote(dispatch : @cmd.Emit[Msg], epoch : Int32) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let _ = @interop.bridge_request(
        Local,
        @commands.auth_cancel,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              AccountCancelFailed(epoch, Bridge(@interop.bridge_problem(error))),
            ),
          )
          return
        }
      }
      scheduler.add(dispatch(AccountCancelFinished(epoch)))
    })
    |> ignore
  })
}

///|
/// Sign out. Success comes back as the post-sign-out status.
fn disconnect_remote(dispatch : @cmd.Emit[Msg], epoch : Int32) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        Local,
        @commands.auth_disconnect,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              AccountLoaded(epoch, Err(Bridge(@interop.bridge_problem(error)))),
            ),
          )
          return
        }
      }
      match reply {
        AuthStatus(_) => scheduler.add(dispatch(AccountLoaded(epoch, Ok(None))))
        AuthError(message) =>
          scheduler.add(
            dispatch(AccountLoaded(epoch, Err(Diagnostic(message)))),
          )
      }
    })
    |> ignore
  })
}

///|
fn delete_account_desktop(
  dispatch : @cmd.Emit[Msg],
  expected_user_id : String,
  token : String,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        Local,
        @commands.auth_delete_account,
        @protocol.AccountDeletePayload::{ expected_user_id, },
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              AccountDeletion(
                Finished(token, Err(Bridge(@interop.bridge_problem(error)))),
              ),
            ),
          )
          return
        }
      }
      scheduler.add(dispatch(AccountDeletion(Finished(token, Ok(reply)))))
    })
    |> ignore
  })
}

///|
fn set_remote_access(dispatch : @cmd.Emit[Msg], enabled : Bool) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(Local, @commands.remote_access_set, @protocol.RemoteAccessPayload::{
        enabled,
      }) catch {
        error => {
          scheduler.add(
            dispatch(RemoteAccessSetFailed(@interop.bridge_error_text(error))),
          )
          return
        }
      }
      match reply {
        AuthStatus(status) =>
          scheduler.add(
            dispatch(RemoteStatusLoaded(RemoteAccess::from_status(status))),
          )
        AuthError(message) =>
          scheduler.add(dispatch(RemoteAccessSetFailed(message)))
      }
    })
    |> ignore
  })
}
