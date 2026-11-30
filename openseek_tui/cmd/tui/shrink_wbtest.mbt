///|
test "shrink starts a turn with optional multi-line focus" {
  for
    (focus, ending) in [
      ("", "Focus:"),
      ("unused exports\nin the parser", "Focus: unused exports\nin the parser"),
    ] {
    let state = drain_test_state()
    let cmds = update(
      state,
      UiInput(SlashCommand(name="shrink", arguments=focus)),
    )
    guard cmds is [AppendItem(Input(Prompt(shown))), StartAgent(text, ..)] else {
      fail("expected an echo and a started turn")
    }
    assert_eq(shown, text)
    assert_true(text.contains("\"@builtin/shrink.mbtx\""))
    assert_true(text.has_suffix(ending))

    let busy = update(state, UiInput(SlashCommand(name="shrink", arguments="")))
    guard busy is [AppendItem(Error(message))] else {
      fail("expected the busy-turn error")
    }
    assert_true(message.contains("/shrink"))
  }
}
