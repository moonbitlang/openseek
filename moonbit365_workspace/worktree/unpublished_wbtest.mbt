///|
#cfg(not(platform="windows"))
async test "a stopped checkout can be recovered before the final registry write" {
  let root = worktree_test_root("pending-checkout-")
  defer @fs.remove(root.to_string(), recursive=true)
  let repo = root.join("repo")
  prepare_git_repo(repo)
  let registry = test_registry(root.join("metadata"))
  let mut writes = 0
  let interrupted : Registry = {
    ..registry,
    write_text_atomic: (file, text) => {
      writes += 1
      if writes == 2 {
        raise WorktreeError("interrupted")
      }
      (registry.write_text_atomic)(file, text)
    },
  }
  let host = test_worktree_host(repo, interrupted, {})
  let stopped = try {
    ignore(host.create(repo, "draft", _ => (), unpublished=true))
    false
  } catch {
    WorktreeError(_) => true
    error => raise error
  }
  assert_true(stopped)
  assert_true(registry.list(repo).worktrees.is_empty())
  assert_true(registry.tree_dir(repo, "draft") is None)
  let checkout = repo.join(".worktrees").join("wt-1")
  assert_true(@fs.exists(checkout.to_string()))
  assert_true(worktree_lock_reason(repo, "wt-1") is Some(_))
  registry.discard_unpublished(repo, "other")
  assert_true(@fs.exists(checkout.to_string()))
  registry.discard_unpublished(repo, "draft")
  registry.discard_unpublished(repo, "draft")
  assert_false(@fs.exists(checkout.to_string()))
  assert_eq(@gitx.run(repo, ["for-each-ref", WorktreeRecoveryPrefix]), "")
  let retry = host.create(repo, "draft", _ => (), unpublished=true)
  assert_eq(retry.name, "wt-1")
  ignore(
    @gitx.run(repo, [
      "worktree",
      "lock",
      "--reason",
      "keep",
      checkout.to_string(),
    ]),
  )
  try {
    registry.discard_unpublished(repo, "draft")
    fail("must not remove a checkout locked by another tool")
  } catch {
    WorktreeError(_) => ()
    error => raise error
  }
  assert_eq(worktree_lock_reason(repo, "wt-1"), Some("keep"))
}

///|
#cfg(not(platform="windows"))
async test "unpublished cleanup preserves ignored and hidden untracked files" {
  let root = worktree_test_root("pending-files-")
  defer @fs.remove(root.to_string(), recursive=true)
  let repo = root.join("repo")
  prepare_git_repo(repo)
  let registry = test_registry(root.join("metadata"))
  let host = test_worktree_host(repo, registry, {})
  let created = host.create(repo, "draft", _ => (), unpublished=true)
  let checkout = repo.join(".worktrees").join(created.name)
  ignore(@gitx.run(repo, ["config", "status.showUntrackedFiles", "no"]))
  @fsx.write_text(repo.join(".git/info/exclude").to_path(), "*.ignored\n")
  for file in ["notes.ignored", "notes.txt"] {
    let path = checkout.join(file).to_path()
    @fsx.write_text(path, "keep me")
    try {
      registry.discard_unpublished(repo, "draft")
      fail("cleanup should refuse to delete user files")
    } catch {
      WorktreeError(_) => ()
      error => raise error
    }
    assert_eq(@fsx.read_text_if_exists(path), Some("keep me"))
    @fs.remove(path.to_string())
  }
  registry.discard_unpublished(repo, "draft")
  assert_false(@fs.exists(checkout.to_string()))
  assert_true(registry.list(repo).worktrees.is_empty())
}
