///|
test "web_tool_target gates official and proxied credentials" {
  let gateway = "https://gateway.example/v1"
  let m365_chat = "https://moonbit365.com/v1/deepseek/chat/completions"
  let m365_search = "https://moonbit365.com/v1/deepseek/tools/search"
  // DeepSeek model on the official endpoint: reuse the turn's key with default URL.
  assert_true(
    web_tool_target(
      model=Deepseek(V4Pro),
      api_key="turn-key",
      deepseek_api_key="dk",
    )
    is Some({ api_key: "turn-key", endpoint_url: None, }),
  )
  // A custom chat endpoint without an explicit tool URL disables the tool
  // regardless of provider: the key in hand (and the desktop-exported $DEEPSEEK)
  // may be a gateway credential that must not reach the official endpoint.
  assert_true(
    web_tool_target(
      model=Deepseek(V4Pro),
      api_key="gateway-token",
      api_url=gateway,
      deepseek_api_key="dk",
    )
    is None,
  )
  assert_true(
    web_tool_target(
      model=Kimi(K27Code),
      api_key="kimi-key",
      api_url=gateway,
      deepseek_api_key="dk",
    )
    is None,
  )
  // MoonBit 365 proxy supplies an explicit search URL alongside the chat proxy URL.
  assert_true(
    web_tool_target(
      model=Deepseek(V4Flash),
      api_key="ts_session_tok",
      api_url=m365_chat,
      deepseek_api_key="ts_session_tok",
      endpoint_url=m365_search,
    )
    is Some(
      {
        api_key: "ts_session_tok",
        endpoint_url: Some("https://moonbit365.com/v1/deepseek/tools/search"),
      },
    ),
  )
  // Blank endpoint_url behaves as unset and does not bypass the custom api_url gate.
  assert_true(
    web_tool_target(
      model=Deepseek(V4Pro),
      api_key="gateway-token",
      api_url=gateway,
      deepseek_api_key="dk",
      endpoint_url="   ",
    )
    is None,
  )
  // A Kimi run on its official endpoint falls back to the dedicated $DEEPSEEK credential.
  assert_true(
    web_tool_target(
      model=Kimi(K27Code),
      api_key="kimi-key",
      deepseek_api_key="dk",
    )
    is Some({ api_key: "dk", endpoint_url: None, }),
  )
  // Without any DeepSeek credential the tool is simply not registered.
  assert_true(web_tool_target(model=Kimi(K27Code), api_key="kimi-key") is None)
}

///|
test "build_extra_tools registers web_search and web_fetch independently by endpoint" {
  let official = build_extra_tools(model=Deepseek(V4Pro), api_key="turn-key")
  assert_eq(official.map(t => t.name), ["web_search", "web_fetch"])
  let search_only_proxy = build_extra_tools(
    model=Deepseek(V4Flash),
    api_key="ts_session_tok",
    api_url="https://moonbit365.com/v1/deepseek/chat/completions",
    web_search_url="https://moonbit365.com/v1/deepseek/tools/search",
  )
  assert_eq(search_only_proxy.map(t => t.name), ["web_search"])
  let both_proxied = build_extra_tools(
    model=Deepseek(V4Flash),
    api_key="ts_session_tok",
    api_url="https://moonbit365.com/v1/deepseek/chat/completions",
    web_search_url="https://moonbit365.com/v1/deepseek/tools/search",
    web_fetch_url="https://moonbit365.com/v1/deepseek/tools/fetch",
  )
  assert_eq(both_proxied.map(t => t.name), ["web_search", "web_fetch"])
  let unproxied_gateway = build_extra_tools(
    model=Deepseek(V4Pro),
    api_key="gateway-key",
    api_url="https://gateway.example/v1",
  )
  assert_eq(unproxied_gateway.map(t => t.name), [])
}
