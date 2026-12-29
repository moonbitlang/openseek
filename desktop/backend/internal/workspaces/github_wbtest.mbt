///|
async test "import reopens a managed checkout without touching files, even after detach" {
  let temp = @fs.tmpdir(prefix="github-project-")
  defer @fs.remove(temp, recursive=true)
  let registry = Registry(home=Path(temp))
  let mut clones = 0
  async fn clone(branch : String, dir : String) -> Unit {
    assert_eq(branch, "main")
    clones += 1
    @fsx.write_text(@pathx.Path(dir).join("draft"), "uncommitted")
  }
  let imported = registry.import_repository(
    "org/core",
    Some("main"),
    _ => (),
    clone,
  )
  let path = @pathx.Absolute::parse_resource_path(imported.id.0)
  let again = Registry(home=Path(temp))
  let second = again.import_repository("Org/Core", Some("dev"), _ => (), clone)
  assert_eq(second, imported)
  assert_eq(again.catalog(), [imported])
  assert_eq(imported.name, "org/core")
  ignore(again.remove(path.0, _ => ()))
  let reopened = Registry(home=Path(temp))
  assert_eq(reopened.add(path.0, _ => ()), imported)
  ignore(reopened.remove(path.0, _ => ()))
  let unused : async () -> @connectors.GithubAuth = () => {
    fail("unexpected credential lookup")
  }
  let selection = reopened.github_import(
    Branches("org/core", 1),
    _ => (),
    auth=unused,
  )
  assert_true(selection is Detached)
  assert_true(reopened.registered().is_empty())
  let third = reopened.github_import(Reopen("org/core"), _ => (), auth=unused)
  guard third is Project(project) else { fail("expected existing project") }
  assert_eq(project.id.0, path.resource_path())
  assert_true(reopened.registered().contains(path))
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
    registry.import_repository("org/core", Some("main"), _ => (), (_, dir) => {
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

///|
async test "a detached checkout deleted before reopening is not replaced with a new clone" {
  let temp = @fs.tmpdir(prefix="github-project-")
  defer @fs.remove(temp, recursive=true)
  let registry = Registry(home=Path(temp))
  let imported = registry.import_repository("org/core", Some("main"), _ => (), (
    _,
    _,
  ) => ())
  let path = @pathx.Absolute::parse_resource_path(imported.id.0)
  ignore(registry.remove(path.0, _ => ()))
  let selection = registry.github_import(Branches("org/core", 1), _ => (), auth=() => {
    connector_id: "fixture",
    client_id: "fixture",
    token: None,
  })
  assert_true(selection is Detached)
  @fs.remove(path.0, recursive=true)
  let reply = registry.github_import(Reopen("org/core"), _ => (), auth=() => {
    connector_id: "fixture",
    client_id: "fixture",
    token: None,
  })
  assert_true(reply is Failed(404, None))
  assert_true(registry.registered().is_empty())
}
