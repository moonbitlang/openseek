///|
#derive(Eq)
priv struct ApiSettingsInput {
  locale : @i18n.Locale
  focused : @interop.ChannelId
  is_desktop : Bool
  remote_connecting : Bool
  select_menu : SelectMenu?
  provider : ApiProvider
  ready : Bool
  loaded : Bool
  saving : Bool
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
  host.map8(
    state.map(m => m.focused),
    state.map(m => (m.setup_api_key, m.openai_oauth_callback_input)),
    state.map(m => (m.api_connection_probe, m.api_balance)),
    state.map(m => m.custom_model),
    state.map(m => m.select_menu),
    state.map(m => m.locale),
    state.map(m => (m.is_desktop, m.account_controls.connecting)),
    (
      host,
      focused,
      key_and_callback,
      probe_and_balance,
      custom_model,
      select_menu,
      locale,
      desktop_remote,
    ) => {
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
        select_menu,
        provider: settings.map_or(Deepseek, s => s.endpoint.provider),
        ready: settings is Some(s) && s.endpoint.ready(),
        loaded: settings is Some(_),
        saving: host is Some((mirror, _, _, _)) && !mirror.pending.is_empty(),
        custom_url: settings
        .bind(s => s.endpoint.config(Custom).api_url)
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
    },
  )
}
