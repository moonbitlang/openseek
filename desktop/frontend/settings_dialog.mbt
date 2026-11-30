///|
fn DeviceMeta::connection_label(
  self : DeviceMeta,
  locale : @i18n.Locale,
  bridge : BridgeState?,
) -> String {
  match bridge {
    Some(Connected) => ssh_text(locale, Connected)
    Some(HostIncompatible) => @settings.text(locale, DeviceIncompatible)
    _ if !self.online => @settings.text(locale, DeviceOffline)
    Some(BridgeLost(_)) => ssh_text(locale, Disconnected)
    _ => ssh_text(locale, Connecting)
  }
}

///|
fn settings_devices(
  dispatch : @cmd.Emit[Msg],
  locale : @i18n.Locale,
  console : ConsoleState,
  relay : Bool,
  bridges : Map[@interop.ChannelId, BridgeState],
) -> @html.Html {
  let rows : Array[@html.Html] = []
  for meta in console.roster {
    let bridge = bridges.get(@interop.ChannelId::of_device(meta.id))
    rows.push(
      @ui.form_row(meta.name, [
        @html.span(
          class=if bridge is Some(Connected) {
            "form-row-status success"
          } else {
            "form-row-status"
          },
          attrs=@html.Attrs::build().role("status"),
          meta.connection_label(locale, bridge),
        ),
        if relay {
          @html.button(
            class="button danger",
            disabled=console.device_removal is Removing(_),
            on_click=dispatch(Console(RemoveDevice(meta.id))),
            @settings.text(
              locale,
              if console.device_removal is Removing(id) && id == meta.id {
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
          locale,
          if console.roster_sync is RosterLoading {
            LoadingDevices
          } else {
            NoDevices
          },
        ),
        [],
      ),
    )
  }
  if console.device_removal is Failed(failure) {
    rows.push(
      @html.pre(
        class="ssh-error ssh-settings-error",
        attrs=@html.Attrs::build().role("alert"),
        failure.text(locale),
      ),
    )
  }
  if console.roster_sync is RosterFailed(failure) {
    rows.push(
      @html.pre(
        class="ssh-error ssh-settings-error",
        attrs=@html.Attrs::build().role("alert"),
        failure.text(locale),
      ),
    )
  }
  @ui.form_section(@icons.icon_vm, @settings.text(locale, Devices), rows, actions=[
    if relay {
      @html.button(
        class="button",
        on_click=dispatch(OpenAddDevice),
        @sidebar_messages.text(locale, AddDevice),
      )
    } else {
      @html.nothing
    },
    @html.button(
      class="button",
      disabled=console.busy || console.roster_sync is RosterLoading,
      on_click=dispatch(Console(RefreshClicked)),
      @sidebar_messages.text(locale, Refresh),
    ),
  ])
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
