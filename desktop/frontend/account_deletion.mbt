// Account deletion confirmation and `DELETE /v2/auth/account` flow across
// Desktop, Hosted Web, Android, and iOS.

///|
#derive(Eq)
priv enum AccountDeleteError {
  ReauthenticationRequired
  Busy(retry_after_seconds~ : Int32?)
  Unavailable
  TimedOut
  Failure(@account_failure.Failure)
}

///|
fn AccountDeleteError::text(
  self : AccountDeleteError,
  locale : @i18n.Locale,
) -> String {
  match self {
    ReauthenticationRequired =>
      @settings.text(locale, DeleteAccountReauthRequired)
    Busy(retry_after_seconds=Some(seconds)) =>
      @settings.text(locale, DeleteAccountBusyRetryAfter(seconds))
    Busy(retry_after_seconds=None) => @settings.text(locale, DeleteAccountBusy)
    Unavailable => @settings.text(locale, DeleteAccountUnavailable)
    TimedOut => @settings.text(locale, DeleteAccountTimedOut)
    Failure(failure) => failure.text(locale)
  }
}

///|
#derive(Eq)
priv enum AccountDeletion {
  Idle
  Confirming(user_id~ : String, login~ : String, error~ : AccountDeleteError?)
  Deleting(user_id~ : String, login~ : String, token~ : String)
}

///|
fn AccountDeletion::is_open(self : AccountDeletion) -> Bool {
  !(self is Idle)
}

///|
fn AccountDeletion::is_busy(self : AccountDeletion) -> Bool {
  self is Deleting(..)
}

///|
priv enum AccountDeletionMsg {
  Open
  Cancel
  Confirm
  Finished(
    String,
    Result[@protocol.AccountDeleteReply, @account_failure.Failure],
  )
}

///|
fn Model::web_delete_account_open(self : Model) -> Bool {
  self.account_controls.deletion.is_open() &&
  !@mobile_shell.owns(SettingsGeneral)
}

///|
fn close_settings_for_deletion_notice(model : Model) -> Model {
  {
    ..model,
    settings_open: false,
    settings_overview: false,
    adding_device: false,
    select_menu: None,
  }
}

///|
fn finish_deletion_error(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  error : AccountDeleteError,
) -> (@cmd.Cmd, Model) {
  if model.settings_dialog_open() && model.account is Some(account) {
    (
      @cmd.none,
      {
        ..model,
        account_controls: {
          ..model.account_controls,
          deletion: Confirming(
            user_id=account.user.user_id,
            login=account.user.login,
            error=Some(error),
          ),
        },
      },
    )
  } else {
    let next = {
      ..model,
      account_controls: { ..model.account_controls, deletion: Idle, },
    }
    next.notify_notice(dispatch, AccountDeletionFailed(error))
  }
}

///|
fn sign_out_after_deletion(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  let epoch = model.account_epoch + 1
  let (sign_out_cmd, next) = account_loaded(
    dispatch,
    { ..model, account_epoch: epoch, },
    epoch,
    Ok(None),
  )
  let status_cmd = if next.is_desktop {
    fetch_remote_status(dispatch)
  } else {
    @cmd.none
  }
  (@cmd.batch([sign_out_cmd, status_cmd]), next)
}

///|
fn update_account_deletion(
  dispatch : @cmd.Emit[Msg],
  msg : AccountDeletionMsg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  match msg {
    Open => {
      guard model.signed_in_account() is Some(account) &&
        !model.account_controls.connecting &&
        !model.console.busy &&
        model.account_controls.deletion is Idle else {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        {
          ..model,
          account_controls: {
            ..model.account_controls,
            deletion: Confirming(
              user_id=account.user.user_id,
              login=account.user.login,
              error=None,
            ),
          },
        },
      )
    }
    Cancel => {
      guard model.account_controls.deletion is Confirming(..) else {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        {
          ..model,
          account_controls: { ..model.account_controls, deletion: Idle, },
        },
      )
    }
    Confirm => {
      guard model.account_controls.deletion is Confirming(user_id~, login~, ..) &&
        model.account is Some(account) &&
        account.user.user_id == user_id &&
        !model.account_controls.connecting &&
        !model.console.busy else {
        return (@cmd.none, model)
      }
      let command = if model.is_desktop {
        delete_account_desktop(dispatch, user_id, account.token)
      } else {
        delete_account_http(dispatch, account.token)
      }
      (
        command,
        {
          ..model,
          account_controls: {
            ..model.account_controls,
            deletion: Deleting(user_id~, login~, token=account.token),
          },
        },
      )
    }
    Finished(token, result) => {
      guard model.account_controls.deletion is Deleting(token=active_token, ..) &&
        active_token == token &&
        model.account.map(a => a.token) == Some(token) else {
        return (@cmd.none, model)
      }
      match result {
        Ok(Deleting(cleanup_error~)) => {
          let next = close_settings_for_deletion_notice({
            ..model,
            account_controls: { ..model.account_controls, deletion: Idle, },
          })
          let notice : NoticeMessage = match cleanup_error {
            Some(detail) => AccountDeletionCleanupWarning(detail)
            None => AccountDeletionStarted
          }
          let (notice_cmd, next) = next.notify_notice(dispatch, notice)
          let (sign_out_cmd, next) = sign_out_after_deletion(dispatch, next)
          let push_forget = if next.is_desktop {
            @cmd.none
          } else {
            @web_push.forget()
          }
          (@cmd.batch([notice_cmd, sign_out_cmd, push_forget]), next)
        }
        Ok(Unauthorized(cleanup_error~)) => {
          let next = {
            ..model,
            account_controls: { ..model.account_controls, deletion: Idle, },
          }
          let (warning_cmd, next) = match cleanup_error {
            Some(detail) =>
              close_settings_for_deletion_notice(next).notify_notice(
                dispatch,
                AccountSignOutCleanupWarning(detail),
              )
            None => (@cmd.none, next)
          }
          let (sign_out_cmd, next) = sign_out_after_deletion(dispatch, next)
          (@cmd.batch([warning_cmd, sign_out_cmd]), next)
        }
        Ok(ReauthenticationRequired) =>
          finish_deletion_error(dispatch, model, ReauthenticationRequired)
        Ok(Busy(retry_after_seconds~)) =>
          finish_deletion_error(dispatch, model, Busy(retry_after_seconds~))
        Ok(Unavailable) => finish_deletion_error(dispatch, model, Unavailable)
        Ok(TimedOut) => finish_deletion_error(dispatch, model, TimedOut)
        Ok(Failed(message)) =>
          finish_deletion_error(dispatch, model, Failure(Diagnostic(message)))
        Err(failure) => finish_deletion_error(dispatch, model, Failure(failure))
      }
    }
  }
}
