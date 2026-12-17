///|
pub fn Card::same_request(self : Card, other : Card) -> Bool {
  self.request == other.request
}

///|
pub fn Card::native_form(
  self : Card,
  locale : @i18n.Locale,
  connected : Bool,
) -> @mobile_shell.Form[Msg] {
  self.draft
  .native_form(self.questions(), locale, disabled=!connected)
  .map(action => Interact(request=self.request.id, action))
}

///|
pub fn Card::view(
  self : Card,
  locale : @i18n.Locale,
  connected : Bool,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  self.draft.view(
    self.questions(),
    self.request.id,
    locale,
    disabled=!connected,
    emit.map(action => Interact(request=self.request.id, action)),
  )
}
