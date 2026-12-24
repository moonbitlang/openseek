///|
async test "browser grant generation is minted on login, distinct on re-login, and preserved across refresh" {
  let original = @env.get_env_var("OPENSEEK_OAUTH_DIR")
  let dir = @fs.tmpdir(prefix="openseek-oauth-gen-wbtest-")
  @env.set_env_var("OPENSEEK_OAUTH_DIR", dir)
  defer {
    if original is Some(value) {
      @env.set_env_var("OPENSEEK_OAUTH_DIR", value)
    } else {
      @env.unset_env_var("OPENSEEK_OAUTH_DIR")
    }
    @fs.remove(dir, recursive=true, allow_missing=true)
  }
  // 1. Test local generation() on expired browser grant with refresh_token
  //    and distinct generation on re-login.
  let decoded = @config.decode({
    "mcpServers": {
      "gh": {
        "url": "https://auth.example.com/mcp",
        "oauth": {
          "grantType": "authorization_code",
          "issuer": "https://auth.example.com",
          "scopes": "read",
        },
      },
    },
  })
  guard decoded is [Http(url=https_resource, oauth=Some(https_cfg), ..)] else {
    fail("expected oauth http config")
  }
  let past = @env.now().to_double() - 10_000.0
  let saved_token : Token = {
    record: {
      access_token: "initial",
      expires_at: Some(past),
      refresh_at: Some(past),
      generation: None,
    },
    browser: Some({
      client_id: "cid",
      endpoint: "https://auth.example.com/token",
      refresh_token: Some("rt-0"),
    }),
  }
  CredentialCommit(https_cfg, resource=https_resource).save(saved_token)
  guard generation(https_resource, https_cfg) is Some(gen1) else {
    fail("expected generation for refreshable expired browser grant")
  }
  disconnect(https_resource, https_cfg)
  assert_eq(generation(https_resource, https_cfg), None)
  CredentialCommit(https_cfg, resource=https_resource).save(saved_token)
  guard generation(https_resource, https_cfg) is Some(gen2) else {
    fail("expected generation after re-login")
  }
  assert_false(gen1 == gen2)

  // 2. Test real HTTP refresh preserves the existing generation.
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let mut refreshes = 0
    group.spawn_bg(no_wait=true, allow_failure=true) <| () => {
      server.run_forever((_request, conn) => {
        let _ = conn.text.read_all()
        refreshes += 1
        let reply : Json = {
          "access_token": "refreshed-\{refreshes}",
          "token_type": "bearer",
          "expires_in": 3600,
          "refresh_token": "rt-\{refreshes}",
        }
        conn.send_response(200, "OK", extra_headers={
          "Content-Type": "application/json",
        })
        conn.text.write(reply.stringify())
      })
    }
    let issuer = "http://127.0.0.1:\{server.local_addr().port}"
    let resource = "\{issuer}/mcp"
    let path = "\{dir}/refresh-preserve.json"
    let initial : StoredToken = {
      access_token: "initial",
      expires_at: Some(past),
      refresh_at: Some(past),
      generation: Some("gen-original-1234"),
    }
    write_credential(
      path,
      initial.encode(browser={
        client_id: "cid",
        endpoint: "\{issuer}/token",
        refresh_token: Some("rt-0"),
      }),
    )
    assert_eq(
      refresh_browser_token(path, resource, issuer),
      Some({
        access_token: "refreshed-1",
        generation: Some("gen-original-1234"),
      }),
    )
    assert_eq(refreshes, 1)
    guard read_credential(path) is Some(persisted) else {
      fail("expected refreshed credential on disk")
    }
    assert_eq(
      StoredToken::decode(persisted).generation,
      Some("gen-original-1234"),
    )
  }
}
