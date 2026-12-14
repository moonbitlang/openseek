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
  let content = match section {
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
      let language_select = state
        .map(m => m.display.language)
        .map2(locale, (language, locale) => (language, locale))
        .switch_by(
          input => {
            let (language, locale) = input
            @select.setting(
              id="language-select",
              options=[
                { value: "system", label: @settings.text(locale, System), },
                { value: "en", label: "English", },
                { value: "zh-Hans", label: "简体中文", },
                { value: "zh-Hant", label: "繁體中文", },
                { value: "ja", label: "日本語", },
                { value: "es", label: "Español", },
              ],
              selected=language.wire(),
              aria_label=@settings.text(locale, Language),
              change=@cmd.Emit(value => {
                dispatch(LanguageChanged(value, browser_languages()))
              }),
            )
          },
          by=input => {
            let (language, locale) = input
            "\{locale.tag()}:\{language.wire()}"
          },
        )
      let language = language_select.view3(
        locale,
        state.map(m => {
          if m.has_host() {
            None
          } else {
            Some(m.cloud_followup_behavior)
          }
        }),
        (language_select, locale, followup) => {
          settings_language_rows(dispatch, language_select, locale, followup)
        },
      )
      let notifications_select = state
        .map(m => m.display.notification_corner)
        .map2(locale, (corner, locale) => (corner, locale))
        .switch_by(
          input => {
            let (corner, locale) = input
            @select.setting(
              id="notification-corner-select",
              options=[
                {
                  value: "bottom-right",
                  label: @settings.text(locale, BottomRight),
                },
                {
                  value: "bottom-left",
                  label: @settings.text(locale, BottomLeft),
                },
                { value: "top-right", label: @settings.text(locale, TopRight), },
                { value: "top-left", label: @settings.text(locale, TopLeft), },
              ],
              selected=corner.wire(),
              aria_label=@settings.text(locale, NotificationCorner),
              change=dispatch.map(value => NotificationCornerChanged(value)),
            )
          },
          by=input => {
            let (corner, locale) = input
            "\{locale.tag()}:\{corner.wire()}"
          },
        )
      let notifications = notifications_select.view3(
        locale,
        state.map(m => {
          if !m.is_desktop && m.account is Some(_) {
            Some(m.account_controls.web_push)
          } else {
            None
          }
        }),
        (notifications_select, locale, push) => {
          settings_notifications_rows(
            dispatch, notifications_select, locale, push,
          )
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
    Appearance => {
      let font_size_select = state
        .map(m => {
          m.display.app_font_size.unwrap_or_else(AppFontSize::current).wire()
        })
        .map2(locale, (selected, locale) => (selected, locale))
        .switch_by(
          input => {
            let (selected, locale) = input
            @select.setting(
              id="font-size-select",
              options=[
                for size in AppFontSizeMinPixels..<=AppFontSizeMaxPixels => {
                  { value: size.to_string(), label: "\{size}px", }
                }
              ],
              selected~,
              aria_label=@settings.text(locale, FontSize),
              change=dispatch.map(value => FontSizeChanged(value)),
            )
          },
          by=input => {
            let (selected, locale) = input
            "\{locale.tag()}:\{selected}"
          },
        )
      state
      .map(m => (m.display, !m.native_sidebar))
      .view3(locale, font_size_select, (display, locale, font_size_select) => {
        settings_appearance_groups(
          dispatch,
          display.0,
          locale,
          font_size_select,
          show_sidebar_layout=display.1,
        )
      })
    }
    Engine => {
      let host = device.map(d => d.map(d => d.host_settings))
      let prompt_rows = @prompt.component(
        state.map(m => m.default_prompt),
        locale,
        dispatch.map(msg => Prompt(msg)),
        ready=host.map(h => h.bind(h => h.current) is Some(_)),
        saving=host.map(h => h is Some(h) && !h.pending.is_empty()),
      )
      let preferences = locale.view4(
        host,
        prompt_rows,
        state.map(m => m.max_steps),
        (locale, host, prompt_rows, steps) => {
          engine_preferences_section(dispatch, locale, host, prompt_rows, steps)
        },
      )
      let provider_select = api_provider_select(
        api,
        dispatch,
        id="settings-api-provider-select",
      )
      let endpoint = api.view2(provider_select, (api, provider_select) => {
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
            api_settings_rows(dispatch, api, provider_select),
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
                settings_privacy_row(dispatch, account, busy, locale),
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
  content.map(body => @html.div(class="settings-content form-layout", [body]))
}
