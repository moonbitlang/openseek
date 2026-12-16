///|
async fn write_imported_artifacts(
  session_dir : @pathx.Absolute,
  artifacts : Map[String, String],
) -> Unit {
  guard !artifacts.is_empty() else { return }
  let artifact_root = session_dir.join("scratch").join("artifact")
  for rel, content in artifacts {
    let mut target = artifact_root
    let mut parent = artifact_root
    let parts = rel.split("/").collect()
    guard !parts.is_empty() else {
      raise EngineError("invalid imported artifact path")
    }
    for i, part in parts {
      let segment = part.to_owned()
      guard !segment.is_empty() && segment != "." && segment != ".." else {
        raise EngineError("invalid imported artifact path")
      }
      if i + 1 < parts.length() {
        parent = parent.join(segment)
      }
      target = target.join(segment)
    }
    @fs.mkdir(parent.to_string(), recursive=true)
    @fs.write_text(target.to_string(), content, create_mode=CreateOrTruncate)
  }
}

///|
pub async fn import_session(
  manager : EngineManager,
  payload : @protocol.SessionImportPayload,
  on_created~ : (String) -> Unit,
  on_worktree_changed~ : (String, Array[@protocol.WorktreeInfo]) -> Unit,
) -> String {
  let records = @session_import.prepare(payload.source)
  manager.workspace_lifecycle_lock.acquire()
  defer manager.workspace_lifecycle_lock.release()
  let requested = @pathx.Absolute::parse_resource_path(payload.workspace)
  guard manager.workspaces.registered_dir(requested) is Some(workspace) else {
    raise EngineError("workspace is not a registered workspace")
  }
  let root = @workspaces.store_root(workspace)
  let store = @store.SessionStore(root.to_string())
  let session_id = records[0].session.id().value()
  // Fresh ids belong to this import alone. Validate the whole family before
  // writing, then publish the parent last so a failed import can be removed.
  for record in records {
    let session_dir = root.join("sessions").join(record.session.id().value())
    guard !store.exists(record.session.id()) &&
      !@fs.exists(session_dir.to_string()) else {
      raise EngineError("import session id already exists")
    }
  }
  errdefer @async.protect_from_cancel(() => {
    if !@fs.exists(store.session_file(SessionId(session_id))) {
      for record in records {
        @fsx.remove_if_exists(
          root.join("sessions").join(record.session.id().value()).to_path(),
        )
      }
    } else {
      on_created(session_id)
    }
  })
  let token = workspace.resource_path()
  @worktree.add_session_to_worktree(
    workspace,
    session=session_id,
    worktree_of=payload.worktree_of.unwrap_or(""),
    _ => {
      for record in records.rev_iter() {
        let session_dir = root
          .join("sessions")
          .join(record.session.id().value())
        write_imported_artifacts(session_dir, record.artifacts)
        store.create(record.session)
        ignore(store.set_title(record.session.id(), record.title)) catch {
          error =>
            if @xlog.warn() is Some(event) {
              event
              ..write_object_begin()
              ..write_object_field("event", "desktop_import_title_save_failed")
              ..write_object_field("session", record.session.id().value())
              ..write_object_field("error", error.to_string())
              .write_object_end()
            }
        }
      }
    },
    record_exists=() => @fs.exists(store.session_file(SessionId(session_id))),
    rows => on_worktree_changed(token, rows),
  )
  on_created(session_id)
  session_id
}
