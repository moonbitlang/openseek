///|
/// User turns submitted by this page that still await their history row.
/// Follow-ups and controls have their own presentation in the composer.
pub fn Conversation::prompt_previews(
  self : Conversation,
) -> Array[(Int32, @composer.Draft)] {
  let previews = self.admitted_prompts.map(prompt => {
    (prompt.request, prompt.draft)
  })
  guard self.notice is None else { return previews }
  if self.outgoing
    is Some({ request, input: Prompt(draft~, attachments~, ..), }) {
    previews.push((request, prompt_preview(draft, attachments)))
  } else if self.pending is Some(prompt) {
    previews.push((self.send_request, prompt.preview))
  }
  previews
}

///|
fn Submission::preserves_draft(self : Submission) -> Bool {
  self.preserve_draft || self.result_id is Some(_)
}

///|
fn Conversation::admit_prompt(
  self : Conversation,
  task : String?,
) -> (Conversation, Bool) {
  guard self.pending is Some(prompt) &&
    task is Some(task) &&
    !prompt.known_tasks.contains(task) else {
    return (self, false)
  }
  // A new task while we are still preparing must belong to another
  // submission. Restore this draft before its next upload can be scheduled.
  guard prompt.phase is Dispatched else {
    return (
      self.cancel_input(Turn(self.send_request), Some(Notice::Failure(Busy))),
      false,
    )
  }
  let recorded = self.records.any(record => {
    record.kind == "user" && record.task_id == task
  })
  let admitted_prompts = if recorded {
    self.admitted_prompts
  } else {
    [
      ..self.admitted_prompts,
      {
        task,
        request: self.send_request,
        draft: prompt.preview,
        next_history_offset: prompt.first_history_offset,
      },
    ]
  }
  let submitted_draft = !prompt.preserves_draft()
  (
    {
      ..self,
      sending: false,
      pending: None,
      admitted_prompts,
      submission_sequence: self.submission_sequence +
      (if submitted_draft { 1 } else { 0 }),
      initial_submission: if submitted_draft {
        None
      } else {
        self.initial_submission
      },
      initial_attachments: if submitted_draft {
        []
      } else {
        self.initial_attachments
      },
    },
    true,
  )
}

///|
/// Retain a queued follow-up in the transcript when the server promotes it to a
/// new task before the next history page lands its authoritative user record.
fn Conversation::promote_queued_prompt(
  self : Conversation,
  task : String,
  request : Int32,
  submission_id? : String,
  next_queue? : Array[QueueEntry],
) -> (Conversation, Bool) {
  guard !self.records.any(record => {
      record.kind == "user" && record.task_id == task
    }) &&
    !self.admitted_prompts.any(prompt => prompt.task == task) else {
    return (self, false)
  }
  let promoted_content : @wire.Content? = match submission_id {
    Some(id) =>
      match
        self.control.bind(ctrl => {
          ctrl.queue.iter().find_first(item => item.id == id)
        }) {
        Some(entry) => Some(entry.content)
        None =>
          self.control_inputs
          .iter()
          .find_first(input => {
            input.phase is Dispatched &&
            input.submission_id() == id &&
            input.operation is QueueAdd(..)
          })
          .bind(input => {
            match input.operation {
              QueueAdd(content~, ..) => Some(content)
              _ => None
            }
          })
      }
    None =>
      match (self.control, next_queue) {
        (Some(prev_ctrl), Some(after)) =>
          prev_ctrl.queue
          .get(0)
          .filter(head => !after.any(item => item.id == head.id))
          .map(head => head.content)
        _ => None
      }
  }
  guard promoted_content is Some(content) else { return (self, false) }
  (
    {
      ..self,
      admitted_prompts: [
        ..self.admitted_prompts,
        {
          task,
          request,
          draft: control_draft(content),
          next_history_offset: self.history_window.first_prompt_offset(),
        },
      ],
    },
    true,
  )
}

///|
fn has_recorded_steer(
  records : Array[Record],
  events : Array[@protocol.SessionEvent],
  task : String,
  submission_id : String,
) -> Bool {
  records.any(record => {
    record.task_id == task &&
    (
      record.kind == "task_finished" ||
      (
        record.kind == "user" &&
        record.data is { "submission_id": String(id), .. } &&
        id == submission_id
      )
    )
  }) ||
  events.any(event => {
    event.item is @protocol.User({ submission_id: Some(id), .. }) &&
    id == submission_id
  })
}

///|
/// Keep an applied mid-turn steer visible in the transcript after it leaves the
/// composer's pending-steer panel until history returns its durable user record.
fn Conversation::admit_steer(
  self : Conversation,
  task : String,
  input : ControlInput,
) -> Conversation {
  let submission_id = input.submission_id()
  guard input.draft is Some(draft) &&
    !self.admitted_steers.any(steer => steer.submission_id == submission_id) &&
    !has_recorded_steer(
      self.records,
      self.document.events.unwrap_or([]),
      task,
      submission_id,
    ) else {
    return self
  }
  {
    ..self,
    admitted_steers: [
      ..self.admitted_steers,
      {
        task,
        submission_id,
        draft: prompt_preview(draft, input.attachments),
        after_pending_assistants: self.pending_assistants.length(),
      },
    ],
  }
}

///|
fn Conversation::acknowledge_prompts(
  self : Conversation,
  records : Array[Record],
  events~ : Array[@protocol.SessionEvent] = [],
  skipped_offset? : Int32,
) -> Conversation {
  guard !self.admitted_prompts.is_empty() || !self.admitted_steers.is_empty() else {
    return self
  }
  let admitted_prompts = self.admitted_prompts.filter_map(prompt => {
    if records.any(record => {
        record.kind == "user" && record.task_id == prompt.task
      }) {
      None
    } else if skipped_offset == Some(prompt.next_history_offset) &&
      !records.is_empty() &&
      records.all(record => record.task_id != prompt.task) {
      // This one-turn page belongs to another task. A failed or incomplete
      // read of the owning turn stays eligible for the next revalidation.
      Some({ ..prompt, next_history_offset: prompt.next_history_offset + 1, })
    } else {
      Some(prompt)
    }
  })
  let admitted_steers = if skipped_offset is Some(_) {
    self.admitted_steers
  } else {
    self.admitted_steers.filter(steer => {
      !has_recorded_steer(records, events, steer.task, steer.submission_id)
    })
  }
  { ..self, admitted_prompts, admitted_steers, }
}

///|
/// Files awaiting upload have a selected name before they have a workspace path.
fn prompt_preview(
  draft : @composer.Draft,
  files : Array[@protocol.AttachmentSource],
) -> @composer.Draft {
  guard !files.is_empty() else { return draft }
  let lines = files.map(file => {
    match file {
      AttachmentBytes(name~, ..) => name
      AttachmentPath(path) => path
    }
  })
  if !draft.task.is_empty() {
    lines.push(draft.task)
  }
  { ..draft, task: lines.join("\n"), }
}

///|
priv struct CreatedSession {
  id : String
}

///|
impl FromJson for CreatedSession with fn from_json(json, path) {
  guard json is { "id": String(id), .. } else {
    raise @json.JsonDecodeError((path, "expected created session ID"))
  }
  { id, }
}

///|
impl ToJson for Creation with fn to_json(self) {
  let body : Map[String, Json] = { "approval": Json(self.approval) }
  match self.destination {
    Independent => ()
    ExistingProject(id) => {
      body["project_id"] = Json(id.0)
      if self.worktree.wants_fresh() {
        body["worktree"] = true
        body["creation_id"] = Json(self.creation_id)
      }
    }
  }
  Json::object(body)
}

///|
/// Keep one pending command on the conversation across session creation.
fn State::submit_command(
  self : State,
  session : String,
  submission : PendingCommand,
  emit : @cmd.Emit[Msg],
  token : String,
  navigation : Int32,
) -> (State, @cmd.Cmd) {
  let conversation = self.conversations[session]
  guard conversation.outgoing is None else { return (self, @cmd.none) }
  let next = { ..self, sequence: submission.request, notice: None, }.replace(
    session,
    { ..conversation, outgoing: Some(submission), notice: None, },
  )
  if self.creation is Some(creation) && creation.id == session {
    let body = ToJson::to_json(creation)
    return (
      {
        ..next,
        creation: Some({ ..creation, request: submission.request, navigation, }),
      },
      run(emit, () => {
        try {
          let reply : CreatedSession = @json.from_json(
            request(cloud_origin, "/v1/sessions", Post, token~, body~),
          )
          Created(self.epoch, submission.request, reply.id)
        } catch {
          @json.JsonDecodeError(_) =>
            CreateFailed(self.epoch, submission.request, Malformed)
          @cloud_client.RequestError(Busy) if creation.worktree.wants_fresh() =>
            CreateFailed(self.epoch, submission.request, WorktreeCreationFailed)
          @cloud_client.RequestError(error) =>
            CreateFailed(self.epoch, submission.request, error)
          _ => CreateFailed(self.epoch, submission.request, Unreachable)
        }
      }),
    )
  }
  next.send_pending(session, Some(token), emit)
}

///|
fn State::reject_outgoing(
  self : State,
  id : String,
  submission : PendingCommand,
  error : Failure,
  emit : @cmd.Emit[Msg],
) -> (State, @cmd.Cmd) {
  let conversation = self.conversations[id]
  let next = self.replace(id, {
    ..conversation,
    outgoing: None,
    controls: match submission.input {
      Native(command) =>
        conversation.controls.delivered(
          command,
          submission.request.to_string(),
          @engine_session.Rejected,
        )
      Prompt(..) | Terminal(_) => conversation.controls
    },
    notice: match submission.input {
      Prompt(..) | Native(_) => Some(Notice::Failure(error))
      Terminal(_) => None
    },
  })
  (
    next,
    match submission.input {
      Terminal(shell) => emit(TerminalFailed(self.epoch, shell, error))
      _ => @cmd.none
    },
  )
}

///|
/// A draft can wait for observation, client tools or the assigned checkout.
/// Whichever arrives last performs the only HTTP handoff.
fn State::send_pending(
  self : State,
  session : String,
  token : String?,
  emit : @cmd.Emit[Msg],
) -> (State, @cmd.Cmd) {
  guard token is Some(token) &&
    !self.is_draft(session) &&
    !self.checking(session) &&
    self.conversations.get(session) is Some(conversation) else {
    return (self, @cmd.none)
  }
  guard conversation.outgoing is Some(submission) else {
    return (self, @cmd.none)
  }
  if !self.checkout_ready(session) {
    return self.reject_outgoing(session, submission, WorktreeUnavailable, emit)
  }
  guard submission.input is Terminal(_) ||
    (
      conversation.last_seq is Some(_) &&
      (!self.client_tools || conversation.client_tools_ready)
    ) else {
    return (self, @cmd.none)
  }
  let request = submission.request
  if submission.input is Terminal(shell) {
    return (
      self.replace(session, { ..conversation, outgoing: None, }),
      emit(TerminalReady(self.epoch, session, shell)),
    )
  }
  let conversation = {
    // Fence history reads begun before this command, including its refusal.
    ..conversation.fence_history(request),
    outgoing: None,
    watch_status: Watching,
  }
  let conversation = match submission.input {
    Native(_) | Terminal(_) => conversation
    Prompt(content~, draft~, attachments~, preserve_draft~, result_id~) => {
      let tasks = conversation.records
        .filter(record => record.kind == "user")
        .map(record => record.task_id)
      for prompt in conversation.admitted_prompts {
        tasks.push(prompt.task)
      }
      if conversation.task is Some(task) && !tasks.contains(task) {
        tasks.push(task)
      }
      {
        ..conversation.clear_progress(),
        send_request: request,
        sending: true,
        heartbeat: Some({
          stage: @transcript.Working,
          step: None,
          started_ms: None,
          tokens: 0,
        }),
        history_required: true,
        notice: None,
        pending: Some({
          content,
          preview: prompt_preview(draft, attachments),
          phase: InputPhase::new(draft, attachments),
          known_tasks: tasks,
          first_history_offset: conversation.history_window.first_prompt_offset(),
          result_id,
          preserve_draft,
        }),
      }
    }
  }
  let next = self.replace(session, conversation)
  let (command, task) = match submission.input {
    Native(command) =>
      (command, conversation.control.bind(c => c.active_task_id))
    Prompt(content~, ..) if conversation.pending
      is Some({ phase: Dispatched, .. }) =>
      (@wire.Prompt(content~, submission_id=None), None)
    Prompt(..) | Terminal(_) => return (next, @cmd.none)
  }
  (next, next.deliver_command(session, request, command, task, token, emit))
}

///|
#derive(Eq)
pub enum SubmissionTarget {
  Turn(Int32)
  Followup(String, String)
}

///|
/// Both a first prompt and a follow-up own their input until HTTP handoff.
/// There is no second queue of file operations or completed uploads.
fn Conversation::each_unsent(
  self : Conversation,
  visit : (SubmissionTarget, InputPhase) -> Unit,
) -> Unit {
  if self.pending is Some(prompt) && !(prompt.phase is Dispatched) {
    visit(Turn(self.send_request), prompt.phase)
  }
  for input in self.control_inputs {
    if !(input.phase is Dispatched) {
      visit(Followup(input.task_id, input.key), input.phase)
    }
  }
}

///|
fn Conversation::cancel_input(
  self : Conversation,
  target : SubmissionTarget,
  notice : Notice?,
) -> Conversation {
  match target {
    Turn(_) => {
      let chat = if self.generating { self } else { self.clear_progress() }
      {
        ..chat,
        sending: false,
        pending: None,
        notice,
        history_required: chat.generating,
      }
    }
    Followup(_, key) => self.reject_control(key, notice)
  }
}

///|
fn State::finish_input(
  self : State,
  session : String,
  target : SubmissionTarget,
  result : Result[@wire.Content, Failure],
  token : String,
  emit : @cmd.Emit[Msg],
) -> (State, @cmd.Cmd) {
  guard self.conversations.get(session) is Some(chat) else {
    return (self, @cmd.none)
  }
  let current = match target {
    Turn(request) => {
      guard chat.sending &&
        chat.send_request == request &&
        chat.pending is Some(prompt) &&
        !(prompt.phase is Dispatched) else {
        return (self, @cmd.none)
      }
      chat.task.map_or(true, task => prompt.known_tasks.contains(task))
    }
    Followup(task, key) => {
      guard chat.control_inputs.any(input => {
        input.key == key &&
        input.task_id == task &&
        !(input.phase is Dispatched)
      }) else {
        return (self, @cmd.none)
      }
      chat.task == Some(task)
    }
  }
  let fail = (error : Failure) => {
    let notice = if error is WorktreeUnavailable &&
      self.checkout_missing(session) {
      None
    } else {
      Some(Notice::Failure(error))
    }
    let next = self.replace(session, chat.cancel_input(target, notice))
    match error {
      Unauthorized => ({ ..next, needs_sign_in: true, }, @cmd.none)
      Busy => next.load(session, Some(token), emit)
      WorktreeUnavailable if result is Err(_) =>
        next.load_checkout(session, Some(token), emit, reason=Refused)
      _ => (next, @cmd.none)
    }
  }
  guard current && self.can_compose(session) else { return fail(Busy) }
  let content = match result {
    Err(error) => return fail(error)
    Ok(content) => content
  }
  let waiting = self.checking(session)
  if !waiting && !self.checkout_ready(session) {
    return fail(WorktreeUnavailable)
  }
  let phase = if waiting { Prepared(content) } else { Dispatched }
  match target {
    Turn(request) => {
      let pending = { ..chat.pending.unwrap(), content, phase, }
      let next = self.replace(session, { ..chat, pending: Some(pending), })
      if waiting {
        return (next, @cmd.none)
      }
      (
        next,
        next.deliver_command(
          session,
          request,
          @wire.Prompt(content~, submission_id=None),
          None,
          token,
          emit,
        ),
      )
    }
    Followup(_, key) => {
      let inputs = chat.control_inputs.map(input => {
        if input.key != key {
          return input
        }
        let operation = match input.operation {
          Steer(..) => Steer(submission_id=key, content~)
          QueueAdd(..) => QueueAdd(id=key, content~)
          QueueEdit(id~, ..) => QueueEdit(id~, content~)
          other => other
        }
        { ..input, operation, phase, }
      })
      let input = inputs.iter().find_first(input => input.key == key).unwrap()
      let next = self.replace(session, { ..chat, control_inputs: inputs, })
      if waiting {
        return (next, @cmd.none)
      }
      (next, next.deliver_control(session, input, token, emit))
    }
  }
}

///|
fn State::deliver_command(
  self : State,
  session : String,
  request : Int32,
  command : @wire.Command,
  task_id : String?,
  token : String,
  emit : @cmd.Emit[Msg],
) -> @cmd.Cmd {
  run(emit, () => {
    let result = Ok(
      send_command(token, session, command, task_id?, client_id?=self.client_id),
    ) catch {
      @cloud_client.RequestError(failure) => Err(failure)
      _ => Err(Unreachable)
    }
    match (command, result) {
      (@wire.Prompt(..), Ok(Accepted)) =>
        SendAccepted(self.epoch, session, request)
      (@wire.Prompt(..), Ok(Rejected(_))) =>
        SendFailed(self.epoch, session, request, Busy)
      (@wire.Prompt(..), Err(error)) =>
        SendFailed(self.epoch, session, request, error)
      (_, Ok(reply)) =>
        CommandFinished(
          self.epoch,
          session,
          request.to_string(),
          command,
          reply,
        )
      (_, Err(error)) =>
        CommandFailed(self.epoch, session, request.to_string(), command, error)
    }
  })
}

///|
/// A checkout can be shared. Cancel unsent inputs on loss and resume only
/// those that actually waited for a fresh read, never a dispatched command.
fn State::reconcile_inputs(
  self : State,
  before : State,
  token : String,
  emit : @cmd.Emit[Msg],
) -> (State, @cmd.Cmd) {
  let commands = []
  let mut state = self
  for session, chat in self.conversations {
    guard self.checkout_project(session) is Some(project) &&
      (
        before.worktrees.get(project) != self.worktrees.get(project) ||
        before.checking(session)
      ) else {
      continue
    }
    let checking = self.checking(session)
    let waited = before.checking(session)
    if !(self.binding(session) is Some({ present: true, .. })) &&
      before.binding(session) is Some({ present: true, .. }) {
      let mut cancelled = { ..chat, checkout_version: self.sequence, }
      chat.each_unsent((target, _) => {
        cancelled = cancelled.cancel_input(target, None)
      })
      state = state.replace(session, cancelled)
    } else if waited && self.checkout_ready(session) {
      chat.each_unsent((target, phase) => {
        if phase is Prepared(content) {
          let (next, cmd) = state.finish_input(
            session,
            target,
            Ok(content),
            token,
            emit,
          )
          commands.push(cmd)
          state = next
        }
      })
    }
    if !checking && chat.outgoing is Some(_) {
      let (next, command) = state.send_pending(session, Some(token), emit)
      commands.push(command)
      state = next
    }
  }
  (state, @cmd.batch(commands))
}
