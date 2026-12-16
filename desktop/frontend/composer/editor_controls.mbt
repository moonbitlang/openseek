///|
/// The operation a user would invoke from the current composer state.
#derive(Eq)
priv enum ActionIntent {
  SendPrompt
  RunShell
  SendFeedback
  SteerRun
  QueueInput
  SaveQueuedInput
  StopRun
  SetGoal
}

///|
/// Both renderers invoke the command associated with the same intent.
#derive(Eq)
priv struct ActionButton {
  intent : ActionIntent
  title : String
  disabled : Bool
}

///|
/// Editable state and user actions shared by native and browser inputs.
#derive(Eq)
priv struct EditorControls {
  identity : Identity
  root : @common.Uri?
  value : String
  goal_mode : Bool
  shell : Bool
  placeholder : String
  disabled : Bool
  menu_open : Bool
  tab_text : String?
  prediction : Bool
  history : Bool
  actions : Array[ActionButton]
  can_attach : Bool
  allow_images : Bool
}

///|
fn Entry::visible_completion(
  self : Entry,
  goal_mode : Bool,
  disabled~ : Bool = false,
) -> Completion? {
  // An unmatched slash query can gain options as controls become available.
  // It owns neither the overlay nor Enter until it actually has a row.
  match self.completion {
    Some(_) if goal_mode || disabled => None
    Some({ kind: SlashCommands(_), menu, }) if menu.items.is_empty() => None
    other => other
  }
}

///|
fn EditorControls::key_message(
  self : EditorControls,
  key : String,
  plain~ : Bool,
  submit~ : Bool,
  at_edge~ : () -> Bool = () => true,
) -> Msg? {
  guard !self.disabled else { return None }
  if self.menu_open {
    return match key {
      "ArrowDown" => Some(CompletionMove(1))
      "ArrowUp" => Some(CompletionMove(-1))
      "Tab" =>
        Some(
          match self.tab_text {
            Some(text) => TextChanged(text)
            None => CompletionAccept
          },
        )
      "Enter" if submit => Some(CompletionAccept)
      "Escape" => Some(CompletionDismiss)
      _ => None
    }
  }
  match key {
    "Tab" if plain && self.prediction => Some(PredictionAccepted)
    "Escape" if self.goal_mode => Some(GoalCancelled)
    "ArrowUp" | "ArrowDown" if plain && self.history && at_edge() =>
      Some(HistoryMoved(if key == "ArrowUp" { -1 } else { 1 }))
    "Enter" if submit => Some(SubmitRequested)
    _ => None
  }
}

///|
fn EditorControls::image_events(
  self : EditorControls,
  emit : @cmd.Emit[Msg],
) -> @cmd.Emit[@image_input.Event] {
  emit.map(event => ImageRead(self.identity, self.root, event))
}

///|
fn Entry::editor_controls(
  self : Entry,
  locale : @i18n.Locale,
  input : Input,
) -> EditorControls {
  let goal_mode = input.goal.draft is Some(_)
  let completion = self.visible_completion(
    goal_mode,
    disabled=input.presentation.disabled,
  )
  let prediction = self.prediction_text(input)
  let shell_command = input.shell_command(self.draft)
  let can_attach = (
      input.presentation.images_enabled ||
      (input.identity.owner.host() is Some(_) && input.root is Some(_))
    ) &&
    !input.presentation.disabled &&
    !goal_mode &&
    shell_command is None
  {
    value: if goal_mode {
      self.goal_draft.unwrap_or("")
    } else {
      self.draft.task
    },
    identity: self.identity(),
    root: self.root,
    goal_mode,
    shell: shell_command is Some(_),
    placeholder: if prediction is Some(text) {
      text
    } else if !goal_mode && self.submission_choice(input) is Some(choice) {
      match choice {
        SteerNow => ui(locale, SteerPlaceholder)
        QueueNext => ui(locale, QueuePlaceholder)
      }
    } else {
      input.presentation.placeholder
    },
    disabled: input.presentation.disabled,
    menu_open: completion is Some(_),
    prediction: prediction is Some(_),
    history: !input.presentation.disabled &&
    !goal_mode &&
    self.can_recall_history(input),
    tab_text: if completion is Some({ kind: SlashCommands(_), menu, }) &&
      menu.current() is Some(item) &&
      !(item.choice is PrepareCommand(_)) {
      Some(item.label)
    } else {
      None
    },
    actions: self.action_buttons(locale~, input),
    can_attach,
    allow_images: input.presentation.images_enabled,
  }
}

///|
fn Entry::action_buttons(
  locale~ : @i18n.Locale = English,
  self : Entry,
  input : Input,
) -> Array[ActionButton] {
  let goal_mode = input.goal.draft is Some(_)
  if goal_mode {
    guard !self.goal_draft.unwrap_or("").is_blank() else { return [] }
    return [
      {
        intent: SetGoal,
        title: ui(locale, SetGoal),
        disabled: input.presentation.disabled,
      },
    ]
  }
  let feedback_button : ActionButton? = self
    .feedback_submission(input)
    .map(submission => {
      intent: SendFeedback,
      title: ui(locale, SendLabel),
      disabled: submission is Disabled,
    })
  match input.presentation.primary_action {
    Send(available~) | SaveQueuedInput(available~) => {
      if feedback_button is Some(button) {
        return [button]
      }
      guard !self.draft.is_blank() ||
        !self.attachment_requests.is_empty() ||
        self.detached_submission is Some(_) else {
        return []
      }
      let label = if input.presentation.primary_action is SaveQueuedInput(..) {
        SaveQueued
      } else {
        SendLabel
      }
      [
        {
          intent: if input.presentation.primary_action is SaveQueuedInput(..) {
            SaveQueuedInput
          } else if input.shell_command(self.draft) is Some(_) {
            RunShell
          } else {
            SendPrompt
          },
          title: ui(locale, label),
          disabled: !available ||
          self.detached_submission is Some(_) ||
          self.image_reads > 0 ||
          !self.attachment_requests.all(request => {
            request.phase is AttachmentStaged(_)
          }) ||
          (
            input.shell_command(self.draft) is Some(command) &&
            command.is_blank()
          ),
        },
      ]
    }
    Running(can_stop~, submit~, ..) => {
      let submit = self.running_submit(submit)
      let actions : Array[ActionButton] = [
        { intent: StopRun, title: ui(locale, StopLabel), disabled: !can_stop, },
      ]
      if feedback_button is Some(button) {
        actions.push(button)
        return actions
      }
      // A draft keeps its submit action at the end, where Send was, even
      // while the run cannot take a follow-up yet; it stays disabled until it
      // can. Leaving the slot to Stop would turn a press aimed at Send into a
      // cancellation of the run that has just started.
      if !self.draft.is_blank() ||
        (
          self.owner is @interop.Cloud(..) &&
          !self.attachment_requests.is_empty()
        ) {
        let label = match submit {
          Steer => SteerTask
          Queue => QueueNextTurn
          SaveQueue => SaveQueued
        }
        actions.push({
          intent: match submit {
            Steer => SteerRun
            Queue => QueueInput
            SaveQueue => SaveQueuedInput
          },
          title: ui(locale, label),
          disabled: !self.can_send(input),
        })
      }
      actions
    }
  }
}
