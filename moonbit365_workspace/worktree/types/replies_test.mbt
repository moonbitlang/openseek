///|
test "worktree reply errors identify the exact malformed field or member" {
  let row : Map[String, Json] = {
    "name": "wt-1",
    "base": "abc",
    "sessions": ["one", 2],
    "path": "/repo/.worktrees/wt-1",
    "present": true,
  }
  fn check_error(
    expected_path : String,
    expected_message : String,
  ) -> Unit raise {
    let payload : Json = { "worktrees": [Json(row)] }
    try {
      let _ : @types.WorktreesReply = @json.from_json(payload)
      fail("malformed worktree reply was accepted")
    } catch {
      @json.JsonDecodeError((path, message)) => {
        assert_eq(path.to_string(), expected_path)
        assert_eq(message, expected_message)
      }
      error => raise error
    }
  }
  check_error("/worktrees/0/sessions/1", "expected string")
  row["sessions"] = ["one"]
  row["branch"] = false
  check_error("/worktrees/0/branch", "expected string or null")
  row["branch"] = null
  row.remove("present")
  check_error("/worktrees/0/present", "missing required field")
}
