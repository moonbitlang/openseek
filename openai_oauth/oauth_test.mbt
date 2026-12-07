///|
fn make_test_jwt(
  account_id : String,
  email~ : String,
  plan_type~ : String,
) -> String {
  fn b64url(text : String) -> String {
    let encoded = @base64.encode(@utf8.encode(text), padding=false)
    let out = StringBuilder()
    for ch in encoded {
      out.write_char(
        match ch {
          '+' => '-'
          '/' => '_'
          ch => ch
        },
      )
    }
    out.to_string()
  }

  let auth_claim : Map[String, Json] = {
    "chatgpt_account_id": Json(account_id),
    "chatgpt_plan_type": Json(plan_type),
  }
  let payload : Map[String, Json] = {
    "https://api.openai.com/auth": Json::object(auth_claim),
    "email": Json(email),
  }
  let header = b64url("{\"alg\":\"RS256\",\"typ\":\"JWT\"}")
  let body = b64url(Json::object(payload).stringify())
  "\{header}.\{body}.sig"
}

///|
test "pkce challenge, authorize url, callback parsing, and jwt claims" {
  // RFC 7636 Appendix B test vector.
  let challenge = @openai_oauth.pkce_challenge(
    "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk",
  )
  assert_eq(challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")

  let (verifier, generated_challenge, state) = @openai_oauth.generate_pkce()
  assert_eq(@openai_oauth.pkce_challenge(verifier), generated_challenge)
  assert_eq(state.length(), 32)

  let url = @openai_oauth.build_authorize_url(
    challenge=generated_challenge,
    state~,
  )
  assert_true(url.has_prefix("https://auth.openai.com/oauth/authorize?"))
  assert_true(url.contains("code_challenge_method=S256"))
  assert_true(url.contains("codex_cli_simplified_flow=true"))
  assert_true(url.contains("id_token_add_organizations=true"))
  assert_true(url.contains("originator=codex_cli_rs"))
  assert_true(url.contains("state=\{state}"))

  assert_eq(
    @openai_oauth.parse_callback_target(
      "/auth/callback?code=abc123&state=\{state}",
      expected_state=state,
    ),
    Granted("abc123"),
  )
  assert_true(
    @openai_oauth.parse_callback_target(
      "/auth/callback?code=abc123&state=wrong",
      expected_state=state,
    )
    is Invalid(_),
  )
  assert_eq(
    @openai_oauth.parse_callback_target(
      "/auth/callback?error=access_denied&error_description=User+declined&state=\{state}",
      expected_state=state,
    ),
    Denied("access_denied: User declined"),
  )
  assert_eq(
    @openai_oauth.parse_manual_input(
      "http://localhost:1455/auth/callback?code=man-1&state=\{state}",
      expected_state=state,
    ),
    Granted("man-1"),
  )
  assert_eq(
    @openai_oauth.parse_manual_input("raw-code#\{state}", expected_state=state),
    Granted("raw-code"),
  )
  assert_eq(
    @openai_oauth.parse_manual_input("bare-code-42", expected_state=state),
    Granted("bare-code-42"),
  )
  assert_true(
    @openai_oauth.parse_manual_input(
      "http://localhost:1455/auth/callback?code=man-1&state=bad",
      expected_state=state,
    )
    is Invalid(_),
  )
  // URL / query forms must include matching state and expected callback path.
  assert_true(
    @openai_oauth.parse_manual_input(
      "http://localhost:1455/auth/callback?code=man-1",
      expected_state=state,
    )
    is Invalid(_),
  )
  assert_true(
    @openai_oauth.parse_manual_input(
      "http://localhost:1455/other?code=man-1&state=\{state}",
      expected_state=state,
    )
    is Invalid(_),
  )
  assert_eq(
    @openai_oauth.parse_manual_input(
      "code=man-2&state=\{state}#ignored",
      expected_state=state,
    ),
    Granted("man-2"),
  )
  assert_true(
    @openai_oauth.parse_manual_input("code=man-2", expected_state=state)
    is Invalid(_),
  )
  assert_true(
    @openai_oauth.parse_manual_input("raw-code#", expected_state=state)
    is Invalid(_),
  )
  assert_true(
    @openai_oauth.parse_manual_input(
      "http://localhost:1455/auth/callback",
      expected_state=state,
    )
    is Invalid(_),
  )
  assert_true(
    @openai_oauth.parse_manual_input("state=wrong", expected_state=state)
    is Invalid(_),
  )

  let jwt = make_test_jwt("acct-123", email="dev@example.com", plan_type="pro")
  let claims = @openai_oauth.parse_jwt_claims(jwt)
  assert_eq(claims.account_id, "acct-123")
  assert_eq(claims.email, Some("dev@example.com"))
  assert_eq(claims.plan_type, Some("pro"))
}

///|
test "parse_models_catalog filters hidden models and orders by priority" {
  let payload : Json = {
    "models": [
      {
        "slug": "hidden-model",
        "display_name": "Hidden",
        "visibility": "hide",
        "priority": 1,
      },
      {
        "slug": "gpt-6.1-terra",
        "display_name": "GPT-6.1-Terra",
        "description": "Fast workhorse",
        "context_window": 400000,
        "visibility": "list",
        "priority": 20,
        "input_modalities": ["text"],
        "default_reasoning_level": "medium",
        "supported_reasoning_levels": [
          { "effort": "low" },
          { "effort": "medium" },
          { "effort": "high" },
        ],
      },
      {
        "slug": "gpt-6.2-sol",
        "display_name": "GPT-6.2-Sol",
        "description": "Flagship coding model",
        "context_window": 500000,
        "visibility": "list",
        "priority": 10,
        "input_modalities": ["text", "image"],
        "default_reasoning_level": "high",
        "supported_reasoning_levels": ["low", "medium", "high", "xhigh"],
      },
      { "slug": "none-model", "display_name": "None", "visibility": "none" },
    ],
  }
  let models = @openai_oauth.parse_models_catalog(payload)
  assert_eq(models.length(), 2)
  assert_eq(models[0].slug, "gpt-6.2-sol")
  assert_eq(models[0].display_name, "GPT-6.2-Sol")
  assert_eq(models[0].context_window, Some(500000))
  assert_true(models[0].supports_images)
  assert_eq(models[0].default_reasoning_level, Some("high"))
  assert_eq(models[0].supported_reasoning_levels, [
    "low", "medium", "high", "xhigh",
  ])
  assert_eq(models[1].slug, "gpt-6.1-terra")
  assert_false(models[1].supports_images)
  assert_eq(models[1].supported_reasoning_levels, ["low", "medium", "high"])
  assert_eq(@openai_oauth.default_model_slug(models), Some("gpt-6.2-sol"))
  assert_true(@openai_oauth.find_model(models, "gpt-6.1-terra") is Some(_))
  assert_true(@openai_oauth.find_model(models, "hidden-model") is None)
}

///|
async test "token exchange, locked refresh, models fetch with 401 retry, and login flows" {
  let tmp_dir = @fs.tmpdir(prefix="openseek-openai-oauth-test-")
  defer (@fs.remove(tmp_dir, recursive=true) catch { _ => () })
  let store_path = @path.Path(tmp_dir).join("openai-oauth.json").to_string()

  let initial_jwt = make_test_jwt(
    "acct-live",
    email="alice@example.com",
    plan_type="plus",
  )
  let refreshed_jwt = make_test_jwt(
    "acct-live",
    email="alice@example.com",
    plan_type="pro",
  )
  let refresh_calls = Ref(0)
  let models_calls = Ref(0)

  let server : @http.Server = Server(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let port = server.local_addr().port
  let base_url = "http://127.0.0.1:\{port}"

  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever((req, conn) => {
        if req.path == "/oauth/token" {
          let form = @utf8.decode_lossy(conn.read_all())
          let response : Json = if form.contains(
              "grant_type=authorization_code",
            ) {
            {
              "access_token": initial_jwt,
              "refresh_token": "rt-initial",
              "expires_in": 3600,
            }
          } else if form.contains("grant_type=refresh_token") {
            refresh_calls.val += 1
            {
              "access_token": refreshed_jwt,
              "refresh_token": "rt-rotated-\{refresh_calls.val}",
              "expires_in": 7200,
            }
          } else {
            { "error": "unsupported_grant_type" }
          }
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "application/json",
          })
          conn.text.write(response.stringify())
          conn.end_response()
        } else if req.path.has_prefix("/backend-api/codex/models") {
          models_calls.val += 1
          let auth = req.headers.get("authorization").unwrap_or("")
          let acct = req.headers.get("chatgpt-account-id").unwrap_or("")
          assert_eq(req.headers.get("originator"), Some("codex_cli_rs"))
          assert_eq(
            req.headers.get("user-agent"),
            Some("codex_cli_rs/\{@openai_oauth.DefaultClientVersion}"),
          )
          assert_eq(
            req.headers.get("version"),
            Some(@openai_oauth.DefaultClientVersion),
          )
          assert_true(
            req.path.contains(
              "client_version=\{@openai_oauth.DefaultClientVersion}",
            ),
          )
          if auth == "Bearer \{initial_jwt}" {
            // Force a 401 on the initial token to verify automatic refresh+retry.
            conn.send_response(401, "Unauthorized", extra_headers={
              "Content-Type": "application/json",
            })
            conn.text.write("{\"error\":{\"message\":\"token expired\"}}")
            conn.end_response()
          } else if auth == "Bearer \{refreshed_jwt}" && acct == "acct-live" {
            let catalog : Json = {
              "models": [
                {
                  "slug": "gpt-6.2-sol",
                  "display_name": "GPT-6.2-Sol",
                  "context_window": 500000,
                  "visibility": "list",
                  "input_modalities": ["text", "image"],
                },
                {
                  "slug": "secret-internal",
                  "display_name": "Secret",
                  "visibility": "hide",
                },
              ],
            }
            conn.send_response(200, "OK", extra_headers={
              "Content-Type": "application/json",
            })
            conn.text.write(catalog.stringify())
            conn.end_response()
          } else {
            conn.send_response(403, "Forbidden")
            conn.end_response()
          }
        } else {
          conn.send_response(404, "Not Found")
          conn.end_response()
        }
      })
    })

    let config : @openai_oauth.Config = {
      ..@openai_oauth.Config::default(),
      token_url: "\{base_url}/oauth/token",
      models_url: "\{base_url}/backend-api/codex/models",
    }

    // 1. Manual fallback login flow through LoginSession.
    let session = @openai_oauth.LoginSession::new(config~, store_path~)
    group.spawn_bg(() => {
      @async.sleep(20)
      session.submit_manual(
        "http://localhost:1455/auth/callback?code=code-1&state=\{session.state}",
      )
    })
    let logged_in = session.wait_and_complete(
      bind_loopback=false,
      timeout_ms=5000,
    )
    assert_eq(logged_in.access_token, initial_jwt)
    assert_eq(logged_in.account_id, "acct-live")
    assert_eq(logged_in.email, Some("alice@example.com"))
    assert_eq(logged_in.plan_type, Some("plus"))
    let debug_text = Debug::to_repr(logged_in).to_string()
    assert_false(debug_text.contains(initial_jwt))
    assert_false(debug_text.contains("rt-initial"))
    let st = @openai_oauth.status(path=store_path)
    assert_true(st.signed_in)
    assert_eq(st.account_id, Some("acct-live"))

    // 2. fetch_models hits 401 on initial_jwt, refreshes once, retries, and caches.
    let models = @openai_oauth.fetch_models(path=store_path, config~)
    assert_eq(models.length(), 1)
    assert_eq(models[0].slug, "gpt-6.2-sol")
    assert_eq(models[0].context_window, Some(500000))
    assert_eq(refresh_calls.val, 1)
    assert_eq(models_calls.val, 2)
    let cached = @openai_oauth.load_cached_models(path=store_path)
    assert_eq(cached, models)

    // 3. A second force_refresh with the already-rotated failed token reuses
    // the fresh credentials on disk without rotating again.
    let reused = @openai_oauth.resolve_valid_credentials(
      path=store_path,
      config~,
      force_refresh=true,
      failed_access_token=initial_jwt,
    )
    assert_eq(reused.access_token, refreshed_jwt)
    assert_eq(refresh_calls.val, 1)

    // 4. Sign out clears credentials AND cached models.
    @openai_oauth.clear_credentials(path=store_path)
    assert_false(@openai_oauth.status(path=store_path).signed_in)
    assert_eq(@openai_oauth.load_cached_models(path=store_path), [])

    // 5. Loopback callback flow through LoginSession on an ephemeral local port.
    let probe_server : @http.Server = Server(@socket.Addr::parse("127.0.0.1:0"))
    let loopback_port = probe_server.local_addr().port
    probe_server.close()
    let loopback_config : @openai_oauth.Config = {
      ..config,
      callback_port: loopback_port.to_int(),
      redirect_uri: "http://localhost:\{loopback_port}/auth/callback",
    }
    let loopback_session = @openai_oauth.LoginSession::new(
      config=loopback_config,
      store_path~,
    )
    let ready_queue : @async.Queue[Bool] = Queue(kind=Blocking(1))
    let idle_tcp_ref : Ref[@socket.Tcp?] = Ref(None)
    group.spawn_bg(() => {
      let listening = ready_queue.get()
      assert_true(listening)
      // Simulate a browser's speculative idle TCP preconnect alongside the callback.
      let idle_tcp = @socket.Tcp::connect(
        @socket.Addr::parse("127.0.0.1:\{loopback_port}"),
      )
      idle_tcp_ref.val = Some(idle_tcp)
      let (resp, body) = @http.get(
        "http://127.0.0.1:\{loopback_port}/auth/callback?code=loopback-1&state=\{loopback_session.state}",
      )
      assert_eq(resp.code, 200)
      assert_true(body.text().contains("Signed in to OpenAI"))
    })
    let loopback_creds = loopback_session.wait_and_complete(
      bind_loopback=true,
      timeout_ms=5000,
      on_ready=(_, listening) => {
        (ready_queue.try_put(listening) catch { _ => false }) |> ignore
      },
    )
    assert_eq(loopback_creds.access_token, initial_jwt)
    // Speculative idle peer socket must observe EOF (server closed it on cancellation).
    guard idle_tcp_ref.val is Some(idle_tcp) else {
      fail("expected speculative idle connection")
    }
    defer idle_tcp.close()
    let eof_bytes = @async.with_timeout(2000, () => idle_tcp.read_all())
    assert_eq(eof_bytes.length(), 0)
    @openai_oauth.clear_credentials(path=store_path)

    // 6. Cancellation aborts LoginSession promptly and prevents saving
    // credentials even if cancelled while exchange_code is in flight.
    let cancel_session = @openai_oauth.LoginSession::new(config~, store_path~)
    group.spawn_bg(() => {
      @async.sleep(20)
      cancel_session.cancel()
    })
    let cancelled : Result[@openai_oauth.Credentials, Error] = Ok(
      cancel_session.wait_and_complete(bind_loopback=false, timeout_ms=5000),
    ) catch {
      err => Err(err)
    }
    assert_true(cancelled is Err(_))
    assert_false(@openai_oauth.status(path=store_path).signed_in)

    // 7. Duplicate submit_manual is rejected immediately by single-submit latch.
    let dup_session = @openai_oauth.LoginSession::new(config~, store_path~)
    dup_session.submit_manual(
      "http://localhost:1455/auth/callback?code=code-1&state=\{dup_session.state}",
    )
    let second_submit : Result[Unit, Error] = Ok(
      dup_session.submit_manual(
        "http://localhost:1455/auth/callback?code=code-2&state=\{dup_session.state}",
      ),
    ) catch {
      err => Err(err)
    }
    assert_true(second_submit is Err(_))
  })
}

///|
async test "cancel during exchange and logout during fetch_models leave no resurrected files" {
  let root = "/tmp/openseek-openai-oauth-race-\{@env.now()}"
  @fs.mkdir(root, permission=0o700, recursive=true, allow_existing=true)
  defer (@fs.remove(root, recursive=true, allow_missing=true) catch { _ => () })
  let store_path = "\{root}/openai-oauth.json"
  let jwt = make_test_jwt(
    "acct-race",
    email="race@example.com",
    plan_type="pro",
  )
  let exchange_entered : @async.Queue[Unit] = Queue(kind=Blocking(1))
  let models_entered : @async.Queue[Unit] = Queue(kind=Blocking(1))
  let release_exchange : @async.Queue[Unit] = Queue(kind=Blocking(1))
  let release_models : @async.Queue[Unit] = Queue(kind=Blocking(1))

  let server : @http.Server = Server(@socket.Addr::parse("127.0.0.1:0"))
  let base_url = "http://127.0.0.1:\{server.local_addr().port}"

  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever((req, conn) => {
        if req.path == "/oauth/token" {
          ignore(exchange_entered.try_put(()) catch { _ => false })
          release_exchange.get()
          let payload : Json = {
            "access_token": Json(jwt),
            "refresh_token": "rt-race",
            "expires_in": 3600,
          }
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "application/json",
          })
          conn.text.write(payload.stringify())
          conn.end_response()
        } else if req.path.has_prefix("/backend-api/codex/models") {
          ignore(models_entered.try_put(()) catch { _ => false })
          release_models.get()
          let payload : Json = {
            "models": [{ "slug": "gpt-6.2-sol", "display_name": "GPT-6.2 Sol" }],
          }
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "application/json",
          })
          conn.text.write(payload.stringify())
          conn.end_response()
        } else {
          conn.send_response(404, "Not Found")
          conn.end_response()
        }
      })
    })
    let config : @openai_oauth.Config = {
      ..@openai_oauth.Config::default(),
      token_url: "\{base_url}/oauth/token",
      models_url: "\{base_url}/backend-api/codex/models",
    }

    // 1. Cancel while exchange_code is in flight -> no credentials written.
    let session = @openai_oauth.LoginSession::new(config~, store_path~)
    session.submit_manual(
      "http://localhost:1455/auth/callback?code=c1&state=\{session.state}",
    )
    group.spawn_bg(() => {
      exchange_entered.get()
      session.cancel()
      ignore(release_exchange.try_put(()) catch { _ => false })
    })
    let login_result : Result[@openai_oauth.Credentials, Error] = Ok(
      session.wait_and_complete(bind_loopback=false, timeout_ms=5000),
    ) catch {
      err => Err(err)
    }
    assert_true(login_result is Err(_))
    assert_false(@openai_oauth.status(path=store_path).signed_in)

    // 2. Logout while fetch_models is in flight -> no orphaned models cache.
    @openai_oauth.save_credentials(path=store_path, {
      access_token: jwt,
      refresh_token: "rt-race",
      expires_at_ms: @env.now().reinterpret_as_int64() + 3_600_000L,
      account_id: "acct-race",
      email: Some("race@example.com"),
      plan_type: Some("pro"),
    })
    group.spawn_bg(() => {
      models_entered.get()
      @openai_oauth.clear_credentials(path=store_path)
      ignore(release_models.try_put(()) catch { _ => false })
    })
    let fetch_result : Result[Array[@openai_oauth.ModelInfo], Error] = Ok(
      @openai_oauth.fetch_models(path=store_path, config~),
    ) catch {
      err => Err(err)
    }
    assert_true(fetch_result is Err(_))
    assert_false(@openai_oauth.status(path=store_path).signed_in)
    assert_eq(@openai_oauth.load_cached_models(path=store_path), [])

    // 3. Switching accounts without signing out clears the old account's cached models.
    @openai_oauth.save_credentials(path=store_path, {
      access_token: jwt,
      refresh_token: "rt-acct-a",
      expires_at_ms: @env.now().reinterpret_as_int64() + 3_600_000L,
      account_id: "acct-a",
      email: Some("a@example.com"),
      plan_type: Some("pro"),
    })
    @fs.write_text(
      store_path + ".models.json",
      "{\"version\":1,\"models\":[{\"slug\":\"acct-a-model\",\"display_name\":\"A\"}]}",
      create_mode=CreateOrTruncate,
    )
    assert_eq(@openai_oauth.load_cached_models(path=store_path).length(), 1)
    @openai_oauth.save_credentials(path=store_path, {
      access_token: jwt,
      refresh_token: "rt-acct-b",
      expires_at_ms: @env.now().reinterpret_as_int64() + 3_600_000L,
      account_id: "acct-b",
      email: Some("b@example.com"),
      plan_type: Some("plus"),
    })
    assert_eq(@openai_oauth.load_cached_models(path=store_path), [])
  })
}
