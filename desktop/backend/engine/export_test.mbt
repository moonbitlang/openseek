///|
#cfg(not(platform="windows"))
async test "ConversationExport::capture embeds interactive HTML referenced only in finish terminal answers" {
  let dir = @fs.realpath(@fs.tmpdir(prefix="openseek-export-finish-only-"))
  defer @fs.remove(dir, recursive=true)
  let workspaces = @workspaces.Registry(home=Path("\{dir}/global"))
  let workspace = attach_test_workspace(
    workspaces,
    @pathx.Path(dir).join("ws").resolve(),
    git=false,
  ).resource_path()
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
  with_running_engine(workspaces, manager => {
    let live_export = @engine.ConversationExport::capture(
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
      @engine.archive_session(manager, "finish-only", (_, _) => ())
      is Archived(_),
    )
    let archived_export = @engine.ConversationExport::capture(
      manager,
      {
        session: "finish-only",
        workspace,
        title: "Finish only",
        archived: true,
      },
      "<script src=\"/viz_app.js\"></script>",
      "",
    )
    assert_true(archived_export.json.contains("/api/artifacts/finish-only"))
    assert_true(
      archived_export.json.contains("scratch/artifact/finish-only.html"),
    )
    assert_true(archived_export.json.contains("Interactive finish artifact"))
  })
}
