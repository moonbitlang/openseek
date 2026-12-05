///|
/// The shared session store is under the user's home, so a packaged app
/// can find it regardless of where it was launched.
pub fn global_store_root() -> @pathx.Absolute? raise WorkspaceError {
  guard @home.dir() is Some(home) else { return None }
  Some(home.join(".openseek").resolve()) catch {
    CurrentDirectoryUnavailable =>
      raise WorkspaceError(
        "cannot resolve the session root: current directory is unavailable",
      )
  }
}
