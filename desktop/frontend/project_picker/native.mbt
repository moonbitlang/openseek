///|
fn State::native_form(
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

///|
#derive(Eq)
priv struct NativePickerView {
  picker : State
  locale : @i18n.Locale
  notice : String?
}

///|
priv struct NativeSnapshot {
  token : String
  form : @mobile_shell.Form[Msg]
}

///|
priv struct NativeBridge {
  mut active_token : String?
  mut pending_token : String?
}

///|
fn NativeBridge::new() -> NativeBridge {
  { active_token: None, pending_token: None, }
}

///|
priv suberror NativePickerUpdate {
  NativePickerUpdate(NativePickerView)
}

///|
fn native_picker_subscription(
  view : NativePickerView,
  bridge : NativeBridge,
  emit : @cmd.Emit[ComponentMsg],
) -> @sub.Sub {
  let endpoint = @mobile_shell.project_picker
  let domain = endpoint.domain
  @crash_page.until_crash("native-project-picker", NativePickerUpdate(view), (
    payload,
    scheduler,
  ) => {
    guard payload is NativePickerUpdate(initial) else { return None }
    let mut current = initial
    let mut active : NativeSnapshot? = None
    fn replace(next : NativeSnapshot?) {
      if active is Some(previous) &&
        bridge.pending_token == Some(previous.token) {
        bridge.pending_token = None
      }
      active = next
      bridge.active_token = next.map(snapshot => snapshot.token)
    }
    fn hide() {
      if active is Some(_) {
        replace(None)
        @mobile_shell.state(domain, Json::null())
      }
    }
    fn show() {
      let token = @repo_uuid.mint()
      let form = current.picker.native_form(current.locale, current.notice)
      let data : Json = {
        "token": Json::string(token),
        "items": Json::array(form.items),
      }
      replace(Some({ token, form, }))
      @mobile_shell.state(domain, data)
    }
    fn perform(
      control : @mobile_shell.Control,
      finish : (@mobile_shell.Outcome) -> Unit,
    ) -> Bool {
      let { token: received, id, value, } = control
      guard bridge.pending_token is None &&
        active is Some(snapshot) &&
        snapshot.token == received &&
        snapshot.form.resolve(id, value) is Some(msg) else {
        return false
      }
      bridge.pending_token = Some(received)
      scheduler.add(emit(NativeControl(token=received, msg~, finish~)))
      true
    }
    let visible = shown => if shown { show() } else { hide() }
    let stop = endpoint.bind(perform, on_visibility=visible)
    Some({
      unload: _ => {
        stop()
        hide()
      },
      update_tagger: payload => {
        if payload is NativePickerUpdate(next) && next != current {
          current = next
          if active is Some(_) {
            show()
          }
        }
      },
    })
  })
}
