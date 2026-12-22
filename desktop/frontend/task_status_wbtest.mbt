///|
fn maximized_terminal_for_task_status() -> @terminal.State {
  let emit : @cmd.Emit[@terminal.Msg] = @cmd.Emit(_ => @cmd.none)
  let input = @terminal.Input(
    ctx=@terminal.Ctx(
      channel=Local,
      session="desktop-test",
      placement=Some(@interop.Scratch(root=None)),
      dark_mode=false,
      connected=false,
    ),
    live_channels=[],
    has_devices=true,
  )
  let (_, open, _) = @terminal.State::empty().handle(
    emit,
    @terminal.Msg::toggle(),
    input,
  )
  open.handle(emit, @terminal.Msg::toggle_maximized(), input).1
}

///|
test "OpenSeek completion behind a maximized terminal stays unread until revealed" {
  let dispatch = test_dispatch()
  let model = {
    ..running_model(),
    window_focused: true,
    terminal: maximized_terminal_for_task_status(),
  }
  let (_, completed) = update_dev(
    dispatch,
    Finished(run_id="r7", status="finished", answer=Some("done")),
    model,
  )
  assert_true(completed.active().unseen_finish)
  for msg in [@terminal.Msg::toggle_maximized(), @terminal.Msg::toggle()] {
    let (_, revealed) = update(dispatch, Terminal(msg), completed)
    assert_false(revealed.active().unseen_finish)
    assert_true(revealed.transcript_is_visible())
  }
}

///|
test "OpenSeek outcomes remain unread while the editor covers the transcript" {
  let dispatch = test_dispatch()
  for (narrow, expanded) in [(false, true), (true, false), (true, true)] {
    let model = {
      ..running_model(),
      window_focused: true,
      narrow,
      right_panel_open: true,
      right_panel_expanded: expanded,
    }
    let (_, completed) = update_dev(
      dispatch,
      Finished(run_id="r7", status="finished", answer=Some("done")),
      model,
    )
    assert_true(
      session_component_input(completed, Local, "desktop-test", "Task A").run_mark
      is @conversation.CompletedMark,
    )
    let (_, revealed) = update(dispatch, ToggleRightPanel, completed)
    assert_true(
      session_component_input(revealed, Local, "desktop-test", "Task A").run_mark
      is @conversation.NoRunMark,
    )
  }
}
