///|
const FirstAttempt = "0123456789abcdef0123456789abcdef"

///|
const NextAttempt = "abcdef0123456789abcdef0123456789"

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
    ignore(host.prepare(repo, "draft", FirstAttempt))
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
  assert_eq(registry.cancel_preparation(repo, "draft", NextAttempt), None)
  assert_true(@fs.exists(checkout.to_string()))
  assert_eq(registry.cancel_preparation(repo, "draft", FirstAttempt), None)
  assert_eq(registry.cancel_preparation(repo, "draft", FirstAttempt), None)
  assert_false(@fs.exists(checkout.to_string()))
  assert_eq(@gitx.run(repo, ["for-each-ref", WorktreeRecoveryPrefix]), "")
  let retry = host.prepare(repo, "draft", NextAttempt)
  assert_eq(registry.cancel_preparation(repo, "draft", FirstAttempt), None)
  assert_true(@fs.exists(checkout.to_string()))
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
  assert_eq(
    registry.cancel_preparation(repo, "draft", NextAttempt),
    Some("wt-1"),
  )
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
  ignore(@gitx.run(repo, ["config", "status.showUntrackedFiles", "no"]))
  @fsx.write_text(repo.join(".git/info/exclude").to_path(), "*.ignored\n")
  for file in ["notes.ignored", "notes.txt"] {
    let created = host.prepare(repo, "draft", FirstAttempt)
    let checkout = repo.join(".worktrees").join(created.name)
    let path = checkout.join(file).to_path()
    @fsx.write_text(path, "keep me")
    assert_eq(
      registry.cancel_preparation(repo, "draft", FirstAttempt),
      Some(created.name),
    )
    assert_true(registry.list(repo).worktrees.is_empty())
    assert_eq(@fsx.read_text_if_exists(path), Some("keep me"))
    let retry = host.prepare(repo, "draft", NextAttempt)
    assert_true(retry.name != created.name)
    assert_eq(registry.cancel_preparation(repo, "draft", NextAttempt), None)
  }
}

///|
#cfg(not(platform="windows"))
async test "incomplete checkout releases its own lock without losing files or blocking retry" {
  let root = worktree_test_root("partial-checkout-")
  defer @fs.remove(root.to_string(), recursive=true)
  let repo = root.join("repo")
  prepare_git_repo(repo)
  let registry = test_registry(root.join("metadata"))
  let host = test_worktree_host(repo, registry, {})
  let created = host.prepare(repo, "draft", FirstAttempt)
  let checkout = repo.join(".worktrees").join(created.name)
  let entry = registry.read_worktrees_unlocked(repo)[0]
  registry.write_worktrees(repo, [{ ..entry, provisioning: true, }])
  ignore(
    @gitx.run(repo, [
      "worktree",
      "lock",
      "--reason",
      "\{entry.lock_prefix()}\{FirstAttempt}",
      checkout.to_string(),
    ]),
  )
  let path = checkout.join("partial").to_path()
  @fsx.write_text(path, "preserve")
  assert_eq(
    registry.cancel_preparation(repo, "draft", FirstAttempt),
    Some(created.name),
  )
  assert_eq(worktree_lock_reason(repo, created.name), None)
  assert_eq(host.prepare(repo, "draft", NextAttempt).name, "wt-2")
  assert_eq(@fsx.read_text_if_exists(path), Some("preserve"))
}

///|
#cfg(not(platform="windows"))
async test "an expected checkout never falls back to root or gets silently replaced" {
  let root = worktree_test_root("expected-checkout-")
  defer @fs.remove(root.to_string(), recursive=true)
  let repo = root.join("repo")
  prepare_git_repo(repo)
  let registry = test_registry(root.join("metadata"))
  let host = test_worktree_host(repo, registry, {})
  assert_true(can_create(repo))
  assert_false(can_create(repo.join(".git")))
  let child = repo.join("nested")
  @fsx.ensure_dir(child.to_path())
  assert_false(can_create(child))
  assert_eq(registry.run_dir(repo, "root"), repo)
  for expected in ["wt-1", "wt-2"] {
    try {
      ignore(registry.run_dir(repo, "draft", expected~))
      fail("accepted a missing or different binding")
    } catch {
      WorktreeError(_) => ()
      error => raise error
    }
    try {
      ignore(host.repair(repo, "draft", expected))
      fail("replaced a missing or different binding")
    } catch {
      WorktreeError(_) => ()
      error => raise error
    }
    if expected == "wt-1" {
      ignore(host.prepare(repo, "draft", FirstAttempt))
    }
  }
}
