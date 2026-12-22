// Tests. The lifecycle tests exercise the real git binary (like the CLI's
// subtask lifecycle tests) against isolated workspace registries.

///|
/// A fixture root in the tmpdir's physical spelling. The workspace registry
/// canonicalizes what it stores, so a fixture built from the symlinked
/// spelling (`/tmp` on macOS) would compare unequal to every path the
/// registry hands back.
async fn worktree_test_root(prefix : String) -> @pathx.Absolute {
  @pathx.Path(@fs.realpath(@fs.tmpdir(prefix~))).resolve()
}

///|
/// Serializes git-spawning tests against the `PATH`-shimming test in
/// `recovery_wbtest.mbt`, which temporarily prepends a fake `git` binary.
#cfg(not(platform="windows"))
let git_path_test_lock : @async.Mutex = Mutex()

///|
/// A host with no engine behind it: `live` names the conversations the pump
/// would report a slot for, and every drained session is appended to
/// `drained` instead of closing a process.
#cfg(not(platform="windows"))
fn test_host(
  workspaces : @workspaces.Registry,
  live~ : Array[String] = [],
  drained~ : Array[String] = [],
) -> WorktreeHost {
  {
    workspaces,
    lifecycle_lock: Mutex(),
    session_is_live: session => live.contains(session),
    session_is_moving: _ => false,
    drain_sessions: sessions => drained.append(sessions),
  }
}

///|
#cfg(not(platform="windows"))
async test "failed worktree registry staging preserves every live row" {
  let root = worktree_test_root("openseek-worktree-atomic-write-")
  defer @fs.remove(root.to_string(), recursive=true)
  let retained : Json = {
    "name": "retained",
    "branch": "openseek/retained",
    "base": "abc",
    "sessions": ["other-session"],
  }
  write_fixture(root, [retained])
  // The sidecar must already exist so the failure happens at publication.
  lock_worktrees_file(root).release()
  // A store that refuses new files makes the staging write fail before
  // publication, modeling an interrupted or rejected one. A leftover at a
  // fixed temporary name no longer does: the save names its file randomly,
  // so that one crash cannot block every later save.
  let store = @workspaces.store_root(root).to_string()
  @fs.chmod(store, 0o555)
  let failed = try {
    ignore(drop_placements(root, ["other-session"]))
    ""
  } catch {
    @core.WorktreeError(message) => message
    error => raise error
  }
  @fs.chmod(store, 0o755)
  assert_true(failed.contains("could not save the worktree list"))
  let after = @json.parse(@fsx.read_text(worktrees_file(root).to_path()))
  assert_eq(after, { "worktrees": [retained] })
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
#cfg(not(platform="windows"))
async test "attach refuses a linked worktree, keeps main and non-git attachable" {
  git_path_test_lock.acquire()
  defer git_path_test_lock.release()
  let root = worktree_test_root("openseek-worktree-attach-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  let repo = root.join("repo")
  prepare_git_repo(repo)
  ignore(
    @gitx.run(repo, ["worktree", "add", "-q", root.join("linked").to_string()]),
  )
  let detail = try {
    ignore(workspaces.add(root.join("linked").to_string(), _ => ()))
    "no error"
  } catch {
    @core.WorktreeError(detail) => detail
    error => "\{error}"
  }
  assert_true(detail.contains("linked git worktree"))
  // The main checkout, one of its subdirectories, and a plain directory all
  // stay attachable — in particular the guard must not misfire on paths whose
  // `.git` is elsewhere for other reasons.
  assert_true(workspaces.add(repo.to_string(), _ => ()).contains(repo))
  let sub = repo.join("sub")
  @fsx.ensure_dir(sub.to_path())
  assert_true(workspaces.add(sub.to_string(), _ => ()).contains(sub))
  let plain = root.join("plain")
  @fsx.ensure_dir(plain.to_path())
  assert_true(workspaces.add(plain.to_string(), _ => ()).contains(plain))
}

///|
#cfg(not(platform="windows"))
async test "worktree create provisions detached checkout, recovery ref, registry, exclusion" {
  git_path_test_lock.acquire()
  defer git_path_test_lock.release()
  let root = worktree_test_root("openseek-worktree-create-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  let repo = root.join("repo")
  prepare_git_repo(repo)
  ignore(workspaces.add(repo.to_string(), _ => ()))
  let host = test_host(workspaces)
  let committed : Ref[Int32] = Ref(-1)
  let reply = create(
    host,
    repo,
    WorktreeOwner::openseek("s-fix-auth"),
    infos => committed.val = infos.length(),
    name="fix-auth",
  )
  assert_eq(committed.val, 1)
  assert_eq(reply.name, "fix-auth")
  guard reply.worktrees is [info] else { fail("expected one worktree") }
  assert_eq(info.name, "fix-auth")
  assert_eq(info.branch, None)
  guard fixture_rows(repo) is [entry] else { fail("missing registry row") }
  let recovery_ref = entry.recovery_ref
  assert_true(recovery_ref.has_prefix("\{WorktreeRecoveryPrefix}\{info.name}-"))
  assert_eq(
    @gitx.run(repo, [
      "for-each-ref", "--format=%(refname)", "refs/heads/openseek/",
    ]),
    "",
  )
  assert_eq(info.base, @gitx.run(repo, ["rev-parse", "HEAD"]))
  // Creation IS the binding: the entry carries its conversation from birth.
  assert_eq(info.sessions, ["s-fix-auth"])
  assert_eq(tree_base(repo, "s-fix-auth"), Some(info.base))
  assert_eq(tree_base(repo, "workspace-root"), None)
  assert_eq(info.path, repo.join(".worktrees/fix-auth").to_string())
  assert_true(info.present)
  assert_true(@fsx.is_dir(repo.join(".worktrees/fix-auth").to_path()))
  assert_true(
    @gitx.probe(repo, ["show-ref", "--verify", "--quiet", recovery_ref])
    is Some(_),
  )
  // The new checkout sits detached at the recorded base.
  assert_eq(
    @gitx.run(repo.join(".worktrees/fix-auth"), [
      "rev-parse", "--abbrev-ref", "HEAD",
    ]),
    "HEAD",
  )
  let exclude = @fsx.read_text(repo.join(".git/info/exclude").to_path())
  assert_true(exclude.contains(".worktrees/"))
  assert_true(exclude.contains(".openseek/"))
  guard list(repo, workspaces~).worktrees is [listed] else {
    fail("expected one listed worktree")
  }
  assert_eq(listed.name, "fix-auth")
  assert_true(listed.present)
}

///|
#cfg(not(platform="windows"))
async test "explicit registry removal can prune a vanished worktree" {
  git_path_test_lock.acquire()
  defer git_path_test_lock.release()
  let root = worktree_test_root("openseek-worktree-release-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  let repo = root.join("repo")
  prepare_git_repo(repo)
  ignore(workspaces.add(repo.to_string(), _ => ()))
  let host = test_host(workspaces)
  ignore(
    create(host, repo, WorktreeOwner::openseek("s-release"), _ => (), name="wt"),
  )
  @fs.remove(repo.join(".worktrees/wt").to_string(), recursive=true)
  // The low-level protocol operation remains available for orphan cleanup.
  // The bundled UI does not expose it for a conversation; Archive retains the
  // row so a later Unarchive still requires explicit Repair.
  let reply = remove(host, repo, "wt", false, _ => ())
  assert_eq(reply.worktrees.length(), 0)
  // Unbound, the conversation runs in the workspace again — no refusal.
  assert_eq(run_dir(repo, "s-release").to_string(), repo.to_string())
}

///|
#cfg(not(platform="windows"))
async test "worktree names are host-generated and skip surviving references" {
  git_path_test_lock.acquire()
  defer git_path_test_lock.release()
  let root = worktree_test_root("openseek-worktree-autoname-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  let repo = root.join("repo")
  prepare_git_repo(repo)
  ignore(workspaces.add(repo.to_string(), _ => ()))
  let host = test_host(workspaces)
  let first = create(host, repo, WorktreeOwner::openseek("s-1"), _ => ())
  assert_eq(first.name, "wt-1")
  // The session is the idempotency key: a replay (a retry after a lost
  // reply) gets the existing binding back, never a second checkout.
  let replay = create(host, repo, WorktreeOwner::openseek("s-1"), _ => ())
  assert_eq(replay.name, "wt-1")
  assert_eq(replay.worktrees.length(), 1)
  let second = create(host, repo, WorktreeOwner::openseek("s-2"), _ => ())
  assert_eq(second.name, "wt-2")
  // Removal keeps the recovery ref, so a fresh name never resurrects wt-1.
  ignore(remove(host, repo, "wt-1", false, _ => ()))
  let third = create(host, repo, WorktreeOwner::openseek("s-3"), _ => ())
  assert_eq(third.name, "wt-3")
  guard list(repo, workspaces~).worktrees is [a, b] else {
    fail("expected two registered worktrees")
  }
  assert_eq(a.name, "wt-2")
  assert_eq(b.name, "wt-3")
  // A bare `openseek/wt-4` left behind by a build that minted unsalted
  // branches is history too: the counter moves past it instead of pairing
  // the directory with a lookalike salted branch.
  ignore(@gitx.run(repo, ["branch", "openseek/wt-4"]))
  let next = create(host, repo, WorktreeOwner::openseek("s-5"), _ => ())
  assert_eq(next.name, "wt-5")
  let replay = create(host, repo, WorktreeOwner::openseek("s-5"), _ => ())
  assert_eq(replay.name, "wt-5")
  guard replay.worktrees.iter().find_first(info => info.name == "wt-5")
    is Some(info) else {
    fail("expected worktree row")
  }
  assert_eq(info.sessions, ["s-5"])
}

///|
#cfg(not(platform="windows"))
async test "worktree remove prunes an externally deleted checkout" {
  git_path_test_lock.acquire()
  defer git_path_test_lock.release()
  let root = worktree_test_root("openseek-worktree-prune-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  let repo = root.join("repo")
  prepare_git_repo(repo)
  ignore(workspaces.add(repo.to_string(), _ => ()))
  let host = test_host(workspaces)
  ignore(
    create(host, repo, WorktreeOwner::openseek("s-gone"), _ => (), name="gone"),
  )
  @fs.remove(repo.join(".worktrees/gone").to_string(), recursive=true)
  guard list(repo, workspaces~).worktrees is [listed] else {
    fail("expected the deleted worktree to stay listed")
  }
  assert_false(listed.present)
  ignore(remove(host, repo, "gone", false, _ => ()))
  assert_eq(list(repo, workspaces~).worktrees.length(), 0)
  assert_false(
    @gitx.run(repo, ["worktree", "list", "--porcelain"]).contains(
      ".worktrees/gone",
    ),
  )
}
