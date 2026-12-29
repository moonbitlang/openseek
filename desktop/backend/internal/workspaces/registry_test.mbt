///|
test "a workspace's session store is the engine's in-project default" {
  let workspace = @pathx.Path("proj").resolve()
  assert_eq(
    @workspaces.store_root(workspace).relative_to(root=workspace),
    Some(Relative(".openseek")),
  )
}

///|
test "workspace paths expand ~ against the home directory" {
  let home_path = @pathx.Path("fake-home").resolve().normalize()
  let registry = @workspaces.Registry(home=home_path.to_path())
  assert_eq(registry.expanded_path("~"), home_path)
  assert_eq(
    registry.expanded_path("~/proj"),
    home_path.join("proj").normalize(),
  )
  // Absolute paths pass through (normalized), and surrounding blanks drop.
  assert_eq(
    registry.expanded_path("  \{home_path}/code//app  "),
    home_path.join("code/app").normalize(),
  )
}

///|
test "blank workspace paths are refused" {
  let registry = @workspaces.Registry()
  let _ = registry.expanded_path("   ") catch {
    WorkspaceError(message) => {
      assert_true(message.contains("must not be empty"))
      return
    }
  }
  fail("a blank workspace path was accepted")
}

///|
/// The whole point of recording `initialized` in the registry: attaching the
/// default workspace is a one-time courtesy, not a policy the app re-applies.
/// A user who detaches it has decided, and the next launch must respect that.
#cfg(not(platform="windows"))
async test "the default workspace is attached once and never re-attached" {
  let dir = @fs.tmpdir(prefix="openseek-default-workspace-")
  defer @fs.remove(dir, recursive=true)
  let root : @pathx.Path = Path(dir)
  let workspaces = @workspaces.Registry(
    home=root.join("home"),
    documents_dir=root.join("home/Documents"),
  )
  // A fresh install: no registry at all. Setup creates the directory and
  // attaches it, so the first client already has somewhere to work.
  guard workspaces.initialize() is Some(attached) else {
    fail("expected the default workspace to be attached")
  }
  assert_true(@fsx.is_dir(root.join("home/OpenSeek")))
  assert_eq(attached.to_path().basename(), "OpenSeek")
  assert_eq(workspaces.registered(), [attached])
  // A second launch with the registry already initialized changes nothing,
  // even though the default workspace is still attached.
  assert_true(workspaces.initialize() is None)
  assert_eq(workspaces.registered(), [attached])
  // The user detaches it. `initialized` is rewritten untouched by the
  // removal, so setup still declines to bring it back.
  ignore(workspaces.remove(attached.0, _ => ()))
  assert_eq(workspaces.registered(), [])
  assert_true(workspaces.initialize() is None)
  assert_eq(workspaces.registered(), [])
}

///|
/// A registry written before this marker existed carries no `initialized`
/// field. Reading it as uninitialized is what lets an existing install
/// receive the default workspace on its next launch, alongside whatever the
/// user had already attached.
#cfg(not(platform="windows"))
async test "a registry without the marker still receives the default workspace" {
  let dir = @fs.tmpdir(prefix="openseek-legacy-registry-")
  defer @fs.remove(dir, recursive=true)
  let root : @pathx.Path = Path(dir)
  let workspaces = @workspaces.Registry(
    home=root.join("home"),
    documents_dir=root.join("home/Documents"),
  )
  let global_root = root.join("home/.openseek")
  let existing = root.join("project")
  @fsx.ensure_dir(existing)
  @fsx.ensure_dir(global_root)
  @fs.write_text(
    global_root.join("workspaces.json").to_string(),
    ({ "workspaces": [existing.to_string()] } : Json).stringify(),
    create_mode=CreateOrTruncate,
  )
  guard workspaces.initialize() is Some(attached) else {
    fail("expected the default workspace to be attached")
  }
  // The already-attached project keeps its registration order; the default
  // workspace joins it rather than replacing it.
  let registered = workspaces.registered()
  assert_eq(registered.length(), 2)
  assert_eq(registered[1], attached)
  assert_true(workspaces.initialize() is None)
}

///|
/// The process-wide mutex orders one host's own requests; another host
/// process reaches the same file. A mutation must wait for that host's
/// change and read the registry only afterwards, or its write-back would
/// erase the entry the other host just committed. The file lock belongs to
/// the open file description, so holding it here stands in for that host.
#cfg(not(platform="windows"))
async test "an attach waits for another host's change and keeps its entry" {
  let dir = @fs.tmpdir(prefix="openseek-registry-two-hosts-")
  defer @fs.remove(dir, recursive=true)
  let root : @pathx.Path = Path(dir)
  let workspaces = @workspaces.Registry(home=root.join("home"))
  let registry = root.join("home/.openseek/workspaces.json")
  let theirs = root.join("theirs")
  let ours = root.join("ours")
  @fsx.ensure_dir(theirs)
  @fsx.ensure_dir(ours)
  guard ours.to_absolute() is Some(ours) else { fail("tmpdir is not absolute") }
  let held = @fsx.FileLock::acquire(registry)
  @async.with_task_group(group => {
    group.spawn_bg(() => workspaces.register_task_directory(ours))
    // Long enough for the attach to reach the lock and block on it.
    @async.sleep(100)
    @openseek/atomic_file.write_text_atomic(
      registry.to_string(),
      ({ "workspaces": [theirs.to_string()], "initialized": true } : Json).stringify(),
    )
    held.release()
  })
  assert_eq(workspaces.registered().map(path => path.to_path().basename()), [
    "theirs", "ours",
  ])
}

///|
/// The message a registry operation refused with.
#cfg(not(platform="windows"))
async fn registry_refusal(action : async () -> Unit) -> String {
  action() catch {
    @workspaces.WorkspaceError(message) => return message
    error => raise error
  }
  fail("the registry operation succeeded")
}

///|
/// A registry that cannot be read is not an empty one. Every mutation is a
/// read-modify-write, so reading the failure as "no workspaces" would save a
/// list holding only the new entry, and reading it as "not initialized"
/// would attach the default workspace again. A symlink that names itself
/// makes the read fail with ELOOP without touching permission bits.
#cfg(not(platform="windows"))
async test "an unreadable registry refuses instead of reading as empty" {
  let dir = @fs.tmpdir(prefix="openseek-unreadable-registry-")
  defer @fs.remove(dir, recursive=true)
  let root : @pathx.Path = Path(dir)
  let workspaces = @workspaces.Registry(
    home=root.join("home"),
    documents_dir=root.join("home/Documents"),
  )
  let registry = root.join("home/.openseek/workspaces.json")
  let project = root.join("project")
  @fsx.ensure_dir(project)
  @fsx.ensure_dir(registry.dirname())
  @fs.symlink(registry.to_string(), target=registry.to_string())
  let prefix = "could not read the workspace list at "
  assert_true(
    registry_refusal(() => ignore(workspaces.registered())).has_prefix(prefix),
  )
  assert_true(
    registry_refusal(() => ignore(workspaces.initialize())).has_prefix(prefix),
  )
  assert_true(
    registry_refusal(() => ignore(workspaces.add(project.to_string(), _ => ()))).has_prefix(
      prefix,
    ),
  )
  assert_true(
    registry_refusal(() => {
      ignore(workspaces.remove(project.to_string(), _ => ()))
    }).has_prefix(prefix),
  )
  // Nothing replaced the file: a save would have renamed a readable list
  // over the link.
  assert_true(
    registry_refusal(() => ignore(workspaces.registered())).has_prefix(prefix),
  )
}

///|
/// A registry that reads but is not what this host writes is refused the
/// same way, and left exactly as it was found: the user's list may still be
/// recoverable from it by hand, which an overwrite would end.
#cfg(not(platform="windows"))
async test "a malformed registry refuses and is left untouched" {
  let dir = @fs.tmpdir(prefix="openseek-malformed-registry-")
  defer @fs.remove(dir, recursive=true)
  let root : @pathx.Path = Path(dir)
  let workspaces = @workspaces.Registry(
    home=root.join("home"),
    documents_dir=root.join("home/Documents"),
  )
  let registry = root.join("home/.openseek/workspaces.json")
  let project = root.join("project")
  @fsx.ensure_dir(project)
  @fsx.ensure_dir(registry.dirname())
  let prefix = "the workspace list at "
  for
    content in [
      "{ \"workspaces\": [", "[]", "{ \"workspaces\": \"none\" }", "{ \"workspaces\": [], \"github\": [] }",
    ] {
    @fsx.write_text(registry, content)
    let listed = registry_refusal(() => ignore(workspaces.registered()))
    assert_true(listed.has_prefix(prefix) && listed.contains(" is malformed: "))
    assert_true(
      registry_refusal(() => ignore(workspaces.initialize())).has_prefix(prefix),
    )
    assert_true(
      registry_refusal(() => {
        ignore(workspaces.add(project.to_string(), _ => ()))
      }).has_prefix(prefix),
    )
    assert_eq(@fsx.read_text(registry), content)
  }
}

///|
/// Attaching asks whether the path is a directory. A path that cannot be
/// inspected — here, one whose last component is longer than a filesystem
/// allows — has no answer, so the refusal says the probe failed rather than
/// claiming the path "is not a directory".
#cfg(not(platform="windows"))
async test "attaching a path that cannot be inspected says so" {
  let dir = @fs.tmpdir(prefix="openseek-uninspectable-workspace-")
  defer @fs.remove(dir, recursive=true)
  let root : @pathx.Path = Path(dir)
  let workspaces = @workspaces.Registry(home=root.join("home"))
  let overlong = root.join("n".repeat(300))
  assert_true(
    registry_refusal(() => ignore(workspaces.add(overlong.to_string(), _ => ()))).has_prefix(
      "could not inspect ",
    ),
  )
  let missing = root.join("missing")
  assert_true(
    registry_refusal(() => ignore(workspaces.add(missing.to_string(), _ => ()))).has_suffix(
      " is not a directory",
    ),
  )
  assert_eq(workspaces.registered(), [])
}

///|
/// Reordering persists across reads, preserves `initialized`, resolves symlinks,
/// ignores detached/unknown entries, deduplicates duplicates, and keeps
/// concurrently attached workspaces at the end in their existing relative order.
#cfg(not(platform="windows"))
async test "reordering workspaces persists order without adding or dropping entries" {
  let dir = @fs.tmpdir(prefix="openseek-workspace-reorder-")
  defer @fs.remove(dir, recursive=true)
  let root : @pathx.Path = Path(dir)
  let workspaces = @workspaces.Registry(
    home=root.join("home"),
    documents_dir=root.join("home/Documents"),
  )
  let a = root.join("alpha")
  let b = root.join("beta")
  let c = root.join("gamma")
  let unknown = root.join("unknown")
  let link_b = root.join("beta-link")
  @fsx.ensure_dir(a)
  @fsx.ensure_dir(b)
  @fsx.ensure_dir(c)
  @fsx.ensure_dir(unknown)
  @fs.symlink(link_b.to_string(), target=b.to_string())
  ignore(workspaces.initialize())
  let attached_a = workspaces.add(a.to_string(), _ => ())
  let attached_b = workspaces.add(b.to_string(), _ => ())
  let attached_c = workspaces.add(c.to_string(), _ => ())
  let default_ws = attached_a[0]
  let ws_a = attached_a[1]
  let ws_b = attached_b[2]
  let ws_c = attached_c[3]
  // Stale client omits `ws_c`, mentions `unknown`, duplicates `ws_b` via a symlink,
  // and puts `ws_b` before `ws_a`.
  let committed : Array[Array[@pathx.Absolute]] = []
  let reordered = workspaces.reorder(
    [link_b.to_string(), unknown.to_string(), ws_a.0, ws_b.0],
    paths => committed.push(paths),
  )
  let expected = [ws_b, ws_a, default_ws, ws_c]
  assert_eq(reordered, expected)
  assert_eq(committed, [expected])
  assert_eq(workspaces.registered(), expected)
  // `initialized` stays true so another launch does not re-attach the default.
  assert_true(workspaces.initialize() is None)
  // Control characters in requested paths are rejected without mutating disk.
  assert_true(
    registry_refusal(() => {
      ignore(workspaces.reorder(["\{ws_a.0}\u{0000}"], _ => ()))
    }).contains("control characters"),
  )
  assert_eq(workspaces.registered(), expected)
}
