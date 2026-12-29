///|
test "find_literal_ranges_in_lines and nearest_match_index handle UTF-16, expansion, and viewport anchoring" {
  assert_eq(find_literal_ranges_in_lines(["hello"], ""), [])

  let ranges = find_literal_ranges_in_lines(
    ["fn alpha() {}", "🚀 MoonBit 搜索 moonbit", "A\u0130B"],
    "moonbit",
  )
  assert_eq(ranges, [
    @base_common.Range(2, 4, 2, 11),
    @base_common.Range(2, 15, 2, 22),
  ])

  let expanded = find_literal_ranges_in_lines(["A\u0130B"], "\u0130b")
  assert_eq(expanded, [@base_common.Range(1, 2, 1, 4)])

  // Nearest match picks the first match at or after the viewport/cursor anchor,
  // wrapping to 0 only when all matches lie above the anchor.
  assert_eq(nearest_match_index(ranges, @base_common.Position(1, 1)), 0)
  assert_eq(nearest_match_index(ranges, @base_common.Position(2, 12)), 1)
  assert_eq(nearest_match_index(ranges, @base_common.Position(3, 1)), 0)
}

///|
test "CodeEditorWidget find lifecycle steps with wrap-around and resets on model change" {
  let uri1 = @base_common.Uri::parse("inmemory://test/a.mbt")
  let uri2 = @base_common.Uri::parse("inmemory://test/b.mbt")
  let model1 = @model.TextModel(
    uri1, "a.mbt", "moonbit", 1, "v1", "let item = 1\nlet other = 2\nlet item = 3",
  )
  let model2 = @model.TextModel(uri2, "b.mbt", "moonbit", 1, "v1", "empty")
  let widget = CodeEditorWidget()
  widget.set_model(Some(model1))
  widget.set_position(@base_common.Position(2, 1))

  // Starts at match #2 (line 3) because cursor/anchor is at line 2!
  assert_eq(widget.find("ITEM"), (2, 2))
  // Next wraps around to match #1 (line 1).
  assert_eq(widget.find_next(), (1, 2))
  // Previous wraps back to match #2 (line 3).
  assert_eq(widget.find_next(backward=true), (2, 2))

  widget.clear_find()
  assert_eq(widget.find_next(), (0, 0))

  // Swapping models clears active find state automatically.
  assert_eq(widget.find("item"), (2, 2))
  widget.set_model(Some(model2))
  assert_eq(widget.find_next(), (0, 0))

  widget.dispose()
  model1.dispose()
  model2.dispose()
}
