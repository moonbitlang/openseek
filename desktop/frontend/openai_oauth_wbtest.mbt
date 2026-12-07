///|
fn sample_openai_models() -> Array[@protocol.OpenAIOAuthModelInfo] {
  [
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
  ]
}

///|
fn openai_oauth_settings(
  revision~ : Int32 = 2,
  has_api_key~ : Bool = true,
) -> HostSettings {
  HostSettings::from_status({
    revision,
    provider: "openai_oauth",
    providers: { "openai_oauth": { api_url: None, has_api_key, } },
    models: [],
    followup_behavior: "steer",
    prompt_source: "builtin_moonbit_guide",
    custom_prompt: "",
  })
}

///|
fn api_setup_notices(model : Model) -> Array[String] {
  model.composer_input().presentation.context.filter_map(item => {
    match item {
      @composer.ApiSetupNotice(text~) => Some(text)
      _ => None
    }
  })
}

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

  let live_status : @protocol.OpenAIOAuthStatusPayload = {
    signed_in: true,
    account_id: Some("acct-ui-1"),
    email: Some("dev@example.com"),
    plan_type: Some("pro"),
    login_in_progress: false,
    authorize_url: None,
    loopback_listening: false,
    models: sample_openai_models(),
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
  let (_, ready) = update_dev(
    dispatch,
    HostSettingsApplied(openai_oauth_settings(), connection_generation=0),
    with_oauth,
  )
  assert_true(ready.api_ready())
  guard ready.active_conversation() is Some(conv) else {
    fail("expected active conversation")
  }
  assert_eq(conv.engine_model, Custom("gpt-6.2-sol", context_window=500_000))
  assert_eq(ready.selected_model_name(conv.engine_model), "GPT-6.2-Sol")
  guard ready.openseek_reasoning_chip(conv) is Some(chip) else {
    fail("expected reasoning chip")
  }
  assert_eq(chip.selected, "high")
  assert_eq(chip.options.map(option => option.value), [
    "low", "medium", "high", "xhigh",
  ])
  assert_eq(ready.conversation_openai_reasoning(conv), Some("high"))
  assert_eq(
    ready.thinking_for(conv.device, conv.engine_model, ThinkingMax),
    None,
  )
  assert_true(ready.composer_input().presentation.images_enabled)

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
test "openai oauth preserves saved model across BridgeReady, fences stale replies, and keeps mutation errors" {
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

  let (_, reconnected) = update_dev(dispatch, BridgeReady, boot)
  assert_false(reconnected.openai_oauth().loaded)
  let conn_gen = reconnected.focused_connection_generation()
  let req_gen = reconnected
    .focused_device()
    .map_or(0, dev => dev.openai_oauth_generation)

  // HostSettingsLoaded before OpenAIOAuthStatusLoaded preserves saved_second
  // and does not emit premature mismatch/missing notices.
  let (_, after_settings) = update_dev(
    dispatch,
    HostSettingsLoaded(
      openai_oauth_settings(revision=1),
      connection_generation=Some(conn_gen),
    ),
    reconnected,
  )
  assert_eq(after_settings.default_model, saved_second)
  assert_eq(api_setup_notices(after_settings), [])

  // Stale RPC reply from an older connection_generation is ignored.
  let stale : @protocol.OpenAIOAuthStatusPayload = {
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
      stale,
      connection_generation=Some(conn_gen - 1),
      request_generation=Some(req_gen),
    ),
    after_settings,
  )
  assert_false(after_stale.openai_oauth().loaded)

  // Live catalog arrives: saved_second is preserved.
  let live_status : @protocol.OpenAIOAuthStatusPayload = {
    signed_in: true,
    account_id: Some("acct-ui-2"),
    email: Some("dev@example.com"),
    plan_type: Some("pro"),
    login_in_progress: false,
    authorize_url: None,
    loopback_listening: false,
    models: sample_openai_models(),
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

  // Live broadcast while idle invalidates an older passive RPC reply.
  let pending_status : @protocol.OpenAIOAuthStatusPayload = {
    ..stale,
    login_in_progress: true,
    authorize_url: Some("https://auth.openai.com/oauth/authorize?state=abc"),
    loopback_listening: true,
    last_error: None,
  }
  let (_, after_broadcast) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      pending_status,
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

  // Submitting callback stays busy across an intervening broadcast, surfaces
  // its error, and still allows cancelling while in flight.
  let (_, typed) = update(
    dispatch,
    OpenAIOAuthCallbackInputChanged(
      "http://localhost:1455/auth/callback?code=bad&state=wrong",
    ),
    after_late_rpc,
  )
  let (_, submitting) = update(dispatch, OpenAIOAuthSubmitCallback, typed)
  assert_true(submitting.openai_oauth().busy)
  let submit_gen = submitting
    .focused_device()
    .map_or(0, dev => dev.openai_oauth_generation)
  let (_, mid_broadcast) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      pending_status,
      connection_generation=None,
      request_generation=None,
    ),
    submitting,
  )
  assert_true(mid_broadcast.openai_oauth().busy)
  let (_, after_err) = update_dev(
    dispatch,
    OpenAIOAuthActionFailed(
      "OAuth state mismatch",
      connection_generation=conn_gen,
      request_generation=submit_gen,
    ),
    mid_broadcast,
  )
  assert_false(after_err.openai_oauth().busy)
  assert_eq(after_err.openai_oauth().last_error, Some("OAuth state mismatch"))

  // A terminal broadcast arriving while submitting clears busy AND advances
  // generation so a late error from the superseded submit is ignored.
  let (_, submitting_race) = update(
    dispatch,
    OpenAIOAuthSubmitCallback,
    after_err,
  )
  let race_gen = submitting_race
    .focused_device()
    .map_or(0, dev => dev.openai_oauth_generation)
  let (_, browser_won) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      live_status,
      connection_generation=None,
      request_generation=None,
    ),
    submitting_race,
  )
  assert_true(browser_won.openai_oauth().signed_in)
  assert_false(browser_won.openai_oauth().busy)
  let (_, after_stale_submit_err) = update_dev(
    dispatch,
    OpenAIOAuthActionFailed(
      "no OpenAI sign-in is currently in progress",
      connection_generation=conn_gen,
      request_generation=race_gen,
    ),
    browser_won,
  )
  assert_eq(after_stale_submit_err.openai_oauth().last_error, None)

  let (_, submitting_again) = update(
    dispatch,
    OpenAIOAuthSubmitCallback,
    after_err,
  )
  let (_, cancelling) = update(
    dispatch,
    OpenAIOAuthCancelSignIn,
    submitting_again,
  )
  assert_eq(cancelling.openai_oauth_callback_input, "")
}

///|
test "openai oauth composer notices, setup modal lifecycle, and initial status failure recovery" {
  let dispatch = test_dispatch()
  let (_, switched) = update(
    dispatch,
    ProviderChanged("openai_oauth"),
    test_model(),
  )
  let (_, with_settings) = update_dev(
    dispatch,
    HostSettingsApplied(openai_oauth_settings(), connection_generation=0),
    switched,
  )

  // Signed in with empty models -> missing-models notice (not "Not signed in").
  let empty_signed_in : @protocol.OpenAIOAuthStatusPayload = {
    signed_in: true,
    account_id: Some("acct-ui-3"),
    email: Some("dev@example.com"),
    plan_type: Some("pro"),
    login_in_progress: false,
    authorize_url: None,
    loopback_listening: false,
    models: [],
    models_error: None,
    last_error: None,
  }
  let (_, empty_models) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      empty_signed_in,
      connection_generation=None,
      request_generation=None,
    ),
    with_settings,
  )
  assert_false(empty_models.api_ready())
  assert_eq(api_setup_notices(empty_models), [
    @settings.text(empty_models.locale, OpenAIOAuthModelsMissingNotice),
  ])

  // Live models arriving close an Open modal and re-arm a Dismissed modal,
  // without closing a modal that was opened when already ready.
  let loaded_models : @protocol.OpenAIOAuthStatusPayload = {
    ..empty_signed_in,
    models: sample_openai_models(),
  }
  let (_, ready) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      loaded_models,
      connection_generation=None,
      request_generation=None,
    ),
    { ..empty_models, api_setup: Open, },
  )
  assert_true(ready.api_ready())
  assert_false(ready.api_setup.is_open())

  let (_, rearmed) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      loaded_models,
      connection_generation=None,
      request_generation=None,
    ),
    { ..empty_models, api_setup: Dismissed, },
  )
  assert_true(rearmed.api_setup is Armed)

  let (_, still_open) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      loaded_models,
      connection_generation=None,
      request_generation=None,
    ),
    { ..ready, api_setup: Open, },
  )
  assert_true(still_open.api_setup.is_open())

  // Started non-OpenAI chat shows provider-neutral notice, not custom-endpoint copy.
  let pinned_deepseek : Model = {
    ..ready,
    conversations: ready.conversations.map(conv => {
      ..conv,
      engine_model: @deepseek.Deepseek(V4Flash),
    }),
  }
  assert_eq(api_setup_notices(pinned_deepseek), [
    @settings.text(pinned_deepseek.locale, ModelNotOnProviderNotice),
  ])

  // Initial status RPC failure after BridgeReady -> status_unavailable, Retry
  // keeps api_ready() false while in flight, and closes modal on recovery.
  let (_, reconnecting) = update_dev(dispatch, BridgeReady, ready)
  assert_false(
    api_setup_notices(reconnecting).contains(
      @settings.text(reconnecting.locale, ModelNotOnProviderNotice),
    ),
  )
  let conn_gen = reconnecting.focused_connection_generation()
  let req_gen = reconnecting
    .focused_device()
    .map_or(0, dev => dev.openai_oauth_generation)
  let (_, with_host) = update_dev(
    dispatch,
    HostSettingsLoaded(
      openai_oauth_settings(),
      connection_generation=Some(conn_gen),
    ),
    reconnecting,
  )
  let (_, failed) = update_dev(
    dispatch,
    OpenAIOAuthActionFailed(
      "relay unreachable",
      connection_generation=conn_gen,
      request_generation=req_gen,
    ),
    with_host,
  )
  assert_true(failed.openai_oauth().status_unavailable())
  assert_false(failed.api_ready())
  assert_eq(api_setup_notices(failed), [
    @settings.text(failed.locale, OpenAIOAuthModelsMissingNotice),
  ])
  let (_, retrying) = update(dispatch, OpenAIOAuthRefreshModels, {
    ..failed,
    api_setup: Open,
  })
  assert_true(retrying.openai_oauth().status_unavailable())
  assert_false(retrying.api_ready())
  let retry_gen = retrying
    .focused_device()
    .map_or(0, dev => dev.openai_oauth_generation)
  let (_, recovered) = update_dev(
    dispatch,
    OpenAIOAuthStatusLoaded(
      loaded_models,
      connection_generation=Some(conn_gen),
      request_generation=Some(retry_gen),
    ),
    retrying,
  )
  assert_true(recovered.api_ready())
  assert_false(recovered.api_setup.is_open())
}

///|
test "openai oauth reasoning chip uses per-model levels, defaults to default_reasoning_level, and reconciles across model switches" {
  let dispatch = test_dispatch()
  let (_, switched) = update(
    dispatch,
    ProviderChanged("openai_oauth"),
    test_model(),
  )
  let catalog : Array[@protocol.OpenAIOAuthModelInfo] = [
    {
      slug: "gpt-6.2-sol",
      display_name: "GPT-6.2-Sol",
      description: Some("Flagship"),
      context_window: Some(500_000),
      default_reasoning_level: Some("low"),
      supported_reasoning_levels: [
        "low", "medium", "high", "xhigh", "max", "ultra",
      ],
      supports_images: true,
    },
    {
      slug: "gpt-6-luna",
      display_name: "GPT-6-Luna",
      description: Some("Fast"),
      context_window: Some(272_000),
      default_reasoning_level: Some("medium"),
      supported_reasoning_levels: ["low", "medium", "high", "xhigh", "max"],
      supports_images: true,
    },
  ]
  let live_status : @protocol.OpenAIOAuthStatusPayload = {
    signed_in: true,
    account_id: Some("acct-ui-effort"),
    email: Some("dev@example.com"),
    plan_type: Some("pro"),
    login_in_progress: false,
    authorize_url: None,
    loopback_listening: false,
    models: catalog,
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
  let (_, ready) = update_dev(
    dispatch,
    HostSettingsApplied(openai_oauth_settings(), connection_generation=0),
    with_oauth,
  )
  guard ready.active_conversation() is Some(conv) else {
    fail("expected active conversation")
  }
  // Defaults to gpt-6.2-sol's own default ("low"), NOT DeepSeek's ThinkingHigh.
  guard ready.openseek_reasoning_chip(conv) is Some(initial_chip) else {
    fail("expected reasoning chip")
  }
  assert_eq(initial_chip.selected, "low")
  assert_eq(initial_chip.options.map(o => o.value), [
    "low", "medium", "high", "xhigh", "max", "ultra",
  ])
  let initial_payload = start_payload(
    "hello",
    conv.engine_model,
    ready.conversation_reasoning(conv),
    ready.max_steps,
    conv.session_id,
    "sub-1",
    workspace=conv.project(),
    approval=ApprovalAsk,
    supports_reasoning=false,
    reasoning_effort?=ready.conversation_openai_reasoning(conv),
  )
  assert_eq(initial_payload.thinking, None)
  assert_eq(initial_payload.reasoning_effort, Some("low"))

  // Picking "ultra" in a new chat updates openai_oauth_reasoning without
  // mutating DeepSeek's openseek_reasoning.
  let identity = ready.composer_input().identity
  let (_, picked_ultra) = update(
    dispatch,
    ComposerAction(@composer.ReasoningSelected(identity~, value="ultra")),
    ready,
  )
  assert_eq(picked_ultra.openai_oauth_reasoning, Some("ultra"))
  assert_true(picked_ultra.openseek_reasoning is ThinkingHigh)
  assert_eq(
    picked_ultra.conversation_openai_reasoning(picked_ultra.active()),
    Some("ultra"),
  )

  // Switching to gpt-6-luna (no "ultra") falls back to gpt-6-luna's default ("medium").
  let (_, on_luna) = update(
    dispatch,
    ModelPicked("openseek:gpt-6-luna"),
    picked_ultra,
  )
  guard on_luna.active_conversation() is Some(luna_conv) else {
    fail("expected active conversation")
  }
  guard on_luna.openseek_reasoning_chip(luna_conv) is Some(luna_chip) else {
    fail("expected luna reasoning chip")
  }
  assert_eq(luna_chip.selected, "medium")
  assert_eq(luna_chip.options.map(o => o.value), [
    "low", "medium", "high", "xhigh", "max",
  ])
}
