///|
fn Model::native_document_toolbar(self : Model) -> NativeSurface? {
  self.native_document_toolbar_with(
    workspace_switcher=@mobile_shell.owns(WorkspacePanel),
  )
}

///|
fn Model::native_document_toolbar_with(
  self : Model,
  workspace_switcher~ : Bool,
) -> NativeSurface? {
  guard self.file_panel_visible() &&
    self.dock_state().active is Some(File(_) | GitDiff(_)) else {
    return None
  }
  let actions = @mobile_shell.Form::new()
  let ctx = file_ctx(self)
  guard self.file_panel.document_toolbar(ctx, self.locale, actions)
    is Some(fields) else {
    return None
  }
  let form = actions.map(action => Msg::FileEditor(action))
  if workspace_switcher {
    let (launcher, _) = self.native_workspace_launcher(
      form,
      active_kind=self.workspace_tab_kind(self.dock_state().active),
      include_search=false,
    )
    fields["launcher"] = Json::array(launcher)
  }
  if !(fields.get("loading") is Some(True)) &&
    fields.get("extra") is Some(Array(extra)) {
    let updated = extra.copy()
    if self.dock_state().active is Some(File(path~)) {
      let target = path.to_string()
      let valid_target = self.workspace_file(target) == Some(path) &&
        !(self.file_panel.docs.get(path) is Some({ state: TabDeleted, .. }))
      if valid_target {
        if ctx.can_preview_html(desktop=self.is_desktop) &&
          @fileeditor.is_html_file(path.path) &&
          (
            !(ctx.owner is @interop.Cloud(..)) ||
            self.workspace_relative(path) is Some(_)
          ) {
          updated.push(
            form.control(
              "preview",
              tray_text(
                self.locale,
                "Preview",
                "预览",
                "預覽",
                "プレビュー",
                "Vista previa",
              ),
              PreviewFile(target),
            ),
          )
        }
        if !self.is_domestic_web() {
          updated.push(
            form.control(
              "share",
              tray_text(
                self.locale,
                "Share",
                "分享",
                "分享",
                "共有",
                "Compartir",
              ),
              ShareFile(target),
            ),
          )
        }
        if ctx.owner is @interop.Cloud(..) {
          updated.push(
            form.control(
              "download",
              tray_text(
                self.locale,
                "Download",
                "下载",
                "下載",
                "ダウンロード",
                "Descargar",
              ),
              DownloadFile(target),
              enabled=self.file_panel.download is None,
            ),
          )
        }
      }
    }
    fields["extra"] = Json::array(updated)
  }
  fields["close"] = form.control(
    "close",
    native_back(self.locale),
    NavigateBackRightPanel,
  )
  Some({ fields, form, })
}
