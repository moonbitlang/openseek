///|
test "ollama endpoint normalization accepts roots and complete endpoints" {
  assert_eq(
    normalize_ollama_api_url(""),
    "http://localhost:11434/v1/chat/completions",
  )
  assert_eq(
    normalize_ollama_api_url("http://localhost:11434"),
    "http://localhost:11434/v1/chat/completions",
  )
  assert_eq(
    normalize_ollama_api_url("http://localhost:11434/v1"),
    "http://localhost:11434/v1/chat/completions",
  )
  assert_eq(
    normalize_ollama_api_url("http://localhost:11434/v1/chat/completions"),
    "http://localhost:11434/v1/chat/completions",
  )
  assert_eq(
    normalize_ollama_api_url("https://proxy.example/ollama/v1"),
    "https://proxy.example/ollama/v1/chat/completions",
  )
}

///|
async test "the ollama provider needs no key and defaults to loopback" {
  with_settings_dir((_dir, manager) => {
    ignore(
      update_settings(manager, {
        provider: Some("ollama"),
        providers: Some({ "ollama": { api_url: None, api_key: None, } }),
      }),
    )
    let settings = load_engine_settings(manager.runtime_dir)
    assert_true(settings.provider is Ollama)
    let endpoint = resolved_endpoint(settings)
    assert_eq(
      endpoint.api_url,
      Some("http://localhost:11434/v1/chat/completions"),
    )
    assert_eq(endpoint.api_key, PlaceholderApiKey)
    // Even a name this build also ships as a built-in tier stays local: its
    // key travels in the generic variable the engine reads for `Custom`.
    assert_eq(key_env_for(Ollama, "deepseek-flash"), @deepseek.CustomApiKeyEnv)
    assert_eq(
      key_env_for(Ollama, "local-model:latest"),
      @deepseek.CustomApiKeyEnv,
    )
  })
}

///|
async test "an ollama endpoint URL is stored normalized" {
  with_settings_dir((_dir, manager) => {
    ignore(
      update_settings(manager, {
        provider: Some("ollama"),
        providers: Some({
          "ollama": {
            api_url: Some("http://127.0.0.1:11434/v1"),
            api_key: None,
          },
        }),
      }),
    )
    let settings = load_engine_settings(manager.runtime_dir)
    assert_eq(
      settings.provider_config(Ollama).api_url,
      Some("http://127.0.0.1:11434/v1/chat/completions"),
    )
    let endpoint = resolved_endpoint(settings)
    assert_eq(
      endpoint.api_url,
      Some("http://127.0.0.1:11434/v1/chat/completions"),
    )
  })
}

///|
async test "an ollama provider keeps a supplied proxy key" {
  with_settings_dir((_dir, manager) => {
    ignore(
      update_settings(manager, {
        provider: Some("ollama"),
        providers: Some({
          "ollama": { api_url: None, api_key: Some("proxy-token"), },
        }),
      }),
    )
    let endpoint = resolved_endpoint(load_engine_settings(manager.runtime_dir))
    assert_eq(endpoint.api_key, "proxy-token")
  })
}
