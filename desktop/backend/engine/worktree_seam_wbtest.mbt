// Where the engine meets a worktree placement: the run configuration, the
// path resolution the FS bridge asks for, and archiving a bound conversation.
// The checkout mechanics themselves live in `internal/worktree`; what is
// covered here is the engine's reading of a placement it did not create.

///|
/// A fixture root in the tmpdir's physical spelling. The workspace registry
/// canonicalizes what it stores, so a fixture built from the symlinked
/// spelling (`/tmp` on macOS) would compare unequal to every path the
/// registry hands back.
#cfg(not(platform="windows"))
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
    @work_dir.session_cwd("s-wt", workspaces~).map(dir => dir.to_string()),
    Some(ws.join(".worktrees/wt").to_string()),
  )
  assert_eq(
    @work_dir.session_cwd("s-plain", workspaces~).map(dir => dir.to_string()),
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
  guard @work_dir.Workspace::resolve("s-wt", workspace=ws_resource, workspaces~)
    is Some(target) else {
    fail("expected a registered workspace")
  }
  assert_eq(target.prepare(), ws.join(".worktrees/wt"))
  @fs.remove(ws.join(".worktrees/wt").to_string(), recursive=true)
  assert_true(target.lookup() is Missing)
  try target.prepare() catch {
    @worktree.WorktreeError::WorktreeError(_) => ()
    error => raise error
  } noraise {
    _ => fail("a missing worktree must not fall back to the project")
  }
  assert_true(@work_dir.session_cwd("s-wt", workspaces~) is None)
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
async test "a bound session routes every start through its checkout" {
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let root = worktree_test_root("openseek-worktree-route-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  // BYOK: the default provider needs a key. Set one here so worktree
  // routing — not endpoint resolution — is what this test can fail for.
  let previous_key = @sys.get_env_var("DEEPSEEK")
  @sys.set_env_var("DEEPSEEK", "sk-route-test")
  defer (if previous_key is Some(value) {
    @sys.set_env_var("DEEPSEEK", value)
  } else {
    @sys.unset_env_var("DEEPSEEK")
  })
  let ws = root.join("ws")
  @fsx.ensure_dir(ws.join(".worktrees/wt").to_path())
  ignore(workspaces.add(ws.to_string(), _ => ()))
  // Creation is the binding; the start path only READS the registry.
  stage_worktree_placements(ws, [("wt", "openseek/wt", Some("s-bind"))])
  let manager = new_engine_manager("openseek", workspaces~)
  let first = run_config(manager, {
    system_prompt: None,
    images: [],
    task: "go",
    submission_id: None,
    model: None,
    thinking: None,
    reasoning_effort: None,
    approval: None,
    max_steps: None,
    session: "s-bind",
    workspace: ws.resource_path(),
  })
  assert_eq(
    first.cwd.map(dir => dir.to_string()),
    Some(ws.join(".worktrees/wt").to_string()),
  )
  // The durable record stays in the MAIN repository's store.
  assert_eq(
    first.session_root.map(dir => dir.to_string()),
    Some(ws.join(".openseek").to_string()),
  )
  // A resumed run still follows the binding in the selected project.
  @fsx.ensure_dir(ws.join(".openseek/sessions/s-bind").to_path())
  let resumed = run_config(manager, {
    system_prompt: None,
    images: [],
    task: "resume",
    submission_id: None,
    model: None,
    thinking: None,
    reasoning_effort: None,
    approval: None,
    max_steps: None,
    session: "s-bind",
    workspace: ws.resource_path(),
  })
  assert_eq(
    resumed.cwd.map(dir => dir.to_string()),
    Some(ws.join(".worktrees/wt").to_string()),
  )
  assert_eq(
    resumed.session_root.map(dir => dir.to_string()),
    Some(ws.join(".openseek").to_string()),
  )
}

///|
#cfg(not(platform="windows"))
async test "worktree remove refuses a running conversation without unmapping it" {
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let root = worktree_test_root("openseek-worktree-busy-")
  defer @fs.remove(root.to_string(), recursive=true)
  let engine = root.join("bin/engine.sh")
  let runtime = root.join("runtime")
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  let ws = root.join("ws")
  @fsx.ensure_dir(ws.join(".worktrees/wt").to_path())
  prepare_fake_moonbit_seed(
    root.join("bin/toolchains/moonbit/macos-arm64").to_path(),
    version="0.10.0-test",
  )
  prepare_fake_bundled_moonbit_home(
    runtime.join("toolchains/moonbit/macos-arm64").to_path(),
    version="0.10.0-test",
  )
  @fs.write_text(
    engine.to_string(),
    "#!/bin/sh\nif [ \"$1\" = \"sessions\" ]; then printf '%s' '{\"events\":[]}' ; exit 0; fi\nwhile IFS= read -r line; do sleep 30; done\n",
    create_mode=CreateOrTruncate,
  )
  assert_eq(@process.run("chmod", ["+x", engine.to_string()]).exit_code, 0)
  let actor = new_engine_actor(
    engine.to_string(),
    runtime_dir=runtime.to_path(),
    workspaces~,
  )
  let manager = actor.manager()
  configure_custom_provider(manager)
  let sink = EventSink(_ => ())
  @async.with_task_group(group => {
    serve_until_pumping(actor, manager, sink, group~)
    ignore(workspaces.add(ws.to_string(), _ => ()))
    stage_worktree_placements(ws, [("wt", "openseek/wt", Some("s-wt-run"))])
    let reply = start_run(
      sink,
      manager,
      test_start_payload(
        "keep running",
        session="s-wt-run",
        workspace=ws.to_string(),
      ),
    )
    assert_eq(reply.status, "accepted")
    let committed : Ref[Bool] = Ref(false)
    let detail = try {
      ignore(
        @worktree.remove(manager.worktree_host(), ws, "wt", false, _ => {
          committed.val = true
        }),
      )
      "no error"
    } catch {
      EngineError(detail) => detail
      error => "\{error}"
    }
    assert_true(detail.contains("still running"))
    assert_false(committed.val)
    assert_true(@fsx.is_dir(ws.join(".worktrees/wt").to_path()))
    guard @worktree.list(ws, workspaces~).worktrees is [info] else {
      fail("expected the worktree to stay registered")
    }
    assert_eq(info.sessions, ["s-wt-run"])
    group.return_immediately()
  })
}

///|
#cfg(not(platform="windows"))
async test "a deleted checkout refuses runs and repairs to the last OpenSeek save point" {
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let root = worktree_test_root("openseek-worktree-vanished-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  // BYOK: the default provider needs a key. Set one here so the vanished
  // checkout's refusal — not endpoint resolution — is what this test can
  // fail for.
  let previous_key = @sys.get_env_var("DEEPSEEK")
  @sys.set_env_var("DEEPSEEK", "sk-vanish-test")
  defer (if previous_key is Some(value) {
    @sys.set_env_var("DEEPSEEK", value)
  } else {
    @sys.unset_env_var("DEEPSEEK")
  })
  let repo = root.join("repo")
  prepare_git_repo(repo)
  ignore(workspaces.add(repo.to_string(), _ => ()))
  @fsx.write_text(repo.join("kept.txt").to_path(), "saved work")
  ignore(@gitx.run(repo, ["add", "kept.txt"]))
  ignore(
    @gitx.run(repo, [
      "-c", "user.email=test@example.com", "-c", "user.name=test", "-c", "commit.gpgsign=false",
      "commit", "-q", "-m", "saved work",
    ]),
  )
  let manager = new_engine_manager("openseek", workspaces~)
  let created = @worktree.create(
    manager.worktree_host(),
    repo,
    @worktree.WorktreeOwner::openseek("s-vanish"),
    _ => (),
    name="wt",
  )
  let checkout = repo.join(".worktrees/wt")
  // External work advances HEAD after OpenSeek saved the creation commit.
  // Repair must restore the saved content, not this later commit.
  @fsx.write_text(checkout.join("kept.txt").to_path(), "external work")
  ignore(@gitx.run(checkout, ["add", "kept.txt"]))
  ignore(
    @gitx.run(checkout, [
      "-c", "user.email=test@example.com", "-c", "user.name=test", "-c", "commit.gpgsign=false",
      "commit", "-q", "-m", "work",
    ]),
  )
  // Someone deletes the checkout outside the app; the registry row survives,
  // which is what distinguishes this from our own removal.
  @fs.remove(checkout.to_string(), recursive=true)
  // Session-only file lookups recover the registered project from the record.
  @fsx.ensure_dir(
    @workspaces.store_root(repo).join("sessions").join("s-vanish").to_path(),
  )
  guard @worktree.list(repo, workspaces~).worktrees is [gone] else {
    fail("the registry row must survive an external deletion")
  }
  assert_false(gone.present)
  assert_eq(gone.sessions, ["s-vanish"])
  // Every session-scoped surface refuses rather than silently moving into the
  // main checkout: file/terminal resolution returns no root, and a run reports
  // the missing checkout without exposing the registry name.
  assert_true(@worktree.tree_dir(repo, "s-vanish") is None)
  assert_true(@work_dir.session_cwd("s-vanish", workspaces~) is None)
  assert_true(
    @work_dir.resolve_in_workspace(
      "s-vanish",
      "",
      workspace=repo.to_string(),
      workspaces~,
    )
    is None,
  )
  let refusal = try {
    ignore(@worktree.run_dir(repo, "s-vanish"))
    "no error"
  } catch {
    EngineError(detail) => detail
    error => "\{error}"
  }
  assert_true(refusal.contains("worktree") && refusal.contains("gone"))
  assert_false(refusal.contains(created.name))
  let start_refusal = try {
    ignore(
      run_config(manager, {
        system_prompt: None,
        images: [],
        task: "continue",
        submission_id: None,
        model: None,
        thinking: None,
        reasoning_effort: None,
        approval: None,
        max_steps: None,
        session: "s-vanish",
        workspace: repo.resource_path(),
      }),
    )
    "no error"
  } catch {
    EngineError(detail) => detail
    error => "\{error}"
  }
  assert_true(
    start_refusal.contains("worktree") && start_refusal.contains("gone"),
  )
  assert_false(start_refusal.contains(created.name))
  // Recreating repairs the same detached environment at its saved commit.
  let repaired = @worktree.create(
    manager.worktree_host(),
    repo,
    @worktree.WorktreeOwner::openseek("s-vanish"),
    _ => (),
  )
  assert_eq(repaired.name, created.name)
  assert_true(@fsx.is_dir(checkout.to_path()))
  assert_eq(@fsx.read_text(checkout.join("kept.txt").to_path()), "saved work")
  guard created.worktrees is [created_info] else {
    fail("create must publish the one worktree it made")
  }
  assert_eq(@gitx.run(checkout, ["rev-parse", "HEAD"]), created_info.base)
  // Repair keeps the checkout detached.
  assert_eq(created_info.branch, None)
  assert_eq(@gitx.run(checkout, ["rev-parse", "--abbrev-ref", "HEAD"]), "HEAD")
  assert_eq(
    @worktree.run_dir(repo, "s-vanish").to_string(),
    checkout.to_string(),
  )
  // If the first repair's request was cancelled after restoring the checkout
  // but before broadcasting, its idempotent retry must publish the complete
  // host-derived list so clients leave MissingWorktree.
  let replayed : Array[@protocol.WorktreeInfo] = []
  let replay = @worktree.create(
    manager.worktree_host(),
    repo,
    @worktree.WorktreeOwner::openseek("s-vanish"),
    infos => {
      for info in infos {
        replayed.push(info)
      }
    },
  )
  assert_eq(replay.name, repaired.name)
  guard replayed is [replayed_info] else {
    fail("repair replay did not publish its worktree list")
  }
  assert_eq(replayed_info.name, repaired.name)
  assert_eq(replayed_info.sessions, ["s-vanish"])
  assert_true(replayed_info.present)
}

///|
#cfg(not(platform="windows"))
async test "archive keeps worktree placement for explicit repair after unarchive" {
  let root = worktree_test_root("openseek-worktree-archive-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  @fsx.ensure_dir(root.join("global").to_path())
  let repo = root.join("repo")
  prepare_git_repo(repo)
  ignore(workspaces.add(repo.to_string(), _ => ()))
  let manager = new_engine_manager("openseek", workspaces~)
  manager.pump = Serving(sessions=Map([]))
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
  guard archive_session(manager, "s-arc", (_, _) => ()) is NeedsForce(refusal) else {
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
  guard archive_session(manager, "s-arc", (_, _) => (), force=true, on_worktree_changed=(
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
  ignore(unarchive_session(manager, "s-arc", (_, _) => ()))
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
  assert_true(archive_session(manager, "s-arc2", (_, _) => ()) is Archived(_))
  assert_false(@fsx.exists(repo.join(".worktrees/wt-2").to_path()))
  guard @worktree.list(repo, workspaces~).worktrees is [first, second] else {
    fail("both worktree placements must survive archive")
  }
  assert_true(first.present)
  assert_false(second.present)
  assert_eq(second.sessions, ["s-arc2"])
}

///|
/// Bind `session` to the row `name` beside the conversation already there, by
/// rewriting the registry file the way a second member is recorded.
#cfg(not(platform="windows"))
async fn join_worktree_row(
  workspace : @pathx.Absolute,
  name : String,
  session : String,
) -> Unit {
  let path = @workspaces.store_root(workspace).join("worktrees.json").to_path()
  let registry = @json.parse(@fs.read_text(path.to_string()))
  guard registry is Object({ "worktrees": Array(rows), .. }) else {
    fail("the worktree registry has no rows")
  }
  for row in rows {
    if row
      is Object(
        { "name": String(row_name), "sessions": Array(members), .. } as fields,
      ) &&
      row_name == name {
      fields["sessions"] = Json([..members, Json(session)])
    }
  }
  @fsx.write_text(path, registry.stringify(indent=2))
}

///|
#cfg(not(platform="windows"))
async test "conversations archived together take their shared checkout with them" {
  let root = worktree_test_root("openseek-worktree-shared-archive-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  @fsx.ensure_dir(root.join("global").to_path())
  let repo = root.join("repo")
  prepare_git_repo(repo)
  ignore(workspaces.add(repo.to_string(), _ => ()))
  let manager = new_engine_manager("openseek", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  let created = @worktree.create(
    manager.worktree_host(),
    repo,
    @worktree.WorktreeOwner::openseek("s-one"),
    _ => (),
  )
  join_worktree_row(repo, created.name, "s-two")
  let sessions = @workspaces.store_root(repo).join("sessions")
  for session in ["s-one", "s-two"] {
    @fsx.ensure_dir(sessions.join(session).to_path())
  }
  let checkout = repo.join(".worktrees").join(created.name)
  assert_eq(@worktree.run_dir(repo, "s-two").to_string(), checkout.to_string())
  // Each archive asks whether the other conversation still holds the
  // checkout. Whichever goes second must find the first one gone.
  @async.with_task_group(group => {
    for session in ["s-one", "s-two"] {
      group.spawn_bg(() => {
        guard archive_session(manager, session, (_, _) => ()) is Archived(_) else {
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
  let repo = root.join("repo")
  prepare_git_repo(repo)
  ignore(workspaces.add(repo.to_string(), _ => ()))
  let manager = new_engine_manager("openseek", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  let created = @worktree.create(
    manager.worktree_host(),
    repo,
    @worktree.WorktreeOwner::openseek("s-one"),
    _ => (),
  )
  join_worktree_row(repo, created.name, "s-two")
  let store = @workspaces.store_root(repo)
  let sessions = store.join("sessions")
  for session in ["s-one", "s-two"] {
    @fsx.ensure_dir(sessions.join(session).to_path())
  }
  let checkout = repo.join(".worktrees").join(created.name)
  let theirs = @fsx.FileLock::acquire(
    @session_store.archived_root(store).to_path(),
  )
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      guard archive_session(manager, "s-one", (_, _) => ()) is Archived(_) else {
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
}

///|
#cfg(not(platform="windows"))
async test "permanent archived deletion drops placement but keeps files and branch" {
  let root = worktree_test_root("openseek-archive-delete-worktree-")
  defer @fs.remove(root.to_string(), recursive=true)
  let global = root.join("global")
  let workspace = root.join("workspace")
  let workspaces = @workspaces.Registry(home=global.to_path())
  prepare_git_repo(workspace)
  ignore(@gitx.run(workspace, ["branch", "openseek/chat"]))
  ignore(workspaces.add(workspace.to_string(), _ => ()))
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
  let manager = new_engine_manager("unused", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  let mut worktree_changed = false
  let committed_infos : Array[@protocol.WorktreeInfo] = []
  delete_archived_session_commit(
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
}

///|
#cfg(not(platform="windows"))
async test "deleting a live conversation skips the archive and drops its placement" {
  let root = worktree_test_root("openseek-live-delete-worktree-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  @fsx.ensure_dir(root.join("global").to_path())
  let repo = root.join("repo")
  prepare_git_repo(repo)
  ignore(workspaces.add(repo.to_string(), _ => ()))
  let manager = new_engine_manager("openseek", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  ignore(
    @worktree.create(
      manager.worktree_host(),
      repo,
      @worktree.WorktreeOwner::openseek("chat"),
      _ => (),
    ),
  )
  let store = @workspaces.store_root(repo)
  let live = store.join("sessions")
  let family = ["chat", "chat-sr-1", "chat-sr-1-sr-2"]
  for session_id in family {
    @fsx.ensure_dir(live.join(session_id).to_path())
  }
  @fsx.ensure_dir(live.join("other").to_path())
  // The check the client runs before its confirmation reports the checkout
  // even while it is clean — its ignored files go too — and a conversation
  // without a worktree reports none.
  @debug.assert_eq(
    delete_session_check(manager, "chat", repo.resource_path()),
    {
      checkout: Some({ worktree: "wt-1", dirty_paths: [], dirty_path_count: 0, }),
    },
  )
  @debug.assert_eq(
    delete_session_check(manager, "other", repo.resource_path()),
    { checkout: None, },
  )
  let deleted : Array[String] = []
  // A delete removes only the checkout its confirmation named. A request
  // that names none — its dialog was built before the checkout was there —
  // gets the checkout reported back, even a clean one, and changes nothing.
  guard delete_session(manager, "chat", repo.resource_path(), (session_id, _) => {
      deleted.push(session_id)
    })
    is Unconfirmed(unnamed) else {
    fail("an unnamed checkout was removed without confirmation")
  }
  assert_eq(unnamed.worktree, "wt-1")
  assert_eq(unnamed.dirty_path_count, 0)
  assert_true(@fsx.is_dir(repo.join(".worktrees/wt-1").to_path()))
  @fs.write_text(
    repo.join(".worktrees/wt-1/junk.txt").to_string(),
    "x",
    create_mode=CreateOrTruncate,
  )
  @debug.assert_eq(
    delete_session_check(manager, "chat", repo.resource_path()),
    {
      checkout: Some({
        worktree: "wt-1",
        dirty_paths: ["junk.txt"],
        dirty_path_count: 1,
      }),
    },
  )
  // The check changed nothing. A delete that did not agree to discard the
  // dirty checkout stops before anything irreversible, exactly as archive
  // does: the family stays live and the checkout stays on disk.
  guard delete_session(
      manager,
      "chat",
      repo.resource_path(),
      (session_id, _) => deleted.push(session_id),
      worktree="wt-1",
    )
    is Unconfirmed(refusal) else {
    fail("dirty delete returned no force confirmation")
  }
  assert_eq(refusal.worktree, "wt-1")
  assert_eq(refusal.dirty_paths, ["junk.txt"])
  assert_true(deleted.is_empty())
  for session_id in family {
    assert_true(@fsx.is_dir(live.join(session_id).to_path()))
  }
  assert_true(@fsx.is_dir(repo.join(".worktrees/wt-1").to_path()))
  // A fork still using this dirty checkout keeps it. Its confirmation must
  // report no checkout removal, and deleting it must preserve the files.
  join_worktree_row(repo, "wt-1", "fork")
  @fsx.ensure_dir(live.join("fork").to_path())
  assert_true(
    delete_session_check(manager, "fork", repo.resource_path()).checkout is None,
  )
  assert_true(
    delete_session(manager, "fork", repo.resource_path(), (_, _) => ())
    is Deleted,
  )
  assert_true(@fsx.exists(repo.join(".worktrees/wt-1/junk.txt").to_path()))
  assert_false(@fsx.exists(live.join("fork").to_path()))
  // The confirmed retry removes the checkout, the whole family (the parent
  // announced last), and the placement row; nothing lands in the archive.
  let reply = delete_session(
    manager,
    "chat",
    repo.resource_path(),
    (session_id, _) => deleted.push(session_id),
    worktree="wt-1",
    force=true,
  )
  assert_true(reply is Deleted)
  assert_eq(deleted.length(), family.length())
  assert_true(deleted is [.., "chat"])
  let archived = @session_store.archived_root(store).join("sessions")
  for session_id in family {
    assert_false(@fsx.exists(live.join(session_id).to_path()))
    assert_false(@fsx.exists(archived.join(session_id).to_path()))
    assert_false(
      @fsx.exists(
        @session_store.deleting_root(store).join(session_id).to_path(),
      ),
    )
  }
  assert_true(@fsx.is_dir(live.join("other").to_path()))
  assert_false(@fsx.exists(repo.join(".worktrees/wt-1").to_path()))
  assert_true(@worktree.list(repo, workspaces~).worktrees.is_empty())
  assert_false(
    @gitx.run(repo, [
      "for-each-ref", "--format=%(refname)", "refs/openseek/worktrees/",
    ]).is_empty(),
  )
  assert_true(manager.record_guards.is_empty())
  // Concurrent permanent deletes share the archive's commit ordering:
  // the last departing conversation must remove their checkout.
  let shared = @worktree.create(
    manager.worktree_host(),
    repo,
    @worktree.WorktreeOwner::openseek("one"),
    _ => (),
  )
  join_worktree_row(repo, shared.name, "two")
  for session in ["one", "two"] {
    @fsx.ensure_dir(live.join(session).to_path())
  }
  @async.with_task_group(group => {
    for session in ["one", "two"] {
      group.spawn_bg(() => {
        assert_true(
          delete_session(
            manager,
            session,
            repo.resource_path(),
            (_, _) => (),
            worktree=shared.name,
          )
          is Deleted,
        )
      })
    }
  })
  assert_false(@fsx.exists(repo.join(".worktrees").join(shared.name).to_path()))
  assert_true(@worktree.list(repo, workspaces~).worktrees.is_empty())
  assert_true(manager.record_guards.is_empty())
}

///|
#cfg(not(platform="windows"))
async test "deleting a live conversation leaves a same-id checkout in another project" {
  let root = worktree_test_root("openseek-live-delete-same-id-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  @fsx.ensure_dir(root.join("global").to_path())
  let manager = new_engine_manager("openseek", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  // Two projects each hold a conversation with the same id. Only the first
  // one's runs in a worktree, and the first registered project is the one an
  // id-only lookup finds.
  let first = root.join("first")
  let second = root.join("second")
  for repo in [first, second] {
    prepare_git_repo(repo)
    ignore(workspaces.add(repo.to_string(), _ => ()))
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
    delete_session_check(manager, "chat", second.resource_path()),
    { checkout: None, },
  )
  assert_true(
    delete_session_check(manager, "chat", first.resource_path()).checkout
    is Some(_),
  )
  // Even forced, deleting the second project's conversation must not reach
  // the first project's checkout or its uncommitted file.
  let reply = delete_session(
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
}

///|
#cfg(not(platform="windows"))
async test "a worktree is not created or repaired while its conversation is moving" {
  let root = worktree_test_root("openseek-worktree-moving-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  @fsx.ensure_dir(root.join("global").to_path())
  let repo = root.join("repo")
  prepare_git_repo(repo)
  ignore(workspaces.add(repo.to_string(), _ => ()))
  let manager = new_engine_manager("openseek", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  let owner = @worktree.WorktreeOwner::openseek("chat")
  ignore(@worktree.create(manager.worktree_host(), repo, owner, _ => ()))
  @fsx.ensure_dir(
    @workspaces.store_root(repo).join("sessions").join("chat").to_path(),
  )
  // An archive or delete has claimed the record and already removed the
  // checkout; its placement row is still there, which is what Repair needs.
  let claim = manager.claim_record_move("chat")
  ignore(owner.archive_checkout(manager.worktree_host(), false))
  assert_false(@fsx.exists(repo.join(".worktrees/wt-1").to_path()))
  let detail = try {
    ignore(@worktree.create(manager.worktree_host(), repo, owner, _ => ()))
    "no error"
  } catch {
    error => "\{error}"
  }
  assert_true(detail.contains("being archived or deleted"))
  assert_false(@fsx.exists(repo.join(".worktrees/wt-1").to_path()))
  // Once the operation lets go — an archive that kept the placement, say —
  // the same request repairs as before.
  manager.release_record_move("chat", claim)
  ignore(@worktree.create(manager.worktree_host(), repo, owner, _ => ()))
  assert_true(@fsx.is_dir(repo.join(".worktrees/wt-1").to_path()))
}

///|
#cfg(not(platform="windows"))
async test "worktree checkout root resolves for its bound session and supports attachments" {
  let root = worktree_test_root("openseek-worktree-attachments-")
  defer @fs.remove(root.to_string(), recursive=true)
  let workspaces = @workspaces.Registry(home=root.join("global").to_path())
  let ws = root.join("ws")
  @fsx.ensure_dir(ws.to_path())
  ignore(workspaces.add(ws.to_string(), _ => ()))
  stage_worktree_placements(ws, [("wt", "openseek/wt", Some("s-wt"))])
  let wt = ws.join(".worktrees/wt")
  @fsx.ensure_dir(wt.join("src").to_path())
  @fsx.ensure_dir(ws.join(".worktrees/stray").to_path())
  let wt_resource = wt.resource_path()
  let wt_sub_resource = wt.join("src").resource_path()
  let stray_resource = ws.join(".worktrees/stray").resource_path()
  // The bound session can address its own worktree checkout directly (matching
  // composer `checkout_root`), while other sessions, subdirectories, and
  // unregistered `.worktrees` folders are refused.
  assert_eq(
    @work_dir.resolve_in_workspace(
      "s-wt",
      ".",
      workspace=wt_resource,
      workspaces~,
    ),
    Some(wt),
  )
  assert_true(
    @work_dir.resolve_in_workspace(
      "s-other",
      ".",
      workspace=wt_resource,
      workspaces~,
    )
    is None,
  )
  assert_true(
    @work_dir.resolve_in_workspace(
      "s-wt",
      ".",
      workspace=wt_sub_resource,
      workspaces~,
    )
    is None,
  )
  assert_true(
    @work_dir.resolve_in_workspace(
      "s-wt",
      ".",
      workspace=stray_resource,
      workspaces~,
    )
    is None,
  )
  // Attachments imported with the worktree checkout as `workspace` land inside
  // that checkout, and files already inside the worktree reference directly.
  let in_tree = wt.join("slide.pdf")
  @fs.write_binary(in_tree.to_string(), b"%PDF-1.7\n")
  assert_eq(
    @files.prepare_attachment(
      {
        session: "s-wt",
        workspace: wt_resource,
        source: AttachmentPath(in_tree.resource_path()),
      },
      workspaces~,
    ),
    WorkspaceAttachment(path="slide.pdf"),
  )
  let uploaded_bytes = b"\x89PNG\r\n\x1a\nworktree-image"
  guard @files.import_attachment(
      {
        session: "s-wt",
        workspace: wt_resource,
        source: AttachmentBytes(
          name="cover.png",
          data_base64=@base64.encode(uploaded_bytes),
        ),
      },
      workspaces~,
    )
    is ImportedAttachment(path=imported_path) else {
    fail("expected worktree attachment upload to succeed")
  }
  assert_true(imported_path.has_prefix(".openseek/attachments/"))
  assert_eq(
    @fs.read_binary(wt.join((imported_path : @pathx.Relative)).to_string()),
    uploaded_bytes,
  )
  assert_eq(
    @files.import_attachment(
      {
        session: "s-other",
        workspace: wt_resource,
        source: AttachmentBytes(
          name="cover.png",
          data_base64=@base64.encode(uploaded_bytes),
        ),
      },
      workspaces~,
    ),
    ImportAttachmentRefused(WorkspaceUnavailable),
  )
  // Deleting the bound checkout revokes access again.
  @fs.remove(wt.to_string(), recursive=true)
  assert_true(
    @work_dir.resolve_in_workspace(
      "s-wt",
      ".",
      workspace=wt_resource,
      workspaces~,
    )
    is None,
  )
}
