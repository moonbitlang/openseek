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
    models_loading: false,
    models_error: None,
    last_error: None,
  }
  let (_, with_oauth) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      live_status,
      connection_generation=None,
      status_generation=None,
      action_generation=None,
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

  // BridgeReady resets openai_oauth and bumps connection_generation & status/action generations.
  let (_, reconnected) = update_dev(dispatch, BridgeReady, boot)
  assert_false(reconnected.openai_oauth().loaded)
  let conn_gen = reconnected.focused_connection_generation()
  let status_gen = reconnected
    .focused_device()
    .map_or(0, dev => dev.openai_oauth_status_generation)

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
    models_loading: false,
    models_error: None,
    last_error: Some("stale"),
  }
  let (_, after_stale) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      stale_signed_out,
      connection_generation=Some(conn_gen - 1),
      status_generation=Some(status_gen),
      action_generation=None,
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
    models_loading: false,
    models_error: None,
    last_error: None,
  }
  let (_, synced) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      live_status,
      connection_generation=Some(conn_gen),
      status_generation=Some(status_gen),
      action_generation=None,
    ),
    after_stale,
  )
  assert_eq(synced.default_model, saved_second)
  guard synced.active_conversation() is Some(conv) else {
    fail("expected active conversation")
  }
  assert_eq(conv.engine_model, saved_second)

  // Live broadcast invalidates an older in-flight status RPC reply from an earlier status_generation.
  let (_, after_broadcast) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      { ..live_status, login_in_progress: true, },
      connection_generation=None,
      status_generation=None,
      action_generation=None,
    ),
    synced,
  )
  assert_true(after_broadcast.openai_oauth().login_in_progress)
  let (_, after_late_rpc) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      live_status,
      connection_generation=Some(conn_gen),
      status_generation=Some(status_gen),
      action_generation=None,
    ),
    after_broadcast,
  )
  assert_true(after_late_rpc.openai_oauth().login_in_progress)
}

///|
test "openai oauth live broadcasts preserve in-flight mutation errors and allow cancelling callback submission" {
  let dispatch = test_dispatch()
  let (_, switched) = update(
    dispatch,
    ProviderChanged("openai_oauth"),
    test_model(),
  )
  let pending_status : @protocol.OpenAIOAuthStatusPayload = {
    signed_in: false,
    account_id: None,
    email: None,
    plan_type: None,
    login_in_progress: true,
    authorize_url: Some("https://auth.openai.com/oauth/authorize?state=abc"),
    loopback_listening: true,
    models: [],
    models_loading: false,
    models_error: None,
    last_error: None,
  }
  let (_, pending) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      pending_status,
      connection_generation=None,
      status_generation=None,
      action_generation=None,
    ),
    switched,
  )
  let (_, typed) = update(
    dispatch,
    OpenAIOAuthCallbackInputChanged(
      "http://localhost:1455/auth/callback?code=bad&state=wrong",
    ),
    pending,
  )
  let (_, submitting) = update(dispatch, OpenAIOAuthSubmitCallback, typed)
  assert_true(submitting.openai_oauth().is_busy())
  assert_true(submitting.openai_oauth().can_cancel())
  let conn_gen = submitting.focused_connection_generation()
  let action_gen = submitting
    .focused_device()
    .map_or(0, dev => dev.openai_oauth_action_generation)

  // An intervening live status broadcast bumps status_generation, NOT action_generation,
  // so the pending submission stays busy and its subsequent error is NOT dropped.
  let (_, after_broadcast) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      pending_status,
      connection_generation=None,
      status_generation=None,
      action_generation=None,
    ),
    submitting,
  )
  assert_true(after_broadcast.openai_oauth().is_busy())
  assert_true(after_broadcast.openai_oauth().can_cancel())

  let (_, after_error) = update_dev(
    dispatch,
    OpenAIOAuthActionFailed(
      "OAuth state mismatch",
      connection_generation=conn_gen,
      status_generation=None,
      action_generation=Some(action_gen),
    ),
    after_broadcast,
  )
  assert_false(after_error.openai_oauth().is_busy())
  assert_eq(after_error.openai_oauth().last_error, Some("OAuth state mismatch"))

  // Cancelling while SubmittingCallback is still allowed.
  let (_, submitting_again) = update(
    dispatch,
    OpenAIOAuthSubmitCallback,
    after_error,
  )
  assert_true(submitting_again.openai_oauth().can_cancel())
  let (_, cancelling) = update(
    dispatch,
    OpenAIOAuthCancelSignIn,
    submitting_again,
  )
  assert_true(
    cancelling.openai_oauth().pending_action is Some(CancellingSignIn),
  )
}

///|
test "openai oauth closes api setup modal once live models finish loading" {
  let dispatch = test_dispatch()
  let (_, switched) = update(
    dispatch,
    ProviderChanged("openai_oauth"),
    test_model(),
  )
  let settings = HostSettings::from_status({
    revision: 3,
    provider: "openai_oauth",
    providers: { "openai_oauth": { api_url: None, has_api_key: true, } },
    models: [],
    followup_behavior: "steer",
    prompt_source: "builtin_moonbit_guide",
    custom_prompt: "",
  })
  let (_, with_settings) = update_dev(
    dispatch,
    HostSettingsApplied(settings, connection_generation=0),
    switched,
  )
  // Before openai_auth.status arrives (!oauth.loaded), do not flash a premature missing-models notice.
  let preload_notices = with_settings.composer_input().presentation.context.filter_map(item => {
      match item {
        @composer.ApiSetupNotice(text~) => Some(text)
        _ => None
      }
    },
  )
  assert_eq(preload_notices, [])

  // Signed in, models still empty -> api_ready() is false; composer banner reports
  // missing models rather than falsely claiming the user is signed out.
  let empty_signed_in : @protocol.OpenAIOAuthStatusPayload = {
    signed_in: true,
    account_id: Some("acct-ui-3"),
    email: Some("dev@example.com"),
    plan_type: Some("pro"),
    login_in_progress: false,
    authorize_url: None,
    loopback_listening: false,
    models: [],
    models_loading: true,
    models_error: None,
    last_error: None,
  }
  let (_, loading_models) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      empty_signed_in,
      connection_generation=None,
      status_generation=None,
      action_generation=None,
    ),
    with_settings,
  )
  assert_false(loading_models.api_ready())
  let empty_notices = loading_models.composer_input().presentation.context.filter_map(item => {
      match item {
        @composer.ApiSetupNotice(text~) => Some(text)
        _ => None
      }
    },
  )
  assert_eq(empty_notices, [
    @settings.text(loading_models.locale, OpenAIOAuthModelsMissingNotice),
  ])
  let opened : Model = { ..loading_models, api_setup: Open, }
  assert_true(opened.api_setup.is_open())

  // Live models arrive -> api_ready() becomes true and api_setup modal closes automatically.
  let loaded_models : @protocol.OpenAIOAuthStatusPayload = {
    ..empty_signed_in,
    models: [
      {
        slug: "gpt-6.2-sol",
        display_name: "GPT-6.2-Sol",
        description: None,
        context_window: Some(500_000),
        default_reasoning_level: Some("high"),
        supported_reasoning_levels: ["high"],
        supports_images: true,
      },
    ],
    models_loading: false,
  }
  let (_, ready) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      loaded_models,
      connection_generation=None,
      status_generation=None,
      action_generation=None,
    ),
    opened,
  )
  assert_true(ready.api_ready())
  assert_false(ready.api_setup.is_open())

  // A previously Dismissed setup modal re-arms to Armed once live models arrive.
  let dismissed : Model = { ..loading_models, api_setup: Dismissed, }
  let (_, rearmed) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      loaded_models,
      connection_generation=None,
      status_generation=None,
      action_generation=None,
    ),
    dismissed,
  )
  assert_true(rearmed.api_setup is Armed)

  // A started chat pinned to a non-OpenAI model displays provider-neutral copy,
  // not custom-endpoint copy, while OpenAI (ChatGPT) is active.
  let pinned_deepseek : Model = {
    ..ready,
    conversations: ready.conversations.map(conv => {
      ..conv,
      engine_model: @deepseek.Deepseek(V4Flash),
    }),
  }
  let mismatch_notices = pinned_deepseek.composer_input().presentation.context.filter_map(item => {
      match item {
        @composer.ApiSetupNotice(text~) => Some(text)
        _ => None
      }
    },
  )
  assert_eq(mismatch_notices, [
    @settings.text(pinned_deepseek.locale, ModelNotOnProviderNotice),
  ])

  // An unrelated OpenAIOAuthStatusLoaded broadcast when api_ready() was ALREADY
  // true does NOT forcibly close an open setup modal.
  let manual_modal : Model = { ..ready, api_setup: Open, }
  let (_, still_open) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      loaded_models,
      connection_generation=None,
      status_generation=None,
      action_generation=None,
    ),
    manual_modal,
  )
  assert_true(still_open.api_setup.is_open())

  // While host settings are still loading after BridgeReady on a Custom/OAuth
  // model, composer does NOT emit a false ModelNotOnProviderNotice.
  let (_, reconnecting) = update_dev(dispatch, BridgeReady, ready)
  let reconnect_notices = reconnecting.composer_input().presentation.context.filter_map(item => {
      match item {
        @composer.ApiSetupNotice(text~) => Some(text)
        _ => None
      }
    },
  )
  assert_false(
    reconnect_notices.contains(
      @settings.text(reconnecting.locale, ModelNotOnProviderNotice),
    ),
  )

  // Initial openai_auth.status RPC failure marks load_failed, sets api_ready()
  // false, and explains the issue in the composer instead of silently showing Ready.
  let conn_gen = reconnecting.focused_connection_generation()
  let status_gen = reconnecting
    .focused_device()
    .map_or(0, dev => dev.openai_oauth_status_generation)
  let (_, with_host_settings) = update_dev(
    dispatch,
    HostSettingsLoaded(settings, connection_generation=Some(conn_gen)),
    reconnecting,
  )
  let (_, after_status_fail) = update_dev(
    dispatch,
    OpenAIOAuthActionFailed(
      "relay unreachable",
      connection_generation=conn_gen,
      status_generation=Some(status_gen),
      action_generation=None,
    ),
    with_host_settings,
  )
  assert_true(after_status_fail.openai_oauth().status_unavailable())
  assert_false(after_status_fail.api_ready())
  let fail_notices = after_status_fail.composer_input().presentation.context.filter_map(item => {
      match item {
        @composer.ApiSetupNotice(text~) => Some(text)
        _ => None
      }
    },
  )
  assert_eq(fail_notices, [
    @settings.text(after_status_fail.locale, OpenAIOAuthModelsMissingNotice),
  ])

  // Clicking Retry from initial status failure keeps api_ready() false while
  // in flight and closes the setup modal cleanly once live models arrive.
  let modal_on_fail : Model = { ..after_status_fail, api_setup: Open, }
  let (_, retrying) = update(dispatch, OpenAIOAuthRefreshModels, modal_on_fail)
  assert_true(retrying.openai_oauth().status_unavailable())
  assert_false(retrying.api_ready())
  let retry_status_gen = retrying
    .focused_device()
    .map_or(0, dev => dev.openai_oauth_status_generation)
  let retry_action_gen = retrying
    .focused_device()
    .map_or(0, dev => dev.openai_oauth_action_generation)
  let (_, recovered) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      loaded_models,
      connection_generation=Some(conn_gen),
      status_generation=Some(retry_status_gen),
      action_generation=Some(retry_action_gen),
    ),
    retrying,
  )
  assert_true(recovered.api_ready())
  assert_false(recovered.api_setup.is_open())
}
