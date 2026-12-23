///|
/// A creation reply can identify the project before the server returns the
/// assigned worktree. Older offline catalogs also know at most the project.
#derive(Eq)
pub(all) enum SessionLocation {
  Known(@workspace.Location)
  Unresolved(@workspace.ProjectId?)
}

///|
pub fn Session::project_id(self : Session) -> @workspace.ProjectId? {
  match self.location {
    Known(location) => location.project_id()
    Unresolved(id) => id
  }
}

///|
pub fn Session::known_location(self : Session) -> @workspace.Location? {
  match self.location {
    Known(location) => Some(location)
    Unresolved(_) => None
  }
}

///|
#derive(Eq)
pub(all) struct Session {
  location : SessionLocation
  github_resource : (String, String)?
  pull_requests : Array[String]
  id : String
  title : String?
  updated_at : Double?
  generating : Bool
  scheduled : Bool
  archived : Bool
  // The policy the next engine starts with; a running turn keeps its own.
  approval : String
  model : @deepseek.DsVariant
  thinking : @protocol.Thinking
}

///|
#derive(Eq)
pub(all) struct Record {
  task_id : String
  kind : String
  data : Json
  created_at : Double
  // Native User sequence; absent for service-only submissions.
  engine_sequence : Int32?
}

///|
#derive(Eq)
pub(all) struct History {
  etag : String?
  offset : Int32?
  prediction : @wire.PredictionRecord?
  session : @protocol.SessionDocument
  messages : Array[Record]
  generating : Bool
}

///|
#derive(Eq)
pub(all) struct Event {
  session_id : String
  task_id : String
  seq : Int32
  kind : String
  data : Json
}

///|
/// Only a submitted snapshot is retained here. The shared composer owns all
/// editable drafts, their revisions, and delivery acknowledgement.
#derive(Eq)
pub struct Submission {
  content : @wire.Content
  // The submitted draft as seen by its author while files and history arrive.
  preview : @composer.Draft
  known_tasks : Array[String]
  // Earliest turn that could contain this send, captured before the request.
  first_history_offset : Int32
  result_id : String?
  preserve_draft : Bool
}

///|
/// A start observed on the session stream before its user record arrives.
#derive(Eq)
pub struct AdmittedPrompt {
  task : String
  request : Int32
  draft : @composer.Draft
  // Next turn to check if the latest history window skips over this prompt.
  next_history_offset : Int32
}

///|
/// A mid-turn steer applied on the stream before its user record arrives.
#derive(Eq)
pub struct AdmittedSteer {
  task : String
  submission_id : String
  draft : @composer.Draft
  after_pending_assistants : Int32
}

///|
/// One row in a Cloud transcript projection: durable history or a provisional
/// user submission with a stable render identity.
#derive(Eq)
pub(all) enum VisibleItem {
  Durable(@transcript.TranscriptItem)
  Provisional(id~ : String, @transcript.TranscriptItem)
}

///|
/// Recovery includes the fresh stream's history synchronization. Definitive
/// errors disconnect until the conversation is explicitly opened again.
#derive(Eq)
pub(all) enum WatchStatus {
  Watching
  Reconnecting
  Disconnected
}

///|
#derive(Eq)
pub struct PendingAssistant {
  task : String
  // The first history read that may retire this preview. `None` when this
  // connection observed the task from its start: every reply of the task then
  // has its own preview, created in order, so any read holding the next
  // unclaimed matching record owns it.
  history_request : Int32?
  item : @transcript.TranscriptItem
}

///|
#derive(Eq)
pub(all) struct Conversation {
  records : Array[Record]
  other_history : CachedTranscript?
  // Navigation and earliest visible turn to restore after changing views.
  history_restore_range : (Int32, Int32)?
  history_cached : Bool
  history_etag : String?
  history_reading : Bool
  history_cache_request : Int32?
  history_window : HistoryWindow
  // Request, requested offset, and the navigation that owns the prepend.
  history_older_request : (Int32, Int32, Int32)?
  // Request and offset of an earlier turn being reconciled in the background.
  history_turn_request : (Int32, Int32)?
  // Compare the first snapshot after a revisit that shares an earlier read.
  history_resume_baseline : (String?, Int32?)?
  history_refresh_after_read : Bool
  // Last task lifecycle event supplies status while canonical history reloads.
  events : Array[Event]
  document : @protocol.SessionDocument
  prediction : @wire.PredictionRecord?
  request : Int32
  send_request : Int32
  loading : Bool
  sending : Bool
  generating : Bool
  unseen_finish : Bool
  // Retain the current native reply for completion notifications while history loads.
  notification_answer : String?
  // Last live completion handled, independent of history replacement.
  last_finished_task : String?
  // Keep observing a known run through its idle snapshot until the terminal
  // event arrives. An idle snapshot alone is not a completion notification.
  observed_task : String?
  history_required : Bool
  submission_sequence : Int32
  // Seed the shared composer when recovering input or editing a queued item.
  // Clear only when that input is admitted, not when its send fails.
  initial_submission : @composer.Draft?
  initial_attachments : Array[@protocol.AttachmentSource]
  uploads : Array[UploadedAttachment]
  shell_commands : Array[@composer.ShellCommand]
  pending : Submission?
  admitted_prompts : Array[AdmittedPrompt]
  admitted_steers : Array[AdmittedSteer]
  // One command waiting for session creation or the first SSE snapshot.
  client_tools_ready : Bool
  outgoing : PendingCommand?
  stream : StreamLease?
  questions : @user_questions.Model
  control : ControlState?
  control_inputs : Array[ControlInput]
  queue_edit : String?
  watch_request : Int32
  watch_status : WatchStatus
  task : String?
  last_seq : Int32?
  // Provisional text belongs to this response stream, never to history.
  live : @engine_session.Stream
  // Highest native sequence read when the current model step began. Only
  // reasoning committed after it can hide this step's sealed preview.
  reasoning_frontier : Int32
  // Committed replies waiting for the history read triggered by their SSE.
  pending_assistants : Array[PendingAssistant]
  // The task whose start this observation connection delivered.
  live_task : String?
  assistant_handoffs : Map[String, Int32]
  heartbeat : @transcript.RunHeartbeat?
  retrying : @transcript.RunStage?
  controls : @engine_session.State
  // The permission question this client answered, kept answered until the
  // control snapshot settles it or publishes another.
  approval_answered : String?
  notice : Notice?
}

///|
fn Conversation::empty() -> Conversation {
  {
    records: [],
    other_history: None,
    history_restore_range: None,
    history_cached: false,
    history_etag: None,
    history_reading: false,
    history_cache_request: None,
    history_window: HistoryWindow::empty(),
    history_older_request: None,
    history_turn_request: None,
    history_resume_baseline: None,
    history_refresh_after_read: false,
    events: [],
    document: {
      version: None,
      id: None,
      system_prompt: None,
      events: Some([]),
    },
    prediction: None,
    request: 0,
    send_request: 0,
    loading: true,
    sending: false,
    generating: false,
    unseen_finish: false,
    notification_answer: None,
    last_finished_task: None,
    observed_task: None,
    history_required: true,
    submission_sequence: 0,
    initial_submission: None,
    initial_attachments: [],
    uploads: [],
    shell_commands: [],
    pending: None,
    admitted_prompts: [],
    admitted_steers: [],
    client_tools_ready: false,
    outgoing: None,
    stream: None,
    questions: @user_questions.Model(),
    control: None,
    control_inputs: [],
    queue_edit: None,
    watch_request: 0,
    watch_status: Watching,
    task: None,
    last_seq: None,
    live: @engine_session.Stream::empty(),
    reasoning_frontier: 0,
    pending_assistants: [],
    live_task: None,
    assistant_handoffs: Map([]),
    heartbeat: None,
    retrying: None,
    controls: @engine_session.State::empty(),
    approval_answered: None,
    notice: None,
  }
}

///|
#derive(Eq)
pub(all) enum Destination {
  Independent
  ExistingProject(@workspace.ProjectId)
  ImportGithub(String, String)
}

///|
#derive(Eq)
pub struct Creation {
  // A page-local composer entry, never sent as a Cloud session ID.
  id : String
  creation_id : String
  destination : Destination
  worktree : @composer.WorktreeChoice
  availability : @composer.WorktreeAvailability
  request : Int32
  navigation : Int32
  approval : String
  model : @deepseek.DsVariant
  thinking : @protocol.Thinking
}

///|
/// One unsent submission, retained on the conversation until its HTTP handoff.
#derive(Eq)
pub struct PendingCommand {
  request : Int32
  input : CommandInput
}

///|
#derive(Eq)
pub enum CommandInput {
  Native(@wire.Command)
  Terminal(@composer.ShellCommand?)
  Prompt(
    content~ : @wire.Content,
    draft~ : @composer.Draft,
    attachments~ : Array[@protocol.AttachmentSource],
    preserve_draft~ : Bool,
    result_id~ : String?,
  )
}

///|
#derive(Eq)
pub(all) enum SessionEdit {
  Rename(String)
  Archive(Bool)
  SetApproval(String)
  SetModel(@deepseek.DsVariant)
  SetThinking(@protocol.Thinking)
}

///|
impl ToJson for SessionEdit with fn to_json(self) {
  match self {
    Rename(title) => { "title": Json(title) }
    Archive(archived) => { "archived": Json(archived) }
    SetApproval(mode) => { "approval": Json(mode) }
    SetModel(model) => { "model": Json(@deepseek.Deepseek(model).to_string()) }
    SetThinking(thinking) => { "thinking": thinking.to_json() }
  }
}

///|
#derive(Eq)
pub struct MetadataSave {
  request : Int32
  edit : SessionEdit
  navigation : Int32
  // An uncertain write stays fenced until a fresh catalog confirms its value.
  confirming : Bool
}

///|
#derive(Eq)
pub enum SessionListStatus {
  Idle
  Refreshing
  ForegroundRefreshing
  Retrying
  Failed
}

///|
#derive(Eq)
pub(all) struct State {
  history_view : @protocol.CloudHistoryView
  client_tools : Bool
  client_id : String?
  user_id : String?
  epoch : Int32
  needs_sign_in : Bool
  projects : Array[@workspace.Project]
  project_request : Int32?
  sessions : Array[Session]
  unlisted_archives : Set[String]
  cached_sessions : Array[Session]
  cached_catalog_pending : Bool
  conversations : Map[String, Conversation]
  sequence : Int32
  list_request : Int32
  list_etag : String?
  list_listed_at_ms : Double?
  allow_shell : Bool?
  list_status : SessionListStatus
  deletions : Map[String, Int32]
  metadata_saves : Map[String, MetadataSave]
  retired : Array[String]
  creation : Creation?
  notice : Notice?
}

///|
pub fn State::empty() -> State {
  {
    history_view: Minimal,
    client_tools: false,
    client_id: None,
    user_id: None,
    epoch: 0,
    needs_sign_in: false,
    projects: [],
    project_request: None,
    sessions: [],
    unlisted_archives: Set([]),
    cached_sessions: [],
    cached_catalog_pending: false,
    conversations: Map([]),
    sequence: 0,
    list_request: 0,
    list_etag: None,
    list_listed_at_ms: None,
    allow_shell: None,
    list_status: Idle,
    deletions: {},
    metadata_saves: {},
    retired: [],
    creation: None,
    notice: None,
  }
}

///|
pub using @cloud_client {type Failure}

///|
pub(all) enum Msg {
  ClientToolsReady(Int32, String, Bool)
  AccountChanged(String?)
  Refresh
  ForegroundRefresh(now_ms~ : Double)
  Create
  SetDestination(Destination)
  WorktreeAvailability(Int32, Int32, Result[Bool, Failure])
  ChooseWorktree(Bool)
  ChangeProject(String, ProjectChange)
  ProjectReply(Int32, Int32, Result[ProjectOutcome, Failure])
  Open(String)
  Delete(String)
  Deleted(Int32, String, Int32)
  DeletedInAnotherTab(Int32, String)
  DeleteFailed(Int32, String, Int32, Failure)
  Edit(account~ : String, session~ : String, edit~ : SessionEdit)
  Edited(Int32, String, Int32)
  EditFailed(Int32, String, Int32, Failure)
  Submit(@interop.ConversationIdentity, @composer.Draft)
  TerminalRequested(@interop.ConversationIdentity, @composer.ShellCommand?)
  TerminalReady(Int32, String, @composer.ShellCommand?)
  SubmitAttachments(
    @interop.ConversationIdentity,
    @composer.Draft,
    Array[@protocol.AttachmentSource],
  )
  Listed(
    Int32,
    Int32,
    Array[Session],
    projects~ : Array[@workspace.Project],
    allow_shell~ : Bool?,
    etag~ : String?,
    at_ms~ : Double,
  )
  ListUnchanged(
    Int32,
    Int32,
    projects~ : Array[@workspace.Project],
    at_ms~ : Double,
  )
  CachedCatalog(Int32, Array[@protocol.CloudHistoryCacheEntry])
  ListFailed(Int32, Int32, Failure)
  Created(Int32, Int32, String)
  CreateFailed(Int32, Int32, Failure)
  Loaded(Int32, String, Int32, History)
  HistoryCacheSlow(Int32, String, Int32)
  CachedHistoryLoaded(Int32, String, Int32, History?)
  LoadOlder(String)
  OlderLoaded(Int32, String, Int32, History)
  OlderFailed(Int32, String, Int32, Failure)
  TurnLoaded(Int32, String, Int32, History)
  TurnFailed(Int32, String, Int32, Failure)
  HistoryUnchanged(Int32, String, Int32, String)
  LoadFailed(Int32, String, Int32, Failure)
  WatchOpened(Int32, String, StreamLease)
  WatchEvent(Int32, String, StreamLease, ControlStreamEvent)
  WatchEnded(Int32, String, StreamLease, Failure?)
  ControlAction(@interop.ConversationIdentity, @composer.Action)
  CommandFinished(Int32, String, String, @wire.Command, ControlResult)
  CommandFailed(Int32, String, String, @wire.Command, Failure)
  ControlAttachmentStored(
    Int32,
    String,
    String,
    String,
    @protocol.AttachmentSource,
    String,
  )
  ControlPrepared(Int32, String, String, String, @composer.Draft, @wire.Content)
  ControlChecked(Int32, String, String, ControlSnapshot)
  ControlFinished(Int32, String, String, String, ControlResult)
  ControlFailed(Int32, String, String, String, Failure)
  ControlPreparationFailed(Int32, String, String, String, Failure)
  StreamEvent(Int32, String, Int32, Event)
  SendAccepted(Int32, String, Int32)
  SendFailed(Int32, String, Int32, Failure)
  AttachmentStored(Int32, String, Int32, @protocol.AttachmentSource, String)
  MessagePrepared(Int32, String, Int32, @composer.Draft, @wire.Content)
  Poll(Int32, String, Int32)
}

///|
pub using @cloud_client {type RequestError}

///|
fn required_string(json : Json, key : String) -> String raise RequestError {
  guard json is Object(fields) && fields.get(key) is Some(String(value)) else {
    raise @cloud_client.RequestError(Malformed)
  }
  value
}

///|
fn required_number(json : Json, key : String) -> Double raise RequestError {
  guard json is Object(fields) && fields.get(key) is Some(Number(value, ..)) else {
    raise @cloud_client.RequestError(Malformed)
  }
  value
}

///|
fn required_bool(json : Json, key : String) -> Bool raise RequestError {
  match json {
    Object(fields) =>
      match fields.get(key) {
        Some(True) => true
        Some(False) => false
        _ => raise @cloud_client.RequestError(Malformed)
      }
    _ => raise @cloud_client.RequestError(Malformed)
  }
}

///|
fn required_data(json : Json) -> Json raise RequestError {
  guard json is Object(fields) && fields.get("data") is Some(data) else {
    raise @cloud_client.RequestError(Malformed)
  }
  data
}

///|
fn decode_projects(json : Json) -> Array[@workspace.Project] raise RequestError {
  guard json is { "projects": Array(items), .. } else {
    raise @cloud_client.RequestError(Malformed)
  }
  items.map(decode_project)
}

///|
fn decode_project(item : Json) -> @workspace.Project raise RequestError {
  let id = required_string(item, "id")
  guard !id.is_empty() else { raise @cloud_client.RequestError(Malformed) }
  { id: @workspace.ProjectId(id), name: required_string(item, "name"), }
}

///|
fn decode_location(item : Json) -> @workspace.Location raise RequestError {
  guard item is Object(fields) else {
    raise @cloud_client.RequestError(Malformed)
  }
  match (fields.get("project_id"), fields.get("worktree_id")) {
    (None, None) => Standalone
    (Some(String(id)), None) if !id.is_empty() =>
      Project(@workspace.ProjectId(id))
    (Some(String(id)), Some(String(name))) if !id.is_empty() && !name.is_empty() =>
      Worktree(@workspace.ProjectId(id), @workspace.WorktreeId(name))
    _ => raise @cloud_client.RequestError(Malformed)
  }
}

///|
fn decode_sessions(json : Json) -> Array[Session] raise RequestError {
  guard json is { "sessions": Array(items), .. } else {
    raise @cloud_client.RequestError(Malformed)
  }
  items.map(item => {
    location: Known(decode_location(item)),
    github_resource: match item {
      {
        "github_resource": {
          "repo": String(repo),
          "branch": String(branch),
          ..
        },
        ..
      } => Some((repo, branch))
      { "github_resource": Null, .. } => None
      Object(fields) if !fields.contains("github_resource") => None
      _ => raise @cloud_client.RequestError(Malformed)
    },
    pull_requests: match item {
      Object(fields) if !fields.contains("pull_requests") => []
      Object(fields) =>
        @json.from_json(fields["pull_requests"]) catch {
          _ => raise @cloud_client.RequestError(Malformed)
        }
      _ => raise @cloud_client.RequestError(Malformed)
    },
    id: required_string(item, "id"),
    title: match item {
      { "title": String(title), .. } => Some(title)
      { "title": Null, .. } => None
      _ => raise @cloud_client.RequestError(Malformed)
    },
    updated_at: Some(required_number(item, "updated_at")),
    generating: required_bool(item, "generating"),
    scheduled: match item {
      Object(fields) if !fields.contains("scheduled") => false
      _ => required_bool(item, "scheduled")
    },
    archived: match item {
      Object(fields) if !fields.contains("archived") => false
      _ => required_bool(item, "archived")
    },
    // Servers that predate approval modes start every engine asking.
    approval: match item {
      Object(fields) if !fields.contains("approval") => "ask"
      _ => required_string(item, "approval")
    },
    model: match item {
      Object(fields) if !fields.contains("model") => V4Flash
      { "model": "deepseek-flash", .. } => V4Flash
      { "model": "deepseek-v4-pro", .. } => V4Pro
      _ => raise @cloud_client.RequestError(Malformed)
    },
    thinking: match item {
      Object(fields) if !fields.contains("thinking") => ThinkingHigh
      Object(fields) =>
        @json.from_json(fields["thinking"]) catch {
          _ => raise @cloud_client.RequestError(Malformed)
        }
      _ => raise @cloud_client.RequestError(Malformed)
    },
  })
}

///|
fn decode_history(json : Json) -> History raise RequestError {
  guard json is { "messages": Array(items), .. } else {
    raise @cloud_client.RequestError(Malformed)
  }
  let messages = items.map(item => {
    let engine_sequence = match item {
      { "engine_sequence": Null, .. } => None
      { "engine_sequence": Number(sequence, ..), .. } if sequence > 0 &&
        sequence == sequence.to_int().to_double() => Some(sequence.to_int())
      Object(fields) if !fields.contains("engine_sequence") => None
      _ => raise @cloud_client.RequestError(Malformed)
    }
    {
      task_id: required_string(item, "task_id"),
      kind: required_string(item, "kind"),
      data: required_data(item),
      created_at: required_number(item, "created_at"),
      engine_sequence,
    }
  })
  guard json is { "session": document, .. } else {
    raise @cloud_client.RequestError(Malformed)
  }
  let session : @protocol.SessionDocument = @json.from_json(document) catch {
    _ => raise @cloud_client.RequestError(Malformed)
  }
  // Auxiliary prediction metadata must never prevent reading the conversation.
  let prediction : @wire.PredictionRecord? = match json {
    { "prediction": value, .. } =>
      Some(@json.from_json(value)) catch {
        _ => None
      }
    _ => None
  }
  {
    etag: None,
    offset: match json {
      { "page": { "offset": Number(offset, ..), .. }, .. } if offset >= 0 &&
        offset == offset.to_int().to_double() => Some(offset.to_int())
      Object(fields) if !fields.contains("page") => None
      _ => raise @cloud_client.RequestError(Malformed)
    },
    session,
    messages,
    prediction,
    generating: required_bool(json, "generating"),
  }
}

///|
fn decode_event(json : Json) -> Event raise RequestError {
  let seq = required_number(json, "seq")
  guard seq > 0 && seq == seq.to_int().to_double() else {
    raise @cloud_client.RequestError(Malformed)
  }
  {
    session_id: required_string(json, "session_id"),
    task_id: required_string(json, "task_id"),
    seq: seq.to_int(),
    kind: required_string(json, "kind"),
    data: required_data(json),
  }
}

///|
pub fn State::draft_identity(self : State) -> @interop.ConversationIdentity? {
  // A draft can exist before login. Its local owner never enters the
  // account catalog or the history cache.
  self.creation.map(creation => {
    @interop.Cloud(account=self.user_id.unwrap_or(""), session=creation.id)
  })
}

///|
pub fn State::draft_destination(self : State) -> Destination {
  self.creation.map_or(Independent, creation => creation.destination)
}

///|
pub fn State::draft_github_resource(self : State) -> (String, String)? {
  match self.draft_destination() {
    ImportGithub(repo, branch) => Some((repo, branch))
    _ => None
  }
}

///|
pub fn State::project_name(self : State, id : @workspace.ProjectId) -> String? {
  self.projects
  .iter()
  .find_first(project => project.id == id)
  .map(project => project.name)
}

///|
pub fn State::session_github_resource(
  self : State,
  id : String,
) -> (String, String)? {
  for item in self.sidebar_sessions() {
    if item.id == id {
      return item.github_resource
    }
  }
  None
}
