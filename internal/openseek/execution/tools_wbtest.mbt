///|
test "web_search_target gates official and proxied search credentials" {
  let gateway = "https://gateway.example/v1"
  let m365_chat = "https://moonbit365.com/v1/deepseek/chat/completions"
  let m365_search = "https://moonbit365.com/v1/deepseek/tools/search"
  // DeepSeek model on the official endpoint: reuse the turn's key with default URL.
  assert_true(
    web_search_target(
      model=Deepseek(V4Pro),
      api_key="turn-key",
      deepseek_api_key="dk",
    )
    is Some({ api_key: "turn-key", search_url: None, }),
  )
  // A custom chat endpoint without an explicit search URL disables the tool
  // regardless of provider: the key in hand (and the desktop-exported $DEEPSEEK)
  // may be a gateway credential that must not reach the official search endpoint.
  assert_true(
    web_search_target(
      model=Deepseek(V4Pro),
      api_key="gateway-token",
      api_url=gateway,
      deepseek_api_key="dk",
    )
    is None,
  )
  assert_true(
    web_search_target(
      model=Kimi(K27Code),
      api_key="kimi-key",
      api_url=gateway,
      deepseek_api_key="dk",
    )
    is None,
  )
  // MoonBit 365 proxy supplies an explicit search URL alongside the chat proxy URL.
  assert_true(
    web_search_target(
      model=Deepseek(V4Flash),
      api_key="ts_session_tok",
      api_url=m365_chat,
      deepseek_api_key="ts_session_tok",
      web_search_url=m365_search,
    )
    is Some(
      {
        api_key: "ts_session_tok",
        search_url: Some("https://moonbit365.com/v1/deepseek/tools/search"),
      },
    ),
  )
  // Blank web_search_url behaves as unset and does not bypass the custom api_url gate.
  assert_true(
    web_search_target(
      model=Deepseek(V4Pro),
      api_key="gateway-token",
      api_url=gateway,
      deepseek_api_key="dk",
      web_search_url="   ",
    )
    is None,
  )
  // A Kimi run on its official endpoint falls back to the dedicated $DEEPSEEK credential.
  assert_true(
    web_search_target(
      model=Kimi(K27Code),
      api_key="kimi-key",
      deepseek_api_key="dk",
    )
    is Some({ api_key: "dk", search_url: None, }),
  )
  // Without any DeepSeek credential the tool is simply not registered.
  assert_true(
    web_search_target(model=Kimi(K27Code), api_key="kimi-key") is None,
  )
}
