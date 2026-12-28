// Where a conversation works: the registered workspace directory the engine
// runs in.

///|
/// Exact session-to-directory bindings learned from a host-owned source.
/// Unlike the persisted OpenSeek workspace registry,
/// these grants live only for this process and authorize only one session id;
/// a web client cannot turn an arbitrary workspace hint into filesystem access.
priv struct HostWorkspaceAuthorizations {
  lock : @async.Mutex
  paths : Map[String, @pathx.Absolute]
}

///|
let host_workspace_authorizations : HostWorkspaceAuthorizations = {
  lock: Mutex(),
  paths: Map([]),
}

///|
/// Replace `session`'s process-local authorization with one normalized absolute
/// directory. Invalid bindings remove the old grant instead of preserving a
/// stale cwd after the authoritative source stopped supplying one.
async fn HostWorkspaceAuthorizations::authorize(
  self : HostWorkspaceAuthorizations,
  session : String,
  workspace : String,
) -> Unit {
  let trimmed = workspace.trim().to_owned()
  let candidate = @pathx.Path(trimmed)
    .to_absolute()
    .map(path => path.normalize())
  self.lock.acquire()
  defer self.lock.release()
  if @session_store.safe_session_id(session) && candidate is Some(candidate) {
    self.paths[session] = candidate
  } else {
    self.paths.remove(session)
  }
}

///|
async fn HostWorkspaceAuthorizations::revoke(
  self : HostWorkspaceAuthorizations,
  session : String,
) -> Unit {
  self.lock.acquire()
  defer self.lock.release()
  self.paths.remove(session)
}

///|
/// Accept `hint` only when it is the exact normalized directory previously
/// authorized for `session`; the caller still applies relative-path and real
/// symlink containment before touching the filesystem.
async fn HostWorkspaceAuthorizations::resolve(
  self : HostWorkspaceAuthorizations,
  session : String,
  hint : @pathx.Absolute,
) -> @pathx.Path? {
  let normalized = hint.normalize()
  self.lock.acquire()
  defer self.lock.release()
  // The host path library owns equality: Windows drive/component case may
  // differ after a frontend URI roundtrip, while POSIX stays case-sensitive.
  if self.paths.get(session) is Some(stored) &&
    normalized.relative_to(root=stored) is Some(relative) &&
    relative.is_root() {
    Some(stored.to_path())
  } else {
    None
  }
}

///|
/// Record an exact workspace binding obtained by the native host from an
/// authoritative subsystem. This is intentionally not a client-facing op and
/// does not add the directory to OpenSeek's persisted workspace sidebar.
pub async fn authorize_host_workspace(
  session : String,
  workspace : String,
) -> Unit {
  host_workspace_authorizations.authorize(session, workspace)
}

///|
/// Remove a process-local workspace binding when its authoritative task is no
/// longer available.
pub async fn revoke_host_workspace(session : String) -> Unit {
  host_workspace_authorizations.revoke(session)
}

///|
/// Read only the exact process-local grant established by an authoritative
/// native subsystem. Unlike `resolve_in_workspace`, this does not let a safe
/// session id select any registered OpenSeek project; draft and turn mutation
/// endpoints use it to verify the cwd they previously authorized themselves.
/// `workspace` is a frontend resource URI path, decoded on its owning host.
pub async fn resolve_host_workspace_authorization(
  session : String,
  workspace : String,
) -> @pathx.Absolute? {
  let requested = @pathx.Absolute::parse_resource_path(workspace) catch {
    InvalidResourcePath => return None
  }
  guard host_workspace_authorizations.resolve(session, requested)
    is Some(authorized) else {
    return None
  }
  authorized.to_absolute()
}

///|
/// Resolve the actual working directory from the saved conversation.
/// Missing standalone folders and worktrees require explicit recovery.
pub async fn of_session(
  session : String,
  workspaces~ : @workspaces.Registry = Registry(),
) -> @pathx.Path? {
  guard @session_store.live_scope_of(session, workspaces~) is Some(scope) else {
    return None
  }
  if scope.standalone {
    scope.conversation_directory(session).map(dir => dir.to_path())
  } else {
    @worktree.tree_dir(scope.workspace, session).map(dir => dir.to_path())
  }
}

///|
/// The directory a conversation's engine runs in — the base for resolving a
/// relative transcript path to open. `None` when the id is unsafe, no home
/// directory is known, or a bound checkout is missing. A pure function of the
/// session id, so it answers even for a resumed conversation the frontend
/// loaded without a live `cwd`.
pub async fn session_cwd(
  session : String,
  workspaces~ : @workspaces.Registry = Registry(),
) -> @pathx.Absolute? {
  guard of_session(session, workspaces~) is Some(dir) else { return None }
  dir.to_absolute()
}

///|
/// The recorded task base for a conversation in an explicit workspace.
/// Host-authorized directories outside the project registry and conversations
/// without a recorded worktree base return `None`.
pub async fn session_review_base(
  session : String,
  workspace : @pathx.Absolute,
  workspaces~ : @workspaces.Registry = Registry(),
) -> String? {
  guard workspaces.registered_dir(workspace) is Some(workspace) else {
    return None
  }
  @worktree.tree_base(workspace, session)
}

///|
async fn canonical_dir(path : @pathx.Absolute) -> @pathx.Absolute {
  let resolved = @fs.realpath(path.0) catch { _ => return path.normalize() }
  @pathx.Path(resolved).to_absolute().unwrap_or(path).normalize()
}

///|
async fn same_directory(
  left : @pathx.Absolute,
  right : @pathx.Absolute,
) -> Bool {
  let left = canonical_dir(left)
  let right = canonical_dir(right)
  let relative = left.relative_to(root=right) catch { _ => return false }
  relative is Some(relative) && relative.is_root()
}

///|
/// Accept a session's own bound worktree checkout directory under a registered
/// workspace, mirroring standalone conversations that accept either the
/// workspace scope or the session's concrete directory.
async fn bound_worktree_dir(
  session : String,
  workspace : @pathx.Absolute,
  workspaces~ : @workspaces.Registry,
) -> @pathx.Path? {
  let canonical = canonical_dir(workspace)
  let mut best : @pathx.Absolute? = None
  for registered in workspaces.registered() {
    let inside = (canonical.relative_to(root=registered) catch { _ => None })
      is Some(_)
    guard inside else { continue }
    if best is Some(current) && current.0.length() >= registered.0.length() {
      continue
    }
    best = Some(registered)
  }
  guard best is Some(project) else { return None }
  guard @worktree.tree_dir(project, session) is Some(bound) else { return None }
  guard same_directory(bound, canonical) else { return None }
  Some(bound.to_path())
}

///|
/// Resolve a workspace-relative `relative` against the session's workspace
/// directory, returning the absolute path or `None` when the session id is
/// unsafe or `relative` would escape the workspace. Before a session record
/// exists, the host resolves an explicit project or a standalone binding.
/// The standalone group path itself never becomes the root for file access.
pub async fn resolve_in_workspace(
  session : String,
  relative : String,
  workspace? : String,
  workspaces~ : @workspaces.Registry = Registry(),
) -> @pathx.Absolute? {
  let root = if workspace is Some(workspace) {
    let workspace = @pathx.Absolute::parse_resource_path(workspace) catch {
      InvalidResourcePath => return None
    }
    if @session_store.conversation_scope(workspaces) is Some(scope) &&
      scope.workspace.contains(workspace) {
      guard scope.conversation_directory(session) is Some(dir) &&
        (workspace == scope.workspace || workspace == dir) else {
        return None
      }
      Some(dir.to_path())
    } else if workspaces.registered_dir(workspace) is Some(dir) {
      // A session bound to a worktree still roots in that checkout.
      @worktree.tree_dir(dir, session).map(root => root.to_path())
    } else if bound_worktree_dir(session, workspace, workspaces~) is Some(dir) {
      Some(dir)
    } else {
      // Process-local cwd authorized by a host-owned subsystem.
      host_workspace_authorizations.resolve(session, workspace)
    }
  } else {
    of_session(session, workspaces~)
  }
  guard root is Some(root) else { return None }
  guard root.to_absolute() is Some(root) else { return None }
  // The protocol supplies text. Reject a complete absolute spelling before
  // classifying the remainder as workspace-relative host state.
  guard @pathx.Path(relative).to_relative() is Some(relative) else {
    return None
  }
  guard contained_path(root, relative.normalize()) is Some(resolved) else {
    return None
  }
  // The lexical containment above stops `..` traversal but not a symlink inside
  // the workspace pointing outside it; reject one whose real target escapes.
  guard real_contains(root, resolved) else { return None }
  Some(resolved)
}

///|
/// Whether `path`'s real location — following symlinks — is `boundary` or lives
/// under it. The lexical `contained_path` / `Absolute::contains` checks resolve
/// `..` but not symlinks, so a link inside the boundary can still point out;
/// this canonicalizes both ends and re-checks. When either cannot be resolved —
/// most often the target does not exist, so there is no symlink to follow and
/// no file to leak — it trusts the lexical result already established.
async fn real_contains(
  boundary : @pathx.Absolute,
  path : @pathx.Absolute,
) -> Bool {
  let real_boundary = @fs.realpath(boundary.0) catch { _ => return true }
  let real_path = @fs.realpath(path.0) catch { _ => return true }
  guard @pathx.Path(real_boundary).to_absolute() is Some(real_boundary) else {
    return true
  }
  guard @pathx.Path(real_path).to_absolute() is Some(real_path) else {
    return true
  }
  real_boundary.contains(real_path)
}

///|
/// The workspace directory an absolute `path` belongs to: the deepest
/// registered workspace containing it (the nested-roots convention language
/// clients use — VS Code's `getWorkspaceFolder` picks the innermost folder).
/// `None` for a relative path or anything outside every registered
/// workspace, which ops routed by path alone must refuse.
pub async fn attached_workspace_dir(
  path : @pathx.Absolute,
  workspaces~ : @workspaces.Registry = Registry(),
) -> @pathx.Absolute? {
  // LSP/navigation paths may contain `.` or `..`. Clean them with the host's
  // filesystem rules before selecting the deepest workspace or worktree, so
  // equivalent spellings are classified by their actual lexical location.
  guard path.to_path().normalize().to_absolute() is Some(resolved_absolute) else {
    return None
  }
  let mut best : @pathx.Absolute? = None
  for workspace in workspaces.registered() {
    guard workspace.contains(resolved_absolute) else { continue }
    if best is Some(current) && current.0.length() >= workspace.0.length() {
      continue
    }
    best = Some(workspace)
  }
  guard best is Some(workspace) else { return None }
  // A path under a registered worktree belongs to that checkout, not the
  // workspace root: language ops routed by path alone must answer from the
  // worktree's own tree. An unregistered `.worktrees` path (a worker
  // slice) keeps resolving to the workspace root.
  let dir = @worktree.owner_dir(workspace, resolved_absolute)
  // Reject an absolute path whose real target — following symlinks — escapes
  // the owning directory; the lexical containment above does not follow links.
  guard real_contains(dir, resolved_absolute) else { return None }
  Some(dir)
}

///|
/// Join `relative` onto `root` and return the absolute result only while it
/// stays within `root`. An absolute or `..`-laden `relative` that climbs out
/// of `root` yields `None`. Pure and root-relative, so the containment rule is
/// unit-testable without a real workspace.
fn contained_path(
  root : @pathx.Absolute,
  relative : @pathx.Relative,
) -> @pathx.Absolute? {
  guard relative.to_path().to_absolute() is None else { return None }
  let resolved = root.join(relative).normalize()
  guard root.contains(resolved) else { return None }
  Some(resolved)
}

// Tests for the pure open-target rule. The full `of_session` chain depends on
// the registry and on what is on disk, and is covered by the live app.

///|
/// The containment rule the FS bridge ops rely on: in-tree relatives resolve
/// against the root, while anything climbing out — `..` segments or an
/// absolute path — is rejected. This is the security boundary for browsing a
/// conversation's workspace from the webview, so pin it directly.
test "contained_path keeps in-tree relatives and rejects escapes" {
  guard @pathx.Path("/home/u/OpenSeek/sess").to_absolute() is Some(root) else {
    fail("expected an absolute workspace fixture")
  }
  guard contained_path(root, @pathx.Relative::root()) is Some(root_path) &&
    contained_path(root, Relative("src/main.mbt")) is Some(file_path) &&
    contained_path(root, Relative("./a/../b")) is Some(normalized) else {
    fail("expected contained fixture paths")
  }
  assert_eq(root_path.0, "/home/u/OpenSeek/sess")
  assert_eq(file_path.0, "/home/u/OpenSeek/sess/src/main.mbt")
  assert_eq(normalized.0, "/home/u/OpenSeek/sess/b")
  assert_true(contained_path(root, Relative("..")) is None)
  assert_true(contained_path(root, Relative("../sibling")) is None)
  assert_true(contained_path(root, Relative("../../etc/passwd")) is None)
  assert_true(contained_path(root, Relative("/etc/passwd")) is None)
  assert_true(contained_path(root, Relative("src/../../escape")) is None)
}

///|
/// The symlink half of the trust boundary: `contained_path` is purely lexical,
/// so a link *inside* the workspace pointing *outside* it passes that check;
/// `real_contains` follows the link and rejects it. A real in-tree file passes,
/// and a path that does not exist has no link to follow so it is trusted.
async test "real_contains rejects a symlink escaping the boundary" {
  let root = @fs.tmpdir(prefix="openseek-boundary-")
  let outside = @fs.tmpdir(prefix="openseek-outside-")
  // A real file inside the boundary, and a symlink inside the boundary that
  // points at a file outside it (the escape the lexical check misses).
  let inside = "\{root}/inside.txt"
  @fs.write_text(inside, "x", create_mode=CreateOrTruncate)
  let secret = "\{outside}/secret.txt"
  @fs.write_text(secret, "s", create_mode=CreateOrTruncate)
  let link = "\{root}/link.txt"
  @fs.symlink(target=secret, link)
  guard @pathx.Path(root).to_absolute() is Some(root_path) &&
    @pathx.Path(inside).to_absolute() is Some(inside_path) &&
    @pathx.Path("\{root}/missing.txt").to_absolute() is Some(missing_path) &&
    @pathx.Path(link).to_absolute() is Some(link_path) else {
    fail("expected absolute temporary paths")
  }
  // Capture the verdicts, then clean up before asserting — `@fs.rmdir` is
  // async so it cannot run in a `defer`, and a failed assertion must not leak
  // the temp trees.
  let inside_ok = real_contains(root_path, inside_path)
  // A path that does not exist is trusted: no link to follow, no file to leak.
  let missing_ok = real_contains(root_path, missing_path)
  let link_escapes = real_contains(root_path, link_path)
  @fs.remove(root, recursive=true) catch {
    _ => ()
  }
  @fs.remove(outside, recursive=true) catch {
    _ => ()
  }
  assert_true(inside_ok)
  assert_true(missing_ok)
  assert_false(link_escapes)
}
