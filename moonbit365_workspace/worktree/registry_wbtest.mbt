///|
fn test_registry(dir : @pathx.Absolute) -> Registry {
  {
    metadata_dir: _ => dir,
    write_text_atomic: (path, text) => {
      @fs.write_text(path, text, create_mode=CreateOrTruncate)
    },
  }
}

///|
test "worktree names are one branch-safe path component" {
  assert_true(valid_worktree_name("fix-auth"))
  assert_true(valid_worktree_name("a.b_c-d"))
  assert_true(valid_worktree_name("A0"))
  assert_true(valid_worktree_name("x".repeat(64)))
  assert_false(valid_worktree_name(""))
  assert_false(valid_worktree_name("."))
  assert_false(valid_worktree_name(".."))
  assert_false(valid_worktree_name("-x"))
  assert_false(valid_worktree_name(".hidden"))
  assert_false(valid_worktree_name("a/b"))
  assert_false(valid_worktree_name("a\\b"))
  assert_false(valid_worktree_name("a b"))
  assert_false(valid_worktree_name("名字"))
  assert_false(valid_worktree_name("x".repeat(65)))
}

///|
async test "worktree registry decode drops malformed entries" {
  let root = worktree_test_root("openseek-worktree-decode-")
  defer @fs.remove(root.to_string(), recursive=true)
  let registry = test_registry(root)
  @fsx.write_text(registry.worktrees_file(root).to_path(), "{ not json")
  assert_eq(registry.read_worktrees_unlocked(root).length(), 0)
  let payload : Json = {
    "worktrees": [
      { "name": "ok", "branch": "openseek/ok", "base": "abc", "session": "s1" },
      {
        "name": "legacy-unowned",
        "branch": "openseek/legacy-unowned",
        "base": "def",
      },
      {
        "name": "blank",
        "branch": "openseek/blank",
        "base": "y",
        "session": "",
      },
      { "name": "bad/slash", "branch": "x", "base": "y" },
      { "name": "nobranch", "base": "y" },
      { "name": "ok", "branch": "dup", "base": "y" },
      "not-an-object",
      {
        "name": "detached",
        "base": "def",
        "recovery_ref": "\{WorktreeRecoveryPrefix}detached-\{"a".repeat(32)}",
      },
      {
        "name": "both",
        "base": "def",
        "branch": "openseek/both",
        "recovery_ref": "\{WorktreeRecoveryPrefix}both-\{"b".repeat(32)}",
      },
      { "name": "wrong", "base": "def", "recovery_ref": "refs/heads/main" },
      { "name": "null", "base": "def", "recovery_ref": null },
      { "name": "empty", "base": "def", "recovery_ref": "" },
    ],
  }
  @fsx.write_text(registry.worktrees_file(root).to_path(), payload.stringify())
  let entries = registry.read_worktrees_unlocked(root)
  try {
    ignore(registry.list(root, strict=true))
    fail("incomplete registry accepted as a complete snapshot")
  } catch {
    WorktreeError(_) => ()
    error => raise error
  }
  assert_eq(entries.length(), 4)
  assert_eq(entries[0].name, "ok")
  assert_true(entries[0].checkout is Branch("openseek/ok"))
  assert_eq(entries[0].base, "abc")
  assert_eq(entries[0].sessions, ["s1"])
  assert_eq(entries[1].name, "legacy-unowned")
  assert_eq(entries[1].sessions, [])
  // A blank session self-heals to unbound rather than a phantom id.
  assert_eq(entries[2].name, "blank")
  assert_eq(entries[2].sessions, [])
  assert_eq(
    entries[3].checkout.revision(),
    "\{WorktreeRecoveryPrefix}detached-\{"a".repeat(32)}",
  )
  assert_eq(entries[3].checkout.branch(), None)
}

///|
async test "single-member registry rows read as member lists and are rewritten as one" {
  let root = worktree_test_root("openseek-worktree-members-")
  defer @fs.remove(root.to_string(), recursive=true)
  let registry = test_registry(root)
  let payload : Json = {
    "worktrees": [
      {
        "name": "single",
        "branch": "openseek/single",
        "base": "abc",
        "session": "s1",
      },
      {
        "name": "shared",
        "branch": "openseek/shared",
        "base": "def",
        "sessions": ["s2", "", "s3", "s2", 7],
      },
    ],
  }
  @fsx.write_text(registry.worktrees_file(root).to_path(), payload.stringify())
  guard registry.read_worktrees_unlocked(root) is [single, shared] else {
    fail("expected the two unambiguous rows")
  }
  assert_eq(single.sessions, ["s1"])
  // Blank, repeated, and non-string members name no further conversation.
  assert_eq(shared.sessions, ["s2", "s3"])
  registry.write_worktrees(root, [single, shared])
  guard @fsx.read_text_if_exists(registry.worktrees_file(root).to_path())
    is Some(text) else {
    fail("the registry must be readable after a commit")
  }
  let expected : Json = {
    "worktrees": [
      {
        "name": "single",
        "base": "abc",
        "branch": "openseek/single",
        "sessions": ["s1"],
      },
      {
        "name": "shared",
        "base": "def",
        "branch": "openseek/shared",
        "sessions": ["s2", "s3"],
      },
    ],
  }
  assert_eq(@json.parse(text), expected)
}

///|
#cfg(not(platform="windows"))
fn test_worktree_host(
  repo : @pathx.Absolute,
  registry : Registry,
  records : Map[String, @pathx.Absolute],
) -> Host {
  {
    registry,
    lifecycle_lock: Mutex(),
    registered_dir: dir => if dir == repo { Some(dir) } else { None },
    registered: () => [repo],
    settings: _ => {
      checkout_submodules: false,
      submodule_checkout_timeout_seconds: 30,
    },
    workspace_of: session => records.get(session),
    ensure_not_archived: _ => (),
    has_history: session => records.contains(session),
    session_is_live: _ => false,
    session_is_moving: _ => false,
    record_exists: (dir, session) => records.get(session) == Some(dir),
    drain_sessions: _ => (),
  }
}

///|
#cfg(not(platform="windows"))
async test "external metadata and host records govern a shared checkout" {
  let root = worktree_test_root("worktree-host-")
  defer @fs.remove(root.to_string(), recursive=true)
  let repo = root.join("repo")
  prepare_git_repo(repo)
  let metadata = root.join("metadata")
  let registry = test_registry(metadata)
  let records = Map::from_array([("second", repo)])
  let host = test_worktree_host(repo, registry, records)
  let created = host.create(repo, "first", _ => ())
  let checkout = repo.join(".worktrees").join(created.name)
  registry.add_session_to_worktree(
    repo,
    session="second",
    worktree_of="first",
    dir => assert_eq(dir, checkout),
    record_exists=() => true,
    _ => (),
  )
  assert_true(@fs.exists(metadata.join("worktrees.json").to_string()))
  assert_true(@fs.exists(metadata.join("worktrees.json.lock").to_string()))
  assert_false(@fs.exists(repo.join(".openseek").to_string()))
  // A live record outside the checkout protects the directory even on force.
  assert_true(host.checkout_removal("first", workspace=repo) is None)
  assert_true(host.archive_checkout("first", true, workspace=repo) is None)
  assert_true(@fsx.is_dir(checkout.to_path()))
  records.remove("second")
  let starting : Host = {
    ..host,
    session_is_live: session => session == "second",
    record_exists: (_, _) => {
      fail("a running session already holds the checkout")
    },
  }
  assert_true(starting.checkout_removal("first", workspace=repo) is None)
  assert_true(host.checkout_removal("first", workspace=repo) is Some(_))
  assert_true(host.archive_checkout("first", false, workspace=repo) is None)
  assert_false(@fsx.is_dir(checkout.to_path()))
  assert_true(registry.tree_dir(repo, "second") is None)
  let repaired = host.create(repo, "second", _ => ())
  assert_eq(repaired.name, created.name)
  assert_eq(registry.run_dir(repo, "first"), checkout)
}
