///|
fn Model::settings_dialog_open(self : Model) -> Bool {
  self.settings_section is Some(_)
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
    settings_section: None,
    skills_dialog_open: false,
    schedules_dialog_open: false,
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
    console_gate_view(
      locale~,
      emit,
      input.0,
      account_error=input.1.map(failure => failure.text(locale)),
      host_incompatible=true,
    )
  })
}

///|
#derive(Eq)
priv enum SettingsSurface {
  Closed
  Section(SettingsSection)
  IncompatibleHost
}

///|
impl @rabbita.Enumerate for SettingsSurface with fn tag(self) {
  match self {
    Closed => "closed"
    Section(entry) => "settings/" + entry.id()
    IncompatibleHost => "gate"
  }
}

///|
fn settings_dialog_view(
  state : @rabbita.Val[Model],
  device : @rabbita.Val[DeviceState?],
  api : @rabbita.Val[ApiSettingsInput],
  locale : @rabbita.Val[@i18n.Locale],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let surface : @rabbita.Val[SettingsSurface] = state
    .map(model => model.settings_section)
    .map2(device, (section, dev) => {
      match section {
        Some(_) if dev is Some({ bridge: HostIncompatible, .. }) =>
          IncompatibleHost
        Some(entry) => Section(entry)
        None => Closed
      }
    })
  let page = surface.switch(surface => {
    match surface {
      Closed => @rabbita.Val::constant(@html.nothing)
      Section(entry) => settings_component(state, device, api, entry, emit)
      IncompatibleHost => sidebar_tool_host_gate(state, locale, emit)
    }
  })
  page.view4(
    locale,
    surface,
    state.map(model => model.delete_confirm is Open(_)),
    (content, locale, surface, deleting) => {
      @rui.dialog(
        id="settings-dialog",
        class="dialog-surface dialog-size-large dialog-scroll-layout",
        close_label=shell_text(locale, DismissLabel),
        on_close=_ => emit(CloseSettings),
        attrs=@html.Attrs::build().aria_labelledby("settings-dialog-title"),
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
            class=if surface is Section(_) {
              "dialog-scroll-body dialog-pane-container"
            } else {
              "dialog-scroll-body dialog-content"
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
) -> @rabbita.Val[(@html.Html, @html.Html)] {
  let pages = state
    .map(model => model.skills_dialog_open)
    .switch_by(
      open => {
        if open {
          @skills.component(
            state.map(Model::skills_input),
            state.map(model => model.skills),
            locale,
            @rabbita.Val::constant(true),
            emit.map(msg => Skills(msg)),
          )
        } else {
          @rabbita.Val::constant((@html.nothing, @html.nothing))
        }
      },
      by=open => if open { "skills" } else { "closed" },
    )
  pages.map2(locale, (pages, locale) => {
    let (list, detail) = pages
    let dialog = @rui.dialog(
      id="skills-dialog",
      class="dialog-surface dialog-size-large dialog-scroll-layout",
      close_label=shell_text(locale, DismissLabel),
      on_close=_ => emit(CloseSkills),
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
#derive(Eq)
priv enum SchedulesSurface {
  Closed
  ShowingSchedules
  IncompatibleHost
}

///|
impl @rabbita.Enumerate for SchedulesSurface with fn tag(self) {
  match self {
    Closed => "closed"
    ShowingSchedules => "schedules"
    IncompatibleHost => "gate"
  }
}

///|
fn schedules_dialog_view(
  state : @rabbita.Val[Model],
  device : @rabbita.Val[DeviceState?],
  locale : @rabbita.Val[@i18n.Locale],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let surface : @rabbita.Val[SchedulesSurface] = state
    .map(model => model.schedules_dialog_open)
    .map2(device, (open, dev) => {
      if !open {
        Closed
      } else if dev is Some({ bridge: HostIncompatible, .. }) {
        IncompatibleHost
      } else {
        ShowingSchedules
      }
    })
  let page = surface.switch(surface => {
    match surface {
      Closed => @rabbita.Val::constant(@html.nothing)
      ShowingSchedules => {
        let projects = device.map(dev => dev.map_or([], dev => dev.projects))
        state
        .map(model => model.schedules)
        .view3(locale, projects, (page, locale, projects) => {
          schedules_page(emit, locale, page, projects)
        })
      }
      IncompatibleHost => sidebar_tool_host_gate(state, locale, emit)
    }
  })
  page.view3(locale, surface, (content, locale, surface) => {
    @rui.dialog(
      id="schedules-dialog",
      class="dialog-surface dialog-size-medium dialog-scroll-layout schedules-dialog",
      close_label=shell_text(locale, DismissLabel),
      on_close=_ => emit(CloseSchedules),
      on_cancel=emit(CloseSchedules),
      attrs=@html.Attrs::build().aria_labelledby("schedules-dialog-title"),
      [
        @rui.dialog_header([
          @rui.dialog_title(
            id="schedules-dialog-title",
            ui(locale, ScheduledTasks),
          ),
        ]),
        @html.div(
          class=if surface is ShowingSchedules {
            "dialog-scroll-body dialog-pane-container"
          } else {
            "dialog-scroll-body dialog-content"
          },
          content,
        ),
      ],
    )
  })
}

///|
fn sidebar_tool_dialogs(
  state : @rabbita.Val[Model],
  device : @rabbita.Val[DeviceState?],
  api : @rabbita.Val[ApiSettingsInput],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let locale = state.map(model => model.locale)
  let settings = settings_dialog_view(state, device, api, locale, emit)
  let skills = skills_dialog_views(state, locale, emit)
  let schedules = schedules_dialog_view(state, device, locale, emit)
  settings.view3(skills, schedules, (settings, skills, schedules) => {
    let (skills, detail) = skills
    @action_menu.content_region(
      "sidebar-tools",
      @html.fragment([settings, skills, detail, schedules]),
    )
  })
}
