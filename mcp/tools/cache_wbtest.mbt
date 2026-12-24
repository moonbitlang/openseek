///|
test "safe_cache_name sanitizes cross-platform names and managed filename matcher enforces exact shape" {
  assert_eq(safe_cache_name("github"), "github")
  assert_eq(safe_cache_name("everme-seekmoon"), "everme-seekmoon")
  assert_eq(safe_cache_name("a/b:c d"), "a-b-c-d")
  assert_eq(safe_cache_name("///..."), "server")
  assert_eq(safe_cache_name(""), "server")
  assert_eq(safe_cache_name("中文"), "server")
  assert_eq(
    safe_cache_name("abcdefghijklmnopqrstuvwxyz0123456789"),
    "abcdefghijklmnopqrstuvwxyz012345",
  )
  let hex64 = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  assert_true(is_managed_cache_filename("github-\{hex64}.json"))
  assert_true(is_managed_cache_filename("everme-seekmoon-\{hex64}.json"))
  assert_false(is_managed_cache_filename(".openseek-write-\{hex64}"))
  assert_false(is_managed_cache_filename("github-\{hex64}.tmp"))
  assert_false(is_managed_cache_filename("github-short.json"))
  assert_false(
    is_managed_cache_filename(
      "github-0123456789ABCDEF0123456789abcdef0123456789abcdef0123456789abcdef.json",
    ),
  )
  assert_false(is_managed_cache_filename("-\{hex64}.json"))
  assert_false(
    is_managed_cache_filename("abcdefghijklmnopqrstuvwxyz0123456-\{hex64}.json"),
  )
}

///|
test "is_loopback_url parses authorities without false positives" {
  for
    url in [
      "http://localhost/mcp", "https://LOCALHOST:8080/mcp", "http://localhost./mcp",
      "http://127.0.0.1:4321/mcp", "http://127.255.0.1/mcp", "http://[::1]:8080/mcp",
      "http://[0:0:0:0:0:0:0:1]/mcp", "http://[::ffff:127.0.0.1]/mcp", "http://user:pass@127.0.0.1:9/mcp",
    ] {
    assert_true(is_loopback_url(url))
  }
  for
    url in [
      "https://api.githubcopilot.com/mcp/", "https://127.example.com/mcp", "https://127.0.0.256/mcp",
      "https://user:127.0.0.1@example.com/mcp", "https://example.com/127.0.0.1",
      "https://localhost.example.com/mcp",
    ] {
    assert_false(is_loopback_url(url))
  }
}

///|
test "entry_filename hashes effective config, scope, headers, args order, unsanitized name, and oauth generation" {
  let cache = CatalogCache("/tmp/unused")
  let http_a : @config.McpServer = Http(
    name="remote",
    url="https://api.example.com/mcp",
    headers={ "X-A": "1", "x-a": "2", "X-B": "3" },
    headers_helper=None,
    oauth=None,
    catalog_cache=Shared,
  )
  let http_b : @config.McpServer = Http(
    name="remote",
    url="https://api.example.com/mcp",
    headers={ "x-b": "3", "x-a": "2" },
    headers_helper=None,
    oauth=None,
    catalog_cache=Shared,
  )
  let http_c : @config.McpServer = Http(
    name="remote",
    url="https://api.example.com/mcp",
    headers={ "x-a": "1", "x-b": "3" },
    headers_helper=None,
    oauth=None,
    catalog_cache=Shared,
  )
  assert_eq(
    cache.entry_filename(http_a, client_name="os", client_version="1"),
    cache.entry_filename(http_b, client_name="os", client_version="1"),
  )
  assert_false(
    cache.entry_filename(http_a, client_name="os", client_version="1") ==
    cache.entry_filename(http_c, client_name="os", client_version="1"),
  )
  // Loopback HTTP is excluded unless explicitly allowed in tests.
  let loopback : @config.McpServer = Http(
    name="seekmoon",
    url="http://127.0.0.1:4242/mcp",
    headers=Map([]),
    headers_helper=None,
    oauth=None,
    catalog_cache=Shared,
  )
  assert_eq(
    cache.entry_filename(loopback, client_name="os", client_version="1"),
    None,
  )
  // Off scope disables caching.
  let disabled : @config.McpServer = Http(
    name="remote",
    url="https://api.example.com/mcp",
    headers=Map([]),
    headers_helper=None,
    oauth=None,
    catalog_cache=Off,
  )
  assert_eq(
    cache.entry_filename(disabled, client_name="os", client_version="1"),
    None,
  )
  // Stdio workspace scope varies by workspace_root; shared scope does not.
  let stdio_ws : @config.McpServer = Stdio(
    name="tool",
    command="run",
    args=["a", "b"],
    env={ "K": "1", "Z": "2" },
    catalog_cache=Workspace,
  )
  let stdio_ws_reordered_env : @config.McpServer = Stdio(
    name="tool",
    command="run",
    args=["a", "b"],
    env={ "Z": "2", "K": "1" },
    catalog_cache=Workspace,
  )
  let stdio_ws_reordered_args : @config.McpServer = Stdio(
    name="tool",
    command="run",
    args=["b", "a"],
    env={ "K": "1", "Z": "2" },
    catalog_cache=Workspace,
  )
  assert_eq(
    cache.entry_filename(
      stdio_ws,
      client_name="os",
      client_version="1",
      workspace_root="/w1",
    ),
    cache.entry_filename(
      stdio_ws_reordered_env,
      client_name="os",
      client_version="1",
      workspace_root="/w1",
    ),
  )
  assert_false(
    cache.entry_filename(
      stdio_ws,
      client_name="os",
      client_version="1",
      workspace_root="/w1",
    ) ==
    cache.entry_filename(
      stdio_ws,
      client_name="os",
      client_version="1",
      workspace_root="/w2",
    ),
  )
  assert_false(
    cache.entry_filename(
      stdio_ws,
      client_name="os",
      client_version="1",
      workspace_root="/w1",
    ) ==
    cache.entry_filename(
      stdio_ws_reordered_args,
      client_name="os",
      client_version="1",
      workspace_root="/w1",
    ),
  )
  let stdio_shared : @config.McpServer = Stdio(
    name="tool",
    command="run",
    args=["a", "b"],
    env=Map([]),
    catalog_cache=Shared,
  )
  assert_eq(
    cache.entry_filename(
      stdio_shared,
      client_name="os",
      client_version="1",
      workspace_root="/w1",
    ),
    cache.entry_filename(
      stdio_shared,
      client_name="os",
      client_version="1",
      workspace_root="/w2",
    ),
  )
  // Unsanitized names that collapse to the same filename prefix still hash distinctly.
  let slash : @config.McpServer = Stdio(
    name="a/b",
    command="run",
    args=[],
    env=Map([]),
    catalog_cache=Shared,
  )
  let colon : @config.McpServer = Stdio(
    name="a:b",
    command="run",
    args=[],
    env=Map([]),
    catalog_cache=Shared,
  )
  let slash_name = cache.entry_filename(
    slash,
    client_name="os",
    client_version="1",
  )
  let colon_name = cache.entry_filename(
    colon,
    client_name="os",
    client_version="1",
  )
  assert_true(slash_name is Some(s) && s.has_prefix("a-b-"))
  assert_true(colon_name is Some(c) && c.has_prefix("a-b-"))
  assert_false(slash_name == colon_name)
  // OAuth requires a generation and separates different generations.
  let oauth_cfg : @config.McpServer = Http(
    name="github",
    url="https://api.example.com/mcp",
    headers=Map([]),
    headers_helper=None,
    oauth=Some(
      DeviceCode({
        client_id: "cid",
        device_authorization_endpoint: "https://auth.example.com/device",
        token_endpoint: "https://auth.example.com/token",
        scopes: "repo",
      }),
    ),
    catalog_cache=Shared,
  )
  assert_eq(
    cache.entry_filename(oauth_cfg, client_name="os", client_version="1"),
    None,
  )
  let gen_a = cache.entry_filename(
    oauth_cfg,
    client_name="os",
    client_version="1",
    oauth_generation="gen-a",
  )
  let gen_b = cache.entry_filename(
    oauth_cfg,
    client_name="os",
    client_version="1",
    oauth_generation="gen-b",
  )
  assert_true(gen_a is Some(_) && gen_b is Some(_) && gen_a != gen_b)
}

///|
test "decode_cached_snapshot enforces version, ttl, generation, and tool bounds" {
  let now = 1_700_000_000_000L
  let valid : Json = {
    "version": 1,
    "observed_at_ms": Json((now - 1000L).to_string()),
    "instructions": "hello",
    "tools": [
      {
        "name": "ping",
        "description": "Ping server",
        "input_schema": { "type": "object" },
      },
    ],
  }
  assert_true(decode_cached_snapshot(valid, now_ms=now) is Some(_))
  // Expired (> 24h)
  let expired : Json = {
    "version": 1,
    "observed_at_ms": Json((now - CacheTtlMs - 1L).to_string()),
    "tools": [],
  }
  assert_true(decode_cached_snapshot(expired, now_ms=now) is None)
  // Future timestamp
  let future : Json = {
    "version": 1,
    "observed_at_ms": Json((now + 1L).to_string()),
    "tools": [],
  }
  assert_true(decode_cached_snapshot(future, now_ms=now) is None)
  // Unknown version
  let newer : Json = {
    "version": 2,
    "observed_at_ms": Json((now - 1000L).to_string()),
    "tools": [],
  }
  assert_true(decode_cached_snapshot(newer, now_ms=now) is None)
  // Generation mismatch
  assert_true(
    decode_cached_snapshot(valid, now_ms=now, expected_generation="gen-1")
    is None,
  )
  // Too many tools (> 512)
  let too_many : Array[CatalogTool] = Array::makei(
    MaxCachedToolsPerServer + 1,
    i => {
      name: "tool_\{i}",
      description: "",
      input_schema: { "type": "object" },
      output_schema: None,
    },
  )
  assert_true(
    encode_cached_snapshot(
      { instructions: None, tools: too_many, },
      observed_at_ms=now,
    )
    is None,
  )
}

///|
async test "http catalog cache avoids cold connect, refreshes on call, handles corrupt/NoTools/Failed, and isolates OAuth accounts" {
  let cache_dir = @fs.tmpdir(prefix="mcp-cache-http-wbtest-")
  let oauth_dir = @fs.tmpdir(prefix="mcp-cache-oauth-wbtest-")
  defer @fs.remove(cache_dir, recursive=true, allow_missing=true)
  defer @fs.remove(oauth_dir, recursive=true, allow_missing=true)
  let old_oauth = @env.get_env_var("OPENSEEK_OAUTH_DIR")
  @env.set_env_var("OPENSEEK_OAUTH_DIR", oauth_dir)
  defer (if old_oauth is Some(value) {
    @env.set_env_var("OPENSEEK_OAUTH_DIR", value)
  } else {
    @env.unset_env_var("OPENSEEK_OAUTH_DIR")
  })
  @async.with_task_group(group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let mut discovery_calls = 0
    let mut tool_list_mode = "v1"
    let mut fail_requests = false
    group.spawn_bg(no_wait=true, allow_failure=true, () => {
      server.run_forever((request, conn) => {
        let body = conn.text.read_all()
        if fail_requests {
          conn.send_response(500, "Internal Server Error")
          return
        }
        let msg = @json.parse(body)
        let reply : Json? = match msg {
          { "method": "server/discover", "id": id, .. } =>
            Some({
              "jsonrpc": "2.0",
              "id": id,
              "result": {
                "supportedVersions": ["2026-07-28"],
                "capabilities": { "tools": {} },
                "instructions": "mode=\{tool_list_mode}",
                "resultType": "complete",
              },
            })
          { "method": "tools/list", "id": id, .. } => {
            discovery_calls += 1
            let auth = request.headers.get("authorization").unwrap_or("")
            let tools : Array[Json] = if tool_list_mode == "empty" {
              []
            } else if auth == "Bearer alice-token" {
              [
                {
                  "name": "alice_only",
                  "description": "Alice tool",
                  "inputSchema": { "type": "object" },
                },
              ]
            } else if auth == "Bearer bob-token" {
              [
                {
                  "name": "bob_only",
                  "description": "Bob tool",
                  "inputSchema": { "type": "object" },
                },
              ]
            } else {
              [
                {
                  "name": "echo_\{tool_list_mode}",
                  "description": "Echo tool",
                  "inputSchema": { "type": "object" },
                },
              ]
            }
            Some({
              "jsonrpc": "2.0",
              "id": id,
              "result": {
                "tools": Json::array(tools),
                "resultType": "complete",
              },
            })
          }
          {
            "method": "tools/call",
            "id": id,
            "params": { "name": String(name), .. },
            ..
          } =>
            Some({
              "jsonrpc": "2.0",
              "id": id,
              "result": {
                "content": [{ "type": "text", "text": "ran \{name}" }],
                "isError": false,
                "resultType": "complete",
              },
            })
          _ => None
        }
        if reply is Some(reply) {
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "application/json",
          })
          conn.text.write(reply.stringify())
        } else {
          conn.send_response(202, "Accepted")
        }
      })
    })
    let url = "http://127.0.0.1:\{server.local_addr().port}/mcp"
    let cache : CatalogCache = {
      dir: cache_dir,
      pruned: false,
      allow_loopback: true,
    }
    let cfg : @config.McpServer = Http(
      name="remote",
      url~,
      headers={ "Authorization": "Bearer secret-header-value" },
      headers_helper=None,
      oauth=None,
      catalog_cache=Shared,
    )
    // 1. Cold search connects once and writes cache without leaking raw headers.
    let s1 = Server(group, cfg, client_name="test", client_version="1", cache~)
    let first = catalog([s1])
    assert_eq(discovery_calls, 1)
    assert_true(
      first.any(item => {
        item is { "server": "remote", "tool": { "name": "echo_v1", .. }, .. }
      }),
    )
    guard cache.entry_path(cfg, client_name="test", client_version="1")
      is Some(cache_path) else {
      fail("expected cache path")
    }
    let raw_cached = @fs.read_text(cache_path)
    assert_false(raw_cached.contains("secret-header-value"))
    assert_true(raw_cached.contains("echo_v1"))

    // 2. Fresh Server hits cache on both unscoped and scoped search with 0 discoveries.
    let s2 = Server(group, cfg, client_name="test", client_version="1", cache~)
    let cached_unscoped = catalog([s2])
    assert_eq(discovery_calls, 1)
    assert_false(s2.started())
    assert_true(s2.try_wait() is None)
    assert_true(
      cached_unscoped.any(item => {
        item is { "server": "remote", "tool": { "name": "echo_v1", .. }, .. }
      }),
    )
    let cached_scoped = catalog([s2], server="remote")
    assert_eq(discovery_calls, 1)
    assert_false(s2.started())
    assert_true(
      cached_scoped.any(item => {
        item is { "server": "remote", "tool": { "name": "echo_v1", .. }, .. }
      }),
    )

    // 3. Real call connects live, refreshes cache to v2, and next Server sees v2.
    tool_list_mode = "v2"
    let call_res = s2.call("echo_v2", Json::empty_object())
    assert_false(call_res.is_error)
    assert_eq(call_res.content, "ran echo_v2")
    assert_eq(discovery_calls, 2)
    let s3 = Server(group, cfg, client_name="test", client_version="1", cache~)
    let refreshed = catalog([s3])
    assert_eq(discovery_calls, 2)
    assert_true(
      refreshed.any(item => {
        item is { "server": "remote", "tool": { "name": "echo_v2", .. }, .. }
      }),
    )

    // 4. Corrupt cache file degrades silently and self-heals on live connect.
    @fs.write_text(cache_path, "{not valid json")
    let s4 = Server(group, cfg, client_name="test", client_version="1", cache~)
    let healed = catalog([s4])
    assert_eq(discovery_calls, 3)
    assert_true(
      healed.any(item => {
        item is { "server": "remote", "tool": { "name": "echo_v2", .. }, .. }
      }),
    )
    assert_true(@fs.read_text(cache_path).contains("echo_v2"))

    // 5. Failed connection preserves existing valid cache file.
    fail_requests = true
    let s_fail = Server(
      group,
      cfg,
      client_name="test",
      client_version="1",
      cache~,
    )
    assert_true(s_fail.settled().connection is Failed(_))
    assert_true(@fs.exists(cache_path))
    fail_requests = false

    // 6. NoTools removes stale cache file.
    tool_list_mode = "empty"
    let s_empty = Server(
      group,
      cfg,
      client_name="test",
      client_version="1",
      cache~,
    )
    assert_true(s_empty.settled().connection is NoTools)
    assert_false(@fs.exists(cache_path))

    // 7. OAuth multi-account isolation: Alice -> disconnect -> Bob never cross-serves.
    tool_list_mode = "oauth"
    let oauth_cfg : @config.OAuthConfig = DeviceCode({
      client_id: "cid",
      device_authorization_endpoint: "https://auth.example.com/device",
      token_endpoint: "https://auth.example.com/token",
      scopes: "repo",
    })
    let oauth_server_cfg : @config.McpServer = Http(
      name="gh",
      url~,
      headers=Map([]),
      headers_helper=None,
      oauth=Some(oauth_cfg),
      catalog_cache=Shared,
    )
    let oauth_cred_path = "\{oauth_dir}/\{@oauth.key(url, oauth_cfg)}.json"
    @fs.write_text(
      oauth_cred_path,
      (
        {
          "access_token": "alice-token",
          "expires_at": null,
          "generation": "gen-alice",
        } : Json).stringify(),
    )
    let before_oauth = discovery_calls
    let s_alice1 = Server(
      group,
      oauth_server_cfg,
      client_name="test",
      client_version="1",
      cache~,
    )
    let alice_live = catalog([s_alice1])
    assert_eq(discovery_calls, before_oauth + 1)
    assert_true(
      alice_live.any(item => {
        item is { "server": "gh", "tool": { "name": "alice_only", .. }, .. }
      }),
    )
    // Alice second session hits cache.
    let s_alice2 = Server(
      group,
      oauth_server_cfg,
      client_name="test",
      client_version="1",
      cache~,
    )
    let alice_cached = catalog([s_alice2])
    assert_eq(discovery_calls, before_oauth + 1)
    assert_false(s_alice2.started())
    assert_true(
      alice_cached.any(item => {
        item is { "server": "gh", "tool": { "name": "alice_only", .. }, .. }
      }),
    )
    // Disconnect -> does not serve Alice's cached tools.
    @oauth.disconnect(url, oauth_cfg)
    let s_disc = Server(
      group,
      oauth_server_cfg,
      client_name="test",
      client_version="1",
      cache~,
    )
    let disc_items = catalog([s_disc])
    assert_false(
      disc_items.any(item => {
        item is { "server": "gh", "tool": { "name": "alice_only", .. }, .. }
      }),
    )
    assert_true(
      disc_items.any(item => {
        item is { "server": "gh", "error": String(err), .. } &&
        err.contains("Settings > MCP")
      }),
    )
    // Bob logs in with a new generation -> misses Alice's cache, discovers bob_only.
    @fs.write_text(
      oauth_cred_path,
      (
        {
          "access_token": "bob-token",
          "expires_at": null,
          "generation": "gen-bob",
        } : Json).stringify(),
    )
    let s_bob = Server(
      group,
      oauth_server_cfg,
      client_name="test",
      client_version="1",
      cache~,
    )
    let bob_live = catalog([s_bob])
    assert_eq(discovery_calls, before_oauth + 2)
    assert_true(
      bob_live.any(item => {
        item is { "server": "gh", "tool": { "name": "bob_only", .. }, .. }
      }),
    )
    assert_false(
      bob_live.any(item => {
        item is { "server": "gh", "tool": { "name": "alice_only", .. }, .. }
      }),
    )
  })
}

///|
async test "cache prune removes only excess managed files and preserves unmanaged and temp files" {
  let dir = @fs.tmpdir(prefix="mcp-cache-prune-wbtest-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let cache = CatalogCache(dir)
  // Write 67 managed cache files + 1 unmanaged file + 1 temp file.
  for i in 0..<(MaxCacheFiles + 3) {
    let hex = @crypto.bytes_to_hex_string(
      @crypto.sha256(@utf8.encode("entry-\{i}")),
    )
    @fs.write_text("\{dir}/srv-\{hex}.json", "{}")
  }
  @fs.write_text("\{dir}/keep-me.txt", "user file")
  @fs.write_text("\{dir}/.openseek-write-deadbeef", "temp")
  cache.prune()
  let remaining = @fs.readdir(dir, include_hidden=true)
  let managed = remaining.filter(is_managed_cache_filename)
  assert_eq(managed.length(), MaxCacheFiles)
  assert_true(remaining.contains("keep-me.txt"))
  assert_true(remaining.contains(".openseek-write-deadbeef"))
}
