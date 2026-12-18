///|
#derive(Eq)
priv struct NativeSettingsNavigation {
  account : String?
  account_epoch : Int32
  locale : @i18n.Locale
  page : String
  sections : Array[SettingsSection]
}

///|
fn Model::native_incompatible_tool(self : Model) -> Bool {
  (
    (self.settings_open && self.host_incompatible()) ||
    (self.schedules_dialog_open && self.schedules_host_incompatible())
  ) &&
  @mobile_shell.owns(Recovery)
}

///|
fn Model::settings_navigation_page(self : Model) -> String? {
  guard self.settings_open && !self.is_desktop && !self.host_incompatible() else {
    return None
  }
  Some(
    if self.settings_overview {
      "overview"
    } else {
      self.settings_section.id()
    },
  )
}

///|
fn Model::native_settings_navigation(self : Model) -> NativeSettingsNavigation? {
  guard self.native_toolbar_uncovered() &&
    self.settings_navigation_page() is Some(page) else {
    return None
  }
  Some({
    account: self.account.map(account => account.user.user_id),
    account_epoch: self.account_epoch,
    locale: self.locale,
    page,
    sections: available_settings_sections(
      self.is_desktop,
      self.has_host(),
      self.account is Some(_),
      connectors=!self.is_domestic_web(),
    ),
  })
}

///|
priv enum SettingsNavigationAction {
  Select(SettingsSection)
  Back
  Close
}

///|
fn NativeSettingsNavigation::action(
  self : NativeSettingsNavigation,
  id : String,
) -> SettingsNavigationAction? {
  match id {
    "close" => Some(Close)
    "back" if self.page != "overview" => Some(Back)
    _ if id != self.page =>
      self.sections
      .iter()
      .find_first(section => section.id() == id)
      .map(section => Select(section))
    _ => None
  }
}
