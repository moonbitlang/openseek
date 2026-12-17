///|
test "cli --provider ollama resolves a keyless local runtime" {
  let parsed = cli_command().parse(
    argv=["--provider", "ollama", "--model", "local-model:latest"],
    env={},
  )
  let config = parse_config(parsed)
  assert_true(config.provider is Ollama)
  assert_eq(
    config.model,
    Custom("local-model:latest", context_window=1_000_000),
  )
  assert_eq(config.api_url, Some("http://localhost:11434/v1/chat/completions"))
  assert_eq(config.api_key, "unused")
  assert_true(config.model_explicit)
  let env = engine_extra_env(config)
  assert_eq(env.get("OPENSEEK_PROVIDER"), Some("ollama"))
  assert_eq(env.get("OPENSEEK_MODEL"), Some("local-model:latest"))
  assert_eq(
    env.get("OPENSEEK_API_URL"),
    Some("http://localhost:11434/v1/chat/completions"),
  )
  assert_eq(env.get("OPENSEEK_API_KEY"), Some("unused"))
}

///|
test "cli --provider ollama requires a model" {
  let parsed = cli_command().parse(argv=["--provider", "ollama"], env={})
  let message = try {
    ignore(parse_config(parsed))
    fail("ollama launch accepted a missing model")
  } catch {
    err => "\{err}"
  }
  assert_true(message.contains("a model is required for --provider ollama"))
}

///|
test "a recorded ollama session resumes without --provider" {
  let parsed = cli_command().parse(argv=[], env={})
  let config = parse_config(parsed, recorded={
    model: Custom("local-model:latest", context_window=131_072),
    thinking: High,
    provider: Some("ollama"),
  })
  assert_true(config.provider is Ollama)
  assert_eq(config.model, Custom("local-model:latest", context_window=131_072))
  assert_eq(config.api_url, Some("http://localhost:11434/v1/chat/completions"))
}
