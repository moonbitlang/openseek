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
async test "ConversationExport::capture embeds canonical artifact/<name> files from sessions/<id>/artifacts" {
  let dir = @fs.tmpdir(prefix="openseek-export-canonical-artifact-")
  defer @fs.remove(dir, recursive=true)
  let workspaces = @workspaces.Registry(home=Path("\{dir}/global"))
  let workspace = attach_run_workspace(workspaces, Path(dir))
  let store = @store.SessionStore("\{dir}/ws/.openseek")
  let id : @agent_session.SessionId = SessionId("canonical-art")
  let answer = "View:\n\n```openseek-file artifact\nartifact/dashboard-v1.html\n```"
  store.create(
    @agent_session.Session(id, system_prompt="system")
    .append(User(UserMessage(Content([Text("build dashboard")]))))
    .append(Terminal(Finished(answer))),
  )
  let artifacts_dir = store.artifacts_dir(id)
  @fsx.ensure_dir(Path(artifacts_dir))
  @fs.write_text(
    "\{artifacts_dir}/dashboard-v1.html",
    "<!doctype html><main>Canonical durable artifact</main>",
  )
  let manager = new_engine_manager("unused", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  let live_export = ConversationExport::capture(
    manager,
    {
      session: "canonical-art",
      workspace,
      title: "Canonical",
      archived: false,
    },
    "<script src=\"/viz_app.js\"></script>",
    "",
  )
  assert_true(live_export.json.contains("/api/artifacts/canonical-art"))
  assert_true(live_export.json.contains("artifact/dashboard-v1.html"))
  assert_true(live_export.json.contains("Canonical durable artifact"))
}
