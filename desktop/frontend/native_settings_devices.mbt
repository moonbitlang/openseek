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
      settings_device_bridges(self.devices),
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

///|
extern "js" fn listen_settings_devices(
  on_visibility : (Bool) -> Unit,
  perform : (String, String) -> Bool,
) -> () -> Unit =
  #|(onVisibility, perform) => {
  #|  // WebKit owns dialog presentation, including the Add a device dialog.
  #|  const dialogs = document.getElementsByTagName('dialog');
  #|  function exposed() {
  #|    const open = Array.from(dialogs).filter(dialog => dialog.open);
  #|    return open.length === 1 && open[0].hasAttribute('data-native-settings-devices');
  #|  }
  #|  let visible = false;
  #|  function sync() {
  #|    const next = exposed();
  #|    if (next !== visible) { visible = next; onVisibility(next); }
  #|  }
  #|  const observer = new MutationObserver(sync);
  #|  observer.observe(document, {subtree: true, attributes: true, attributeFilter: ['open', 'data-native-settings-devices']});
  #|  window.consoleSettingsDevicesV1 = {perform: (token, id) => exposed() && perform(token, id)};
  #|  sync();
  #|  return () => { observer.disconnect(); delete window.consoleSettingsDevicesV1; };
  #|}

///|
priv suberror NativeDeviceForm {
  NativeDeviceForm(NativeSettingsDevices)
}

///|
fn NativeSettingsDevices::subscription(
  self : NativeSettingsDevices,
  emit : @cmd.Emit[Msg],
  publish : (String) -> Unit,
) -> @sub.Sub {
  @sub.custom_sub("native-settings-devices", Local, NativeDeviceForm(self), (
    payload,
    scheduler,
  ) => {
    guard payload is NativeDeviceForm(initial) else { return None }
    let mut current = initial
    let mut token : String? = None
    let mut accepted = false
    fn hide() {
      if token is Some(_) {
        token = None
        publish("null")
      }
    }
    fn show() {
      let value = @repo_uuid.mint()
      token = Some(value)
      accepted = false
      let snapshot : DeviceSettingsSnapshot = {
        token: value,
        form: current.form,
      }
      publish(ToJson::to_json(snapshot).stringify())
    }
    let stop = listen_settings_devices(
      visible => if visible { show() } else { hide() },
      (received, id) => {
        guard !accepted &&
          token == Some(received) &&
          current.form.action(id) is Some(action) else {
          return false
        }
        // An action opens a dialog or changes the roster. Reserve this snapshot
        // before dispatch so a second tap can't act behind the opening dialog.
        accepted = true
        scheduler.add(emit(InvokeSettingsDevice(current, action)))
        true
      },
    )
    Some({
      unload: _ => {
        stop()
        hide()
      },
      update_tagger: payload => {
        if payload is NativeDeviceForm(next) && next != current {
          current = next
          if token is Some(_) {
            show()
          }
        }
      },
    })
  })
}
