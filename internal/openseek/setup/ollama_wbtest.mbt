///|
fn parse_run(matches : Array[String]) -> @argparse.Matches raise {
  let parsed = @argparse.parse(
    @options.root_command(),
    argv=matches,
    env=Map([]),
  )
  guard parsed.subcommand is Some(("run", run_matches)) else {
    fail("expected run subcommand")
  }
  run_matches
}

///|
async test "resolve_chat_runtime treats ollama as a keyless local endpoint" {
  let matches = parse_run([
    "run", "--provider", "ollama", "--model", "local-model:latest", "hello",
  ])
  let runtime = resolve_chat_runtime(matches, None)
  assert_eq(
    runtime.model,
    Custom("local-model:latest", context_window=1_000_000),
  )
  assert_eq(runtime.api_url, Some("http://localhost:11434/v1/chat/completions"))
  assert_eq(runtime.api_key, "unused")
  assert_eq(runtime.provider, Some("ollama"))
  assert_true(runtime.auth is None)
  assert_eq(runtime.session_model().provider, Some("ollama"))
}

///|
async test "resolve_chat_runtime normalizes ollama endpoint overrides" {
  let matches = parse_run([
    "run", "--provider", "ollama", "--model", "deepseek-v4.1-flash:cloud", "--api-url",
    "http://127.0.0.1:11434/v1", "--api-key", "custom-token", "hello",
  ])
  let runtime = resolve_chat_runtime(matches, None)
  assert_eq(runtime.api_url, Some("http://127.0.0.1:11434/v1/chat/completions"))
  // A supplied key is kept for proxies that do require one.
  assert_eq(runtime.api_key, "custom-token")
  assert_eq(runtime.model.to_string(), "deepseek-v4.1-flash:cloud")
}

///|
async test "resolve_chat_runtime requires a model for ollama" {
  let matches = parse_run(["run", "--provider", "ollama", "hello"])
  let error = try {
    ignore(
      resolve_chat_runtime(matches, None) catch {
        err => fail("unexpected resolution error: \{err}")
      },
    )
    fail("ollama run accepted a missing model")
  } catch {
    err => "\{err}"
  }
  assert_true(error.contains("a model is required for --provider ollama"))
}

///|
async test "resolve_chat_runtime resumes an ollama session's recorded model" {
  let recorded : @store.SessionModel = {
    model: Custom("local-model:latest", context_window=131_072),
    thinking: High,
    provider: Some("ollama"),
  }
  let matches = parse_run(["run", "hello"])
  let runtime = resolve_chat_runtime(matches, Some(recorded))
  assert_eq(runtime.model, Custom("local-model:latest", context_window=131_072))
  assert_eq(runtime.provider, Some("ollama"))
  assert_eq(runtime.api_url, Some("http://localhost:11434/v1/chat/completions"))
}
