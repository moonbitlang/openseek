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
fn settings_dialog_view(
  state : @rabbita.Val[Model],
  device : @rabbita.Val[DeviceState?],
  api : @rabbita.Val[ApiSettingsInput],
  locale : @rabbita.Val[@i18n.Locale],
  ssh : @ssh.Ssh,
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let incompatible = device.map(dev => {
    dev is Some({ bridge: HostIncompatible, .. })
  })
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
  page.view5(
    locale,
    incompatible,
    state.map(model => model.delete_confirm is Open(_)),
    state.map(model => {
      model.web_settings_dialog_open() ||
      model.hosted_settings_section() is Some(_)
    }),
    (content, locale, incompatible, deleting, open) => {
      if incompatible && @mobile_shell.owns(Recovery) {
        return @html.nothing
      }
      if @mobile_shell.owns(SettingsNavigation) && !incompatible {
        return if open {
          hosted_tool_body(@settings.text(locale, Settings), content)
        } else {
          @html.nothing
        }
      }
      @ui.management_dialog(
        id="settings-dialog",
        title=Some(@settings.text(locale, Settings)),
        size=Large,
        scroll=if incompatible { ScrollableBody } else { IndependentPanes },
        close_label=shell_text(locale, DismissLabel),
        // A model-driven dismissal removes this handler before closing the
        // dialog. If the event arrives after a reopen, the dialog is open again.
        on_close?=if open {
          Some(
            @cmd.Emit(_ => {
              if @dom.document()
                .get_element_by_id("settings-dialog")
                .to_option()
                is Some(node) &&
                node.to_html_dialog_element() is Some(dialog) &&
                !dialog.open() {
                emit(CloseSettings)
              } else {
                @cmd.none
              }
            }),
          )
        } else {
          None
        },
        attrs=@html.Attrs::build().on_submit(event => {
          // Route the web close button through the same transition as
          // native Close, before the browser can hide the dialog itself.
          if !event.get_default_prevented() &&
            event.target().to_element() is Some(form) &&
            form.get_attribute("method") == Some("dialog") {
            event.prevent_default()
            emit(CloseSettings)
          } else {
            @cmd.none
          }
        }),
        on_cancel=emit(
          if deleting {
            CancelDeleteSession
          } else {
            CloseSettings
          },
        ),
        content,
      )
    },
  )
}

///|
fn skills_dialog_views(
  state : @rabbita.Val[Model],
  locale : @rabbita.Val[@i18n.Locale],
  emit : @cmd.Emit[Msg],
  native_toolbar~ : @rabbita.Val[Bool],
) -> (@rabbita.Val[@html.Html], @rabbita.Val[@html.Html]) {
  if @mobile_shell.owns(SkillsContent) {
    return (
      @rabbita.Val::constant(@html.nothing),
      @rabbita.Val::constant(@html.nothing),
    )
  }
  let skills_input = state.map(Model::skills_input)
  let skills_state = state.map(model => model.skills)
  let skills_emit = emit.map(msg => Skills(msg))
  if @mobile_shell.owns(Skills) {
    let hosted = state
      .map(model => model.skills_dialog_open)
      .switch_by(
        open => {
          if !open {
            return @rabbita.Val::constant(@html.nothing)
          }
          let pages = @skills.component(
            skills_input,
            skills_state,
            locale,
            skills_emit,
            native_toolbar~,
          )
          pages.view3(locale, state.map(Model::skills_detail_dialog_open), (
            pages,
            locale,
            detail,
          ) => {
            let label = @sidebar_messages.text(locale, Skills)
            hosted_tool_body(
              label,
              if detail {
                pages.1
              } else {
                pages.0
              },
              skills_list=!detail,
            )
          })
        },
        by=open => open.to_string(),
      )
    return (hosted, @rabbita.Val::constant(@html.nothing))
  }
  let list_dialog = @modal.view(
    id="skills-dialog",
    target=state.map(model => {
      if model.skills_dialog_open {
        Some(())
      } else {
        None
      }
    }),
    on_close=emit(CloseSkills),
    on_open_sub=close => {
      @dismiss.on_back("skills-dialog-back", level=TopLayer, _ => close)
    },
    class="dialog-scroll-layout dialog-size-large dialog-surface",
    children=(modal, _) => {
      let list = @skills.list_component(
        skills_input,
        skills_state,
        locale,
        skills_emit,
        native_toolbar~,
      )
      list.view2(locale, (content, locale) => {
        @html.fragment([
          @modal.header([
            @modal.title(modal~, @sidebar_messages.text(locale, Skills)),
            @modal.close_button(
              modal~,
              aria_label=shell_text(locale, DismissLabel),
              title=shell_text(locale, DismissLabel),
              @icons.icon(@icons.icon_close),
            ),
          ]),
          @html.div(class="dialog-scroll-body dialog-pane-container", content),
        ])
      })
    },
  )
  let detail_dialog = skills_detail_dialog_modal(
    state, skills_input, skills_state, locale, emit,
  )
  (list_dialog, detail_dialog)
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
