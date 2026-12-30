///|
/// The Model after `TextChanged(value)`, the path a held keystroke skips.
fn Model::text_changed(self : Model, input : Input, value : String) -> Model {
  self.update(input, TextChanged(value), Msg::test_emit(), Action::test_emit()).0
}

///|
test "held typing leaves the Model that TextChanged leaves" {
  let input = Input::fixture("")
  let model = Model(input).text_changed(input, "h")
  let typed = model.typed(input, English, "hello")
  assert_true(typed is Some(_))
  assert_true(model.with_typed(typed) == model.text_changed(input, "hello"))
  // Held text stacks: the next keystroke is judged against the shown Model.
  let shown = model.with_typed(typed)
  let typed = shown.typed(input, English, "hello there")
  assert_true(typed is Some(_))
  assert_true(
    model.with_typed(typed) == model.text_changed(input, "hello there"),
  )
}

///|
test "held typing in a goal edits the goal draft" {
  let input = {
    ..Input::fixture(""),
    goal: { draft: Some(""), standing: None, pending: None, },
  }
  let model = Model(input).text_changed(input, "s")
  let typed = model.typed(input, English, "ship it")
  assert_true(typed is Some({ goal: true, .. }))
  let held = model.with_typed(typed)
  assert_true(held == model.text_changed(input, "ship it"))
  assert_eq(held.active(input).goal_draft, Some("ship it"))
  assert_eq(held.active(input).draft.task, "")
}

///|
test "edits that change more than the text go through TextChanged" {
  let input = Input::fixture("")
  let model = Model(input).text_changed(input, "draft")
  // Emptying or starting the draft changes Send and the draft's presence.
  assert_true(Model(input).typed(input, English, "d") is None)
  assert_true(model.typed(input, English, "") is None)
  // A trigger opens a completion menu.
  assert_true(model.typed(input, English, "draft @ma") is None)
  // A slash command opens the command menu.
  let commands = {
    ..input,
    slash_commands: [
      { label: "/review", detail: "", command: "review", prompt: None, },
    ],
  }
  let model_with_commands = Model(commands).text_changed(commands, "x")
  assert_true(model_with_commands.typed(commands, English, "/rev") is None)
  // `!` turns the draft into a shell command.
  let shell = { ..input, shell_available: true, }
  let shell_model = Model(shell).text_changed(shell, "ls")
  assert_true(shell_model.typed(shell, English, "!ls") is None)
  // A disabled composer takes no edits at all.
  let disabled = {
    ..input,
    presentation: { ..input.presentation, disabled: true, },
  }
  assert_true(model.typed(disabled, English, "drafts") is None)
}

///|
test "an edit to a recalled prompt goes through TextChanged" {
  let input = { ..Input::fixture(""), history: ["earlier prompt"], }
  let (recalled, _) = Model(input).update(
    input,
    HistoryMoved(-1),
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_eq(recalled.active(input).draft.task, "earlier prompt")
  assert_true(recalled.typed(input, English, "earlier prompt!") is None)
}

///|
test "typing after an Input change goes through TextChanged once" {
  let input = Input::fixture("")
  let model = Model(input).text_changed(input, "draft")
  // The stored entry still reflects the old turn, so applying text to it
  // would not be the reconciled entry TextChanged stores.
  let running = { ..input, turn_id: Some("turn-1"), }
  assert_true(model.typed(running, English, "drafts") is None)
  let model = model.text_changed(running, "drafts")
  let typed = model.typed(running, English, "drafts!")
  assert_true(typed is Some(_))
  assert_true(model.with_typed(typed) == model.text_changed(running, "drafts!"))
}

///|
test "held text for a retired entry is dropped" {
  let input = Input::fixture("")
  let model = Model(input).text_changed(input, "draft")
  let typed = model.typed(input, English, "drafted")
  let retired = { ..input, entry_changes: [Retire(input.identity.owner)], }
  let (without, _) = model.update(
    retired,
    EntriesChanged,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(without.with_typed(typed) == without)
}
