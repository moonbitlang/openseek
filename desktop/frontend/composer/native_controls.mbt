///|
/// The editor text has its own revision. Ordinary typing must not invalidate
/// an open picker, or cause attachments to be serialized on every keystroke.
#derive(Eq)
priv struct NativeControls {
  identity : Identity
  turn : String?
  locale : @i18n.Locale
  disabled : Bool
  status : Array[StatusComponent]
  context : Array[ContextComponent]
  goal : GoalInput
  feedback : FeedbackStatus?
  can_retry : Bool
  history : String?
  shell : Bool
  followup : (FollowupChoice, Bool)?
  completion : Completion?
  mentions : Array[Mention]
  images : Array[Image]
  reading : Bool
  image_error : String?
  attachments : Array[(Int32, @common.Uri?, AttachmentPhase)]
}

///|
fn Entry::native_controls(
  self : Entry,
  input : Input,
  editor : EditorControls,
  locale : @i18n.Locale,
) -> NativeControls {
  {
    identity: editor.identity,
    turn: input.turn_id,
    locale,
    disabled: editor.disabled,
    status: input.presentation.status.map(item => self.effective_status(item)),
    context: input.presentation.context.map(item => {
      match item {
        ContextYieldNotice(continue_available=true) if self.holds_draft() =>
          ContextYieldNotice(continue_available=false)
        other => other
      }
    }),
    goal: { ..input.goal, draft: input.goal.draft.map(_ => ""), },
    feedback: self.feedback,
    can_retry: match self.feedback {
      Some(Failed(Diagnostic(_), held=Some(retry)) | RetryReady(retry)) =>
        !editor.disabled &&
        input.feedback_message({ ..self.draft, task: retry, }) is Some(_)
      _ => false
    },
    history: if editor.goal_mode {
      None
    } else {
      self.history_label(locale, input)
    },
    shell: editor.shell,
    followup: self.followup(input, editor),
    completion: self.visible_completion(
      editor.goal_mode,
      disabled=editor.disabled,
    ),
    mentions: self.draft.mentions,
    images: self.draft.images,
    reading: self.image_reads > 0,
    image_error: self.image_error.map(error => error.text(locale)),
    attachments: self.attachment_requests.map(r => {
      (r.id, r.attachment_workspace, r.phase)
    }),
  }
}

///|
#derive(Eq)
priv enum NativePicker {
  ModelPicker
  EffortPicker
}

///|
fn NativePicker::id(self : NativePicker) -> String {
  match self {
    ModelPicker => "model"
    EffortPicker => "reasoning"
  }
}

///|
fn native_action(action : Action) -> Msg {
  NativeAction(_ => action)
}

///|
fn NativeControls::form(self : NativeControls) -> @mobile_shell.Form[Msg] {
  let form = @mobile_shell.Form::new()
  let locale = self.locale
  let identity = self.identity
  if self.completion is Some(completion) {
    let menu = completion.presentation(locale)
    let rows = menu.rows.mapi((index, row) => {
      let action = form.control(
        "completion:\{index}",
        row.label,
        CompletionPick(index),
      )
      (
        {
          "action": action,
          "detail": row.detail,
          "selected": index == menu.selected,
        } : Json)
    })
    form.items.push({
      "id": "completion",
      "kind": "completion",
      "title": menu.hint,
      "detail": menu.empty,
      "options": rows,
      "actions": [
        form.control("dismiss", ui(locale, CancelLabel), CompletionDismiss),
      ],
    })
  }
  for item in self.context {
    item.native_notice(form, locale, identity)
  }
  if self.goal.draft is Some(_) {
    notice(form, "goal", ui(locale, EditingGoal), actions=[
      form.control("goal:cancel", ui(locale, CancelGoalEditing), GoalCancelled),
    ])
  } else if self.goal.summary(locale) is Some((_, label, detail, editable)) {
    let actions = []
    if editable {
      actions.push(
        form.control(
          "goal:edit",
          ui(locale, EditLabel),
          native_action(GoalEditStarted(identity~)),
          enabled=!self.disabled,
        ),
      )
    }
    actions.push(
      form.control(
        "goal:clear",
        ui(locale, ClearGoal),
        native_action(GoalCleared(identity~)),
        enabled=!self.disabled,
        danger=true,
      ),
    )
    notice(
      form,
      "goal",
      label,
      detail=if label.has_suffix(detail) { "" } else { detail },
      actions~,
    )
  }
  if self.feedback is Some(status) {
    let (label, command) = status.presentation(locale)
    let actions = match status {
      Failed(SignInRequired, held~) =>
        [
          form.control(
            "feedback:login",
            ui(locale, FeedbackLoginLabel),
            NativeAction(draft => {
              FeedbackSignIn(identity~, draft=draft.task, held~)
            }),
          ),
        ]
      Failed(Diagnostic(_), held=Some(_)) | RetryReady(_) =>
        [
          form.control(
            "feedback:retry",
            ui(locale, RetryLabel),
            RetryFeedback,
            enabled=self.can_retry,
          ),
        ]
      _ => []
    }
    notice(
      form,
      "feedback",
      label.unwrap_or(""),
      detail=command.bind(feedback_body).unwrap_or(""),
      actions~,
    )
  }
  if self.shell {
    notice(form, "shell", ui(locale, ShellModeLabel))
  }
  if self.history is Some(label) {
    notice(form, "history", label)
  }
  self.tray(form)
  if self.followup is Some((choice, enabled)) {
    native_picker(
      form,
      "followup",
      ui(locale, FollowupAction),
      choice.value(),
      followup_groups(locale),
      value => FollowupSelected(value),
      enabled,
      ui(locale, FollowupHint),
    )
  }
  for item in self.status {
    match item {
      ModelStatus(control) =>
        native_picker(
          form,
          ModelPicker.id(),
          ui(locale, ModelLabel),
          control.selected,
          control.groups.map(group => group.select_group()),
          value => {
            NativeAction(draft => ModelSelected(identity~, value~, draft~))
          },
          !control.disabled,
          control.title,
        )
      ReasoningStatus(control) =>
        native_picker(
          form,
          EffortPicker.id(),
          ui(locale, ReasoningEffort),
          control.selected,
          control.groups(locale),
          value => native_action(ReasoningSelected(identity~, value~)),
          !control.disabled,
          control.title,
        )
      ApprovalStatus(control) =>
        native_picker(
          form,
          "approval",
          ui(locale, ApprovalMode),
          control.mode.wire(),
          approval_groups(locale, identity),
          value => {
            native_action(
              ApprovalSelected(
                identity~,
                mode=@protocol.OpenSeekApproval::parse(value).unwrap_or(
                  control.mode,
                ),
              ),
            )
          },
          control.enabled,
          if control.enabled {
            ""
          } else {
            ui(locale, ApprovalLocked)
          },
        )
      WorktreeStatus(control) => {
        let (_, label, hint) = control.choice.presentation(locale)
        form.button(
          "worktree",
          label,
          native_action(WorktreeModeToggled(identity~)),
          detail=hint,
          enabled=control.enabled && !(control.choice is BoundWorktree),
        )
      }
      GitStatus(control) => control.presentation.native_git(form, locale)
    }
  }
  form
}

///|
fn native_picker(
  form : @mobile_shell.Form[Msg],
  id : String,
  title : String,
  selected : String,
  groups : Array[@select.Group],
  change : (String) -> Msg,
  enabled : Bool,
  detail : String,
) -> Unit {
  let options : Array[Json] = []
  for group in groups {
    for item in group.options {
      let action = form.control(
        id + ":" + item.value,
        item.label,
        change(item.value),
        enabled~,
      )
      options.push({
        "action": action,
        "group": group.label,
        "selected": item.value == selected,
        "detail": item.description.map_or(Json::null(), Json::string),
      })
    }
  }
  form.items.push({
    "id": id,
    "kind": "picker",
    "title": title,
    "enabled": enabled,
    "detail": detail,
    "options": options,
  })
}

///|
fn GitPresentation::native_git(
  self : GitPresentation,
  form : @mobile_shell.Form[Msg],
  locale : @i18n.Locale,
) -> Unit {
  let lines = [dynamic_text(locale, DOnBranch(self.branch))]
  let links : Array[Json] = []
  if self.changes is Some(changes) {
    if changes.base is Some(base) {
      lines.push(dynamic_text(locale, DFromBranch(base)))
    }
    lines.push(
      if changes.files > 0 {
        "+\{changes.added} −\{changes.removed}"
      } else if changes.partial {
        ui(locale, NotCounted)
      } else {
        ui(locale, NoChanges)
      },
    )
    if changes.note(locale) is Some(note) {
      lines.push(note)
    }
  }
  if self.pull_request is Some(pr) {
    links.push({ "label": "\{pr.label()} · \{pr.title}", "url": pr.url })
    if pr.checks is Some(checks) {
      links.push({
        "label": "CI · \{checks.summary(locale~)}",
        "url": "\{pr.url}/checks",
      })
    }
  } else if self.compare_url is Some(url) {
    links.push({ "label": ui(locale, CreatePullRequest), "url": url })
  } else if self.missing_pull_request is Some(message) {
    lines.push(message)
  }
  form.items.push({
    "kind": "git",
    "id": "git",
    "title": self.label(),
    "detail": lines.join("\n"),
    "links": links,
  })
}
