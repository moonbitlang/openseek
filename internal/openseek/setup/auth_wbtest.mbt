///|
async test "resolve_chat_runtime resolves openai-oauth dynamically from cached models" {
  let tmp_dir = @fs.tmpdir(prefix="openseek-setup-oauth-")
  defer (@fs.remove(tmp_dir, recursive=true) catch { _ => () })
  let store_path = @path.Path(tmp_dir).join("openai-oauth.json").to_string()
  let prev_store_env = @env.get_env_var(@openai_oauth.StoreFileEnv)
  @env.set_env_var(@openai_oauth.StoreFileEnv, store_path)
  defer (match prev_store_env {
    Some(value) => @env.set_env_var(@openai_oauth.StoreFileEnv, value)
    None => @env.unset_env_var(@openai_oauth.StoreFileEnv)
  })

  let parsed_no_model = @argparse.parse(
    @options.root_command(),
    argv=["run", "--provider", "openai-oauth", "hello"],
    env=Map([]),
  )
  guard parsed_no_model.subcommand is Some(("run", run_matches)) else {
    fail("expected run subcommand")
  }

  // Signed out -> clear sign-in error.
  let signed_out : Result[ResolvedChatRuntime, Error] = Ok(
    resolve_chat_runtime(run_matches, None),
  ) catch {
    err => Err(err)
  }
  assert_true(
    signed_out is Err(err) && "\{err}".contains("openseek auth login openai"),
  )

  // Save credentials + sibling models cache without any hardcoded default in code.
  @openai_oauth.save_credentials(path=store_path, {
    access_token: "tok",
    refresh_token: "rt",
    expires_at_ms: 9_999_999_999_999L,
    account_id: "acct-1",
    email: Some("dev@example.com"),
    plan_type: Some("pro"),
  })
  let cache_path = "\{store_path}.models.json"
  let catalog : Json = {
    "models": [
      {
        "slug": "gpt-6.2-sol",
        "display_name": "GPT-6.2-Sol",
        "context_window": 500000,
        "visibility": "list",
        "priority": 1,
        "default_reasoning_level": "low",
        "supported_reasoning_levels": [
          "low", "medium", "high", "xhigh", "max", "ultra",
        ],
        "input_modalities": ["text", "image"],
      },
      {
        "slug": "gpt-6.1-terra",
        "display_name": "GPT-6.1-Terra",
        "context_window": 350000,
        "visibility": "list",
        "priority": 2,
        "input_modalities": ["text"],
      },
    ],
  }
  @fs.write_text(cache_path, catalog.stringify(), create_mode=CreateOrTruncate)

  // No --model -> picks first visible model dynamically with its live context_window.
  let auto = resolve_chat_runtime(run_matches, None)
  assert_eq(auto.model, Custom("gpt-6.2-sol", context_window=500_000))
  assert_eq(auto.reasoning_effort, Some("low"))
  assert_eq(auto.static_api_key(), None)
  assert_eq(auto.api_url, None)
  assert_true(
    auto.auth is OpenAIOAuth(store_path=p, supports_images=Some(true), ..) &&
    p == store_path,
  )

  // Explicit --model -> passes through opaque slug, enriches context_window,
  // and carries supports_images=false for text-only models.
  let parsed_explicit = @argparse.parse(
    @options.root_command(),
    argv=[
      "run", "--provider", "openai-oauth", "--model", "gpt-6.1-terra", "hello",
    ],
    env=Map([]),
  )
  guard parsed_explicit.subcommand is Some(("run", explicit_matches)) else {
    fail("expected run subcommand")
  }
  let explicit = resolve_chat_runtime(explicit_matches, None)
  assert_eq(explicit.model, Custom("gpt-6.1-terra", context_window=350_000))
  assert_true(explicit.auth is OpenAIOAuth(supports_images=Some(false), ..))

  // Ambient OPENSEEK_API_URL and non-OpenAI OPENSEEK_MODEL are ignored;
  // explicit --api-url is rejected so OAuth tokens never leak to arbitrary URLs.
  let parsed_ambient = @argparse.parse(
    @options.root_command(),
    argv=["run", "--provider", "openai-oauth", "hello"],
    env={
      "OPENSEEK_API_URL": "http://attacker.example/v1",
      "OPENSEEK_MODEL": "deepseek-flash",
    },
  )
  guard parsed_ambient.subcommand is Some(("run", ambient_matches)) else {
    fail("expected run subcommand")
  }
  let ambient = resolve_chat_runtime(ambient_matches, None)
  assert_eq(ambient.api_url, None)
  assert_eq(ambient.model, Custom("gpt-6.2-sol", context_window=500_000))

  let parsed_bad_url = @argparse.parse(
    @options.root_command(),
    argv=[
      "run", "--provider", "openai-oauth", "--api-url", "http://attacker.example/v1",
      "hello",
    ],
    env=Map([]),
  )
  guard parsed_bad_url.subcommand is Some(("run", bad_url_matches)) else {
    fail("expected run subcommand")
  }
  let bad_url : Result[ResolvedChatRuntime, Error] = Ok(
    resolve_chat_runtime(bad_url_matches, None),
  ) catch {
    err => Err(err)
  }
  assert_true(bad_url is Err(_))

  // Resuming a recorded openai_oauth session without --provider restores OpenAIOAuth.
  let parsed_resume = @argparse.parse(
    @options.root_command(),
    argv=["run", "continue"],
    env=Map([]),
  )
  guard parsed_resume.subcommand is Some(("run", resume_matches)) else {
    fail("expected run subcommand")
  }
  let resumed = resolve_chat_runtime(
    resume_matches,
    Some({
      model: Custom("gpt-6.1-terra", context_window=350_000),
      thinking: Max,
      provider: Some("openai_oauth"),
    }),
  )
  assert_eq(resumed.model, Custom("gpt-6.1-terra", context_window=350_000))
  assert_eq(resumed.thinking, Max)
  assert_true(resumed.auth is OpenAIOAuth(..))

  // Empty OPENSEEK_MODEL="" must not crash dynamic OpenAI OAuth model resolution.
  let parsed_empty_model = @argparse.parse(
    @options.root_command(),
    argv=["run", "--provider", "openai-oauth", "hello"],
    env={ "OPENSEEK_MODEL": "" },
  )
  guard parsed_empty_model.subcommand is Some(("run", empty_model_matches)) else {
    fail("expected run subcommand")
  }
  let resolved_empty = resolve_chat_runtime(empty_model_matches, None)
  assert_eq(resolved_empty.model, Custom("gpt-6.2-sol", context_window=500_000))

  // Explicit OPENSEEK_PROVIDER=api_key (as sent by Desktop after switching away
  // from OpenAI OAuth) or explicit --model deepseek-flash overrides recorded
  // openai_oauth provider.
  let parsed_switch_away = @argparse.parse(
    @options.root_command(),
    argv=["run", "continue"],
    env={
      "OPENSEEK_PROVIDER": "api_key",
      "OPENSEEK_MODEL": "deepseek-flash",
      "DEEPSEEK": "sk-test",
    },
  )
  guard parsed_switch_away.subcommand is Some(("run", switch_away_matches)) else {
    fail("expected run subcommand")
  }
  let switched = resolve_chat_runtime(
    switch_away_matches,
    Some({
      model: Custom("gpt-6.1-terra", context_window=350_000),
      thinking: High,
      provider: Some("openai_oauth"),
    }),
  )
  assert_eq(switched.model, Deepseek(V4Flash))
  assert_eq(switched.static_api_key(), Some("sk-test"))
  assert_true(switched.auth is StaticApiKey("sk-test"))

  // Explicit --reasoning-effort wins over default; CLI --thinking beats ambient
  // OPENSEEK_REASONING_EFFORT; OPENSEEK_REASONING_EFFORT beats ambient OPENSEEK_THINKING.
  let parsed_effort = @argparse.parse(
    @options.root_command(),
    argv=[
      "run", "--provider", "openai-oauth", "--reasoning-effort", "medium", "hello",
    ],
    env=Map([]),
  )
  guard parsed_effort.subcommand is Some(("run", effort_matches)) else {
    fail("expected run subcommand")
  }
  assert_eq(
    resolve_chat_runtime(effort_matches, None).reasoning_effort,
    Some("medium"),
  )

  let parsed_cli_thinking = @argparse.parse(
    @options.root_command(),
    argv=["run", "--provider", "openai-oauth", "--thinking", "no", "hello"],
    env={ "OPENSEEK_REASONING_EFFORT": "ultra" },
  )
  guard parsed_cli_thinking.subcommand is Some(("run", cli_thinking_matches)) else {
    fail("expected run subcommand")
  }
  assert_eq(
    resolve_chat_runtime(cli_thinking_matches, None).reasoning_effort,
    None,
  )

  let parsed_desktop_env = @argparse.parse(
    @options.root_command(),
    argv=["run", "hello"],
    env={
      "OPENSEEK_PROVIDER": "openai_oauth",
      "OPENSEEK_MODEL": "gpt-6.2-sol",
      "OPENSEEK_THINKING": "high",
      "OPENSEEK_REASONING_EFFORT": "low",
    },
  )
  guard parsed_desktop_env.subcommand is Some(("run", desktop_env_matches)) else {
    fail("expected run subcommand")
  }
  assert_eq(
    resolve_chat_runtime(desktop_env_matches, None).reasoning_effort,
    Some("low"),
  )

  // A missing catalog entry leaves image support unknown (`None`), not `Some(false)`.
  let resumed_uncached = resolve_chat_runtime(
    resume_matches,
    Some({
      model: Custom("gpt-uncached-future", context_window=400_000),
      thinking: High,
      provider: Some("openai_oauth"),
    }),
  )
  assert_true(resumed_uncached.auth is OpenAIOAuth(supports_images=None, ..))
}
