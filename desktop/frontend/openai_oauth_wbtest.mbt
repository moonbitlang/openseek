///|
test "openai oauth provider dynamically lists live models, aligns fresh chats, and reflects image/reasoning metadata" {
  let dispatch = test_dispatch()
  let (_, switched) = update(
    dispatch,
    ProviderChanged("openai_oauth"),
    test_model(),
  )
  assert_true(switched.api_provider() is OpenAIOAuth)
  assert_false(switched.api_ready())

  // Signed in with two dynamically fetched live models (one multimodal + reasoning, one text-only).
  let live_status : @protocol.OpenAIOAuthStatusPayload = {
    signed_in: true,
    account_id: Some("acct-ui-1"),
    email: Some("dev@example.com"),
    plan_type: Some("pro"),
    login_in_progress: false,
    authorize_url: None,
    loopback_listening: false,
    models: [
      {
        slug: "gpt-6.2-sol",
        display_name: "GPT-6.2-Sol",
        description: Some("Flagship"),
        context_window: Some(500_000),
        default_reasoning_level: Some("high"),
        supported_reasoning_levels: ["low", "medium", "high", "xhigh"],
        supports_images: true,
      },
      {
        slug: "gpt-6.1-terra",
        display_name: "GPT-6.1-Terra",
        description: Some("Fast text model"),
        context_window: Some(350_000),
        default_reasoning_level: None,
        supported_reasoning_levels: [],
        supports_images: false,
      },
    ],
    models_error: None,
    last_error: None,
  }
  let (_, with_oauth) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(live_status),
    switched,
  )
  let settings = HostSettings::from_status({
    revision: 2,
    provider: "openai_oauth",
    providers: { "openai_oauth": { api_url: None, has_api_key: true, } },
    models: [],
    followup_behavior: "steer",
    prompt_source: "builtin_moonbit_guide",
    custom_prompt: "",
  })
  let (_, ready) = update_dev(
    dispatch,
    HostSettingsApplied(settings, connection_generation=0),
    with_oauth,
  )
  assert_true(ready.api_ready())
  guard ready.active_conversation() is Some(conv) else {
    fail("expected active conversation")
  }
  // Fresh conversation auto-aligned to first live model without any hardcoded OpenAI default.
  assert_eq(conv.engine_model, Custom("gpt-6.2-sol", context_window=500_000))
  assert_eq(ready.selected_model_name(conv.engine_model), "GPT-6.2-Sol")
  assert_true(ready.openseek_reasoning_chip(conv) is Some(_))
  assert_true(ready.composer_input().presentation.images_enabled)

  // Switch to the second live model (text-only, no reasoning levels).
  let (_, text_only) = update(
    dispatch,
    ModelPicked("openseek:gpt-6.1-terra"),
    ready,
  )
  guard text_only.active_conversation() is Some(conv2) else {
    fail("expected active conversation")
  }
  assert_eq(conv2.engine_model.to_string(), "gpt-6.1-terra")
  assert_eq(text_only.selected_model_name(conv2.engine_model), "GPT-6.1-Terra")
  assert_true(text_only.openseek_reasoning_chip(conv2) is None)
  assert_false(text_only.composer_input().presentation.images_enabled)
}
