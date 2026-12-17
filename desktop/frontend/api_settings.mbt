///|
#derive(Eq)
priv struct ApiSettingsInput {
  locale : @i18n.Locale
  focused : @interop.ChannelId
  is_desktop : Bool
  remote_connecting : Bool
  provider : ApiProvider
  ready : Bool
  loaded : Bool
  saving : Bool
  save_error : String?
  custom_url : String
  key_saved : Bool
  setup_api_key : String
  openai_oauth : OpenAIOAuthState
  openai_oauth_callback_input : String
  custom_model : CustomModelDraft?
  models : Array[@protocol.CustomModel]
  can_probe : Bool
  probe : ApiConnectionProbe?
  balance_queryable : Bool
  balance : ApiBalanceState
}

///|
fn api_settings_value(
  state : @rabbita.Val[Model],
  device : @rabbita.Val[DeviceState?],
) -> @rabbita.Val[ApiSettingsInput] {
  let host = device.map(dev => {
    dev.map(d => {
      (d.host_settings, d.bridge, d.connection_generation, d.openai_oauth)
    })
  })
  host.map7(
    state.map(m => m.focused),
    state.map(m => (m.setup_api_key, m.openai_oauth_callback_input)),
    state.map(m => (m.api_connection_probe, m.api_balance)),
    state.map(m => m.custom_model),
    state.map(m => m.locale),
    state.map(m => (m.is_desktop, m.account_controls.connecting)),
    api_settings_input,
  )
}

///|
fn api_settings_input(
  host : (HostSettingsMirror, BridgeState, Int32, OpenAIOAuthState)?,
  focused : @interop.ChannelId,
  key_and_callback : (String, String),
  probe_and_balance : (ApiConnectionProbe?, ApiBalanceState),
  custom_model : CustomModelDraft?,
  locale : @i18n.Locale,
  desktop_remote : (Bool, Bool),
) -> ApiSettingsInput {
  let (key, openai_oauth_callback_input) = key_and_callback
  let (probe, balance) = probe_and_balance
  let (is_desktop, remote_connecting) = desktop_remote
  let settings = host.bind(h => h.0.current)
  let openai_oauth = host.map_or(OpenAIOAuthState::empty(), h => h.3)
  {
    focused,
    locale,
    is_desktop,
    remote_connecting,
    provider: settings.map_or(Deepseek, s => s.endpoint.provider),
    ready: settings is Some(s) && s.endpoint.ready(),
    loaded: settings is Some(_),
    saving: host is Some((mirror, _, _, _)) && !mirror.pending.is_empty(),
    save_error: host.bind(h => h.0.save_error),
    custom_url: settings
    .map(s => s.endpoint.api_url_for(s.endpoint.provider))
    .unwrap_or(""),
    key_saved: settings is Some(s) && s.endpoint.key_saved(),
    setup_api_key: key,
    openai_oauth,
    openai_oauth_callback_input,
    custom_model,
    models: settings.map_or([], s => s.models),
    can_probe: host is Some((mirror, bridge, _, _)) &&
    mirror.probe_payload(bridge, key) is Some(_),
    probe: probe.filter(p => {
      host is Some((mirror, bridge, generation, _)) &&
      p.matches(
        focused,
        generation,
        mirror.probe_payload(bridge, key, model_id=p.payload.model),
      )
    }),
    balance_queryable: host is Some((mirror, bridge, _, _)) &&
    api_balance_queryable_for(focused, bridge, mirror.current),
    balance,
  }
}

///|
fn provider_steps(provider : ApiProvider) -> Array[@settings.Message] {
  match provider {
    Deepseek => [DeepseekStepOne, CreateKey, DeepseekPasteKey]
    MoonBit365 => [MoonBit365StepOne, MoonBit365StepTwo]
    OpenAIOAuth => []
    Glm => [GlmStepOne, CreateKey, GlmPasteKey]
    OpenRouter => [OpenRouterStepOne, OpenRouterPasteKey]
    Custom => [StartEndpoint, EnterEndpoint, OptionalEndpointKey]
    Ollama => [StartEndpoint, EnterEndpoint, OptionalEndpointKey]
  }
}

///|
fn provider_link(provider : ApiProvider) -> (String, @settings.Message)? {
  match provider {
    Deepseek =>
      Some(("https://platform.deepseek.com/api_keys", DeepseekKeysLink))
    Glm => Some(("https://z.ai/manage-apikey/apikey-list", GlmKeysLink))
    _ => None
  }
}

///|
fn provider_options(locale : @i18n.Locale) -> Array[@select.SettingOption] {
  [
    { value: "deepseek", label: @settings.text(locale, DeepseekOfficial), },
    { value: "moonbit365", label: "MoonBit 365", },
    { value: "openai_oauth", label: "OpenAI (ChatGPT)", },
    { value: "glm", label: @settings.text(locale, GlmOfficial), },
    { value: "openrouter", label: "OpenRouter", },
    { value: "custom", label: @settings.text(locale, CustomUrl), },
    { value: "ollama", label: "Ollama (local)", },
  ]
}

///|
fn api_provider_select(
  api : @rabbita.Val[ApiSettingsInput],
  dispatch : @cmd.Emit[Msg],
  id~ : String,
) -> @rabbita.Val[@html.Html] {
  api
  .map(api => {
    if @interop.is_native_ssh(api.focused) {
      None
    } else {
      Some((api.locale, api.provider, api.loaded))
    }
  })
  .switch_by(
    input => {
      guard input is Some((locale, provider, loaded)) else {
        return @rabbita.Val::constant(@html.nothing)
      }
      @select.setting(
        id~,
        options=provider_options(locale),
        selected=provider.wire(),
        aria_label=@settings.text(locale, ApiEndpoint),
        change=dispatch.map(value => ProviderChanged(value)),
        disabled=!loaded,
      )
    },
    by=input => {
      match input {
        None => ""
        Some((locale, provider, loaded)) =>
          "\{locale.tag()}:\{provider.wire()}:\{loaded}"
      }
    },
  )
}
