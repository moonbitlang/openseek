///|
/// The native save-dialog operation for one already-rendered export.
priv struct SessionExportDialog {
  session : String
}

///|
fn SessionExportDialog::SessionExportDialog(
  session : String,
) -> SessionExportDialog {
  { session, }
}

///|
/// Open Proton's window-scoped save dialog. Closing it returns `None` and
/// creates no file.
async fn SessionExportDialog::destination(
  self : SessionExportDialog,
  context : @proton.CommandContext,
) -> String? {
  guard context.window() is Some(window) else {
    raise @host.HostError(
      "could not open the save dialog: window is unavailable",
    )
  }
  window.save_file(Some("Export conversation"), Some("\{self.session}.html")) catch {
    error => raise @host.HostError("could not open the save dialog: \{error}")
  }
}

///|
/// Render at click time, then ask for a destination and write only after the
/// user confirms it. Rendering first keeps record locks out of the time the
/// native dialog is open. Opening is best-effort after the durable write: its
/// failure is returned separately so the UI never reports a saved export as
/// failed.
async fn export_session(
  context : @proton.CommandContext,
  state : @api.ApiState,
  payload : @protocol.SessionExportPayload,
) -> @protocol.SessionExportReply {
  let assets = state.host_state().viz_assets()
  let (shell, bundle) = assets.read()
  let files = @engine.ConversationExport::capture(
    state.manager(),
    payload,
    shell,
    bundle,
  )
  save_export(context, payload.session, files.html)
}

///|
async fn save_export(
  context : @proton.CommandContext,
  session : String,
  html : String,
) -> @protocol.SessionExportReply {
  let dialog = SessionExportDialog(session)
  guard dialog.destination(context) is Some(path) else {
    return { path: None, opened: false, }
  }
  // The native dialog has already confirmed replacement for this exact path.
  // `CreateNew` would incorrectly reject an overwrite the user approved.
  @fs.write_file(path, html, create_mode=CreateOrTruncate) catch {
    error =>
      raise @host.HostError("could not save the conversation export: \{error}")
  }
  let open_code = @platform.open_path(path) catch { _ => -1 }
  { path: Some(path), opened: open_code == 0, }
}

///|
/// Register one run on the desktop's loopback trajectory HTTP server and return
/// its URL so OpenSeek's built-in browser tab opens live updates and `.out`
/// job navigation.
async fn open_session_trajectory(
  state : @api.ApiState,
  payload : @protocol.SessionTrajectoryPayload,
) -> @protocol.SessionExportReply {
  let target = state.manager().resolve_trajectory_target(payload) catch {
      error => {
        if @xlog.error() is Some(event) {
          event
          ..write_object_begin()
          ..write_object_field("event", "session_trajectory_capture_failed")
          ..write_object_field("session", payload.session)
          ..write_object_field("workspace", payload.workspace)
          ..write_object_field("error", "\{error}")
          .write_object_end()
        }
        raise @host.HostError("could not resolve trajectory target: \{error}")
      }
    }
  guard active_trajectory_server.val is Some(server) && server.alive else {
    raise @host.HostError(
      "could not open trajectory: local trajectory server is unavailable",
    )
  }
  server.register(target)
  { path: Some("\{server.origin()}/\{payload.browser_hash()}"), opened: false, }
}
