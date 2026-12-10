///|
priv struct PendingCloudPrompt {
  request : Int32
  row : @transcript_component.VisibleRow
  previous_user : CloudUserAnchor
  sequence : Int32
}

///|
#derive(Eq)
priv struct CloudUserAnchor {
  task : String?
  sequence : Int32?
}

///|
fn CloudUserAnchor::same_turn(
  self : CloudUserAnchor,
  other : CloudUserAnchor,
) -> Bool {
  self == other ||
  (self.task is Some(_) && self.task == other.task) ||
  (self.sequence is Some(_) && self.sequence == other.sequence)
}

///|
/// Prepending older turns can move a service-only row to another array
/// position. History can later link its Cloud task to an engine sequence.
fn latest_cloud_user(
  rows : Array[@transcript_component.VisibleRow],
  conversation : @cloud.Conversation,
) -> CloudUserAnchor {
  for row in rows.rev_iter() {
    if row.item.kind is User(..) {
      let sequence = row.item.sequence
      let task = conversation.records
        .rev_iter()
        .find_first(record => {
          guard record.kind == "user" else { return false }
          match sequence {
            Some(_) => record.engine_sequence == sequence
            None => Some(record.created_at) == row.item.ts
          }
        })
        .map(record => record.task_id)
      return { task, sequence, }
    }
  }
  { task: None, sequence: None, }
}

///|
/// Keep the submitted bubble across the gap between admission and history.
/// Its lifetime is the mounted conversation, including a fresh mount when a
/// local draft is promoted to a real session.
fn cloud_transcript_rows(
  conversation : @cloud.Conversation?,
  items : Array[@transcript.TranscriptItem],
  pending_preview : Ref[PendingCloudPrompt?]?,
) -> Array[@transcript_component.VisibleRow] {
  let rows = @transcript_component.VisibleRow::history(items)
  guard pending_preview is Some(preview) else { return rows }
  guard conversation is Some(conversation) && conversation.notice is None else {
    preview.val = None
    return rows
  }
  let prompt = conversation.pending_prompt()
  guard prompt is Some(_) || preview.val is Some(_) else { return rows }
  let previous_user = latest_cloud_user(rows, conversation)
  if prompt is Some((request, draft)) &&
    preview.val.map_or(true, held => held.request != request) {
    preview.val = Some({
      request,
      previous_user,
      sequence: conversation.submission_sequence,
      row: {
        identity: "pending-cloud-\{request}",
        item: { kind: draft.user_item(), ts: None, sequence: None, },
        turn: None,
        streaming: false,
      },
    })
  }
  guard preview.val is Some(held) else { return rows }
  if !previous_user.same_turn(held.previous_user) ||
    (prompt is None && conversation.submission_sequence <= held.sequence) {
    if prompt is None {
      preview.val = None
    }
    return rows
  }
  [..rows, held.row]
}

///|
/// The conversation whose transcript the root view places on screen. It keys
/// the transcript component's lifetime (`Val::switch_by` in `boot`): a new
/// slot builds a fresh component whose `init` places the scroller and clears
/// overview state, and `None` disposes the current one. It derives from the
/// same `console_gate` and `chat_column` the view places the column from, so
/// the component exists exactly while its DOM does.
#derive(Eq)
priv enum TranscriptSlot {
  HostTranscript(
    source~ : @transcript_component.Source,
    channel~ : @interop.ChannelId,
    session~ : String?,
  )
  CloudTranscriptSlot(@interop.ConversationIdentity)
}

///|
fn TranscriptSlot::key(self : TranscriptSlot) -> String {
  match self {
    CloudTranscriptSlot(identity) => "openseek\u{0}" + identity.key()
    HostTranscript(source~, channel~, session~) => {
      let key = source.wire() + "\u{0}" + channel.uri_authority()
      match session {
        Some(session) => key + "\u{0}" + session
        None => key
      }
    }
  }
}

///|
/// A page is gated on both its account session and its page device. Until
/// both exist the view shows the gate instead of the console frame, so no
/// transcript is on screen either. A host built for another protocol
/// revision gates every page the same way. The desktop window has both from
/// the first render and is never gated.
fn Model::is_console_gated(self : Model) -> Bool {
  self.console.page_device is None ||
  !(self.console.auth is AuthSignedIn(..)) ||
  self.focused_device() is None ||
  self.host_incompatible()
}

///|
fn Model::host_incompatible(self : Model) -> Bool {
  self.focused_device() is Some(dev) && dev.bridge is HostIncompatible
}

///|
/// What the Chat screen's conversation column shows. A chat needs a
/// conversation, and a conversation needs a project to work in, so with none
/// on screen — the registry has not arrived, or no project is attached — the
/// column is onboarding instead. The view places the column from this value
/// and the transcript component's lifetime follows it, so the fork is decided
/// once.
priv enum ChatColumn {
  LoadFailed(message~ : String, retry~ : Bool)
  Loading
  Onboarding
  CloudHome
  Transcript(slot~ : TranscriptSlot, conversation~ : Conversation)
  CloudTranscript(slot~ : TranscriptSlot)
}

///|
fn Model::chat_column(self : Model) -> ChatColumn {
  if self.cloud_draft_identity() is Some(owner) {
    return CloudTranscript(slot=CloudTranscriptSlot(owner))
  }
  if self.cloud_identity() is Some(owner) {
    guard self.cloud_conversation() is Some(conversation) else {
      return if self.cloud.notice is Some(message) {
        LoadFailed(message=message.text(self.locale), retry=true)
      } else {
        Loading
      }
    }
    if conversation.loading &&
      conversation.document.events.map_or(true, events => events.is_empty()) {
      return Loading
    }
    if !conversation.history_cached &&
      conversation.history_required &&
      conversation.notice is Some(message) {
      return LoadFailed(message=message.text(self.locale), retry=true)
    }
    return CloudTranscript(slot=CloudTranscriptSlot(owner))
  }
  if self.cloud_selected() {
    return CloudHome
  }
  if self.conversation_load_failure is Some(failure) &&
    self.host_selection() is Some(selected) &&
    selected == failure.target {
    return LoadFailed(message=failure.message, retry=true)
  }
  if !self.selected_conversation_loaded() {
    return Loading
  }
  match self.active_conversation() {
    None => Onboarding
    Some(conversation) =>
      Transcript(
        slot=HostTranscript(
          source=OpenSeek,
          channel=self.focused,
          session=Some(self.active_session),
        ),
        conversation~,
      )
  }
}

///|
fn Model::transcript_slot(self : Model) -> TranscriptSlot? {
  guard self.cloud_selected() || !self.is_console_gated() else { return None }
  match self.chat_column() {
    Transcript(slot~, ..) | CloudTranscript(slot~) => Some(slot)
    LoadFailed(..) | Loading | Onboarding | CloudHome => None
  }
}

///|
/// Where the reader left the conversation on screen, if it has been on screen
/// before. A conversation never visited, or one that was pinned when left,
/// opens at its tail.
fn Model::remembered_scroll(
  self : Model,
) -> @transcript_component.ScrollPosition {
  guard self.transcript_slot() is Some(slot) else { return Pinned }
  self.transcript_scroll.get(slot.key()).unwrap_or(Pinned)
}

///|
/// Project the application data that the transcript package renders. The
/// component owns scroll position; the root owns durable conversation data.
///
/// The input is read only while a slot is on screen, but the switch may
/// recompute it while disposing a branch, so a model with no conversation
/// projects an empty transcript rather than inventing one to read.
fn Model::transcript_projects(
  self : Model,
) -> Array[@transcript_component.ProjectChoice] {
  guard self.focused_device() is Some(dev) else { return [] }
  [
    for ws in dev.workspaces if !dev.is_chat_workspace(ws.uri) => {
      { root: ws.uri, label: @resource.label(ws.uri), }
    }
  ]
}

///|
/// Engine-owned content normalized before the shared transcript presentation.
priv struct TranscriptContent {
  source : @transcript_component.Source
  session : String
  project : @common.Uri?
  root : @common.Uri?
  items : Array[@transcript_component.VisibleRow]
  streaming_response : String?
  streaming_reasoning : String?
  reasoning_complete : Bool
  streaming_identity : String
}

///|
fn Model::transcript_content(self : Model) -> TranscriptContent {
  if self.active_conversation() is Some(conversation) {
    let (streaming_reasoning, reasoning_complete) = conversation.reasoning_for_render()
    {
      source: OpenSeek,
      session: self.active_session,
      project: Some(conversation.project()),
      root: self
      .conversation_placement(conversation)
      .bind(value => value.checkout_root()),
      items: conversation.visible_transcript_rows(),
      streaming_response: conversation.turn.live.response,
      streaming_reasoning,
      reasoning_complete,
      streaming_identity: conversation.streaming_render_identity(),
    }
  } else {
    {
      source: OpenSeek,
      session: self.active_session,
      project: None,
      root: None,
      items: [],
      streaming_response: None,
      streaming_reasoning: None,
      reasoning_complete: false,
      streaming_identity: "",
    }
  }
}

///|
fn Model::transcript_input(
  self : Model,
  preview? : Ref[PendingCloudPrompt?],
) -> @transcript_component.Input {
  let font_size = self.display.app_font_size
    .map(size => size.base_pixels())
    .unwrap_or(AppFontSizeDefaultPixels)
  if self.cloud_draft_identity() is Some(owner) {
    let conversation = self.cloud.conversations.get(owner.session())
    let items = conversation.map_or([], conversation => {
      conversation.items(self.locale)
    })
    return @transcript_component.Input(
      locale=self.locale,
      dark_mode=self.display.theme.is_dark(self.system_dark),
      font_size~,
      minimal=self.minimal_transcript_effective(),
      source=OpenSeek,
      identity=owner.key(),
      active_session=owner.session(),
      scroll=self.remembered_scroll(),
      current_project=None,
      projects=[],
      can_choose_project=false,
      project_menu_open=false,
      project_query="",
      root=None,
      items=cloud_transcript_rows(conversation, items, preview),
      run?=conversation.bind(conversation => cloud_transcript_run(conversation)),
      streaming_response=None,
      streaming_identity="idle",
    )
  }
  if self.screen is Chat &&
    self.cloud_identity() is Some(owner) &&
    self.cloud_conversation() is Some(conversation) {
    let items = conversation.items(self.locale)
    let (streaming_reasoning, reasoning_complete) = conversation.visible_reasoning(
      items,
    )
    return @transcript_component.Input(
      locale=self.locale,
      dark_mode=self.display.theme.is_dark(self.system_dark),
      font_size~,
      minimal=self.minimal_transcript_effective(),
      source=OpenSeek,
      identity=owner.key(),
      active_session=owner.session(),
      scroll=self.remembered_scroll(),
      current_project=None,
      projects=[],
      can_choose_project=false,
      project_menu_open=false,
      project_query="",
      root=None,
      items=cloud_transcript_rows(Some(conversation), items, preview),
      older_history=conversation.can_load_older_history(),
      loading_older_history=conversation.history_older_request is Some(_),
      run?=if self.cloud_archived() {
        None
      } else {
        cloud_transcript_run(
          conversation,
          awaiting_answer=conversation.questions.awaits_answer(owner.session()),
        )
      },
      streaming_response=conversation.live.response,
      streaming_reasoning?,
      reasoning_complete~,
      // Deltas do not change the committed-event count, so the live bubble
      // keeps one identity until a semantic response/step boundary.
      streaming_identity="\{conversation.task.unwrap_or("idle")}:\{conversation.document.events.unwrap_or([]).last().map_or(0, event => event.sequence)}",
    )
  }
  let content = self.transcript_content()
  let can_choose_project = self.can_choose_new_chat_project()
  let conversation = self.active_conversation()
  @transcript_component.Input(
    locale=self.locale,
    dark_mode=self.display.theme.is_dark(self.system_dark),
    font_size~,
    minimal=self.minimal_transcript_effective(),
    source=content.source,
    focused=self.focused,
    active_session=content.session,
    archived=conversation
      .map(conv => conv.is_archived_read_only())
      .unwrap_or(false),
    scroll=self.remembered_scroll(),
    project_label?=content.project.bind(project => {
      self.project_display_label(project)
    }),
    current_project=content.project,
    projects=self.transcript_projects(),
    can_choose_project~,
    project_menu_open=can_choose_project &&
      self.select_menu is Some(ProjectMenu(..)),
    project_query=self.project_menu_query(),
    root=content.root,
    items=content.items,
    can_fork=conversation
      .map(conversation => conversation.can_fork())
      .unwrap_or(false),
    editable_users=conversation
      .map(conv => conv.editable_messages().map(edit => edit.sequence))
      .unwrap_or([]),
    fork_busy=self.conversation_fork is Some(_),
    edit_busy=conversation
      .map(conv => self.message_edit_busy(conv))
      .unwrap_or(false),
    forking?=conversation.bind(conversation => {
      self.conversation_fork.bind(pending => {
        if pending.source.matches_record(
            conversation.device,
            conversation.session_id,
            conversation.project(),
            conversation.record,
          ) {
          if pending.kind is AfterAnswer(through~) {
            Some(through)
          } else {
            None
          }
        } else {
          None
        }
      })
    }),
    run?=conversation.bind(conv => {
      if conv.is_archived_read_only() || self.scheduled_session_read_only(conv) {
        None
      } else {
        self.local_transcript_run(conv)
      }
    }),
    streaming_response=content.streaming_response,
    streaming_reasoning?=content.streaming_reasoning,
    reasoning_complete=content.reasoning_complete,
    streaming_identity=content.streaming_identity,
  )
}

///|
fn Model::local_transcript_run(
  self : Model,
  conversation : Conversation,
) -> @transcript.RunHeartbeat? {
  @transcript.live_run_status(
    conversation.run_heartbeat(),
    reasoning=conversation.turn.live.reasoning is Some({ complete: false, .. }),
    compacting=conversation.controls.is_compacting(),
    awaiting_approval=conversation.pending_approval
      is Some({ answered: false, .. }),
    awaiting_answer=self
      .device_state(conversation.device)
      .map_or(false, device => {
        device.questions.awaits_answer(conversation.session_id)
      }),
  )
}

///|
fn cloud_transcript_run(
  conversation : @cloud.Conversation,
  awaiting_answer~ : Bool = false,
) -> @transcript.RunHeartbeat? {
  let run = if conversation.sending || conversation.generating {
    Some(
      conversation
      .run_heartbeat()
      .unwrap_or({ stage: Working, step: None, started_ms: None, tokens: 0, }),
    )
  } else {
    None
  }
  @transcript.live_run_status(
    run,
    reasoning=conversation.live.reasoning is Some({ complete: false, .. }),
    compacting=conversation.controls.is_compacting(),
    awaiting_approval=conversation.awaits_approval(),
    awaiting_answer~,
  )
}

///|
fn Model::project_display_label(self : Model, project : @common.Uri) -> String? {
  if self.focused_device() is Some(dev) && dev.is_chat_workspace(project) {
    None
  } else {
    Some(@resource.label(project))
  }
}
