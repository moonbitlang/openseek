///|
/// Mark a programmatic submission (such as a terminal command result or a
/// confirmed artifact follow-up) so admission, preparation, and refusal leave
/// the user's editable draft intact. When `result_id` is supplied, the
/// submission also carries its command-result settlement identity through
/// `outgoing`, `pending`, and control inputs.
pub fn Conversation::with_preserved_draft(
  self : Conversation,
  before : Conversation,
  result_id? : String,
) -> (Conversation, Bool) {
  let mut found = false
  let outgoing = match self.outgoing {
    Some({ request, input: Prompt(content~, draft~, attachments~, ..), }) if before.outgoing.map(o => {
          o.request
        },
      ) !=
      Some(request) => {
      found = true
      Some({
        request,
        input: Prompt(
          content~,
          draft~,
          attachments~,
          preserve_draft=true,
          result_id~,
        ),
      })
    }
    other => other
  }
  let pending = match self.pending {
    Some(pending) if self.send_request != before.send_request ||
      (before.pending is None && self.pending is Some(_)) => {
      found = true
      Some({ ..pending, result_id, preserve_draft: true, })
    }
    other => other
  }
  let control_inputs = self.control_inputs.map(input => {
    if !before.control_inputs.any(old => old.key == input.key) {
      found = true
      { ..input, result_id, preserve_draft: true, }
    } else {
      input
    }
  })
  (
    {
      ..self,
      outgoing,
      pending,
      control_inputs,
      queue_edit: before.queue_edit,
      initial_submission: before.initial_submission,
      initial_attachments: before.initial_attachments,
    },
    found,
  )
}

///|
/// Derive `(owner, result_id, applied)` settlements from one Cloud state
/// transition so terminal command results settle exactly once across `outgoing`,
/// `pending`, `Steer`, and `QueueAdd` (including direct `task_started`
/// promotion).
pub fn command_result_settlements(
  before : State,
  after : State,
  message : Msg,
) -> Array[(@interop.ConversationIdentity, String, Bool)] {
  // Same-account token refresh resets the Cloud epoch and discards unsent
  // outgoing prompts while keeping the user's composer entries alive. Recover
  // those unsent results once; distinct accounts and transmitted pending
  // requests remain fenced.
  if message is AccountChanged(Some(next_user)) &&
    before.user_id == Some(next_user) &&
    after.user_id == Some(next_user) &&
    before.epoch != after.epoch {
    let settlements : Array[(@interop.ConversationIdentity, String, Bool)] = []
    for session, previous in before.conversations {
      if !after.retired.contains(session) &&
        previous.outgoing is Some({ input: Prompt(result_id=Some(id), ..), .. }) {
        settlements.push(
          (@interop.Cloud(account=next_user, session~), id, false),
        )
      }
    }
    return settlements
  }
  guard before.epoch == after.epoch &&
    before.user_id == after.user_id &&
    before.user_id is Some(account) else {
    return []
  }
  let settlements : Array[(@interop.ConversationIdentity, String, Bool)] = []
  for session, previous in before.conversations {
    guard after.conversations.get(session) is Some(current) else { continue }
    if current == previous {
      continue
    }
    let owner = @interop.Cloud(account~, session~)
    if previous.outgoing
      is Some({ request, input: Prompt(result_id=Some(id), ..), }) {
      let still_outgoing = current.outgoing.map(o => o.request) == Some(request)
      let promoted_to_pending = current.pending
        is Some({ result_id: Some(pid), .. }) &&
        pid == id
      if !still_outgoing && !promoted_to_pending {
        settlements.push((owner, id, false))
      }
    }
    if previous.pending is Some({ result_id: Some(id), known_tasks, phase, .. }) {
      let failed = message is SendFailed(epoch, target, request, _) &&
        epoch == before.epoch &&
        target == session &&
        request == previous.send_request
      let admitted = phase is Dispatched &&
        current.pending is None &&
        (
          current.task.map_or(false, task => !known_tasks.contains(task)) ||
          current.records.any(record => {
            record.kind == "user" && !known_tasks.contains(record.task_id)
          })
        )
      if failed ||
        admitted ||
        (!(phase is Dispatched) && current.pending is None) {
        settlements.push((owner, id, admitted))
      }
    }
    for input in previous.control_inputs {
      guard input.result_id is Some(id) else { continue }
      let remaining = current.control_inputs
        .iter()
        .find_first(item => item.key == input.key)
      let applied = match input.operation {
        QueueAdd(id=queue_id, ..) => {
          let promoted = match message {
            WatchEvent(epoch, target, _, EngineEvent(event))
            | StreamEvent(epoch, target, _, event) if epoch == before.epoch &&
              target == session &&
              event.kind == "task_started" &&
              current.task == Some(event.task_id) &&
              event.data
              is {
                "submission_id": String(sub_id),
                "previous_task_id": String(prev_task),
                ..
              } => sub_id == queue_id && prev_task == input.task_id
            _ => false
          }
          current.control.map_or(false, state => {
            state.queue.any(item => item.id == queue_id)
          }) ||
          remaining.map_or(false, item => item.acknowledged) ||
          promoted
        }
        Steer(submission_id~, ..) =>
          match message {
            WatchEvent(_, target, _, NativeEvent(frame)) if target == session &&
              frame.task_id == Some(input.task_id) =>
              @wire.parse(frame.data)
              is Some(@wire.SteerApplied(submission_id=received, ..)) &&
              received == Some(submission_id)
            _ =>
              current.control.map_or(false, state => {
                state.steers.any(receipt => {
                  receipt.submission_id == submission_id &&
                  receipt.status is Applied
                })
              })
          }
        _ => false
      }
      if applied ||
        remaining is None ||
        remaining.map_or(false, item => item.unknown) {
        settlements.push((owner, id, applied))
      }
    }
  }
  settlements
}
