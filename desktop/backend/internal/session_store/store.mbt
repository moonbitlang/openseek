// Where a conversation's durable record lives. Every store the desktop can
// reach — the conversation store and one `.openseek` per attached workspace —
// has the engine CLI's own layout: live records under `sessions/<id>`, archived
// ones under `archived/sessions/<id>`, and records condemned by a committed
// deletion under `archived/deleting/<id>`.
//
// Nothing here moves a record or decides policy; it answers where things are.
// A session id alone says nothing about which store owns it, so every lookup
// searches the stores rather than trusting a request hint.

///|
/// Debug is what the host boundary logs: proton renders a failed handler's
/// error through `Repr`, which prints only an opaque `<...: ...>` placeholder
/// for types without it — swallowing the one string that says what failed.
#derive(Debug)
pub suberror StoreError {
  StoreError(String)
}

///|
impl Show for StoreError with fn output(self, logger) {
  match self {
    StoreError(message) => logger.write_string(message)
  }
}

///|
const ArchivedDirName = "archived"

///|
/// Records rename here before physical removal, keeping the move
/// same-filesystem. The rename is permanent deletion's commit point:
/// everything under this directory is condemned by definition, so an
/// interrupted removal needs no recovery protocol — the next sweep simply
/// erases whatever it finds.
const DeletingDirName = "deleting"

///|
/// One store's archived twin, itself a store in the engine's layout — which is
/// what makes listing archived conversations one more `sessions list`.
pub fn archived_root(root : @pathx.Absolute) -> @pathx.Absolute {
  root.join(ArchivedDirName).normalize()
}

///|
/// Where a committed deletion parks records until a sweep erases them.
pub fn deleting_root(root : @pathx.Absolute) -> @pathx.Absolute {
  archived_root(root).join(DeletingDirName)
}

///|
/// Every store that can own a session id.
/// Correlation and stale-client defenses must search all of them: request
/// hints are optional and cannot be trusted to identify where an existing
/// record lives.
pub async fn known_roots(
  workspaces~ : @workspaces.Registry,
) -> Array[@pathx.Absolute] {
  scopes(workspaces~).map(scope => scope.root)
}

///|
/// Whether a session id can serve as a single path component under a store or
/// the workspace root. Path separators and dot segments could escape the root.
pub fn safe_session_id(session : String) -> Bool {
  !session.is_empty() &&
  session != "." &&
  session != ".." &&
  !session.contains("/") &&
  !session.contains("\\")
}

///|
/// Whether a session record directory is at `record`. A record that is not
/// there is `false`; a probe that could not look — permission, I/O, a
/// symlink loop — raises, because "no store holds this conversation" is an
/// answer callers act on: they refuse the run, skip its worktree, or treat
/// the id as free to start a second history.
async fn record_present(record : @pathx.Absolute) -> Bool {
  @fsx.is_dir(record.to_path()) catch {
    error =>
      raise StoreError(
        "could not inspect the session record at \{record}: \{error}",
      )
  }
}

///|
/// The registered workspace owning `session`, found by where the session's
/// durable record lives (`<workspace>/.openseek/sessions/<id>`). The record's
/// location is the mapping — there is no separate index to fall out of date.
/// `None` when no attached workspace holds the record; raises when a store
/// could not be inspected, since the stores after it cannot settle whether
/// the unreadable one holds the record.
pub async fn workspace_of(
  session : String,
  workspaces~ : @workspaces.Registry,
) -> @pathx.Absolute? {
  guard safe_session_id(session) else { return None }
  for workspace in workspaces.registered() {
    let record = @workspaces.store_root(workspace)
      .join("sessions")
      .join(session)
    if record_present(record) {
      return Some(workspace)
    }
  }
  None
}

///|
/// Resolve history independently of whether the working directory still exists.
pub async fn root_of(
  session : String,
  workspaces~ : @workspaces.Registry,
) -> @pathx.Absolute? {
  live_root_of(session, workspaces~)
}

///|
/// One history store. The standalone group's workspace token identifies the
/// group in session requests. It never grants access to the whole directory.
pub struct Scope {
  root : @pathx.Absolute
  workspace : @pathx.Absolute
  standalone : Bool
}

///|
fn project_scope(workspace : @pathx.Absolute) -> Scope {
  { root: @workspaces.store_root(workspace), workspace, standalone: false, }
}

///|
pub fn conversation_scope(workspaces : @workspaces.Registry) -> Scope? raise {
  guard workspaces.global_store_root() is Some(global) else { return None }
  let root = global.join("conversation")
  Some({ root, workspace: root.join("workspaces"), standalone: true, })
}

///|
pub async fn scopes(workspaces~ : @workspaces.Registry) -> Array[Scope] {
  let result = workspaces.registered().map(project_scope)
  if conversation_scope(workspaces) is Some(scope) {
    result.push(scope)
  }
  result
}

///|
pub async fn Scope::for_workspace(
  workspace : String,
  workspaces~ : @workspaces.Registry,
) -> Scope {
  let path = @pathx.Absolute::parse_resource_path(workspace)
  if conversation_scope(workspaces) is Some(scope) && path == scope.workspace {
    return scope
  }
  guard workspaces.registered_dir(path) is Some(registered) else {
    raise StoreError("\{workspace} is not a registered workspace")
  }
  project_scope(registered)
}

///|
/// The store root whose archived `sessions/<id>` holds this conversation's
/// durable record.
pub async fn archived_root_of(
  session : String,
  workspaces~ : @workspaces.Registry,
) -> @pathx.Absolute? {
  guard safe_session_id(session) else { return None }
  for root in known_roots(workspaces~) {
    if record_present(archived_root(root).join("sessions").join(session)) {
      return Some(root)
    }
  }
  None
}

///|
/// Host tools address an existing session by ID. Refuse ambiguity before
/// delivery instead of choosing a project by its order in the sidebar.
pub async fn unique_live_scope(
  session : String,
  workspaces~ : @workspaces.Registry,
) -> Scope {
  guard safe_session_id(session) else { raise StoreError("invalid session id") }
  let mut found = None
  for scope in scopes(workspaces~) {
    if record_present(scope.root.join("sessions").join(session)) {
      guard found is None else {
        raise StoreError("multiple workspaces hold this conversation")
      }
      found = Some(scope)
    }
  }
  guard found is Some(scope) else {
    raise StoreError("no saved conversation for this session")
  }
  scope
}

///|
/// The store root whose live `sessions/<id>` holds this conversation's
/// durable record, searched like `archived_root_of`. Archive must find the
/// record where it actually lives: a stale client can name a conversation long
/// after its workspace detached, and the session id alone says nothing about
/// which store owns it.
pub async fn live_root_of(
  session : String,
  workspaces~ : @workspaces.Registry,
) -> @pathx.Absolute? {
  live_scope_of(session, workspaces~).map(scope => scope.root)
}

///|
pub async fn live_scope_of(
  session : String,
  workspaces~ : @workspaces.Registry,
) -> Scope? {
  guard safe_session_id(session) else { return None }
  for scope in scopes(workspaces~) {
    if record_present(scope.root.join("sessions").join(session)) {
      return Some(scope)
    }
  }
  None
}

///|
pub async fn ensure_not_archived(
  session : String,
  workspaces~ : @workspaces.Registry,
) -> Unit {
  if archived_root_of(session, workspaces~) is Some(_) {
    raise StoreError("session is archived; unarchive it first")
  }
}

///|
fn parent_session(session : String) -> String? {
  if @wire.split_child_session_id(session) is Some((parent, _)) {
    Some(parent)
  } else {
    @desktop_protocol.split_side_chat_id(session)
  }
}

///|
/// Whether `candidate` is a record descended from `ancestor`: a sub-run
/// transcript or a side chat, or one of theirs. Walk the structural `-sr-N`
/// and `-sc-N` suffixes instead of matching a textual prefix: a user-chosen
/// id such as `chat-sr-not-an-ordinal` must remain unrelated.
fn is_descendant(candidate : String, ancestor : String) -> Bool {
  let mut current = candidate
  for ;; {
    guard parent_session(current) is Some(parent) else { return false }
    if parent == ancestor {
      return true
    }
    current = parent
  }
}

///|
/// The parent plus every descendant record present beside it in one live or
/// archived store. Session records are flat sibling directories even though
/// the sidebar presents them as a tree.
pub async fn family_in(
  store : @pathx.Absolute,
  session : String,
) -> Array[String] {
  let sessions_dir = store.join("sessions")
  let entries = @fs.readdir(sessions_dir.to_string(), sort=true) catch {
    error => raise StoreError("could not list session records: \{error}")
  }
  let family : Array[String] = [session]
  for candidate in entries {
    if candidate != session &&
      is_descendant(candidate, session) &&
      record_present(sessions_dir.join(candidate)) {
      family.push(candidate)
    }
  }
  family
}

// Tests for the pure session-id rules the store layout depends on. The
// lookups themselves need real stores on disk and are covered where the
// archive ops are.

///|
test "sub-run descent follows the structural suffix, not a text prefix" {
  assert_true(is_descendant("chat-sr-1", "chat"))
  assert_true(is_descendant("chat-sr-1-sr-2", "chat"))
  assert_false(is_descendant("chat-sr-not-an-ordinal", "chat"))
  assert_false(is_descendant("chat", "chat"))
  assert_false(is_descendant("other-sr-1", "chat"))
}

///|
test "a side chat and its sub-runs belong to the conversation beside them" {
  assert_true(is_descendant("chat-sc-0a1b2c3d", "chat"))
  assert_true(is_descendant("chat-sc-0a1b2c3d-sr-2", "chat"))
  assert_true(is_descendant("chat-sr-1-sc-0a1b2c3d", "chat"))
  assert_false(is_descendant("chat-sc-not-an-ordinal", "chat"))
  assert_false(is_descendant("chat-sc-1", "chat"))
  assert_false(is_descendant("other-sc-0a1b2c3d", "chat"))
}
