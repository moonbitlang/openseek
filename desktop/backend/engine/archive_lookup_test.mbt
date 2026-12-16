///|
/// The refusal `archive_session` answers with, or "no error" when it commits.
/// Cancellation is never a refusal and stays observable.
#cfg(not(platform="windows"))
async fn archive_refusal(
  manager : @engine.EngineManager,
  session : String,
) -> String {
  try {
    ignore(@engine.archive_session(manager, session, (_, _) => ()))
    "no error"
  } catch {
    @engine.EngineError(detail) => detail
    error => "\{error}"
  }
}

///|
#cfg(not(platform="windows"))
async test "archive reports a workspace record whose directory vanished" {
  let dir = @fs.tmpdir(prefix="openseek-archive-gone-")
  defer @fs.remove(dir, recursive=true)
  let workspace = dir + "/ws"
  let home = dir + "/home"
  let global_root = home + "/.openseek"
  let workspaces = @workspaces.Registry(home=Path(home))
  @fsx.ensure_dir(Path(global_root))
  @fsx.ensure_dir(Path(workspace + "/.openseek/sessions/s-ws"))
  @fs.write_text(
    global_root + "/workspaces.json",
    ({ "workspaces": [workspace] } : Json).stringify(),
    create_mode=CreateOrTruncate,
  )
  with_running_engine(workspaces, manager => {
    // The workspace directory vanishes outside the app; the registry keeps
    // its dead entry addressable, so the sidebar still shows the workspace.
    @fs.remove(workspace, recursive=true)
    let detail = archive_refusal(manager, "s-ws")
    debug_inspect(
      detail,
      content=(
        #|"no durable record for this conversation in the global store or any attached workspace"
      ),
    )
  })
}

///|
#cfg(not(platform="windows"))
async test "loading a conversation from a detached workspace names that state" {
  let dir = @fs.tmpdir(prefix="openseek-load-detached-")
  defer @fs.remove(dir, recursive=true)
  let workspace = dir + "/ws"
  let home = dir + "/home"
  let global_root = home + "/.openseek"
  let workspaces = @workspaces.Registry(home=Path(home))
  @fsx.ensure_dir(Path(global_root))
  @fsx.ensure_dir(Path(workspace + "/.openseek/sessions/s-ws"))
  @fs.write_text(
    global_root + "/workspaces.json",
    ({ "workspaces": [workspace] } : Json).stringify(),
    create_mode=CreateOrTruncate,
  )
  with_running_engine(workspaces, manager => {
    let detached = @engine.detach_workspace(manager, workspace, _ => ())
    assert_true(detached is Workspaces([], chat_root=None))
    // A stale client's transcript reload names the conversation without a
    // workspace hint; the reply must say the record is unreachable rather
    // than surface the engine's raw file error.
    let detail = try {
      ignore(
        @engine.load_session(manager, { session: "s-ws", workspace: None, }),
      )
      "no error"
    } catch {
      @engine.EngineError(detail) => detail
      error => "\{error}"
    }
    debug_inspect(
      detail,
      content=(
        #|"no attached workspace holds this conversation; attach its project first"
      ),
    )
  })
}

///|
#cfg(not(platform="windows"))
async test "archiving an already-archived conversation names that state" {
  let dir = @fs.realpath(@fs.tmpdir(prefix="openseek-archive-again-"))
  defer @fs.remove(dir, recursive=true)
  let workspaces = @workspaces.Registry(home=Path(dir + "/global"))
  ignore(
    attach_test_workspace(
      workspaces,
      @pathx.Path(dir).join("ws").resolve(),
      git=false,
    ),
  )
  let store = dir + "/ws/.openseek"
  @fsx.ensure_dir(Path(store + "/archived/sessions/s-done"))
  with_running_engine(workspaces, manager => {
    let detail = archive_refusal(manager, "s-done")
    debug_inspect(
      detail,
      content=(
        #|"this conversation is already archived"
      ),
    )
    assert_true(@fsx.is_dir(Path(store + "/archived/sessions/s-done")))
  })
}
