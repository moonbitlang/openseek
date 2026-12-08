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
