///|
fn Completion::view(
  locale~ : @i18n.Locale = English,
  self : Completion,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  self
  .presentation(locale)
  .render(locale~, index => emit(CompletionPick(index)))
}

///|
fn Completion::presentation(
  self : Completion,
  locale : @i18n.Locale,
) -> CompletionView {
  let hint = match self.kind {
    SlashCommands(_) => ui(locale, CommandsLabel)
    SkillMentions => ui(locale, SkillsLabel)
    Symbols => ui(locale, SymbolsLabel)
    Files => ui(locale, FilesLabel)
  }
  let rows : Array[CompletionRow] = [
    for _, item in self.menu => {
      { label: item.label, detail: item.choice.detail(locale), }
    }
  ]
  CompletionView::{
    rows,
    selected: self.menu.selected(),
    hint,
    empty: if self.menu.loading() {
      ui(locale, SearchingLabel)
    } else if self.kind is Files {
      ui(locale, NoFiles)
    } else {
      ui(locale, NoSymbols)
    },
  }
}

///|
/// Render the permanent mention tray. Keeping it mounted when empty preserves
/// the textarea's positional DOM identity.
fn Entry::mention_chips(
  locale~ : @i18n.Locale = English,
  self : Entry,
  emit : @cmd.Emit[Msg],
  disabled~ : Bool,
) -> Array[@html.Html] {
  let chips : Array[@html.Html] = []
  for index, mention in self.draft.mentions {
    if mention.ref_ is @mention_context.ReviewChanges(_) {
      continue
    }
    let target = @mention_context.target(mention.ref_)
    chips.push(
      MentionChip::{
        glyph: @mention_context.glyph(mention.ref_),
        label: @mention_context.label(mention.ref_),
        title: if mention.ref_ is @mention_context.Annotation(comment~, ..) {
          comment
        } else if mention.ref_ is @mention_context.BrowserAnnotation(element~) {
          element.url + "\n" + element.selector.unwrap_or(element.tag)
        } else if mention.ref_ is @mention_context.SemanticSearch(reference) {
          "Open semantic search with \{reference.matches.length()} matches"
        } else if mention.ref_
          is @mention_context.OfficeSelection(materialized~) {
          @mention_context.office_selection_title(materialized)
        } else if target is Some(target) {
          dynamic_text(locale, DJump(target.file.to_string()))
        } else {
          @mention_context.label(mention.ref_)
        },
        jump: if target is Some(_) ||
          mention.ref_ is @mention_context.SemanticSearch(_) {
          Some(emit(MentionJumped(index)))
        } else {
          None
        },
        remove: Some(
          (emit(MentionRemoved(index)), @icons.icon(@icons.icon_close)),
        ),
      }.render(locale~, disabled~),
    )
  }
  for request in self.attachment_requests {
    if request.phase is AttachmentStaged(name~) {
      chips.push(
        MentionChip::{
          glyph: @mention_context.glyph(@mention_context.File(path=name)),
          label: name,
          title: name,
          jump: Some(emit(AttachmentOpened(request.id))),
          remove: Some(
            (
              emit(
                AttachmentCancelled(
                  self.identity(),
                  request.attachment_workspace,
                  request.id,
                ),
              ),
              @icons.icon(@icons.icon_close),
            ),
          ),
        }.render(locale~, disabled~),
      )
    }
  }
  if self.review_changes().length() > 0 {
    chips.push(self.changes_chip(locale~, emit, disabled~))
  }
  chips
}

///|
fn GoalInput::first_line(_self : GoalInput, text : String) -> String {
  if text.split_once("\n") is Some((first, _)) {
    first.to_owned()
  } else {
    text
  }
}

///|
/// Render the standing-goal row, or nothing when no goal stands. All user
/// operations leave the package as owner-bound actions instead of dispatching
/// root messages directly.
fn GoalInput::view(
  locale~ : @i18n.Locale = English,
  self : GoalInput,
  identity : Identity,
  action_emit : @cmd.Emit[Action],
  disabled~ : Bool = false,
) -> @html.Html? {
  ignore(locale)
  if self.draft is Some(_) {
    return Some(
      @html.div(class="composer-context-row composer-goal editing", [
        @html.span(
          class="composer-notice-icon",
          @icons.icon(@icons.icon_target),
        ),
        @html.span(
          class="composer-preview-text ellipsis-label",
          ui(locale, EditingGoal),
        ),
        @html.button(
          id="goal-cancel",
          class="composer-goal-action",
          type_="button",
          title=ui(locale, CancelGoalEditing),
          on_click=action_emit(GoalCancelled(identity~)),
          @icons.icon(@icons.icon_close),
        ),
      ]),
    )
  }
  guard self.summary(locale) is Some((row_class, text, title, editable)) else {
    return None
  }
  let edit : Array[@html.Html] = if editable {
    [
      @html.button(
        class="composer-goal-action",
        type_="button",
        title=ui(locale, EditGoal),
        disabled~,
        on_click=action_emit(GoalEditStarted(identity~)),
        ui(locale, EditLabel),
      ),
    ]
  } else {
    []
  }
  Some(
    @html.div(
      class=row_class,
      [
        @html.span(
          class="composer-notice-icon",
          @icons.icon(@icons.icon_target),
        ),
        @html.span(class="composer-preview-text ellipsis-label", title~, text),
        ..edit,
        @html.button(
          class="composer-goal-action",
          type_="button",
          title=ui(locale, ClearGoal),
          disabled~,
          on_click=action_emit(GoalCleared(identity~)),
          @icons.icon(@icons.icon_close),
        ),
      ],
    ),
  )
}

///|
fn GoalInput::summary(
  self : GoalInput,
  locale : @i18n.Locale,
) -> (String, String, String, Bool)? {
  let row = if self.pending is Some(pending) {
    match pending {
      GoalSetting(text) =>
        (
          "composer-context-row composer-goal pending",
          dynamic_text(locale, DSettingGoal(self.first_line(text).to_string())),
          text,
          true,
        )
      GoalClearing =>
        (
          "composer-context-row composer-goal pending",
          ui(locale, ClearingGoal),
          ui(locale, WaitingEngine),
          false,
        )
    }
  } else {
    guard self.standing is Some(goal) else { return None }
    if goal.blocked is Some(reason) {
      (
        "composer-context-row composer-goal blocked",
        dynamic_text(locale, DGoalBlocked(self.first_line(reason).to_string())),
        dynamic_text(
          locale,
          DGoalBlockedDetails(goal.text.to_string(), reason.to_string()),
        ),
        true,
      )
    } else {
      (
        "composer-context-row composer-goal",
        dynamic_text(locale, DGoal(self.first_line(goal.text).to_string())),
        goal.text,
        true,
      )
    }
  }
  Some(row)
}

///|
fn FeedbackStatus::presentation(
  self : FeedbackStatus,
  locale : @i18n.Locale,
) -> (String?, String?) {
  match self {
    Sending(_, command) => (Some(ui(locale, SubmittingFeedback)), Some(command))
    Submitted(_) => (Some(ui(locale, FeedbackSubmittedLabel)), None)
    Failed(SignInRequired, held~) =>
      (Some(ui(locale, FeedbackNeedsSignIn)), held)
    Failed(Diagnostic(reason), held~) => (Some(reason), held)
    RetryReady(command) => (None, Some(command))
  }
}

///|
fn Entry::effective_status(
  self : Entry,
  component : StatusComponent,
) -> StatusComponent {
  // A transfer snapshots completed content. Let attachment reads/uploads
  // finish before the user can move their owner to another agent.
  match component {
    ModelStatus(control) if self.image_reads > 0 ||
      !self.attachment_requests.is_empty() =>
      ModelStatus({ ..control, disabled: true, })
    other => other
  }
}

///|
fn Entry::view(
  locale~ : @i18n.Locale = English,
  self : Entry,
  emit : @cmd.Emit[Msg],
  action_emit : @cmd.Emit[Action],
  input : Input,
  native~ : Bool = false,
  header~ : @html.Html = @html.nothing,
) -> @html.Html {
  if @mobile_shell.owns(TranscriptOnly) ||
    (native && @mobile_shell.owns(ComposerControls)) {
    return @html.nothing
  }
  let editor = self.editor_controls(locale, input)
  let locked = editor.disabled
  let completion = self.visible_completion(editor.goal_mode, disabled=locked)
  // Notices can appear ahead of open disclosures. Key their parent panels as
  // well as their rows so inserting a notice preserves native DOM state.
  let context : Map[String, @html.Html] = Map([])
  for component in input.presentation.context {
    let key = match component {
      ConnectionBanner(..) => "connection"
      SubrunDock(..) => "subruns"
      ApiSetupNotice(..) => "api-setup"
      BalanceNotice(..) => "balance"
      MoonBit365PrivacyNotice => "moonbit365-privacy"
      ApprovalRequest(_) => "approval"
      PendingSteerPanel(..) => "steers"
      ShellCommandsRunning(..) => "shell-commands"
      QueuedInputPanel(..) => "queue"
      CompactionNotice(..) => "compaction"
      ContextYieldNotice(..) => "context-yield"
      ConversationDirectoryNotice(..) => "conversation-directory"
      WorktreePlacementNotice => "worktree-placement"
      MissingWorktreeNoticeComponent(_) => "missing-worktree"
    }
    if component.render(
        locale~,
        self.identity(),
        action_emit,
        holds_draft=self.holds_draft(),
      )
      is Some(html) {
      context[key] = html
    }
  }
  if input.goal.view(locale~, self.identity(), action_emit, disabled=locked)
    is Some(row) {
    context["goal"] = row
  }
  // A permanent slot, so hiding the attachment button does not shift the
  // input wrapper that follows it.
  let attach = @html.div(
    class="composer-add",
    if editor.can_attach {
      [
        @ui.icon_button(
          ui(locale, AttachImages),
          @icons.icon(@icons.icon_add),
          id="composer-attach",
          title=ui(locale, AttachHint),
          on_click=pick_attachments(input, editor.image_events(emit)),
        ),
      ]
    } else {
      ([] : Array[@html.Html])
    },
  )
  // How the turn may act leads the toolbar; which model runs it trails.
  let leading : Array[@html.Html] = []
  let trailing : Array[@html.Html] = []
  for component in input.presentation.status {
    let component = self.effective_status(component)
    let rendered = component.render(locale~, self.identity(), emit, action_emit)
    match component {
      ModelStatus(_) | ReasoningStatus(_) => trailing.push(rendered)
      _ => leading.push(rendered)
    }
  }
  if self.feedback is Some(status) {
    let content : Array[@html.Html] = []
    let (label, command) = status.presentation(locale)
    if label is Some(label) {
      content.push(@html.span(label))
    }
    if command.bind(feedback_body) is Some(body) {
      content.push(@html.span(class="composer-feedback-message", body))
    }
    match status {
      Failed(SignInRequired, held~) =>
        content.push(
          @rui.button(
            variant=Outline,
            on_click=emit(
              NativeAction(draft => {
                FeedbackSignIn(
                  identity=self.identity(),
                  draft=draft.task,
                  held~,
                )
              }),
            ),
            ui(locale, FeedbackLoginLabel),
          ),
        )
      Failed(Diagnostic(_), held=Some(retry)) | RetryReady(retry) =>
        content.push(
          @rui.button(
            variant=Outline,
            disabled=locked ||
              input.feedback_message({ ..self.draft, task: retry, }) is None,
            on_click=emit(RetryFeedback),
            ui(locale, RetryLabel),
          ),
        )
      _ => ()
    }
    context["feedback"] = @html.div(
      class="composer-context-row composer-feedback-status",
      attrs=@html.Attrs::build().role(
        if status is Failed(_, ..) {
          "alert"
        } else {
          "status"
        },
      ),
      content,
    )
  }
  if self.image_reads > 0 {
    context["image-reading"] = @html.div(
      class="composer-context-row composer-image-notice",
      ui(locale, ReadingImages),
    )
  }
  if self.image_error is Some(message) {
    context["image-error"] = @html.div(
      class="composer-context-row composer-image-notice error",
      attrs=@html.Attrs::build().role("alert"),
      message.text(locale),
    )
  }
  if self.attachment_requests.any(request => {
      request.phase is (AttachmentPreparing | AttachmentImporting)
    }) {
    context["attachment-busy"] = @html.div(
      class="composer-context-row composer-image-notice",
      ui(locale, PreparingAttachment),
    )
  }
  let view : View = {
    editor,
    starting: input.presentation.starting,
    before_inner: context,
    mentions: [
      ..self.mention_chips(locale~, emit, disabled=locked),
      ..self.draft.image_previews(locale~, emit, disabled=locked),
    ],
    history: if editor.goal_mode {
      None
    } else {
      self.history_label(locale, input)
    },
    attach,
    leading,
    trailing,
    // A command is not a follow-up: it never steers or queues behind the turn.
    followup_menu: self
    .followup(input, editor)
    .map(menu => self.followup_menu(locale~, menu, emit)),
    overlay: completion.map(completion => completion.view(locale~, emit)),
  }
  view.render(locale~, native~, header~, emit)
}

///|
fn Entry::running_submit(
  self : Entry,
  default : RunningSubmit,
) -> RunningSubmit {
  if default is SaveQueue {
    return SaveQueue
  }
  match self.followup_choice {
    Some(SteerNow) => Steer
    Some(QueueNext) => Queue
    None => default
  }
}

///|
fn Entry::submission_choice(self : Entry, input : Input) -> FollowupChoice? {
  guard input.presentation.primary_action
    is Running(queue_available=true, submit~, ..) else {
    return None
  }
  match self.running_submit(submit) {
    Steer => Some(SteerNow)
    Queue => Some(QueueNext)
    SaveQueue => None
  }
}

///|
fn followup_groups(locale : @i18n.Locale) -> Array[@select.Group] {
  [
    {
      label: ui(locale, ThisMessage),
      options: [
        @select.ViewOption(value="steer", label=ui(locale, SteerNowLabel)),
        @select.ViewOption(value="queue", label=ui(locale, QueueNextLabel)),
      ],
    },
  ]
}

///|
fn FollowupChoice::value(self : FollowupChoice) -> String {
  match self {
    SteerNow => "steer"
    QueueNext => "queue"
  }
}

///|
fn Entry::followup(
  self : Entry,
  input : Input,
  editor : EditorControls,
) -> (FollowupChoice, Bool)? {
  guard !editor.shell &&
    input.feedback_message(self.draft) is None &&
    !editor.goal_mode &&
    input.presentation.primary_action is Running(steer_available~, ..) &&
    self.submission_choice(input) is Some(choice) else {
    return None
  }
  Some((choice, steer_available && self.image_reads == 0))
}

///|
fn Entry::followup_menu(
  locale~ : @i18n.Locale,
  self : Entry,
  menu : (FollowupChoice, Bool),
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  let (choice, enabled) = menu
  @select.Control(
    id="composer-followup-select",
    groups=followup_groups(locale),
    selected=choice.value(),
    disabled=!enabled,
    open=self.followup_menu_open,
    toggle=emit(FollowupMenuToggled),
    dismiss=emit(FollowupMenuDismissed),
    change=emit.map(value => FollowupSelected(value)),
    title=ui(locale, FollowupHint),
    aria_label=ui(locale, FollowupAction),
    glyph=@icons.icon(@icons.icon_indent),
    align_right=true,
  ).render()
}
