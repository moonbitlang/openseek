// Self-update ops, driven entirely by the webview: `check_update` asks the
// release manifest and reports what it found as data (never an op
// rejection — every outcome is a state the frontend renders); the page
// hands one download at a time to the app-lifetime pump (it starts one by
// itself once a check reports an installable release), which fetches +
// verifies into the staging dir and reports progress and completion as
// `update.*` notifications; the `update.downloaded` notification leaves the
// release staged until the user asks the page to run `apply_update` (swap
// the bundle and arrange the relaunch that `main` performs once the run
// loop exits). The download cannot live in its `op_async` request: Proton
// cancels any bridge request that exceeds its finite request deadline.

///|
/// Self-update state shared by request tasks and the app-lifetime download
/// pump. The async runtime is single-threaded and cooperative, so any
/// check-and-set on these fields that contains no suspension point is atomic;
/// `busy` is the sole serializer of downloads and applies, which consume the
/// same staging dir and bundle path.
priv struct SelfUpdate {
  mut windows : WindowsUpdater?
  // The installed version comes from Proton's package manifest, not source.
  app_version : String
  work_dir : String?
  bundle_path : String?
  // At most one download is ever buffered: `busy` flips in the same atomic
  // step as the enqueue and clears only when the pump finished the download.
  downloads : @async.Queue[Unit]
  mut staged : @update.StagedUpdate?
  mut busy : Bool
}

///|
fn SelfUpdate::SelfUpdate(
  runtime_dir : @pathx.Path?,
  executable : String?,
  app_version~ : String = "development",
) -> SelfUpdate {
  {
    windows: None,
    app_version,
    work_dir: runtime_dir.map(dir => dir.to_string()),
    bundle_path: executable.bind(app_bundle_path),
    downloads: Queue(kind=Blocking(1)),
    staged: None,
    busy: false,
  }
}

///|
/// Sweep debris a previous update may have left behind (a staging dir, the
/// old bundle parked aside) — the host's only unprompted update work.
///
/// Only a bundle that can update itself has such debris, and only it may
/// sweep. The work directory is shared by every host process of the user: a
/// development build, which never downloads an update, would otherwise
/// delete the one the installed application has downloaded and not yet
/// applied.
///
/// Raises when the bundle's signature could not be read: nothing is swept,
/// and the caller reports it rather than take a signed bundle for one with
/// nothing to clean up.
async fn SelfUpdate::cleanup(self : SelfUpdate) -> Unit {
  guard self.work_dir is Some(dir) && self.bundle_path is Some(bundle) else {
    return
  }
  guard @update.can_stage_updates(bundle_path=bundle) else { return }
  @update.cleanup_leftovers(work_dir=dir, bundle_path=bundle)
}

///|
/// Ask the release manifest for a newer release. `installable` reports
/// whether `download_update` would work here: a real signed .app bundle in a
/// replaceable location, with a package published for this platform. Only a
/// failed installation preflight carries `unavailable_reason`; a platform
/// without a package remains the existing informational fallback.
async fn SelfUpdate::check(self : SelfUpdate) -> @protocol.CheckUpdateReply {
  if self.windows is Some(windows) {
    return (windows.check)()
  }
  let info = @update.check_for_update(current=self.app_version) catch {
    @update.Unreachable(reason~) => return Unreachable(reason~)
    @update.MalformedManifest(reason~) => {
      if @xlog.warn(category="update") is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field("event", "manifest_malformed")
        ..write_object_field("error", reason)
        .write_object_end()
      }
      return Malformed(reason~)
    }
    @update.MalformedArtifact(version~, reason~) => {
      if @xlog.warn(category="update") is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field("event", "manifest_artifact_malformed")
        ..write_object_field("version", version)
        ..write_object_field("error", reason)
        .write_object_end()
      }
      return Broken(version~, reason~)
    }
    error => raise error
  }
  guard info is Some(info) else { return UpToDate }
  if info.artifact is Some(_) &&
    self.work_dir is Some(_) &&
    self.bundle_path is Some(bundle) {
    let reason = @update.self_update_unavailable_reason(bundle_path=bundle)
    Available(
      version=info.version,
      installable=reason is None,
      unavailable_reason=reason,
    )
  } else if info.download_url is Some(download_url) {
    ManualUpdate(version=info.version, download_url~, message=info.message)
  } else {
    Available(version=info.version, installable=false, unavailable_reason=None)
  }
}

///|
/// Accept one download for the app-lifetime pump, or say why not. The
/// decision, the `busy` flip, and the enqueue contain no suspension point, so
/// acceptance can neither race another request nor strand an accepted
/// download when this request is cancelled right after replying.
fn SelfUpdate::start_download(
  self : SelfUpdate,
) -> @protocol.DownloadUpdateAcceptedReply raise {
  guard self.windows is Some(_) ||
    (self.work_dir is Some(_) && self.bundle_path is Some(_)) else {
    raise HostError("this build cannot install updates")
  }
  guard !self.busy else { raise HostError("an update is already in progress") }
  self.busy = true
  let enqueued = self.downloads.try_put(()) catch { _ => false }
  guard enqueued else {
    // The pump has stopped and closed its queue; reject rather than parking
    // `busy` on work nobody will perform.
    self.busy = false
    raise HostError("self-update is unavailable")
  }
  { accepted: true, }
}

///|
/// Download and verify the release package, leaving it staged for
/// `apply_update`. Deliberately re-checks the manifest rather than trusting
/// what the frontend saw earlier — the release may have moved between the
/// check and the click. Progress notifications are emitted straight from the
/// downloader's throttled callback, so they cannot overtake completion.
async fn SelfUpdate::download_package(
  self : SelfUpdate,
  emit : async (@protocol.Notification) -> Unit,
) -> String {
  if self.windows is Some(windows) {
    return (windows.download)(progress => emit(UpdateDownloadProgress(progress)))
  }
  guard self.work_dir is Some(dir) && self.bundle_path is Some(bundle) else {
    raise HostError("this build cannot install updates")
  }
  let info = @update.check_for_update(current=self.app_version) catch {
    @update.Unreachable(reason~) => raise HostError(reason)
    @update.MalformedManifest(reason~) => raise HostError(reason)
    @update.MalformedArtifact(reason~, ..) => raise HostError(reason)
    error => raise error
  }
  guard info is Some(info) else {
    raise HostError("no newer release is published")
  }
  guard info.artifact is Some(_) else {
    raise HostError(
      info.message.unwrap_or(
        "this update must be downloaded and installed manually",
      ),
    )
  }
  let staged = @update.stage_update(info, work_dir=dir, bundle_path=bundle, on_progress=(
    downloaded_bytes,
    total_bytes,
  ) => {
    emit(
      UpdateDownloadProgress({
        downloaded_bytes: downloaded_bytes.to_int64(),
        total_bytes: total_bytes.map(n => n.to_int64()),
      }),
    )
  }) catch {
    error => {
      if @xlog.warn(category="update") is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field("event", "stage_failed")
        ..write_object_field("version", info.version)
        ..write_object_field("error", "\{error}")
        .write_object_end()
      }
      raise match error {
        @update.UpdateError(message) => HostError(message)
        _ => HostError("\{error}")
      }
    }
  }
  self.staged = Some(staged)
  staged.version
}

///|
/// The app-lifetime pump: sweep leftovers once, then perform accepted
/// downloads one at a time and report each outcome as a notification. Only
/// this task downloads and installs staged state, so `busy` stays true from
/// acceptance until the matching completion notification.
async fn SelfUpdate::run(
  self : SelfUpdate,
  emit : async (@protocol.Notification) -> Unit,
) -> Unit {
  // A closed queue turns later `update.download` requests into rejections
  // instead of accepted work nobody will perform.
  defer self.downloads.close()
  self.cleanup() catch {
    error =>
      if @xlog.warn(category="update") is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field("event", "cleanup_failed")
        ..write_object_field("error", "\{error}")
        .write_object_end()
      }
  }
  for ;; {
    self.downloads.get()
    try self.download_package(emit) catch {
      error if @async.is_being_cancelled() => raise error
      error => {
        self.busy = false
        let message = if error is HostError(message) {
          message
        } else {
          "\{error}"
        }
        emit(UpdateDownloadFailed({ message, }))
      }
    } noraise {
      version => {
        self.busy = false
        emit(UpdateDownloaded({ version, }))
      }
    }
  }
}

///|
/// Serialize the platform restart handoff with downloads. Only the macOS
/// bundle swap needs the renderer to close its window.
async fn SelfUpdate::apply(self : SelfUpdate) -> @protocol.ApplyUpdateReply {
  guard !self.busy else {
    raise HostError("an update download is still in progress")
  }
  self.busy = true
  defer {
    self.busy = false
  }
  if self.windows is Some(windows) {
    (windows.restart)() catch {
      error if @async.is_being_cancelled() => raise error
      error => return RetryRestart(reason=error.to_string())
    }
    return RestartRequested
  }
  guard self.staged is Some(staged) &&
    self.work_dir is Some(dir) &&
    self.bundle_path is Some(bundle) else {
    raise HostError("No update is staged")
  }
  // Once the running bundle can move to `.old`, finish the swap and marker
  // even if app shutdown starts. Otherwise cancellation during `mv` bypasses
  // rollback and can leave no launchable bundle at the original path.
  @async.protect_from_cancel(() => {
    @update.apply_staged(staged_app=staged.app_path, bundle_path=bundle) catch {
      @update.UpdateError(message) => raise HostError(message)
      error => raise error
    }
    self.staged = None
    @update.write_relaunch_marker(work_dir=dir, bundle_path=bundle)
  })
  CloseWindow
}
