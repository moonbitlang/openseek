///|
#derive(Eq)
priv enum NativeSheet {
  Project(@project_picker.State, String?)
  Github(GithubPicker, @connectors.State, Int32)
  Import(@session_import.Model, allow_share~ : Bool)
  Export(@export_dialog.Model, file~ : Bool, allow_share~ : Bool)
  Setup(ApiSettingsInput)
  AddDevice(@downloads.Model)
  RemoveDevice(String, String)
}

///|
fn Model::native_sheet(self : Model) -> NativeSheet? {
  if @mobile_shell.owns(ProjectPicker) && self.project_picker is Some(picker) {
    return Some(
      Project(
        picker,
        self.notifications.last().map(note => note.message.text(self.locale)),
      ),
    )
  }
  if @mobile_shell.owns(Transfers) {
    if self.github_import is Some(picker) && picker.native_open {
      return Some(Github(picker, self.cloud_connectors, self.cloud.epoch))
    }
    if self.session_import_dialog.is_open() {
      return Some(
        Import(self.session_import_dialog, allow_share=!self.is_domestic_web()),
      )
    }
    if self.file_share_dialog.is_open() {
      return Some(
        Export(
          self.file_share_dialog,
          file=true,
          allow_share=!self.is_domestic_web(),
        ),
      )
    }
    if self.export_dialog.is_open() {
      return Some(
        Export(
          self.export_dialog,
          file=false,
          allow_share=!self.is_domestic_web(),
        ),
      )
    }
  }
  if @mobile_shell.owns(DeviceDialogs) {
    if self.console.device_removal is Confirming(id~, name~) {
      return Some(RemoveDevice(id, name))
    }
    if self.adding_device {
      return Some(AddDevice(self.downloads))
    }
  }
  if @mobile_shell.owns(ApiSetup) && self.api_setup.is_open() {
    return Some(Setup(self.native_engine().api))
  }
  None
}

///|
fn NativeSheet::presentation(self : NativeSheet) -> (String, String?) {
  match self {
    Github(_, _, _) => ("transfers", Some("github"))
    Project(_, _) => ("projectPicker", None)
    Import(_, ..) => ("transfers", Some("import"))
    Export(_, file~, ..) =>
      ("transfers", Some(if file { "file" } else { "export" }))
    Setup(_) => ("apiSetup", None)
    AddDevice(_) => ("deviceDialogs", Some("add"))
    RemoveDevice(_, _) => ("deviceDialogs", Some("remove"))
  }
}

///|
fn NativeSheet::endpoint(
  self : NativeSheet,
) -> (String, @mobile_shell.Endpoint[@mobile_shell.Control]) {
  match self {
    Github(_, _, _) | Import(_, ..) | Export(_, ..) =>
      ("native-transfers", @mobile_shell.transfers)
    Setup(_) => ("native-api-setup", @mobile_shell.api_setup)
    Project(_, _) => ("native-project-picker", @mobile_shell.project_picker)
    AddDevice(_) | RemoveDevice(_, _) =>
      ("native-device-dialogs", @mobile_shell.device_dialogs)
  }
}

///|
fn NativeSheet::form(
  self : NativeSheet,
  locale : @i18n.Locale,
) -> @mobile_shell.Form[Msg] {
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  match self {
    Project(picker, notice) =>
      return picker.native_form(locale, notice).map(msg => ProjectPicker(msg))
    Github(picker, connectors, epoch) =>
      return picker.native_form(locale, connectors, epoch)
    Import(page, allow_share~) =>
      return page
        .native_form(locale, allow_share~)
        .map(msg => SessionImport(msg))
    Export(page, file~, allow_share~) =>
      return page
        .native_form(locale, allow_share~)
        .map(msg => if file { FileShareDialog(msg) } else { ExportDialog(msg) })
    Setup(api) => {
      form.navigation(
        api.setup_title(),
        shell_text(locale, NotNow),
        DismissApiSetup,
      )
      api.native_rows(form)
      if api.custom_ready() {
        form.button(
          "done",
          shell_text(locale, DoneLabel),
          FinishApiSetup,
          enabled=!api.saving && api.custom_model is None,
        )
      }
    }
    AddDevice(downloads) => {
      form.navigation(
        @sidebar_messages.text(locale, AddDevice),
        shell_text(locale, DismissLabel),
        CloseAddDevice,
      )
      downloads.native_steps(locale, form)
    }
    RemoveDevice(_, name) => {
      let title = @settings.text(locale, RemoveDevice)
      form.navigation(
        title,
        @settings.text(locale, Cancel),
        Console(CancelRemoveDevice),
      )
      form.text(name, detail=@settings.text(locale, RemoveDeviceWarning))
      form.button("remove", title, Console(ConfirmRemoveDevice), danger=true)
    }
  }
  form
}
