///|
#derive(Eq)
priv enum SettingsDeviceAction {
  Add
  Refresh
  Remove(String)
}

///|
fn SettingsDeviceAction::id(self : SettingsDeviceAction) -> String {
  match self {
    Add => "add"
    Refresh => "refresh"
    Remove(id) => "remove:" + id
  }
}

///|
fn SettingsDeviceAction::message(self : SettingsDeviceAction) -> Msg {
  match self {
    Add => OpenAddDevice
    Refresh => Console(RefreshClicked)
    Remove(id) => Console(RemoveDevice(id))
  }
}

///|
#derive(Eq)
priv struct SettingsDeviceButton {
  action : SettingsDeviceAction
  label : String
  enabled : Bool
}

///|
#derive(Eq)
priv struct SettingsDeviceRow {
  id : String
  name : String
  status : String
  connected : Bool
  remove : SettingsDeviceButton?
}

///|
#derive(Eq)
priv struct SettingsDevices {
  title : String
  add : SettingsDeviceButton?
  refresh : SettingsDeviceButton
  rows : Array[SettingsDeviceRow]
  empty : String?
  alerts : Array[String]
}

///|
#derive(Eq)
priv struct SettingsDeviceSummary {
  id : String
  name : String
  online : Bool
  bridge : BridgeState?
}

///|
fn Device::settings_summary(self : Device) -> SettingsDeviceSummary {
  {
    id: self.id(),
    name: self.name,
    online: self.is_online(),
    bridge: self.bridge(),
  }
}

///|
fn SettingsDeviceSummary::connection_label(
  self : SettingsDeviceSummary,
  locale : @i18n.Locale,
) -> String {
  match self.bridge {
    Some(Connected) => ssh_text(locale, Connected)
    Some(HostIncompatible) => @settings.text(locale, DeviceIncompatible)
    _ if !self.online => @settings.text(locale, DeviceOffline)
    Some(BridgeLost(_)) => ssh_text(locale, Disconnected)
    _ => ssh_text(locale, Connecting)
  }
}

///|
fn settings_device_bridges(
  devices : Array[Device],
) -> Map[@interop.ChannelId, BridgeState] {
  Map::from_array(
    devices.filter_map(device => {
      device.state.map(dev => (device.channel, dev.bridge))
    }),
  )
}

///|
fn settings_devices(
  locale : @i18n.Locale,
  console : ConsoleState,
  relay : Bool,
  devices : Array[SettingsDeviceSummary],
) -> SettingsDevices {
  let rows : Array[SettingsDeviceRow] = devices.map(device => {
    {
      id: device.id,
      name: device.name,
      status: device.connection_label(locale),
      connected: device.bridge is Some(Connected),
      remove: if relay {
        Some({
          action: Remove(device.id),
          label: @settings.text(
            locale,
            if console.device_removal is Removing(id) && id == device.id {
              RemovingDevice
            } else {
              RemoveDevice
            },
          ),
          enabled: !(console.device_removal is Removing(_)),
        })
      } else {
        None
      },
    }
  })
  let alerts = []
  if console.device_removal is Failed(failure) {
    alerts.push(failure.text(locale))
  }
  if console.roster_sync is RosterFailed(failure) {
    alerts.push(failure.text(locale))
  }
  {
    title: @settings.text(locale, Devices),
    add: if relay {
      Some({
        action: Add,
        label: @sidebar_messages.text(locale, AddDevice),
        enabled: true,
      })
    } else {
      None
    },
    refresh: {
      action: Refresh,
      label: @sidebar_messages.text(locale, Refresh),
      enabled: !console.busy && !console.roster_sync.loading(),
    },
    rows,
    empty: if rows.is_empty() {
      Some(
        @settings.text(
          locale,
          if console.roster_sync.loading() {
            LoadingDevices
          } else {
            NoDevices
          },
        ),
      )
    } else {
      None
    },
    alerts,
  }
}

///|
fn SettingsDeviceButton::view(
  self : SettingsDeviceButton,
  dispatch : @cmd.Emit[Msg],
) -> @html.Html {
  @rui.button(
    variant=if self.action is Remove(_) { Destructive } else { Secondary },
    disabled=!self.enabled,
    on_click=dispatch(self.action.message()),
    self.label,
  )
}

///|
fn SettingsDevices::view(
  self : SettingsDevices,
  dispatch : @cmd.Emit[Msg],
) -> @html.Html {
  let rows = self.rows.map(device => {
    @ui.form_row(device.name, [
      @html.span(
        class=if device.connected {
          "form-row-status success"
        } else {
          "form-row-status"
        },
        attrs=@html.Attrs::build().role("status"),
        device.status,
      ),
      device.remove.map_or(@html.nothing, button => button.view(dispatch)),
    ])
  })
  if self.empty is Some(label) {
    rows.push(@ui.form_row(label, []))
  }
  for alert in self.alerts {
    rows.push(
      @html.pre(
        class="ssh-error ssh-settings-error",
        attrs=@html.Attrs::build().role("alert"),
        alert,
      ),
    )
  }
  @ui.form_section(self.title, rows, actions=[
    self.add.map_or(@html.nothing, button => button.view(dispatch)),
    self.refresh.view(dispatch),
  ])
}
