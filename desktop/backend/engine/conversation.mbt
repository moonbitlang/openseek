///|
/// Resolve a standalone conversation on the host that owns the session.
/// The initial lookup for a draft must not create any files.
pub async fn conversation_workspace(
  manager : EngineManager,
  payload : @protocol.ConversationWorkspacePayload,
) -> @protocol.ConversationWorkspaceReply {
  guard @session_store.conversation_scope(manager.workspaces) is Some(scope) else {
    raise EngineError(
      "cannot determine a conversation root: HOME is unavailable",
    )
  }
  let session = checked_session_id(payload.session)
  let guard_ = manager.begin_record_read(session)
  defer manager.end_record_read(session, guard_)
  scope.inspect_conversation(session, recreate=payload.recreate)
}
