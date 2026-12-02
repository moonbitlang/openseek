///|
/// Only the NSIS installation has an uninstaller next to the running executable.
/// Portable packages continue to check the public download catalog.
async fn configure_windows_updates(
  app : @proton.App,
  resources : @resources.Resources,
) -> Bool {
  let exe = @pathx.Path(app.path(Executable))
  let uninstaller = exe.dirname().join("Uninstall.exe").to_string()
  let installed = (@fs.kind(uninstaller) is Regular) catch {
    @os_error.OsError(NotFound, ..) => false
    error => raise error
  }
  guard installed else { return false }
  let config = resources.dir.join("seekmoon/windows-update-channel.json")
  let text = @fs.read_text(config.to_string()) catch {
    @os_error.OsError(NotFound, ..) => return false
    error => raise error
  }
  guard @json.parse(text)
    is { "endpoint": String(endpoint), "public_key": String(key), .. } &&
    endpoint.has_prefix("https://") &&
    !key.is_empty() else {
    fail("Invalid packaged Windows update channel")
  }
  app.update_channel(endpoint, [key], check_on_launch=false)
  true
}

///|
/// Read the previous install attempt once, after this launch acquired the
/// instance lock. A manual upgrade past the target also completes the attempt.
async fn previous_windows_update(marker : String, current : String) -> String? {
  let text = @fs.read_text(marker) catch {
    @os_error.OsError(NotFound, ..) => return None
    error => raise error
  }
  @fs.remove(marker)
  let record = @json.parse(text)
  guard record is { "from": String(source), "to": String(target), .. } else {
    fail("Invalid Windows update attempt")
  }
  if current == source {
    Some(target)
  } else {
    None
  }
}

///|
async fn windows_updater(
  context : @proton.ApplicationContext,
  dir : @pathx.Path,
  current : String,
) -> @host.WindowsUpdater {
  let marker = dir.join("windows-update-attempt.json").to_string()
  let mut interrupted = previous_windows_update(marker, current) catch {
    error if @core_async.is_being_cancelled() => raise error
    error => {
      log_windows_update_error(
        "Could not read the last Windows update attempt", error,
      )
      None
    }
  }
  let mut downloaded : String? = None
  {
    check: async fn() -> @protocol.CheckUpdateReply {
      if interrupted is Some(version) {
        interrupted = None
        return InstallInterrupted(version~)
      }
      let outcome = context.check_for_update() catch {
        error if @core_async.is_being_cancelled() => raise error
        @proton_updater.FetchFailed(detail~, ..) =>
          return Unreachable(reason=detail)
        error => return Malformed(reason=error.to_string())
      }
      match outcome {
        UpToDate => UpToDate
        NotConfigured =>
          Malformed(reason="The Windows update channel is unavailable")
        Available(offer) =>
          Available(
            version=offer.version(),
            installable=true,
            unavailable_reason=None,
          )
      }
    },
    download: async fn(emit) -> String {
      // Obtain a fresh authenticated offer for every attempt, including retries.
      guard context.check_for_update() is Available(offer) else {
        fail("No Windows update is available")
      }
      let total = offer.size()
      let mut last = 0L
      emit({ downloaded_bytes: 0, total_bytes: Some(total), })
      offer.download(on_progress=async fn(count) -> Unit noraise {
        if count - last >= 1024L * 1024L || count == total {
          last = count
          // A closed renderer cannot invalidate a verified application download.
          emit({ downloaded_bytes: count, total_bytes: Some(total), }) catch {
            error =>
              if !@core_async.is_being_cancelled() {
                log_windows_update_error(
                  "Windows update progress delivery failed", error,
                )
              }
          }
        }
      })
      downloaded = Some(offer.version())
      offer.version()
    },
    restart: async fn() -> Unit {
      guard downloaded is Some(version) else {
        fail("No Windows update is ready to install")
      }
      let attempt : Json = { "from": current, "to": version }
      @fs.write_text(marker, attempt.stringify(), create_mode=CreateOrTruncate)
      errdefer @fs.remove(marker)
      context.quit_and_install()
    },
  }
}

///|
fn log_windows_update_error(message : String, error : Error) -> Unit {
  if @xlog.warn(category="update") is Some(event) {
    event
    ..write_object_begin()
    ..write_object_field("message", message)
    ..write_object_field("detail", error.to_string())
    .write_object_end()
  }
}
