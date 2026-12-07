///|
fn Model::can_attach_pdf_capture(self : Model) -> Bool {
  guard self.quote_screen() is Some(ChatQuote) else { return false }
  let input = self.composer_input()
  input.quote_target() is Some(_) && input.presentation.images_enabled
}
