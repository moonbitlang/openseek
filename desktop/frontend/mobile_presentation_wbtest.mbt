///|
test "a split pane keeps transcript actions available until the terminal covers the chat" {
  let dispatch = test_dispatch()
  let files = {
    ..running_model(),
    window_focused: true,
    narrow: false,
    right_panel_open: true,
    right_panel_expanded: false,
  }
  assert_true(files.mobile_presentation().transcript_visible)
  let (_, docked) = update(dispatch, Terminal(@terminal.ToggleTerminal), files)
  assert_true(docked.mobile_presentation().transcript_visible)
  let (_, covered) = update(
    dispatch,
    Terminal(@terminal.ToggleMaximized),
    docked,
  )
  assert_false(covered.mobile_presentation().transcript_visible)
  let (_, restored) = update(
    dispatch,
    Terminal(@terminal.ToggleMaximized),
    covered,
  )
  assert_true(restored.mobile_presentation().transcript_visible)
}
