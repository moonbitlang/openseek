///|
test "normalize_ollama_api_url accepts server roots and complete endpoints" {
  assert_eq(
    @cli.normalize_ollama_api_url(""),
    "http://localhost:11434/v1/chat/completions",
  )
  assert_eq(
    @cli.normalize_ollama_api_url("http://localhost:11434"),
    "http://localhost:11434/v1/chat/completions",
  )
  assert_eq(
    @cli.normalize_ollama_api_url("http://localhost:11434/"),
    "http://localhost:11434/v1/chat/completions",
  )
  assert_eq(
    @cli.normalize_ollama_api_url("http://localhost:11434/v1"),
    "http://localhost:11434/v1/chat/completions",
  )
  assert_eq(
    @cli.normalize_ollama_api_url("http://localhost:11434/v1/chat/completions"),
    "http://localhost:11434/v1/chat/completions",
  )
  assert_eq(
    @cli.normalize_ollama_api_url("https://proxy.example/ollama/v1"),
    "https://proxy.example/ollama/v1/chat/completions",
  )
}

///|
test "resolve_chat_provider accepts ollama" {
  let command = @argparse.Command("test", options=[
    OptionArg("provider", long="provider", default_values=[""]),
  ])
  let matches = command.parse(argv=["--provider", "ollama"], env={})
  assert_true(@cli.resolve_chat_provider(matches) is Ollama)
  let upper = command.parse(argv=["--provider", "OLLAMA"], env={})
  assert_true(@cli.resolve_chat_provider(upper) is Ollama)
}
