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
  let submitted_draft = prompt.result_id is None
  (
    {
      ..self,
      sending: false,
      pending: None,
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
fn Conversation::acknowledge_prompts(
  self : Conversation,
  records : Array[Record],
  skipped_offset? : Int32,
) -> Conversation {
  guard !self.admitted_prompts.is_empty() else { return self }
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
  { ..self, admitted_prompts, }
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
    let body : Json = match creation.github_resource {
      Some((repo, branch)) =>
        {
          "creation_id": Json(creation.creation_id),
          "approval": Json(creation.approval),
          "github_resource": { "repo": Json(repo), "branch": Json(branch) },
        }
      None => { "approval": Json(creation.approval) }
    }
    return (
      {
        ..next,
        creation: Some({ ..creation, request: submission.request, navigation, }),
      },
      run(emit, () => {
        Created(
          self.epoch,
          submission.request,
          required_string(
            request(cloud_origin, "/v1/sessions", Post, token~, body~),
            "id",
          ),
        ) catch {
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
    Prompt(content~, draft~, attachments~) => {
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
          stage: @transcript.Starting,
          step: None,
          started_ms: None,
          tokens: 0,
        }),
        history_required: true,
        notice: None,
        pending: Some({
          content,
          preview: prompt_preview(draft, attachments),
          known_tasks: tasks,
          first_history_offset: conversation.history_window.first_prompt_offset(),
          result_id: None,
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
            let content = prompt_content(prepared)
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
