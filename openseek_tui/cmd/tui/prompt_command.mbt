///|
/// Run a shared prompt template such as `/ultrareview [focus]`: start a turn
/// whose prompt is the template followed by the typed `arguments`. The expanded
/// prompt is what the transcript shows, as a resumed session will show it too.
///
/// The command starts a turn of its own, so it runs only while the
/// conversation is idle. Steering it into a running turn would bury the
/// request in unrelated work, and a slash entry cannot be queued with Tab
/// (Tab completes the command name), so a busy conversation rejects it.
fn handle_prompt_command(
  state : State,
  name : String,
  prompt : String,
  arguments : String,
  cmds : Array[Cmd],
) -> Unit {
  guard state.run is Idle else {
    cmds.push(
      AppendItem(
        Error("/\{name} starts a new turn; run it when no task is running."),
      ),
    )
    return
  }
  let focus = arguments.trim()
  let text = if focus.is_empty() { prompt } else { "\{prompt} \{focus}" }
  start_prompt(state, text, cmds)
}

///|
test "ultrareview starts a turn with the review swarm prompt" {
  let state = drain_test_state()
  let cmds = update(
    state,
    UiInput(SlashCommand(name="ultrareview", arguments="")),
  )
  guard cmds is [AppendItem(Input(Prompt(shown))), StartAgent(text, ..)] else {
    fail("expected an echo and a started turn, got \{cmds.length()} commands")
  }
  assert_eq(text, @slash_prompt.ultrareview)
  assert_eq(shown, text)
  assert_true(state.run is Running(_))
}

///|
test "ultrareview appends the typed focus after the prompt" {
  let state = drain_test_state()
  let cmds = update(
    state,
    UiInput(SlashCommand(name="UltraReview", arguments="  the parser  ")),
  )
  guard cmds is [_, StartAgent(text, ..)] else {
    fail("expected a started turn")
  }
  assert_eq(text, "\{@slash_prompt.ultrareview} the parser")
}

///|
test "simplify starts a turn with the simplify sweep prompt" {
  let state = drain_test_state()
  let cmds = update(
    state,
    UiInput(SlashCommand(name="simplify", arguments="openseek_tui")),
  )
  guard cmds is [AppendItem(Input(Prompt(shown))), StartAgent(text, ..)] else {
    fail("expected an echo and a started turn, got \{cmds.length()} commands")
  }
  assert_eq(text, "\{@slash_prompt.simplify} openseek_tui")
  assert_eq(shown, text)
  let busy = update(state, UiInput(SlashCommand(name="simplify", arguments="")))
  assert_eq(error_item_count(busy), 1)
}

///|
test "ultrareview is rejected while a turn runs" {
  let state = drain_test_state()
  let _ = update(state, UiInput(Steer(Prompt("busy"))))
  let cmds = update(
    state,
    UiInput(SlashCommand(name="ultrareview", arguments="")),
  )
  assert_eq(error_item_count(cmds), 1)
  assert_eq(cmds.count_if(cmd => cmd is StartAgent(_, ..)), 0)
  assert_eq(state.pending_steers.length(), 0)
}

///|
test "prompt commands take multi-line focus text" {
  // Shift-Enter after `/ultrareview` starts a focus paragraph; the command must
  // opt in, or the UI sends that entry to the agent as a raw prompt.
  let takes_text = tui_slash_commands()
    .filter(spec => spec.multiline_arguments())
    .map(spec => spec.name())
  // A command that takes no text, like `/exit`, keeps a pasted `/exit` and a
  // newline an ordinary prompt.
  assert_eq(takes_text, ["ultrareview", "simplify", "shrink", "dream"])
}

///|
test "dream starts a turn with the memory workflow prompt" {
  let state = drain_test_state()
  let cmds = update(
    state,
    UiInput(SlashCommand(name="dream", arguments="  recent parser work  ")),
  )
  guard cmds is [AppendItem(Input(Prompt(shown))), StartAgent(text, ..)] else {
    fail("expected an echo and a started turn, got \{cmds.length()} commands")
  }
  assert_eq(text, "\{@slash_prompt.dream} recent parser work")
  assert_eq(shown, text)
}
