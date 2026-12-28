///|
fn guest_test_session() -> @protocol.AccountSession {
  {
    token: "ts_guest",
    user: { user_id: "789", login: "Guest", avatar_url: "", },
  }
}

///|
test "only the domestic hosted browser can try Cloud without signing in" {
  let web = { ..hostless_test_model(), domestic_site: true, }
  for
    other in [
      { ..web, domestic_site: false, },
      { ..web, is_desktop: true, },
      { ..web, is_android_app: true, },
      { ..web, console: { ..web.console, page_device: Some("host"), }, },
    ] {
    let (_, next) = account_loaded(
      test_dispatch(),
      other,
      other.account_epoch,
      Ok(None),
    )
    assert_false(next.is_guest)
    assert_false(next.can_create_cloud_conversation())
    assert_true(next.cloud.user_id is None)
  }
  let (_, next) = account_loaded(
    test_dispatch(),
    web,
    web.account_epoch,
    Ok(None),
  )
  assert_true(next.is_guest && next.can_create_cloud_conversation())
  assert_true(next.account is None && next.cloud.user_id is None)
}

///|
test "a single guest claim resumes the first draft through normal Cloud creation" {
  let dispatch = test_dispatch()
  let web = { ..hostless_test_model(), domestic_site: true, }
  let (_, ready) = account_loaded(dispatch, web, web.account_epoch, Ok(None))
  let (_, blank) = update_cloud(dispatch, @cloud.Create, ready)
  let owner = blank.cloud_draft_identity().unwrap()
  let draft : @composer.Draft = { task: "hello", images: [], mentions: [], }
  let identity : @composer.Identity = { owner, archive_generation: 0, }
  let action = @composer.DraftSubmitted(identity~, draft~)
  let (_, pending) = update_composer_action(dispatch, action, blank)
  assert_true(pending.account_controls.connecting)
  assert_false(pending.cloud.creating_session())
  let (_, repeated) = update_composer_action(dispatch, action, pending)
  assert_true(repeated == pending)
  let session = guest_test_session()
  let reply = GuestLoaded(pending.account_epoch, Some(session), Some(action))
  let (_, sending) = update_msg(dispatch, reply, pending)
  assert_true(sending.account == Some(session) && sending.is_guest)
  assert_true(sending.cloud.user_id == Some(session.user.user_id))
  assert_true(sending.cloud.creating_session())
  assert_true(
    sending.composer_entry_changes.contains(
      @composer.Move(from=owner, to=sending.cloud_draft_identity().unwrap()),
    ),
  )
  assert_true(sending.console.auth is AuthSignedOut)
  assert_true(sending.relay_account() is None)
  assert_true(sending.sidebar_account() is None)
  assert_true(sending.cloud_account() == Some(session.user.user_id))
  let (_, picker) = update_msg(dispatch, GithubImport(Show), sending)
  assert_true(picker.github_import is None)
  assert_eq(sending.cloud_skills_access().unwrap().token, session.token)
  assert_true(sending.composer_input().presentation.images_enabled)
  let (_, duplicate) = update_msg(dispatch, reply, sending)
  assert_true(duplicate == sending)
  let creation = sending.cloud.creation.unwrap()
  assert_true(creation.model is V4Flash)
  let (_, expired) = update_cloud(
    dispatch,
    @cloud.CreateFailed(sending.cloud.epoch, creation.request, Unauthorized),
    sending,
  )
  assert_true(expired.account is None && !expired.is_guest)
  assert_true(expired.cloud.user_id is None)
}

///|
test "guest first send forwards attachments and clears selection if declined" {
  let dispatch = test_dispatch()
  let web = { ..hostless_test_model(), domestic_site: true, }
  let (_, ready) = account_loaded(dispatch, web, web.account_epoch, Ok(None))
  let (_, blank) = update_cloud(dispatch, @cloud.Create, ready)
  let owner = blank.cloud_draft_identity().unwrap()
  let attachment = @protocol.AttachmentBytes(
    name="note.txt",
    data_base64="aGk=",
  )
  let draft : @composer.Draft = { task: "", images: [], mentions: [], }
  let action = @composer.DraftAttachmentsSubmitted(
    identity={ owner, archive_generation: 0, },
    draft~,
    attachments=[attachment],
  )
  let (_, pending) = update_composer_action(dispatch, action, blank)
  assert_true(pending.account_controls.connecting)
  let (_, declined) = update_msg(
    dispatch,
    GuestLoaded(pending.account_epoch, None, Some(action)),
    pending,
  )
  assert_false(declined.is_guest)
  assert_true(declined.selected_conversation is None)
  assert_true(declined.account_controls.guest_unavailable)
  assert_true(declined.cloud_account_gate() is GuestUnavailable)
  assert_true(AccessGate::Cloud(declined.cloud_account_gate()).page() is SignIn)
  let (_, signing_in) = update_msg(dispatch, RemoteConnectClicked, declined)
  assert_false(signing_in.account_controls.guest_unavailable)
  let session = guest_test_session()
  let (_, sending) = update_msg(
    dispatch,
    GuestLoaded(pending.account_epoch, Some(session), Some(action)),
    pending,
  )
  assert_true(sending.cloud.creating_session())
}

///|
test "guest sidebar keeps list retry notice and preserves signed-in 401 return path" {
  let dispatch = test_dispatch()
  let session = guest_test_session()
  let web = {
    ..hostless_test_model(),
    domestic_site: true,
    console: empty_console_state(None, login_return_to="/cloud/session/abc"),
    navigation: {
      ..hostless_test_model().navigation,
      location: Some({
        device: None,
        target: CloudSession(account=None, session="abc"),
      }),
    },
  }
  assert_false(
    web
    .unified_sidebar_sections()
    .any(section => section.id == "openseek.status"),
  )
  let (_, guest) = update_msg(
    dispatch,
    GuestLoaded(web.account_epoch, Some(session), None),
    web,
  )
  let (_, failed_list) = update_cloud(
    dispatch,
    @cloud.ListFailed(guest.cloud.epoch, guest.cloud.list_request, Unreachable),
    guest,
  )
  let entries = failed_list.unified_sidebar_sections()[0].entries
  assert_true(
    entries.any(entry => {
      entry is @section.Placeholder({ id: "cloud-list-status", .. })
    }),
  )
  let (_, guest_expired) = expire_account(dispatch, guest)
  assert_eq(guest_expired.console.login_return_to, "/cloud")
  let regular = cloud_skills_test_account("ts_regular")
  let (_, signed_in) = account_loaded(
    dispatch,
    web,
    web.account_epoch,
    Ok(Some(regular)),
  )
  let (_, regular_expired) = expire_account(dispatch, signed_in)
  assert_eq(regular_expired.console.login_return_to, "/cloud/session/abc")
  let (_, replaced) = update_msg(
    dispatch,
    GuestReplaced(web.account_epoch, regular),
    web,
  )
  assert_true(replaced.account == Some(regular))
  assert_true(replaced.relay_account() == Some(regular))
  assert_false(replaced.is_guest)
  assert_eq(replaced.console.login_return_to, "/cloud")
  assert_true(replaced.navigation.location is Some({ target: Cloud, .. }))
}

///|
test "a late guest result cannot replace a signed-in account or send a guest draft" {
  let dispatch = test_dispatch()
  let web = { ..hostless_test_model(), domestic_site: true, }
  let session = guest_test_session()
  let regular = cloud_skills_test_account("ts_regular")
  let (_, ready) = account_loaded(dispatch, web, web.account_epoch, Ok(None))
  let (_, blank) = update_cloud(dispatch, @cloud.Create, ready)
  let action = @composer.DraftSubmitted(
    identity={
      owner: blank.cloud_draft_identity().unwrap(),
      archive_generation: 0,
    },
    draft={ task: "Guest only", images: [], mentions: [], },
  )
  let (_, pending) = update_composer_action(dispatch, action, blank)
  assert_true(pending.account_controls.connecting)
  let (_, signed_in) = account_loaded(
    dispatch,
    pending,
    pending.account_epoch,
    Ok(Some(regular)),
  )
  assert_true(signed_in.account == Some(regular))
  assert_true(signed_in.cloud.user_id == Some(regular.user.user_id))
  assert_true(signed_in.cloud.creation is None)
  let (_, late) = update_msg(
    dispatch,
    GuestLoaded(pending.account_epoch, Some(session), Some(action)),
    signed_in,
  )
  assert_true(late == signed_in)
}
