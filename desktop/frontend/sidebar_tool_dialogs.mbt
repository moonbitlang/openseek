///|
fn Model::settings_dialog_open(self : Model) -> Bool {
  self.settings_open
}

///|
fn Model::web_settings_dialog_open(self : Model) -> Bool {
  self.settings_open &&
  !self.native_incompatible_tool() &&
  (
    !@mobile_shell.owns(SettingsNavigation) ||
    self.settings_navigation_page() is None
  )
}

///|
fn hosted_tool_body(
  label : String,
  content : @html.Html,
  skills_list~ : Bool = false,
) -> @html.Html {
  @html.section(
    class=if skills_list {
      "mobile-hosted-tool mobile-hosted-skills-list"
    } else {
      "mobile-hosted-tool"
    },
    attrs=@html.Attrs::build()
      .role("dialog")
      .aria_modal("true")
      .aria_label(label),
    [content],
  )
}

///|
fn Model::sidebar_tool_dialog_open(self : Model) -> Bool {
  self.settings_dialog_open() ||
  self.skills_dialog_open ||
  self.schedules_dialog_open
}

///|
fn Model::close_sidebar_tool_dialogs(self : Model) -> Model {
  {
    ..self,
    settings_open: false,
    settings_overview: false,
    adding_device: false,
    skills_dialog_open: false,
    schedules_dialog_open: false,
    keyboard_shortcuts_open: false,
  }
}

///|
fn sidebar_tool_host_gate(
  state : @rabbita.Val[Model],
  locale : @rabbita.Val[@i18n.Locale],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  state
  .map(model => (model.console, model.account_controls.error))
  .view2(locale, (input, locale) => {
    let gate = input.0.device_access_gate(input.1, host_incompatible=true)
    gate.web_view(emit, input.0, locale, mobile_page=false)
  })
}

///|
fn Model::settings_connectors_visible(self : Model) -> Bool {
  self.settings_open &&
  self.settings_section is Connectors &&
  !self.is_domestic_web() &&
  !(self.bridge_state() is HostIncompatible)
}

///|
#derive(Eq)
priv enum SettingsSurface {
  Closed
  Hosted
  Modal
}

///|
fn Model::settings_surface(self : Model) -> SettingsSurface {
  let incompatible = self.host_incompatible()
  if incompatible && @mobile_shell.owns(Recovery) {
    return Closed
  }
  if @mobile_shell.owns(SettingsNavigation) && !incompatible {
    return if self.web_settings_dialog_open() ||
      self.hosted_settings_section() is Some(_) {
      Hosted
    } else {
      Closed
    }
  }
  if self.web_settings_dialog_open() {
    Modal
  } else {
    Closed
  }
}

///|
/// While a nested modal (delete confirmation, device removal, account
/// deletion, keyboard shortcuts, or SSH) is stacked above Settings, Settings
/// itself must not dismiss on Escape or backdrop gestures.
fn Model::settings_modal_dismissible(self : Model) -> Bool {
  !(self.delete_confirm is Open(_)) &&
  self.web_remove_device_target() is None &&
  !self.web_delete_account_open() &&
  !self.keyboard_shortcuts_open &&
  !self.ssh_modal_open
}

///|
fn settings_dialog_view(
  state : @rabbita.Val[Model],
  device : @rabbita.Val[DeviceState?],
  api : @rabbita.Val[ApiSettingsInput],
  locale : @rabbita.Val[@i18n.Locale],
  ssh : @ssh.Ssh,
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let surface = state.map(Model::settings_surface)
  let incompatible = device.map(dev => {
    dev is Some({ bridge: HostIncompatible, .. })
  })
  let dismissible = state.map(Model::settings_modal_dismissible)
  let modal = @modal.view(
    id="settings-dialog",
    target=surface.map(s => if s is Modal { Some(()) } else { None }),
    on_close=emit(CloseSettings),
    close_on_escape=dismissible,
    close_on_backdrop=dismissible,
    on_open_sub=close => {
      @dismiss.on_back("settings-dialog-back", level=TopLayer, _ => close)
    },
    class="dialog-scroll-layout dialog-size-large dialog-surface",
    children=(modal, _) => {
      let page = incompatible.switch_by(
        incompatible => {
          if incompatible {
            sidebar_tool_host_gate(state, locale, emit)
          } else {
            settings_component(state, device, api, ssh, emit)
          }
        },
        by=incompatible => incompatible.to_string(),
      )
      page.view3(locale, incompatible, (content, locale, incompatible) => {
        @html.fragment([
          @modal.header([
            @modal.title(modal~, @settings.text(locale, Settings)),
            @modal.close_button(
              modal~,
              aria_label=shell_text(locale, DismissLabel),
              title=shell_text(locale, DismissLabel),
              @icons.icon(@icons.icon_close),
            ),
          ]),
          @html.div(
            class=if incompatible {
              "dialog-scroll-body dialog-content"
            } else {
              "dialog-scroll-body dialog-pane-container"
            },
            content,
          ),
        ])
      })
    },
  )
  let hosted = surface
    .map(s => s is Hosted)
    .switch_by(
      is_hosted => {
        if is_hosted {
          settings_component(state, device, api, ssh, emit).view2(locale, (
            content,
            locale,
          ) => hosted_tool_body(@settings.text(locale, Settings), content))
        } else {
          @rabbita.Val::constant(@html.nothing)
        }
      },
      by=is_hosted => is_hosted.to_string(),
    )
  modal.map2(hosted, (modal_html, hosted_html) => {
    @html.fragment([modal_html, hosted_html])
  })
}

///|
fn skills_dialog_views(
  state : @rabbita.Val[Model],
  locale : @rabbita.Val[@i18n.Locale],
  emit : @cmd.Emit[Msg],
  native_toolbar~ : @rabbita.Val[Bool],
) -> @rabbita.Val[(@html.Html, @html.Html)] {
  if @mobile_shell.owns(SkillsContent) {
    return @rabbita.Val::constant((@html.nothing, @html.nothing))
  }
  let pages = @skills.component(
    state.map(Model::skills_input),
    state.map(model => model.skills),
    locale,
    emit.map(msg => Skills(msg)),
    native_toolbar~,
  )
  if @mobile_shell.owns(Skills) {
    return pages.map3(
      locale,
      state.map(model => {
        (model.skills_dialog_open, model.skills_detail_dialog_open())
      }),
      (pages, locale, visible) => {
        let (open, detail) = visible
        if !open {
          return (@html.nothing, @html.nothing)
        }
        let label = @sidebar_messages.text(locale, Skills)
        (
          hosted_tool_body(
            label,
            if detail {
              pages.1
            } else {
              pages.0
            },
            skills_list=!detail,
          ),
          @html.nothing,
        )
      },
    )
  }
  pages.map2(locale, (pages, locale) => {
    let (list, detail) = pages
    let dialog = @ui.management_dialog(
      id="skills-dialog",
      title=Some(@sidebar_messages.text(locale, Skills)),
      size=Large,
      scroll=IndependentPanes,
      close_label=shell_text(locale, DismissLabel),
      on_close=@cmd.Emit(_ => emit(CloseSkills)),
      on_cancel=emit(CloseSkills),
      list,
    )
    (dialog, skills_detail_dialog_view(emit, locale, detail))
  })
}

///|
fn[T] Model::source_choices(
  self : Model,
  cloud : T?,
  device : (@interop.ChannelId) -> T,
  locked~ : Bool = false,
) -> Array[@select.Choice[T]] {
  let choices : Array[@select.Choice[T]] = []
  if cloud is Some(value) {
    choices.push({
      value,
      key: "cloud",
      label: @source_selector.cloud_label(self.locale),
      available: !locked,
    })
  }
  for host in self.devices {
    let online = host.state is Some({ bridge: Connected, .. })
    let name = match host.channel {
      Local => @source_selector.local_label(self.locale)
      Remote(_) => host.name
    }
    choices.push({
      value: device(host.channel),
      key: "device:" + host.channel.uri_authority(),
      label: @source_selector.device_label(self.locale, name, online),
      available: !locked && online,
    })
  }
  choices
}

///|
fn Model::schedules_host_incompatible(self : Model) -> Bool {
  self.schedule_device() is Some({ bridge: HostIncompatible, .. })
}

///|
fn schedules_dialog_view(
  state : @rabbita.Val[Model],
  locale : @rabbita.Val[@i18n.Locale],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let incompatible = state.map(model => model.schedules_host_incompatible())
  let page = incompatible.switch_by(
    incompatible => {
      if incompatible {
        sidebar_tool_host_gate(state, locale, emit)
      } else if @mobile_shell.owns(Schedules) {
        @rabbita.Val::constant(@html.nothing)
      } else {
        schedules_page(emit, state, locale)
      }
    },
    by=incompatible => incompatible.to_string(),
  )
  let selector = @select.component(
    state.map(model => {
      if model.schedules_dialog_open && !model.native_schedules() {
        Some(model.schedule_selector())
      } else {
        None
      }
    }),
    id="schedules-source-trigger",
    class="schedules-source-select",
    emit.map(source => SchedulePage(SelectSource(source))),
  )
  page.view4(locale, incompatible, selector, (
    content,
    locale,
    incompatible,
    selector,
  ) => {
    if incompatible && @mobile_shell.owns(Recovery) {
      return @html.nothing
    }
    @ui.management_dialog(
      id="schedules-dialog",
      title=Some(ui(locale, ScheduledTasks)),
      size=Medium,
      class="dialog-surface schedules-dialog",
      scroll=if incompatible { ScrollableBody } else { IndependentPanes },
      heading=title => @html.div(class="schedules-heading", [title, selector]),
      close_label=shell_text(locale, DismissLabel),
      on_close=_ => emit(CloseSchedules),
      on_cancel=emit(CloseSchedules),
      content,
    )
  })
}
