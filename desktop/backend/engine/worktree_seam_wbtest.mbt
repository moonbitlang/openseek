// Run configuration and in-flight operations on a bound conversation.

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
/// Seed a binding without creating a Git checkout.
#cfg(not(platform="windows"))
async fn stage_run_placement(
  workspace : @pathx.Absolute,
  session : String,
) -> Unit {
  let store = @workspaces.store_root(workspace)
  @fsx.ensure_dir(store.to_path())
  let registry : Json = {
    "worktrees": [
      {
        "name": "wt",
        "branch": "openseek/wt",
        "base": "abc",
        "sessions": [session],
      },
    ],
  }
  @fsx.write_text(store.join("worktrees.json").to_path(), registry.stringify())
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
  stage_run_placement(ws, "s-bind")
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
    workspace: Some(ws.to_string()),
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
  // A hint-less resume goes through the durable record and the mapping.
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
    workspace: None,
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
    stage_run_placement(ws, "s-wt-run")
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
  // The durable record is how a hint-less resume recovers its registered
  // workspace after an app restart.
  @fsx.ensure_dir(
    @workspaces.store_root(repo).join("sessions").join("s-vanish").to_path(),
  )
  guard @worktree.list(repo, workspaces~).worktrees is [gone] else {
    fail("the registry row must survive an external deletion")
  }
  assert_false(gone.present)
  assert_eq(gone.sessions, ["s-vanish"])
  // Every session-scoped surface refuses rather than silently moving into the
  // main checkout: file/terminal resolution returns no root, and a run names
  // the missing worktree.
  assert_true(@worktree.tree_dir(repo, "s-vanish") is None)
  assert_true(@work_dir.of_session("s-vanish", workspaces~) is None)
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
  assert_true(refusal.contains("wt") && refusal.contains("gone"))
  let hinted_refusal = try {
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
        workspace: Some(repo.to_string()),
      }),
    )
    "no error"
  } catch {
    EngineError(detail) => detail
    error => "\{error}"
  }
  assert_true(hinted_refusal.contains("wt") && hinted_refusal.contains("gone"))
  let resumed_refusal = try {
    ignore(
      run_config(manager, {
        system_prompt: None,
        images: [],
        task: "resume",
        submission_id: None,
        model: None,
        thinking: None,
        reasoning_effort: None,
        approval: None,
        max_steps: None,
        session: "s-vanish",
        workspace: None,
      }),
    )
    "no error"
  } catch {
    EngineError(detail) => detail
    error => "\{error}"
  }
  assert_true(
    resumed_refusal.contains("wt") && resumed_refusal.contains("gone"),
  )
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
