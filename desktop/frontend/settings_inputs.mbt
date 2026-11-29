///|
#derive(Eq)
priv struct FollowupSettingsInput {
  locale : @i18n.Locale
  select_menu : SelectMenu?
  behavior : FollowupBehavior
  disabled : Bool
}

///|
fn Model::followup_settings_input(self : Model) -> FollowupSettingsInput {
  {
    locale: self.locale,
    select_menu: self.select_menu,
    behavior: self.followup_behavior(),
    disabled: self.has_host() && !self.host_settings_loaded(),
  }
}

///|
#derive(Eq)
priv struct GeneralSettingsInput {
  locale : @i18n.Locale
  minimal_transcript : Bool
  select_menu : SelectMenu?
  language : @i18n.Preference
  theme : Theme
  app_font_size : AppFontSize?
  notification_corner : NotificationCorner
  tree_layout : @fileeditor.TreeLayout
  followup : FollowupSettingsInput?
}

///|
fn Model::general_settings_input(self : Model) -> GeneralSettingsInput {
  {
    locale: self.locale,
    minimal_transcript: self.minimal_transcript,
    select_menu: self.select_menu,
    language: self.language,
    theme: self.theme,
    app_font_size: self.app_font_size,
    notification_corner: self.notification_corner,
    tree_layout: self.tree_layout,
    followup: if self.has_host() {
      None
    } else {
      Some(self.followup_settings_input())
    },
  }
}

///|
#derive(Eq)
priv struct ApiSettingsInput {
  locale : @i18n.Locale
  focused : @interop.ChannelId
  is_desktop : Bool
  select_menu : SelectMenu?
  provider : ApiProvider
  ready : Bool
  loaded : Bool
  custom_url : String
  key_saved : Bool
  setup_api_key : String
  custom_model : CustomModelDraft?
  models : Array[@protocol.CustomModel]
  can_probe : Bool
  probe : ApiConnectionProbe?
}

///|
fn Model::api_settings_input(self : Model) -> ApiSettingsInput {
  let host = self.host_settings()
  {
    locale: self.locale,
    focused: self.focused,
    is_desktop: self.is_desktop,
    select_menu: self.select_menu,
    provider: self.api_provider(),
    ready: self.api_ready(),
    loaded: host is Some(_),
    custom_url: host.map_or("", settings => {
      settings.endpoint.config(Custom).api_url.unwrap_or("")
    }),
    key_saved: host is Some(settings) && settings.endpoint.key_saved(),
    setup_api_key: self.setup_api_key,
    custom_model: self.custom_model,
    models: self.custom_models(),
    can_probe: self.api_connection_probe_payload() is Some(_),
    probe: self.api_connection_probe.bind(probe => {
      self.current_api_connection_probe(model_id=probe.payload.model)
    }),
  }
}

///|
#derive(Eq)
priv struct CodexAccountInput {
  locale : @i18n.Locale
  focused : @interop.ChannelId
  connection : String
  account : String
  signed_in : Bool
  sign_in_required : Bool
  busy : Bool
  auth_url : String?
}

///|
#derive(Eq)
priv struct EngineSettingsInput {
  api : ApiSettingsInput
  codex : CodexAccountInput
  host_error : String?
  saving : Bool
  default_prompt : @prompt.Model
  max_steps : String
  followup : FollowupSettingsInput
}

///|
fn Model::engine_settings_input(self : Model) -> EngineSettingsInput {
  {
    api: self.api_settings_input(),
    codex: {
      locale: self.locale,
      focused: self.focused,
      connection: self.codex.connection_label(locale=self.locale),
      account: self.codex.account_label(locale=self.locale),
      signed_in: self.codex.signed_in(),
      sign_in_required: self.codex.sign_in_required(),
      busy: self.codex.is_busy() || self.codex_project_adoption_pending(),
      auth_url: self.codex.pending_auth_url(),
    },
    host_error: self.host_settings_error(),
    saving: self.host_settings_saving(),
    default_prompt: self.default_prompt,
    max_steps: self.max_steps,
    followup: self.followup_settings_input(),
  }
}

///|
#derive(Eq)
priv struct AccountSettingsInput {
  locale : @i18n.Locale
  account : @protocol.AccountUser?
  remote_connecting : Bool
  busy : Bool
  account_login : AccountLogin?
  is_desktop : Bool
  account_preferences : AccountPreferences
  web_push : @web_push.State
  account_error : @account_failure.Failure?
}

///|
fn Model::account_settings_input(self : Model) -> AccountSettingsInput {
  {
    locale: self.locale,
    account: self.account.map(account => account.user),
    remote_connecting: self.remote_connecting,
    busy: self.console.busy,
    account_login: self.account_login,
    is_desktop: self.is_desktop,
    account_preferences: self.account_preferences,
    web_push: self.web_push,
    account_error: self.account_error,
  }
}

///|
#derive(Eq)
priv struct DevicesSettingsInput {
  locale : @i18n.Locale
  console : ConsoleState
  relay : Bool
  bridges : Map[String, BridgeState]
}

///|
#derive(Eq)
priv struct SettingsSshHost {
  host : @protocol.SshProfile
  online : Bool
  connecting : Bool
  authenticating : Bool
  status : String
}

///|
#derive(Eq)
priv struct ConnectionsSettingsInput {
  locale : @i18n.Locale
  hosts : Array[SettingsSshHost]
  ssh_error : String?
  console_url : String?
  remote_access : RemoteAccess?
  remote_access_error : String?
  signed_in : Bool
  remote_connecting : Bool
}

///|
fn Model::connections_settings_input(self : Model) -> ConnectionsSettingsInput {
  {
    locale: self.locale,
    hosts: self.ssh_ui.hosts.map(host => {
      host,
      online: self.ssh_online(host.id),
      connecting: self.ssh_ui.connecting.contains(host.id),
      authenticating: self.ssh_ui.authentication.contains(host.id),
      status: ssh_connection_status(self, host.id),
    }),
    ssh_error: self.ssh_ui.error,
    console_url: self.console_url,
    remote_access: self.remote_access,
    remote_access_error: self.remote_access_error,
    signed_in: self.account is Some(_),
    remote_connecting: self.remote_connecting,
  }
}

///|
#derive(Eq)
priv struct SystemSettingsInput {
  locale : @i18n.Locale
  fps_overlay_enabled : Bool
  app_version : String
  update_ux : UpdateUx
}
