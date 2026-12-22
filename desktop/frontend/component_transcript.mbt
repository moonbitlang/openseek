///|
fn submitted_row(
  identity : String,
  draft : @composer.Draft,
) -> @transcript_component.VisibleRow {
  {
    identity,
    item: { kind: draft.user_item(), ts: None, sequence: None, },
    turn: None,
    streaming: false,
  }
}

///|
fn cloud_transcript_rows(
  conversation : @cloud.Conversation?,
  locale : @i18n.Locale,
) -> Array[@transcript_component.VisibleRow] {
  guard conversation is Some(conversation) else { return [] }
  let projected = conversation.visible_items(locale)
  let durable : Array[@transcript.TranscriptItem] = []
  for entry in projected {
    if entry is @cloud.Durable(item) {
      durable.push(item)
    }
  }
  let history = @transcript_component.VisibleRow::history(durable)
  let mut history_index = 0
  projected.map(entry => {
    match entry {
      @cloud.Provisional(id~, item) =>
        { identity: id, item, turn: None, streaming: false, }
      @cloud.Durable(_) => {
        let row = history[history_index]
        history_index += 1
        row
      }
    }
  })
}

///|
fn host_transcript_rows(
  content : TranscriptContent,
  conversation : Conversation?,
) -> Array[@transcript_component.VisibleRow] {
  match conversation {
    Some({ prompt_previews, .. }) if !prompt_previews.is_empty() =>
      [
        ..content.items,
        ..prompt_previews.map(prompt => {
          submitted_row(prompt.submission_id, prompt.composer_draft())
        }),
      ]
    _ => content.items
  }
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
  Access(AccessGate)
  Transcript(slot~ : TranscriptSlot, conversation~ : Conversation)
  CloudTranscript(slot~ : TranscriptSlot)
}

///|
fn Model::chat_column(self : Model) -> ChatColumn {
  if !self.cloud_selected() && self.is_console_gated() {
    return Access(
      Device(
        self.console.device_access_gate(
          self.account_controls.error,
          selected_device?=self.console.page_device.bind(id => {
            self.device_by_id(id)
          }),
          host_incompatible=self.host_incompatible(),
        ),
      ),
    )
  }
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
      !conversation.is_sending_prompt() &&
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
    return Access(Cloud(self.cloud_account_gate()))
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
  match self.chat_column() {
    Transcript(slot~, ..) | CloudTranscript(slot~) => Some(slot)
    LoadFailed(..) | Loading | Onboarding | Access(_) => None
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
      project: conversation.project(),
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
fn Model::transcript_input(self : Model) -> @transcript_component.Input {
  let font_size = self.display.app_font_size
    .map(size => size.base_pixels())
    .unwrap_or(AppFontSizeDefaultPixels)
  if self.cloud_draft_identity() is Some(owner) {
    let conversation = self.cloud.conversations.get(owner.session())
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
      items=cloud_transcript_rows(conversation, self.locale),
      run?=conversation.bind(conversation => cloud_transcript_run(conversation)),
      streaming_response=None,
      streaming_identity="idle",
    )
  }
  if self.screen is Chat &&
    self.cloud_identity() is Some(@interop.Cloud(account~, session~) as owner) &&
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
      cloud_account=account,
      cloud_access?=self.account
        .filter(auth => auth.user.user_id == account)
        .map(auth => { token: auth.token, epoch: self.cloud.epoch, }),
      identity=owner.key(),
      active_session=session,
      archived=self.cloud_archived(),
      scroll=self.remembered_scroll(),
      current_project=None,
      projects=[],
      can_choose_project=false,
      project_menu_open=false,
      project_query="",
      root=None,
      items=cloud_transcript_rows(Some(conversation), self.locale),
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
      excerpt_revision=self.excerpt_revision(owner),
    )
  }
  let content = self.transcript_content()
  let tray_editable = self.session_tray_editable()
  let can_choose_project = !tray_editable && self.can_choose_new_chat_project()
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
    project_label?=if tray_editable {
      None
    } else {
      content.project.bind(project => self.project_display_label(project))
    },
    current_project=content.project,
    projects=self.transcript_projects(),
    can_choose_project~,
    project_menu_open=can_choose_project &&
      self.select_menu is Some(ProjectMenu(..)),
    project_query=self.project_menu_query(),
    root=content.root,
    items=host_transcript_rows(content, conversation),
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
            conversation.store(),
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
    excerpt_revision=self.excerpt_revision(
      @interop.ConversationIdentity::Host({
        channel: self.focused,
        session: content.session,
      }),
    ),
  )
}

///|
fn Model::excerpt_revision(
  self : Model,
  owner : @interop.ConversationIdentity,
) -> Int32 {
  self.excerpt_revisions.get(owner).unwrap_or(0)
}

///|
fn Model::bump_excerpt_revision(
  self : Model,
  owner : @interop.ConversationIdentity,
) -> Model {
  let excerpt_revisions = self.excerpt_revisions.copy()
  excerpt_revisions[owner] = excerpt_revisions.get(owner).unwrap_or(0) + 1
  { ..self, excerpt_revisions, }
}

///|
fn Model::bump_host_run_excerpt(
  self : Model,
  channel : @interop.ChannelId,
  session : String,
  run_id : String,
) -> Model {
  guard self.find_conversation(channel, session) is Some(conv) else {
    return self
  }
  if conv.excerpt_bumped_run == Some(run_id) {
    return self
  }
  self
  .replace_conversation({ ..conv, excerpt_bumped_run: Some(run_id), })
  .bump_excerpt_revision(@interop.Host({ channel, session, }))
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
  let run = if conversation.is_sending_prompt() || conversation.generating {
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
