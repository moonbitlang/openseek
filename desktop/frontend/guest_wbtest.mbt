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
  let (_, empty) = update_cloud(
    dispatch,
    @cloud.Submit(owner, { ..draft, task: "  ", }),
    blank,
  )
  assert_true(empty == blank)
  let (_, pending) = update_cloud(dispatch, @cloud.Submit(owner, draft), blank)
  assert_true(pending.account_controls.connecting)
  assert_false(pending.cloud.creating_session())
  let (_, repeated) = update_cloud(
    dispatch,
    @cloud.Submit(owner, draft),
    pending,
  )
  assert_true(repeated == pending)
  let session = guest_test_session()
  let reply = GuestLoaded(pending.account_epoch, Some(session), Some(draft))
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
  assert_true(sending.signed_in_account() is None)
  assert_true(sending.cloud_account() is None)
  let (_, picker) = ensure_github_picker_loaded(dispatch, sending)
  assert_true(picker.github_import is None)
  assert_true(sending.cloud_skills_access() is None)
  assert_false(sending.composer_input().presentation.images_enabled)
  let (_, duplicate) = update_msg(dispatch, reply, sending)
  assert_true(duplicate == sending)
  let creation = sending.cloud.creation.unwrap()
  assert_true(creation.model is V4Flash)
  let (_, denied) = update_cloud(
    dispatch,
    @cloud.CreateFailed(sending.cloud.epoch, creation.request, Http(402)),
    sending,
  )
  assert_true(denied.account is None && !denied.is_guest)
  assert_true(denied.cloud.user_id is None)
}

///|
test "a late guest result cannot replace a signed-in account or send a guest draft" {
  let dispatch = test_dispatch()
  let web = { ..hostless_test_model(), domestic_site: true, }
  let session = guest_test_session()
  let regular = cloud_skills_test_account("ts_regular")
  let (_, guest) = update_msg(
    dispatch,
    GuestLoaded(web.account_epoch, Some(session), None),
    web,
  )
  assert_true(guest.account == Some(session) && guest.is_guest)
  let (_, signed_in) = account_loaded(
    dispatch,
    guest,
    guest.account_epoch,
    Ok(Some(regular)),
  )
  assert_true(signed_in.signed_in_account() == Some(regular))
  assert_true(signed_in.cloud.user_id == Some(regular.user.user_id))
  assert_true(signed_in.cloud.creation is None)
  let (_, late) = update_msg(
    dispatch,
    GuestLoaded(web.account_epoch, Some(session), None),
    signed_in,
  )
  assert_true(late == signed_in)
}
