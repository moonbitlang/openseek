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

///|
#cfg(not(platform="windows"))
async test "ConversationExport::capture budgets huge titles and share multipart limits accurately" {
  with_worktree_fork_fixture((manager, repo, store, _checkout) => {
    let workspace = repo.resource_path()
    let root = @workspaces.store_root(repo)
    let artifact_root = root
      .join("sessions")
      .join("s-src")
      .join("scratch")
      .join("artifact")
    @fsx.ensure_dir(artifact_root.to_path())
    // Three 5 MiB plain HTML artifacts alongside a 2 MiB unrenamed title:
    // total without budgeting would exceed 16 MiB and fail local re-import.
    let payload_5m = "a".repeat(5 * 1024 * 1024)
    for name in ["p1.html", "p2.html", "p3.html"] {
      @fs.write_text(
        artifact_root.join(name).to_string(),
        payload_5m,
        create_mode=CreateOrTruncate,
      )
    }
    let body = [
      "```openseek-file artifact\nscratch/artifact/p1.html\n```", "```openseek-file artifact\nscratch/artifact/p2.html\n```",
      "```openseek-file artifact\nscratch/artifact/p3.html\n```",
    ].join("\n")
    let saved = store.load(SessionId("s-src"))
    ignore(store.append(saved, Assistant(AssistantMessage(body))))
    let huge_title = "T".repeat(2 * 1024 * 1024)
    let exported = ConversationExport::capture(
      manager,
      { session: "s-src", workspace, title: huge_title, archived: false, },
      "<script src=\"/viz_app.js\"></script>",
      "",
    )
    assert_true(
      @utf8.encode(exported.json).length() <= @session_import.MaxImportBytes,
    )
    let prepared = @session_import.prepare(JsonFile(text=exported.json))
    assert_eq(prepared[0].artifacts.length(), 2)
    assert_true(prepared[0].artifacts.get("p1.html") is Some(_))
    assert_true(prepared[0].artifacts.get("p2.html") is Some(_))
    assert_true(prepared[0].artifacts.get("p3.html") is None)

    // Multipart upload cap (e.g. share/feedback) must also account for HTML
    // bundle bytes and `<` -> `\u003c` escaping expansion.
    let share_id : @agent_session.SessionId = SessionId("s-share")
    let dense_row = "<rect x=\"1\" y=\"2\"/>"
    let dense_svg = dense_row.repeat(100_000)
    store.create(
      @agent_session.Session(share_id, system_prompt="system")
      .append(User(UserMessage(Content([Text("draw")]))))
      .append(
        Assistant(
          AssistantMessage(
            "```openseek-file artifact\nscratch/artifact/dense-1.svg\n```\n```openseek-file artifact\nscratch/artifact/dense-2.svg\n```",
          ),
        ),
      ),
    )
    let share_artifact_root = root
      .join("sessions")
      .join("s-share")
      .join("scratch")
      .join("artifact")
    @fsx.ensure_dir(share_artifact_root.to_path())
    @fs.write_text(
      share_artifact_root.join("dense-1.svg").to_string(),
      dense_svg,
      create_mode=CreateOrTruncate,
    )
    @fs.write_text(
      share_artifact_root.join("dense-2.svg").to_string(),
      dense_svg,
      create_mode=CreateOrTruncate,
    )
    let mp_cap = 12 * 1024 * 1024
    let share_export = ConversationExport::capture(
      manager,
      {
        session: "s-share",
        workspace,
        title: "Share cap test",
        archived: false,
      },
      "<html><script src=\"/viz_app.js\"></script></html>",
      "b".repeat(2 * 1024 * 1024),
      max_multipart_bytes=mp_cap,
    )
    let combined = @utf8.encode(share_export.html).length() +
      @utf8.encode(share_export.json).length()
    assert_true(combined <= mp_cap)
    let share_prepared = @session_import.prepare(
      JsonFile(text=share_export.json),
    )
    assert_eq(share_prepared[0].artifacts.length(), 1)
    assert_true(share_prepared[0].artifacts.get("dense-1.svg") is Some(_))
    assert_true(share_prepared[0].artifacts.get("dense-2.svg") is None)
  })
}
