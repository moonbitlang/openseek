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
fn project_picker_input(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> @project_picker.Input? {
  guard model.cloud_project_editor is Some(editor) else {
    return model.project_picker.map(picker => @project_picker.Folders(picker))
  }
  let locale = model.locale
  Some(
    @project_picker.Cloud(
      title=@sidebar_messages.text(
        locale,
        if editor.project is Some(_) {
          RenameProject
        } else {
          NewProject
        },
      ),
      label=@sidebar_messages.text(locale, ProjectName),
      name=editor.name,
      error=editor.error.map(error => @cloud.Notice::Failure(error).text(locale)),
      busy=model.cloud.project_request is Some(_),
      on_input=value => dispatch(CloudProjectNameChanged(value)),
      confirm_label=if editor.project is Some(_) {
        tray_text(locale, "Save", "保存", "儲存", "保存", "Guardar")
      } else {
        tray_text(locale, "Create", "创建", "建立", "作成", "Crear")
      },
      can_confirm=editor.can_save(model.cloud),
    ),
  )
}
