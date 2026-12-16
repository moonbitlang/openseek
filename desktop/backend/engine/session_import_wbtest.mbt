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
async test "import restores session-scoped scratch artifacts and preserves them on re-export" {
  with_worktree_fork_fixture((manager, repo, store, _checkout) => {
    let workspace = repo.resource_path()
    let root = @workspaces.store_root(repo)
    let source_artifact_dir = root
      .join("sessions")
      .join("s-src")
      .join("scratch")
      .join("artifact")
    let demo_html = "<!doctype html><title>Demo</title><p>Interactive</p>"
    let second_html = "<!doctype html><title>Second</title><p>Sibling</p>"
    let nested_svg = "<svg xmlns=\"http://www.w3.org/2000/svg\"></svg>"
    let nested_extra = "<!doctype html><title>Nested</title><p>Sibling2</p>"
    @fsx.ensure_dir(source_artifact_dir.join("nested").to_path())
    @fs.write_text(
      source_artifact_dir.join("demo.html").to_string(),
      demo_html,
      create_mode=CreateOrTruncate,
    )
    @fs.write_text(
      source_artifact_dir.join("second.html").to_string(),
      second_html,
      create_mode=CreateOrTruncate,
    )
    @fs.write_text(
      source_artifact_dir.join("nested").join("chart.svg").to_string(),
      nested_svg,
      create_mode=CreateOrTruncate,
    )
    @fs.write_text(
      source_artifact_dir.join("nested").join("extra.html").to_string(),
      nested_extra,
      create_mode=CreateOrTruncate,
    )
    let saved = store.load(SessionId("s-src"))
    ignore(
      store.append(
        saved,
        Assistant(
          AssistantMessage(
            "Here are all four artifacts:\n\n```openseek-file artifact\nscratch/artifact/demo.html\n```\n\n```openseek-file artifact\nscratch/artifact/second.html\n```\n\n```openseek-file artifact\nscratch/artifact/nested/chart.svg\n```\n\n```openseek-file artifact\nscratch/artifact/nested/extra.html\n```",
          ),
        ),
      ),
    )
    let exported = ConversationExport::capture(
      manager,
      {
        session: "s-src",
        workspace,
        title: "Artifact source",
        archived: false,
      },
      "<script src=\"/viz_app.js\"></script>",
      "",
    )
    assert_true(exported.json.contains("/api/artifacts/s-src"))
    let imported_id = import_session(
      manager,
      { source: JsonFile(text=exported.json), workspace, worktree_of: None, },
      on_created=_ => (),
      on_worktree_changed=(_, _) => (),
    )
    let imported_session_root = root
      .join("sessions")
      .join(imported_id)
      .resource_path()
    for
      (rel, expected) in [
        ("scratch/artifact/demo.html", demo_html),
        ("scratch/artifact/second.html", second_html),
        ("scratch/artifact/nested/chart.svg", nested_svg),
        ("scratch/artifact/nested/extra.html", nested_extra),
      ] {
      let read_reply = @files.read_file({
        root: Some(imported_session_root),
        path: rel,
        max_bytes: Some(8 * 1024 * 1024),
      })
      assert_true(read_reply is Content(content~, ..) && content == expected)
    }
    // Re-exporting the imported session still embeds all restored artifacts.
    let reexported = ConversationExport::capture(
      manager,
      {
        session: imported_id,
        workspace,
        title: "Artifact source",
        archived: false,
      },
      "<script src=\"/viz_app.js\"></script>",
      "",
    )
    assert_true(reexported.json.contains("/api/artifacts/" + imported_id))
    assert_true(reexported.json.contains("Interactive"))
    assert_true(reexported.json.contains("Sibling2"))
  })
}
