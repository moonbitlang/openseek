///|
priv enum ShareSyncState {
  Idle
  Running(Array[@async.Queue[Unit]])
  Done
}

///|
fn HostState::begin_share_sync(self : HostState) -> Unit {
  match self.share_sync {
    Running(_) => ()
    Idle | Done => self.share_sync = Running([])
  }
}

///|
fn HostState::finish_share_sync(self : HostState) -> Unit {
  match self.share_sync {
    Running(waiters) => {
      self.share_sync = Done
      for waiter in waiters {
        ignore(waiter.try_put(()) catch { _ => false })
      }
    }
    Idle | Done => self.share_sync = Done
  }
}

///|
/// Wait until any in-flight startup `share` synchronization has finished.
/// Returns immediately when no sync is running or after it completes.
pub async fn HostState::wait_bundled_share(self : HostState) -> Unit {
  match self.share_sync {
    Idle | Done => ()
    Running(waiters) => {
      let waiter : @async.Queue[Unit] = Queue(kind=Unbounded)
      waiters.push(waiter)
      waiter.get()
    }
  }
}

///|
async fn HostState::run_bundled_share_sync(self : HostState) -> Bool {
  guard self.resources.share is Some(seed) else { return false }
  guard @home.dir() is Some(home_raw) && home_raw.to_absolute() is Some(home) else {
    return false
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
  synced
}

///|
/// Sync the Desktop bundle's `seekmoon/share` seed into `~/.openseek/share`
/// using the shared installer lock and staging swap. Best-effort: failures are
/// logged and never block host startup.
pub async fn HostState::sync_bundled_share(self : HostState) -> Unit {
  self.begin_share_sync()
  defer self.finish_share_sync()
  ignore(self.run_bundled_share_sync())
}

///|
/// Start bundled `share` synchronization in `group` without blocking window
/// creation, arming `wait_bundled_share` synchronously before returning so
/// concurrent `builtin_skills_dir` or engine spawns wait for the swap to settle.
pub fn HostState::start_bundled_share_sync(
  self : HostState,
  group : @async.TaskGroup,
  on_synced? : () -> Unit,
) -> Unit {
  self.begin_share_sync()
  group.spawn_bg(allow_failure=true, () => {
    defer self.finish_share_sync()
    if self.run_bundled_share_sync() && on_synced is Some(notify) {
      notify()
    }
  })
}
