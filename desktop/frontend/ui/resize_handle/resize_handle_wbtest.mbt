///|
test "axis metadata and keyboard step direction" {
  assert_eq(Col.attr_value(), "col")
  assert_eq(Row.attr_value(), "row")
  assert_eq(Col.aria_orientation(), "vertical")
  assert_eq(Row.aria_orientation(), "horizontal")
  assert_eq(Col.key_delta("ArrowLeft", 24), Some(-24))
  assert_eq(Col.key_delta("ArrowRight", 24), Some(24))
  assert_eq(Col.key_delta("ArrowUp", 24), None)
  assert_eq(Row.key_delta("ArrowUp", 24), Some(-24))
  assert_eq(Row.key_delta("ArrowDown", 24), Some(24))
  assert_eq(Row.key_delta("ArrowLeft", 24), None)
}
