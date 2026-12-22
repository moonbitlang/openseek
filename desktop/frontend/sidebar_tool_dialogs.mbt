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
        settings_component(state, device, api, emit)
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
      @rui.dialog(
        id="settings-dialog",
        class="dialog-surface dialog-size-large dialog-scroll-layout",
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
        attrs=@html.Attrs::build()
          .aria_labelledby("settings-dialog-title")
          .on_submit(event => {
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
        [
          @rui.dialog_header([
            @rui.dialog_title(
              id="settings-dialog-title",
              @settings.text(locale, Settings),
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
        ],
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
    let dialog = @rui.dialog(
      id="skills-dialog",
      class="dialog-surface dialog-size-large dialog-scroll-layout",
      close_label=shell_text(locale, DismissLabel),
      on_close=@cmd.Emit(_ => emit(CloseSkills)),
      on_cancel=emit(CloseSkills),
      attrs=@html.Attrs::build().aria_labelledby("skills-dialog-title"),
      [
        @rui.dialog_header([
          @rui.dialog_title(
            id="skills-dialog-title",
            @sidebar_messages.text(locale, Skills),
          ),
        ]),
        @html.div(class="dialog-scroll-body dialog-pane-container", list),
      ],
    )
    (dialog, skills_detail_dialog_view(emit, locale, detail))
  })
}

///|
fn Model::schedules_host_incompatible(self : Model) -> Bool {
  self.schedules.owner is Some(Device(_)) && self.host_incompatible()
}

///|
fn schedules_dialog_view(
  state : @rabbita.Val[Model],
  device : @rabbita.Val[DeviceState?],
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
        let projects = device.map(dev => {
          dev.map_or([], dev => dev.workspace_uris())
        })
        state
        .map(model => model.schedules)
        .view3(locale, projects, (page, locale, projects) => {
          schedules_page(emit, locale, page, projects)
        })
      }
    },
    by=incompatible => incompatible.to_string(),
  )
  let title = state.map(model => model.schedules.title(model.locale))
  page.view4(locale, incompatible, title, (content, locale, incompatible, title) => {
    if incompatible && @mobile_shell.owns(Recovery) {
      return @html.nothing
    }
    @rui.dialog(
      id="schedules-dialog",
      class="dialog-surface dialog-size-medium dialog-scroll-layout schedules-dialog",
      close_label=shell_text(locale, DismissLabel),
      on_close=_ => emit(CloseSchedules),
      on_cancel=emit(CloseSchedules),
      attrs=@html.Attrs::build().aria_labelledby("schedules-dialog-title"),
      [
        @rui.dialog_header([
          @rui.dialog_title(id="schedules-dialog-title", title),
        ]),
        @html.div(
          class=if incompatible {
            "dialog-scroll-body dialog-content"
          } else {
            "dialog-scroll-body dialog-pane-container"
          },
          content,
        ),
      ],
    )
  })
}
