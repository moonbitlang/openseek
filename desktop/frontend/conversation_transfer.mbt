///|
fn Model::session_import_target(
  self : Model,
  channel : @interop.ChannelId,
  workspace : @common.Uri,
) -> @session_import.HostTarget? {
  guard self.device_state(channel) is Some(dev) &&
    dev.has_workspace(workspace) &&
    !dev.is_chat_workspace(workspace) else {
    return None
  }
  Some({
    channel,
    connection_generation: dev.connection_generation,
    workspace: workspace.path,
    worktree_of: None,
  })
}

///|
/// The owner of the current Cloud chats or the unsent guest draft.
fn Model::cloud_account(self : Model) -> String? {
  if self.is_guest && self.account is None {
    return self.cloud.user_id
  }
  guard self.account is Some(account) &&
    self.cloud.user_id == Some(account.user.user_id) else {
    return None
  }
  self.cloud.user_id
}

///|
fn Conversation::export_source(
  self : Conversation,
  title : String,
) -> @protocol.SessionExportPayload {
  {
    session: self.session_id,
    workspace: self.project().path,
    title,
    archived: self.is_archived_read_only(),
  }
}
