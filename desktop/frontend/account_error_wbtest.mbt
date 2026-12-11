///|
fn account_error_test_account(token : String) -> @protocol.AccountSession {
  { token, user: { user_id: token, login: token, avatar_url: "", }, }
}

///|
/// A relay console page: its sign-in is the Cloud account.
fn relay_console_test_model() -> Model {
  console_test_model()
}

///|
/// A local console page: the host's own sign-in plus an independent Cloud
/// account.
fn local_console_test_model() -> Model {
  { ..console_test_model(), console: empty_console_state(Some("host")), }
}

///|
test "a relay account read failure is an account error, not a page-access error" {
  let model = relay_console_test_model()
  let (_, failed) = update(
    test_dispatch(),
    AccountLoaded(
      model.account_epoch,
      Err(Diagnostic("the relay is unreachable")),
    ),
    model,
  )
  assert_true(
    failed.account_controls.error
    is Some(Diagnostic("the relay is unreachable")),
  )
  assert_true(failed.console.access_error is None)
  assert_true(failed.account_checked)
  assert_true(failed.console.auth is AuthChecking)
}

///|
test "an account failure finishes a user-initiated device refresh" {
  let dispatch = test_dispatch()
  let (_, pending) = update(
    dispatch,
    Console(RefreshClicked),
    relay_console_test_model(),
  )
  assert_true(pending.console.roster_sync is RosterRefreshing)
  let (_, failed) = update(
    dispatch,
    AccountLoaded(pending.account_epoch, Err(Diagnostic("account unavailable"))),
    pending,
  )
  assert_true(
    failed.console.roster_sync
    is RosterFailed(Diagnostic("account unavailable")),
  )
}

///|
test "the local console keeps host sign-in failures apart from the Cloud account" {
  let dispatch = test_dispatch()
  let model = local_console_test_model()
  let (_, failed) = update(
    dispatch,
    Console(MeFailed(SignInCheckHttp(500))),
    model,
  )
  assert_true(failed.console.access_error is Some(SignInCheckHttp(500)))
  assert_true(failed.account_controls.error is None)
  // A Cloud account read says nothing about the host's sign-in.
  let (_, loaded) = update(
    dispatch,
    AccountLoaded(failed.account_epoch, Ok(None)),
    failed,
  )
  assert_true(loaded.console.access_error is Some(SignInCheckHttp(500)))
  let (_, signed_in) = update(
    dispatch,
    Console(MeLoaded(login="local", avatar="")),
    loaded,
  )
  assert_true(signed_in.console.access_error is None)
}

///|
test "a failed sign-out lands on the login it was for" {
  let dispatch = test_dispatch()
  let account = account_error_test_account("ts_A")
  let cloud = {
    ..local_console_test_model(),
    account: Some(account),
    console: {
      ..local_console_test_model().console,
      auth: AuthSignedIn(login="local", avatar=""),
      busy: true,
    },
  }
  let (_, failed) = update(
    dispatch,
    Console(SignOutFailed(Diagnostic("logout failed"), token=Some("ts_A"))),
    cloud,
  )
  assert_true(
    failed.account_controls.error is Some(Diagnostic("logout failed")),
  )
  assert_true(failed.console.access_error is None)
  assert_false(failed.console.busy)
  let host = { ..cloud, account: None, }
  let (_, failed) = update(
    dispatch,
    Console(SignOutFailed(Diagnostic("logout failed"), token=None)),
    host,
  )
  assert_true(failed.console.access_error is Some(Diagnostic("logout failed")))
  assert_true(failed.account_controls.error is None)
  assert_false(failed.console.busy)
}

///|
test "a sign-out failure exposes device recovery even while its roster is refreshing" {
  let dispatch = test_dispatch()
  let offline = roster_test_model(Some("d_off"), console_test_roster())
  let (_, refreshing) = update(dispatch, Console(RefreshClicked), offline)
  guard refreshing.chat_column() is Access(waiting) else {
    fail("expected the device gate")
  }
  assert_true(waiting.page() is Checking)
  let (_, pending) = update(dispatch, Console(SignOutClicked), refreshing)
  let (_, failed) = update(
    dispatch,
    Console(SignOutFailed(Diagnostic("logout failed"), token=None)),
    pending,
  )
  guard failed.chat_column() is Access(recovery) else {
    fail("expected device recovery")
  }
  assert_true(recovery.page() is Ready)
}

///|
test "starting a sign-out clears both kinds of failure" {
  let model = {
    ..local_console_test_model(),
    account: Some(account_error_test_account("ts_A")),
    account_controls: {
      ..AccountControls::initial(),
      error: Some(Diagnostic("old account failure")),
    },
    console: {
      ..local_console_test_model().console,
      auth: AuthSignedIn(login="local", avatar=""),
      access_error: Some(Diagnostic("old host failure")),
    },
  }
  let (_, signing_out) = update(test_dispatch(), Console(SignOutClicked), model)
  assert_true(signing_out.console.busy)
  assert_true(signing_out.account_controls.error is None)
  assert_true(signing_out.console.access_error is None)
}

///|
test "the console retry clears both kinds of failure" {
  let model = {
    ..local_console_test_model(),
    account_controls: {
      ..AccountControls::initial(),
      error: Some(Diagnostic("account storage is unavailable")),
    },
    console: {
      ..local_console_test_model().console,
      access_error: Some(Diagnostic("the relay is unreachable")),
    },
  }
  let (_, retried) = update(test_dispatch(), Console(RefreshClicked), model)
  assert_true(retried.account_controls.error is None)
  assert_true(retried.console.access_error is None)
}

///|
test "the account retry rereads the account in every environment" {
  let models = [
    { ..test_model(), is_desktop: true, },
    relay_console_test_model(),
    local_console_test_model(),
  ]
  for model in models {
    let model = {
      ..model,
      account_controls: {
        ..model.account_controls,
        error: Some(Diagnostic("could not read the account")),
      },
    }
    let (_, retried) = update(test_dispatch(), AccountRetryClicked, model)
    assert_true(retried.account_controls.error is None)
    assert_eq(retried.account_epoch, model.account_epoch + 1)
    // The retry's own reply settles; the read it replaced cannot.
    let (_, stale) = update(
      test_dispatch(),
      AccountLoaded(model.account_epoch, Err(Diagnostic("stale"))),
      retried,
    )
    assert_true(stale.account_controls.error is None)
  }
}

///|
test "the account retry waits for a sign-in in flight" {
  let model = {
    ..test_model(),
    is_desktop: true,
    account_controls: {
      ..AccountControls::initial(),
      connecting: true,
      error: Some(Diagnostic("old failure")),
    },
  }
  let (_, unchanged) = update(test_dispatch(), AccountRetryClicked, model)
  assert_eq(unchanged.account_epoch, model.account_epoch)
  assert_true(
    unchanged.account_controls.error is Some(Diagnostic("old failure")),
  )
}

///|
test "the Cloud home learns the account once a read settles" {
  let model = relay_console_test_model()
  assert_false(model.account_checked)
  let (_, signed_out) = update(
    test_dispatch(),
    AccountLoaded(model.account_epoch, Ok(None)),
    model,
  )
  assert_true(signed_out.account_checked)
  assert_true(signed_out.account_controls.error is None)
}

///|
test "a Remote access failure stays out of the account" {
  let dispatch = test_dispatch()
  let model = { ..test_model(), is_desktop: true, }
  let (_, failed) = update(
    dispatch,
    RemoteAccessSetFailed("bridge down"),
    model,
  )
  assert_eq(failed.remote_access_error, Some("bridge down"))
  assert_true(failed.account_controls.error is None)
  // An account read leaves the switch's failure in place.
  let (_, loaded) = update(
    dispatch,
    AccountLoaded(failed.account_epoch, Ok(None)),
    failed,
  )
  assert_eq(loaded.remote_access_error, Some("bridge down"))
  let (_, retried) = update(dispatch, RemoteAccessSet(true), loaded)
  assert_eq(retried.remote_access_error, None)
}
