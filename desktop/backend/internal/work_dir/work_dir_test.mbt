///|
async test "only first use of an explicit standalone workspace allocates its directory" {
  let home = @pathx.Path(@fs.realpath(@fs.tmpdir(prefix="work-dir-"))).resolve()
  defer @fs.remove(home.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=home.to_path())
  guard @session_store.conversation_scope(workspaces) is Some(scope) else {
    fail("expected a standalone store")
  }
  let workspace = scope.workspace.resource_path()
  guard @work_dir.Workspace::resolve("draft", workspace~, workspaces~)
    is Some(target) else {
    fail("expected a draft workspace")
  }
  assert_true(target.lookup() is Pending)
  assert_true(@work_dir.Workspace::resolve("draft", workspaces~) is None)
  assert_true(
    @work_dir.resolve_in_workspace("draft", "", workspace~, workspaces~) is None,
  )
  assert_false(@fs.exists(scope.root.to_string()))
  let cwd = target.prepare()
  assert_true(cwd != scope.workspace)
  assert_eq(target.lookup(), Ready(cwd))
  assert_eq(target.prepare(), cwd)
  assert_true(
    @work_dir.Workspace::resolve(
      "other",
      workspace=cwd.resource_path(),
      workspaces~,
    )
    is None,
  )
  @fs.remove(cwd.to_string(), recursive=true)
  assert_true(target.lookup() is Missing)
  try target.prepare() catch {
    @session_store.StoreError(_) => ()
    error => raise error
  } noraise {
    _ => fail("missing directories require explicit recovery")
  }
  assert_false(@fs.exists(cwd.to_string()))
}

///|
test "absolute paths open as themselves" {
  guard @pathx.Path("/home/u/repo").to_absolute() is Some(cwd) else {
    fail("expected an absolute working-directory fixture")
  }
  assert_true(
    @work_dir.open_target(Some(cwd), Path("/etc/hosts")) == Path("/etc/hosts"),
  )
  // Normalized, but never re-rooted into the working directory.
  assert_true(
    @work_dir.open_target(Some(cwd), Path("/a/b/../c.mbt")) == Path("/a/c.mbt"),
  )
}

///|
test "relative paths are taken against the working directory" {
  guard @pathx.Path("/home/u/repo").to_absolute() is Some(cwd) else {
    fail("expected an absolute working-directory fixture")
  }
  assert_true(
    @work_dir.open_target(Some(cwd), Path("core/builtin/array.mbt")) ==
    Path("/home/u/repo/core/builtin/array.mbt"),
  )
  assert_true(
    @work_dir.open_target(Some(cwd), Path("./main.mbt")) ==
    Path("/home/u/repo/main.mbt"),
  )
}

///|
test "a relative path with no working directory is left untouched" {
  assert_true(
    @work_dir.open_target(None, Path("core/builtin/array.mbt")) ==
    Path("core/builtin/array.mbt"),
  )
  assert_true(@work_dir.open_target(None, Path("")) == Path(""))
}

///|
async test "host-authorized workspaces are exact and session-scoped" {
  let root = @fs.tmpdir(prefix="openseek-authorized-workspace-")
  let session = "host-authorized-workspace-test"
  @work_dir.revoke_host_workspace(session)
  @work_dir.authorize_host_workspace(session, root)
  guard @pathx.Path(root).to_absolute().bind(path => path.to_uri_path())
    is Some(resource) else {
    fail("expected a resource path")
  }
  let resource = match resource {
    ['/', drive, ':', '/', .. rest] =>
      "/" + drive.to_ascii_lowercase().to_string() + ":/" + rest.to_owned()
    _ => resource
  }
  let exact = @work_dir.resolve_host_workspace_authorization(session, resource)
  let authorized = @work_dir.resolve_in_workspace(
    session,
    "src/main.mbt",
    workspace=resource,
  )
  let other_session = @work_dir.resolve_in_workspace(
    "host-other-workspace-test",
    "src/main.mbt",
    workspace=resource,
  )
  let escape = @work_dir.resolve_in_workspace(
    session,
    "../outside",
    workspace=resource,
  )
  @work_dir.revoke_host_workspace(session)
  let revoked = @work_dir.resolve_in_workspace(session, "", workspace=resource)
  let exact_revoked = @work_dir.resolve_host_workspace_authorization(
    session, resource,
  )
  @fs.remove(root, recursive=true) catch {
    _ => ()
  }
  assert_eq(
    authorized,
    @pathx.Path(root)
    .join(Relative("src/main.mbt"))
    .to_absolute()
    .map(path => path.normalize()),
  )
  assert_true(other_session is None)
  assert_true(exact is Some(_))
  assert_true(escape is None)
  assert_true(revoked is None)
  assert_true(exact_revoked is None)
}
