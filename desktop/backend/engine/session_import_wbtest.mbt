///|
#cfg(not(platform="windows"))
async test "import loads through the normal session API and joins the selected worktree as a writable engine record" {
  with_worktree_fork_fixture((manager, repo, store, checkout) => {
    let workspace = repo.resource_path()
    let exported = ConversationExport::capture(
      manager,
      {
        session: "s-src",
        workspace,
        title: "Imported source",
        archived: false,
      },
      "<script src=\"/viz_app.js\"></script>",
      "",
    )
    let created : Array[String] = []
    let session_id = import_session(
      manager,
      {
        source: JsonFile(text=exported.json),
        workspace,
        worktree_of: Some("s-src"),
      },
      on_created=id => created.push(id),
      on_worktree_changed=(_, _) => (),
    )
    assert_eq(created, [session_id])
    assert_true(
      @worktree.list(repo, workspaces=manager.workspaces).worktrees is [row] &&
      row.sessions.contains(session_id),
    )
    assert_eq(@worktree.run_dir(repo, session_id), checkout)
    assert_true(store.exists(SessionId(session_id)))
    assert_true(
      list_sessions(manager).groups.any(group => {
        group.sessions.any(row => row.id == session_id)
      }),
    )
    let loaded = load_session(manager, {
      session: session_id,
      workspace: Some(workspace),
    })
    assert_eq(loaded.session.id, Some(session_id))
    assert_true(loaded.session.events is Some(events) && events.length() == 4)
    let restarted = new_engine_manager(
      "engine-must-not-run",
      workspaces=manager.workspaces,
    )
    assert_eq(
      load_session(restarted, {
        session: session_id,
        workspace: Some(workspace),
      }),
      loaded,
    )
    assert_eq(
      load_session(restarted, { session: session_id, workspace: None, }),
      loaded,
    )
    let id : @agent_session.SessionId = SessionId(session_id)
    let saved = store.load(id)
    assert_eq(saved.system_prompt(), "system")
    let continued = store.append(
      saved,
      User(UserMessage(Content([Text("Continue here")]))),
    )
    assert_eq(continued.last_sequence(), 5)
    let fresh = new_engine_manager(
      "engine-must-not-run",
      workspaces=manager.workspaces,
    )
    let reloaded = load_session(fresh, {
      session: session_id,
      workspace: Some(workspace),
    })
    assert_true(reloaded.session.events is Some(events) && events.length() == 5)
    rename_session(fresh, {
      session: session_id,
      workspace,
      title: "Renamed import",
    })
    assert_eq(store.title(id), Some("Renamed import"))
    let lease = fresh.begin_record_op(session_id)
    fresh.end_record_op(session_id, lease)
    let forked = fork_session(
      manager,
      {
        session: session_id,
        workspace,
        through: 4,
        model: "deepseek-flash",
        source_title: "Imported",
        side_chat: None,
      },
      on_created=_ => (),
      on_worktree_changed=(_, _) => (),
    )
    assert_true(store.exists(SessionId(forked.session)))
    // Like any worktree conversation's fork, it works in a checkout of its
    // own.
    let fork_checkout = @worktree.run_dir(repo, forked.session)
    assert_true(fork_checkout != checkout)
    assert_true(@fsx.is_dir(fork_checkout.to_path()))
    assert_true(fresh.record_guards.is_empty())
  })
}

///|
#cfg(not(platform="windows"))
async test "export and import roundtrip restores canonical artifact/<name> and legacy scratch/artifact/<rel>" {
  let dir = @fs.tmpdir(prefix="openseek-import-artifacts-")
  defer @fs.remove(dir, recursive=true)
  let workspaces = @workspaces.Registry(home=Path("\{dir}/global"))
  let workspace = attach_run_workspace(workspaces, Path(dir))
  let store = @store.SessionStore("\{dir}/ws/.openseek")
  let source : @agent_session.SessionId = SessionId("art-src")
  let answer =
    #|Here are both views:
    #|
    #|```openseek-file artifact
    #|artifact/dashboard-v1.html
    #|```
    #|
    #|```openseek-file artifact
    #|scratch/artifact/legacy/old.svg
    #|```
  store.create(
    @agent_session.Session(source, system_prompt="system")
    .append(User(UserMessage(Content([Text("build views")]))))
    .append(Terminal(Finished(answer))),
  )
  let canonical_dir = store.artifacts_dir(source)
  @fsx.ensure_dir(Path(canonical_dir))
  @fs.write_text("\{canonical_dir}/dashboard-v1.html", "<h1>canonical</h1>")
  let legacy_dir = store.artifact_dir(source) + "/legacy"
  @fsx.ensure_dir(Path(legacy_dir))
  @fs.write_text("\{legacy_dir}/old.svg", "<svg>legacy</svg>")
  let manager = new_engine_manager("unused", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  let exported = ConversationExport::capture(
    manager,
    { session: "art-src", workspace, title: "Artifacts", archived: false, },
    "<script src=\"/viz_app.js\"></script>",
    "",
  )
  let imported_id = import_session(
    manager,
    { source: JsonFile(text=exported.json), workspace, worktree_of: None, },
    on_created=_ => (),
    on_worktree_changed=(_, _) => (),
  )
  let imported = @agent_session.SessionId(imported_id)
  assert_eq(
    @fs.read_text("\{store.artifacts_dir(imported)}/dashboard-v1.html"),
    "<h1>canonical</h1>",
  )
  assert_eq(
    @fs.read_text("\{store.artifact_dir(imported)}/legacy/old.svg"),
    "<svg>legacy</svg>",
  )
}
