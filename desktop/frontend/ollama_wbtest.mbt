///|
test "ollama parses and wires as its own provider" {
  assert_true(ApiProvider::parse("ollama") is Ollama)
  assert_eq(Ollama.wire(), "ollama")
}

///|
test "an ollama endpoint is ready without a key and defaults to loopback" {
  let settings = host_settings(provider="ollama")
  assert_true(settings.endpoint.provider is Ollama)
  assert_true(settings.endpoint.ready())
  assert_eq(
    settings.endpoint.api_url_for(Ollama),
    "http://localhost:11434/v1/chat/completions",
  )
}

///|
test "ollama lists saved models like a custom endpoint" {
  let saved : Array[@protocol.CustomModel] = [
    { id: "local-model:latest", label: None, context_window: 1_048_576, },
    {
      id: "deepseek-v4.1-flash:cloud",
      label: Some("DS cloud"),
      context_window: 1_048_576,
    },
  ]
  let selected = @deepseek.Custom(
    "local-model:latest",
    context_window=1_048_576,
  )
  let group = openseek_model_group(Ollama, selected, saved, [], English)
  assert_eq(group.options.length(), 2)
  assert_true(model_availability_for(Ollama, selected, saved, []) is ModelReady)
  assert_eq(
    provider_default_model_for(Ollama, saved),
    @deepseek.Custom("local-model:latest", context_window=1_048_576),
  )
  // With no saved entry, Send is blocked with the same "add a model" state a
  // custom endpoint uses.
  assert_true(
    model_availability_for(Ollama, selected, [], []) is ModelNoneSaved,
  )
}

///|
test "ollama is not ready until a model is saved" {
  let empty = test_model().apply_host_settings(
    Local,
    host_settings(provider="ollama"),
  )
  assert_false(empty.api_ready())
  let with_model = test_model().apply_host_settings(
    Local,
    host_settings(provider="ollama", models=[
      { id: "local-model:latest", label: None, context_window: 1_048_576, },
    ]),
  )
  assert_true(with_model.api_ready())
}

///|
test "an ollama model named like a built-in tier stays a custom entry" {
  let saved : Array[@protocol.CustomModel] = [
    { id: "deepseek-flash", label: None, context_window: 131_072, },
  ]
  let selected = @deepseek.Deepseek(@deepseek.V4Flash)
  assert_true(model_availability_for(Ollama, selected, saved, []) is ModelReady)
  assert_eq(
    provider_default_model_for(Ollama, saved),
    @deepseek.Deepseek(@deepseek.V4Flash),
  )
}
