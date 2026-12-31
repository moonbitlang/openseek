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
  let scope = @session_store.Scope::for_workspace(
    payload.workspace,
    workspaces=manager.workspaces,
  )
  let workspace = scope.workspace
  if !scope.standalone {
    let exists = @fsx.is_dir(workspace.to_path()) catch {
      error =>
        raise EngineError(
          "could not inspect workspace directory \{workspace}: \{error}",
        )
    }
    guard exists else {
      raise EngineError("workspace directory \{workspace} does not exist")
    }
  }
  let root = scope.root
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
  async fn write_records() -> Unit {
    for record in records.rev_iter() {
      write_imported_artifacts(store, record.session.id(), record.artifacts)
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
  }
  if scope.standalone {
    guard payload.worktree_of is None else {
      raise EngineError("a standalone conversation has no worktree")
    }
    write_records()
  } else {
    let token = workspace.resource_path()
    @worktree.add_session_to_worktree(
      workspace,
      session=session_id,
      worktree_of=payload.worktree_of.unwrap_or(""),
      _ => write_records(),
      record_exists=() => @fs.exists(store.session_file(SessionId(session_id))),
      rows => on_worktree_changed(token, rows),
    )
  }
  on_created(session_id)
  session_id
}

///|
async fn write_imported_artifacts(
  store : @store.SessionStore,
  id : @agent_session.SessionId,
  artifacts : Array[@session_import.ImportedArtifact],
) -> Unit {
  guard !artifacts.is_empty() else { return }
  let artifacts_root = store.artifacts_dir(id)
  let legacy_root = store.artifact_dir(id)
  for item in artifacts {
    let target = match item.location {
      SessionArtifact(name) => {
        guard !name.is_empty() &&
          name != "." &&
          name != ".." &&
          !name.contains("/") &&
          !name.contains("\\") else {
          raise EngineError("invalid imported artifact path")
        }
        @fs.mkdir(
          artifacts_root,
          recursive=true,
          allow_existing=true,
          permission=0o700,
        )
        "\{artifacts_root}/\{name}"
      }
      LegacyScratchArtifact(relative) => {
        let parts = relative.split("/").collect()
        guard !parts.is_empty() else {
          raise EngineError("invalid imported artifact path")
        }
        for part in parts {
          let segment = part.to_owned()
          guard !segment.is_empty() &&
            segment != "." &&
            segment != ".." &&
            !segment.has_prefix(".") &&
            !segment.contains("\\") else {
            raise EngineError("invalid imported artifact path")
          }
        }
        let dest = "\{legacy_root}/\{relative}"
        let parent = @pathx.Path(dest).dirname().to_string()
        @fs.mkdir(parent, recursive=true, allow_existing=true, permission=0o700)
        dest
      }
    }
    @fs.write_text(
      target,
      item.content,
      create_mode=CreateNew,
      permission=0o600,
    )
  }
}
