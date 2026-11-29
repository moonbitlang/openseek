///|
fn settings_component(
  state : @rabbita.Val[Model],
  dispatch : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let locale = state.map(model => model.locale)
  let selected = state.map(model => model.settings_section())
  let available = state.map(model => {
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
    sections.filter(section => section.available(model))
  })
  // Within a Settings visit a previously opened panel retains its inputs and
  // scroll position. The archive filter, in contrast, starts fresh on entry.
  let visited : Set[SettingsSection] = Set([])
  let mounted = selected.map2(available, (selected, available) => {
    visited.insert(selected)
    @vector.from_array(
      available.filter(section => {
        section == selected ||
        (section != ArchivedChats && visited.contains(section))
      }),
    )
  })
  let panels = mounted.assoc_by(
    (section, _) => {
      settings_section_component(state, locale, section, dispatch).map(html => {
        (section, html)
      })
    },
    by=section => section,
  )
  panels.view5(locale, selected, state.map(model => model.narrow), available, (
    panels,
    locale,
    selected,
    narrow,
    available,
  ) => {
    settings_page(
      dispatch,
      locale,
      selected,
      narrow,
      available,
      Map::from_array(panels.to_array()),
    )
  })
}

///|
fn settings_section_component(
  state : @rabbita.Val[Model],
  locale : @rabbita.Val[@i18n.Locale],
  section : SettingsSection,
  dispatch : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  match section {
    General =>
      state
      .map(Model::general_settings_input)
      .view(input => settings_general_group(dispatch, input))
    Engine =>
      state
      .map(Model::engine_settings_input)
      .view(input => {
        let api = input.api
        let subtitle = if !api.loaded {
          @settings.LoadingSettings
        } else if api.ready {
          @settings.RuntimeSettings
        } else {
          match api.provider {
            Deepseek => @settings.DeepseekKey
            Glm => @settings.GlmKey
            OpenRouter => @settings.OpenRouterKey
            Custom => @settings.CustomEndpoint
          }
        }
        @html.fragment(
          [
            @html.div(
              class="page-subtitle",
              @settings.text(api.locale, subtitle),
            ),
            ..settings_runtime_groups(dispatch, input),
          ],
        )
      })
    Account =>
      state
      .map(Model::account_settings_input)
      .view(input => {
        @ui.form_section(
          icon_key,
          section.label(input.locale),
          settings_account_rows(dispatch, input),
        )
      })
    Connections =>
      state
      .map(Model::connections_settings_input)
      .view(input => {
        @html.fragment([
          ssh_settings(dispatch, input),
          @ui.form_section(
            icon_link_external,
            @settings.text(input.locale, RemoteAccess),
            remote_access_rows(dispatch, input),
          ),
        ])
      })
    Devices =>
      state
      .map(model => DevicesSettingsInput::{
        locale: model.locale,
        console: model.console,
        relay: model.is_relay_console(),
        bridges: Map::from_array(
          model.devices.map(dev => (dev.channel.device_id(), dev.bridge)),
        ),
      })
      .view(input => settings_devices(dispatch, input))
    SystemSettings =>
      state
      .map(model => SystemSettingsInput::{
        locale: model.locale,
        app_version: model.app_version,
        fps_overlay_enabled: model.fps_overlay_enabled,
        update_ux: model.update_ux,
      })
      .view(input => {
        @html.fragment([
          settings_updates_group(dispatch, input),
          settings_diagnostics_group(dispatch, input),
        ])
      })
    Connectors =>
      state
      .map(model => model.connectors)
      .view2(locale, (connectors, locale) => {
        @connectors.view(
          dispatch.map(msg => Connectors(msg)),
          connectors,
          locale,
        )
      })
    ArchivedChats =>
      @archived_chats.component(
        locale,
        state.map(Model::archived_chat_groups),
        archived_chats_actions(dispatch),
      )
  }
}
