///|
test "parse_terminal_file_url reuses uri decoding and editor position suffixes" {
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

  for
    rejected in [
      "https://example.com/a.mbt", "javascript:alert(1)", "file:///work/a.mbt?x=1",
      "file:///work/a.mbt#bad-fragment", "file:///work/a.mbt#L20-L10", "file://user@host/work/a.mbt",
      "file://host:8080/work/a.mbt", "file:///work/dir/", "file:///work\\a.mbt",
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
test "open_terminal_link routes Host workspace file:// links and rejects out-of-workspace targets" {
  let dispatch = test_dispatch()
  let model = test_model()
  let root = model.active_checkout().unwrap().placement
    .unwrap()
    .checkout_root()
    .unwrap()
  let (_, pending) = open_terminal_link(
    dispatch,
    model,
    "file://\{root.path}/src/main.mbt:42-48",
  )
  assert_eq(
    pending.file_panel.file_link_generation,
    model.file_panel.file_link_generation + 1,
  )

  for
    ignored_url in [
      "file:///etc/passwd",
      "file://\{root.path}/../outside.mbt",
      "file://\{root.path}-sibling/src/main.mbt",
      "file://\{root.path}",
      "javascript:alert(1)",
    ] {
    let (_, ignored) = open_terminal_link(dispatch, model, ignored_url)
    assert_eq(
      ignored.file_panel.file_link_generation,
      model.file_panel.file_link_generation,
    )
    assert_false(ignored.right_panel_open)
  }
}

///|
test "open_terminal_link routes Cloud session workspace file:// links and rejects other sessions or traversal" {
  let dispatch = test_dispatch()
  let model = integrated_cloud_model()
  let expected = @resource.join_relative(
    file_ctx(model).root().unwrap(),
    Relative("src/main.mbt"),
  )

  for
    url in [
      "file://cloud-pod/var/lib/cloud-agents/sessions/cloud-a/workspace/src/main.mbt:12-18",
      "file:///workspace/src/main.mbt:12:4",
    ] {
    let (_, opened) = open_terminal_link(dispatch, model, url)
    assert_eq(@dock.active_file(opened.dock_state()), Some(expected))
    assert_true(opened.right_panel_open)
    assert_true(opened.file_panel.docs.contains(expected))
  }

  for
    url in [
      "file:///var/lib/cloud-agents/sessions/cloud-other/workspace/src/main.mbt",
      "file:///workspace/../etc/passwd", "file:///etc/passwd", "javascript:alert(1)",
    ] {
    let (_, ignored) = open_terminal_link(dispatch, model, url)
    assert_true(ignored.docks == model.docks)
    assert_false(ignored.right_panel_open)
  }
}

///|
test "open_terminal_link routes http(s) URLs through ExternalLinkClicked on desktop" {
  let dispatch = test_dispatch()
  let model = test_model()
  let (_, opened) = open_terminal_link(
    dispatch, model, "https://terminal.example/docs",
  )
  assert_true(opened.right_panel_open)
  assert_true(@dock.active_browser(opened.dock_state()) is Some(_))
}
