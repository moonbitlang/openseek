///|
/// Cloud links name workspace files, never paths on the browser's Host.
/// Reuse the file-card path contract and the existing source preview.
fn open_cloud_file(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  owner : @interop.ConversationIdentity,
  path : String,
  range : @common.Range?,
  annotation? : String,
) -> (@cmd.Cmd, Model) {
  let ctx = file_ctx(model)
  let office = @office_location.parse(path)
  let without_office = office.map(reference => reference.path).unwrap_or(path)
  let (target_path, parsed_range) = if office is Some(_) {
    (without_office, None)
  } else {
    let (base_path, _, parsed_range) = parse_editor_position_suffix(
      without_office,
    )
    (base_path, parsed_range)
  }
  let effective_range = match range {
    Some(_) => range
    None => parsed_range
  }
  guard owner is @interop.Cloud(account~, session~) &&
    model.cloud_identity() == Some(owner) &&
    !target_path.contains("://") &&
    ctx.owner == owner &&
    ctx.cloud_files is Some(_) &&
    ctx.root() is Some(workspace_root) &&
    @workspace_file_ref.parse(
      @workspace_file_ref.FenceLanguage,
      target_path,
      closed=true,
    )
    is Some(reference) else {
    return (@cmd.none, model)
  }
  let (root, relative) = match reference.artifact_path() {
    Some(relative) => {
      guard @resource.cloud_artifact_root(@cloud.cloud_origin, account, session)
        is Some(artifact_root) else {
        return (@cmd.none, model)
      }
      (artifact_root, @pathx.Relative(relative))
    }
    None => (workspace_root, @pathx.Relative(reference.normalized_path()))
  }
  open_cloud_relative(
    dispatch,
    model,
    root,
    relative,
    effective_range,
    annotation?,
    office_target?=office.map(reference => reference.target),
  )
}

///|
/// Open a Cloud workspace file strictly under the workspace root without
/// rerouting session artifact paths to the session artifact store.
/// Used by workspace-indexed surfaces (search matches, `@`-mentions, and
/// editor annotations) whose paths always name workspace entries.
fn open_cloud_workspace_file(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  owner : @interop.ConversationIdentity,
  path : String,
  range : @common.Range?,
  annotation? : String,
) -> (@cmd.Cmd, Model) {
  let ctx = file_ctx(model)
  let office = @office_location.parse(path)
  let target_path = office.map(reference => reference.path).unwrap_or(path)
  guard owner is @interop.Cloud(..) &&
    model.cloud_identity() == Some(owner) &&
    !target_path.contains("://") &&
    ctx.owner == owner &&
    ctx.cloud_files is Some(_) &&
    ctx.root() is Some(workspace_root) &&
    @workspace_file_ref.parse(
      @workspace_file_ref.FenceLanguage,
      target_path,
      closed=true,
    )
    is Some(reference) else {
    return (@cmd.none, model)
  }
  open_cloud_relative(
    dispatch,
    model,
    workspace_root,
    @pathx.Relative(reference.normalized_path()),
    range,
    annotation?,
    office_target?=office.map(reference => reference.target),
  )
}

///|
/// Open an exact Cloud workspace path, as the file tree and Quick Open name
/// indexed files rather than Markdown file references.
fn open_cloud_relative(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  root : @common.Uri,
  path : @pathx.Relative,
  range : @common.Range?,
  annotation? : String,
  office_target? : @office_location.Target,
) -> (@cmd.Cmd, Model) {
  let model = model.begin_editor_navigation()
  show_editor_resource(
    dispatch,
    model,
    @resource.join_relative(root, path),
    range,
    annotation?,
    office_target?,
    file_link_generation=model.file_panel.file_link_generation,
  )
}

///|
/// Navigation data stays in the frontend while the host classifies the file.
/// A composer action may target a parked conversation; return_to records the
/// conversation that must remain on screen when that reply arrives.
priv struct FileOpenContext {
  owner : @interop.ConversationKey
  generation : Int32
  range : @common.Range?
  annotation : String?
  return_to : @interop.ConversationKey?
  office_target : @office_location.Target?
}

///|
fn FileOpenContext::new(
  owner : @interop.ConversationKey,
  generation : Int32,
  range? : @common.Range,
  annotation? : String,
  return_to? : @interop.ConversationKey,
  office_target? : @office_location.Target,
) -> FileOpenContext {
  { owner, generation, range, annotation, return_to, office_target, }
}

///|
/// Address a session file through the existing workspace filesystem commands.
fn Model::session_file_target(
  self : Model,
  path : String,
) -> (@common.Uri, String)? {
  guard !self.cloud_selected() &&
    self.active_conversation() is Some(conversation) else {
    return None
  }
  @transcript.file_target(
    conversation.project(),
    None,
    conversation.session_id,
    conversation.is_archived_read_only(),
    path,
  )
}

///|
/// Parse a conventional trailing `:line[:column]` or `#Lline` editor position
/// suffix into `(base_path, raw_suffix, range)` (1-based line/column matching
/// the Host opener) so both Local and Cloud artifact/file lookup inspect only
/// the underlying path while preserving editor navigation.
fn parse_editor_position_suffix(
  path : String,
) -> (String, String, @common.Range?) {
  fn parse_positive_digits(text : StringView) -> Int32? {
    guard !text.is_empty() && text.all(ch => ch >= '0' && ch <= '9') else {
      return None
    }
    let parsed = @string.parse_int(text, radix=10) catch { _ => 0 }
    if parsed > 0 {
      Some(parsed)
    } else {
      None
    }
  }

  if path.rev_split_once("#L") is Some((base, line_text)) && !base.is_empty() {
    if parse_positive_digits(line_text) is Some(line) {
      return (
        base.to_owned(),
        "#L" + line_text.to_owned(),
        Some(@common.Range(line, 1, line, 1)),
      )
    }
    if line_text.split_once("-") is Some((start_text, end_text)) &&
      parse_positive_digits(start_text) is Some(start_line) {
      let end_digits = end_text.strip_prefix("L").unwrap_or(end_text)
      if parse_positive_digits(end_digits) is Some(end_line) &&
        end_line >= start_line {
        return (
          base.to_owned(),
          "#L" + line_text.to_owned(),
          Some(@common.Range(start_line, 1, end_line, 1)),
        )
      }
    }
  }
  guard path.rev_split_once(":") is Some((before_last, last_text)) &&
    !before_last.is_empty() else {
    return (path, "", None)
  }
  if last_text.split_once("-") is Some((start_text, end_text)) &&
    parse_positive_digits(start_text) is Some(start_line) &&
    parse_positive_digits(end_text) is Some(end_line) &&
    end_line >= start_line {
    return (
      before_last.to_owned(),
      ":\{last_text}",
      Some(@common.Range(start_line, 1, end_line, 1)),
    )
  }
  guard parse_positive_digits(last_text) is Some(last) else {
    return (path, "", None)
  }
  if before_last.rev_split_once(":") is Some((base, line_text)) &&
    !base.is_empty() &&
    parse_positive_digits(line_text) is Some(line) {
    return (
      base.to_owned(),
      ":\{line_text}:\{last_text}",
      Some(@common.Range(line, last, line, last)),
    )
  }
  (
    before_last.to_owned(),
    ":\{last_text}",
    Some(@common.Range(last, 1, last, 1)),
  )
}

///|
/// Decode a terminal `file://` URL into `(slash_rooted_path, range)` by
/// reusing `@uri.local_file_path` and `parse_editor_position_suffix`. Accepts
/// empty/`localhost` authority as well as an OSC 8 host authority when it
/// matches the owning device's hostname (or when no hostname is recorded).
fn parse_terminal_file_url(
  url : String,
  device_hostname : String?,
) -> (String, @common.Range?)? {
  guard @uri.is_file_url(url) && !url.contains("?") else { return None }
  let (base_url, fragment) = match url.split_once("#") {
    Some((head, tail)) => (head.to_owned(), tail.to_owned())
    None => (url, "")
  }
  let decoded_path = match @uri.local_file_path(base_url) {
    Some(path) => path
    None => {
      guard base_url =~ (
        re"^(?i:file://)" +
        (re"[^/?#@:]+" as host) +
        (re"/.*" as rest)
      ) else {
        return None
      }
      if device_hostname is Some(known) {
        let known = known.trim()
        if !known.is_empty() && !host.equal_ignore_ascii_case(known) {
          return None
        }
      }
      guard @uri.local_file_path("file://" + rest.to_owned()) is Some(path) else {
        return None
      }
      path
    }
  }
  guard !decoded_path.has_suffix("/") && !decoded_path.contains("\\") else {
    return None
  }
  if !fragment.is_empty() {
    let (base, _, range) = parse_editor_position_suffix(
      "\{decoded_path}#\{fragment}",
    )
    guard range is Some(_) else { return None }
    return Some((base, range))
  }
  let (base, _, range) = parse_editor_position_suffix(decoded_path)
  Some((base, range))
}

///|
/// Resolve a normalized Cloud container `file://` path strictly under the
/// active session's workspace (`.../sessions/<session>/workspace/<rel>` or
/// `/workspace/<rel>`).
fn cloud_terminal_file_path(session : String, path : String) -> String? {
  let uri = @common.Uri::from(scheme="file", path~) catch { _ => return None }
  let normalized = @common.ext_uri.normalize_path(uri).path
  let marker = "/sessions/\{session}/workspace/"
  let relative = if normalized.split_once(marker) is Some((_, rest)) {
    Some(rest.to_owned())
  } else {
    normalized.strip_prefix("/workspace/").map(rest => rest.to_owned())
  }
  match relative {
    Some(rel) if !rel.is_empty() && !rel.has_prefix("/") && !rel.has_suffix("/") =>
      Some(rel)
    _ => None
  }
}

///|
/// Route an activated terminal hyperlink: `http(s)://` opens via
/// `ExternalLinkClicked`; workspace `file://` opens in the owning Host/Cloud
/// editor panel and never falls back to external/system openers.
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
  if model.cloud_selected() {
    guard model.cloud_identity() is Some(@interop.Cloud(session~, ..) as owner) &&
      parse_terminal_file_url(trimmed, None) is Some((path, range)) &&
      cloud_terminal_file_path(session, path) is Some(relative) else {
      return (@cmd.none, model)
    }
    return open_cloud_workspace_file(dispatch, model, owner, relative, range)
  }
  guard model.active_checkout() is Some(active) &&
    active.placement is Some(placement) &&
    placement.is_ready() &&
    placement.checkout_root() is Some(workspace_root) else {
    return (@cmd.none, model)
  }
  let device_hostname = model
    .device(active.owner.channel)
    .bind(device => device.hostname)
  guard parse_terminal_file_url(trimmed, device_hostname) is Some((path, range)) &&
    @resource.of_path(active.owner.channel, path) is Some(candidate) &&
    @resource.relative_to(candidate, workspace_root) is Some(relative) &&
    !relative.is_root() else {
    return (@cmd.none, model)
  }
  request_open_workspace_path(dispatch, model, relative.0, range)
}

///|
/// Split a conventional trailing `:line[:column]` or `#Lline` editor position
/// suffix so session-artifact resolution inspects only the underlying path
/// before re-attaching the suffix for the Host opener.
fn split_editor_position_suffix(path : String) -> (String, String) {
  let (base, suffix, _) = parse_editor_position_suffix(path)
  (base, suffix)
}

///|
/// Resolve a Local desktop `RevealFile` target (`openseek://` workspace URI,
/// transcript session-artifact path with optional Office/editor suffix, or
/// checkout-relative workspace path) to `(cwd, relative)`.
fn Model::reveal_file_target(
  self : Model,
  path : String,
) -> (@common.Uri, String)? {
  guard self.is_desktop &&
    self.active_checkout() is Some(active) &&
    active.owner.channel is Local else {
    return None
  }
  if path.has_prefix("openseek://") {
    let parsed = @common.Uri::parse(path) catch { _ => return None }
    return active.placement
      .bind(placement => placement.checkout_root())
      .bind(root => {
        match @resource.relative_to(parsed, root) {
          Some(relative) if !relative.is_root() => Some((root, relative.0))
          _ => None
        }
      })
  }
  let office = @office_location.parse(path)
  let without_office = office.map(reference => reference.path).unwrap_or(path)
  let (base_path, _) = if office is Some(_) {
    (without_office, "")
  } else {
    split_editor_position_suffix(without_office)
  }
  match self.session_file_target(base_path) {
    Some(target) => Some(target)
    None =>
      active.placement
      .bind(placement => placement.checkout_root())
      .map(root => (root, without_office))
  }
}

///|
/// Open a Local Host workspace path strictly against the active checkout root
/// without rerouting session artifact paths (`artifact/<name>` or legacy
/// `scratch/artifact/<rel>`) to the session store. Used by workspace-indexed
/// surfaces (file tree, workspace search, Quick Open, `@`-mentions, and
/// sent annotation chips).
fn request_open_workspace_path(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  path : String,
  range : @common.Range?,
  annotation? : String,
  return_to? : @interop.ConversationKey,
) -> (@cmd.Cmd, Model) {
  guard model.active_checkout() is Some(active) &&
    active.placement is Some(placement) &&
    placement.is_ready() &&
    placement.checkout_root() is Some(cwd) else {
    return (@cmd.none, model)
  }
  let model = if return_to is Some(owner) && owner != active.owner {
    model
  } else {
    let dock = model.dock_state_for(@interop.Host(active.owner))
    {
      ..model,
      file_panel: model.file_panel.prepare_owner(
        @interop.Host(active.owner),
        @dock.file_paths(dock),
      ),
    }
  }
  let model = model.begin_editor_navigation()
  let office = @office_location.parse(path)
  let context = FileOpenContext::new(
    active.owner,
    model.file_panel.file_link_generation,
    range?,
    annotation?,
    return_to?,
    office_target?=office.map(reference => reference.target),
  )
  (
    open_file(
      dispatch,
      context,
      cwd,
      office.map(reference => reference.path).unwrap_or(path),
      preview_browser=model.is_desktop,
    ),
    model,
  )
}

///|
fn request_open_path(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  path : String,
  range : @common.Range?,
  annotation? : String,
  return_to? : @interop.ConversationKey,
) -> (@cmd.Cmd, Model) {
  let office = @office_location.parse(path)
  let without_office = office.map(reference => reference.path).unwrap_or(path)
  let (base_path, line_suffix) = if office is Some(_) {
    (without_office, "")
  } else {
    split_editor_position_suffix(without_office)
  }
  if model.session_file_target(base_path) is Some((root, relative)) {
    guard model.active_checkout() is Some(active) else {
      return (@cmd.none, model)
    }
    let model = if return_to is Some(owner) && owner != active.owner {
      model
    } else {
      let dock = model.dock_state_for(@interop.Host(active.owner))
      {
        ..model,
        file_panel: model.file_panel.prepare_owner(
          @interop.Host(active.owner),
          @dock.file_paths(dock),
        ),
      }
    }
    let model = model.begin_editor_navigation()
    let context = FileOpenContext::new(
      active.owner,
      model.file_panel.file_link_generation,
      range?,
      annotation?,
      return_to?,
      office_target?=office.map(reference => reference.target),
    )
    return (
      open_file(
        dispatch,
        context,
        root,
        relative + line_suffix,
        preview_browser=model.is_desktop,
      ),
      model,
    )
  }
  request_open_workspace_path(
    dispatch,
    model,
    path,
    range,
    annotation?,
    return_to?,
  )
}

///|
fn finish_open_path(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  context : FileOpenContext,
  reply : @protocol.OpenPathReply,
) -> (@cmd.Cmd, Model) {
  guard context.generation == model.file_panel.file_link_generation &&
    model.active_checkout() is Some(active) &&
    (context.owner == active.owner || context.return_to == Some(active.owner)) else {
    return (@cmd.none, model)
  }
  let selected = if context.owner == active.owner {
    model
  } else {
    // A background composer action can only select an existing conversation.
    guard model.screen is Chat &&
      model.find_conversation(context.owner.channel, context.owner.session)
      is Some(_) else {
      return (@cmd.none, model)
    }
    {
      ..model,
      focused: context.owner.channel,
      active_session: context.owner.session,
    }
  }
  guard selected.active_checkout() is Some(target) &&
    target.owner == context.owner &&
    target.placement is Some(placement) &&
    placement.is_ready() else {
    return (@cmd.none, model)
  }
  let (cmd, opened) = match reply {
    Editor(target) => {
      let range = if context.range is Some(_) {
        context.range
      } else if target.line is Some(line) {
        let column = target.column.unwrap_or(1)
        Some(@common.Range(line, column, line, column))
      } else {
        None
      }
      show_editor_at(
        dispatch,
        selected,
        target.path,
        range,
        file_link_generation=context.generation,
        annotation?=context.annotation,
        office_target?=context.office_target,
      )
    }
    Browser(path) => show_browser_path(dispatch, selected, path)
    Directory(target) =>
      reveal_local_directory(dispatch, selected, Relative(target.path))
    Refused(message) => selected.notify_error(dispatch, message)
    Opened => (@cmd.none, selected)
  }
  (
    cmd,
    { ..opened, focused: model.focused, active_session: model.active_session, },
  )
}

///|
/// Open (or refocus) the editor side-panel on `path`, revealing `range` when
/// given — the shared tail of a composer chip's and a transcript chip's jump.
/// Absolute links already name their document; relative chips are resolved
/// against the current checkout before entering the dock and document table.
fn show_editor_at(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  path : String,
  range : @common.Range?,
  file_link_generation~ : Int32,
  annotation? : String,
  office_target? : @office_location.Target,
) -> (@cmd.Cmd, Model) {
  let ctx = file_ctx(model)
  // Chip/transcript jumps call the file-editor package directly rather than
  // passing through its guarded message dispatcher. Keep them parked too: the
  // dock must not grow a loading tab, nor may a host read start, while checkout
  // placement is unresolved or missing.
  guard ctx.owner is @interop.Host(host) &&
    ctx.placement is Some(placement) &&
    placement.is_ready() else {
    return (@cmd.none, model)
  }
  let resource = match @resource.of_path(host.channel, path) {
    Some(resource) => Some(resource)
    None =>
      model
      .active_relative_path(path)
      .bind(relative => model.workspace_resource(relative))
  }
  guard resource is Some(resource) else { return (@cmd.none, model) }
  show_editor_resource(
    dispatch,
    model,
    resource,
    range,
    file_link_generation~,
    annotation?,
    office_target?,
  )
}

///|
fn show_editor_resource(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  resource : @common.Uri,
  range : @common.Range?,
  file_link_generation~ : Int32,
  annotation? : String,
  office_target? : @office_location.Target,
) -> (@cmd.Cmd, Model) {
  let ctx = file_ctx(model)
  let owner = ctx.owner
  let femit = dispatch.map(msg => FileEditor(msg))
  // Re-root the file subsystem from this owner's strip, including settled
  // Cloud documents retained in memory.
  let dock = model.dock_state_for(owner)
  let panel = model.file_panel.prepare_owner(
    owner,
    @dock.file_paths(dock),
    cloud_epoch?=ctx.cloud_files.map(files => files.epoch),
  )
  let had_active = @dock.active_file(dock) is Some(_)
  // An explicit open while the picker is the active tab fulfills it, the
  // same as a pick from its tree.
  let dock = if dock.active is Some(FilePicker) {
    @dock.resolve_pick(dock, File(path=resource))
  } else {
    @dock.open_file(dock, resource)
  }
  let model = {
    ..model.with_dock_state_for(owner, dock),
    file_panel: panel,
    right_panel_open: true,
    right_panel_menu_open: false,
  }
  // Owner preparation can advance the request epoch; read with the new one.
  let ctx = file_ctx(model)
  let (cmd, panel) = @fileeditor.open_file(
    femit,
    panel,
    ctx,
    resource,
    file_link_generation~,
    range~,
    annotation?,
    office_target?,
    had_active~,
  )
  (cmd, { ..model, file_panel: panel, })
}

///|
fn show_browser_path(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  path : String,
) -> (@cmd.Cmd, Model) {
  guard model.is_desktop &&
    model.active_checkout() is Some(active) &&
    active.owner.channel is Local else {
    return (@cmd.none, model)
  }
  let dock = model.dock_state_for(@interop.Host(active.owner))
  let url = @uri.file_url(path)
  let reuse = for tab in dock.tabs {
    if tab is Browser(id~) &&
      @preview.page(model.preview, id) is Some(page) &&
      page.url == Some(url) {
      break Some(id)
    }
  } nobreak {
    None
  }
  let (preview, id) = match reuse {
    Some(id) => (@preview.navigate(model.preview, id, url), id)
    None => @preview.open_page(model.preview, url~)
  }
  let dock = if dock.active is Some(FilePicker) {
    @dock.resolve_pick(dock, Browser(id~))
  } else {
    @dock.open_browser(dock, id)
  }
  (
    @browser_chrome.open_view(
      on_error=dispatch.map(msg => HostActionFailed(msg)),
      id~,
      url~,
      dark=model.display.theme.is_dark(model.system_dark),
      owner=Some(active.owner),
    ),
    {
      ..model.with_dock_state_for(@interop.Host(active.owner), dock),
      preview,
      browser_chrome: model.browser_chrome.reset_pane(),
      right_panel_open: true,
      right_panel_menu_open: false,
    },
  )
}
