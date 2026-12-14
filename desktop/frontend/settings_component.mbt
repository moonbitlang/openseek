///|
fn available_settings_sections(
  desktop : Bool,
  host : Bool,
  account : Bool,
) -> Array[SettingsSection] {
  let sections : Array[SettingsSection] = [
    General,
    Appearance,
    Engine,
    Connectors,
    Remote,
    Data,
  ]
  sections.filter(section => section.available(desktop~, host~, account~))
}

///|
fn settings_component(
  state : @rabbita.Val[Model],
  device : @rabbita.Val[DeviceState?],
  api : @rabbita.Val[ApiSettingsInput],
  dispatch : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let locale = state.map(model => model.locale)
  let available = state
    .map(m => m.is_desktop)
    .map3(
      state.map(Model::has_host),
      state.map(m => m.account is Some(_)),
      available_settings_sections,
    )
  let bridges = state.map(m => m.devices).map(settings_device_bridges)
  if @mobile_shell.owns(SettingsNavigation) {
    return state
      .map(model => {
        if !model.settings_open ||
          model.settings_overview ||
          (
            @mobile_shell.owns(SettingsDevices) &&
            model.settings_devices_account() is Some(_)
          ) ||
          (
            @mobile_shell.owns(SettingsMCP) &&
            model.settings_mcp_account() is Some(_)
          ) {
          None
        } else {
          Some(model.settings_section)
        }
      })
      .switch_by(
        section => {
          match section {
            Some(section) =>
              settings_section_component(
                state, device, api, bridges, locale, section, dispatch,
              )
            None => @rabbita.Val::constant(@html.nothing)
          }
        },
        by=section => section.map_or("", section => section.id()),
      )
  }
  @settings_tabs.component(
    state.map(m => m.settings_section),
    locale,
    state.map(m => m.narrow),
    available,
    dispatch.map(section => OpenSettingsAt(section)),
    section => {
      settings_section_component(
        state, device, api, bridges, locale, section, dispatch,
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
  dispatch : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  match section {
    General => {
      let account = state
        .map(m => m.account_controls)
        .view5(
          state.map(m => m.account).map(session => session.map(a => a.user)),
          state.map(m => m.is_desktop),
          state.map(m => m.console.busy),
          locale,
          (controls, user, desktop, busy, locale) => {
            settings_account_banner(
              dispatch, controls, user, desktop, busy, locale,
            )
          },
        )
      let language = state
        .map(m => m.display.language)
        .view4(
          locale,
          state.map(m => m.select_menu),
          state.map(m => {
            if m.has_host() {
              None
            } else {
              Some(m.cloud_followup_behavior)
            }
          }),
          (language, locale, menu, followup) => {
            settings_language_rows(dispatch, language, locale, menu, followup)
          },
        )
      let notifications = state
        .map(m => m.display.notification_corner)
        .view4(
          locale,
          state.map(m => m.select_menu),
          state.map(m => {
            if !m.is_desktop && m.account is Some(_) {
              Some(m.account_controls.web_push)
            } else {
              None
            }
          }),
          (corner, locale, menu, push) => {
            settings_notifications_rows(dispatch, corner, locale, menu, push)
          },
        )
      let updates = state
        .map(m => (m.is_desktop, m.app_version))
        .view4(
          locale,
          state.map(m => m.fps_overlay_enabled),
          state.map(m => m.self_update),
          (app, locale, fps, update) => {
            if app.0 {
              settings_updates_group(dispatch, locale, app.1, update, fps)
            } else {
              @html.nothing
            }
          },
        )
      let shortcuts = state
        .map(m => (!m.native_sidebar && !m.is_android_app, m.is_apple))
        .view2(locale, (platform, locale) => {
          if platform.0 {
            settings_keyboard_shortcuts_row(
              dispatch,
              locale,
              is_apple=platform.1,
            )
          } else {
            @html.nothing
          }
        })
      let preferences = language.view4(notifications, shortcuts, locale, (
        language,
        notifications,
        shortcuts,
        locale,
      ) => {
        @ui.form_section(@settings.text(locale, Preferences), [
          language, notifications, shortcuts,
        ])
      })
      account.view3(preferences, updates, (account, preferences, updates) => {
        @html.fragment([account, preferences, updates])
      })
    }
    Appearance =>
      state
      .map(m => (m.display, !m.native_sidebar))
      .view3(locale, state.map(m => m.select_menu), (display, locale, menu) => {
        settings_appearance_groups(
          dispatch,
          display.0,
          locale,
          menu,
          show_sidebar_layout=display.1,
        )
      })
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
      let endpoint = api.map(api => {
        @html.fragment([
          if !api.loaded {
            @html.div(
              class="page-subtitle",
              @settings.text(api.locale, @settings.LoadingSettings),
            )
          } else {
            @html.nothing
          },
          @ui.form_section(
            @settings.text(api.locale, ApiModels),
            api_settings_rows(dispatch, api, id_prefix="settings-api"),
          ),
        ])
      })
      endpoint.view2(preferences, (endpoint, preferences) => {
        @html.fragment([endpoint, preferences])
      })
    }
    Remote => {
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
        state.map(m => m.account_controls),
        (locale, url, access, error, signed_in, account) => {
          remote_access_settings(
            dispatch, locale, url, access, error, signed_in, account,
          )
        },
      )
      let device_rows = state
        .map(m => m.devices)
        .map(devices => devices.map(Device::settings_summary))
      let devices = locale.view4(
        state.map(m => m.console),
        state.map(Model::is_relay_console),
        device_rows,
        (locale, console, relay, device_rows) => {
          settings_devices(locale, console, relay, device_rows).view(dispatch)
        },
      )
      state
      .map(m => m.is_desktop)
      .view4(ssh, remote, devices, (desktop, ssh, remote, devices) => {
        if desktop {
          @html.fragment([ssh, remote])
        } else {
          devices
        }
      })
    }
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
    Data => {
      let privacy = state
        .map(m => m.account is Some(_))
        .view4(
          state.map(m => m.account_controls),
          state.map(m => m.console.busy),
          locale,
          (signed_in, account, busy, locale) => {
            if signed_in {
              @ui.form_section(@settings.text(locale, Privacy), [
                settings_privacy_row(
                  Improvement,
                  dispatch,
                  account,
                  busy,
                  locale,
                ),
                settings_privacy_row(
                  BackgroundAccess,
                  dispatch,
                  account,
                  busy,
                  locale,
                ),
              ])
            } else {
              @html.nothing
            }
          },
        )
      let archives = @archived_chats.component(
        locale,
        archive_groups_value(state, locale),
        state.map(m => m.archived_chats_query),
        dispatch.map(query => ArchivedChatsQueryChanged(query)),
        archived_chats_actions(dispatch),
      )
      privacy.view2(archives, (privacy, archives) => {
        @html.fragment([privacy, archives])
      })
    }
  }
}
