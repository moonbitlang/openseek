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
  assert_eq(auto.api_key, "")
  assert_true(
    auto.auth is Some(OpenAIOAuth(store_path=p, ..)) && p == store_path,
  )

  // Explicit --model -> passes through opaque slug and enriches context_window from catalog.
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
}
