///|
/// The fallback a store on another filesystem takes. It cannot be provoked
/// from a single temporary directory — `rename` succeeds there — so exercise
/// the copy directly: the whole record arrives, the source is gone, and the
/// staging directory it passed through is empty again.
#cfg(not(platform="windows"))
async test "copying a record across filesystems leaves the destination whole" {
  let dir = @fs.tmpdir(prefix="openseek-migrate-copy-")
  defer @fs.remove(dir, recursive=true)
  let root : @pathx.Path = Path(dir)
  guard root.to_absolute() is Some(root) else { fail("expected \{root}") }
  let record = root.join("global/sessions/chat")
  @fsx.ensure_dir(record.join("events").to_path())
  @fsx.write_text(record.join("events/1.jsonl").to_path(), "one\n")
  @fsx.write_text(record.join("meta.json").to_path(), "{}")
  let destination = root.join("workspace/.openseek/sessions/chat")
  let staging = root.join("workspace/.openseek/.migrating/chat")
  @fsx.ensure_dir(destination.join("..").normalize().to_path())
  assert_true(copy_record(record, destination, staging))
  assert_eq(
    @fsx.read_text(destination.join("events/1.jsonl").to_path()),
    "one\n",
  )
  assert_eq(@fsx.read_text(destination.join("meta.json").to_path()), "{}")
  assert_false(@fsx.exists(record.to_path()))
  assert_false(@fsx.exists(staging.to_path()))
}

///|
/// Mark the platform-gated wbtest imports as used: this binding is `_`-prefixed
/// (never warned about) and its body is never evaluated.
let _unused_wbtest_imports : Unit = {
  ignore(@gitx.run)
  ignore(@work_dir.open_target)
}
