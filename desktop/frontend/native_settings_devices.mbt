///|
#derive(Eq)
priv struct NativeSettingsDevices {
  account : String
  account_epoch : Int32
  form : SettingsDevices
}

///|
fn Model::settings_devices_account(self : Model) -> String? {
  guard self.settings_dialog_open() &&
    self.settings_section is Remote &&
    !self.is_desktop &&
    !self.host_incompatible() else {
    return None
  }
  self.account.map(account => account.user.user_id)
}

///|
fn Model::native_settings_devices(self : Model) -> NativeSettingsDevices? {
  guard self.native_toolbar_uncovered() &&
    self.settings_devices_account() is Some(account) else {
    return None
  }
  Some({
    account,
    account_epoch: self.account_epoch,
    form: settings_devices(
      self.locale,
      self.console,
      self.is_relay_console(),
      self.devices.map(Device::settings_summary),
    ),
  })
}

///|
impl ToJson for SettingsDeviceButton with fn to_json(button) {
  { "id": button.action.id(), "label": button.label, "enabled": button.enabled }
}

///|
impl ToJson for SettingsDeviceRow with fn to_json(row) {
  {
    "id": row.id,
    "name": row.name,
    "status": row.status,
    "remove": row.remove.map_or(Json::null(), ToJson::to_json),
  }
}

///|
priv struct DeviceSettingsSnapshot {
  token : String
  form : SettingsDevices
}

///|
impl ToJson for DeviceSettingsSnapshot with fn to_json(snapshot) {
  let form = snapshot.form
  {
    "token": snapshot.token,
    "add": form.add.map_or(Json::null(), ToJson::to_json),
    "refresh": ToJson::to_json(form.refresh),
    "devices": form.rows,
    "empty": form.empty.map_or(Json::null(), Json::string),
    "alerts": form.alerts,
  }
}

///|
fn SettingsDevices::action(
  self : SettingsDevices,
  id : String,
) -> SettingsDeviceAction? {
  if self.refresh.enabled && self.refresh.action.id() == id {
    return Some(self.refresh.action)
  }
  if self.add is Some(button) && button.enabled && button.action.id() == id {
    return Some(button.action)
  }
  for row in self.rows {
    if row.remove is Some(button) && button.enabled && button.action.id() == id {
      return Some(button.action)
    }
  }
  None
}
