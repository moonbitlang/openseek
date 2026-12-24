///|
test "tool result clamp snaps a UTF-16 cut before a surrogate pair" {
  let marker = tool_result_truncation_marker
  let prefix = String::make(max_tool_result_chars - marker.length() - 1, 'x')
  let tail = String::make(marker.length() + 1, 'y')
  let clamped = clamp_tool_result_content("\{prefix}😀\{tail}")
  assert_true(clamped.has_suffix(marker))
  assert_false(clamped.contains("😀"))
  assert_true(clamped.length() <= max_tool_result_chars)
}
