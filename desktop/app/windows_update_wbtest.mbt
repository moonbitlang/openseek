///|
async test "a Windows install attempt reports interruption only when reopening the original version" {
  let dir = @fs.tmpdir(prefix="windows-update-attempt-")
  defer @fs.remove(dir, recursive=true)
  let marker = @pathx.Path(dir).join("attempt.json").to_string()
  let attempt = "{\"from\":\"1.0.0\",\"to\":\"1.1.0\"}"
  assert_eq(previous_windows_update(marker, "1.0.0"), None)
  @fs.write_text(marker, attempt, create_mode=CreateNew)
  assert_eq(previous_windows_update(marker, "1.0.0"), Some("1.1.0"))
  assert_eq(previous_windows_update(marker, "1.0.0"), None)
  @fs.write_text(marker, attempt, create_mode=CreateNew)
  assert_eq(previous_windows_update(marker, "1.2.0"), None)
}
