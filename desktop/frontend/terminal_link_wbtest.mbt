///|
test "parse_terminal_file_url decodes URIs, preserves encoded literal filenames, and parses positions" {
  @debug.assert_eq(
    parse_terminal_file_url("file:///work/project/src/cc/ast.mbt", None),
    Some(("/work/project/src/cc/ast.mbt", None)),
  )
  @debug.assert_eq(
    parse_terminal_file_url("file:///work/project/src/cc/ast.mbt:228", None),
    Some(("/work/project/src/cc/ast.mbt", Some(@common.Range(228, 1, 228, 1)))),
  )
  @debug.assert_eq(
    parse_terminal_file_url("file:///work/project/src/cc/ast.mbt:228:12", None),
    Some(
      ("/work/project/src/cc/ast.mbt", Some(@common.Range(228, 12, 228, 12))),
    ),
  )
  @debug.assert_eq(
    parse_terminal_file_url("file:///work/project/src/cc/ast.mbt:228-240", None),
    Some(("/work/project/src/cc/ast.mbt", Some(@common.Range(228, 1, 240, 1)))),
  )
  @debug.assert_eq(
    parse_terminal_file_url(
      "file://MacBook-Pro.local/work/my%20project/a%20b.mbt#L12-L20",
      Some("MacBook-Pro.local"),
    ),
    Some(("/work/my project/a b.mbt", Some(@common.Range(12, 1, 20, 1)))),
  )
  @debug.assert_eq(
    parse_terminal_file_url(
      "file://MacBook-Pro/work/src/main.mbt",
      Some("MacBook-Pro.local"),
    ),
    Some(("/work/src/main.mbt", None)),
  )
  @debug.assert_eq(
    parse_terminal_file_url(
      "file://MacBook-Pro.local/work/src/main.mbt",
      Some("MacBook-Pro"),
    ),
    Some(("/work/src/main.mbt", None)),
  )
  @debug.assert_eq(
    parse_terminal_file_url("file://localhost/work/src/main.mbt#L4", None),
    Some(("/work/src/main.mbt", Some(@common.Range(4, 1, 4, 1)))),
  )
  @debug.assert_eq(
    parse_terminal_file_url(
      "file:///C:/Users/alice/project/src/main.mbt:15-18",
      None,
    ),
    Some(
      (
        "/C:/Users/alice/project/src/main.mbt",
        Some(@common.Range(15, 1, 18, 1)),
      ),
    ),
  )
  @debug.assert_eq(
    parse_terminal_file_url("file:///C:/Users/alice/project/src/main.mbt", None),
    Some(("/C:/Users/alice/project/src/main.mbt", None)),
  )
  // Percent-encoded `#` and `:` remain literal filename characters rather than
  // being mistaken for line/column suffixes.
  @debug.assert_eq(
    parse_terminal_file_url("file:///work/project/report%23L12", None),
    Some(("/work/project/report#L12", None)),
  )
  @debug.assert_eq(
    parse_terminal_file_url("file:///work/project/foo%3A10", None),
    Some(("/work/project/foo:10", None)),
  )
  @debug.assert_eq(
    parse_terminal_file_url("file:///work/project/foo%3A10:25", None),
    Some(("/work/project/foo:10", Some(@common.Range(25, 1, 25, 1)))),
  )
  @debug.assert_eq(
    parse_terminal_file_url("file:///work/project/report%23L12#L5", None),
    Some(("/work/project/report#L12", Some(@common.Range(5, 1, 5, 1)))),
  )

  for
    rejected in [
      "https://example.com/a.mbt", "javascript:alert(1)", "file:///work/a.mbt?x=1",
      "file:///work/a.mbt#", "file:///work/a.mbt#bad-fragment", "file:///work/a.mbt#L20-L10",
      "file://user@host/work/a.mbt", "file://host:8080/work/a.mbt", "file:///work/dir/",
      "file:///work/dir/:10", "file:///work\\a.mbt",
    ] {
    assert_true(parse_terminal_file_url(rejected, None) is None)
  }
  assert_true(
    parse_terminal_file_url(
      "file://other.local/work/a.mbt",
      Some("workstation.local"),
    )
    is None,
  )
}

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
test "TerminalLinkActivated opens Cloud session workspace file:// links and rejects traversal" {
  let dispatch = test_dispatch()
  let model = integrated_cloud_model()
  let expected = @resource.join_relative(
    model.ready_workspace_root().unwrap(),
    Relative("src/main.mbt"),
  )

  for
    url in [
      "file://cloud-pod/var/lib/cloud-agents/sessions/cloud-a/workspace/src/main.mbt:12-18",
      "file:///workspace/src/main.mbt:12:4",
    ] {
    let (_, opened) = update(dispatch, TerminalLinkActivated(url~), model)
    assert_eq(@dock.active_file(opened.dock_state()), Some(expected))
    assert_true(opened.right_panel_open)
    assert_true(opened.opened_editor_since(model))
    assert_true(opened.file_panel.docs.contains(expected))
  }

  let nested_expected = @resource.join_relative(
    model.ready_workspace_root().unwrap(),
    Relative("sessions/cloud-a/workspace/nested.mbt"),
  )
  let (_, nested_opened) = update(
    dispatch,
    TerminalLinkActivated(
      url="file:///workspace/sessions/cloud-a/workspace/nested.mbt",
    ),
    model,
  )
  assert_eq(
    @dock.active_file(nested_opened.dock_state()),
    Some(nested_expected),
  )

  for
    url in [
      "file:///var/lib/cloud-agents/sessions/cloud-other/workspace/src/main.mbt",
      "file:///tmp/fake/sessions/cloud-a/workspace/src/main.mbt", "file:///workspace/../etc/passwd",
      "file:///etc/passwd", "javascript:alert(1)",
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
