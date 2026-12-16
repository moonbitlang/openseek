// Archive's record lookup against stores a stale client can still name: a
// conversation row can outlive its workspace's registration (detach) or its
// directory (external deletion), and a second archive click can race the
// first one's commit. Each state must answer with its own actionable
// refusal, and a failed attempt must leave no wedged host state behind.

///|
/// The refusal `archive_session` answers with, or "no error" when it commits.
/// Cancellation is never a refusal and stays observable.
#cfg(not(platform="windows"))
async fn archive_refusal(manager : EngineManager, session : String) -> String {
  try {
    ignore(archive_session(manager, session, (_, _) => ()))
    "no error"
  } catch {
    EngineError(detail) => detail
    error => "\{error}"
  }
}

///|
#cfg(not(platform="windows"))
async test "archive names the missing store after a workspace detach" {
  let dir = @fs.tmpdir(prefix="openseek-archive-detach-")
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
  let manager = new_engine_manager("unused", workspaces~)
  manager.pump = Serving(sessions=Map([]))
  // The sidebar's remove button: detach commits and the registry forgets
  // the workspace, while the record stays on disk in the project store.
  let detached = detach_workspace(manager, workspace, _ => ())
  assert_true(detached is Workspaces([], chat_root=None))
  // A stale sidebar can still offer the conversation; archiving it now
  // reports the record as unreachable instead of pretending it never
  // existed.
  let detail = archive_refusal(manager, "s-ws")
  debug_inspect(
    detail,
    content=(
      #|"no durable record for this conversation in the global store or any attached workspace"
    ),
  )
  assert_true(@fsx.is_dir(Path(workspace + "/.openseek/sessions/s-ws")))
  // The failed attempt must leave no wedged host state behind: no record
  // move claim, no pending slot, and the next attempt reports the same
  // refusal instead of "already moving".
  assert_true(manager.record_guards.get("s-ws") is None)
  guard manager.pump is Serving(sessions~) else { fail("pump stopped") }
  assert_true(sessions.get("s-ws") is None)
  let second = archive_refusal(manager, "s-ws")
  debug_inspect(
    second,
    content=(
      #|"no durable record for this conversation in the global store or any attached workspace"
    ),
  )
}
