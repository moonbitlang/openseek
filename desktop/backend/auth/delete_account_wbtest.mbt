///|
async test "delete_account handles 202, 401, 403 reauth, 503 busy/unavailable, and account mismatch" {
  let dir : @pathx.Path = Path(@fs.tmpdir(prefix="openseek-delete-account-"))
  defer (@fs.remove(dir.to_string(), recursive=true) catch { _ => () })
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let origin = "http://127.0.0.1:\{server.local_addr().port}"
  let responses : Array[
    (Int32, String, Map[@http.CaseInsensitiveString, String], String),
  ] = [
    (
      403,
      "Forbidden",
      { "Content-Type": "application/json" },
      "{\"error\":\"reauthentication_required\"}",
    ),
    (
      503,
      "Service Unavailable",
      { "Content-Type": "application/json", "Retry-After": "1" },
      "{\"error\":\"account_busy\"}",
    ),
    (
      503,
      "Service Unavailable",
      { "Content-Type": "application/json" },
      "{\"error\":\"account deletion unavailable\"}",
    ),
    (
      202,
      "Accepted",
      { "Content-Type": "application/json" },
      "{\"status\":\"deleting\"}",
    ),
    (401, "Unauthorized", Map([]), ""),
  ]
  let received : Array[(String, String?)] = []
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      for entry in responses {
        let (code, reason, headers, payload) = entry
        let conn = server.accept()
        defer conn.close()
        let req = conn.read_request()
        received.push((req.path, req.headers.get("authorization")))
        let extra = headers.copy()
        extra["Content-Length"] = @utf8.encode(payload).length().to_string()
        extra["Connection"] = "close"
        conn.send_response(code, reason, extra_headers=extra)
        conn.text.write(payload)
        conn.end_response()
      }
    })
    let persisted_session : AuthSession = {
      server_url: AccountOrigin,
      account: {
        token: "ts_delete_token",
        user: { user_id: "123", login: "octocat", avatar_url: "", },
      },
      device: Some({ token: "odt_dev", id: "d_1", name: "My Mac", }),
    }
    let session : AuthSession = { ..persisted_session, server_url: origin, }
    save_session_file(dir, persisted_session)
    assert_true(load_session_file(dir) is Some(_))
    let store = {
      ..AuthStore::empty(),
      runtime_dir: Some(dir),
      session: Some(session),
      connected: true,
    }

    // Wrong expected user_id refuses before contacting the server.
    assert_true(store.delete_account(expected_user_id="999") is Failed(_))
    assert_eq(received.length(), 0)
    assert_true(store.signed_in())

    // 403 reauthentication_required keeps the session and device intact.
    @debug.assert_eq(
      store.delete_account(expected_user_id="123"),
      ReauthenticationRequired,
    )
    assert_true(store.signed_in())
    assert_true(store.connected)

    // 503 account_busy keeps the session and forwards Retry-After.
    @debug.assert_eq(
      store.delete_account(expected_user_id="123"),
      Busy(retry_after_seconds=Some(1)),
    )
    assert_true(store.signed_in())

    // 503 unavailable keeps the session.
    @debug.assert_eq(store.delete_account(expected_user_id="123"), Unavailable)
    assert_true(store.signed_in())

    // 202 clears local credentials, auth.json, and stops the connector.
    @debug.assert_eq(
      store.delete_account(expected_user_id="123"),
      Deleting(cleanup_error=None),
    )
    assert_false(store.signed_in())
    assert_false(store.connected)
    assert_true(store.desired_connector() is None)
    assert_true(load_session_file(dir) is None)

    // 401 expires the stale credential.
    store.session = Some(session)
    save_session_file(dir, persisted_session)
    assert_true(load_session_file(dir) is Some(_))
    @debug.assert_eq(
      store.delete_account(expected_user_id="123"),
      Unauthorized(cleanup_error=None),
    )
    assert_false(store.signed_in())
    assert_true(load_session_file(dir) is None)

    assert_eq(received.length(), 5)
    for call in received {
      assert_eq(call.0, "/v2/auth/account")
      assert_eq(call.1, Some("Bearer ts_delete_token"))
    }
  })
}

///|
async test "delete_account preserves 202 and 401 outcomes when local cleanup fails" {
  let dir : @pathx.Path = Path(
    @fs.tmpdir(prefix="openseek-delete-cleanup-fail-"),
  )
  defer (@fs.remove(dir.to_string(), recursive=true) catch { _ => () })
  // Blocking auth.json with a directory makes delete_session_file fail.
  @fs.mkdir(auth_file(dir).to_string(), permission=0o700)
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let origin = "http://127.0.0.1:\{server.local_addr().port}"
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      let replies : Array[(Int32, String, String)] = [
        (202, "Accepted", "{\"status\":\"deleting\"}"),
        (401, "Unauthorized", ""),
      ]
      for reply in replies {
        let (code, reason, payload) = reply
        let conn = server.accept()
        defer conn.close()
        ignore(conn.read_request())
        conn.send_response(code, reason, extra_headers={
          "Content-Type": "application/json",
          "Content-Length": payload.length().to_string(),
          "Connection": "close",
        })
        conn.text.write(payload)
        conn.end_response()
      }
    })
    let session : AuthSession = {
      server_url: origin,
      account: {
        token: "ts_cleanup_fail",
        user: { user_id: "123", login: "octocat", avatar_url: "", },
      },
      device: None,
    }
    let store = {
      ..AuthStore::empty(),
      runtime_dir: Some(dir),
      session: Some(session),
      connected: true,
    }
    assert_true(
      store.delete_account(expected_user_id="123")
      is Deleting(cleanup_error=Some(_)),
    )
    assert_false(store.signed_in())
    assert_false(store.connected)

    store.session = Some(session)
    store.connected = true
    assert_true(
      store.delete_account(expected_user_id="123")
      is Unauthorized(cleanup_error=Some(_)),
    )
    assert_false(store.signed_in())
    assert_false(store.connected)
  })
}
