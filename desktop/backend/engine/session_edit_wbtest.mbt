///|
async test "edit cleanup requires its durable receipt and an unchanged source" {
  let dir = @fs.realpath(@fs.tmpdir(prefix="openseek-edit-cleanup-"))
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(dir)
  let workspaces = @workspaces.Registry(home=root.join("global"))
  let workspace = @pathx.Path(attach_run_workspace(workspaces, root))
    .resolve()
    .resource_path()
  let selected = @session_store.ArchivedStore::for_workspace(
    workspace,
    workspaces~,
  )
  let store = @store.SessionStore(selected.root.to_string())
  let source = @agent_session.Session(SessionId("source"), system_prompt="test")
    .append(User(UserMessage(Content([Text("original")]))))
    .append(Terminal(Finished("answer")))
  store.create(source)
  let replacement = @agent_session.Session(
    SessionId("replacement"),
    system_prompt="test",
  ).append(User(UserMessage(Content([Text("edited")]), submission_id="edit-1")))
  store.create(replacement)
  let manager = new_engine_manager("openseek", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  let payload : EditReplacement = {
    session: "source",
    workspace,
    replacement: "replacement",
    submission_id: "edit-1",
    source_sequence: 2,
  }
  let notifications : Array[String] = []
  for
    invalid in [
      { ..payload, submission_id: "wrong", },
      { ..payload, source_sequence: 1, },
    ] {
    let result : Result[@protocol.SessionDeleteReply, String] = Ok(
      commit_session_edit(manager, invalid, (id, _) => notifications.push(id), on_worktree_changed=(
        _,
        _,
      ) => ()),
    ) catch {
      error => Err("\{error}")
    }
    assert_true(result is Err(_))
    assert_true(store.exists(SessionId("source")))
    assert_true(notifications.is_empty())
  }
  assert_true(
    commit_session_edit(manager, payload, (id, _) => notifications.push(id), on_worktree_changed=(
      _,
      _,
    ) => ())
    is Deleted,
  )
  assert_false(store.exists(SessionId("source")))
  assert_true(store.exists(SessionId("replacement")))
  assert_eq(notifications, ["source"])
  assert_true(manager.record_guards.is_empty())
}

///|
#cfg(not(platform="windows"))
async test "first-message replacement keeps its source's dirty checkout" {
  let root = worktree_test_root("openseek-first-edit-")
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
    @worktree.WorktreeOwner::openseek("original"),
    _ => (),
  )
  let store = @store.SessionStore(@workspaces.store_root(repo).to_string())
  store.create(
    @agent_session.Session(SessionId("original"), system_prompt="test").append(
      User(UserMessage(Content([Text("original")]))),
    ),
  )
  let dirty = repo.join(".worktrees").join(created.name).join("unsaved.txt")
  @fs.write_text(dirty.to_string(), "keep me", create_mode=CreateOrTruncate)
  let prepared = prepare_session_edit(
    manager,
    {
      session: "original",
      workspace: repo.resource_path(),
      through: None,
      model: "deepseek-flash",
      source_title: "Original",
    },
    on_created=_ => (),
    on_worktree_changed=(_, _) => (),
  )
  assert_true(store.exists(SessionId(prepared.session)))
  assert_false(@fs.exists(store.session_file(SessionId(prepared.session))))
  // A lost prepare reply is recoverable through the durable listing and can
  // be deleted without stranding an invisible worktree registry member.
  let listings = store.listings()
  guard listings.search_by(row => row.id().value() == prepared.session)
    is Some(index) else {
    fail("unsent conversation was not discoverable")
  }
  assert_eq(listings[index].title(), Some("Original"))
  let empty = load_session(manager, {
    session: prepared.session,
    workspace: Some(repo.resource_path()),
  })
  assert_true(empty.session.events.unwrap_or([]).is_empty())
  let lost = prepare_session_edit(
    manager,
    {
      session: "original",
      workspace: repo.resource_path(),
      through: None,
      model: "deepseek-flash",
      source_title: "Lost reply",
    },
    on_created=_ => (),
    on_worktree_changed=(_, _) => (),
  )
  assert_true(
    delete_session(manager, lost.session, repo.resource_path(), (_, _) => ())
    is Deleted,
  )
  assert_false(store.exists(SessionId(lost.session)))
  guard @worktree.list(repo, workspaces~).worktrees is [before_send] else {
    fail("checkout")
  }
  assert_false(before_send.sessions.contains(lost.session))
  // The ordinary first prompt creates the record inside the inherited tree.
  store.create(
    @agent_session.Session(SessionId(prepared.session), system_prompt="test").append(
      User(UserMessage(Content([Text("edited")]), submission_id="first-edit")),
    ),
  )
  assert_true(
    commit_session_edit(
      manager,
      {
        session: "original",
        workspace: repo.resource_path(),
        replacement: prepared.session,
        submission_id: "first-edit",
        source_sequence: 1,
      },
      (_, _) => (),
      on_worktree_changed=(_, _) => (),
    )
    is Deleted,
  )
  assert_true(@fsx.exists(dirty.to_path()))
  guard @worktree.list(repo, workspaces~).worktrees is [kept] else {
    fail("checkout")
  }
  assert_true(kept.present)
  assert_false(store.exists(SessionId("original")))
  assert_true(store.exists(SessionId(prepared.session)))
}

///|
async test "delete_records rolls back the moved family when post-move edit validation fails" {
  let dir = @fs.realpath(@fs.tmpdir(prefix="openseek-edit-rollback-"))
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(dir)
  let workspaces = @workspaces.Registry(home=root.join("global"))
  let workspace = @pathx.Path(attach_run_workspace(workspaces, root))
    .resolve()
    .resource_path()
  let selected = @session_store.ArchivedStore::for_workspace(
    workspace,
    workspaces~,
  )
  let store = @store.SessionStore(selected.root.to_string())
  let source = @agent_session.Session(SessionId("source"), system_prompt="test")
    .append(User(UserMessage(Content([Text("original")]))))
    .append(Terminal(Finished("answer")))
  store.create(source)
  store.create(
    @agent_session.Session(SessionId("source-sr-1"), system_prompt="test").append(
      User(UserMessage(Content([Text("subrun")]))),
    ),
  )
  let manager = new_engine_manager("unused", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  let family = manager.claim_session_family_move(
    "source",
    archived=false,
    selected~,
  )
  defer family.release()
  let notifications : Array[String] = []
  let detail = try {
    family.delete_records(archived=false, (id, _) => notifications.push(id), before_commit=deleting => {
      // Simulate a concurrent append landing in the source record before the
      // move completed: reading from `deleting` closes `session.lock` before
      // raising, so the rollback rename succeeds on Windows too.
      let moved = @session_record.read_document_in_dir(
        deleting.join("source"),
        "source",
      )
      guard session_max_sequence(moved) == 1 else {
        raise EngineError("the original conversation changed; it was kept")
      }
    })
    "committed"
  } catch {
    EngineError(message) => message
    error => "\{error}"
  }
  assert_eq(detail, "the original conversation changed; it was kept")
  assert_true(notifications.is_empty())
  assert_true(store.exists(SessionId("source")))
  assert_true(store.exists(SessionId("source-sr-1")))
  assert_false(
    @fsx.exists(
      @session_store.deleting_root(selected.root).join("source").to_path(),
    ),
  )
}
