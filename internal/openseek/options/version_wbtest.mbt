///|
async test "shared release version matches the root moon.mod" {
  let manifest = @fs.read_text("moon.mod")
  let expected = "version = \"\{@version.VERSION}\""
  assert_true(manifest.split("\n").any(line => line.trim() == expected))
}
