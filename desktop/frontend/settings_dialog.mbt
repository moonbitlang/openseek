///|
fn SettingsSection::id(self : SettingsSection) -> String {
  match self {
    General => "general"
    Account => "account"
    Devices => "devices"
    Engine => "engine"
    Connectors => "connectors"
    Connections => "connections"
    ArchivedChats => "archived-chats"
    SystemSettings => "system"
  }
}

///|
fn SettingsSection::label(
  self : SettingsSection,
  locale : @i18n.Locale,
) -> String {
  match self {
    General => @settings.text(locale, General)
    Account => @settings.text(locale, Account)
    Devices => @settings.text(locale, Devices)
    Engine => @settings.text(locale, Engine)
    Connectors => "MCP"
    Connections => @settings.text(locale, Connections)
    ArchivedChats => @archived_chats.text(locale, Title)
    SystemSettings => @settings.text(locale, SystemSettings)
  }
}

///|
fn SettingsSection::available(self : SettingsSection, model : Model) -> Bool {
  match self {
    General | Account | ArchivedChats => true
    Devices => !model.is_desktop && model.account is Some(_)
    Engine => model.has_host()
    Connections | Connectors | SystemSettings => model.is_desktop
  }
}

///|
fn Model::settings_section(self : Model) -> SettingsSection {
  match self.management_dialog {
    Some(Settings(section)) => section
    _ => General
  }
}

///|
fn settings_page(
  dispatch : @cmd.Emit[Msg],
  locale : @i18n.Locale,
  selected : SettingsSection,
  narrow : Bool,
  available : Array[SettingsSection],
  contents : Map[SettingsSection, @html.Html],
) -> @html.Html {
  let orientation = if narrow { @rui.TabsHorizontal } else { @rui.TabsVertical }
  let triggers : Array[@html.Html] = []
  let panels : Array[@html.Html] = []
  for section in available {
    let value = section.id()
    let trigger_id = "settings-tab-" + value
    let panel_id = "settings-panel-" + value
    let label = section.label(locale)
    triggers.push(
      @rui.tabs_trigger(
        value~,
        selected=section == selected,
        id=trigger_id,
        controls=panel_id,
        on_value_change=@cmd.Emit(_ => {
          dispatch(SettingsSectionSelected(section))
        }),
        class="settings-tab",
        style=[
          "flex:none;justify-content:flex-start;text-align:start;min-height:2.5em;padding:0.5em 0.75em;font-size:var(--font-size-md);white-space:var(--settings-tab-white-space,normal);overflow-wrap:anywhere",
        ],
        label,
      ),
    )
    panels.push(
      @rui.tabs_content(
        value~,
        selected=section == selected,
        force_mount=contents.contains(section),
        id=panel_id,
        labelledby=trigger_id,
        class="settings-tab-panel dialog-content",
        style=["font-size:var(--font-size-md)"],
        [
          @html.div(
            class="form-layout",
            [
              ..if section == Engine ||
                section == Connections ||
                section == ArchivedChats ||
                section == SystemSettings {
                [@html.h2(label)]
              } else {
                []
              },
              contents.get(section).unwrap_or(@html.nothing),
            ],
          ),
        ],
      ),
    )
  }
  @rui.tabs_root(
    value=selected.id(),
    orientation~,
    class="settings-page settings-tabs",
    style=[
      "display:grid;grid-template-columns:var(--settings-columns);grid-template-rows:var(--settings-rows);gap:0;align-items:stretch;height:100%;min-height:0",
    ],
    [
      @rui.tabs_list(
        orientation~,
        aria_label=@settings.text(locale, Preferences),
        class="settings-tab-list",
        style=[
          "width:auto;min-width:0;min-height:0;flex:none;gap:var(--space-2);border-radius:0;padding:var(--space-4);overflow:auto;background:transparent;align-items:stretch",
        ],
        triggers,
      ),
      @html.div(class="settings-tab-panels", panels),
    ],
  )
}

///|
fn DeviceMeta::connection_label(
  self : DeviceMeta,
  model : DevicesSettingsInput,
) -> String {
  match model.bridges.get(self.id) {
    Some(Connected) => ssh_text(model.locale, Connected)
    Some(HostIncompatible) => @settings.text(model.locale, DeviceIncompatible)
    _ if !self.online => @settings.text(model.locale, DeviceOffline)
    Some(BridgeLost(_)) => ssh_text(model.locale, Disconnected)
    _ => ssh_text(model.locale, Connecting)
  }
}

///|
fn settings_devices(
  dispatch : @cmd.Emit[Msg],
  model : DevicesSettingsInput,
) -> @html.Html {
  let rows : Array[@html.Html] = []
  for meta in model.console.roster {
    rows.push(
      @ui.form_row(meta.name, [
        @html.span(
          class=if model.bridges.get(meta.id) is Some(Connected) {
            "form-row-status success"
          } else {
            "form-row-status"
          },
          attrs=@html.Attrs::build().role("status"),
          meta.connection_label(model),
        ),
        if model.relay {
          @html.button(
            class="button danger",
            disabled=model.console.device_removal is Removing(_),
            on_click=dispatch(Console(RemoveDevice(meta.id))),
            @settings.text(
              model.locale,
              if model.console.device_removal is Removing(id) && id == meta.id {
                RemovingDevice
              } else {
                RemoveDevice
              },
            ),
          )
        } else {
          @html.nothing
        },
      ]),
    )
  }
  if rows.is_empty() {
    rows.push(
      @ui.form_row(
        @settings.text(
          model.locale,
          if model.console.roster_sync is RosterLoading {
            LoadingDevices
          } else {
            NoDevices
          },
        ),
        [],
      ),
    )
  }
  if model.console.device_removal is Failed(failure) {
    rows.push(
      @html.pre(
        class="ssh-error ssh-settings-error",
        attrs=@html.Attrs::build().role("alert"),
        failure.text(model.locale),
      ),
    )
  }
  if model.console.roster_sync is RosterFailed(failure) {
    rows.push(
      @html.pre(
        class="ssh-error ssh-settings-error",
        attrs=@html.Attrs::build().role("alert"),
        failure.text(model.locale),
      ),
    )
  }
  @ui.form_section(
    @icons.icon_vm,
    @settings.text(model.locale, Devices),
    rows,
    actions=[
      if model.relay {
        @html.button(
          class="button",
          on_click=dispatch(OpenAddDevice),
          @sidebar_messages.text(model.locale, AddDevice),
        )
      } else {
        @html.nothing
      },
      @html.button(
        class="button",
        disabled=model.console.busy ||
          model.console.roster_sync is RosterLoading,
        on_click=dispatch(Console(RefreshClicked)),
        @sidebar_messages.text(model.locale, Refresh),
      ),
    ],
  )
}

///|
fn remove_device_dialog(dispatch : @cmd.Emit[Msg], model : Model) -> @html.Html {
  @rui.dialog(
    id="remove-device-dialog",
    class="dialog-size-small",
    show_close=false,
    on_cancel=dispatch(Console(CancelRemoveDevice)),
    attrs=@html.Attrs::build().aria_labelledby("remove-device-title"),
    [
      @rui.dialog_header(
        @rui.dialog_title(
          id="remove-device-title",
          @settings.text(model.locale, RemoveDevice),
        ),
      ),
      @html.div(
        match model.console.device_removal {
          Confirming(meta) => meta.name
          _ => ""
        },
      ),
      @html.div(@settings.text(model.locale, RemoveDeviceWarning)),
      @rui.dialog_footer([
        @html.button(
          class="button secondary",
          on_click=dispatch(Console(CancelRemoveDevice)),
          @settings.text(model.locale, Cancel),
        ),
        @html.button(
          class="button danger",
          on_click=dispatch(Console(ConfirmRemoveDevice)),
          @settings.text(model.locale, RemoveDevice),
        ),
      ]),
    ],
  )
}
