///|
fn settings_component(
  state : @rabbita.Val[Model],
  device : @rabbita.Val[DeviceState?],
  api : @rabbita.Val[ApiSettingsInput],
  entry : SettingsSection,
  dispatch : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let locale = state.map(model => model.locale)
  let enter = (section : SettingsSection) => {
    if section is Connectors {
      dispatch(RefreshConnectors)
    } else {
      @cmd.none
    }
  }
  let available = state
    .map(m => m.is_desktop)
    .map3(state.map(Model::has_host), state.map(m => m.account is Some(_)), (
      desktop,
      host,
      account,
    ) => {
      let sections : Array[SettingsSection] = [
        General,
        Engine,
        Account,
        Devices,
        Connections,
        Connectors,
        ArchivedChats,
        SystemSettings,
      ]
      sections.filter(section => section.available(desktop~, host~, account~))
    })
  let bridges = state
    .map(m => m.devices)
    .map(devices => {
      Map::from_array(devices.map(dev => (dev.channel, dev.bridge)))
    })
  @settings_tabs.component(
    entry,
    locale,
    state.map(m => m.narrow),
    available,
    state.map(m => m.select_menu is Some(_)),
    dispatch(CloseSelectMenu),
    enter,
    (section, select) => {
      settings_section_component(
        state, device, api, bridges, locale, section, select, dispatch,
      )
    },
  )
}

///|
fn settings_section_component(
  state : @rabbita.Val[Model],
  device : @rabbita.Val[DeviceState?],
  api : @rabbita.Val[ApiSettingsInput],
  bridges : @rabbita.Val[Map[@interop.ChannelId, BridgeState]],
  locale : @rabbita.Val[@i18n.Locale],
  section : SettingsSection,
  select : @cmd.Emit[SettingsSection],
  dispatch : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  match section {
    General =>
      state
      .map(model => (model.display, !model.native_sidebar))
      .view4(
        locale,
        state.map(model => model.select_menu),
        state.map(model => {
          if model.has_host() {
            None
          } else {
            Some(model.cloud_followup_behavior)
          }
        }),
        (display, locale, menu, followup) => {
          let (prefs, show_sidebar_layout) = display
          settings_general_group(
            dispatch,
            prefs,
            locale,
            menu,
            followup,
            show_sidebar_layout~,
          )
        },
      )
    Engine => {
      let preferences = locale.view5(
        device.map(d => d.map(d => d.host_settings)),
        state.map(m => m.default_prompt),
        state.map(m => m.max_steps),
        state.map(m => m.select_menu),
        (locale, host, prompt, steps, menu) => {
          engine_preferences_section(
            dispatch, locale, host, prompt, steps, menu,
          )
        },
      )
      let codex = state
        .map(m => m.codex)
        .map(c => c.account_status())
        .view4(
          locale,
          state.map(m => m.focused),
          state.map(Model::codex_project_adoption_pending),
          (status, locale, channel, adopting) => {
            @ui.form_section(
              icon=@icons.icon_terminal_circle,
              "Codex",
              codex_account_rows(dispatch, status, locale, channel, adopting),
            )
          },
        )
      let endpoint = api.map(api => {
        let subtitle = if !api.loaded {
          @settings.LoadingSettings
        } else if api.ready {
          @settings.RuntimeSettings
        } else {
          match api.provider {
            Deepseek => @settings.DeepseekKey
            MoonBit365 => @settings.MoonBit365AccountSignIn
            Glm => @settings.GlmKey
            OpenRouter => @settings.OpenRouterKey
            Custom => @settings.CustomEndpoint
          }
        }
        (
          @html.div(class="page-subtitle", @settings.text(api.locale, subtitle)),
          @ui.form_section(
            icon=icon_key,
            "API",
            api_settings_rows(dispatch, api, id_prefix="settings-api"),
          ),
        )
      })
      endpoint.view3(preferences, codex, (endpoint, preferences, codex) => {
        @html.fragment([endpoint.0, preferences, endpoint.1, codex])
      })
    }
    Account =>
      state
      .map(m => m.account_controls)
      .view5(
        state.map(m => m.account).map(session => session.map(a => a.user)),
        state.map(m => m.is_desktop),
        state.map(m => m.console.busy),
        locale,
        (account, user, desktop, busy, locale) => {
          @ui.form_section(
            icon=@icons.icon_account,
            section.label(locale),
            settings_account_rows(
              dispatch, account, user, desktop, busy, locale,
            ),
          )
        },
      )
    Connections => {
      let ssh = locale.view3(state.map(m => m.ssh_ui), bridges, (
        locale,
        ssh,
        bridges,
      ) => ssh_settings(dispatch, locale, ssh, bridges))
      let remote = locale.view6(
        state.map(m => m.console_url),
        state.map(m => m.remote_access),
        state.map(m => m.remote_access_error),
        state.map(m => m.account is Some(_)),
        state.map(m => m.account_controls.connecting),
        (locale, url, access, error, signed_in, connecting) => {
          remote_access_settings(
            dispatch,
            locale,
            url,
            access,
            error,
            signed_in,
            connecting,
            select(Account),
          )
        },
      )
      ssh.view2(remote, (ssh, remote) => @html.fragment([ssh, remote]))
    }
    Devices =>
      locale.view4(
        state.map(m => m.console),
        state.map(Model::is_relay_console),
        bridges,
        (locale, console, relay, bridges) => {
          settings_devices(dispatch, locale, console, relay, bridges)
        },
      )
    SystemSettings =>
      locale.view4(
        state.map(m => m.app_version),
        state.map(m => m.fps_overlay_enabled),
        state.map(m => m.self_update),
        (locale, app_version, fps_overlay_enabled, self_update) => {
          @html.fragment([
            settings_updates_group(dispatch, locale, app_version, self_update),
            settings_diagnostics_group(dispatch, locale, fps_overlay_enabled),
          ])
        },
      )
    Connectors =>
      locale.view5(
        state.map(m => m.is_desktop),
        state.map(m => m.connectors),
        state.map(m => {
          if m.account is Some(_) {
            Some(m.cloud.epoch)
          } else {
            None
          }
        }),
        state.map(m => m.cloud_connectors),
        (locale, desktop, connectors, epoch, cloud_connectors) => {
          @html.fragment([
            if desktop {
              @connectors.view(
                dispatch.map(msg => Connectors(msg)),
                connectors,
                locale,
              )
            } else {
              @html.nothing
            },
            if epoch is Some(epoch) {
              @connectors.view(
                dispatch.map(msg => CloudConnectors(epoch, msg)),
                cloud_connectors,
                locale,
                cloud=true,
              )
            } else {
              @html.nothing
            },
          ])
        },
      )
    ArchivedChats =>
      @archived_chats.component(
        locale,
        archive_groups_value(state, locale),
        archived_chats_actions(dispatch),
      )
  }
}
