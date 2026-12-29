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
  let path = registry.import_repository(
    "org/core",
    Some("main"),
    (_, _) => (),
    clone,
  )
  let again = Registry(home=Path(temp))
  let second = again.import_repository(
    "Org/Core",
    Some("dev"),
    (_, _) => (),
    clone,
  )
  assert_eq(second, path)
  assert_eq(again.catalog().names.get(path.resource_path()), Some("org/core"))
  ignore(again.remove(path.0, _ => ()))
  let reopened = Registry(home=Path(temp))
  let mut restored_name = None
  ignore(
    reopened.add(path.0, catalog => {
      restored_name = catalog.names.get(path.resource_path())
    }),
  )
  assert_eq(restored_name, Some("org/core"))
  ignore(reopened.remove(path.0, _ => ()))
  let selection = reopened.github_import(Branches("org/core", 1), (_, _) => ())
  assert_true(selection is Detached)
  assert_true(reopened.registered().is_empty())
  let third = reopened.github_import(Reopen("org/core"), (_, _) => ())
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
    registry.import_repository("org/core", Some("main"), (_, _) => (), (_, dir) => {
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
async test "GitHub CLI failures stay distinct from an unsigned host" {
  let temp = @fs.tmpdir(prefix="missing-gh-")
  defer @fs.remove(temp, recursive=true)
  try github_token(executable=temp + "/missing-gh") catch {
    NotInstalled => ()
    error => raise error
  } noraise {
    _ => fail("missing executable was treated as signed out")
  }
  assert_eq(
    decode_github_token(1, "", "no oauth token found for github.com"),
    None,
  )
  assert_eq(decode_github_token(4, "", ""), None)
  assert_eq(decode_github_token(0, "fixture\n", ""), Some("fixture"))
  for code in [0, 1, 2] {
    try decode_github_token(code, "", "command failed") catch {
      CommandFailed => ()
      _ => fail("unexpected CLI failure")
    } noraise {
      _ => fail("CLI failure was treated as signed out")
    }
  }
}

///|
async test "a detached checkout deleted before reopening is not replaced with a new clone" {
  let temp = @fs.tmpdir(prefix="github-project-")
  defer @fs.remove(temp, recursive=true)
  let registry = Registry(home=Path(temp))
  let path = registry.import_repository(
    "org/core",
    Some("main"),
    (_, _) => (),
    (_, _) => (),
  )
  ignore(registry.remove(path.0, _ => ()))
  let selection = registry.github_import(Branches("org/core", 1), (_, _) => ())
  assert_true(selection is Detached)
  @fs.remove(path.0, recursive=true)
  let reply = registry.github_import(Reopen("org/core"), (_, _) => ())
  assert_true(reply is Failed(404, None))
  assert_true(registry.registered().is_empty())
}
