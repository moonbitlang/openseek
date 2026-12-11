///|
#derive(Eq)
priv struct NativeSettingsMCP {
  account : String
  cloud_epoch : Int32
  state : @connectors.State
  locale : @i18n.Locale
}

///|
fn Model::settings_mcp_account(self : Model) -> String? {
  guard self.settings_connectors_visible() &&
    !self.settings_overview &&
    !self.is_desktop else {
    return None
  }
  self.account.map(account => account.user.user_id)
}

///|
fn Model::native_settings_mcp(self : Model) -> NativeSettingsMCP? {
  guard self.native_toolbar_uncovered() &&
    self.settings_mcp_account() is Some(account) else {
    return None
  }
  Some({
    account,
    cloud_epoch: self.cloud.epoch,
    state: self.cloud_connectors,
    locale: self.locale,
  })
}

///|
fn NativeSettingsMCP::form(self : NativeSettingsMCP) -> @connectors.Form {
  self.state.form(self.locale, cloud=true)
}
