///|
/// Stage placement rows the way the worktree registry writes them: one
/// `(name, branch, owning session)` per row. The file is
/// a desktop-owned on-disk contract
/// (`<workspace>/.openseek/worktrees.json`), so writing it directly keeps
/// these engine-side tests free of a real git checkout — what they exercise
/// is how the engine READS a placement.
#cfg(not(platform="windows"))
async fn stage_worktree_placements(
  workspace : @pathx.Absolute,
  rows : Array[(String, String, String?)],
  base~ : String = "abc",
) -> Unit {
  let store = @workspaces.store_root(workspace)
  @fsx.ensure_dir(store.to_path())
  let entries : Array[Json] = []
  for (name, branch, session) in rows {
    let entry : Map[String, Json] = {
      "name": Json(name),
      "branch": Json(branch),
      "base": Json(base),
    }
    if session is Some(session) {
      entry["sessions"] = Json([session])
    }
    entries.push(Json(entry))
  }
  @fsx.write_text(
    store.join("worktrees.json").to_path(),
    ({ "worktrees": Json(entries) } : Json).stringify(indent=2),
  )
}

///|
#cfg(not(platform="windows"))
async test "session workspace dir follows the worktree mapping while it exists" {
  let root = worktree_test_root("openseek-worktree-seam-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  let ws = root.join("ws")
  @fsx.ensure_dir(ws.join(".openseek/sessions/s-wt").to_path())
  @fsx.ensure_dir(ws.join(".openseek/sessions/s-plain").to_path())
  ignore(workspaces.add(ws.to_string(), _ => ()))
  guard ws.to_uri_path() is Some(ws_resource) else {
    fail("workspace fixture could not be represented as a frontend resource")
  }
  stage_worktree_placements(ws, [("wt", "openseek/wt", Some("s-wt"))])
  @fsx.ensure_dir(ws.join(".worktrees/wt").to_path())
  assert_eq(
    @work_dir.of_session("s-wt", workspaces~).map(dir => dir.to_string()),
    Some(ws.join(".worktrees/wt").to_string()),
  )
  assert_eq(
    @work_dir.of_session("s-plain", workspaces~).map(dir => dir.to_string()),
    Some(ws.to_string()),
  )
  // The workspace hint refines to the worktree too — the FS bridge sends the
  // hint on every op.
  assert_eq(
    @work_dir.resolve_in_workspace(
      "s-wt",
      "src",
      workspace=ws_resource,
      workspaces~,
    ).map(dir => dir.to_string()),
    Some(ws.join(".worktrees/wt/src").to_string()),
  )
  // Before its first prompt, a workspace-root conversation has no durable
  // session record. Its registered resource root is enough to establish the
  // directory ownership used by Files, Terminal, and language operations.
  assert_eq(
    @work_dir.resolve_in_workspace(
      "desktop-fresh",
      "",
      workspace=ws_resource,
      workspaces~,
    ).map(dir => dir.to_string()),
    Some(ws.to_string()),
  )
  // Deleting the checkout retains the binding but removes the usable root:
  // every session-scoped operation refuses until Repair recreates it.
  @fs.remove(ws.join(".worktrees/wt").to_string(), recursive=true)
  assert_true(@work_dir.of_session("s-wt", workspaces~) is None)
  assert_true(
    @work_dir.resolve_in_workspace(
      "s-wt",
      "",
      workspace=ws_resource,
      workspaces~,
    )
    is None,
  )
}

///|
#cfg(not(platform="windows"))
async test "attached workspace dir resolves registered worktree paths" {
  let root = worktree_test_root("openseek-worktree-attached-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  let ws = root.join("ws")
  @fsx.ensure_dir(ws.to_path())
  ignore(workspaces.add(ws.to_string(), _ => ()))
  stage_worktree_placements(ws, [("wt", "openseek/wt", None)])
  @fsx.ensure_dir(ws.join(".worktrees/wt/src").to_path())
  @fsx.ensure_dir(ws.join(".worktrees/stray").to_path())
  @fsx.ensure_dir(ws.join("src").to_path())
  @fs.write_text(
    ws.join("src/main.mbt").to_string(),
    "main",
    create_mode=CreateOrTruncate,
  )
  let worktree_file = ws.join(".worktrees/wt/src/main.mbt")
  let stray_file = ws.join(".worktrees/stray/x.mbt")
  let workspace_file = ws.join("src/lib.mbt")
  guard @pathx.Path("\{ws}/.worktrees/wt/../../src/main.mbt").to_absolute()
    is Some(dot_segment_file) else {
    fail("expected absolute worktree fixtures")
  }
  // A registered worktree path answers from the worktree root.
  assert_eq(
    @work_dir.attached_workspace_dir(worktree_file, workspaces~).map(dir => {
      dir.to_string()
    }),
    Some(ws.join(".worktrees/wt").to_string()),
  )
  // An unregistered `.worktrees` path (a subtask slice) and a main-tree path
  // keep resolving to the workspace root.
  assert_eq(
    @work_dir.attached_workspace_dir(stray_file, workspaces~).map(dir => {
      dir.to_string()
    }),
    Some(ws.to_string()),
  )
  assert_eq(
    @work_dir.attached_workspace_dir(workspace_file, workspaces~).map(dir => {
      dir.to_string()
    }),
    Some(ws.to_string()),
  )
  // Dot segments are cleaned before choosing the deepest owning tree. Although
  // its spelling enters a registered worktree, this file physically belongs to
  // the main workspace after `../..` is resolved.
  assert_eq(
    @work_dir.attached_workspace_dir(dot_segment_file, workspaces~).map(dir => {
      dir.to_string()
    }),
    Some(ws.to_string()),
  )
}

///|
#cfg(not(platform="windows"))
async test "archive keeps worktree placement for explicit repair after unarchive" {
  let root = worktree_test_root("openseek-worktree-archive-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  @fsx.ensure_dir(root.join("global").to_path())
  let repo = attach_test_workspace(workspaces, root.join("repo"), git=true)
  with_running_engine(workspaces, manager => {
    ignore(
      @worktree.create(
        manager.worktree_host(),
        repo,
        @worktree.WorktreeOwner::openseek("s-arc"),
        _ => (),
      ),
    )
    // The first turn has landed: the durable record now exists in the
    // workspace store (create's has-history refusal applies only before the
    // binding, so this is the normal begun-conversation shape).
    @fsx.ensure_dir(
      @workspaces.store_root(repo).join("sessions").join("s-arc").to_path(),
    )
    @fs.write_text(
      repo.join(".worktrees/wt-1/junk.txt").to_string(),
      "x",
      create_mode=CreateOrTruncate,
    )
    // A dirty checkout returns a structured confirmation state before anything
    // irreversible: the record stays live and the checkout stays on disk.
    guard @engine.archive_session(manager, "s-arc", (_, _) => ())
      is NeedsForce(refusal) else {
      fail("dirty archive returned no force confirmation")
    }
    assert_eq(refusal.worktree, "wt-1")
    assert_eq(refusal.dirty_paths, ["junk.txt"])
    assert_eq(refusal.dirty_path_count, 1)
    assert_true(
      @fsx.is_dir(
        @workspaces.store_root(repo).join("sessions").join("s-arc").to_path(),
      ),
    )
    assert_true(@fsx.is_dir(repo.join(".worktrees/wt-1").to_path()))
    // The confirmed dialog retries with force: the checkout goes away, while
    // the recovery ref, archived history, and placement row all survive. The retained
    // row broadcasts as missing before the conversation is archived.
    let changes : Array[(String, Array[@protocol.WorktreeInfo])] = []
    guard @engine.archive_session(manager, "s-arc", (_, _) => (), force=true, on_worktree_changed=(
        workspace,
        rows,
      ) => changes.push((workspace, rows)))
      is Archived(_) else {
      fail("forced archive did not commit")
    }
    assert_eq(changes.length(), 1)
    let (workspace, rows) = changes[0]
    assert_eq(workspace, repo.to_string())
    guard rows is [archived_worktree] else {
      fail("archive must retain one missing worktree placement")
    }
    assert_eq(archived_worktree.sessions, ["s-arc"])
    assert_false(archived_worktree.present)
    assert_false(@fsx.exists(repo.join(".worktrees/wt-1").to_path()))
    assert_eq(archived_worktree.branch, None)
    assert_false(
      @gitx.run(repo, [
        "for-each-ref", "--format=%(refname)", "refs/openseek/worktrees/",
      ]).is_empty(),
    )
    assert_true(
      @fsx.is_dir(
        @session_store.archived_root(@workspaces.store_root(repo))
        .join("sessions")
        .join("s-arc")
        .to_path(),
      ),
    )
    guard @worktree.list(repo, workspaces~).worktrees is [retained] else {
      fail("archived worktree placement was not retained")
    }
    assert_eq(retained.sessions, ["s-arc"])
    assert_false(retained.present)
    // Unarchive restores only the durable conversation. The retained placement
    // keeps every workspace surface blocked until the user explicitly repairs.
    ignore(@engine.unarchive_session(manager, "s-arc", (_, _) => ()))
    assert_true(
      @fsx.is_dir(
        @workspaces.store_root(repo).join("sessions").join("s-arc").to_path(),
      ),
    )
    assert_true(@worktree.tree_dir(repo, "s-arc") is None)
    assert_true(
      @work_dir.resolve_in_workspace(
        "s-arc",
        "",
        workspace=repo.to_string(),
        workspaces~,
      )
      is None,
    )
    let repaired = @worktree.create(
      manager.worktree_host(),
      repo,
      @worktree.WorktreeOwner::openseek("s-arc"),
      _ => (),
    )
    assert_eq(repaired.name, "wt-1")
    assert_true(@fsx.is_dir(repo.join(".worktrees/wt-1").to_path()))
    // A clean bound worktree archives in one go, no force needed.
    ignore(
      @worktree.create(
        manager.worktree_host(),
        repo,
        @worktree.WorktreeOwner::openseek("s-arc2"),
        _ => (),
      ),
    )
    @fsx.ensure_dir(
      @workspaces.store_root(repo).join("sessions").join("s-arc2").to_path(),
    )
    assert_true(
      @engine.archive_session(manager, "s-arc2", (_, _) => ()) is Archived(_),
    )
    assert_false(@fsx.exists(repo.join(".worktrees/wt-2").to_path()))
    guard @worktree.list(repo, workspaces~).worktrees is [first, second] else {
      fail("both worktree placements must survive archive")
    }
    assert_true(first.present)
    assert_false(second.present)
    assert_eq(second.sessions, ["s-arc2"])
  })
}

///|
#cfg(not(platform="windows"))
async fn shared_checkout(
  manager : @engine.EngineManager,
  repo : @pathx.Absolute,
) -> @pathx.Absolute {
  let created = @worktree.create(
    manager.worktree_host(),
    repo,
    @worktree.WorktreeOwner::openseek("s-one"),
    _ => (),
  )
  let sessions = @workspaces.store_root(repo).join("sessions")
  @fsx.ensure_dir(sessions.join("s-one").to_path())
  let second = sessions.join("s-two").to_path()
  @worktree.add_session_to_worktree(
    repo,
    session="s-two",
    worktree_of="s-one",
    _ => @fsx.ensure_dir(second),
    record_exists=() => @fsx.is_dir(second),
    _ => (),
  )
  repo.join(".worktrees").join(created.name)
}

///|
#cfg(not(platform="windows"))
async test "conversations archived together take their shared checkout with them" {
  let root = worktree_test_root("openseek-worktree-shared-archive-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  @fsx.ensure_dir(root.join("global").to_path())
  let repo = attach_test_workspace(workspaces, root.join("repo"), git=true)
  with_running_engine(workspaces, manager => {
    let checkout = shared_checkout(manager, repo)
    let store = @workspaces.store_root(repo)
    let sessions = store.join("sessions")
    assert_eq(
      @worktree.run_dir(repo, "s-two").to_string(),
      checkout.to_string(),
    )
    // Each archive asks whether the other conversation still holds the
    // checkout. Whichever goes second must find the first one gone.
    @async.with_task_group(group => {
      for session in ["s-one", "s-two"] {
        group.spawn_bg(() => {
          guard @engine.archive_session(manager, session, (_, _) => ())
            is Archived(_) else {
            fail("archiving \{session} did not commit")
          }
        })
      }
    })
    assert_false(@fsx.exists(checkout.to_path()))
    for session in ["s-one", "s-two"] {
      assert_false(@fsx.exists(sessions.join(session).to_path()))
    }
    // Both keep their placement, so either returns to the same worktree.
    guard @worktree.list(repo, workspaces~).worktrees is [row] else {
      fail("the shared row must survive its members' archive")
    }
    assert_eq(row.sessions, ["s-one", "s-two"])
    assert_false(row.present)
  })
}

///|
/// Another host attached to the same project archives through the same
/// store. The file lock belongs to the open file description, so holding it
/// here stands in for that host partway through archiving `s-two`.
#cfg(not(platform="windows"))
async test "an archive waits for another host's archive of a conversation sharing its checkout" {
  let root = worktree_test_root("openseek-worktree-two-hosts-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  @fsx.ensure_dir(root.join("global").to_path())
  let repo = attach_test_workspace(workspaces, root.join("repo"), git=true)
  with_running_engine(workspaces, manager => {
    let checkout = shared_checkout(manager, repo)
    let store = @workspaces.store_root(repo)
    let sessions = store.join("sessions")
    let theirs = @fsx.FileLock::acquire(
      @session_store.archived_root(store).to_path(),
    )
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        guard @engine.archive_session(manager, "s-one", (_, _) => ())
          is Archived(_) else {
          fail("archiving s-one did not commit")
        }
      })
      // Long enough for the archive to reach the lock and block on it.
      @async.sleep(100)
      assert_true(@fsx.is_dir(sessions.join("s-one").to_path()))
      // The other host's archive commits: `s-two` leaves the live store.
      @fs.remove(sessions.join("s-two").to_string(), recursive=true)
      theirs.release()
    })
    // `s-one` decided after that commit, so it was the last holder.
    assert_false(@fsx.exists(sessions.join("s-one").to_path()))
    assert_false(@fsx.exists(checkout.to_path()))
  })
}

///|
#cfg(not(platform="windows"))
async test "permanent archived deletion drops placement but keeps files and branch" {
  let root = worktree_test_root("openseek-archive-delete-worktree-")
  defer @fs.remove(root.to_string(), recursive=true)
  let global = root.join("global")
  let workspaces = @workspaces.Registry(home=global.to_path())
  let workspace = attach_test_workspace(
    workspaces,
    root.join("workspace"),
    git=true,
  )
  ignore(@gitx.run(workspace, ["branch", "openseek/chat"]))
  @fs.write_text(
    workspace.join("project-note.txt").to_string(),
    "keep me",
    create_mode=CreateOrTruncate,
  )
  @fsx.ensure_dir(workspace.join(".openseek/archived/sessions/chat").to_path())
  stage_worktree_placements(
    workspace,
    [
      ("chat-tree", "openseek/chat", Some("chat")),
      ("other-tree", "openseek/other", Some("other")),
    ],
    base=@gitx.run(workspace, ["rev-parse", "HEAD"]),
  )
  with_running_engine(workspaces, manager => {
    let mut worktree_changed = false
    let committed_infos : Array[@protocol.WorktreeInfo] = []
    ignore(
      @engine.delete_archived_session(
        manager,
        "chat",
        workspace.resource_path(),
        (_, _) => (),
        on_worktree_changed=(_, infos) => {
          worktree_changed = true
          committed_infos.clear()
          for info in infos {
            committed_infos.push(info)
          }
        },
      ),
    )
    let entries = @worktree.list(workspace, workspaces~).worktrees
    assert_eq(entries.length(), 1)
    assert_eq(entries[0].sessions, ["other"])
    assert_true(worktree_changed)
    assert_eq(committed_infos.length(), 1)
    assert_eq(committed_infos[0].sessions, ["other"])
    assert_true(@fsx.exists(workspace.join("project-note.txt").to_path()))
    assert_true(
      @gitx.run(workspace, ["branch", "--list", "openseek/chat"]).contains(
        "openseek/chat",
      ),
    )
  })
}

///|
#cfg(not(platform="windows"))
async test "deleting a live conversation leaves a same-id checkout in another project" {
  let root = worktree_test_root("openseek-live-delete-same-id-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  @fsx.ensure_dir(root.join("global").to_path())
  with_running_engine(workspaces, manager => {
    // Two projects each hold a conversation with the same id. Only the first
    // one's runs in a worktree, and the first registered project is the one an
    // id-only lookup finds.
    let first = root.join("first")
    let second = root.join("second")
    for repo in [first, second] {
      ignore(attach_test_workspace(workspaces, repo, git=true))
    }
    ignore(
      @worktree.create(
        manager.worktree_host(),
        first,
        @worktree.WorktreeOwner::openseek("chat"),
        _ => (),
      ),
    )
    for repo in [first, second] {
      @fsx.ensure_dir(
        @workspaces.store_root(repo).join("sessions").join("chat").to_path(),
      )
    }
    @fs.write_text(
      first.join(".worktrees/wt-1/local.txt").to_string(),
      "x",
      create_mode=CreateOrTruncate,
    )
    // The check answers for the selected project only.
    @debug.assert_eq(
      @engine.delete_session_check(manager, "chat", second.resource_path()),
      { checkout: None, },
    )
    assert_true(
      @engine.delete_session_check(manager, "chat", first.resource_path()).checkout
      is Some(_),
    )
    // Even forced, deleting the second project's conversation must not reach
    // the first project's checkout or its uncommitted file.
    let reply = @engine.delete_session(
      manager,
      "chat",
      second.resource_path(),
      (_, _) => (),
      force=true,
    )
    assert_true(reply is Deleted)
    assert_false(
      @fsx.exists(
        @workspaces.store_root(second).join("sessions").join("chat").to_path(),
      ),
    )
    assert_true(@fsx.exists(first.join(".worktrees/wt-1/local.txt").to_path()))
    assert_true(
      @fsx.is_dir(
        @workspaces.store_root(first).join("sessions").join("chat").to_path(),
      ),
    )
    guard @worktree.list(first, workspaces~).worktrees is [kept] else {
      fail("the other project's placement must survive")
    }
    assert_true(kept.present)
  })
}
