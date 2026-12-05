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
        Appearance,
        Engine,
        Connectors,
        Remote,
        Data,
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
            settings_language_group(dispatch, language, locale, menu, followup)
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
            settings_notifications_group(dispatch, corner, locale, menu, push)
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
      account.view4(language, notifications, updates, (
        account,
        language,
        notifications,
        updates,
      ) => @html.fragment([account, language, notifications, updates]))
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
        let subtitle : @settings.Message? = if !api.loaded {
          Some(@settings.LoadingSettings)
        } else if api.ready {
          None
        } else {
          Some(
            match api.provider {
              Deepseek => @settings.DeepseekKey
              MoonBit365 => @settings.MoonBit365AccountSignIn
              Glm => @settings.GlmKey
              OpenRouter => @settings.OpenRouterKey
              Custom => @settings.CustomEndpoint
            },
          )
        }
        @html.fragment([
          subtitle.map_or(@html.nothing, message => {
            @html.div(
              class="page-subtitle",
              @settings.text(api.locale, message),
            )
          }),
          @ui.form_section(
            icon=icon_key,
            @settings.text(api.locale, ApiModels),
            api_settings_rows(dispatch, api, id_prefix="settings-api"),
          ),
        ])
      })
      endpoint.view3(preferences, codex, (endpoint, preferences, codex) => {
        @html.fragment([endpoint, preferences, codex])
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
      let devices = locale.view4(
        state.map(m => m.console),
        state.map(Model::is_relay_console),
        bridges,
        (locale, console, relay, bridges) => {
          settings_devices(dispatch, locale, console, relay, bridges)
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
        archived_chats_actions(dispatch),
      )
      privacy.view3(archives, locale, (privacy, archives, locale) => {
        @html.fragment([
          privacy,
          @ui.form_section(
            icon=@icons.icon_archive,
            @archived_chats.text(locale, Title),
            [archives],
          ),
        ])
      })
    }
  }
}
