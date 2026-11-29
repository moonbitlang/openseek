///|
fn Model::codex_work_selected(self : Model) -> Bool {
  self.screen is Codex
}

///|
#derive(Eq)
priv enum ManagementSurface {
  Closed
  SettingsPage(SettingsSection)
  SkillsPage
  SchedulesPage
  IncompatibleHost
}

///|
impl @rabbita.Enumerate for ManagementSurface with fn tag(self) {
  match self {
    Closed => "closed"
    SettingsPage(entry) => "settings/" + entry.id()
    SkillsPage => "skills"
    SchedulesPage => "schedules"
    IncompatibleHost => "gate"
  }
}

///|
fn management_surface(
  dialog : ManagementDialog?,
  incompatible : Bool,
) -> ManagementSurface {
  match dialog {
    None => Closed
    Some(Skills) => SkillsPage
    Some(_) if incompatible => IncompatibleHost
    Some(Settings(entry)) => SettingsPage(entry)
    Some(Schedules) => SchedulesPage
  }
}

///|
fn management_dialogs(
  state : @rabbita.Val[Model],
  device : @rabbita.Val[DeviceState?],
  api : @rabbita.Val[ApiSettingsInput],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let locale = state.map(model => model.locale)
  let route = state.map(model => model.management_dialog)
  let surface = route.map2(
    device.map(dev => dev is Some({ bridge: HostIncompatible, .. })),
    management_surface,
  )
  let pages = surface.switch(surface => {
    match surface {
      Closed => @rabbita.Val::constant((@html.nothing, @html.nothing))
      SkillsPage =>
        @skills.component(
          state.map(Model::skills_input),
          state.map(model => model.skills),
          locale,
          @rabbita.Val::constant(true),
          emit.map(msg => Skills(msg)),
        )
      SettingsPage(entry) =>
        settings_component(state, device, api, entry, emit).map(page => {
          (page, @html.nothing)
        })
      SchedulesPage => {
        let schedule = state.map(model => model.schedules)
        let projects = device.map(dev => dev.map_or([], dev => dev.projects))
        let name = state
          .map(m => m.focused)
          .map2(state.map(m => m.console.roster), roster_device_name)
        schedule
        .view4(locale, name, projects, (page, locale, name, projects) => {
          schedules_page(emit, locale, page, name, projects)
        })
        .map(page => (page, @html.nothing))
      }
      IncompatibleHost =>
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
        .map(page => (page, @html.nothing))
    }
  })
  let title = route.map2(locale, (route, locale) => {
    match route {
      Some(Settings(_)) => @settings.text(locale, Settings)
      Some(Skills) => @sidebar_messages.text(locale, Skills)
      Some(Schedules) => ui(locale, ScheduledTasks)
      None => ""
    }
  })
  let dialog = pages
    .map(pages => pages.0)
    .view5(
      locale,
      surface,
      title,
      state.map(model => model.delete_confirm is Open(_)),
      (content, locale, surface, title, deleting) => {
        @rui.dialog(
          id="management-dialog",
          class="dialog-surface dialog-size-large dialog-scroll-layout",
          close_label=shell_text(locale, DismissLabel),
          on_close=_ => emit(CloseManagementDialog),
          attrs=@html.Attrs::build().aria_labelledby("management-dialog-title"),
          on_cancel=emit(
            if deleting {
              CancelDeleteSession
            } else {
              CloseManagementDialog
            },
          ),
          [
            @rui.dialog_header([
              @rui.dialog_title(id="management-dialog-title", title),
            ]),
            @html.div(
              class=if surface is (SkillsPage | SettingsPage(_)) {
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
  let detail = pages
    .map(pages => pages.1)
    .view2(locale, (content, locale) => {
      skills_detail_dialog_view(emit, locale, content)
    })
  dialog.view2(detail, (dialog, detail) => {
    @action_menu.content_region("management", @html.fragment([dialog, detail]))
  })
}
