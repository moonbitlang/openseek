///|
/// One mention attached to a composer draft. The reference is the durable
/// envelope form; the optional range preserves an exact editor selection.
#derive(Eq, @debug.Debug)
pub(all) struct Mention {
  ref_ : @mention_context.MentionRef
  range : @common.Range?
}

///|
/// Convert editor feedback to the shared annotation envelope. Original-revision
/// feedback keeps its source lines without claiming a working-file selection.
pub fn Mention::editor_annotation(
  file : String,
  range : @common.Range,
  quote : String,
  comment : String,
  side~ : @mention_context.AnnotationSide = @mention_context.WorkingRevision,
) -> Mention {
  {
    ref_: Annotation(
      file~,
      start_line=range.start_line_number,
      end_line=range.end_line_number,
      quote~,
      comment~,
      side~,
    ),
    range: if side is OriginalRevision {
      None
    } else {
      Some(range)
    },
  }
}

///|
/// The complete editable value owned by one composer entry.
#derive(Eq, @debug.Debug)
pub(all) struct Draft {
  task : String
  mentions : Array[Mention]
  images : Array[Image]
}

///|
/// The conversation owner plus the archive-fact cursor at which its local
/// composer entry was created. Every conversation-scoped action carries this
/// identity so the root can reject a stale command after archive changes.
#derive(Eq, @debug.Debug)
pub(all) struct Identity {
  owner : @interop.ConversationIdentity
  archive_generation : Int32
}

///|
/// The root-owned state of the shared workspace-file index. The composer only
/// needs enough information to decide whether local matches are final, a full
/// Host query is required, or the index must be started.
#derive(Eq, @debug.Debug)
pub(all) enum FileIndex {
  FileIndexEmpty(epoch~ : Int32)
  FileIndexLoading(epoch~ : Int32)
  FileIndexReady(epoch~ : Int32, truncated~ : Bool)
  FileIndexFailed(epoch~ : Int32)
}

///|
/// A standing-goal command that has been sent but not yet proven by a durable
/// transcript marker.
#derive(Eq, @debug.Debug)
pub(all) enum GoalPending {
  GoalSetting(String)
  GoalClearing
}

///|
/// Goal data needed by the composer. `draft` being present means the textarea
/// is editing the standing goal while preserving the prompt underneath it.
#derive(Eq)
pub(all) struct GoalInput {
  draft : String?
  standing : @transcript.GoalStanding?
  pending : GoalPending?
}

///|
/// One slash-command row supplied by the conversation implementation. The
/// component owns filtering and selection, while OpenSeek and Codex retain
/// their distinct command catalogs and execution semantics.
#derive(Eq, @debug.Debug)
pub(all) struct SlashCommand {
  label : String
  detail : String
  command : String
  // Makes the command a prompt rather than an action: accepting it leaves the
  // label in the draft, and a draft sent as the label plus optional text
  // sends this prompt followed by that text.
  prompt : String?
}

///|
/// Which primary action the composer should expose for the visible
/// conversation. Availability is root-owned; button behavior remains a typed
/// composer action.
#derive(Eq, @debug.Debug)
pub(all) enum RunningSubmit {
  Steer
  Queue
  SaveQueue
}

///|
#derive(Eq, @debug.Debug)
pub(all) enum FollowupChoice {
  SteerNow
  QueueNext
}

///|
#derive(Eq, @debug.Debug)
pub(all) enum PrimaryAction {
  Send(available~ : Bool)
  SaveQueuedInput(available~ : Bool)
  Running(
    steer_available~ : Bool,
    can_stop~ : Bool,
    submit~ : RunningSubmit,
    queue_available~ : Bool,
  )
}

///|
/// The exact permission question currently blocking an OpenSeek tool. This is
/// plain state: the composer owns its presentation and emits a typed answer.
#derive(Eq)
pub(all) struct ApprovalNotice {
  id : String
  tool_name : String
  detail : String
  // A session.send question uses detail as the target id; its title is UI data.
  target_label : String?
  body : String?
  answered : Bool
}

///|
#derive(Eq)
pub(all) struct PendingSteerInput {
  id : String
  content : String
}

///|
#derive(Eq)
pub(all) enum QueuedInputState {
  Queueing
  Queued(editing~ : Bool, interactive~ : Bool, steer_available~ : Bool)
}

///|
#derive(Eq)
pub(all) struct QueuedInput {
  id : String
  content : String
  state : QueuedInputState
}

///|
/// One typed component in the context column above the editable composer.
/// Callers provide only canonical state; this package owns the DOM and maps
/// every interactive affordance back to an identity-scoped `Action`.
#derive(Eq)
pub(all) enum ContextComponent {
  ConnectionBanner(device_name~ : String?)
  SubrunDock(lanes~ : Array[@subrun.Lane])
  ApiSetupNotice(text~ : String)
  // The provider balance or MoonBit 365 quota is about to stop runs; the
  // button opens API settings where the details live.
  BalanceNotice(text~ : String, button~ : String)
  MoonBit365PrivacyNotice
  ApprovalRequest(ApprovalNotice)
  PendingSteerPanel(items~ : Array[PendingSteerInput])
  // `!` commands submitted from this composer that are still running on the
  // host, oldest first. Each settles when its result reaches the engine.
  ShellCommandsRunning(commands~ : Array[ShellCommand], show_terminal~ : Bool)
  QueuedInputPanel(items~ : Array[QueuedInput], enabled~ : Bool)
  CompactionNotice(queued~ : Bool)
  // The last turn stopped at the model's context ceiling instead of
  // answering, so the work continues in the next turn, from the checkpoint
  // summary the engine wrote on its way out. `continue_available` is false
  // while the draft holds something of the person's own: the offered
  // continuation must never replace text, mentions, or images already there.
  ContextYieldNotice(continue_available~ : Bool)
  ConversationDirectoryNotice(
    text~ : String,
    button~ : String,
    recreate~ : Bool,
  )
  WorktreePlacementNotice
  MissingWorktreeNoticeComponent(MissingWorktreeNotice)
}

///|
/// The state of one Git control in the composer's status row.
#derive(Eq)
pub(all) struct GitControl {
  presentation : GitPresentation
  open : Bool
}

///|
/// OpenSeek's approval mode menu: whether the person answers this
/// conversation's permission questions or a reviewer answers them first.
#derive(Eq)
pub(all) struct ApprovalSelect {
  mode : @protocol.OpenSeekApproval
  open : Bool
  // Off while a turn runs: its engine keeps the policy it started with, so a
  // mode chosen then would show a mode that is not in effect.
  enabled : Bool
}

///|
/// One typed component in the toolbar's status row. No caller-rendered HTML,
/// command, or emit callback crosses the shared component boundary.
#derive(Eq)
pub(all) enum StatusComponent {
  ModelStatus(ModelSelect)
  ReasoningStatus(ReasoningSelect)
  GitStatus(GitControl)
  WorktreeStatus(WorktreeControl)
  ApprovalStatus(ApprovalSelect)
}

///|
/// Root-owned presentation surrounding the editable composer. Presentation
/// state is plain data and is never retained by the component Model.
#derive(Eq)
pub(all) struct Presentation {
  context : Array[ContextComponent]
  status : Array[StatusComponent]
  placeholder : String
  // A read-only Codex task still renders its transcript and status, but its
  // textarea must not accept edits that can never be submitted.
  disabled : Bool
  // Keep keyboard focus while the turn starts, even though edits are locked.
  starting : Bool
  primary_action : PrimaryAction
  images_enabled : Bool
}

///|
/// How `!`-prefixed drafts are interpreted and executed by the composer.
#derive(Eq)
pub(all) enum ShellAvailability {
  /// `!` is ordinary prompt text (e.g. non-OpenSeek or editing a queued item).
  ShellOff
  /// `!` submits a shell command to an interactive terminal tab.
  ShellAvailable
  /// `!` is recognized as shell syntax, but this client cannot run terminals
  /// (e.g. mobile web or native mobile shell); submission is rejected before
  /// entering pending submission state so the draft stays intact.
  ShellUnavailable
}

///|
/// The filesystem placement a conversation exposes to the composer.
///
/// Project, worktree, and live Cloud conversations share one concrete
/// directory for file and symbol indexing. Independent Host
/// conversations authorize their standalone `store` for attachments immediately
/// while exposing `directory` only once the host has allocated that session's
/// folder on disk.
#derive(Debug, Eq)
pub(all) enum Workspace {
  Directory(@common.Uri)
  Independent(store~ : @common.Uri, directory~ : @common.Uri?)
}

///|
/// The concrete checkout directory for `@` file completion and `#` symbols.
pub fn Input::root(self : Input) -> @common.Uri? {
  match self.workspace {
    Some(Directory(root)) => Some(root)
    Some(Independent(directory~, ..)) => directory
    None => None
  }
}

///|
/// Host attachment staging is scoped to a workspace. Cloud staging is
/// scoped to the conversation and does not require filesystem access.
pub fn Input::attachment_workspace(self : Input) -> @common.Uri? {
  if self.identity.owner is @interop.Cloud(..) {
    return None
  }
  match self.workspace {
    Some(Directory(root)) => Some(root)
    Some(Independent(store~, ..)) => Some(store)
    None => None
  }
}

///|
#derive(Eq)
pub(all) enum ToolbarCommands {
  NoPickers
  DesktopPickers
  NativePickers
}

///|
/// The complete root-to-composer boundary. It contains canonical external
/// facts and view-only presentation, never the root application Model or Msg.
#derive(Eq)
pub(all) struct Input {
  identity : Identity
  draft : Draft
  goal : GoalInput
  // Canonical turn identity, including transitions while this entry is hidden.
  turn_id : String?
  // Eligible finished OpenSeek snapshot; absent for hidden or other-engine composers.
  prediction_source : Int32?
  prediction : @wire.PredictionRecord?
  slash_commands : Array[SlashCommand]
  toolbar_commands : ToolbarCommands
  // Whether a draft beginning with `!` is a shell command, and whether this
  // client can execute it (see `Input::shell_command`).
  shell : ShellAvailability
  // The prompts this conversation has already sent, oldest first, as the
  // composer recalls them with the arrow keys.
  history : Array[String]
  workspace : Workspace?
  cloud_access : @cloud_client.Access?
  // Cloud sessions restore unsent attachments with the draft.
  staged_attachments : Array[@protocol.AttachmentSource]
  installed_skills : Array[@skills.Installation]
  context_generation : Int32
  submission_sequence : Int32
  // Detach an unacknowledged prompt from the live editor while its async
  // transport is in flight, before `submission_sequence` advances.
  detach_pending_submission : Bool
  entry_changes : Array[EntryChange]
  file_candidates : Array[@pathx.Relative]
  open_files : Array[@pathx.Relative]
  active_file : @pathx.Relative?
  file_index : FileIndex
  presentation : Presentation
}

///|
/// Deliberate operations emitted by the composer. Raw keystrokes, completion
/// navigation, debounce ticks, and async replies remain private to the package.
pub(all) enum Action {
  DraftSubmitted(identity~ : Identity, draft~ : Draft)
  DraftAttachmentsSubmitted(
    identity~ : Identity,
    draft~ : Draft,
    attachments~ : Array[@protocol.AttachmentSource],
  )
  FollowupSubmitted(
    identity~ : Identity,
    draft~ : Draft,
    choice~ : FollowupChoice,
    attachments~ : Array[@protocol.AttachmentSource],
  )
  DraftPresenceChanged(
    identity~ : Identity,
    present~ : Bool,
    cleared_source~ : Draft?,
  )
  ReviewContextChanged(
    identity~ : Identity,
    selections~ : Array[@mention_context.ReviewChanges],
  )
  ReviewChangesRemoved(
    identity~ : Identity,
    selections~ : Array[@mention_context.ReviewChanges],
  )
  ReviewChangesOpened(
    identity~ : Identity,
    selection~ : @mention_context.ReviewChanges,
  )
  RootMentionRemoved(identity~ : Identity, mention~ : Mention)
  FeedbackSignIn(identity~ : Identity, draft~ : String, held~ : String?)
  FeedbackSubmitted(identity~ : Identity, request~ : String, message~ : String)
  SlashCommand(identity~ : Identity, command~ : String)
  // A `!` draft was submitted: run `command` (the text after `!`, trimmed and
  // non-empty) and hand its output to the conversation.
  ShellCommandSubmitted(identity~ : Identity, command~ : String)
  // A `!` draft was submitted on a client that recognizes shell mode but
  // cannot open terminals; the draft was left intact without pending state.
  ShellCommandUnavailable(identity~ : Identity)
  CommandResultRecovered(identity~ : Identity)
  CommandResultSubmitted(
    identity~ : Identity,
    id~ : String,
    text~ : String,
    choice~ : FollowupChoice?,
  )
  // Show the terminal tab of the running `!` command with stable `id`.
  ShellTerminalRequested(identity~ : Identity, id~ : String)
  PreviewAttachment(
    identity~ : Identity,
    path~ : @common.Uri,
    source~ : @protocol.AttachmentSource?,
  )
  MentionOpened(identity~ : Identity, mention~ : Mention)
  GoalEditStarted(identity~ : Identity)
  GoalCancelled(identity~ : Identity)
  GoalCleared(identity~ : Identity)
  GoalSubmitted(identity~ : Identity, draft~ : String, prompt_present~ : Bool)
  StopRequested(identity~ : Identity)
  // The person accepted the composer's offer to continue after a context
  // yield: submit the composer's continuation prompt as an ordinary turn.
  ContextContinueRequested(identity~ : Identity)
  FileIndexEnsured(identity~ : Identity)
  ModelMenuToggled(identity~ : Identity)
  ReasoningMenuToggled(identity~ : Identity)
  SelectMenuDismissed(identity~ : Identity)
  ModelSelected(identity~ : Identity, value~ : String, draft~ : Draft)
  ReasoningSelected(identity~ : Identity, value~ : String)
  ApprovalAnswered(identity~ : Identity, id~ : String, allow~ : Bool)
  GitDetailsToggled(identity~ : Identity)
  WorktreeModeToggled(identity~ : Identity)
  ApprovalMenuToggled(identity~ : Identity)
  ApprovalSelected(identity~ : Identity, mode~ : @protocol.OpenSeekApproval)
  ApiSetupRequested(identity~ : Identity)
  MoonBit365PrivacySettingsRequested(identity~ : Identity)
  MoonBit365PrivacyDismissed(identity~ : Identity)
  QueuedInputEditRequested(identity~ : Identity, id~ : String)
  QueuedInputSteerRequested(identity~ : Identity, id~ : String)
  QueuedInputDeleteRequested(identity~ : Identity, id~ : String)
  ConversationDirectoryRequested(identity~ : Identity, recreate~ : Bool)
  WorktreePlacementRetried(identity~ : Identity)
  MissingWorktreeRebuildRequested(identity~ : Identity)
  MissingWorktreeArchiveRequested(identity~ : Identity)
}

///|
/// Every public operation is scoped to the exact composer entry that emitted
/// it. Owners validate this identity before interpreting the operation.
pub fn Action::identity(self : Action) -> Identity {
  match self {
    DraftSubmitted(identity~, ..)
    | DraftAttachmentsSubmitted(identity~, ..)
    | FollowupSubmitted(identity~, ..)
    | DraftPresenceChanged(identity~, ..)
    | ReviewContextChanged(identity~, ..)
    | ReviewChangesRemoved(identity~, ..)
    | ReviewChangesOpened(identity~, ..)
    | RootMentionRemoved(identity~, ..)
    | FeedbackSignIn(identity~, ..)
    | FeedbackSubmitted(identity~, ..)
    | SlashCommand(identity~, ..)
    | ShellCommandSubmitted(identity~, ..)
    | ShellCommandUnavailable(identity~)
    | CommandResultRecovered(identity~)
    | CommandResultSubmitted(identity~, ..)
    | ShellTerminalRequested(identity~, ..)
    | PreviewAttachment(identity~, ..)
    | MentionOpened(identity~, ..)
    | GoalEditStarted(identity~)
    | GoalCancelled(identity~)
    | GoalCleared(identity~)
    | GoalSubmitted(identity~, ..)
    | StopRequested(identity~)
    | ContextContinueRequested(identity~)
    | FileIndexEnsured(identity~)
    | ModelMenuToggled(identity~)
    | ReasoningMenuToggled(identity~)
    | SelectMenuDismissed(identity~)
    | ModelSelected(identity~, ..)
    | ReasoningSelected(identity~, ..)
    | ApprovalAnswered(identity~, ..)
    | GitDetailsToggled(identity~)
    | WorktreeModeToggled(identity~)
    | ApprovalMenuToggled(identity~)
    | ApprovalSelected(identity~, ..)
    | ApiSetupRequested(identity~)
    | MoonBit365PrivacySettingsRequested(identity~)
    | MoonBit365PrivacyDismissed(identity~)
    | QueuedInputEditRequested(identity~, ..)
    | QueuedInputSteerRequested(identity~, ..)
    | QueuedInputDeleteRequested(identity~, ..)
    | ConversationDirectoryRequested(identity~, ..)
    | WorktreePlacementRetried(identity~)
    | MissingWorktreeRebuildRequested(identity~)
    | MissingWorktreeArchiveRequested(identity~) => identity
  }
}

///|
/// Changes to cached editor ownership, applied in order even while hidden.
#derive(Eq)
pub(all) enum EntryChange {
  Retire(@interop.ConversationIdentity)
  Move(
    from~ : @interop.ConversationIdentity,
    to~ : @interop.ConversationIdentity,
  )
}

///|
pub fn EntryChange::retires(
  self : EntryChange,
  owner : @interop.ConversationIdentity,
) -> Bool {
  match self {
    Retire(retired) => retired == owner
    Move(from~, ..) => from == owner
  }
}
