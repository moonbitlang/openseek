///|
#cfg(not(platform="windows"))
async test "worktree lifecycle mirrors initialized submodules" {
  git_path_test_lock.acquire()
  defer git_path_test_lock.release()
  let root = worktree_test_root("openseek-worktree-submodules-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  let required = root.join("required")
  let optional = root.join("optional")
  prepare_git_repo(required)
  prepare_git_repo(optional)
  let repo = root.join("repo")
  prepare_git_repo(repo)
  // Local fixture repositories keep the lifecycle test deterministic and
  // offline; production submodules retain Git's normal transport policy.
  ignore(@gitx.run(repo, ["config", "protocol.file.allow", "always"]))
  ignore(
    @gitx.run(repo, [
      "-c",
      "protocol.file.allow=always",
      "submodule",
      "add",
      "-q",
      required.to_string(),
      "deps/required",
    ]),
  )
  ignore(
    @gitx.run(repo, [
      "-c",
      "protocol.file.allow=always",
      "submodule",
      "add",
      "-q",
      optional.to_string(),
      "deps/optional",
    ]),
  )
  ignore(
    @gitx.run(repo, [
      "-c", "user.email=test@example.com", "-c", "user.name=test", "-c", "commit.gpgsign=false",
      "commit", "-q", "-am", "add submodules",
    ]),
  )
  ignore(
    @gitx.run(repo, ["submodule", "deinit", "--force", "--", "deps/optional"]),
  )
  ignore(workspaces.add(repo.to_string(), _ => ()))
  let host = test_host(workspaces)
  let created = create(
    host,
    repo,
    WorktreeOwner::openseek("s-submodules"),
    _ => (),
    name="with-submodules",
  )
  assert_eq(created.name, "with-submodules")
  let checkout = repo.join(".worktrees/with-submodules")
  assert_eq(
    @gitx.run(checkout.join("deps/required"), ["rev-parse", "HEAD"]),
    @gitx.run(required, ["rev-parse", "HEAD"]),
  )
  assert_false(@fsx.exists(checkout.join("deps/optional/.git").to_path()))
  // Repair follows the same provisioning rule after an external deletion.
  @fs.remove(checkout.to_string(), recursive=true)
  ignore(
    create(
      host,
      repo,
      WorktreeOwner::openseek("s-submodules"),
      _ => (),
      name="with-submodules",
    ),
  )
  assert_eq(
    @gitx.run(checkout.join("deps/required"), ["rev-parse", "HEAD"]),
    @gitx.run(required, ["rev-parse", "HEAD"]),
  )
  assert_false(@fsx.exists(checkout.join("deps/optional/.git").to_path()))
  // Removal always passes a single `--force` (plain `worktree remove`
  // refuses any gitlink checkout, clean or not); an external lock takes a
  // second `--force`, so Git itself keeps refusing a locked checkout.
  ignore(
    @gitx.run(repo, [
      "worktree", "lock", "--reason", "held by test", ".worktrees/with-submodules",
    ]),
  )
  let locked_detail = try {
    ignore(remove(host, repo, "with-submodules", false, _ => ()))
    "no error"
  } catch {
    @core.WorktreeError(detail) => detail
    error => "\{error}"
  }
  assert_true(locked_detail.contains("locked"))
  assert_true(@fsx.is_dir(checkout.to_path()))
  ignore(@gitx.run(repo, ["worktree", "unlock", ".worktrees/with-submodules"]))
  // Once unlocked, clean removal unregisters and deletes the checkout.
  let removed = remove(host, repo, "with-submodules", false, _ => ())
  assert_eq(removed.worktrees.length(), 0)
  assert_false(@fsx.exists(checkout.to_path()))
  // This workspace setting leaves even an initialized main-checkout
  // submodule untouched in subsequent worktrees.
  ignore(
    workspaces.update_settings(
      repo.to_string(),
      _ => (),
      checkout_submodules=false,
    ),
  )
  let skipped = create(
    host,
    repo,
    WorktreeOwner::openseek("s-without-submodules"),
    _ => (),
    name="without-submodules",
  )
  assert_eq(skipped.name, "without-submodules")
  let skipped_checkout = repo.join(".worktrees/without-submodules")
  assert_false(
    @fsx.exists(skipped_checkout.join("deps/required/.git").to_path()),
  )
}
