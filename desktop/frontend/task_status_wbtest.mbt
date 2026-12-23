///|
fn maximized_terminal_for_task_status() -> @terminal.PanelState {
  { open: true, maximized: true, }
}

///|
test "OpenSeek completion behind a maximized terminal stays unread until revealed" {
  let dispatch = test_dispatch()
  let model = {
    ..running_model(),
    window_focused: true,
    terminal_panel: maximized_terminal_for_task_status(),
  }
  let (_, completed) = update_dev(
    dispatch,
    Finished(run_id="r7", status="finished", answer=Some("done")),
    model,
  )
  assert_true(completed.active().unseen_finish)
  for
    msg in [
      TerminalPanelAction(@terminal.ToggleMaximized),
      ToggleTerminal,
      TerminalPanelAction(@terminal.Hide),
    ] {
    let (_, revealed) = update(dispatch, msg, completed)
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
