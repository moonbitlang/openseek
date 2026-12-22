///|
test "normalize_content_for_matching maps CRLF and surrogate pairs" {
  // a, 😀 (two code units), CRLF -> LF, b
  let (normalized, offset_map) = @matching.normalize_content_for_matching(
    "a😀\r\nb",
  )
  assert_eq(normalized, "a😀\nb")
  assert_eq(offset_map, [0, 1, 2, 3, 5])
}
