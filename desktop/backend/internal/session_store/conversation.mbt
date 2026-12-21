///|
/// Side chats and subruns move with their top-level conversation. Only
/// top-level conversations hold references to working directories.
fn conversation_id(session : String) -> String raise StoreError {
  guard safe_session_id(session) else { raise StoreError("invalid session id") }
  let mut id = session
  for ;; {
    guard parent_session(id) is Some(parent) else { return id }
    id = parent
  }
}

///|
/// Standalone forks and edits can outlive the conversation whose ID named
/// the original directory. Store the directory ID directly for every holder,
/// including archived conversations. No absolute paths come from this file.
fn Scope::bindings_file(self : Scope) -> @pathx.Path raise StoreError {
  guard self.standalone else {
    raise StoreError("expected a standalone conversation")
  }
  self.root.join("workspaces.json").to_path()
}

///|
async fn Scope::bindings(self : Scope) -> Map[String, String] {
  guard @fsx.read_text_if_exists(self.bindings_file()) is Some(text) else {
    return {}
  }
  @json.from_json(@json.parse(text))
}

///|
async fn Scope::save(self : Scope, bindings : Map[String, String]) -> Unit {
  @openseek/atomic_file.write_text_atomic(
    self.bindings_file().to_string(),
    Json(bindings).stringify(),
  )
}

///|
async fn present(dir : @pathx.Absolute) -> Bool {
  let kind = @fs.kind(dir.to_string(), follow_symlink=false) catch {
    @os_error.OsError(NotFound, ..) => return false
    error => raise error
  }
  guard kind is Directory else {
    raise StoreError("invalid conversation directory: \{dir}")
  }
  true
}

///|
pub async fn Scope::conversation_directory(
  self : Scope,
  session : String,
) -> @pathx.Absolute? {
  let id = conversation_id(session)
  guard self.bindings().get(id) is Some(owner) else { return None }
  let dir = @conversation.directory(self.workspace, owner)
  if present(dir) {
    Some(dir)
  } else {
    None
  }
}

///|
pub async fn Scope::inspect_conversation(
  self : Scope,
  session : String,
  recreate~ : Bool,
) -> @desktop_protocol.ConversationWorkspaceReply {
  let id = conversation_id(session)
  let workspace = self.workspace.resource_path()
  let lock = if recreate {
    Some(@fsx.FileLock::acquire(self.bindings_file()))
  } else {
    None
  }
  defer (if lock is Some(lock) { lock.release() })
  let bindings = self.bindings()
  guard bindings.get(id) is Some(owner) else {
    guard !recreate else {
      raise StoreError("no conversation directory to recreate")
    }
    ignore(@conversation.directory(self.workspace, id))
    return { workspace, directory: None, missing: false, shared: false, }
  }
  let dir = @conversation.directory(self.workspace, owner)
  let exists = present(dir)
  if !exists && recreate {
    ignore(@conversation.ensure_directory(self.workspace, owner))
  }
  let missing = !exists && !recreate
  {
    workspace,
    directory: if missing {
      None
    } else {
      Some(dir.resource_path())
    },
    missing,
    shared: bindings.iter().any(pair => pair.0 != id && pair.1 == owner),
  }
}

///|
/// Only first use creates a directory. A previously allocated directory
/// requires an explicit recovery request if the user removed it.
pub async fn Scope::ensure_conversation(
  self : Scope,
  session : String,
) -> @pathx.Absolute {
  let id = conversation_id(session)
  let lock = @fsx.FileLock::acquire(self.bindings_file())
  defer lock.release()
  guard !record_present(archived_root(self.root).join("sessions").join(id)) &&
    !record_present(deleting_root(self.root).join(id)) else {
    raise StoreError("conversation is archived or being deleted")
  }
  let bindings = self.bindings()
  if bindings.get(id) is Some(owner) {
    let dir = @conversation.directory(self.workspace, owner)
    guard present(dir) else {
      raise StoreError(
        "conversation directory is missing; confirm recreation before continuing",
      )
    }
    return dir
  }
  guard id == session else {
    raise StoreError("parent conversation has no directory")
  }
  // A surviving fork can still own this folder after its namesake was deleted.
  guard !bindings.values().any(owner => owner == id) &&
    !present(@conversation.directory(self.workspace, id)) else {
    raise StoreError("conversation directory already in use")
  }
  let dir = @conversation.ensure_directory(self.workspace, id)
  bindings[id] = id
  self.save(bindings)
  dir
}

///|
/// Hold the reference before publishing the fork. If its history is never
/// written, the caller releases this provisional reference.
pub async fn Scope::share_directory(
  self : Scope,
  source : String,
  session : String,
) -> @pathx.Absolute {
  let dir = self.ensure_conversation(source)
  let parent = conversation_id(source)
  let id = conversation_id(session)
  if id == parent {
    return dir
  }
  let lock = @fsx.FileLock::acquire(self.bindings_file())
  defer lock.release()
  let bindings = self.bindings()
  guard bindings.get(parent) is Some(owner) && !bindings.contains(id) else {
    raise StoreError("conversation directory binding changed")
  }
  bindings[id] = owner
  self.save(bindings)
  dir
}

///|
/// Called after the history move commits. Failed cleanup leaves both the
/// reference and the condemned record for the next deletion sweep.
pub async fn Scope::release_directory(self : Scope, session : String) -> Unit {
  guard conversation_id(session) == session else { return }
  let lock = @fsx.FileLock::acquire(self.bindings_file())
  defer lock.release()
  let bindings = self.bindings()
  guard bindings.get(session) is Some(owner) else { return }
  bindings.remove(session)
  if !bindings.values().any(value => value == owner) {
    @conversation.remove_directory(self.workspace, owner)
  }
  self.save(bindings)
}
