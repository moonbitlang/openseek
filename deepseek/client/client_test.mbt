///|
test "client defaults" {
  let client = @client.Client(api_key="test-key")
  inspect(client.model, content="deepseek-v4-pro")
  assert_eq(client.api_url, "https://api.deepseek.com/chat/completions")
  assert_true(client.thinking is No)
}

///|
test "client endpoint defaults follow selected model" {
  let kimi = @client.Client(api_key="test-key", model=Kimi(K27Code))
  assert_eq(kimi.api_url, "https://api.moonshot.cn/v1/chat/completions")
  let glm = @client.Client(api_key="test-key", model=Glm(G53))
  assert_eq(glm.api_url, "https://api.z.ai/api/paas/v4/chat/completions")
  let proxied = @client.Client(
    api_key="test-key",
    model=Kimi(K27CodeHighSpeed),
    api_url="https://proxy.example/v1/chat/completions",
  )
  assert_eq(proxied.api_url, "https://proxy.example/v1/chat/completions")
}

///|
/// The agent loop plans against the client model's context window.
test "client context window follows the model" {
  assert_eq(@client.Client(api_key="test-key").context_window(), 1_000_000)
  assert_eq(
    @client.Client(api_key="test-key", model=Kimi(K27Code)).context_window(),
    262_144,
  )
  // A model this build does not ship, as the desktop host saves it: the entry's
  // own window travels with the run and wins over the table.
  assert_eq(
    @client.Client(
      api_key="test-key",
      model=@deepseek.Model::parse("gemini-4-hydrogen"),
    ).context_window(),
    1_000_000,
  )
  assert_eq(
    @client.Client(
      api_key="test-key",
      model=Custom("gemini-4-hydrogen", context_window=131_072),
    ).context_window(),
    131_072,
  )
}

///|
test "client debug redacts api key" {
  let client = @client.Client(
    api_key="test-key",
    model=Deepseek(V4Pro),
    api_url="https://api.deepseek.com/chat/completions",
    thinking=Max,
    retry_attempts=3,
    retry_backoff_ms=500,
    idle_timeout_ms=120000,
  )
  debug_inspect(
    client,
    content=(
      #|{
      #|  auth: StaticApiKey(...),
      #|  image_files: ...,
      #|  model: Deepseek(V4Pro),
      #|  api_url: "https://api.deepseek.com/chat/completions",
      #|  thinking: Max,
      #|  reasoning_effort: None,
      #|  retry_attempts: 3,
      #|  retry_backoff_ms: 500,
      #|  idle_timeout_ms: 120000,
      #|  telemetry_headers: {},
      #|}
    ),
  )
}

///|
test "client with_options overrides selected fields and merges telemetry headers" {
  let base = @client.Client(
    api_key="test-key",
    model=Deepseek(V4Flash),
    api_url="https://proxy.example/v1/chat/completions",
    thinking=Max,
    reasoning_effort="high",
    retry_attempts=5,
    retry_backoff_ms=250,
    idle_timeout_ms=60_000,
    telemetry_headers={ "X-MoonBit-Session-Id": "s1", "X-Custom": "keep" },
  )
  let derived = base.with_options(thinking=No, retry_attempts=1, telemetry_headers={
    "X-MoonBit-Turn-Id": "t1",
    "X-MoonBit-Session-Id": "s2",
  })
  assert_eq(derived.model, Deepseek(V4Flash))
  assert_eq(derived.api_url, "https://proxy.example/v1/chat/completions")
  assert_true(derived.thinking is No)
  assert_eq(derived.reasoning_effort, Some("high"))
  assert_eq(derived.retry_attempts, 1)
  assert_eq(derived.retry_backoff_ms, 250)
  assert_eq(derived.idle_timeout_ms, 60_000)
  assert_eq(derived.telemetry_headers["X-MoonBit-Session-Id"], "s2")
  assert_eq(derived.telemetry_headers["X-MoonBit-Turn-Id"], "t1")
  assert_eq(derived.telemetry_headers["X-Custom"], "keep")
  // Original client headers remain untouched.
  assert_eq(base.telemetry_headers["X-MoonBit-Session-Id"], "s1")
  assert_eq(base.telemetry_headers.get("X-MoonBit-Turn-Id"), None)
}
