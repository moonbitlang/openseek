///|
fn Model::codex_work_selected(self : Model) -> Bool {
  self.screen is Codex
}

///|
#derive(Eq)
priv enum ManagementSurface {
  Closed
  SettingsPage
  SkillsPage
  SchedulesPage
  IncompatibleHost
}

///|
impl @rabbita.Enumerate for ManagementSurface with fn tag(self) {
  match self {
    Closed => "closed"
    SettingsPage => "settings"
    SkillsPage => "skills"
    SchedulesPage => "schedules"
    IncompatibleHost => "gate"
  }
}

///|
fn Model::management_surface(self : Model) -> ManagementSurface {
  match self.management_dialog {
    None => Closed
    Some(Skills) => SkillsPage
    Some(_) if self.host_incompatible() => IncompatibleHost
    Some(Settings(_)) => SettingsPage
    Some(Schedules) => SchedulesPage
  }
}

///|
fn management_dialogs(
  state : @rabbita.Val[Model],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let locale = state.map(model => model.locale)
  let surface = state.map(Model::management_surface)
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
      SettingsPage =>
        settings_component(state, emit).map(page => (page, @html.nothing))
      SchedulesPage => {
        let schedule = state.map(model => model.schedules)
        let projects = state.map(model => {
          model.focused_device().map_or([], dev => dev.projects)
        })
        schedule
        .view4(locale, state.map(Model::focused_device_name), projects, (
          page,
          locale,
          name,
          projects,
        ) => schedules_page(emit, locale, page, name, projects))
        .map(page => (page, @html.nothing))
      }
      IncompatibleHost =>
        state
        .map(model => (model.console, model.account_error))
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
  let title = state.map(model => {
    match model.management_dialog {
      Some(Settings(_)) => @settings.text(model.locale, Settings)
      Some(Skills) => @sidebar_messages.text(model.locale, Skills)
      Some(Schedules) => ui(model.locale, ScheduledTasks)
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
              class=if surface is (SkillsPage | SettingsPage) {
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
