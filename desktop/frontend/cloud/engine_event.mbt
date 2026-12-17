///|
/// The Cloud envelope carries routing and order only. Decode native payloads
/// through Local's wire parser and presentation decoder, without rebuilding
/// engine JSON from Cloud-specific event names.
fn State::engine_event(
  self : State,
  session : String,
  frame : EngineFrame,
  token : String?,
  emit : @cmd.Emit[Msg],
  signed_in~ : Bool = true,
) -> (State, @cmd.Cmd, String?) {
  let conversation = self.conversations[session]
  guard frame.session_id == session &&
    conversation.last_seq is Some(seq) &&
    frame.seq > seq else {
    return (self, @cmd.none, None)
  }
  let conversation = { ..conversation, last_seq: Some(frame.seq), }
  let next = self.replace(session, conversation)
  guard @wire.parse(frame.data) is Some(event) else {
    // Local also ignores unrecognized native events.
    return (next, @cmd.none, None)
  }
  match event {
    @wire.JobsSnapshot(request_id~, ..)
    | @wire.JobStopResult(request_id~, ..) => {
      if conversation.stream is Some(stream) &&
        stream.job_replies.get(request_id) is Some(reply) {
        ignore(reply.try_put(event) catch { _ => false })
      }
      return (next, @cmd.none, None)
    }
    _ => ()
  }
  if event is @wire.PredictionResult(source_sequence~, outcome~) {
    // Prediction ownership is the native log frontier, including results that
    // arrive after their task ends or ahead of a pending history response.
    return (
      next.replace(
        session,
        conversation.with_prediction(Some({ source_sequence, outcome, })),
      ),
      @cmd.none,
      None,
    )
  }
  if event is @wire.SessionTitleUpdated(title~) {
    let renaming = match next.metadata_saves.get(session) {
      Some({ edit: Rename(_), .. }) => true
      _ => false
    }
    if renaming {
      return (next, @cmd.none, None)
    }
    let mut changed = false
    let sessions = next.sessions.map(item => {
      if item.id == session && item.title != Some(title) {
        changed = true
        { ..item, title: Some(title), }
      } else {
        item
      }
    })
    if !changed {
      return (next, @cmd.none, None)
    }
    let next = { ..next, sessions, list_etag: None, }
    let next = if next.list_status is ForegroundRefreshing {
      let request = next.sequence + 1
      { ..next, sequence: request, list_request: request, list_status: Idle, }
    } else {
      next
    }
    let titles = next.cache_titles(token, sessions)
    return (next, titles, None)
  }
  let conversation = match event {
    @wire.SteerApplied(submission_id~, ..) if frame.task_id is Some(task) =>
      conversation.steer_receipt(task, submission_id, false)
    @wire.SteerDropped(submission_id~, ..) if frame.task_id is Some(task) =>
      conversation.steer_receipt(task, submission_id, true)
    _ => conversation
  }
  let next = next.replace(session, conversation)
  guard frame.task_id is None || frame.task_id == conversation.task else {
    // Receipts can settle their own input after a new task starts, but must
    // not replace the new task's run state or provisional text.
    return (next, @cmd.none, None)
  }
  guard @engine_session.is_idle_event(event) ||
    (frame.task_id is Some(_) && conversation.generating) else {
    return (next, @cmd.none, None)
  }
  // The command may have been accepted before the model refused the turn.
  if !signed_in &&
    event
    is @wire.TurnFailed(
      http_status=Some(402),
      error_code=Some("insufficient_credits"),
      ..
    ) {
    return ({ ..next, needs_sign_in: true, }, @cmd.none, None)
  }
  let conversation = conversation.command_event(event)
  let conversation = if frame.task_id is Some(_) ||
    event
    is (@wire.CompactionStarted(..)
    | @wire.CompactionFinished(..)
    | @wire.AutoCompactionFinished(..)
    | @wire.CompactionFailed(..)) {
    conversation.live_progress(
      event,
      if conversation.live_task is Some(_) &&
        conversation.live_task == frame.task_id {
        None
      } else {
        Some(self.sequence + 1)
      },
    )
  } else {
    conversation
  }
  let next = next.replace(session, conversation)
  if @engine_session.refreshes_history(event) {
    // Live semantic events are not a second durable transcript. Refresh the
    // unchanged history source, as Local renders canonical session records.
    let (next, command) = next.load(session, token, emit)
    (next, command, None)
  } else {
    (next, @cmd.none, None)
  }
}
