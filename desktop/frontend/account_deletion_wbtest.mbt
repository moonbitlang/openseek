///|
fn account_deletion_test_model(
  is_desktop~ : Bool = false,
  token~ : String = "ts_delete_me",
) -> Model {
  let account : @protocol.AccountSession = {
    token,
    user: { user_id: "123", login: "octocat", avatar_url: "", },
  }
  let base = test_model()
  {
    ..base,
    is_desktop,
    account: Some(account),
    account_checked: true,
    settings_open: true,
  }
}

///|
fn has_deletion_started_notice(model : Model) -> Bool {
  model.notifications.any(toast => {
    toast.message is Notice(AccountDeletionStarted)
  })
}

///|
test "account deletion confirms, submits, closes Settings, and signs out on 202" {
  let (_, opened) = update_account_deletion(
    test_dispatch(),
    Open,
    account_deletion_test_model(),
  )
  assert_true(
    opened.account_controls.deletion
    is Confirming(user_id="123", login="octocat", error=None),
  )
  let (_, cancelled) = update_account_deletion(test_dispatch(), Cancel, opened)
  assert_true(cancelled.account_controls.deletion is Idle)

  let (_, reopened) = update_account_deletion(test_dispatch(), Open, cancelled)
  let (_, submitting) = update_account_deletion(
    test_dispatch(),
    Confirm,
    reopened,
  )
  assert_true(
    submitting.account_controls.deletion
    is Deleting(user_id="123", login="octocat", token="ts_delete_me"),
  )
  // Cancel is ignored while DELETE is in flight.
  let (_, still_submitting) = update_account_deletion(
    test_dispatch(),
    Cancel,
    submitting,
  )
  assert_true(still_submitting.account_controls.deletion is Deleting(..))

  // Stale reply for another token is ignored.
  let (_, ignored) = update_account_deletion(
    test_dispatch(),
    Finished("ts_other", Ok(Deleting(cleanup_error=None))),
    still_submitting,
  )
  assert_true(ignored.account is Some(_))
  assert_true(ignored.account_controls.deletion is Deleting(..))

  let (_, deleted) = update_account_deletion(
    test_dispatch(),
    Finished("ts_delete_me", Ok(Deleting(cleanup_error=None))),
    still_submitting,
  )
  assert_true(deleted.account is None)
  assert_false(deleted.settings_open)
  assert_true(deleted.account_controls.deletion is Idle)
  assert_true(has_deletion_started_notice(deleted))
}

///|
test "account deletion preserves session on reauth required, busy, unavailable, timeout, and errors" {
  let (_, opened) = update_account_deletion(
    test_dispatch(),
    Open,
    account_deletion_test_model(),
  )
  let cases : Array[
    (
      Result[@protocol.AccountDeleteReply, @account_failure.Failure],
      AccountDeleteError,
    ),
  ] = [
    (Ok(ReauthenticationRequired), ReauthenticationRequired),
    (Ok(Busy(retry_after_seconds=Some(3))), Busy(retry_after_seconds=Some(3))),
    (Ok(Busy(retry_after_seconds=None)), Busy(retry_after_seconds=None)),
    (Ok(Unavailable), Unavailable),
    (Ok(TimedOut), TimedOut),
    (Ok(Failed("boom")), Failure(Diagnostic("boom"))),
    (Err(RelayHttp(500)), Failure(RelayHttp(500))),
  ]
  for entry in cases {
    let (reply, expected_error) = entry
    let (_, submitting) = update_account_deletion(
      test_dispatch(),
      Confirm,
      opened,
    )
    let (_, failed) = update_account_deletion(
      test_dispatch(),
      Finished("ts_delete_me", reply),
      submitting,
    )
    assert_true(failed.account is Some(_))
    assert_true(
      failed.account_controls.deletion
      is Confirming(user_id="123", login="octocat", error=Some(err)) &&
      err == expected_error,
    )
    assert_false(expected_error.text(English).is_empty())
    assert_false(expected_error.text(SimplifiedChinese).is_empty())
  }
}

///|
test "account deletion signs out on 401 and surfaces cleanup warnings separately" {
  let (_, opened) = update_account_deletion(
    test_dispatch(),
    Open,
    account_deletion_test_model(is_desktop=true),
  )
  let (_, submitting) = update_account_deletion(
    test_dispatch(),
    Confirm,
    opened,
  )
  let (_, expired) = update_account_deletion(
    test_dispatch(),
    Finished("ts_delete_me", Ok(Unauthorized(cleanup_error=None))),
    submitting,
  )
  assert_true(expired.account is None)
  assert_true(expired.account_controls.deletion is Idle)
  assert_false(has_deletion_started_notice(expired))

  let (_, expired_warn) = update_account_deletion(
    test_dispatch(),
    Finished("ts_delete_me", Ok(Unauthorized(cleanup_error=Some("disk full")))),
    submitting,
  )
  assert_true(expired_warn.account is None)
  assert_false(expired_warn.settings_open)
  assert_true(
    expired_warn.notifications.any(toast => {
      toast.message is Notice(AccountSignOutCleanupWarning("disk full"))
    }),
  )

  let (_, deleted_warn) = update_account_deletion(
    test_dispatch(),
    Finished(
      "ts_delete_me",
      Ok(Deleting(cleanup_error=Some("auth.json locked"))),
    ),
    submitting,
  )
  assert_true(deleted_warn.account is None)
  assert_false(deleted_warn.settings_open)
  assert_true(
    deleted_warn.notifications.any(toast => {
      toast.message is Notice(AccountDeletionCleanupWarning("auth.json locked"))
    }),
  )
}

///|
test "closing Settings during in-flight deletion delivers failures as a visible notice" {
  let (_, opened) = update_account_deletion(
    test_dispatch(),
    Open,
    account_deletion_test_model(),
  )
  let (_, submitting) = update_account_deletion(
    test_dispatch(),
    Confirm,
    opened,
  )
  let closed_settings = { ..submitting, settings_open: false, }
  let (_, failed) = update_account_deletion(
    test_dispatch(),
    Finished("ts_delete_me", Ok(ReauthenticationRequired)),
    closed_settings,
  )
  assert_true(failed.account is Some(_))
  assert_true(failed.account_controls.deletion is Idle)
  assert_true(
    failed.notifications.any(toast => {
      toast.message is Notice(AccountDeletionFailed(ReauthenticationRequired))
    }),
  )
}

///|
test "reconcile_transient_overlays closes confirmation when Settings closes" {
  let (_, opened) = update_account_deletion(
    test_dispatch(),
    Open,
    account_deletion_test_model(),
  )
  let closed_settings = { ..opened, settings_open: false, }
  let reconciled = reconcile_transient_overlays(
    CloseSettings,
    opened,
    closed_settings,
  )
  assert_true(reconciled.account_controls.deletion is Idle)
}

///|
test "NativeGeneral form exposes account deletion confirmation and deleting states" {
  let base = account_deletion_test_model()
  let idle_form = NativeGeneral::{
    login: "octocat",
    controls: base.account_controls,
    busy: false,
    display: base.display,
    followup: None,
  }.form(English)
  assert_true(
    idle_form.resolve("deleteAccount", None) is Some(AccountDeletion(Open)),
  )

  let (_, opened) = update_account_deletion(test_dispatch(), Open, base)
  let (_, submitting) = update_account_deletion(
    test_dispatch(),
    Confirm,
    opened,
  )
  let (_, failed) = update_account_deletion(
    test_dispatch(),
    Finished("ts_delete_me", Ok(ReauthenticationRequired)),
    submitting,
  )
  let confirm_form = NativeGeneral::{
    login: "octocat",
    controls: failed.account_controls,
    busy: false,
    display: failed.display,
    followup: None,
  }.form(English)
  assert_true(
    confirm_form.resolve("confirmDeleteAccount", None)
    is Some(AccountDeletion(Confirm)),
  )
  assert_true(
    confirm_form.resolve("cancelDeleteAccount", None)
    is Some(AccountDeletion(Cancel)),
  )
  assert_true(
    Json::array(confirm_form.items).stringify().contains("10 minutes"),
  )

  let deleting_form = NativeGeneral::{
    login: "octocat",
    controls: submitting.account_controls,
    busy: false,
    display: submitting.display,
    followup: None,
  }.form(English)
  assert_true(deleting_form.resolve("confirmDeleteAccount", None) is None)
  assert_true(Json::array(deleting_form.items).stringify().contains("Deleting"))
}
