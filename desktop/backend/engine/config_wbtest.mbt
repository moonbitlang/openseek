///|
test "a different endpoint cannot reuse a live engine process" {
  let base : RunConfig = {
    system_prompt: None,
    content: Content([Text("t")]),
    api_key: "k",
    key_env: "DEEPSEEK",
    api_url: None,
    web_search_url: None,
    telemetry_headers: false,
    openai_oauth_store_path: None,
    openai_supports_images: false,
    model: "deepseek-v4-pro",
    context_window: None,
    thinking: ThinkingMax,
    reasoning_effort: None,
    approval: ApprovalAsk,
    max_steps: 1000,
    engine: "openseek",
    cwd: None,
    session: "s-fingerprint",
    session_root: None,
    mcp_config: None,
  }
  let custom = {
    ..base,
    api_url: Some("https://proxy.example/chat/completions"),
  }
  assert_true(engine_fingerprint(base) != engine_fingerprint(custom))
  assert_true(
    engine_fingerprint(custom) !=
    engine_fingerprint({
      ..custom,
      web_search_url: Some("https://proxy.example/tools/search"),
    }),
  )
  assert_true(
    engine_fingerprint(base) !=
    engine_fingerprint({ ..base, thinking: ThinkingHigh, }),
  )
  assert_true(
    engine_fingerprint(base) !=
    engine_fingerprint({ ..base, openai_supports_images: true, }),
  )
  assert_true(
    (Ok(key_env_for(OpenAIOAuth, "deepseek-flash")) catch { err => Err(err) })
    is Err(_),
  )
  assert_eq(key_env_for(OpenAIOAuth, "gpt-6.2-sol"), "")
  // `--approval` is fixed when the process starts, so switching a
  // conversation to the reviewer takes a new one.
  assert_true(
    engine_fingerprint(base) !=
    engine_fingerprint({ ..base, approval: ApprovalReview, }),
  )
  // An edited MCP configuration needs a new process, and so does one that
  // appears, disappears, or stops being readable.
  let mcp : McpConfig = {
    path: @pathx.Path("/home/.openseek/mcp.json").resolve(),
    revision: McpConfigRevision::of_text("{\"mcpServers\": {}}"),
  }
  let configured = { ..base, mcp_config: Some(mcp), }
  assert_true(engine_fingerprint(base) != engine_fingerprint(configured))
  assert_true(
    engine_fingerprint(configured) !=
    engine_fingerprint({
      ..base,
      mcp_config: Some({
        ..mcp,
        revision: McpConfigRevision::of_text("{\"mcpServers\": {\"a\": {}}}"),
      }),
    }),
  )
  assert_true(
    engine_fingerprint(configured) !=
    engine_fingerprint({
      ..base,
      mcp_config: Some({ ..mcp, revision: ReadFailed("permission denied"), }),
    }),
  )
  assert_eq(
    engine_fingerprint(configured),
    engine_fingerprint({ ..base, mcp_config: Some({ ..mcp, }), }),
  )
  assert_eq(
    engine_fingerprint(base),
    engine_fingerprint({ ..base, content: Content([Text("u")]), }),
  )
  // cwd is part of the fingerprint: a session bound to a worktree can never
  // reuse a serve process rooted elsewhere (and vice versa).
  assert_true(
    engine_fingerprint(base) !=
    engine_fingerprint({ ..base, cwd: Some(Path("/w/.worktrees/x")), }),
  )
  // context_window is exported once as OPENSEEK_CONTEXT_WINDOW when the
  // process starts, so lowering or raising it must spawn a fresh process.
  assert_true(
    engine_fingerprint(base) !=
    engine_fingerprint({ ..base, context_window: Some(131_072), }),
  )
  assert_true(
    engine_fingerprint({ ..base, context_window: Some(1_000_000), }) !=
    engine_fingerprint({ ..base, context_window: Some(131_072), }),
  )
}

///|
test "configured endpoint uses its stored key or the placeholder" {
  assert_eq(
    configured_api_key(
      api_url="https://proxy.example/chat/completions",
      env_key="official-key",
    ),
    PlaceholderApiKey,
  )
  assert_eq(
    configured_api_key(
      stored_key="custom-key",
      api_url="https://proxy.example/chat/completions",
      env_key="official-key",
    ),
    "custom-key",
  )
}

///|
test "official endpoints still use their env fallback" {
  assert_eq(configured_api_key(env_key="official-key"), "official-key")
  let _ = configured_api_key(missing="DeepSeek API key is required") catch {
    EngineError(message) => {
      assert_true(message.contains("DeepSeek API key is required"))
      return
    }
  }
  fail("official endpoint accepted a missing key")
}

///|
/// The endpoint comes from the settings store, never the process
/// environment: an `OPENSEEK_API_URL` exported in the launching shell must
/// not redirect the official DeepSeek provider away from its built-in URL.
async test "run config ignores OPENSEEK_API_URL in favor of the settings" {
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let previous = @sys.get_env_var("OPENSEEK_API_URL")
  @sys.set_env_var("OPENSEEK_API_URL", "https://env.example/chat/completions")
  defer (if previous is Some(value) {
    @sys.set_env_var("OPENSEEK_API_URL", value)
  } else {
    @sys.unset_env_var("OPENSEEK_API_URL")
  })
  // A run needs a workspace before the endpoint matters; attach one so this
  // test fails only for the reason it is named after.
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="openseek-config-endpoint-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("home"))
  let workspace = attach_run_workspace(workspaces, root)
  let manager = new_engine_manager("openseek", runtime_dir=root, workspaces~)
  // The BYOK configuration: the official provider with its key.
  let _ = update_settings(manager, {
    provider: Some("deepseek"),
    providers: Some({
      "deepseek": { api_url: None, api_key: Some("sk-official"), },
    }),
  })
  let config = run_config(manager, {
    system_prompt: None,
    images: [],
    task: "hello",
    submission_id: None,
    model: None,
    thinking: None,
    reasoning_effort: None,
    approval: None,
    max_steps: None,
    session: "s-default",
    workspace,
  })
  assert_true(config.api_url is None)
  assert_eq(config.api_key, "sk-official")
  // A request without an approval choice keeps the person answering.
  assert_true(config.approval is ApprovalAsk)
  assert_true(config.system_prompt is None)
  let reviewed = run_config(manager, {
    system_prompt: Some("  Custom instructions\n中文\n"),
    images: [],
    task: "hello",
    submission_id: None,
    model: None,
    thinking: None,
    reasoning_effort: None,
    approval: Some(ApprovalReview),
    max_steps: None,
    session: "s-default",
    workspace,
  })
  assert_true(reviewed.approval is ApprovalReview)
  assert_eq(reviewed.system_prompt, Some("  Custom instructions\n中文\n"))
}

///|
async test "run config rejects a blank session" {
  let manager = new_engine_manager("openseek")
  for session in ["", "   "] {
    let detail = try {
      ignore(
        run_config(manager, {
          system_prompt: None,
          images: [],
          task: "hello",
          submission_id: None,
          model: None,
          thinking: None,
          reasoning_effort: None,
          approval: None,
          max_steps: None,
          session,
          workspace: "/workspace",
        }),
      )
      "no error"
    } catch {
      EngineError(detail) => detail
      error => "\{error}"
    }
    assert_true(detail.contains("session id must not be empty"))
  }
}

///|
async test "host chooses durable placement from workspace state" {
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  // BYOK: the default provider needs a key. Set one here so placement — not
  // endpoint resolution — is what this test can fail for, regardless of the
  // ambient environment.
  let previous_key = @sys.get_env_var("DEEPSEEK")
  @sys.set_env_var("DEEPSEEK", "sk-placement-test")
  defer (if previous_key is Some(value) {
    @sys.set_env_var("DEEPSEEK", value)
  } else {
    @sys.unset_env_var("DEEPSEEK")
  })
  // The registry canonicalizes workspace paths, so build the fixture from
  // the tmpdir's physical spelling (`/tmp` is a symlink on macOS).
  let dir = @fs.realpath(@fs.tmpdir(prefix="openseek-config-workspace-"))
  defer @fs.remove(dir, recursive=true)
  let home = "\{dir}/home"
  let global_root = "\{home}/.openseek"
  let workspace = "\{dir}/workspace"
  let workspace_resource = @pathx.Path(workspace).resolve().resource_path()
  let workspaces = @workspaces.Registry(home=Path(home))
  @fsx.ensure_dir(Path(global_root))
  @fsx.ensure_dir(Path("\{workspace}/.openseek/sessions/s-workspace"))
  @fs.write_text(
    "\{global_root}/workspaces.json",
    ({ "workspaces": [workspace] } : Json).stringify(),
    create_mode=CreateOrTruncate,
  )
  let manager = new_engine_manager("openseek", workspaces~)
  let config = run_config(manager, {
    system_prompt: None,
    images: [],
    task: "resume",
    submission_id: None,
    model: None,
    thinking: None,
    reasoning_effort: None,
    approval: None,
    max_steps: None,
    session: "s-workspace",
    workspace: workspace_resource,
  })
  assert_eq(
    config.session_root.map(root => root.to_string()),
    Some("\{workspace}/.openseek"),
  )
  assert_eq(config.cwd.map(cwd => cwd.to_string()), Some(workspace))
  let request : @protocol.StartPayload = {
    system_prompt: None,
    images: [],
    task: "attached",
    submission_id: None,
    model: None,
    thinking: None,
    reasoning_effort: None,
    approval: None,
    max_steps: None,
    session: "s-attached",
    workspace: workspace_resource,
  }
  let attached = run_config(manager, request)
  assert_eq(
    attached.session_root.map(root => root.to_string()),
    Some("\{workspace}/.openseek"),
  )
  assert_eq(attached.cwd.map(cwd => cwd.to_string()), Some(workspace))
  guard @session_store.conversation_scope(workspaces) is Some(scope) else {
    fail("missing home")
  }
  let independent = {
    ..request,
    session: "s-independent",
    workspace: scope.workspace.resource_path(),
  }
  let run = run_config(manager, independent)
  assert_eq(run.session_root, Some(scope.root))
  let cwd = scope.workspace.join("s-independent")
  assert_eq(run.cwd, Some(cwd.to_path()))
  @fs.remove(cwd.to_string(), recursive=true)
  try run_config(manager, independent) catch {
    @session_store.StoreError(message) =>
      assert_true(message.contains("missing"))
    error => raise error
  } noraise {
    _ => fail("a missing directory must not silently restart empty")
  }
  assert_false(@fs.exists(cwd.to_string()))
}
