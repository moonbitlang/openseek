///|
async test "SSH never forwards OpenAI OAuth tokens and local OpenAI OAuth resolves dynamic models" {
  with_settings_dir((dir, manager) => {
    let store_path = manager.openai_oauth_store_path()
    @openai_oauth.save_credentials(path=store_path, {
      access_token: "secret-oauth-access",
      refresh_token: "secret-oauth-refresh",
      expires_at_ms: 9_999_999_999_999L,
      account_id: "acct-ssh-test",
      email: Some("dev@example.com"),
      plan_type: Some("pro"),
    })
    let catalog : Json = {
      "models": [
        {
          "slug": "gpt-6.2-sol",
          "display_name": "GPT-6.2-Sol",
          "context_window": 500000,
          "visibility": "list",
          "default_reasoning_level": "low",
          "supported_reasoning_levels": [
            "low", "medium", "high", "xhigh", "max", "ultra",
          ],
          "input_modalities": ["text", "image"],
        },
      ],
    }
    @fsx.write_text(Path("\{store_path}.models.json"), catalog.stringify())
    let status = update_settings(manager, {
      provider: Some("openai_oauth"),
      providers: None,
    })
    assert_eq(status.provider, "openai_oauth")
    assert_eq(
      status.providers.get("openai_oauth"),
      Some({ api_url: None, has_api_key: true, }),
    )
    // OpenAI OAuth credentials must NEVER be forwarded over SSH.
    assert_true(ssh_model_credentials(manager).is_empty())

    // Local run_config picks live cached model & propagates OPENSEEK_PROVIDER + store path.
    let workspace = attach_run_workspace(manager.workspaces, dir)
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
      session: "s-openai-oauth",
      workspace: Some(workspace),
    })
    assert_eq(config.model, "gpt-6.2-sol")
    assert_eq(config.context_window, Some(500_000))
    assert_eq(config.openai_oauth_store_path, Some(store_path))
    assert_eq(config.reasoning_effort, Some("low"))
    assert_true(config.supports_images())
    let env = engine_process_env(config, Some(dir))
    assert_eq(env.get("OPENSEEK_PROVIDER"), Some("openai_oauth"))
    assert_eq(env.get(@openai_oauth.StoreFileEnv), Some(store_path))
    assert_eq(env.get("OPENSEEK_MODEL"), Some("gpt-6.2-sol"))
    assert_eq(env.get("OPENSEEK_CONTEXT_WINDOW"), Some("500000"))
    assert_eq(env.get("OPENSEEK_REASONING_EFFORT"), Some("low"))
    assert_eq(env.get("OPENSEEK_API_KEY"), None)

    let medium_config = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: Some("gpt-6.2-sol"),
      thinking: None,
      reasoning_effort: Some("medium"),
      approval: None,
      max_steps: None,
      session: "s-openai-oauth",
      workspace: Some(workspace),
    })
    assert_eq(medium_config.reasoning_effort, Some("medium"))
    assert_true(engine_fingerprint(config) != engine_fingerprint(medium_config))
    let medium_env = engine_process_env(medium_config, Some(dir))
    assert_eq(medium_env.get("OPENSEEK_REASONING_EFFORT"), Some("medium"))

    let unsupported_config = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: Some("gpt-6.2-sol"),
      thinking: None,
      reasoning_effort: Some("not-a-level"),
      approval: None,
      max_steps: None,
      session: "s-openai-oauth",
      workspace: Some(workspace),
    })
    assert_eq(unsupported_config.reasoning_effort, Some("low"))
  })
}
