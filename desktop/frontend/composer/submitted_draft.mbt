///|
fn Identity::message_owner_key(self : Identity) -> String {
  "\{self.archive_generation}:\{self.owner.key()}"
}

///|
/// The browser may still hold the typed text when typing and submission are
/// processed in one render. Both rendered values are empty, so the DOM diff
/// skips the value write. Clear only the submitted text in its own empty draft.
fn Entry::submit_message(
  self : Entry,
  emit : @cmd.Emit[Action],
  action : Action,
) -> @cmd.Cmd {
  let owner = self.identity().message_owner_key()
  let text = self.draft.task
  let clear = @cmd.custom_cmd(kind=@cmd.after_render, _ => {
    guard @dom.document().get_element_by_id(MessageInputId).to_option()
      is Some(input) &&
      input.get_attribute("data-empty-message-owner") == Some(owner) &&
      input.get_property("value").to_option() == Some(text) else {
      return
    }
    input.set_property("value", @js.Value::cast_from(""))
  })
  @cmd.batch([emit(action), clear])
}
