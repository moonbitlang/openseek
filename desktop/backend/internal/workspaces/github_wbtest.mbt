///|
async test "import reopens a managed checkout without touching files, even after detach" {
  let temp = @fs.tmpdir(prefix="github-project-")
  defer @fs.remove(temp, recursive=true)
  let registry = Registry(home=Path(temp))
  let mut clones = 0
  async fn clone(dir : String) -> Unit {
    clones += 1
    @fsx.write_text(@pathx.Path(dir).join("draft"), "uncommitted")
  }
  let path = registry.import_repository(
    "org/core",
    "main",
    (_, _, _) => (),
    clone,
  )
  let again = Registry(home=Path(temp))
  let second = again.import_repository(
    "Org/Core",
    "dev",
    (_, _, _) => (),
    clone,
  )
  assert_eq(second, path)
  assert_eq(again.catalog().1.get(path.resource_path()), Some("org/core"))
  ignore(again.remove(path.0, _ => ()))
  let third = again.import_repository(
    "org/core",
    "main",
    (_, _, _) => (),
    clone,
  )
  assert_eq(third, path)
  assert_eq(clones, 1)
  assert_eq(@fsx.read_text(path.join("draft").to_path()), "uncommitted")
}

///|
async test "failed GitHub checkout leaves no project or partial files" {
  let temp = @fs.tmpdir(prefix="github-project-")
  defer @fs.remove(temp, recursive=true)
  let registry = Registry(home=Path(temp))
  let mut attempted = ""
  let result = Some(
    registry.import_repository("org/core", "main", (_, _, _) => (), dir => {
      attempted = dir
      @fsx.write_text(@pathx.Path(dir).join("partial"), "partial")
      raise WorkspaceError("interrupted")
    }),
  ) catch {
    WorkspaceError("interrupted") => None
    e => raise e
  }
  assert_true(result is None && !attempted.is_empty())
  assert_false(@fsx.exists(Path(attempted)))
  assert_true(registry.registered().is_empty())
}
