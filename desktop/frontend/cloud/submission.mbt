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
// Keep edits made during a submission separate, even when the user undoes
// the very edit awaiting acknowledgement. A retry composes both again.
pub fn Conversation::with_pdf_edit(
  self : Conversation,
  update : @mention_context.PdfEditUpdate,
) -> Conversation {
  let edits = if update is Pending(edit) &&
    (
      self.pending is Some({ pdf_edits: [_, ..], .. }) ||
      self.control_inputs.any(i => !i.acknowledged && !i.pdf_edits.is_empty())
    ) {
    [..self.pdf_manual_edits, edit]
  } else {
    update.apply(self.pdf_manual_edits)
  }
  { ..self, pdf_manual_edits: edits, }
}

///|
// The wire prompt may combine or cancel edits with an older queued message.
// Consume only the original local entries captured at submission.
fn Conversation::remaining_pdf_edits(
  self : Conversation,
  sent : Array[@mention_context.PdfManualEdit],
) -> Array[@mention_context.PdfManualEdit] {
  if sent.is_empty() {
    return self.pdf_manual_edits
  }
  // New edits were appended. A source sync may already have removed some
  // entries from the submitted prefix, so consume each at most once.
  let mut first = 0
  for edit in sent {
    if first < self.pdf_manual_edits.length() &&
      physical_equal(self.pdf_manual_edits[first], edit) {
      first += 1
    }
  }
  @mention_context.compose_pdf_manual_edits(
    [],
    self.pdf_manual_edits[first:].to_owned(),
  )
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
      pdf_manual_edits: self.remaining_pdf_edits(prompt.pdf_edits),
      admitted_prompts,
      uploads: [],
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
            input.submission_id() == id && input.operation is QueueAdd(..)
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
    ImportGithub(repo, branch) => {
      body["creation_id"] = Json(self.creation_id)
      body["github_resource"] = { "repo": Json(repo), "branch": Json(branch) }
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
/// Called once observation is ready; reconnecting never repeats an HTTP handoff.
fn State::send_pending(
  self : State,
  session : String,
  token : String?,
  emit : @cmd.Emit[Msg],
) -> (State, @cmd.Cmd) {
  let conversation = self.conversations[session]
  guard token is Some(token) && conversation.outgoing is Some(submission) else {
    return (self, @cmd.none)
  }
  guard !self.client_tools ||
    conversation.client_tools_ready ||
    submission.input is Terminal(_) else {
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
          pdf_edits: conversation.pdf_manual_edits,
          content,
          preview: prompt_preview(draft, attachments),
          known_tasks: tasks,
          first_history_offset: conversation.history_window.first_prompt_offset(),
          result_id,
          preserve_draft,
        }),
      }
    }
  }
  let effect = @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result : Result[ControlResult, Failure] = try {
        let (command, task_id) = match submission.input {
          Native(command) =>
            (command, conversation.control.bind(c => c.active_task_id))
          Terminal(_) => return
          Prompt(draft~, attachments~, ..) => {
            let prepared = prepare_submission(
              token,
              session,
              draft,
              attachments,
              conversation.uploads,
              (source, path) => {
                scheduler.add(
                  emit(
                    AttachmentStored(self.epoch, session, request, source, path),
                  ),
                )
              },
            )
            let content = conversation.prompt_content(prepared)
            scheduler.add(
              emit(
                MessagePrepared(self.epoch, session, request, prepared, content),
              ),
            )
            (@wire.Prompt(content~, submission_id=None), None)
          }
        }
        Ok(
          send_command(
            token,
            session,
            command,
            task_id?,
            client_id?=self.client_id,
          ),
        )
      } catch {
        @cloud_client.RequestError(failure) => Err(failure)
        _ => Err(Unreachable)
      }
      let message = match (submission.input, result) {
        (Terminal(_), _) => return
        (Native(command), Ok(result)) =>
          CommandFinished(
            self.epoch,
            session,
            request.to_string(),
            command,
            result,
          )
        (Native(command), Err(failure)) =>
          CommandFailed(
            self.epoch,
            session,
            request.to_string(),
            command,
            failure,
          )
        (Prompt(..), Ok(Accepted)) => SendAccepted(self.epoch, session, request)
        (Prompt(..), Ok(Rejected(_))) =>
          SendFailed(self.epoch, session, request, Busy)
        (Prompt(..), Err(failure)) =>
          SendFailed(self.epoch, session, request, failure)
      }
      scheduler.add(emit(message))
    })
    |> ignore
  })
  (self.replace(session, conversation), effect)
}
