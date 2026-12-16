///|
#cfg(not(platform="windows"))
async test "ConversationExport::capture embeds interactive HTML referenced only in finish terminal answers" {
  let dir = @fs.tmpdir(prefix="openseek-export-finish-only-")
  defer @fs.remove(dir, recursive=true)
  let workspaces = @workspaces.Registry(home=Path("\{dir}/global"))
  let workspace = attach_run_workspace(workspaces, Path(dir))
  let store = @store.SessionStore("\{dir}/ws/.openseek")
  let id : @agent_session.SessionId = SessionId("finish-only")
  let answer = "Here is the interactive view:\n\n```openseek-file artifact\nscratch/artifact/finish-only.html\n```"
  store.create(
    @agent_session.Session(id, system_prompt="system")
    .append(User(UserMessage(Content([Text("build a chart")]))))
    .append(Terminal(Finished(answer))),
  )
  let artifact_dir = store.artifact_dir(id)
  @fsx.ensure_dir(Path(artifact_dir))
  let html = "<!doctype html><button>Interactive finish artifact</button>"
  @fs.write_text("\{artifact_dir}/finish-only.html", html)
  let manager = new_engine_manager("unused", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  let live_export = ConversationExport::capture(
    manager,
    {
      session: "finish-only",
      workspace,
      title: "Finish only",
      archived: false,
    },
    "<script src=\"/viz_app.js\"></script>",
    "",
  )
  assert_true(live_export.json.contains("/api/artifacts/finish-only"))
  assert_true(live_export.json.contains("scratch/artifact/finish-only.html"))
  assert_true(live_export.json.contains("Interactive finish artifact"))
  assert_true(
    archive_session_commit(manager, "finish-only", (_, _) => ()) is None,
  )
  let archived_export = ConversationExport::capture(
    manager,
    { session: "finish-only", workspace, title: "Finish only", archived: true, },
    "<script src=\"/viz_app.js\"></script>",
    "",
  )
  assert_true(archived_export.json.contains("/api/artifacts/finish-only"))
  assert_true(
    archived_export.json.contains("scratch/artifact/finish-only.html"),
  )
  assert_true(archived_export.json.contains("Interactive finish artifact"))
}

///|
#cfg(not(platform="windows"))
async test "ConversationExport::capture caps artifacts and filters non-portable entries so local re-import always succeeds" {
  with_worktree_fork_fixture((manager, repo, store, _checkout) => {
    let workspace = repo.resource_path()
    let root = @workspaces.store_root(repo)
    let artifact_root = root
      .join("sessions")
      .join("s-src")
      .join("scratch")
      .join("artifact")
    @fsx.ensure_dir(artifact_root.to_path())
    let body = StringBuilder()
    // Skipped dir, depth-9, and Windows-unsafe device name must be omitted by export.
    @fsx.ensure_dir(artifact_root.join("target").to_path())
    @fs.write_text(
      artifact_root.join("target").join("skip.html").to_string(),
      "<p>skip</p>",
      create_mode=CreateOrTruncate,
    )
    body.write_string(
      "```openseek-file artifact\nscratch/artifact/target/skip.html\n```\n",
    )
    let deep_dir = artifact_root
      .join("d1")
      .join("d2")
      .join("d3")
      .join("d4")
      .join("d5")
      .join("d6")
      .join("d7")
      .join("d8")
      .join("d9")
    @fsx.ensure_dir(deep_dir.to_path())
    @fs.write_text(
      deep_dir.join("deep.html").to_string(),
      "<p>deep</p>",
      create_mode=CreateOrTruncate,
    )
    body.write_string(
      "```openseek-file artifact\nscratch/artifact/d1/d2/d3/d4/d5/d6/d7/d8/d9/deep.html\n```\n",
    )
    @fs.write_text(
      artifact_root.join("NUL .html").to_string(),
      "<p>device</p>",
      create_mode=CreateOrTruncate,
    )
    body.write_string(
      "```openseek-file artifact\nscratch/artifact/NUL .html\n```\n",
    )
    // 66 valid artifacts -> export keeps the first 64 so re-import stays within cap.
    for i in 0..<66 {
      let name = "w-\{i}.html"
      @fs.write_text(
        artifact_root.join(name).to_string(),
        "<p>widget \{i}</p>",
        create_mode=CreateOrTruncate,
      )
      body.write_string(
        "```openseek-file artifact\nscratch/artifact/\{name}\n```\n",
      )
    }
    let saved = store.load(SessionId("s-src"))
    ignore(store.append(saved, Assistant(AssistantMessage(body.to_string()))))
    let exported = ConversationExport::capture(
      manager,
      { session: "s-src", workspace, title: "Capped export", archived: false, },
      "<script src=\"/viz_app.js\"></script>",
      "",
    )
    let prepared = @session_import.prepare(JsonFile(text=exported.json))
    assert_eq(prepared[0].artifacts.length(), @session_import.MaxArtifactFiles)
    assert_true(prepared[0].artifacts.get("w-0.html") is Some(_))
    assert_true(prepared[0].artifacts.get("w-63.html") is Some(_))
    assert_true(prepared[0].artifacts.get("w-64.html") is None)
    assert_true(prepared[0].artifacts.get("target/skip.html") is None)
    assert_true(prepared[0].artifacts.get("NUL .html") is None)
    let imported_id = import_session(
      manager,
      { source: JsonFile(text=exported.json), workspace, worktree_of: None, },
      on_created=_ => (),
      on_worktree_changed=(_, _) => (),
    )
    assert_true(store.exists(SessionId(imported_id)))
  })
}
