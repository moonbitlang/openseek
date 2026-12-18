///|
#cfg(not(platform="windows"))
async test "read_text_if_exists distinguishes missing, empty and unreadable files" {
  let dir = @fs.tmpdir(prefix="workspace-read-")
  defer @fs.remove(dir, recursive=true)
  let file = @pathx.Path(dir).join("file")
  assert_eq(@fsx.read_text_if_exists(file), None)
  @fsx.write_text(file, "")
  assert_eq(@fsx.read_text_if_exists(file), Some(""))
  let cycle = @pathx.Path(dir).join("cycle")
  @fs.symlink(cycle.to_string(), target=cycle.to_string())
  try @fsx.read_text_if_exists(cycle) catch {
    @os_error.OsError(_, ..) => ()
    error => raise error
  } noraise {
    _ => fail("a symlink loop must raise a read error")
  }
}
