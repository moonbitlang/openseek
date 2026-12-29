// Workspace-scoped editor routing for terminal OSC 8 `file://` hyperlinks.
// Keeps `file://` handling strictly in URI space and opens Host targets
// through `open_editor_resource`.

///|
/// Route an activated terminal hyperlink: `http(s)://` opens via
/// `ExternalLinkClicked`; Host workspace `file://` links open directly in the
/// built-in editor panel via `open_editor_resource` and never invoke
/// `host.open_path` or external/system openers. Cloud `file://` links are
/// ignored until the Cloud backend exposes an authoritative workspace root.
fn open_terminal_link(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  url : String,
) -> (@cmd.Cmd, Model) {
  let trimmed = url.trim().to_owned()
  guard !trimmed.is_empty() && !trimmed.contains_any(chars="\t\r\n") else {
    return (@cmd.none, model)
  }
  if @preview.is_web_url(trimmed) {
    return update_msg(dispatch, ExternalLinkClicked(trimmed), model)
  }
  guard !model.cloud_selected() &&
    model.ready_workspace_root() is Some(workspace_root) &&
    model.active_checkout() is Some(active) else {
    return (@cmd.none, model)
  }
  let device_hostname = model
    .device(active.owner.channel)
    .bind(device => device.hostname)
  guard @file_link.parse_terminal_file_url(trimmed, device_hostname?)
    is Some(parsed) &&
    @resource.of_path(active.owner.channel, parsed.path) is Some(resource) &&
    @resource.relative_file_to(resource, workspace_root) is Some(_) else {
    return (@cmd.none, model)
  }
  open_editor_resource(dispatch, model, resource, parsed.range)
}
