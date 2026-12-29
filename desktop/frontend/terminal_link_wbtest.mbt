///|
test "TerminalLinkActivated opens Host workspace file:// links directly in the editor" {
  let dispatch = test_dispatch()
  let model = test_model()
  let root = model.ready_workspace_root().unwrap()
  let expected = @resource.join_relative(root, Relative("src/main.mbt"))

  let (_, opened) = update(
    dispatch,
    TerminalLinkActivated(url="file://\{root.path}/src/main.mbt:42-48"),
    model,
  )
  assert_eq(@dock.active_file(opened.dock_state()), Some(expected))
  assert_true(opened.right_panel_open)
  assert_true(opened.opened_editor_since(model))
  assert_true(opened.file_panel.docs.contains(expected))

  // A workspace directory literally named `~` stays a workspace resource URI
  // and never passes through host `@home.expand`.
  let tilde_expected = @resource.join_relative(root, Relative("~/notes.txt"))
  let (_, tilde_opened) = update(
    dispatch,
    TerminalLinkActivated(url="file://\{root.path}/~/notes.txt"),
    model,
  )
  assert_eq(@dock.active_file(tilde_opened.dock_state()), Some(tilde_expected))
  assert_true(tilde_opened.opened_editor_since(model))

  // Encoded `#` opens the literal workspace file instead of stripping a suffix.
  let encoded_expected = @resource.join_relative(root, Relative("report#L12"))
  let (_, encoded_opened) = update(
    dispatch,
    TerminalLinkActivated(url="file://\{root.path}/report%23L12"),
    model,
  )
  assert_eq(
    @dock.active_file(encoded_opened.dock_state()),
    Some(encoded_expected),
  )
  assert_true(encoded_opened.opened_editor_since(model))

  for
    ignored_url in [
      "file:///etc/passwd",
      "file://\{root.path}/../outside.mbt",
      "file://\{root.path}-sibling/src/main.mbt",
      "file://\{root.path}",
      "javascript:alert(1)",
    ] {
    let (_, ignored) = update(
      dispatch,
      TerminalLinkActivated(url=ignored_url),
      model,
    )
    assert_false(ignored.opened_editor_since(model))
    assert_true(ignored.docks == model.docks)
    assert_false(ignored.right_panel_open)
  }
}

///|
test "TerminalLinkActivated ignores Cloud file:// links without hardcoded container paths" {
  let dispatch = test_dispatch()
  let model = integrated_cloud_model()

  for
    url in [
      "file:///workspace/src/main.mbt:12:4", "file://cloud-pod/var/lib/cloud-agents/sessions/cloud-a/workspace/src/main.mbt:12-18",
      "file:///mnt/checkouts/demo/README.md#L1", "file:///etc/passwd", "javascript:alert(1)",
    ] {
    let (_, ignored) = update(dispatch, TerminalLinkActivated(url~), model)
    assert_false(ignored.opened_editor_since(model))
    assert_true(ignored.docks == model.docks)
    assert_false(ignored.right_panel_open)
  }
}

///|
test "TerminalLinkActivated routes http(s) URLs through ExternalLinkClicked on desktop" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  let (_, opened) = update(
    dispatch,
    TerminalLinkActivated(url="https://terminal.example/docs"),
    model,
  )
  assert_true(opened.right_panel_open)
  assert_false(opened.opened_editor_since(model))
  assert_true(@dock.active_browser(opened.dock_state()) is Some(_))
}
