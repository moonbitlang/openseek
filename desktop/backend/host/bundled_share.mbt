///|
/// Sync the Desktop bundle's `seekmoon/share` seed into `~/.openseek/share`
/// using the shared installer lock and staging swap. Best-effort: failures are
/// logged and never block host startup.
pub async fn HostState::sync_bundled_share(self : HostState) -> Unit {
  guard self.resources.share is Some(seed) else { return }
  guard @home.dir() is Some(home_raw) && home_raw.to_absolute() is Some(home) else {
    return
  }
  let target = home.join(".openseek/share").to_path()
  let synced = @installation.sync_share(
    source=seed.to_string(),
    target=target.to_string(),
  ) catch {
    error => {
      if @xlog.warn() is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field("event", "desktop_share_sync_failed")
        ..write_object_field("seed", seed.to_string())
        ..write_object_field("target", target.to_string())
        ..write_object_field("error", "\{error}")
        .write_object_end()
      }
      false
    }
  }
  if synced && @xlog.info() is Some(event) {
    event
    ..write_object_begin()
    ..write_object_field("event", "desktop_share_sync_complete")
    ..write_object_field("target", target.to_string())
    .write_object_end()
  }
}

///|
/// Append the bundled Windows MinGit `cmd` directory to the host process's
/// `Path` as a fallback so host-side Git operations, worktrees, integrated
/// terminals, and child processes work on machines without a system Git
/// install while preserving precedence for any existing user Git.
pub async fn HostState::apply_bundled_git_fallback(self : HostState) -> Unit {
  @moonbit.apply_process_bundled_git_fallback(
    self.engine,
    source=self.resources.moonbit,
  )
}
