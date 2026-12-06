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
    OpenAIOAuthStatusLoaded(
      live_status,
      connection_generation=None,
      request_generation=None,
    ),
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
  assert_eq(conv.engine_model, Custom("gpt-6.2-sol", context_window=500_000))
  assert_eq(ready.selected_model_name(conv.engine_model), "GPT-6.2-Sol")
  assert_true(ready.openseek_reasoning_chip(conv) is Some(_))
  assert_eq(
    ready.thinking_for(conv.device, conv.engine_model, ThinkingOff),
    Some(ThinkingOff),
  )
  assert_eq(
    ready.thinking_for(conv.device, conv.engine_model, ThinkingMax),
    Some(ThinkingMax),
  )
  assert_true(ready.composer_input().presentation.images_enabled)

  // Switch to the second live model (text-only, no reasoning levels) and verify
  // context_window is preserved from the live catalog.
  let (_, text_only) = update(
    dispatch,
    ModelPicked("openseek:gpt-6.1-terra"),
    ready,
  )
  guard text_only.active_conversation() is Some(conv2) else {
    fail("expected active conversation")
  }
  assert_eq(conv2.engine_model, Custom("gpt-6.1-terra", context_window=350_000))
  assert_eq(text_only.selected_model_name(conv2.engine_model), "GPT-6.1-Terra")
  assert_true(text_only.openseek_reasoning_chip(conv2) is None)
  assert_eq(
    text_only.thinking_for(conv2.device, conv2.engine_model, ThinkingMax),
    None,
  )
  assert_false(text_only.composer_input().presentation.images_enabled)
}

///|
test "openai oauth preserves saved non-first model across BridgeReady race and ignores stale RPC replies" {
  let dispatch = test_dispatch()
  let saved_second = @deepseek.Custom("gpt-6.1-terra", context_window=350_000)
  let base = test_model()
  let boot = {
    ..base,
    default_model: saved_second,
    conversations: base.conversations.map(c => {
      ..c,
      engine_model: saved_second,
    }),
  }

  // BridgeReady resets openai_oauth and bumps connection_generation & request_generation.
  let (_, reconnected) = update_dev(dispatch, BridgeReady, boot)
  assert_false(reconnected.openai_oauth().loaded)
  let conn_gen = reconnected.focused_connection_generation()
  let req_gen = reconnected
    .focused_device()
    .map_or(0, dev => dev.openai_oauth_request_generation)

  // HostSettingsLoaded arrives BEFORE OpenAIOAuthStatusLoaded: must NOT wipe saved_second.
  let settings = HostSettings::from_status({
    revision: 1,
    provider: "openai_oauth",
    providers: { "openai_oauth": { api_url: None, has_api_key: true, } },
    models: [],
    followup_behavior: "steer",
    prompt_source: "builtin_moonbit_guide",
    custom_prompt: "",
  })
  let (_, after_settings) = update_dev(
    dispatch,
    HostSettingsLoaded(settings, connection_generation=Some(conn_gen)),
    reconnected,
  )
  assert_eq(after_settings.default_model, saved_second)

  // Stale RPC reply from old connection_generation is ignored.
  let stale_signed_out : @protocol.OpenAIOAuthStatusPayload = {
    signed_in: false,
    account_id: None,
    email: None,
    plan_type: None,
    login_in_progress: false,
    authorize_url: None,
    loopback_listening: false,
    models: [],
    models_error: None,
    last_error: Some("stale"),
  }
  let (_, after_stale) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      stale_signed_out,
      connection_generation=Some(conn_gen - 1),
      request_generation=Some(req_gen),
    ),
    after_settings,
  )
  assert_false(after_stale.openai_oauth().loaded)
  assert_eq(after_stale.openai_oauth().last_error, None)

  // Live catalog arrives: saved_second is preserved (not overwritten by models[0]).
  let live_status : @protocol.OpenAIOAuthStatusPayload = {
    signed_in: true,
    account_id: Some("acct-ui-2"),
    email: Some("dev@example.com"),
    plan_type: Some("pro"),
    login_in_progress: false,
    authorize_url: None,
    loopback_listening: false,
    models: [
      {
        slug: "gpt-6.2-sol",
        display_name: "GPT-6.2-Sol",
        description: None,
        context_window: Some(500_000),
        default_reasoning_level: Some("high"),
        supported_reasoning_levels: ["low", "high"],
        supports_images: true,
      },
      {
        slug: "gpt-6.1-terra",
        display_name: "GPT-6.1-Terra",
        description: None,
        context_window: Some(350_000),
        default_reasoning_level: None,
        supported_reasoning_levels: [],
        supports_images: false,
      },
    ],
    models_error: None,
    last_error: None,
  }
  let (_, synced) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      live_status,
      connection_generation=Some(conn_gen),
      request_generation=Some(req_gen),
    ),
    after_stale,
  )
  assert_eq(synced.default_model, saved_second)
  guard synced.active_conversation() is Some(conv) else {
    fail("expected active conversation")
  }
  assert_eq(conv.engine_model, saved_second)

  // Live broadcast invalidates an older in-flight RPC reply from an earlier request_generation.
  let (_, after_broadcast) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      { ..live_status, login_in_progress: true, },
      connection_generation=None,
      request_generation=None,
    ),
    synced,
  )
  assert_true(after_broadcast.openai_oauth().login_in_progress)
  let (_, after_late_rpc) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      live_status,
      connection_generation=Some(conn_gen),
      request_generation=Some(req_gen),
    ),
    after_broadcast,
  )
  assert_true(after_late_rpc.openai_oauth().login_in_progress)
}
