///|
test "session ids are accepted as store record names" {
  assert_true(@session_store.safe_session_id("desktop-20260611-093045-123"))
  assert_true(@session_store.safe_session_id("my-cli-session"))
  assert_true(@session_store.safe_session_id("a.b"))
}

///|
test "session ids that could escape their root are refused" {
  assert_false(@session_store.safe_session_id(""))
  assert_false(@session_store.safe_session_id("."))
  assert_false(@session_store.safe_session_id(".."))
  assert_false(@session_store.safe_session_id("a/b"))
  assert_false(@session_store.safe_session_id("a\\b"))
  assert_false(@session_store.safe_session_id("../escape"))
}

///|
/// Whether a lookup refused with the store's own error instead of answering.
async fn lookup_refused(lookup : async () -> Unit) -> Bool {
  lookup() catch {
    @session_store.StoreError(message) =>
      return message.has_prefix("could not inspect the session record at ")
    error => raise error
  }
  false
}

///|
/// Which workspace owns a session is read off the disk, and "none of them"
/// is an answer callers act on — a run is refused, a worktree is skipped, an
/// id is treated as free. Only a record that is not there may give it. A
/// store that is a regular file is as absent as a missing one (ENOTDIR); a
/// record name longer than a filesystem allows (ENAMETOOLONG) and, on
/// POSIX, a record that is a symlink to itself (ELOOP) cannot be inspected.
async test "a session lookup raises when a store cannot be inspected" {
  let dir = @fs.realpath(@fs.tmpdir(prefix="openseek-session-lookup-"))
  defer @fs.remove(dir, recursive=true)
  let root : @pathx.Path = Path(dir)
  let windows = @async.platform is Windows
  let workspaces = @workspaces.Registry(home=root.join("home"))
  // The first store is a file where a directory belongs; the second holds
  // the record. The lookup has to pass the first to find it.
  let hollow = root.join("hollow")
  @fsx.ensure_dir(hollow)
  @fsx.write_text(hollow.join(".openseek"), "")
  let project = root.join("project")
  let sessions = project.join(".openseek/sessions")
  @fsx.ensure_dir(sessions.join("chat"))
  @fsx.ensure_dir(project.join(".openseek/archived/sessions/shelved"))
  ignore(workspaces.add(hollow.to_string(), _ => ()))
  ignore(workspaces.add(project.to_string(), _ => ()))
  guard workspaces.registered() is [_, owner] else {
    fail("expected both workspaces to be registered")
  }
  let store = @workspaces.store_root(owner)
  assert_eq(@session_store.workspace_of("chat", workspaces~), Some(owner))
  assert_eq(@session_store.live_root_of("chat", workspaces~), Some(store))
  assert_eq(
    @session_store.archived_root_of("shelved", workspaces~),
    Some(store),
  )
  assert_eq(@session_store.workspace_of("absent", workspaces~), None)
  assert_eq(@session_store.live_root_of("absent", workspaces~), None)
  assert_eq(@session_store.archived_root_of("absent", workspaces~), None)
  assert_eq(@session_store.unique_live_scope("chat", workspaces~).root, store)
  @fsx.ensure_dir(root.join("home/.openseek/conversation/sessions/chat"))
  for
    (session, expected) in [
      ("chat", "multiple workspaces hold this conversation"),
      ("absent", "no saved conversation for this session"),
    ] {
    try @session_store.unique_live_scope(session, workspaces~) catch {
      @session_store.StoreError(message) => assert_eq(message, expected)
      error => raise error
    } noraise {
      _ => fail("resolved a missing or ambiguous session")
    }
  }
  let overlong = "n".repeat(300)
  assert_true(
    lookup_refused(() => {
      ignore(@session_store.workspace_of(overlong, workspaces~))
    }),
  )
  assert_true(
    lookup_refused(() => ignore(@session_store.root_of(overlong, workspaces~))),
  )
  assert_true(
    lookup_refused(() => {
      ignore(@session_store.live_root_of(overlong, workspaces~))
    }),
  )
  assert_true(
    lookup_refused(() => {
      ignore(@session_store.archived_root_of(overlong, workspaces~))
    }),
  )
  if !windows {
    let cycle = sessions.join("cycle")
    @fs.symlink(cycle.to_string(), target=cycle.to_string())
    assert_true(
      lookup_refused(() => {
        ignore(@session_store.workspace_of("cycle", workspaces~))
      }),
    )
    assert_true(
      lookup_refused(() => {
        ignore(@session_store.live_root_of("cycle", workspaces~))
      }),
    )
  }
}
