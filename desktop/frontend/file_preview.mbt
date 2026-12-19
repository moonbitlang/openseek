///|
fn Model::preview_file(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  path : String,
) -> (@cmd.Cmd, Model) {
  let ctx = file_ctx(self)
  if ctx.owner is Cloud(session~, ..) {
    guard ctx.cloud_files is Some(access) &&
      ctx.root() is Some(root) &&
      self.workspace_file(path) is Some(file) &&
      @resource.relative_to(file, root) is Some(relative) &&
      @fileeditor.is_html_file(file.path) else {
      return (@cmd.none, self)
    }
    let owner = ctx.owner
    let auth_epoch = access.epoch
    let command = @cmd.custom_cmd(scheduler => {
      @js.Promise::from_async(() => {
        let result : Result[String, @fileeditor.Failure] = Ok(
          @cloud_client.create_preview(access.token, session, relative.0),
        ) catch {
          @cloud_client.RequestError::RequestError(failure) =>
            Err(@fileeditor.Cloud(failure))
          error => Err(@fileeditor.Bridge(@interop.bridge_problem(error)))
        }
        scheduler.add(
          dispatch(CloudFilePreviewCreated(owner~, auth_epoch~, result~)),
        )
      })
      |> ignore
    })
    return (command, self)
  }
  guard self.is_desktop && ctx.owner is Host(owner) && owner.channel is Local else {
    return (@cmd.none, self)
  }
  let (file, root) = if self.session_file_target(path)
    is Some((session_root, relative)) {
    (
      @resource.join_relative(session_root, Relative(relative)),
      Some(session_root.path),
    )
  } else if path.contains("://") {
    let uri = @common.Uri::parse(path) catch { _ => return (@cmd.none, self) }
    let root = match self.host_session_artifact_root(uri) {
      Some(project_root) => Some(project_root.path)
      None => ctx.root().map(root => root.path)
    }
    (uri, root)
  } else if path.has_prefix("/") || path.clamped_view() =~ re"^[A-Za-z]:[\\/]" {
    guard @resource.of_path(Local, @common.Uri::file(path).path) is Some(file) else {
      return (@cmd.none, self)
    }
    let root = match self.host_session_artifact_root(file) {
      Some(project_root) => Some(project_root.path)
      None => ctx.root().map(root => root.path)
    }
    (file, root)
  } else {
    guard ctx.root() is Some(root) else { return (@cmd.none, self) }
    (@resource.join_relative(root, Relative(path)), Some(root.path))
  }
  guard @resource.belongs_to(file, Local) && @fileeditor.is_html_file(file.path) else {
    return (@cmd.none, self)
  }
  let url = @uri.file_url(file.path)
  let (id, model) = self
    .begin_editor_navigation()
    .add_browser_tab(ctx.owner, resolve_picker=true)
  let dark = self.display.theme.is_dark(self.system_dark)
  (
    @browser_chrome.preview_view(
      on_error=dispatch.map(text => {
        Preview(@preview.Msg::LoadFailed(id~, url~, text~))
      }),
      id~,
      path=file.path,
      root~,
      dark~,
      session=Some(owner.session),
    ),
    {
      ..model,
      preview: @preview.update(LoadingChanged(id~, loading=true), model.preview),
      browser_chrome: model.browser_chrome.reset_pane(),
      right_panel_open: true,
      right_panel_menu_open: false,
    },
  )
}
