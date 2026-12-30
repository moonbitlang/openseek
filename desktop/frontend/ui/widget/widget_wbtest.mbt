///|
test "fresh_widget_id generates distinct ids" {
  let first = fresh_widget_id()
  let second = fresh_widget_id()
  assert_true(first != second)
}
