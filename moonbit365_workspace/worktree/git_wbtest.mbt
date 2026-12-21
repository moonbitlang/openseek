///|
/// A fixture root in the tmpdir's physical spelling. The workspace registry
/// canonicalizes what it stores, so a fixture built from the symlinked
/// spelling (`/tmp` on macOS) would compare unequal to every path the
/// registry hands back.
async fn worktree_test_root(prefix : String) -> @pathx.Absolute {
  @pathx.Path(@fs.realpath(@fs.tmpdir(prefix~))).resolve()
}

///|
#cfg(not(platform="windows"))
async fn prepare_git_repo(dir : @pathx.Absolute) -> Unit {
  @fsx.ensure_dir(dir.to_path())
  ignore(@gitx.run(dir, ["init", "-q"]))
  ignore(
    @gitx.run(dir, [
      "-c", "user.email=test@example.com", "-c", "user.name=test", "-c", "commit.gpgsign=false",
      "commit", "--allow-empty", "-q", "-m", "init",
    ]),
  )
}

///|
test "archive dirty preview includes submodules and counts renames once" {
  let status = " m desktop/lepus\u{0}R  renamed.mbt\u{0}old.mbt\u{0}?? loose.txt\u{0}"
  let (paths, count) = archive_dirty_path_preview(status)
  assert_eq(paths, ["desktop/lepus", "renamed.mbt", "loose.txt"])
  assert_eq(count, 3)
}

///|
test "gitlink paths preserve exact names and deduplicate conflict stages" {
  let index = "100644 dead 0\tplain\u{0}160000 aaa 0\tdeps/one\u{0}160000 bbb 1\twith space\u{0}160000 ccc 2\twith space\u{0}"
  assert_eq(gitlink_paths(index), ["deps/one", "with space"])
}

///|
#cfg(not(platform="windows"))
async test "submodule checkout stops at its hard timeout" {
  let root = worktree_test_root("openseek-worktree-sub-timeout-")
  defer @fs.remove(root.to_string(), recursive=true)
  let dependency = root.join("dependency")
  prepare_git_repo(dependency)
  let repo = root.join("repo")
  prepare_git_repo(repo)
  ignore(@gitx.run(repo, ["config", "protocol.file.allow", "always"]))
  ignore(
    @gitx.run(repo, [
      "-c",
      "protocol.file.allow=always",
      "submodule",
      "add",
      "-q",
      dependency.to_string(),
      "deps/one",
    ]),
  )
  ignore(
    @gitx.run(repo, [
      "-c", "user.email=test@example.com", "-c", "user.name=test", "-c", "commit.gpgsign=false",
      "commit", "-q", "-am", "add submodule",
    ]),
  )
  let checkout = root.join("checkout")
  ignore(@gitx.run(repo, ["worktree", "add", "-q", checkout.to_string()]))
  let detail = try {
    provision_initialized_submodules(repo, checkout, 0)
    "no error"
  } catch {
    WorktreeError(detail) => detail
    error => "\{error}"
  }
  assert_eq(
    detail, "Submodules did not finish initializing within 0 seconds. Increase the checkout timeout in Workspace Settings or leave submodules uninitialized.",
  )
}

///|
#cfg(not(platform="windows"))
async test "rollback leaves another tool's locked worktree alone" {
  let repo = worktree_test_root("worktree-rollback-")
  defer @fs.remove(repo.to_string(), recursive=true)
  prepare_git_repo(repo)
  // A competing tool's worktree can have the same detached base commit.
  let other = worktree_dir(repo, "other")
  ignore(
    @gitx.run(repo, [
      "worktree",
      "add",
      "--detach",
      "--lock",
      "--reason",
      "other tool",
      other.to_string(),
      "HEAD",
    ]),
  )
  rollback_worktree_checkout(repo, "other", "our invocation")
  assert_true(@fsx.is_dir(other.to_path()))
  assert_eq(worktree_lock_reason(repo, "other"), Some("other tool"))
}
