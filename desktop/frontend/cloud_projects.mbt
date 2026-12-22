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
fn cloud_project_editor(dispatch : @cmd.Emit[Msg], model : Model) -> @html.Html {
  let locale = model.locale
  let cancel = dispatch(CancelCloudProjectName)
  let body = if model.cloud_project_editor is Some(editor) {
    let title = @sidebar_messages.text(
      locale,
      if editor.project is Some(_) {
        RenameProject
      } else {
        NewBlankProject
      },
    )
    let label = @sidebar_messages.text(locale, ProjectName)
    let save = dispatch(SaveCloudProjectName)
    let enabled = editor.can_save(model.cloud)
    [
      @rui.dialog_header(@rui.dialog_title(id="cloud-project-title", title)),
      @rui.input(
        id="cloud-project-name",
        value=editor.name,
        autofocus=true,
        placeholder=label,
        on_input=dispatch.map(value => CloudProjectNameChanged(value)),
        attrs=@html.Attrs::build()
          .aria_label(label)
          .data_set("focus-owner", "")
          .disabled(model.cloud.project_request is Some(_))
          .on_keydown(event => {
            if !event.is_composing() && event.key() == "Enter" {
              event.prevent_default()
              save
            } else {
              @cmd.none
            }
          }),
      ),
      if editor.error is Some(error) {
        @html.div(
          attrs=@html.Attrs::build().role("alert"),
          @cloud.Notice::Failure(error).text(locale),
        )
      } else {
        @html.nothing
      },
      @rui.dialog_footer([
        @rui.button(
          variant=Outline,
          on_click=cancel,
          shell_text(locale, CancelLabel),
        ),
        @rui.button(
          id="cloud-project-save",
          disabled=!enabled,
          on_click=save,
          if editor.project is Some(_) {
            tray_text(locale, "Save", "保存", "儲存", "保存", "Guardar")
          } else {
            tray_text(locale, "Create", "创建", "建立", "作成", "Crear")
          },
        ),
      ]),
    ]
  } else {
    []
  }
  @rui.dialog(
    id="cloud-project-dialog",
    class="dialog-size-small",
    show_close=false,
    on_cancel=cancel,
    attrs=@html.Attrs::build().aria_labelledby("cloud-project-title"),
    body,
  )
}
