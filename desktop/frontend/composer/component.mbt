// The input composer is one self-contained Rabbita state machine. Its Model
// stores local drafts and completion state; the application root supplies
// canonical external facts through `Input` and receives deliberate `Action`s.

///|
#derive(Eq)
priv enum PendingSubmission {
  PromptSubmission(sequence_before~ : Int32, Draft, attachments~ : Array[Int32])
  GoalSubmission(sequence_before~ : Int32, String)
}

///|
/// File completion follows the component-local draft. A settled Host result
/// stays valid only while owner, root, query, and index epoch all still
/// match. There is no pending variant: while a remote lookup is wanted, the
/// declared `Request::searching` subscription IS the in-flight state.
#derive(Eq)
priv enum FileCompletion {
  Local(files~ : Array[@files.Match], loading~ : Bool, epoch~ : Int32)
  RemoteSettled(
    owner~ : @interop.ConversationIdentity,
    root~ : @common.Uri,
    query~ : String,
    files~ : Array[@files.Match],
    epoch~ : Int32,
  )
}

///|
fn FileCompletion::files(self : FileCompletion) -> Array[@files.Match] {
  match self {
    Local(files~, ..) | RemoteSettled(files~, ..) => files
  }
}

///|
fn FileCompletion::loading(self : FileCompletion) -> Bool {
  match self {
    Local(loading~, ..) => loading
    RemoteSettled(..) => false
  }
}

///|
fn FileCompletion::matches(
  self : FileCompletion,
  owner : @interop.ConversationIdentity,
  root : @common.Uri?,
  query : String?,
  epoch : Int32,
) -> Bool {
  match self {
    RemoteSettled(
      owner=remote_owner,
      root=remote_root,
      query=remote_query,
      epoch=remote_epoch,
      ..
    ) =>
      remote_owner == owner &&
      root is Some(root_value) &&
      root_value == remote_root &&
      query is Some(query_value) &&
      query_value == remote_query &&
      remote_epoch == epoch
    Local(..) => false
  }
}

///|
#derive(Eq)
priv struct DetachedSubmission {
  draft : Draft
  attachments : Array[AttachmentRequest]
}

///|
/// One conversation's local editor state. Entries remain cached for the page
/// lifetime, so navigation never mirrors keystrokes into the root Model.
#derive(Eq)
priv struct Entry {
  owner : @interop.ConversationIdentity
  action_generation : Int32
  moved : Bool
  source : Draft
  draft : Draft
  source_goal : String?
  goal_draft : String?
  completion : Completion?
  symbol_cache : SymbolCache
  file_completion : FileCompletion
  root : @common.Uri?
  attachment_workspace : @common.Uri?
  cloud_access : @cloud_client.Access?
  source_attachments : Array[@protocol.AttachmentSource]
  installed_skills : Array[@skills.Installation]
  context_generation : Int32
  turn_id : String?
  followup_choice : FollowupChoice?
  changes_open : Bool
  changes_collapsed : Array[String]
  followup_menu_open : Bool
  image_reads : Int32
  image_error : AttachmentFailure?
  feedback : FeedbackStatus?
  attachment_requests : Array[AttachmentRequest]
  attachment_sequence : Int32
  pending_submission : PendingSubmission?
  detached_submission : DetachedSubmission?
  results : Array[ResultSubmission]
  // How far back in `Input::history` the draft was recalled from (1 is the
  // latest prompt), or `None` while the draft is the user's own.
  history_back : Int32?
}

///|
fn Entry::Entry(input : Input) -> Entry {
  let (files, loading) = input.completion_files(input.draft.task)
  let root = input.root()
  let attachment_workspace = input.attachment_workspace()
  {
    owner: input.identity.owner,
    action_generation: input.identity.archive_generation,
    moved: false,
    source: input.draft,
    draft: input.draft,
    source_goal: input.goal.draft,
    goal_draft: input.goal.draft,
    completion: None,
    symbol_cache: SymbolCache(),
    file_completion: Local(files~, loading~, epoch=input.file_index.epoch()),
    root,
    attachment_workspace,
    cloud_access: input.cloud_access,
    source_attachments: input.staged_attachments,
    installed_skills: input.installed_skills,
    context_generation: input.context_generation,
    turn_id: input.turn_id,
    followup_choice: None,
    changes_open: false,
    changes_collapsed: [],
    followup_menu_open: false,
    image_reads: 0,
    image_error: None,
    feedback: None,
    attachment_requests: input.staged_attachments.mapi((index, source) => {
      id: index + 1,
      previewed: false,
      source,
      attachment_workspace,
      phase: AttachmentStaged(name=attachment_name(source)),
    }),
    attachment_sequence: input.staged_attachments.length(),
    pending_submission: None,
    detached_submission: None,
    results: [],
    history_back: None,
  }
}

///|
fn Entry::identity(self : Entry) -> Identity {
  { owner: self.owner, archive_generation: self.action_generation, }
}

///|
fn Entry::file_completion_for(
  self : Entry,
  input : Input,
  text : String,
  root : @common.Uri?,
) -> FileCompletion {
  let query = if Trigger::parse(text, inline_markers="$#@") is Some(trigger) &&
    trigger.marker() == "@" {
    Some(trigger.query())
  } else {
    None
  }
  if self.file_completion.matches(
      self.owner,
      root,
      query,
      input.file_index.epoch(),
    ) {
    self.file_completion
  } else {
    let (files, loading) = input.completion_files(text)
    Local(files~, loading~, epoch=input.file_index.epoch())
  }
}

///|
/// Reconcile root-authored recovery with local edits. Submission acknowledgement
/// clears only the submitted editor: prompt and goal drafts are independent.
fn Entry::reconciled(self : Entry, input : Input) -> Entry {
  let empty_draft : Draft = { images: [], task: "", mentions: [], }
  let previous_draft = self.draft
  let root = input.root()
  let attachment_workspace = input.attachment_workspace()
  let self = if self.moved {
    {
      ..self,
      attachment_requests: self.attachment_requests.map(request => {
        ..request,
        attachment_workspace,
      }),
      detached_submission: self.detached_submission.map(detached => {
        ..detached,
        attachments: detached.attachments.map(request => {
          ..request,
          attachment_workspace,
        }),
      }),
    }
  } else {
    self
  }
  let self = if self.cloud_access != input.cloud_access {
    { ..self, cloud_access: input.cloud_access, symbol_cache: SymbolCache(), }
  } else {
    self
  }
  let removed = self.source_attachments.filter(source => {
    !input.staged_attachments.contains(source)
  })
  let self = {
    ..self,
    source_attachments: input.staged_attachments,
    attachment_requests: self.attachment_requests.filter(request => {
      !removed.contains(request.source)
    }),
    detached_submission: self.detached_submission.map(detached => {
      ..detached,
      attachments: detached.attachments.filter(request => {
        !removed.contains(request.source)
      }),
    }),
  }
  let self = if self.turn_id == input.turn_id &&
    input.presentation.primary_action
    is Running(queue_available=true, submit=Steer | Queue, ..) {
    self
  } else {
    {
      ..self,
      turn_id: input.turn_id,
      followup_choice: None,
      followup_menu_open: false,
    }
  }
  let incoming = input.draft
  let incoming_goal = input.goal.draft
  let root_changed = root != self.root
  let discard_inputs = attachment_workspace != self.attachment_workspace &&
    !self.moved
  let context_changed = self.context_generation != input.context_generation
  let skills_changed = self.installed_skills != input.installed_skills
  let acknowledged : Draft? = match self.pending_submission {
    Some(PromptSubmission(sequence_before~, submitted, ..)) if input.submission_sequence >
      sequence_before => {
      let (current_draft, base) = match self.detached_submission {
        Some(detached) =>
          (
            self.draft,
            self.source.reconciled(source=detached.draft, incoming=empty_draft),
          )
        None =>
          (
            if !submitted.task.is_empty() &&
              self.draft.task.strip_prefix("\{submitted.task}\n\n")
              is Some(rest) {
              { ..self.draft, task: rest.to_owned(), }
            } else {
              self.draft
            },
            submitted,
          )
      }
      Some(current_draft.reconciled(source=base, incoming~))
    }
    Some(GoalSubmission(sequence_before~, _)) if input.submission_sequence >
      sequence_before =>
      Some(self.draft.reconciled(source=self.source, incoming~))
    _ => None
  }
  if acknowledged is Some(draft) {
    let sent_attachments = match self.pending_submission {
      Some(PromptSubmission(_, attachments~, ..)) => attachments
      _ => []
    }
    return {
      ..self,
      moved: false,
      image_error: None,
      source: incoming,
      changes_open: false,
      draft,
      source_goal: incoming_goal,
      goal_draft: incoming_goal,
      completion: None,
      symbol_cache: if root_changed {
        SymbolCache()
      } else {
        self.symbol_cache
      },
      file_completion: self.file_completion_for(input, draft.task, root),
      root,
      attachment_workspace,
      cloud_access: input.cloud_access,
      image_reads: if discard_inputs {
        0
      } else {
        self.image_reads
      },
      attachment_requests: if discard_inputs {
        []
      } else {
        self.attachment_requests.filter(request => {
          !sent_attachments.contains(request.id)
        })
      },
      installed_skills: input.installed_skills,
      context_generation: input.context_generation,
      followup_choice: match self.pending_submission {
        Some(PromptSubmission(_, ..)) => None
        _ => self.followup_choice
      },
      followup_menu_open: false,
      pending_submission: None,
      detached_submission: None,
      history_back: if self.detached_submission is Some(_) {
        self.history_back
      } else {
        None
      },
    }
  }
  let self = if discard_inputs {
    { ..self, detached_submission: None, }
  } else if input.detach_pending_submission {
    match (self.detached_submission, self.pending_submission) {
      (None, Some(PromptSubmission(sequence_before=_, submitted, attachments~))) => {
        let held = self.attachment_requests.filter(request => {
          attachments.contains(request.id)
        })
        let detached_draft = if !removed.is_empty() {
          submitted.reconciled(source=self.source, incoming~)
        } else {
          submitted
        }
        {
          ..self,
          source: if !removed.is_empty() {
            incoming
          } else {
            self.source
          },
          draft: self.draft.reconciled(source=submitted, incoming=empty_draft),
          attachment_requests: self.attachment_requests.filter(request => {
            !attachments.contains(request.id)
          }),
          detached_submission: Some({
            draft: detached_draft,
            attachments: held,
          }),
          history_back: None,
        }
      }
      (Some(detached), _) if !removed.is_empty() =>
        {
          ..self,
          source: incoming,
          detached_submission: Some({
            ..detached,
            draft: detached.draft.reconciled(source=self.source, incoming~),
          }),
        }
      _ => self
    }
  } else if self.detached_submission is Some(detached) {
    {
      ..self,
      draft: self.draft.reconciled(source=empty_draft, incoming=detached.draft),
      attachment_requests: [
        ..detached.attachments.filter(restored => {
          !self.attachment_requests.any(existing => existing.id == restored.id)
        }),
        ..self.attachment_requests,
      ],
      detached_submission: None,
      history_back: None,
    }
  } else {
    self
  }
  let draft = self.draft.reconciled(source=self.source, incoming~)
  let goal_draft = if incoming_goal == self.source_goal {
    self.goal_draft
  } else {
    match (self.source_goal, self.goal_draft, incoming_goal) {
      (_, _, None) => None
      (None, _, Some(value)) => Some(value)
      (Some(source), Some(local_draft), Some(value)) =>
        if value == source {
          Some(local_draft)
        } else if local_draft == source || local_draft.is_empty() {
          Some(value)
        } else if value.is_empty() || value == local_draft {
          Some(local_draft)
        } else {
          Some("\{value}\n\n\{local_draft}")
        }
      (Some(_), None, Some(value)) => Some(value)
    }
  }
  let symbol_cache = if root_changed {
    SymbolCache()
  } else {
    self.symbol_cache
  }
  let file_completion = self.file_completion_for(input, draft.task, root)
  let visible_files_changed = file_completion != self.file_completion &&
    self.completion is Some(current) &&
    current.kind is Files
  let completion = if incoming_goal is Some(_) ||
    context_changed ||
    input.shell_command(self, draft~) is Some(_) {
    None
  } else if draft != previous_draft ||
    root_changed ||
    skills_changed ||
    visible_files_changed {
    self.completion_for(
      input,
      draft.task,
      symbol_cache,
      files=file_completion.files(),
      files_loading=file_completion.loading(),
    )
  } else if self.completion is Some({ kind: SlashCommands(trigger), menu, }) {
    Some(
      self.slash_completion(
        input,
        trigger,
        selected?=menu.current().map(item => item.label),
      ),
    )
  } else {
    self.completion
  }
  let pending_submission = match self.pending_submission {
    Some(PromptSubmission(sequence_before=_, submitted, ..)) if !input.detach_pending_submission &&
      self.detached_submission is None &&
      incoming == submitted => None
    Some(GoalSubmission(sequence_before=_, submitted)) if incoming_goal ==
      Some(submitted) => None
    pending => pending
  }
  {
    ..self,
    moved: false,
    source: incoming,
    changes_open: self.changes_open &&
    draft.mentions.any(mention => {
      mention.ref_ is @mention_context.ReviewChanges(_)
    }),
    draft,
    source_goal: incoming_goal,
    goal_draft,
    completion,
    symbol_cache,
    file_completion,
    root,
    attachment_workspace,
    cloud_access: input.cloud_access,
    image_reads: if discard_inputs {
      0
    } else {
      self.image_reads
    },
    attachment_requests: if discard_inputs {
      []
    } else {
      self.attachment_requests
    },
    installed_skills: input.installed_skills,
    context_generation: input.context_generation,
    pending_submission,
  }
}

///|
#derive(Eq)
priv struct Model {
  entries : Array[Entry]
  applied_changes : Int32
  review_context_snapshot : (
    @interop.ConversationIdentity,
    Array[@mention_context.ReviewChanges],
  )?
}

///|
fn Model::Model(input : Input) -> Model {
  {
    entries: [Entry(input)],
    applied_changes: input.entry_changes.length(),
    review_context_snapshot: None,
  }
}

///|
fn Model::with_entry_changes_applied(self : Model, input : Input) -> Model {
  let mut entries = self.entries
  for index in self.applied_changes..<input.entry_changes.length() {
    match input.entry_changes[index] {
      Retire(owner) => entries = entries.filter(entry => entry.owner != owner)
      Move(from~, to~) =>
        entries = entries.map(entry => {
          if entry.owner == from {
            {
              ..entry,
              owner: to,
              action_generation: index + 1,
              moved: true,
              feedback: None,
            }
          } else {
            entry
          }
        })
    }
  }
  { ..self, entries, applied_changes: input.entry_changes.length(), }
}

///|
fn Model::active(self : Model, input : Input) -> Entry {
  let current = self.with_entry_changes_applied(input)
  for entry in current.entries {
    if entry.owner == input.identity.owner {
      return entry.reconciled(input)
    }
  }
  Entry(input)
}

///|
fn Input::resolve_identity(self : Input, original : Identity) -> Identity? {
  let mut identity = original
  for index in original.archive_generation..<self.entry_changes.length() {
    match self.entry_changes[index] {
      Retire(owner) if identity.owner == owner => return None
      Move(from~, to~) if identity.owner == from =>
        identity = { owner: to, archive_generation: index + 1, }
      _ => ()
    }
  }
  Some(identity)
}

///|
fn Model::callback_entry(
  self : Model,
  input : Input,
  original : Identity,
  attachment_workspace : @common.Uri?,
) -> Entry? {
  guard input.resolve_identity(original) is Some(identity) else { return None }
  self.entries
  .iter()
  .find_first(entry => {
    entry.identity() == identity &&
    (
      entry.attachment_workspace == attachment_workspace ||
      identity.owner != original.owner
    )
  })
}

///|
fn Model::with_entry(self : Model, entry : Entry) -> Model {
  let entries = self.entries.copy()
  match entries.search_by(existing => existing.owner == entry.owner) {
    Some(index) => entries[index] = entry
    None => entries.push(entry)
  }
  { ..self, entries, }
}

///|
priv enum Msg {
  NativeAction((Draft) -> Action)
  NativeControl(Identity, goal~ : Bool, Msg)
  ActionPressed(Identity, ActionIntent)
  PredictionAccepted
  TextChanged(String)
  CompletionMove(Int32)
  CompletionAccept
  CompletionPick(Int32)
  CompletionDismiss
  EntriesChanged
  CompletionPump
  // A second passed while a turn was open. Carries nothing: the handler reads
  // the clock, and the message exists only to advance the span on screen.
  // Up (-1) or Down (+1) through the conversation's earlier prompts.
  HistoryMoved(Int32)
  ChangesToggled
  ChangesDismissed(restore_focus~ : Bool)
  ChangesFileToggled(String)
  ChangesRemoved(Array[@mention_context.ReviewChanges])
  ChangesOpened(@mention_context.ReviewChanges)
  MentionRemoved(Int32)
  ImageRemoved(Int32)
  ImageRead(Identity, @common.Uri?, @image_input.Event)
  AttachmentPrepared(
    Identity,
    @common.Uri?,
    Int32,
    Result[@protocol.PrepareAttachmentReply, AttachmentFailure],
  )
  AttachmentCancelled(Identity, @common.Uri?, Int32)
  AttachmentsImported(
    identity~ : Identity,
    workspace~ : @common.Uri,
    sequence~ : Int32,
    first~ : Int32,
    draft~ : Draft,
    choice~ : FollowupChoice?,
    paths~ : Array[(Int32, String)],
    failure~ : AttachmentFailure?,
  )
  AttachmentOpened(Int32)
  MentionJumped(Int32)
  GoalCancelled
  SubmitRequested
  RetryFeedback
  NoticeExpired(String)
  QuoteReplied(QuoteReply)
  CommandResultReceived(CommandResult)
  FollowupMenuToggled
  FollowupMenuDismissed
  FollowupSelected(String)
  SymbolsLoaded(
    owner~ : @interop.ConversationIdentity,
    root~ : @common.Uri,
    query~ : String,
    items~ : Array[@symbols.Symbol],
  )
  SymbolsFailed(
    owner~ : @interop.ConversationIdentity,
    root~ : @common.Uri,
    query~ : String,
  )
  FilesLoaded(
    owner~ : @interop.ConversationIdentity,
    root~ : @common.Uri,
    query~ : String,
    epoch~ : Int32,
    files~ : Array[@pathx.Relative],
  )
  FilesFailed(
    owner~ : @interop.ConversationIdentity,
    root~ : @common.Uri,
    query~ : String,
    epoch~ : Int32,
  )
}

///|
/// Whether the composer offers a send action right now, by the rule its
/// button follows: nothing is being read in, and the conversation accepts a
/// message (idle and ready, or an open turn that can be steered). A `!`
/// command's output is sent as a message, so Enter in shell mode must not get
/// past a gate the button respects.
fn Entry::can_send(self : Entry, input : Input) -> Bool {
  !input.presentation.disabled &&
  self.detached_submission is None &&
  self.image_reads == 0 &&
  self.attachment_requests.all(request => request.phase is AttachmentStaged(_)) &&
  (match input.presentation.primary_action {
    Send(available~) | SaveQueuedInput(available~) => available
    Running(steer_available~, ..) => steer_available
  })
}

///|
fn Entry::holds_draft(self : Entry) -> Bool {
  self.image_reads > 0 ||
  !self.attachment_requests.is_empty() ||
  !self.draft.is_blank() ||
  (self.goal_draft is Some(goal) && !goal.is_blank())
}

///|
fn Entry::edited(
  self : Entry,
  input : Input,
  value : String,
  action_emit : @cmd.Emit[Action],
) -> (Entry, @cmd.Cmd) {
  if input.goal.draft is Some(_) {
    return (
      {
        ..self,
        goal_draft: Some(value),
        completion: None,
        pending_submission: self.pending_prompt(),
      },
      @cmd.none,
    )
  }
  let draft = { ..self.draft, task: value, }
  let self = { ..self, history_back: None, }
  // A draft that is a shell command opens no completion menu: `@`, `#`, and
  // `$` are shell text there, not mentions.
  if input.shell_command(self, draft~) is Some(_) {
    return ({ ..self, draft, completion: None, }, @cmd.none)
  }
  let (files, files_loading) = input.completion_files(value)
  let file_completion = Local(
    files~,
    loading=files_loading,
    epoch=input.file_index.epoch(),
  )
  let completion = self.completion_for(
    input,
    value,
    self.symbol_cache,
    files~,
    files_loading~,
  )
  // Remote lookups need no command here: the subscription diff after this
  // update derives them from the loading menu this edit just opened.
  let command = match Trigger::parse(value, inline_markers="$#@") {
    Some(trigger) if trigger.marker() == "@" &&
      self.root is Some(_) &&
      input.file_index.needs_start() =>
      action_emit(FileIndexEnsured(identity=self.identity()))
    _ => @cmd.none
  }
  ({ ..self, draft, completion, file_completion, }, command)
}

///|
/// Goal edits must not discard the snapshot of a prompt awaiting admission.
fn Entry::pending_prompt(self : Entry) -> PendingSubmission? {
  match self.pending_submission {
    Some(PromptSubmission(_, ..)) => self.pending_submission
    _ => None
  }
}

///|
fn Entry::accept_completion(
  self : Entry,
  item : CompletionItem,
  locale : @i18n.Locale,
  action_emit : @cmd.Emit[Action],
) -> (Entry, @cmd.Cmd) {
  guard self.completion is Some(completion) else {
    return ({ ..self, completion: None, }, @cmd.none)
  }
  let draft = { ..self.draft, task: completion.menu.draft_without_token(), }
  let next = { ..self, draft, completion: None, }
  let identity = self.identity()
  let picker = match item.choice {
    PrepareCommand(_) =>
      return (
        { ..next, draft: { ..draft, task: "\{item.label} ", }, },
        @cmd.none,
      )
    AddMention(mention, ..) =>
      return ({ ..next, draft: draft.with_mention(mention), }, @cmd.none)
    RunCommand(command, ..) =>
      return (next, action_emit(SlashCommand(identity~, command~)))
    OpenModel(control) =>
      control.picker(
        locale~,
        identity,
        action_emit.map(value => ModelSelected(identity~, value~, draft~)),
        action_emit,
      )
    OpenEffort(control) => control.picker(locale~, identity, action_emit)
    OpenApproval(control) => control.picker(locale~, identity, action_emit)
  }
  (next, picker.open_picker())
}

///|
/// Adopt one remote file-search reply. The declared subscription already
/// muted replies whose (owner, root, query, epoch) key is no longer wanted;
/// this guard restates that declaration against the reconciled entry, so a
/// menu closed by a context switch in the same pass also rejects the reply.
fn Entry::settled_file_completion(
  self : Entry,
  input : Input,
  owner : @interop.ConversationIdentity,
  root : @common.Uri,
  query : String,
  epoch : Int32,
  remote_files : Array[@pathx.Relative]?,
) -> Entry? {
  guard owner == self.owner &&
    self.root is Some(entry_root) &&
    entry_root == root &&
    epoch == input.file_index.epoch() &&
    Trigger::parse(self.draft.task, inline_markers="$#@") is Some(trigger) &&
    trigger.marker() == "@" &&
    trigger.query() == query &&
    self.completion is Some(completion) &&
    completion.kind is Files &&
    completion.menu.loading() else {
    return None
  }
  let files = if remote_files is Some(remote_files) {
    @files.Search(remote_files, input.open_files, input.active_file).rank(query)
  } else {
    @files.Search(input.file_candidates, [], None).rank(query)
  }
  let file_completion = RemoteSettled(owner~, root~, query~, files~, epoch~)
  Some({
    ..self,
    file_completion,
    completion: self.completion_for(
      input,
      self.draft.task,
      self.symbol_cache,
      files~,
      files_loading=false,
    ),
  })
}

///|
fn Model::commit_entry_change(
  self : Model,
  previous : Entry,
  entry : Entry,
  command : @cmd.Cmd,
  action_emit : @cmd.Emit[Action],
) -> (Model, @cmd.Cmd) {
  let presence = if previous.holds_draft() != entry.holds_draft() {
    action_emit(
      DraftPresenceChanged(
        identity=entry.identity(),
        present=entry.holds_draft(),
        cleared_source=if entry.holds_draft() {
          None
        } else {
          Some(entry.source)
        },
      ),
    )
  } else {
    @cmd.none
  }
  (self.with_entry(entry), @cmd.batch([command, presence]))
}

///|
priv enum FeedbackSubmission {
  Disabled
  Ready(String)
}

///|
fn Entry::feedback_submission(
  self : Entry,
  input : Input,
) -> FeedbackSubmission? {
  guard input.feedback_message(self.draft) is Some(message) else { return None }
  if input.presentation.disabled ||
    message.is_blank() ||
    self.feedback is Some(Sending(_, _)) {
    Some(Disabled)
  } else {
    Some(Ready(message))
  }
}

///|
fn Model::send_feedback(
  self : Model,
  entry : Entry,
  command : String,
  message : String,
  clear~ : Bool,
  action_emit : @cmd.Emit[Action],
) -> (Model, @cmd.Cmd) {
  let request = (@uuid.mint() + @uuid.mint()).replace_all(old="-", new="")
  let send = action_emit(
    FeedbackSubmitted(identity=entry.identity(), request~, message~),
  )
  self.commit_entry_change(
    entry,
    {
      ..entry,
      draft: if clear {
        { ..entry.draft, task: "", }
      } else {
        entry.draft
      },
      completion: if clear {
        None
      } else {
        entry.completion
      },
      feedback: Some(Sending(request, command)),
    },
    if clear {
      entry.with_submit_cleanup(send)
    } else {
      send
    },
    action_emit,
  )
}

///|
fn expire_notice(emit : @cmd.Emit[Msg], id : String) -> @cmd.Cmd {
  @cmd.delay(emit(NoticeExpired(id)), 3000)
}

///|
fn Model::submit_draft(
  self : Model,
  entry : Entry,
  draft : Draft,
  requests : Array[AttachmentRequest],
  choice : FollowupChoice?,
  sequence : Int32,
  emit : @cmd.Emit[Action],
) -> (Model, @cmd.Cmd) {
  let attachments = requests.map(request => request.source)
  let identity = entry.identity()
  let close = requests
    .filter(r => r.previewed)
    .map(r => r.preview(identity, emit, close=true))
  let submitted = draft.cloud_previews(requests)
  (
    self.with_entry({
      ..entry,
      completion: None,
      pending_submission: Some(
        PromptSubmission(
          sequence_before=sequence,
          draft,
          attachments=requests.map(request => request.id),
        ),
      ),
    }),
    @cmd.batch(
      [
        ..close,
        emit(
          match choice {
            Some(choice) =>
              FollowupSubmitted(
                identity~,
                draft=submitted,
                choice~,
                attachments~,
              )
            None if attachments.is_empty() => DraftSubmitted(identity~, draft~)
            None =>
              DraftAttachmentsSubmitted(
                identity~,
                draft=submitted,
                attachments~,
              )
          },
        ),
      ],
    ),
  )
}

///|
fn Model::update(
  self : Model,
  input : Input,
  msg : Msg,
  emit : @cmd.Emit[Msg],
  action_emit : @cmd.Emit[Action],
  locale~ : @i18n.Locale = English,
) -> (Model, @cmd.Cmd) {
  let self = self.with_entry_changes_applied(input)
  let entry = self.active(input)
  let self = self.with_entry(entry)
  match msg {
    NativeAction(action) => (self, action_emit(action(entry.draft)))
    NativeControl(owner, goal~, event) => {
      // Navigation and switching to a goal can retire a queued native event.
      guard owner == entry.identity() && goal == (input.goal.draft is Some(_)) else {
        return (self, @cmd.none)
      }
      self.update(input, event, emit, action_emit, locale~)
    }
    ActionPressed(owner, intent) => {
      guard entry.identity() == owner &&
        entry
        .action_buttons(locale~, input)
        .any(button => button.intent == intent && !button.disabled) else {
        return (self, @cmd.none)
      }
      match intent {
        StopRun => (self, action_emit(StopRequested(identity=entry.identity())))
        _ => self.update(input, SubmitRequested, emit, action_emit, locale~)
      }
    }
    CommandResultReceived(result) =>
      self.command_result(result, emit, action_emit)
    NoticeExpired(id) => {
      for target in self.entries {
        guard target.feedback == Some(Submitted(id)) else { continue }
        return (self.with_entry({ ..target, feedback: None, }), @cmd.none)
      }
      (self, @cmd.none)
    }
    PredictionAccepted => {
      guard entry.prediction_text(input) is Some(text) else {
        return (self, @cmd.none)
      }
      let (next, command) = entry.edited(input, text, action_emit)
      self.commit_entry_change(entry, next, command, action_emit)
    }
    ImageRead(identity, attachment_workspace, event) => {
      // A read belongs to the draft that selected it. Navigation may retain
      // that draft in the cache, but cannot redirect its bytes into another.
      guard self.callback_entry(input, identity, attachment_workspace)
        is Some(target) else {
        return (self, @cmd.none)
      }
      match event {
        @image_input.Reading =>
          self.commit_entry_change(
            target,
            {
              ..target,
              image_reads: target.image_reads + 1,
              image_error: None,
            },
            @cmd.none,
            action_emit,
          )
        @image_input.DocumentsReady(documents) => {
          guard target.image_reads > 0 else { return (self, @cmd.none) }
          let settled = { ..target, image_reads: target.image_reads - 1, }
          let sources = documents.map(document => {
            if identity.owner
              .host()
              .map_or(false, key => key.channel == @interop.Local) &&
              document.native_path is Some(path) {
              @protocol.AttachmentPath(path)
            } else {
              @protocol.AttachmentBytes(
                name=document.name,
                data_base64=document.data_base64,
              )
            }
          })
          let (next, command) = settled.prepare_attachments(sources, emit)
          self.commit_entry_change(target, next, command, action_emit)
        }
        @image_input.NativePicked(result) => {
          let (next, command) = match result {
            Ok(None) => return (self, @cmd.none)
            Ok(Some(path)) =>
              { ..target, image_error: None, }.prepare_attachments(
                [@protocol.AttachmentPath(path)],
                emit,
              )
            Err(message) =>
              ({ ..target, image_error: Some(Image(message)), }, @cmd.none)
          }
          self.commit_entry_change(target, next, command, action_emit)
        }
        @image_input.Failed(message) => {
          guard target.image_reads > 0 else { return (self, @cmd.none) }
          self.commit_entry_change(
            target,
            {
              ..target,
              image_reads: target.image_reads - 1,
              image_error: Some(Image(message)),
            },
            @cmd.none,
            action_emit,
          )
        }
      }
    }
    AttachmentPrepared(identity, attachment_workspace, id, result) => {
      guard self.callback_entry(input, identity, attachment_workspace)
        is Some(target) &&
        target.attachment_requests
        .iter()
        .find_first(request => {
          request.id == id && request.phase is AttachmentPreparing
        })
        is Some(_) else {
        return (self, @cmd.none)
      }
      let next = match result {
        Ok(@protocol.WorkspaceAttachment(path~)) =>
          target.without_attachment(id).attachment_reference(path)
        Ok(@protocol.AttachmentUploadRequired(name~))
        | Ok(@protocol.AttachmentImage(name~, ..)) =>
          target.with_attachment_phase(id, AttachmentStaged(name~))
        Ok(@protocol.AttachmentRefused(refusal)) =>
          target.attachment_failed(id, Refused(refusal))
        Err(message) => target.attachment_failed(id, message)
      }
      self.commit_entry_change(target, next, @cmd.none, action_emit)
    }
    AttachmentOpened(id) => {
      guard entry.attachment_requests.iter().find_first(r => r.id == id)
        is Some(request) &&
        request.phase is AttachmentStaged(_) else {
        return (self, @cmd.none)
      }
      let requests = entry.attachment_requests.map(r => {
        if r.id == id {
          { ..r, previewed: true, }
        } else {
          r
        }
      })
      (
        self.with_entry({ ..entry, attachment_requests: requests, }),
        request.preview(entry.identity(), action_emit),
      )
    }
    AttachmentCancelled(identity, attachment_workspace, id) => {
      guard input.identity == identity &&
        input.attachment_workspace() == attachment_workspace else {
        return (self, @cmd.none)
      }
      guard self.callback_entry(input, identity, attachment_workspace)
        is Some(target) &&
        target.attachment_requests.iter().find_first(r => r.id == id)
        is Some(request) &&
        request.phase is AttachmentStaged(_) else {
        return (self, @cmd.none)
      }
      self.commit_entry_change(
        target,
        {
          ..target.without_attachment(id),
          draft: target.draft.replace_preview(
            preview_path(id, attachment_name(request.source)),
            None,
          ),
        },
        request.preview(identity, action_emit, close=true),
        action_emit,
      )
    }
    AttachmentsImported(
      identity~,
      workspace~,
      sequence~,
      first~,
      draft~,
      choice~,
      paths~,
      failure~,
    ) => {
      guard self.callback_entry(input, identity, Some(workspace))
        is Some(target) &&
        target.identity() == identity &&
        target.attachment_requests.any(r => {
          r.id == first && r.phase is AttachmentImporting
        }) else {
        return (self, @cmd.none)
      }
      let mut next = target
      let mut sent = draft
      let commands = []
      if target.root is None && !paths.is_empty() {
        commands.push(
          action_emit(ConversationDirectoryRequested(identity~, recreate=false)),
        )
      }
      for (id, path) in paths {
        guard target.attachment_requests
          .iter()
          .find_first(r => r.id == id && r.phase is AttachmentImporting)
          is Some(request) else {
          return (self, @cmd.none)
        }
        commands.push(request.preview(identity, action_emit, close=true))
        next = {
          ..next.without_attachment(id),
          draft: next.draft.with_imported_attachment(
            id,
            request.source,
            path,
            root?=target.root,
          ),
        }
        sent = sent.with_imported_attachment(
          id,
          request.source,
          path,
          root?=target.root,
        )
      }
      if failure is Some(message) {
        let requests = next.attachment_requests.map(r => {
          if r.phase is AttachmentImporting {
            { ..r, phase: AttachmentStaged(name=attachment_name(r.source)), }
          } else {
            r
          }
        })
        return self.commit_entry_change(
          target,
          { ..next, attachment_requests: requests, image_error: Some(message), },
          @cmd.batch(commands),
          action_emit,
        )
      }
      let (model, send) = self.submit_draft(
        next,
        sent,
        [],
        choice,
        sequence,
        action_emit,
      )
      (model, @cmd.batch([..commands, send]))
    }
    ImageRemoved(_) | MentionRemoved(_) | ChangesRemoved(_) if input.presentation.disabled =>
      (self, @cmd.none)
    ImageRemoved(index) => {
      let next = {
        ..entry,
        draft: entry.draft.without_image(index),
        image_error: None,
      }
      self.commit_entry_change(entry, next, @cmd.none, action_emit)
    }
    FollowupMenuToggled => {
      guard input.presentation.primary_action
        is Running(
          queue_available=true,
          steer_available=true,
          submit=Steer
          | Queue,
          ..
        ) &&
        input.goal.draft is None else {
        return (self, @cmd.none)
      }
      (
        self.with_entry({
          ..entry,
          followup_menu_open: !entry.followup_menu_open,
        }),
        @cmd.none,
      )
    }
    FollowupMenuDismissed =>
      (self.with_entry({ ..entry, followup_menu_open: false, }), @cmd.none)
    FollowupSelected(value) => {
      guard input.presentation.primary_action
        is Running(
          queue_available=true,
          steer_available=true,
          submit=Steer
          | Queue,
          ..
        ) &&
        input.goal.draft is None else {
        return (self, @cmd.none)
      }
      let choice = match value {
        "steer" => SteerNow
        "queue" => QueueNext
        _ => return (self, @cmd.none)
      }
      (
        self.with_entry({
          ..entry,
          followup_choice: Some(choice),
          followup_menu_open: false,
        }),
        @cmd.none,
      )
    }
    TextChanged(_) | HistoryMoved(_) | CompletionAccept | CompletionPick(_) if input.presentation.disabled =>
      (self, @cmd.none)
    TextChanged(value) => {
      let (next, command) = entry.edited(input, value, action_emit)
      let next = if entry.feedback is Some(Submitted(_) | Failed(_, held=None)) {
        { ..next, feedback: None, }
      } else {
        next
      }
      self.commit_entry_change(entry, next, command, action_emit)
    }
    HistoryMoved(delta) =>
      match entry.history_moved(input, delta) {
        Some(next) =>
          self.commit_entry_change(entry, next, @cmd.none, action_emit)
        None => (self, @cmd.none)
      }
    QuoteReplied(reply) =>
      self.quote_replied(entry, input, reply, emit, action_emit)
    CompletionMove(delta) => {
      let next = if entry.completion is Some(completion) {
        {
          ..entry,
          completion: Some({
            ..completion,
            menu: completion.menu.shifted(delta),
          }),
        }
      } else {
        entry
      }
      (self.with_entry(next), reveal_completion_selection())
    }
    CompletionDismiss =>
      (self.with_entry({ ..entry, completion: None, }), @cmd.none)
    CompletionAccept => {
      guard entry.completion is Some(completion) &&
        completion.menu.current() is Some(item) else {
        return (self.with_entry({ ..entry, completion: None, }), @cmd.none)
      }
      let (next, command) = entry.accept_completion(item, locale, action_emit)
      self.commit_entry_change(entry, next, command, action_emit)
    }
    CompletionPick(index) => {
      guard entry.completion is Some(completion) &&
        completion.menu.get(index) is Some(item) else {
        return (self.with_entry({ ..entry, completion: None, }), @cmd.none)
      }
      let (next, command) = entry.accept_completion(item, locale, action_emit)
      self.commit_entry_change(entry, next, command, action_emit)
    }
    EntriesChanged => (self, @cmd.none)
    ChangesToggled =>
      (
        self.with_entry({ ..entry, changes_open: !entry.changes_open, }),
        @cmd.none,
      )
    ChangesDismissed(restore_focus~) =>
      (
        self.with_entry({ ..entry, changes_open: false, }),
        if restore_focus {
          @cmd.custom_cmd(
            _ => {
              if @dom.document()
                .query_selector(".composer-changes .mention-jump")
                .to_option()
                is Some(button) {
                @base_browser.focus_prevent_scroll(button)
              }
            },
            kind=@cmd.after_render,
          )
        } else {
          @cmd.none
        },
      )
    ChangesFileToggled(key) => {
      let collapsed = if entry.changes_collapsed.contains(key) {
        entry.changes_collapsed.filter(existing => existing != key)
      } else {
        entry.changes_collapsed + [key]
      }
      (self.with_entry({ ..entry, changes_collapsed: collapsed, }), @cmd.none)
    }
    ChangesRemoved(selections) => {
      // Review selections belong to the root. Keeping the local draft intact
      // until that action arrives also preserves an immediate remove/re-add
      // of the same snapshot before an input-only render is committed.
      let mut remaining = entry.draft
      for selection in selections {
        remaining = remaining.with_review_changes(selection, adding=false)
      }
      if entry.owner is @interop.Cloud(..) {
        return self.commit_entry_change(
          entry,
          { ..entry, draft: remaining, changes_open: false, },
          @cmd.none,
          action_emit,
        )
      }
      (
        self.with_entry({
          ..entry,
          changes_open: entry.changes_open &&
          remaining.mentions.any(mention => {
            mention.ref_ is @mention_context.ReviewChanges(_)
          }),
        }),
        action_emit(
          ReviewChangesRemoved(identity=entry.identity(), selections~),
        ),
      )
    }
    ChangesOpened(selection) =>
      (
        self.with_entry({ ..entry, changes_open: false, }),
        action_emit(ReviewChangesOpened(identity=entry.identity(), selection~)),
      )
    MentionRemoved(index) => {
      guard entry.draft.mentions.get(index) is Some(mention) else {
        return (self.with_entry(entry), @cmd.none)
      }
      self.commit_entry_change(
        entry,
        { ..entry, draft: entry.draft.without_mention(index), },
        action_emit(RootMentionRemoved(identity=entry.identity(), mention~)),
        action_emit,
      )
    }
    MentionJumped(index) => {
      guard entry.draft.mentions.get(index) is Some(mention) else {
        return (self.with_entry(entry), @cmd.none)
      }
      (
        self.with_entry(entry),
        action_emit(MentionOpened(identity=entry.identity(), mention~)),
      )
    }
    GoalCancelled =>
      self.commit_entry_change(
        entry,
        {
          ..entry,
          goal_draft: None,
          completion: None,
          pending_submission: entry.pending_prompt(),
        },
        action_emit(GoalCancelled(identity=entry.identity())),
        action_emit,
      )
    RetryFeedback => {
      let command = match entry.feedback {
        Some(Failed(Diagnostic(_), held=Some(command)) | RetryReady(command)) =>
          command
        _ => return (self, @cmd.none)
      }
      guard !input.presentation.disabled &&
        input.feedback_message({ ..entry.draft, task: command, })
        is Some(message) else {
        return (self, @cmd.none)
      }
      self.send_feedback(entry, command, message, clear=false, action_emit)
    }
    SubmitRequested if entry.feedback_submission(input) is Some(submission) =>
      match submission {
        Disabled => (self, @cmd.none)
        Ready(message) =>
          self.send_feedback(
            entry,
            entry.draft.task,
            message,
            clear=true,
            action_emit,
          )
      }
    // A shell command is acknowledged like a prompt: the root clears the
    // draft and advances the submission sequence once it accepts the command.
    SubmitRequested if input.shell_command(entry) is Some(command) => {
      let command = command.trim()
      guard !command.is_empty() else {
        return (self.with_entry(entry), @cmd.none)
      }
      if input.shell is ShellUnavailable {
        return (
          self.with_entry({ ..entry, completion: None, }),
          action_emit(ShellCommandUnavailable(identity=entry.identity())),
        )
      }
      guard entry.can_send(input) else {
        return (self.with_entry(entry), @cmd.none)
      }
      (
        self.with_entry({
          ..entry,
          completion: None,
          pending_submission: Some(
            PromptSubmission(
              sequence_before=input.submission_sequence,
              entry.draft,
              attachments=[],
            ),
          ),
        }),
        entry.with_submit_cleanup(
          action_emit(
            ShellCommandSubmitted(
              identity=entry.identity(),
              command=command.to_owned(),
            ),
          ),
        ),
      )
    }
    SubmitRequested if input.presentation.disabled => (self, @cmd.none)
    SubmitRequested =>
      if input.goal.draft is Some(_) {
        let text = entry.goal_draft.unwrap_or("").trim().to_owned()
        guard !text.is_empty() else {
          return (self.with_entry(entry), @cmd.none)
        }
        (
          self.with_entry({
            ..entry,
            completion: None,
            pending_submission: Some(
              GoalSubmission(sequence_before=input.submission_sequence, text),
            ),
          }),
          action_emit(
            GoalSubmitted(
              identity=entry.identity(),
              draft=text,
              prompt_present=!entry.draft.is_blank(),
            ),
          ),
        )
      } else {
        guard entry.can_send(input) &&
          (!entry.draft.is_blank() || !entry.attachment_requests.is_empty()) else {
          return (self.with_entry(entry), @cmd.none)
        }
        // Compare the textarea with the original text, while tracking the
        // expanded prompt for acknowledgement by the root.
        let editor = entry
        let entry = { ..entry, draft: input.expanded(entry.draft), }
        let choice = entry.submission_choice(input)
        let (model, send) = if !entry.attachment_requests.is_empty() &&
          entry.owner is @interop.Host(host) {
          guard entry.attachment_workspace is Some(workspace) else {
            return (self, @cmd.none)
          }
          let requests = entry.attachment_requests.map(r => {
            ..r,
            phase: AttachmentImporting,
          })
          (
            self.with_entry({
              ..entry,
              completion: None,
              attachment_requests: requests,
              image_error: None,
            }),
            import_attachments(
              entry.identity(),
              host,
              workspace,
              requests,
              input.submission_sequence,
              entry.draft,
              choice,
              emit,
            ),
          )
        } else {
          self.submit_draft(
            entry,
            entry.draft,
            entry.attachment_requests,
            choice,
            input.submission_sequence,
            action_emit,
          )
        }
        (model, editor.with_submit_cleanup(send))
      }
    SymbolsLoaded(owner~, root~, query~, items~) => {
      // The declared subscription already muted replies whose (channel, root,
      // query) key is no longer wanted; this guard restates that declaration
      // against the reconciled entry, so a menu closed by a context switch in
      // the same pass also rejects the reply instead of reopening.
      guard owner == entry.owner &&
        entry.root is Some(entry_root) &&
        entry_root == root &&
        Trigger::parse(entry.draft.task, inline_markers="$#") is Some(trigger) &&
        trigger.marker() == "#" &&
        trigger.query() == query &&
        entry.completion is Some(completion) &&
        completion.kind is Symbols &&
        completion.menu.loading() else {
        return (self.with_entry(entry), @cmd.none)
      }
      let rows = items.map(CompletionItem::from_symbol)
      let symbol_cache : SymbolCache = {
        owner: Some(owner),
        root: Some(root),
        query,
        items: rows,
      }
      (
        self.with_entry({
          ..entry,
          symbol_cache,
          completion: entry.completion_for(
            input,
            entry.draft.task,
            symbol_cache,
            files=entry.file_completion.files(),
            files_loading=entry.file_completion.loading(),
          ),
        }),
        @cmd.none,
      )
    }
    SymbolsFailed(owner~, root~, query~) =>
      self.update(
        input,
        SymbolsLoaded(owner~, root~, query~, items=[]),
        emit,
        action_emit,
      )
    CompletionPump => {
      // Committing the reconciled entry above is this tick's real work: the
      // subscription diff after every update re-derives the declared lookups
      // from that entry, so input-only changes (root, file-index state,
      // context) re-key or cancel them within one pump period. The only
      // remaining imperative duty is nudging the root to (re)build a missing
      // file index.
      guard entry.completion is Some(completion) &&
        completion.kind is Files &&
        completion.menu.loading() &&
        entry.file_completion is Local(loading=true, ..) &&
        input.file_index.needs_start() else {
        return (self.with_entry(entry), @cmd.none)
      }
      (
        self.with_entry(entry),
        action_emit(FileIndexEnsured(identity=entry.identity())),
      )
    }
    FilesLoaded(owner~, root~, query~, epoch~, files~) => {
      let next = entry
        .settled_file_completion(input, owner, root, query, epoch, Some(files))
        .unwrap_or(entry)
      (self.with_entry(next), @cmd.none)
    }
    FilesFailed(owner~, root~, query~, epoch~) => {
      let next = entry
        .settled_file_completion(input, owner, root, query, epoch, None)
        .unwrap_or(entry)
      (self.with_entry(next), @cmd.none)
    }
  }
}

///|
/// Declare what should be in flight for the current state. Remote completion
/// lookups are subscriptions, not commands: while a loading menu wants a
/// (channel, root, query) lookup, that lookup is declared here, and any state
/// or input change that stops wanting it unloads the subscription — which
/// cancels the pending debounce timer or mutes the reply inside the effect
/// package. Every staleness axis lives in the subscription key, in one place,
/// instead of being re-checked at issue, delay-fire, and ingest time.
fn Model::subscriptions(
  self : Model,
  input : Input,
  emit : @cmd.Emit[Msg],
) -> @sub.Sub {
  @sub.batch([
    // Owner changes can come from parent input alone, without a composer message.
    @sub.every(1000, emit(EntriesChanged)),
    self.editing_subscriptions(input, emit),
    changes_dismiss_subscription(self.active(input), emit),
    followup_back_subscription(self.active(input), emit),
  ])
}

///|
/// Back closes the follow-up menu. The menu closes itself when focus leaves
/// it, so it is never left open under another page or the drawer.
fn followup_back_subscription(entry : Entry, emit : @cmd.Emit[Msg]) -> @sub.Sub {
  guard entry.followup_menu_open else { return @sub.none }
  @dismiss.on_back(
    "composer-followup-back",
    level=TopLayer,
    emit.map((_ : Unit) => FollowupMenuDismissed),
  )
}

///|
fn Model::editing_subscriptions(
  self : Model,
  input : Input,
  emit : @cmd.Emit[Msg],
) -> @sub.Sub {
  if self.applied_changes < input.entry_changes.length() {
    return @sub.every(150, emit(EntriesChanged))
  }
  let entry = self.active(input)
  guard entry.completion is Some(completion) && completion.menu.loading() else {
    return @sub.none
  }
  // Subscriptions are only re-derived when a message is processed, so every
  // remote-backed loading menu keeps one pump tick alive. Each tick commits
  // the reconciled entry, which turns input-only changes (root, file-index
  // state, context) into a re-keyed or cancelled lookup below.
  let subs = [@sub.every(150, emit(CompletionPump))]
  match completion.kind {
    Symbols =>
      if entry.root is Some(root) &&
        Trigger::parse(entry.draft.task, inline_markers="$#") is Some(trigger) &&
        trigger.marker() == "#" {
        let owner = entry.owner
        let query = trigger.query()
        subs.push(
          @symbols.searching(
            owner,
            cloud?=input.cloud_access,
            query,
            root~,
            loaded=items => emit(SymbolsLoaded(owner~, root~, query~, items~)),
            failed=emit(SymbolsFailed(owner~, root~, query~)),
          ),
        )
      }
    Files =>
      if entry.root is Some(root) &&
        Trigger::parse(entry.draft.task, inline_markers="$#@") is Some(trigger) &&
        trigger.marker() == "@" &&
        input.file_index is FileIndexReady(truncated=true, ..) {
        let owner = entry.owner
        guard owner.host() is Some(host) else { return @sub.none }
        let query = trigger.query()
        let epoch = input.file_index.epoch()
        subs.push(
          @files.Request(host.channel, host.session, Some(root)).searching(
            query,
            epoch~,
            loaded=(files, _limit_hit) => {
              emit(FilesLoaded(owner~, root~, query~, epoch~, files~))
            },
            failed=() => emit(FilesFailed(owner~, root~, query~, epoch~)),
          ),
        )
      }
    SlashCommands(_) | SkillMentions => ()
  }
  @sub.batch(subs)
}

///|
/// Create the package-owned composer component. The root provides only
/// `Input` values and receives only deliberate `Action`s.
pub fn component(
  locale : @rabbita.Val[@i18n.Locale],
  input : @rabbita.Val[Input],
  action_emit : @cmd.Emit[Action],
  native_editor? : @rabbita.Val[NativeEditorPresentation],
  header? : @rabbita.Val[@html.Html],
) -> (@rabbita.Val[@html.Html], @cmd.Emit[QuoteReply], @cmd.Emit[CommandResult]) {
  let surface = native_editor.unwrap_or(@rabbita.Val::constant(Hidden))
  let context = input.map3(locale, surface, (input, locale, surface) => {
    (input, locale, surface)
  })
  let typing = Typing::new()
  let (state, emit) = @rabbita.create_state_with_input(
    input=context,
    init=(_, context) => (Model(context.0), @cmd.none),
    update=(state, context, msg, emit) => {
      let (input, locale, surface) = context
      let state = typing.take(state)
      if msg is NativeControl(_, _, ..) && surface is Hidden {
        typing.latest = Some((state, input, locale))
        return (state, typing.sync())
      }
      let (next, command) = state.update(input, msg, emit, action_emit, locale~)
      let entry = next.active(input)
      let snapshot = if entry.owner is @interop.Cloud(..) {
        Some((entry.owner, entry.review_changes()))
      } else {
        None
      }
      let context = if next.review_context_snapshot != snapshot &&
        snapshot is Some((_, selections)) {
        action_emit(
          ReviewContextChanged(identity=entry.identity(), selections~),
        )
      } else {
        @cmd.none
      }
      let next = { ..next, review_context_snapshot: snapshot, }
      typing.latest = Some((next, input, locale))
      (next, @cmd.batch([command, context, typing.sync()]))
    },
    subscriptions=(state, context, emit) => {
      let (input, locale, surface) = context
      let subs = @sub.batch([
        state.subscriptions(input, emit),
        typing.subscription(emit),
      ])
      match surface {
        Hidden => subs
        Editing(sending~) =>
          @sub.batch([
            subs,
            state
            .active(input)
            .native_editor_subscription(input, locale, sending~, emit),
          ])
      }
    },
  )
  let header_val = header.unwrap_or(@rabbita.Val::constant(@html.nothing))
  let html = state.view3(context, header_val, (state, context, header) => {
    let (input, locale, surface) = context
    typing.latest = Some((state, input, locale))
    let state = typing.shown(state)
    typing.render(state, input)
    state
    .active(input)
    .view(
      locale~,
      emit,
      action_emit,
      input,
      native=surface is Editing(..),
      header~,
    )
  })
  (
    html,
    emit.map(reply => QuoteReplied(reply)),
    emit.map(result => CommandResultReceived(result)),
  )
}
