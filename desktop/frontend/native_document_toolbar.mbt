///|
fn Model::native_document_toolbar(self : Model) -> NativeSurface? {
  guard self.file_panel_visible() && self.dock_state().active is Some(File(_)) else {
    return None
  }
  let actions = @mobile_shell.Form::new()
  guard self.file_panel.document_toolbar(file_ctx(self), self.locale, actions)
    is Some(fields) else {
    return None
  }
  let form = actions.map(action => Msg::FileEditor(action))
  fields["close"] = form.control(
    "close",
    native_close(self.locale),
    CloseRightPanel,
  )
  Some({ fields, form, })
}
