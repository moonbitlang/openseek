///|
pub fn State::native_form(
  self : State,
  locale : @i18n.Locale,
  notice : String?,
) -> @mobile_shell.Form[Msg] {
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  fn text(key : UiMessage) -> String {
    ui(locale, key)
  }
  form.navigation(text(AddProjectTitle), text(ClosePicker), Close)
  if notice is Some(message) {
    form.text(message, error=true)
  }
  let enabled = !self.loading
  if self.path_draft is Some(value) {
    form.field(
      "path",
      text(FolderPath),
      value,
      path => PathChanged(path),
      enabled~,
    )
    form.button(
      "go",
      text(EnterFolderPath),
      SubmitPath,
      enabled=enabled && self.path_destination() is Some(_),
    )
    form.button("cancelPath", text(CancelPathEditing), CancelPathEdit)
  } else {
    match self.location {
      Some(Directory(path)) => {
        let options = [("/", "/")]
        for (_, prefix) in path_segments(path) {
          options.push((prefix, prefix))
        }
        form.picker(
          "folder",
          text(CurrentFolder),
          options[options.length() - 1].0,
          options,
          path => Navigate(path),
          enabled=enabled && self.new_folder is None,
        )
      }
      Some(DriveList) => form.text(text(ThisPc))
      None => ()
    }
    if self.new_folder is Some(name) {
      form.field(
        "name",
        text(NewFolderName),
        name,
        value => NewFolderNameChanged(value),
        enabled~,
      )
      form.button(
        "create",
        text(if enabled { CreateLabel } else { CreatingLabel }),
        CreateFolder,
        enabled=enabled && !name.is_blank(),
      )
      form.button(
        "cancelCreate",
        text(CancelLabel),
        CancelCreateFolder,
        enabled~,
      )
    } else {
      form.button("edit", text(EditPath), EditPath, enabled~)
      if self.location is Some(Directory(_)) {
        form.button(
          "new",
          text(NewFolder),
          BeginCreateFolder,
          enabled=self.can_choose_folder(),
        )
        form.button(
          "confirm",
          text(AddProjectLabel),
          Confirm,
          enabled=self.can_choose_folder(),
          detail=text(ChooseFolder),
        )
      }
    }
  }
  form.section(text(FoldersLabel))
  let entries = self.visible_entries()
  if entries.is_empty() && self.new_folder is None {
    let (title, detail) = self.empty_message(
      locale,
      !self.path_filter().is_empty(),
    )
    form.text(title, detail~)
  }
  for name in entries {
    let target = self.entry_target(name)
    form.button("open:" + target, name.to_string(), Navigate(target), enabled~)
  }
  form
}
