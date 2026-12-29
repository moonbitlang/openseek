// Lifecycle regressions use isolated workspace registries and real Git refs.

///|
#cfg(not(platform="windows"))
async fn collect_recovery_fixture(repo : @pathx.Absolute) -> Unit {
  ignore(@gitx.run(repo, ["reflog", "expire", "--expire=now", "--all"]))
  ignore(@gitx.run(repo, ["gc", "--prune=now"]))
}

///|
#cfg(not(platform="windows"))
async fn commit_recovery_fixture(
  checkout : @pathx.Absolute,
  message : String,
) -> String {
  ignore(
    @gitx.run(checkout, [
      "-c", "user.email=test@example.com", "-c", "user.name=test", "-c", "commit.gpgsign=false",
      "commit", "--allow-empty", "-q", "-m", message,
    ]),
  )
  @gitx.run(checkout, ["rev-parse", "HEAD"])
}

///|
#cfg(not(platform="windows"))
async fn create_refusal(
  host : WorktreeHost,
  workspace : @pathx.Absolute,
  session : String,
  name : String,
) -> String {
  try {
    ignore(
      create(host, workspace, WorktreeOwner::openseek(session), _ => (), name~),
    )
    "no error"
  } catch {
    @core.WorktreeError(detail) => detail
    error => "\{error}"
  }
}

///|
#cfg(not(platform="windows"))
async fn remove_refusal(
  host : WorktreeHost,
  workspace : @pathx.Absolute,
  name : String,
  force : Bool,
) -> String {
  try {
    ignore(remove(host, workspace, name, force, _ => ()))
    "no error"
  } catch {
    @core.WorktreeError(detail) => detail
    error => "\{error}"
  }
}

///|
#cfg(not(platform="windows"))
async fn with_recovery_fixture(
  body : async (@pathx.Absolute, WorktreeHost) -> Unit,
) -> Unit {
  git_path_test_lock.acquire()
  defer git_path_test_lock.release()
  let root = worktree_test_root("openseek-worktree-recovery-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  let repo = root.join("repo with 空间")
  prepare_git_repo(repo)
  ignore(workspaces.add(repo.to_string(), _ => ()))
  body(repo, test_host(workspaces))
}

///|
#cfg(not(platform="windows"))
async test "archive refuses to delete checkout when saving HEAD fails" {
  with_recovery_fixture((repo, host) => {
    let owner = WorktreeOwner::openseek("save-failure")
    let created = create(host, repo, owner, _ => ())
    guard fixture_rows(repo) is [entry] else { fail("missing row") }
    let checkout = worktree_dir(repo, created.name)
    let head = commit_recovery_fixture(checkout, "must survive failed save")
    let lock_path = repo.join(".git").join(entry.recovery_ref + ".lock")
    @fsx.write_text(lock_path.to_path(), "held by another writer")
    let refused = try {
      ignore(owner.archive_checkout(host, false, workspace=repo))
      false
    } catch {
      _ => true
    }
    assert_true(refused)
    assert_true(@fsx.is_dir(checkout.to_path()))
    assert_eq(@gitx.run(checkout, ["rev-parse", "HEAD"]), head)
  })
}

///|
#cfg(not(platform="windows"))
async test "archiving and removing missing checkouts retain their OpenSeek save points" {
  with_recovery_fixture((repo, host) => {
    let archived = WorktreeOwner::openseek("archived")
    let removed = WorktreeOwner::openseek("removed")
    let a = create(host, repo, archived, _ => ())
    let b = create(host, repo, removed, _ => ())
    let a_dir = worktree_dir(repo, a.name)
    let b_dir = worktree_dir(repo, b.name)
    let saved = @gitx.run(a_dir, ["rev-parse", "HEAD"])
    let refs_before = @gitx.run(repo, [
      "for-each-ref",
      "--format=%(refname) %(objectname)",
      WorktreeRecoveryPrefix,
    ])
    ignore(commit_recovery_fixture(a_dir, "externally deleted archive"))
    ignore(commit_recovery_fixture(b_dir, "externally deleted removal"))
    @fs.remove(a_dir.to_string(), recursive=true)
    @fs.remove(b_dir.to_string(), recursive=true)
    let b_metadata = repo.join(".git/worktrees").join(b.name).join("HEAD")
    let b_head_before = @fsx.try_read_text(b_metadata.to_path())
    assert_true(b_head_before is Some(_))
    assert_eq(archived.archive_checkout(host, false, workspace=repo), None)
    assert_eq(@fsx.try_read_text(b_metadata.to_path()), b_head_before)
    ignore(remove(host, repo, b.name, false, _ => ()))
    assert_eq(
      @gitx.run(repo, [
        "for-each-ref",
        "--format=%(refname) %(objectname)",
        WorktreeRecoveryPrefix,
      ]),
      refs_before,
    )
    collect_recovery_fixture(repo)
    ignore(create(host, repo, archived, _ => ()))
    assert_eq(@gitx.run(a_dir, ["rev-parse", "HEAD"]), saved)
  })
}

///|
#cfg(not(platform="windows"))
async test "detached archive survives GC and later user-created branches" {
  with_recovery_fixture((repo, host) => {
    let owner = WorktreeOwner::openseek("archive")
    let created = create(host, repo, owner, _ => ())
    guard created.worktrees is [info] else { fail("missing worktree") }
    let checkout = worktree_dir(repo, info.name)
    let head = commit_recovery_fixture(checkout, "detached work")
    assert_eq(owner.archive_checkout(host, false, workspace=repo), None)
    assert_false(@fsx.exists(checkout.to_path()))
    collect_recovery_fixture(repo)
    let restored = create(host, repo, owner, _ => ())
    assert_eq(restored.name, created.name)
    assert_eq(@gitx.run(checkout, ["rev-parse", "HEAD"]), head)
    assert_eq(
      @gitx.run(checkout, ["rev-parse", "--abbrev-ref", "HEAD"]),
      "HEAD",
    )
    assert_eq(tree_base(repo, "archive"), Some(info.base))
    // Publishing later is an ordinary branch creation from the task's HEAD.
    ignore(@gitx.run(checkout, ["switch", "-c", "feature/publish"]))
    let published = commit_recovery_fixture(checkout, "published work")
    assert_eq(owner.archive_checkout(host, false, workspace=repo), None)
    assert_false(@fsx.exists(checkout.to_path()))
    collect_recovery_fixture(repo)
    ignore(create(host, repo, owner, _ => ()))
    assert_eq(@gitx.run(checkout, ["rev-parse", "HEAD"]), published)
    assert_eq(
      @gitx.run(repo, ["rev-parse", "refs/heads/feature/publish"]),
      published,
    )
    assert_eq(
      @gitx.run(checkout, ["rev-parse", "--abbrev-ref", "HEAD"]),
      "HEAD",
    )
    assert_eq(tree_base(repo, "archive"), Some(info.base))
  })
}

///|
#cfg(not(platform="windows"))
async test "an unreadable registry cannot redirect a session or replace its placement" {
  with_recovery_fixture((repo, host) => {
    ignore(create(host, repo, WorktreeOwner::openseek("first"), _ => ()))
    let checkout = run_dir(repo, "first")
    let file = worktrees_file(repo).to_path()
    let before = @fsx.read_text(file)
    // The file is unreadable but its parent still permits atomic replacement.
    @fs.chmod(file.to_string(), 0)
    let (run_refused, create_error) = {
      defer @async.protect_from_cancel(() => @fs.chmod(file.to_string(), 0o644))
      let run_refused = try {
        ignore(run_dir(repo, "first"))
        false
      } catch {
        @core.WorktreeError(_) => true
        error => raise error
      }
      (run_refused, create_refusal(host, repo, "second", "another"))
    }
    assert_eq(@fsx.read_text(file), before)
    assert_true(run_refused)
    assert_true(create_error.contains("could not read the worktree list"))
    assert_false(@fsx.exists(worktree_dir(repo, "another").to_path()))
    assert_eq(run_dir(repo, "first"), checkout)
  })
}

///|
#cfg(not(platform="windows"))
async test "failed registry publication rolls back only its own locked checkout" {
  with_recovery_fixture((repo, host) => {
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
    assert_true(@fsx.is_dir(other.to_path()))
    assert_true(
      @gitx.output(repo, ["worktree", "list", "--porcelain"]).contains(
        "locked other tool",
      ),
    )
    // Leave registry reads and locking available. Only staging the new file
    // should fail, after Git has provisioned the checkout.
    lock_worktrees_file(repo).release()
    let store = @workspaces.store_root(repo).to_string()
    @fs.chmod(store, 0o555)
    let refused = {
      defer @async.protect_from_cancel(() => @fs.chmod(store, 0o755))
      create_refusal(host, repo, "failed", "failed")
    }
    assert_true(refused.contains("could not save the worktree list"))
    assert_false(@fsx.exists(worktree_dir(repo, "failed").to_path()))
    assert_eq(
      @gitx.run(repo, [
        "for-each-ref",
        "--format=%(refname)",
        WorktreeRecoveryPrefix,
      ]),
      "",
    )
    assert_true(list(repo, workspaces=host.workspaces).worktrees.is_empty())
    assert_true(@fsx.is_dir(other.to_path()))
  })
}

///|
#cfg(not(platform="windows"))
async test "legacy branch registry still archives and restores its branch" {
  with_recovery_fixture((repo, host) => {
    let base = @gitx.run(repo, ["rev-parse", "HEAD"])
    let checkout = worktree_dir(repo, "legacy")
    ignore(
      @gitx.run(repo, [
        "worktree",
        "add",
        "-b",
        "openseek/legacy",
        checkout.to_string(),
      ]),
    )
    let head = commit_recovery_fixture(checkout, "legacy work")
    write_fixture(repo, [
      {
        "name": "legacy",
        "branch": "openseek/legacy",
        "base": base,
        "sessions": ["legacy"],
      },
    ])
    let owner = WorktreeOwner::openseek("legacy")
    assert_eq(owner.archive_checkout(host, false, workspace=repo), None)
    assert_false(@fsx.exists(checkout.to_path()))
    collect_recovery_fixture(repo)
    let restored = create(host, repo, owner, _ => ())
    guard restored.worktrees is [info] else { fail("missing legacy row") }
    assert_eq(info.branch, Some("openseek/legacy"))
    assert_eq(
      @gitx.run(checkout, ["rev-parse", "--abbrev-ref", "HEAD"]),
      "openseek/legacy",
    )
    assert_eq(@gitx.run(checkout, ["rev-parse", "HEAD"]), head)
    assert_eq(tree_base(repo, "legacy"), Some(base))
  })
}

///|
#cfg(not(platform="windows"))
async test "repair after external prune and GC restores the last archive save point" {
  with_recovery_fixture((repo, host) => {
    let owner = WorktreeOwner::openseek("pruned")
    let created = create(host, repo, owner, _ => ())
    let checkout = worktree_dir(repo, created.name)
    let base = @gitx.run(checkout, ["rev-parse", "HEAD"])
    let saved = commit_recovery_fixture(checkout, "saved by archive")
    assert_eq(owner.archive_checkout(host, false, workspace=repo), None)
    ignore(create(host, repo, owner, _ => ()))
    let external = commit_recovery_fixture(
      checkout, "external commit after save",
    )
    assert_true(saved != base && saved != external)
    @fs.remove(checkout.to_string(), recursive=true)
    ignore(@gitx.run(repo, ["worktree", "prune", "--expire=now"]))
    collect_recovery_fixture(repo)
    ignore(create(host, repo, owner, _ => ()))
    assert_eq(@gitx.run(checkout, ["rev-parse", "HEAD"]), saved)
    assert_eq(tree_base(repo, "pruned"), Some(base))
  })
}

///|
#cfg(not(platform="windows"))
async test "repair restores the OpenSeek save point without touching other worktrees" {
  with_recovery_fixture((repo, host) => {
    let first = WorktreeOwner::openseek("first")
    let second = WorktreeOwner::openseek("second")
    let a = create(host, repo, first, _ => ())
    let b = create(host, repo, second, _ => ())
    let a_dir = worktree_dir(repo, a.name)
    let b_dir = worktree_dir(repo, b.name)
    let saved = @gitx.run(a_dir, ["rev-parse", "HEAD"])
    let external = commit_recovery_fixture(a_dir, "external commit")
    ignore(commit_recovery_fixture(b_dir, "another task's external commit"))
    assert_true(saved != external)
    let refs_before = @gitx.run(repo, [
      "for-each-ref",
      "--format=%(refname) %(objectname)",
      WorktreeRecoveryPrefix,
    ])
    @fs.remove(a_dir.to_string(), recursive=true)
    @fs.remove(b_dir.to_string(), recursive=true)
    let b_metadata = repo.join(".git/worktrees").join(b.name).join("HEAD")
    let b_head_before = @fsx.try_read_text(b_metadata.to_path())
    assert_true(b_head_before is Some(_))
    ignore(create(host, repo, first, _ => ()))
    assert_eq(@gitx.run(a_dir, ["rev-parse", "HEAD"]), saved)
    assert_eq(@fsx.try_read_text(b_metadata.to_path()), b_head_before)
    assert_eq(
      @gitx.run(repo, [
        "for-each-ref",
        "--format=%(refname) %(objectname)",
        WorktreeRecoveryPrefix,
      ]),
      refs_before,
    )
    assert_false(@fsx.exists(b_dir.to_path()))
  })
}

///|
#cfg(not(platform="windows"))
async test "worktree create names the holder in every refusal" {
  git_path_test_lock.acquire()
  defer git_path_test_lock.release()
  let root = worktree_test_root("openseek-worktree-refuse-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  let repo = root.join("repo")
  prepare_git_repo(repo)
  ignore(workspaces.add(repo.to_string(), _ => ()))
  let host = test_host(workspaces)
  assert_true(
    create_refusal(host, root.join("unregistered"), "s", "x").contains(
      "not a registered workspace",
    ),
  )
  assert_true(create_refusal(host, repo, "s", "-x").contains("worktree names"))
  assert_true(
    create_refusal(host, repo, "a/b", "x").contains("session id invalid"),
  )
  // Binding is for new conversations: one with durable history keeps the
  // tree it grew up in.
  @fsx.ensure_dir(
    @workspaces.store_root(repo).join("sessions").join("s-old").to_path(),
  )
  assert_true(
    create_refusal(host, repo, "s-old", "x").contains("already has history"),
  )
  // The session must be new EVERYWHERE: history in the global store, a
  // binding in another workspace's registry, and an in-flight first turn
  // all refuse — any of them would fork the conversation's routing.
  guard workspaces.global_store_root() is Some(global) else {
    fail("expected a global store under HOME")
  }
  @fsx.ensure_dir(global.join("sessions/s-global").to_path())
  assert_true(
    create_refusal(host, repo, "s-global", "x").contains("already has history"),
  )
  let elsewhere = root.join("elsewhere")
  @fsx.ensure_dir(elsewhere.to_path())
  ignore(workspaces.add(elsewhere.to_string(), _ => ()))
  write_fixture(elsewhere, [
    {
      "name": "wt-e",
      "branch": "openseek/wt-e",
      "base": "abc",
      "sessions": ["s-elsewhere"],
    },
  ])
  assert_true(
    create_refusal(host, repo, "s-elsewhere", "x").contains(
      "already runs in a worktree of",
    ),
  )
  // A conversation the host already holds a slot for is mid-first-turn; its
  // durable record has not landed yet, so only the host can say so.
  assert_true(
    create_refusal(test_host(workspaces, live=["s-live"]), repo, "s-live", "x").contains(
      "already starting",
    ),
  )
  ignore(
    create(host, repo, WorktreeOwner::openseek("s-dup"), _ => (), name="dup"),
  )
  assert_true(
    create_refusal(host, repo, "s-2", "dup").contains("already exists"),
  )
  @fsx.ensure_dir(repo.join(".worktrees/held").to_path())
  assert_true(
    create_refusal(host, repo, "s-3", "held").contains("already exists on disk"),
  )
  // A workspace that is not a git repository cannot host worktrees; a linked
  // worktree registered before the attach guard existed is refused too.
  let plain = root.join("plain")
  @fsx.ensure_dir(plain.to_path())
  ignore(workspaces.add(plain.to_string(), _ => ()))
  assert_true(
    create_refusal(host, plain, "s", "x").contains("not a git repository"),
  )
  // A repository SUBDIRECTORY stays attachable but cannot host worktrees:
  // the checkout would land inside it as untracked noise at the wrong depth.
  let sub = repo.join("sub")
  @fsx.ensure_dir(sub.to_path())
  ignore(workspaces.add(sub.to_string(), _ => ()))
  assert_true(
    create_refusal(host, sub, "s-sub", "x").contains("repository subdirectory"),
  )
}

///|
#cfg(not(platform="windows"))
async test "worktree remove enforces the dirty check and keeps recovery references" {
  git_path_test_lock.acquire()
  defer git_path_test_lock.release()
  let root = worktree_test_root("openseek-worktree-remove-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  let repo = root.join("repo")
  prepare_git_repo(repo)
  ignore(workspaces.add(repo.to_string(), _ => ()))
  let host = test_host(workspaces)
  assert_true(
    remove_refusal(host, repo, "nope", false).contains(
      "does not contain the requested worktree",
    ),
  )
  ignore(
    create(host, repo, WorktreeOwner::openseek("s-w1"), _ => (), name="w1"),
  )
  @fs.write_text(
    repo.join(".worktrees/w1/junk.txt").to_string(),
    "x",
    create_mode=CreateOrTruncate,
  )
  assert_true(
    remove_refusal(host, repo, "w1", false).contains("uncommitted changes"),
  )
  assert_eq(list(repo, workspaces~).worktrees.length(), 1)
  guard fixture_rows(repo) is [w1_entry] else { fail("missing first row") }
  let committed : Ref[Int32] = Ref(-1)
  let forced = remove(host, repo, "w1", true, infos => {
    committed.val = infos.length()
  })
  assert_eq(committed.val, 0)
  assert_eq(forced.worktrees.length(), 0)
  assert_false(@fsx.exists(repo.join(".worktrees/w1").to_path()))
  // Committed work remains reachable after removal.
  assert_true(
    @gitx.probe(repo, ["show-ref", "--verify", "--quiet", w1_entry.recovery_ref])
    is Some(_),
  )
  ignore(
    create(host, repo, WorktreeOwner::openseek("s-w2"), _ => (), name="w2"),
  )
  guard fixture_rows(repo) is [w2_entry] else { fail("missing second row") }
  let committed_head = commit_recovery_fixture(
    worktree_dir(repo, "w2"),
    "keep removed work",
  )
  ignore(remove(host, repo, "w2", false, _ => ()))
  collect_recovery_fixture(repo)
  assert_eq(
    @gitx.run(repo, ["rev-parse", w2_entry.recovery_ref]),
    committed_head,
  )
  assert_eq(list(repo, workspaces~).worktrees.length(), 0)
  assert_true(
    @gitx.probe(repo, ["show-ref", "--verify", "--quiet", w2_entry.recovery_ref])
    is Some(_),
  )
}

///|
async test "unsupported Git worktree listing refuses creation before publication" {
  if @async.platform is Windows {
    return
  }
  with_git_path_lock(() => {
    let root = worktree_test_root("openseek-worktree-recovery-")
    defer @fs.remove(root.to_string(), recursive=true)
    let workspaces = @workspaces.Registry(home=root.join("global").to_path())
    let repo = root.join("repo with 空间")
    @fsx.ensure_dir(repo.to_path())
    ignore(@gitx.run(repo, ["init", "-q"]))
    ignore(
      @gitx.run(repo, [
        "-c", "user.email=test@example.com", "-c", "user.name=test", "-c", "commit.gpgsign=false",
        "commit", "--allow-empty", "-q", "-m", "init",
      ]),
    )
    ignore(workspaces.add(repo.to_string(), _ => ()))
    let host : WorktreeHost = {
      workspaces,
      lifecycle_lock: Mutex(),
      session_is_live: _ => false,
      session_is_moving: _ => false,
      drain_sessions: _ => (),
    }
    let result = @processx.collect_output_no_stdin("/bin/sh", [
      "-c", "command -v git",
    ])
    let code = result.exit_code
    assert_eq(code, 0)
    let git = result.stdout_text().trim().to_owned()
    guard @sys.get_env_var("PATH") is Some(original_path) else {
      fail("fixture requires PATH")
    }
    let bin = repo.join("fixture-bin")
    @fsx.ensure_dir(bin.to_path())
    let shim = bin.join("git")
    let escaped_repo = repo.to_string().replace_all(old="'", new="'\\''")
    @fsx.write_text(
      shim.to_path(),
      "#!/bin/sh\nif [ \"$PWD\" = '" +
      escaped_repo +
      "' ] && [ \"$1 $2 $3 $4\" = 'worktree list --porcelain -z' ]; then printf '%s\\n' \"error: unknown switch z\" >&2; exit 129; fi\nexec '" +
      git.replace_all(old="'", new="'\\''") +
      "' \"$@\"\n",
    )
    @fs.chmod(shim.to_string(), 0o700)
    @sys.set_env_var("PATH", bin.to_string() + ":" + original_path)
    defer @sys.set_env_var("PATH", original_path)
    let error = try {
      ignore(create(host, repo, WorktreeOwner::openseek("old-git"), _ => ()))
      None
    } catch {
      @core.WorktreeError(message) => Some(message)
      error => raise error
    }
    guard error is Some(message) else { fail("unsupported listing accepted") }
    assert_true(message.contains("git worktree list --porcelain -z"))
    assert_true(message.contains("unknown switch z"))
    assert_false(@fsx.exists(worktrees_file(repo).to_path()))
    assert_false(@fsx.exists(repo.join(".worktrees").to_path()))
    assert_eq(
      @gitx.run(repo, [
        "for-each-ref",
        "--format=%(refname)",
        WorktreeRecoveryPrefix,
      ]),
      "",
    )
  })
}
