///|
test "self-update accepts one download and rejects a second" {
  let updates : SelfUpdate = {
    windows: None,
    app_version: "0.1.0",
    work_dir: Some("/runtime"),
    bundle_path: Some("/Applications/OpenSeek Desktop.app"),
    downloads: Queue(kind=Blocking(1)),
    staged: None,
    busy: false,
  }
  assert_true(updates.start_download().accepted)
  assert_true(updates.busy)
  assert_true(updates.downloads.try_get() is Some(_))
  let mut rejected = false
  ignore(updates.start_download()) catch {
    HostError(message) =>
      rejected = message == "an update is already in progress"
    error => raise error
  }
  assert_true(rejected)
}

///|
test "self-update rejects downloads unsupported by this build" {
  let updates = SelfUpdate::SelfUpdate(None, None)
  let mut rejected = false
  ignore(updates.start_download()) catch {
    HostError(message) =>
      rejected = message == "this build cannot install updates"
    error => raise error
  }
  assert_true(rejected)
  assert_false(updates.busy)
}

///|
async test "self-update pump reports download failures" {
  let updates = SelfUpdate::SelfUpdate(None, None)
  let events : @async.Queue[@protocol.Notification] = Queue(kind=Blocking(1))
  @async.with_task_group(group => {
    group.spawn_bg(allow_failure=true, () => {
      updates.run(notification => events.put(notification))
    })
    // Bypass `start_download` so even this unsupported build reaches the
    // pump's failure path deterministically, with no network involved.
    updates.downloads.put(())
    let notification = @async.with_timeout(1000, () => events.get())
    assert_eq(notification.wire_name(), "update.download_failed")
    let params = notification.params()
    assert_true(
      params is { "message": String("this build cannot install updates"), .. },
    )
    group.return_immediately()
  })
}

///|
async test "self-update apply refuses while a download is active" {
  let updates : SelfUpdate = {
    windows: None,
    app_version: "0.1.0",
    work_dir: Some("/runtime"),
    bundle_path: Some("/Applications/OpenSeek Desktop.app"),
    downloads: Queue(kind=Blocking(1)),
    staged: None,
    busy: false,
  }
  let mut no_staged = false
  ignore(updates.apply()) catch {
    HostError(message) => no_staged = message == "No update is staged"
    error => raise error
  }
  assert_true(no_staged)
  updates.busy = true
  let mut still_downloading = false
  ignore(updates.apply()) catch {
    HostError(message) =>
      still_downloading = message == "an update download is still in progress"
    error => raise error
  }
  assert_true(still_downloading)
}

///|
/// The work directory is shared with the installed application. A bundle
/// that is not signed for self-update — every development build — has no
/// update debris of its own, so what it finds there is another host's
/// download, staged and waiting to be applied.
async test "a bundle that cannot update itself leaves the staging directory alone" {
  // `codesign` is how the question is asked; only macOS has it to ask.
  guard @async.platform is MacOS else { return }
  let work : @pathx.Path = Path(@fs.tmpdir(prefix="openseek-update-shared-"))
  defer @fs.remove(work.to_string(), recursive=true)
  // An unsigned code object stands in for the bundle: what the probe reads
  // is whether anyone signed it, not what it contains.
  let bundle = work.join("MoonBit365Dev.app")
  @fs.write_text(bundle.to_string(), "unsigned", create_mode=CreateNew)
  let staged = work.join("update/extract/MoonBit365.app")
  @fs.mkdir(staged.to_string(), recursive=true)
  let updates : SelfUpdate = {
    windows: None,
    app_version: "0.1.0",
    work_dir: Some(work.to_string()),
    bundle_path: Some(bundle.to_string()),
    downloads: Queue(kind=Blocking(1)),
    staged: None,
    busy: false,
  }
  updates.cleanup()
  assert_true(@fsx.is_dir(staged))
}

///|
/// A signature that could not be read is not "unsigned". The sweep does not
/// run, and does not pass in silence either: a signed bundle's own stale
/// leftovers would otherwise stay with nothing to say why.
async test "a bundle whose signature cannot be read sweeps nothing and says so" {
  let work : @pathx.Path = Path(@fs.tmpdir(prefix="openseek-update-unread-"))
  defer @fs.remove(work.to_string(), recursive=true)
  let staged = work.join("update/extract/MoonBit365.app")
  @fs.mkdir(staged.to_string(), recursive=true)
  let updates : SelfUpdate = {
    windows: None,
    app_version: "0.1.0",
    work_dir: Some(work.to_string()),
    // Nothing is at this path, so the probe has nothing to read.
    bundle_path: Some(work.join("Gone.app").to_string()),
    downloads: Queue(kind=Blocking(1)),
    staged: None,
    busy: false,
  }
  let reported = try {
    updates.cleanup()
    false
  } catch {
    @update.UpdateError(_) => true
    error => raise error
  }
  assert_true(reported)
  assert_true(@fsx.is_dir(staged))
}

///|
async test "Windows download retries after verification failure and hands restart to the host" {
  let updates = SelfUpdate::SelfUpdate(None, None)
  let mut downloads = 0
  let mut restarts = 0
  updates.windows = Some({
    check: fn() {
      Available(version="0.2.0", installable=true, unavailable_reason=None)
    },
    download: async fn(progress) {
      downloads += 1
      if downloads == 1 {
        raise HostError("invalid signature")
      }
      progress({
        downloaded_bytes: 2200000000L,
        total_bytes: Some(2200000000L),
      })
      "0.2.0"
    },
    restart: fn() raise {
      restarts += 1
      if restarts == 1 {
        raise HostError("another exit is pending")
      }
    },
  })
  assert_true(updates.check() is Available(installable=true, ..))
  @async.with_task_group(group => {
    let events : @async.Queue[@protocol.Notification] = Queue(kind=Unbounded)
    group.spawn_bg(() => updates.run(event => events.put(event)))
    assert_true(updates.start_download().accepted)
    assert_true(
      events.get() is UpdateDownloadFailed({ message: "invalid signature", }),
    )
    assert_true(updates.start_download().accepted)
    assert_true(
      events.get()
      is UpdateDownloadProgress({ downloaded_bytes: 2200000000L, .. }),
    )
    assert_true(events.get() is UpdateDownloaded({ version: "0.2.0", }))
    assert_true(updates.apply() is RetryRestart(..))
    assert_true(updates.apply() is RestartRequested)
    group.return_immediately()
  })
}
