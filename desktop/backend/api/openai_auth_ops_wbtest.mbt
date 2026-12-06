///|
async test "openai_auth controller guards unattached group, cancels cleanly, and does not latch cache errors" {
  let tmp_dir = @fs.tmpdir(prefix="openseek-api-openai-auth-")
  defer (@fs.remove(tmp_dir, recursive=true) catch { _ => () })
  let state = ApiState(engine="unused", runtime_dir=tmp_dir)
  let store_path = state.manager.openai_oauth_store_path()

  // 1. Before start_services attaches a task group, login_start rejects cleanly
  //    without wedging `active_session`.
  let unstarted : Result[@protocol.OpenAIOAuthStatusPayload, Error] = Ok(
    openai_auth_login_start(state),
  ) catch {
    err => Err(err)
  }
  assert_true(unstarted is Err(_))
  assert_true(state.openai_auth.active_session is None)

  // 2. Corrupted cache read error is reported for that status call without
  //    permanently latching `ctrl.models_error` once the cache recovers.
  @openai_oauth.save_credentials(path=store_path, {
    access_token: "tok",
    refresh_token: "rt",
    expires_at_ms: 9_999_999_999_999L,
    account_id: "acct-wb-1",
    email: Some("wb@example.com"),
    plan_type: Some("pro"),
  })
  @fs.write_text(
    "\{store_path}.models.json",
    "{not valid json",
    create_mode=CreateOrTruncate,
  )
  let broken = openai_auth_status_payload(state, schedule_refresh=false)
  assert_true(broken.signed_in)
  assert_true(broken.models_error is Some(_))
  assert_true(state.openai_auth.models_error is None)

  let valid_catalog : Json = {
    "models": [
      {
        "slug": "gpt-6.2-sol",
        "display_name": "GPT-6.2-Sol",
        "context_window": 500000,
        "visibility": "list",
        "priority": 1,
        "input_modalities": ["text", "image"],
      },
    ],
  }
  @fs.write_text(
    "\{store_path}.models.json",
    valid_catalog.stringify(),
    create_mode=CreateOrTruncate,
  )
  let recovered = openai_auth_status_payload(state, schedule_refresh=false)
  assert_true(recovered.models_error is None)
  assert_eq(recovered.models.length(), 1)
  assert_eq(recovered.models[0].slug, "gpt-6.2-sol")

  // Explicit refresh errors survive status reads even when stale cached models exist.
  state.openai_auth.models_error = Some("temporary refresh failure")
  let with_refresh_err = openai_auth_status_payload(
    state,
    schedule_refresh=false,
  )
  assert_eq(with_refresh_err.models_error, Some("temporary refresh failure"))
  assert_eq(with_refresh_err.models.length(), 1)
  state.openai_auth.models_error = None

  // 3. With a task group attached, login_start -> login_cancel and logout
  //    cleanly stop tasks and clear credentials + cached models.
  @async.with_task_group(group => {
    state.openai_auth.attach(group)
    let started = openai_auth_login_start(state, local_browser=false)
    assert_true(started.login_in_progress)
    assert_true(started.authorize_url is Some(_))

    let cancelled = openai_auth_login_cancel(state)
    assert_false(cancelled.login_in_progress)
    assert_true(cancelled.authorize_url is None)
    assert_true(state.openai_auth.active_session is None)

    let signed_out = openai_auth_logout(state)
    assert_false(signed_out.signed_in)
    assert_true(signed_out.models.is_empty())
    assert_true(signed_out.models_error is None)
  })
}
