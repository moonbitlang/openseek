// The workspace registry: project directories attached to the desktop — the
// ones the user picked, plus the default workspace a first launch attaches on
// their behalf. A workspace conversation runs in the project itself and keeps
// its durable sessions inside it (`<workspace>/.openseek` — the engine CLI's
// own relative default), so the desktop and a TUI launched in that directory
// resume each other's conversations. The registry only remembers which
// directories are attached; the session files themselves say which workspace
// owns which conversation.

///|
/// Debug is what the host boundary logs: proton renders a failed handler's
/// error through `Repr`, which prints only an opaque `<...: ...>` placeholder
/// for types without it — swallowing the one string that says what failed.
#derive(Debug)
pub suberror WorkspaceError {
  WorkspaceError(String)
}

///|
impl Show for WorkspaceError with fn output(self, logger) {
  match self {
    WorkspaceError(message) => logger.write_string(message)
  }
}

///|
const WorkspacesFile = "workspaces.json"

///|
/// Registry reads and read-modify-write mutations share one process-wide
/// lock. Remote requests run in independent tasks; without this serialization
/// two concurrent add/remove operations can both read the same old list and
/// let the later write silently erase the earlier one.
///
/// It orders this process only. The registry is shared with every other host
/// process under the same session root — a second window host, a headless
/// server — so each mutation also holds `lock_registry_file` across its read
/// and its write. Reads take neither across processes: the save is atomic, so
/// a reader sees one complete version or the other.
let workspace_registry_lock : @async.Mutex = Mutex()

///|
/// The registry file: `<global session root>/workspaces.json`. That root
/// holds no conversations of its own — every durable record lives in the
/// store of the workspace this file registers.
fn Registry::workspaces_file(
  self : Registry,
) -> @pathx.Absolute? raise WorkspaceError {
  self.global_store_root().map(root => root.join(WorkspacesFile))
}

///|
/// The cross-process half of a registry mutation, taken after
/// `self.lock` and before the registry is read: a list read
/// before another process released this lock is exactly the stale snapshot
/// whose write-back would erase that process's entry. Unlike a read, which
/// finds no workspaces where there is no session root to hold a registry, a
/// mutation with nowhere to persist has to say so rather than succeed against
/// nothing.
async fn Registry::lock_registry_file(self : Registry) -> @fsx.FileLock {
  guard self.workspaces_file() is Some(file) else {
    raise WorkspaceError("cannot determine a session root: HOME is unavailable")
  }
  @fsx.FileLock::acquire(file.to_path()) catch {
    error => raise WorkspaceError("could not lock the workspace list: \{error}")
  }
}

///|
/// The canonical (symlink-resolved) spelling of a workspace directory — the
/// registry's one identity per project, so `/tmp/x` and `/private/tmp/x`
/// cannot register as two workspaces holding separate watcher, diagnostics,
/// and session state, and every path the registry hands out matches the
/// canonical paths tools like moonc report. Falls back to the lexical
/// spelling when resolution fails (the directory vanished), keeping a dead
/// entry addressable for removal.
async fn canonical_path(dir : @pathx.Absolute) -> @pathx.Absolute {
  let resolved = @fs.realpath(dir.0) catch { _ => return dir }
  @pathx.Path(resolved).to_absolute().unwrap_or(dir)
}

///|
/// Everything the registry file holds. `initialized` records that the
/// registry has already been through its one-time setup — attaching the
/// default workspace. Keeping it inside the same file, rather than in a
/// marker of its own, means every add or remove rewrites it along with the
/// list, so neither half can drift and a detached default workspace can
/// never be resurrected by the next launch.
priv struct RegistryData {
  workspaces : Array[@pathx.Absolute]
  github : Map[String, String]
  initialized : Bool
}

///|
impl FromJson for RegistryData with fn from_json(json, path) {
  guard json is Object(fields) else {
    raise JsonDecodeError((path, "expected a JSON object"))
  }
  guard fields.get("workspaces") is Some(Array(items)) else {
    raise JsonDecodeError((path, "expected a workspaces array"))
  }
  let workspaces = []
  for item in items {
    guard item is String(value) && !value.is_empty() else { continue }
    // Ignore edited relative or incomplete paths as in older registries.
    if @pathx.Path(value).to_absolute() is Some(dir) {
      workspaces.push(dir)
    }
  }
  let github = match fields.get("github") {
    None => {}
    Some(value) => @json.from_json(value, path=path.add_key("github"))
  }
  // Registries written before default workspaces have no initialization marker.
  { workspaces, github, initialized: fields.get("initialized") is Some(True), }
}

///|
impl ToJson for RegistryData with fn to_json(self) {
  let fields : Map[String, Json] = {
    "workspaces": Json(self.workspaces.map(path => path.0)),
    "initialized": Json(self.initialized),
  }
  if !self.github.is_empty() {
    fields["github"] = ToJson::to_json(self.github)
  }
  Json::object(fields)
}

///|
fn RegistryData::project(
  self : RegistryData,
  path : @pathx.Absolute,
) -> @protocol.Project raise {
  let id = path.resource_path()
  let name = self.github
    .get(path.0)
    .unwrap_or_else(() => {
      let label = path.to_path().basename()
      if label.is_empty() {
        id
      } else {
        label.to_owned()
      }
    })
  { id: ProjectId(id), name, }
}

///|
fn RegistryData::catalog(self : RegistryData) -> Array[@protocol.Project] raise {
  self.workspaces.map(path => self.project(path))
}

///|
pub async fn Registry::catalog(self : Registry) -> Array[@protocol.Project] {
  self.lock.acquire()
  defer self.lock.release()
  self.read_registry_unlocked().catalog()
}

///|
/// The registry contents. Only a registry that is not there reads as "no
/// workspaces, not initialized" — the state a first launch sees. A registry
/// that cannot be read, or that reads but is not the object this host writes,
/// raises instead: every mutation is a read-modify-write over this result,
/// so reading a failure as empty would let the next attach or detach save a
/// list holding none of the user's workspaces, and reading it as
/// uninitialized would attach the default workspace a second time. Entries
/// canonicalize on read, so a registry written before symlink resolution (or
/// edited by hand) collapses aliases of one physical directory into its
/// first spelling.
async fn Registry::read_registry_unlocked(self : Registry) -> RegistryData {
  let uninitialized : RegistryData = {
    workspaces: [],
    github: {},
    initialized: false,
  }
  guard self.workspaces_file() is Some(file) else { return uninitialized }
  let text = @fsx.read_text(file.to_path()) catch {
    @os_error.OsError(NotFound | NotDirectory, ..) => return uninitialized
    error =>
      raise WorkspaceError(
        "could not read the workspace list at \{file}: \{error}",
      )
  }
  let snapshot : RegistryData = @json.from_json(@json.parse(text)) catch {
    error =>
      raise WorkspaceError(
        "the workspace list at \{file} is malformed: \{error}",
      )
  }
  let paths = []
  for path in snapshot.workspaces {
    let canonical = canonical_path(path)
    if !paths.contains(canonical) {
      paths.push(canonical)
    }
  }
  { ..snapshot, workspaces: paths, }
}

///|
pub async fn Registry::registered(self : Registry) -> Array[@pathx.Absolute] {
  self.lock.acquire()
  defer self.lock.release()
  self.read_registry_unlocked().workspaces
}

///|
/// Save the registry. Atomic, so the readers that take no lock — another host
/// process, the next launch after a crash — never observe a truncated list
/// and read it as "no workspaces attached".
async fn Registry::write_registry(
  self : Registry,
  registry : RegistryData,
) -> Unit {
  guard self.global_store_root() is Some(root) else {
    raise WorkspaceError("cannot determine a session root: HOME is unavailable")
  }
  @fsx.ensure_dir(root.to_path()) catch {
    error => raise WorkspaceError("could not create \{root}: \{error}")
  }
  @openseek/atomic_file.write_text_atomic(
    root.join(WorkspacesFile).to_string(),
    ToJson::to_json(registry).stringify(indent=2),
  ) catch {
    error => raise WorkspaceError("could not save the workspace list: \{error}")
  }
}

///|
/// `@fsx.is_dir` for a directory the registry is about to rely on, with a
/// failed probe reported as this package's error. "Is not a directory" is an
/// answer about the path; a probe that could not look has no answer to give.
async fn inspected_is_dir(path : @pathx.Path) -> Bool {
  @fsx.is_dir(path) catch {
    error => raise WorkspaceError("could not inspect \{path}: \{error}")
  }
}

///|
const WorkspaceDirName = "OpenSeek"

///|
/// The workspace a fresh install starts in: an `OpenSeek` folder inside the
/// user's Documents directory. The agent's output is user-facing work, not
/// app data, so it belongs where the user already looks for files. Where
/// Documents is comes from the platform (`@userdirs.documents_dir`); when
/// that folder does not exist (headless machines, say), the folder lives
/// directly under the home directory. A Documents folder that cannot be
/// inspected is not a missing one: it raises rather than quietly moving the
/// default workspace to a second location.
async fn Registry::default_workspace_dir(self : Registry) -> @pathx.Path? {
  guard self.home_dir() is Some(home) else { return None }
  let documents = match self.documents_dir {
    Some(dir) => Some(dir)
    None => @userdirs.documents_dir()
  }
  let parent : @pathx.Path = if documents is Some(documents) &&
    inspected_is_dir(documents) {
    documents
  } else {
    home
  }
  Some(parent.join(WorkspaceDirName).normalize())
}

///|
/// The default workspace's canonical path, when it is attached right now.
/// `None` when the platform cannot name it, or when the user has detached it
/// since — a decision every later launch respects.
pub async fn Registry::default_workspace(self : Registry) -> @pathx.Absolute? {
  guard self.default_workspace_dir() is Some(dir) &&
    dir.to_absolute() is Some(dir) else {
    return None
  }
  let canonical = canonical_path(dir)
  guard self.registered().contains(canonical) else { return None }
  Some(canonical)
}

///|
/// One-time registry setup: attach the default workspace
/// (`<Documents>/OpenSeek`, created when it is not there yet) so a fresh
/// install has somewhere to work, and record that this ran. Returns the
/// attached directory, or `None` when the registry has already been
/// initialized — the user may have detached the default workspace since, and
/// that decision outlives every later launch.
///
/// The host calls this before it serves any client, so the first
/// `workspace.list` a page sees already carries the default. There is
/// deliberately no commit broadcast: nothing is connected yet to receive one.
pub async fn Registry::initialize(self : Registry) -> @pathx.Absolute? {
  self.lock.acquire()
  defer self.lock.release()
  let shared = self.lock_registry_file()
  defer shared.release()
  let registry = self.read_registry_unlocked()
  guard !registry.initialized else { return None }
  guard self.default_workspace_dir() is Some(dir) &&
    dir.to_absolute() is Some(dir) else {
    raise WorkspaceError("cannot determine the default workspace directory")
  }
  @fsx.ensure_dir(dir.to_path()) catch {
    error => raise WorkspaceError("could not create \{dir.0}: \{error}")
  }
  let canonical = canonical_path(dir)
  // Best-effort, exactly as `add_workspace` does it: the default workspace
  // is rarely a repository, but a user who initialized one there still gets
  // the in-project store kept out of `git status`.
  exclude_from_git(canonical, ".openseek")
  let paths = registry.workspaces
  if !paths.contains(canonical) {
    paths.push(canonical)
  }
  // The marker and the list commit together. A crash before this write
  // leaves the registry uninitialized, so the next launch simply repeats the
  // whole idempotent step.
  @async.protect_from_cancel(() => {
    self.write_registry({ ..registry, workspaces: paths, initialized: true, })
  })
  Some(canonical)
}

///|
/// Register `path` and return its canonical project. The path must
/// name an existing directory; `~` expands to the home directory. Registering
/// an already-registered directory is a no-op. A git repository gets the
/// in-project session store added to `.git/info/exclude`, so attaching a
/// project never dirties its status.
pub async fn Registry::add(
  self : Registry,
  path : String,
  on_committed : (Array[@protocol.Project]) -> Unit,
  github? : String,
) -> @protocol.Project {
  // A real directory pick never contains control characters. A NUL-padded
  // dialog buffer once slipped through the is_dir check below — C-level
  // filesystem calls truncate at the first NUL while the MoonBit string
  // keeps the rest — and poisoned the registry, so refuse them outright.
  guard !path.any(ch => ch.is_control()) else {
    raise WorkspaceError("workspace path contains control characters")
  }
  let dir = self.expanded_path(path)
  guard inspected_is_dir(dir.to_path()) else {
    raise WorkspaceError("\{dir.0} is not a directory")
  }
  // A worktree is not a workspace: registering a linked checkout would root
  // stores and language ops at a directory that can vanish with the
  // worktree. Non-git directories and repository subdirectories stay
  // attachable.
  if @gitx.is_linked_worktree(dir) {
    raise WorkspaceError(
      "\{dir.0} is a linked git worktree; attach the main checkout instead",
    )
  }
  let canonical = canonical_path(dir)
  // Best-effort ancillary work is deliberately before the durable commit:
  // cancellation here changes no registry state and needs no invalidation.
  exclude_from_git(dir, ".openseek")
  self.lock.acquire()
  defer self.lock.release()
  let shared = self.lock_registry_file()
  defer shared.release()
  let registry = self.read_registry_unlocked()
  let paths = registry.workspaces
  // The write and broadcast callback are one finite, cancellation-shielded
  // linearization point while the lock is held. Once disk changes, every
  // client is therefore notified in that same total order even if the
  // requester disconnects before its RPC response.
  @async.protect_from_cancel(() => {
    let added = !paths.contains(canonical)
    if added {
      paths.push(canonical)
      if github is Some(repo) {
        registry.github[canonical.0] = repo
      }
    }
    let catalog = registry.catalog()
    if added {
      self.write_registry(registry)
    }
    on_committed(catalog)
  })
  registry.project(canonical)
}

///|
/// Drop `path` from the registry and return the updated list. Only the
/// registry entry goes away — the directory and any sessions inside it are
/// untouched, so re-adding the workspace brings its conversations back.
pub async fn Registry::remove(
  self : Registry,
  path : String,
  on_committed : (Array[@protocol.Project]) -> Unit,
) -> Array[@protocol.Project] {
  let target = canonical_path(self.expanded_path(path))
  self.lock.acquire()
  defer self.lock.release()
  let shared = self.lock_registry_file()
  defer shared.release()
  let registry = self.read_registry_unlocked()
  let next = {
    ..registry,
    workspaces: registry.workspaces.filter(p => p != target),
  }
  let projects = next.catalog()
  @async.protect_from_cancel(() => {
    // `initialized` is rewritten untouched: detaching the default workspace
    // is a decision, not a reset, so the next launch must not attach it
    // again.
    self.write_registry(next)
    on_committed(projects)
  })
  projects
}

///|
fn reorder_paths(
  current : Array[@pathx.Absolute],
  requested : Array[@pathx.Absolute],
) -> Array[@pathx.Absolute] {
  let next : Array[@pathx.Absolute] = []
  for path in requested {
    if current.contains(path) && !next.contains(path) {
      next.push(path)
    }
  }
  for path in current {
    if !next.contains(path) {
      next.push(path)
    }
  }
  next
}

///|
/// Reorder already-registered workspaces without adding or removing entries.
/// Unregistered entries in `order` are ignored, duplicates keep their first
/// occurrence, and registered workspaces omitted from `order` stay at the tail
/// in their existing relative order so a stale client never resurrects a
/// detached directory or erases a concurrently attached one.
pub async fn Registry::reorder(
  self : Registry,
  order : Array[String],
  on_committed : (Array[@protocol.Project]) -> Unit,
) -> Array[@protocol.Project] {
  let requested : Array[@pathx.Absolute] = []
  for path in order {
    guard !path.any(ch => ch.is_control()) else {
      raise WorkspaceError("workspace path contains control characters")
    }
    let canonical = canonical_path(self.expanded_path(path))
    if !requested.contains(canonical) {
      requested.push(canonical)
    }
  }
  self.lock.acquire()
  defer self.lock.release()
  let shared = self.lock_registry_file()
  defer shared.release()
  let registry = self.read_registry_unlocked()
  let next = {
    ..registry,
    workspaces: reorder_paths(registry.workspaces, requested),
  }
  let projects = next.catalog()
  @async.protect_from_cancel(() => {
    if next.workspaces != registry.workspaces {
      self.write_registry(next)
    }
    on_committed(projects)
  })
  projects
}

///|
/// Expand and absolutize a user-supplied workspace path: `~` becomes the home
/// directory, a relative path resolves against the process cwd.
pub fn Registry::expanded_path(
  self : Registry,
  path : String,
) -> @pathx.Absolute raise WorkspaceError {
  let trimmed = path.trim().to_owned()
  guard !trimmed.is_empty() else {
    raise WorkspaceError("workspace path must not be empty")
  }
  let expanded : @pathx.Path = if trimmed == "~" {
    guard self.home_dir() is Some(home) else {
      raise WorkspaceError("no home directory to expand ~ against")
    }
    home
  } else if trimmed is ['~', '/', .. rest] {
    guard self.home_dir() is Some(home) else {
      raise WorkspaceError("no home directory to expand ~ against")
    }
    home.join(rest.to_owned())
  } else {
    Path(trimmed)
  }
  // `resolve` establishes the absolute-path guarantee; normalization keeps
  // that classification while cleaning the final workspace spelling.
  expanded.resolve().normalize() catch {
    CurrentDirectoryUnavailable =>
      raise WorkspaceError(
        "could not resolve workspace path: current directory is unavailable",
      )
  }
}

///|
/// A client-supplied workspace path, accepted only when it is registered:
/// op payloads may name a workspace, but the registry — host state — decides
/// which directories the webview may reach. The hint canonicalizes before
/// the comparison, so a client still holding an attach-time symlink spelling
/// keeps matching the registry's physical one.
pub async fn Registry::registered_dir(
  self : Registry,
  path : @pathx.Absolute,
) -> @pathx.Absolute? {
  let canonical = canonical_path(path)
  if self.registered().contains(canonical) {
    Some(canonical)
  } else {
    None
  }
}

///|
pub using @gitx {exclude_from_git}

///|
/// A workspace's durable session store: the engine CLI's relative default
/// (`.openseek`) inside the project.
pub fn store_root(workspace : @pathx.Absolute) -> @pathx.Absolute {
  workspace.join(".openseek").normalize()
}

// Tests for the workspace registry's pure pieces: user-path expansion and
// the in-project session-store layout. The registry file itself and the
// session→workspace probe depend on the filesystem and are covered by the
// live app.

///|
/// Both spellings of one physical directory canonicalize to the same
/// identity, and a vanished directory keeps its lexical spelling so a dead
/// registry entry stays removable.
async test "workspace identity follows symlinks and survives deletion" {
  let dir = @fs.tmpdir(prefix="openseek-workspace-canon-")
  let real = @pathx.Path(dir).join("real")
  @fs.mkdir(real.to_string())
  let link = @pathx.Path(dir).join("link")
  @fs.symlink(link.to_string(), target=real.to_string())
  let missing = @pathx.Path(dir).join("missing")
  guard real.to_absolute() is Some(real_path) &&
    link.to_absolute() is Some(link_path) &&
    missing.to_absolute() is Some(missing_path) else {
    fail("expected absolute temporary workspace paths")
  }
  let canonical = canonical_path(real_path)
  let linked = canonical_path(link_path)
  let vanished = canonical_path(missing_path)
  @fs.remove(dir, recursive=true) catch {
    _ => ()
  }
  assert_eq(linked, canonical)
  assert_eq(vanished.0, missing.to_string())
}

///|
/// Index a host-created task folder for session discovery. This is a plain
/// directory, so no Git project or worktree checks apply.
pub async fn Registry::register_task_directory(
  self : Registry,
  dir : @pathx.Absolute,
  on_committed? : (Array[@protocol.Project]) -> Unit,
) -> Unit {
  guard inspected_is_dir(dir.to_path()) else {
    raise WorkspaceError("Task working directory is unavailable")
  }
  let canonical = canonical_path(dir)
  self.lock.acquire()
  defer self.lock.release()
  let shared = self.lock_registry_file()
  defer shared.release()
  let registry = self.read_registry_unlocked()
  let paths = registry.workspaces.copy()
  @async.protect_from_cancel(() => {
    if !paths.contains(canonical) {
      paths.push(canonical)
      self.write_registry({ ..registry, workspaces: paths, })
    }
    if on_committed is Some(notify) {
      notify({ ..registry, workspaces: paths, }.catalog())
    }
  })
}
