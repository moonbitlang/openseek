///|
#derive(Eq)
priv struct CloudProjectEditor {
  project : @workspace_types.Project?
  name : String
  error : @cloud.Failure?
}

///|
fn Model::cloud_project(
  self : Model,
  id : @project.Id,
) -> @workspace_types.Project? {
  guard id.source() == "cloud.projects" &&
    self.cloud_account() == Some(id.channel()) else {
    return None
  }
  self.cloud.projects.iter().find_first(project => project.id.0 == id.root())
}

///|
fn CloudProjectEditor::can_save(
  self : CloudProjectEditor,
  cloud : @cloud.State,
) -> Bool {
  guard cloud.project_request is None && !self.name.is_blank() else {
    return false
  }
  match self.project {
    None => true
    Some(project) =>
      cloud.project_name(project.id) == Some(project.name) &&
      self.name.trim().to_owned() != project.name
  }
}

///|
#derive(Eq)
priv struct CloudProjectDialogInput {
  title : String
  label : String
  name : String
  error : String?
  busy : Bool
  confirm_label : String
  can_confirm : Bool
}

///|
fn Model::cloud_project_dialog_input(self : Model) -> CloudProjectDialogInput? {
  guard self.cloud_project_editor is Some(editor) else { return None }
  let locale = self.locale
  Some({
    title: @sidebar_messages.text(
      locale,
      if editor.project is Some(_) {
        RenameProject
      } else {
        NewProject
      },
    ),
    label: @sidebar_messages.text(locale, ProjectName),
    name: editor.name,
    error: editor.error.map(error => @cloud.Notice::Failure(error).text(locale)),
    busy: self.cloud.project_request is Some(_),
    confirm_label: shell_text(
      locale,
      if editor.project is Some(_) {
        SaveLabel
      } else {
        CreateLabel
      },
    ),
    can_confirm: editor.can_save(self.cloud),
  })
}

///|
fn cloud_project_editor_modal(
  state : @rabbita.Val[Model],
  locale : @rabbita.Val[@i18n.Locale],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  @modal.view(
    id=@project_picker.DialogId,
    target=state.map(Model::cloud_project_dialog_input),
    on_close=emit(CloseCloudProjectEditor),
    initial_focus_id="cloud-project-name",
    on_open_sub=close => {
      @dismiss.on_back("cloud-project-editor-back", level=TopLayer, _ => close)
    },
    class="dialog-size-medium dialog-scroll-layout dialog-surface picker-cloud",
    children=(modal, input_val) => {
      input_val.view2(locale, (input, locale) => {
        @html.fragment([
          @modal.header([
            @html.div(class="picker-header-text", [
              @modal.title(modal~, input.title),
            ]),
            @modal.close_button(
              modal~,
              aria_label=shell_text(locale, DismissLabel),
              title=shell_text(locale, DismissLabel),
              @icons.icon(@icons.icon_close),
            ),
          ]),
          @html.div(class="dialog-scroll-body dialog-content", [
            @rui.input(
              id="cloud-project-name",
              value=input.name,
              autofocus=true,
              placeholder=input.label,
              on_input=value => emit(CloudProjectNameChanged(value)),
              attrs=@html.Attrs::build()
                .aria_label(input.label)
                .data_set("focus-owner", "")
                .disabled(input.busy)
                .on_keydown(event => {
                  if !event.is_composing() && event.key() == "Enter" {
                    event.prevent_default()
                    emit(SaveCloudProject)
                  } else {
                    @cmd.none
                  }
                }),
            ),
            if input.error is Some(message) {
              @ui.inline_error(message, announce=Alert)
            } else {
              @html.nothing
            },
          ]),
          @modal.footer(class="picker-footer", [
            @html.div(class="picker-actions", [
              @rui.button(
                variant=Outline,
                on_click=modal.close(),
                shell_text(locale, CancelLabel),
              ),
              @rui.button(
                id="project-picker-confirm",
                disabled=!input.can_confirm,
                on_click=emit(SaveCloudProject),
                input.confirm_label,
              ),
            ]),
          ]),
        ])
      })
    },
  )
}
