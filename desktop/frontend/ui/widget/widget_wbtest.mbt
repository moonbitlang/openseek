///|
test "fresh_widget_id generates distinct monotonic ids" {
  let first = fresh_widget_id()
  let second = fresh_widget_id()
  assert_true(first != second)
  assert_true(first.has_prefix("__openseek_widget_"))
  assert_true(second.has_prefix("__openseek_widget_"))
}
