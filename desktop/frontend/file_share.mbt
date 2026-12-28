///|
/// Return the Local Host conversation's owning store root when `file` lies
/// under that conversation's durable session `artifacts/` or legacy
/// `scratch/artifact/` directory. This keeps Share and Preview working both in
/// git worktrees and in standalone ("No Project") conversations.
fn Model::host_session_artifact_root(
  self : Model,
  file : @common.Uri,
) -> @common.Uri? {
  guard !self.cloud_selected() &&
    self.active_conversation() is Some(conversation) else {
    return None
  }
  let session = conversation.session_id
  guard !session.is_empty() &&
    session != "." &&
    session != ".." &&
    !session.contains("/") &&
    !session.contains("\\") else {
    return None
  }
  let (root, prefix) = match conversation.project() {
    Some(project) =>
      (
        project,
        if conversation.is_archived_read_only() {
          ".openseek/archived/"
        } else {
          ".openseek/"
        },
      )
    None =>
      (
        @common.ext_uri.dirname(conversation.store()),
        if conversation.is_archived_read_only() {
          "archived/"
        } else {
          ""
        },
      )
  }
  let artifacts_dir = @resource.join_relative(
    root,
    Relative("\{prefix}sessions/\{session}/artifacts"),
  )
  if @resource.relative_to(file, artifacts_dir) is Some(relative) &&
    !relative.is_root() {
    return Some(root)
  }
  let legacy_dir = @resource.join_relative(
    root,
    Relative("\{prefix}sessions/\{session}/scratch/artifact"),
  )
  if @resource.relative_to(file, legacy_dir) is Some(relative) &&
    !relative.is_root() {
    return Some(root)
  }
  None
}

///|
fn Model::share_file(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  path : String,
) -> (@cmd.Cmd, Model) {
  guard !self.is_domestic_web() else { return (@cmd.none, self) }
  let ctx = file_ctx(self)
  guard self.workspace_file(path) is Some(file) else {
    return (@cmd.none, self)
  }
  let source : @export_dialog.FileSource = match ctx.owner {
    Host(owner) => {
      let file_root = match self.session_file_target(path) {
        Some((root, _)) => Some(root)
        None =>
          match self.host_session_artifact_root(file) {
            Some(root) => Some(root)
            None => ctx.root()
          }
      }
      guard file_root is Some(root) &&
        @resource.relative_to(file, root) is Some(relative) &&
        !relative.0.is_empty() else {
        return (@cmd.none, self)
      }
      HostFile(owner.channel, {
        path: relative.0,
        root: Some(root.path),
        max_bytes: None,
      })
    }
    Cloud(account~, session~) => {
      guard self.account is Some(current) && current.user.user_id == account else {
        return (@cmd.none, self)
      }
      let (relative, scope) = if @resource.cloud_artifact_root(
          @cloud.cloud_origin, account, session,
        )
        is Some(artifact_root) &&
        @resource.relative_to(file, artifact_root) is Some(relative) &&
        !relative.0.is_empty() {
        (relative.0, @protocol.CloudFileScope::Artifact)
      } else if ctx.root() is Some(root) &&
        @resource.relative_to(file, root) is Some(relative) &&
        !relative.0.is_empty() {
        (relative.0, @protocol.CloudFileScope::Workspace)
      } else {
        return (@cmd.none, self)
      }
      CloudFile(account~, session~, path=relative, scope~)
    }
  }
  let (open, dialog) = self.file_share_dialog.open_file(source)
  let (share, file_share_dialog) = dialog.update(
    dispatch.map(message => FileShareDialog(message)),
    @export_dialog.Share,
    account?=self.account,
    desktop=self.is_desktop,
  )
  (@cmd.batch([open, share]), { ..self, file_share_dialog, })
}

///|
/// Resolve menu targets against the owning workspace or Cloud session artifact
/// store without opening a preview. Rendered references have already removed
/// editor/Office location suffixes.
fn Model::workspace_file(self : Model, path : String) -> @common.Uri? {
  if self.session_file_target(path) is Some((root, relative)) {
    return Some(@resource.join_relative(root, Relative(relative)))
  }
  let ctx = file_ctx(self)
  guard ctx.root() is Some(root) else { return None }
  let artifact_root = match ctx.owner {
    Cloud(account~, session~) =>
      @resource.cloud_artifact_root(@cloud.cloud_origin, account, session)
    Host(_) => None
  }
  let file = if path.contains("://") {
    @common.Uri::parse(path) catch {
      _ => return None
    }
  } else if ctx.owner is @interop.Host(owner) &&
    (path.has_prefix("/") || path.clamped_view() =~ re"^[A-Za-z]:[\\/]") {
    guard @resource.of_path(owner.channel, @common.Uri::file(path).path)
      is Some(file) else {
      return None
    }
    file
  } else {
    guard @workspace_file_ref.parse(
        @workspace_file_ref.FenceLanguage,
        path,
        closed=true,
      )
      is Some(reference) else {
      return None
    }
    if ctx.owner is @interop.Cloud(..) &&
      reference.artifact_path() is Some(relative) {
      guard artifact_root is Some(artifact_root) else { return None }
      @resource.join_relative(artifact_root, Relative(relative))
    } else {
      let normalized = if ctx.owner is @interop.Cloud(..) {
        reference.normalized_path()
      } else {
        reference.path
      }
      @resource.join_relative(root, Relative(normalized))
    }
  }
  if @resource.relative_to(file, root) is Some(relative) && !relative.is_root() {
    return Some(file)
  }
  if artifact_root is Some(artifact_root) &&
    @resource.relative_to(file, artifact_root) is Some(relative) &&
    !relative.is_root() {
    return Some(file)
  }
  if self.host_session_artifact_root(file) is Some(_) {
    return Some(file)
  }
  None
}
