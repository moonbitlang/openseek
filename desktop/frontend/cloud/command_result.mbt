///|
/// Mark a programmatic submission without consuming or recovering the user's
/// editable draft. The shared composer owns recovery of the result itself.
pub fn Conversation::with_command_result(
  self : Conversation,
  before : Conversation,
  id : String,
) -> (Conversation, Bool) {
  let mut found = false
  let pending = self.pending.map(pending => {
    found = true
    { ..pending, result_id: Some(id), preserve_draft: true, }
  })
  let control_inputs = self.control_inputs.map(input => {
    if !before.control_inputs.any(old => old.key == input.key) {
      found = true
      { ..input, result_id: Some(id), preserve_draft: true, }
    } else {
      input
    }
  })
  (
    {
      ..self,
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
/// Mark a programmatic submission (such as a confirmed artifact follow-up) so
/// admission, preparation, and refusal leave the user's editable draft intact
/// without attaching a terminal command-result lifecycle.
pub fn Conversation::with_preserved_draft(
  self : Conversation,
  before : Conversation,
) -> (Conversation, Bool) {
  let mut found = false
  let outgoing = match self.outgoing {
    Some({ request, input: Prompt(content~, draft~, attachments~, ..), }) if self.outgoing !=
      before.outgoing => {
      found = true
      Some({
        request,
        input: Prompt(content~, draft~, attachments~, preserve_draft=true),
      })
    }
    other => other
  }
  let pending = match self.pending {
    Some(pending) if self.send_request != before.send_request ||
      self.pending != before.pending => {
      found = true
      Some({ ..pending, preserve_draft: true, })
    }
    other => other
  }
  let control_inputs = self.control_inputs.map(input => {
    if !before.control_inputs.any(old => old.key == input.key) {
      found = true
      { ..input, preserve_draft: true, }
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
