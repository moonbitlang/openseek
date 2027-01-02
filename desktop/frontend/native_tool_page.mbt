///|
/// Keep snapshots comparable without comparing callbacks or exposing the
/// model to the host. Only materialize controls when this page changes.
#derive(Eq)
priv struct NativeToolPage {
  account_epoch : Int32
  channel : @interop.ChannelId
  locale : @i18n.Locale
  content : NativeToolContent
}

///|
#derive(Eq)
priv enum NativeToolContent {
  Sheet(NativeSheet)
  Recovery(NativeRecovery)
  Incompatible(settings~ : Bool)
  General(NativeGeneral)
  Data(NativeData)
  Engine(NativeEngine)
  Skills(@skills.State, @skills.Input)
  Schedules(SchedulePage, Array[@common.Uri], @select.Input[ScheduleOwner])
}

///|
fn Model::native_preferences_page(self : Model) -> Bool {
  match self.settings_section {
    General => @mobile_shell.owns(SettingsGeneral) && self.account is Some(_)
    Data => @mobile_shell.owns(SettingsData)
    Engine => @mobile_shell.owns(SettingsEngine) && self.has_host()
    _ => false
  }
}

///|
fn Model::native_schedules(self : Model) -> Bool {
  self.schedules_dialog_open &&
  (if self.schedules_host_incompatible() {
    @mobile_shell.owns(Recovery)
  } else {
    @mobile_shell.owns(Schedules)
  })
}

///|
fn Model::native_tool_page(self : Model) -> NativeToolPage? {
  if @mobile_shell.owns(ProjectPicker) && self.project_picker is Some(_) {
    return None
  }
  let content : NativeToolContent = if self.native_sheet() is Some(sheet) {
    Sheet(sheet)
  } else if !self.native_toolbar_uncovered() {
    return None
  } else if self.native_incompatible_tool() {
    Incompatible(settings=self.settings_open)
  } else if self.native_schedules() {
    Schedules(
      self.schedules,
      self.schedule_device().map_or([], dev => dev.workspace_uris()),
      self.schedule_selector(),
    )
  } else if self.skills_dialog_open && @mobile_shell.owns(SkillsContent) {
    Skills(self.skills, self.skills_input())
  } else if !self.settings_overview &&
    self.settings_navigation_page() is Some(_) &&
    self.native_preferences_page() {
    match self.settings_section {
      General =>
        General({
          login: self.account.unwrap().user.login,
          controls: self.account_controls,
          busy: self.console.busy,
          display: self.display,
          followup: if self.has_host() {
            None
          } else {
            Some(self.cloud_followup_behavior)
          },
        })
      Data => Data(self.native_data())
      Engine => Engine(self.native_engine())
      _ => return None
    }
  } else if @mobile_shell.owns(Recovery) &&
    !self.sidebar_tool_dialog_open() &&
    self.native_recovery(self.chat_column()) is Some(page) {
    Recovery(page)
  } else {
    return None
  }
  Some({
    account_epoch: self.account_epoch,
    channel: self.focused,
    locale: self.locale,
    content,
  })
}

///|
fn NativeToolPage::endpoint(
  self : NativeToolPage,
) -> (String, @mobile_shell.Endpoint[@mobile_shell.Control]) {
  match self.content {
    General(_) => ("native-settings-general", @mobile_shell.settings_general)
    Sheet(sheet) => sheet.endpoint()
    Recovery(_) | Incompatible(..) =>
      ("native-recovery", @mobile_shell.recovery)
    Data(_) => ("native-settings-data", @mobile_shell.settings_data)
    Engine(_) => ("native-settings-engine", @mobile_shell.settings_engine)
    Skills(_, _) => ("native-skills-content", @mobile_shell.skills_content)
    Schedules(_, _, _) => ("native-schedules", @mobile_shell.schedules)
  }
}

///|
fn NativeToolPage::form(self : NativeToolPage) -> @mobile_shell.Form[Msg] {
  match self.content {
    General(page) => page.form(self.locale)
    Sheet(sheet) => sheet.form(self.locale)
    Recovery(page) => page.form(self.locale)
    Incompatible(settings~) => {
      let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
      form.text(
        shell_text(self.locale, DeviceUnavailable),
        detail=shell_text(self.locale, HostIncompatibleNotice),
      )
      form.button(
        "close",
        native_close(self.locale),
        if settings {
          CloseSettings
        } else {
          CloseSchedules
        },
      )
      form
    }
    Data(page) => page.form(self.locale)
    Engine(page) => page.form(self.locale)
    Skills(state, input) =>
      state.native_content(input).map(msg => Msg::Skills(msg))
    Schedules(page, projects, selector) =>
      page.native_form(self.locale, projects, selector)
  }
}
