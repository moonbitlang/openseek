///|
/// A workspace registry scoped to an optional `home` override and optional
/// `documents_dir` override. When omitted, each resolves from the ambient
/// process environment and platform user-directory lookup, and the registry
/// shares the process-wide registry lock. When `home` is provided, the registry
/// uses an independent registry lock. Workspace settings live inside each
/// workspace directory rather than under home, so they always share
/// `settings_lock`.
struct Registry {
  home : @pathx.Path?
  documents_dir : @pathx.Path?
  lock : @async.Mutex
}

///|
/// Construct a workspace registry. When `home` is omitted, the registry reads
/// the ambient process home directory and shares the process-wide registry
/// lock; when `home` is provided, it operates under that directory with its own
/// registry lock. When `documents_dir` is omitted, default-workspace discovery
/// queries `@userdirs.documents_dir()`.
pub fn Registry::Registry(
  home? : @pathx.Path,
  documents_dir? : @pathx.Path,
) -> Registry {
  let lock = match home {
    None => workspace_registry_lock
    Some(_) => Mutex()
  }
  { home, documents_dir, lock, }
}

///|
/// The home directory this registry operates under, or `None` when none is
/// available.
pub fn Registry::home_dir(self : Registry) -> @pathx.Path? {
  match self.home {
    None => @home.dir()
    Some(dir) => Some(dir)
  }
}

///|
/// The shared session store is under the user's home, so a packaged app
/// can find it regardless of where it was launched.
pub fn Registry::global_store_root(
  self : Registry,
) -> @pathx.Absolute? raise WorkspaceError {
  guard self.home_dir() is Some(home) else { return None }
  Some(home.join(".openseek").resolve()) catch {
    CurrentDirectoryUnavailable =>
      raise WorkspaceError(
        "cannot resolve the session root: current directory is unavailable",
      )
  }
}

///|
/// Temporary top-level forwarders over the ambient `Registry()`, kept while
/// higher-level packages migrate to an explicit `Registry`.
pub fn global_store_root() -> @pathx.Absolute? raise WorkspaceError {
  Registry().global_store_root()
}

///|
pub async fn registered() -> Array[@pathx.Absolute] {
  Registry().registered()
}

///|
pub async fn registered_dir(path : @pathx.Absolute) -> @pathx.Absolute? {
  Registry().registered_dir(path)
}

///|
pub async fn default_workspace() -> @pathx.Absolute? {
  Registry().default_workspace()
}

///|
pub async fn initialize() -> @pathx.Absolute? {
  Registry().initialize()
}

///|
pub async fn register_task_directory(
  dir : @pathx.Absolute,
  on_committed~ : (Array[@pathx.Absolute]) -> Unit raise = _ => (),
) -> Unit {
  Registry().register_task_directory(dir, on_committed~)
}

///|
pub async fn add(
  path : String,
  on_committed : (Array[@pathx.Absolute]) -> Unit raise,
) -> Array[@pathx.Absolute] {
  Registry().add(path, on_committed)
}

///|
pub async fn remove(
  path : String,
  on_committed : (Array[@pathx.Absolute]) -> Unit raise,
) -> Array[@pathx.Absolute] {
  Registry().remove(path, on_committed)
}

///|
pub fn expanded_path(path : String) -> @pathx.Absolute raise WorkspaceError {
  Registry().expanded_path(path)
}

///|
pub async fn settings(workspace : String) -> @protocol.WorkspaceSettingsPayload {
  Registry().settings(workspace)
}

///|
pub async fn update_settings(
  workspace : String,
  on_committed : (@protocol.WorkspaceSettingsPayload) -> Unit,
  worktree_mode? : Bool,
  checkout_submodules? : Bool,
  submodule_checkout_timeout_seconds? : Int32,
) -> @protocol.WorkspaceSettingsPayload {
  Registry().update_settings(
    workspace,
    on_committed,
    worktree_mode?,
    checkout_submodules?,
    submodule_checkout_timeout_seconds?,
  )
}
