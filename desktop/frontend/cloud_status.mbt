///|
/// Whether the active Cloud conversation settled on a context-yield checkpoint
/// and can offer the composer's "Continue" notice.
fn Model::cloud_context_yielded(self : Model) -> Bool {
  guard self.account is Some(account) &&
    self.cloud.user_id == Some(account.user.user_id) else {
    return false
  }
  if self.cloud.needs_sign_in || self.cloud_draft_identity() is Some(_) {
    return false
  }
  guard self.cloud_identity() is Some(_) else { return false }
  guard self.cloud_conversation() is Some(conversation) else { return false }
  if conversation.notice is Some(_) ||
    (conversation.loading && !conversation.is_sending_prompt()) ||
    self.cloud_archived() ||
    conversation.generating ||
    conversation.is_sending_prompt() {
    return false
  }
  cloud_recorded_outcome(conversation) is Some(ContextYield)
}

///|
fn cloud_recorded_outcome(conversation : @cloud.Conversation) -> RunOutcome? {
  let mut outcome : RunOutcome? = None
  for record in conversation.records {
    outcome = cloud_record_outcome(outcome, record.kind, record.data)
  }
  for event in conversation.events {
    outcome = cloud_record_outcome(outcome, event.kind, event.data)
  }
  outcome
}

///|
/// A task's outer status describes orchestration; its existing result carries
/// the engine outcome, including a successful checkpoint rather than completion.
fn cloud_record_outcome(
  previous : RunOutcome?,
  kind : String,
  data : Json,
) -> RunOutcome? {
  match kind {
    "user" | "task_started" => None
    "task_finished" => {
      if data
        is {
          "status": "failed",
          "result": { "status": "ok" | "completed", .. },
          ..
        } {
        return Some(RunFailed)
      }
      let status = match data {
        { "result": { "status": String(status), .. }, .. } => status
        { "status": String(status), .. } => status
        _ => return Some(RunFailed)
      }
      match status {
        "ok" | "completed" => Some(Completed)
        "failed" => Some(RunFailed)
        "interrupted" => Some(Aborted)
        other => Some(RunOutcome::parse(other))
      }
    }
    _ => previous
  }
}
