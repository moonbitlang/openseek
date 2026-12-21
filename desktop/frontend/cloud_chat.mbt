///|
fn Model::host_selection(self : Model) -> ConversationSelection? {
  match self.selected_conversation {
    Some(HostSelection(selection)) => Some(selection)
    _ => None
  }
}

///|
fn Model::cloud_selected(self : Model) -> Bool {
  self.screen is Chat &&
  (
    self.cloud_identity() is Some(_) ||
    self.cloud_draft_identity() is Some(_) ||
    self.cloud_new_session_pending ||
    (
      self.selected_conversation is None &&
      self.navigation.location.map_or(false, location => {
        location.target.is_cloud()
      })
    )
  )
}

///|
fn Model::cloud_identity(self : Model) -> @interop.ConversationIdentity? {
  match self.selected_conversation {
    Some(CloudSelection(account~, session~)) =>
      Some(@interop.Cloud(account~, session~))
    _ => None
  }
}

///|
fn Model::cloud_draft_identity(self : Model) -> @interop.ConversationIdentity? {
  match self.selected_conversation {
    Some(CloudDraftSelection(account~, id~)) => {
      let owner = @interop.Cloud(account~, session=id)
      self.cloud.draft_identity().filter(current => current == owner)
    }
    _ => None
  }
}

///|
fn Model::cloud_conversation(self : Model) -> @cloud.Conversation? {
  guard self.cloud_draft_identity() is None else { return None }
  match self.selected_conversation {
    Some(CloudSelection(account~, session~)) if self.cloud.user_id ==
      Some(account) => self.cloud.conversations.get(session)
    _ => None
  }
}

///|
fn Model::cloud_archived(self : Model) -> Bool {
  self.cloud_draft_identity() is None &&
  self
  .cloud_identity()
  .map_or(false, owner => self.cloud.is_archived(owner.session()))
}

///|
fn Model::cloud_title(self : Model) -> String {
  if self.cloud_identity() is None && self.cloud_draft_identity() is None {
    return @sidebar_messages.text(self.locale, Chats)
  }
  if self.selected_conversation is Some(CloudSelection(account~, session~)) &&
    self.cloud.user_id == Some(account) {
    for item in self.cloud.sidebar_sessions() {
      if item.id == session {
        return match item.github_resource {
          Some((repo, branch)) =>
            item.title.map_or(repo, title => title + " · " + repo) +
            " · " +
            branch
          None => item.title.unwrap_or(shell_text(self.locale, NewChatLabel))
        }
      }
    }
  }
  shell_text(self.locale, NewChatLabel)
}

///|
fn Model::accepts_composer_action(
  self : Model,
  identity : @composer.Identity,
) -> Bool {
  guard identity.archive_generation <= self.composer_entry_changes.length() else {
    return false
  }
  for
    index in identity.archive_generation..<self.composer_entry_changes.length() {
    if self.composer_entry_changes[index].retires(identity.owner) {
      return false
    }
  }
  true
}

///|
fn cloud_listed_pr_urls(
  previous : @cloud.Session?,
  session : @cloud.Session,
  foreground~ : Bool,
) -> Array[String] {
  guard !session.archived && !session.pull_requests.is_empty() else {
    return []
  }
  if !foreground {
    return session.pull_requests
  }
  match previous {
    Some(prev) if !prev.archived =>
      session.pull_requests.filter(url => !prev.pull_requests.contains(url))
    _ => session.pull_requests
  }
}

///|
fn update_cloud(
  dispatch : @cmd.Emit[Msg],
  message : @cloud.Msg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  if message is @cloud.TerminalReady(epoch, session, shell) {
    guard epoch == model.cloud.epoch &&
      model.cloud.user_id is Some(account) &&
      model.account.map(credentials => credentials.user.user_id) ==
      Some(account) &&
      !model.cloud.is_archived(session) else {
      return (@cmd.none, model)
    }
    let owner = @interop.Cloud(account~, session~)
    let target = {
      ..model,
      screen: Chat,
      selected_conversation: Some(CloudSelection(account~, session~)),
    }
    if shell is Some(shell) {
      return run_cloud_shell(dispatch, model, owner, shell)
    }
    let (command, terminal) = model.terminal.open_terminal(
      dispatch.map(msg => Terminal(msg)),
      target.terminal_input(),
      on_screen=model.screen is Chat && model.cloud_identity() == Some(owner),
    )
    return (command, { ..model, terminal, })
  }
  // Reopening an existing draft also uses Create, including during first Send.
  if (
      message is @cloud.Create &&
      model.cloud.creation is None &&
      !model.can_create_cloud_conversation()
    ) ||
    (
      message is @cloud.SetDraftGithubResource(_) &&
      model.cloud_account() is None
    ) {
    return (@cmd.none, model)
  }
  let before = model.cloud
  let (cloud, command, selected) = @cloud.update(
    before,
    message,
    dispatch.map(message => CloudAction(message)),
    token?=model.account.map(account => account.token),
    navigation=model.chat_navigation_generation,
    client_tools=model.has_cloud_client_tools(),
    client_id=model.cloud_client_id,
  )
  let completion = if model.account.map(account => account.user.user_id) ==
    before.user_id {
    cloud_finished_notification(before, cloud, message)
  } else {
    None
  }
  let approval_notifications = if model.account.map(account => {
      account.user.user_id
    }) ==
    before.user_id {
    cloud_approval_notifications(before, cloud)
  } else {
    []
  }
  let cloud = if completion is Some((id, _)) {
    let conv = cloud.conversations[id]
    cloud.replace(id, {
      ..conv,
      unseen_finish: true,
      last_finished_task: conv.task,
    })
  } else {
    cloud
  }
  let switched = before.user_id is Some(_) && before.user_id != cloud.user_id
  let retirements = model.composer_entry_changes.copy()
  let created = match message {
    @cloud.Created(epoch, request, session) if epoch == before.epoch &&
      before.creation is Some(creation) &&
      creation.request == request &&
      cloud.creation is None => Some(session)
    _ => None
  }
  if created is Some(session) &&
    before.draft_identity() is Some(owner) &&
    cloud.user_id is Some(account) {
    retirements.push(
      @composer.Move(from=owner, to=@interop.Cloud(account~, session~)),
    )
  }
  if switched && before.user_id is Some(account) {
    let sessions = before.sessions.map(item => item.id)
    for session in before.conversations.keys() {
      if !sessions.contains(session) {
        sessions.push(session)
      }
    }
    for session in sessions {
      retirements.push(@composer.Retire(@interop.Cloud(account~, session~)))
    }
  }
  let removed = if before.user_id == cloud.user_id {
    cloud.retired.filter(id => !before.retired.contains(id))
  } else {
    []
  }
  let deleted = message
    is (@cloud.Deleted(_, _, _)
    | @cloud.DeletedInAnotherTab(_, _)
    | @cloud.DeleteFailed(_, _, _, @cloud.Failure::Http(404)))
  let mut navigation = model.navigation
  if before.user_id is Some(account) {
    for session in removed {
      retirements.push(@composer.Retire(@interop.Cloud(account~, session~)))
      let location : @routes.Location = {
        device: None,
        target: CloudSession(account=Some(account), session~),
      }
      navigation = {
        ..navigation,
        location: if deleted {
          navigation.location.filter(current => current != location)
        } else {
          navigation.location
        },
        phase: if !deleted && navigation.location == Some(location) {
          Missing
        } else {
          navigation.phase
        },
      }
    }
  }
  let removed_selection = model.cloud_identity()
    is Some(@interop.Cloud(session~, ..)) &&
    removed.contains(session)
  let archived_selection = match message {
    @cloud.Edited(epoch, id, request) =>
      model.screen is Chat &&
      model.cloud_draft_identity() is None &&
      epoch == before.epoch &&
      before.metadata_saves.get(id)
      is Some(
        {
          request: pending,
          edit: @cloud.Archive(true),
          navigation: generation,
          ..
        },
      ) &&
      pending == request &&
      generation == model.chat_navigation_generation &&
      !cloud.metadata_saves.contains(id) &&
      cloud.is_archived(id) &&
      model.cloud_identity() is Some(@interop.Cloud(account~, session~)) &&
      cloud.user_id == Some(account) &&
      session == id
    _ => false
  }
  let mut file_panel = model.file_panel
  let docks = model.docks.copy()
  let pending_previews = model.pending_previews.copy()
  let excerpt_revisions = model.excerpt_revisions.copy()
  let file_commands : Array[@cmd.Cmd] = []
  let mut changes = model.changes
  if model.overview_conversation() is Some(Cloud(account~, session~) as owner) &&
    cloud.user_id == Some(account) &&
    message is @cloud.WatchEvent(epoch, id, stream, incoming) &&
    epoch == cloud.epoch &&
    id == session &&
    stream.active &&
    cloud.conversations.get(id) is Some(conversation) &&
    conversation.stream is Some(current_stream) &&
    physical_equal(current_stream, stream) &&
    (
      incoming is ArtifactsChanged(..) ||
      (
        incoming is Snapshot(_) &&
        before.conversations.get(id) is Some({ last_seq: None, .. })
      )
    ) {
    let (cmd, refreshed) = @session_changes.update(
      dispatch.map(msg => Changes(msg)),
      Changed(owner),
      changes,
      account?=model.account,
    )
    changes = refreshed
    file_commands.push(cmd)
  }
  // A list ETag covers PR URLs, not their GitHub status. Mandatory reads
  // still refresh badges on 304. Foreground reads only check new URLs.
  let foreground = before.list_status is @cloud.ForegroundRefreshing
  if message
    is (@cloud.Listed(epoch, request, _, ..)
    | @cloud.ListUnchanged(epoch, request, ..)) &&
    !(foreground && message is @cloud.ListUnchanged(_, _, ..)) &&
    epoch == cloud.epoch &&
    request == before.list_request &&
    model.account is Some(auth) &&
    cloud.user_id == Some(auth.user.user_id) {
    let previous_sessions : Map[String, @cloud.Session] = if foreground {
      let map : Map[String, @cloud.Session] = Map(
        [],
        capacity=before.sessions.length(),
      )
      for item in before.sessions {
        map[item.id] = item
      }
      map
    } else {
      {}
    }
    for session in cloud.sessions {
      let urls = cloud_listed_pr_urls(
        previous_sessions.get(session.id),
        session,
        foreground~,
      )
      guard !urls.is_empty() else { continue }
      let host = @github.Cloud(
        account=auth.user.user_id,
        session=session.id,
        token=auth.token,
      )
      let (cmd, next_changes) = @session_changes.update(
        dispatch.map(msg => Changes(msg)),
        BatchLookup(host~, urls~, force=false),
        changes,
      )
      file_commands.push(cmd)
      changes = next_changes
    }
  }
  if before.epoch != cloud.epoch && before.user_id is Some(account) {
    let (panel, clear) = @fileeditor.forget_cloud_files(file_panel, account)
    file_panel = panel
    file_commands.push(clear)
    fn keep(owner : @interop.ConversationIdentity) -> Bool {
      !(owner is @interop.Cloud(account=current, ..) && current == account)
    }
    pending_previews.retain((owner, _) => keep(owner))
    docks.retain((owner, _) => keep(owner))
    excerpt_revisions.retain((owner, _) => keep(owner))
  }
  if before.user_id is Some(account) {
    for session in removed {
      let (panel, clear) = @fileeditor.forget_cloud_files(
        file_panel,
        account,
        session~,
      )
      file_panel = panel
      file_commands.push(clear)
      let owner = @interop.Cloud(account~, session~)
      docks.remove(owner)
      pending_previews.remove(owner)
      excerpt_revisions.remove(owner)
    }
  }
  let approval_owner = match model.cloud_draft_identity() {
    Some(owner) => Some(owner)
    None => model.cloud_identity()
  }
  let next = {
    ..model,
    changes,
    excerpt_revisions,
    docks,
    pending_previews,
    file_panel,
    screen: if message is (@cloud.Create | @cloud.SetDraftGithubResource(_)) {
      Chat
    } else {
      model.screen
    },
    cloud_new_session_pending: if message
      is (@cloud.Create | @cloud.SetDraftGithubResource(_)) {
      false
    } else {
      model.cloud_new_session_pending
    },
    cloud,
    navigation,
    // Creation, saving or a turn starting locks all session options.
    select_menu: if model.select_menu
      is Some(OpenSeekApprovalMenu | OpenSeekModelMenu | OpenSeekReasoningMenu) &&
      approval_owner is Some(owner) &&
      !cloud.can_choose_settings(owner.session()) {
      None
    } else {
      model.select_menu
    },
    delete_confirm: match model.delete_confirm {
      Open(CloudDelete(account~, session~, ..)) if cloud.user_id !=
        Some(account) ||
        cloud.retired.contains(session) => model.delete_confirm.close()
      other => other
    },
    api_setup: if message is (@cloud.Create | @cloud.SetDraftGithubResource(_)) {
      model.api_setup.close()
    } else {
      model.api_setup
    },
    conversation_rename: match model.conversation_rename {
      Some(rename) if rename.id.source() is @conversation.CloudLive &&
        (
          cloud.user_id != Some(rename.id.channel()) ||
          cloud.retired.contains(rename.id.conversation())
        ) => None
      other => other
    },
    composer_entry_changes: retirements,
    selected_conversation: if message
      is (@cloud.Create | @cloud.SetDraftGithubResource(_)) &&
      cloud.draft_identity() is Some(@interop.Cloud(account~, session=id)) {
      Some(CloudDraftSelection(account~, id~))
    } else if removed_selection ||
      archived_selection ||
      (
        switched &&
        (
          model.cloud_identity() is Some(_) ||
          model.cloud_draft_identity() is Some(_)
        )
      ) ||
      (before.epoch != cloud.epoch && model.cloud_draft_identity() is Some(_)) {
      None
    } else if created is Some(session) &&
      model.cloud_draft_identity() is Some(@interop.Cloud(account~, ..)) {
      Some(CloudSelection(account~, session~))
    } else {
      model.selected_conversation
    },
  }
  // Streams may finish while another conversation is on screen. Retire that
  // session's file cache at the same transition as a foreground completion.
  let mut file_panel = next.file_panel
  let mut next = next
  if before.user_id == next.cloud.user_id && before.user_id is Some(account) {
    for session, conversation in before.conversations {
      if conversation.generating &&
        next.cloud.conversations
        .get(session)
        .map_or(false, conversation => !conversation.generating) {
        let owner = @interop.Cloud(account~, session~)
        let (refresh, panel) = @fileeditor.update(
          dispatch.map(msg => FileEditor(msg)),
          @fileeditor.RunSettled(owner~),
          file_panel,
          file_ctx(next),
        )
        file_commands.push(refresh)
        file_panel = panel
        next = next.bump_excerpt_revision(owner)
      }
    }
  }
  if cloud.user_id is Some(account) &&
    message
    is @cloud.WatchEvent(epoch, id, stream, ArtifactsChanged(session~, ..)) &&
    session == id &&
    epoch == cloud.epoch &&
    stream.active &&
    cloud.conversations.get(id) is Some(conversation) &&
    conversation.stream is Some(current_stream) &&
    physical_equal(current_stream, stream) &&
    before.conversations.get(id).bind(c => c.last_seq) != conversation.last_seq {
    next = next.bump_excerpt_revision(@interop.Cloud(account~, session=id))
  }
  let next = { ..next, file_panel, }
  // Mobile command completion acknowledges dispatch, not the subsequent PATCH or DELETE.
  let next = if @mobile_shell.owns(CloudHistory) &&
    @mobile_shell.owns(Notifications) &&
    cloud.notice is Some(notice) &&
    !cloud.needs_sign_in &&
    (match message {
      @cloud.EditFailed(epoch, id, request, _) =>
        epoch == before.epoch &&
        before.metadata_saves.get(id)
        is Some({ request: pending, edit: Rename(_) | Archive(_), .. }) &&
        pending == request &&
        !cloud.retired.contains(id)
      @cloud.DeleteFailed(epoch, id, request, _) =>
        epoch == before.epoch &&
        before.deletions.get(id) == Some(request) &&
        !cloud.retired.contains(id)
      _ => false
    }) {
    let (report, notified) = next.notify(
      dispatch,
      Raw(notice.text(next.locale)),
    )
    file_commands.push(report)
    notified
  } else {
    next
  }
  if message is @cloud.CreateFailed(epoch, request, failure) &&
    epoch == before.epoch &&
    before.creation is Some(creation) &&
    creation.request == request &&
    before.conversations.get(creation.id)
    is Some({ outgoing: Some({ input: @cloud.Terminal(shell), .. }), .. }) {
    if shell is Some(shell) {
      return cloud_shell_not_started(
        dispatch,
        next,
        shell.id,
        CloudFailure(failure),
      )
    }
    let (report, next) = next.notify_cloud_error(dispatch, failure)
    return (@cmd.batch([command, ..file_commands, report]), next)
  }
  // Earlier turns arrive from the network or from cached pages rejoining the
  // window; either way the visible turn must stay in place.
  let preserve_scroll = if model.transcript_slot()
    is Some(CloudTranscriptSlot(owner)) &&
    before.conversations.get(owner.session()) is Some(previous) &&
    next.cloud.conversations.get(owner.session()) is Some(current) &&
    current.extends_history_backward(previous) {
    @transcript_component.preserve_prepend_scroll()
  } else {
    @cmd.none
  }
  let command = @cmd.batch(
    [
      command,
      preserve_scroll,
      ..file_commands,
      cloud_command_results(dispatch, before, next.cloud, message),
      completion.map_or(@cmd.none, value => value.1.command(locale=next.locale)),
      ..approval_notifications.map(notification => {
        notification.command(locale=next.locale)
      }),
    ],
  )
  if ((deleted && removed_selection) || archived_selection) &&
    model.screen is Chat {
    let next = {
      ..next,
      chat_navigation_generation: next.chat_navigation_generation + 1,
    }
    let (open, next) = update_cloud(dispatch, @cloud.Create, next)
    return (@cmd.batch([command, open]), next)
  }
  if selected is Some(session) && next.cloud.user_id is Some(account) {
    let (open, next) = update_msg(
      dispatch,
      OpenCloudConversation(account~, session~),
      next,
    )
    return (@cmd.batch([command, open]), next)
  }
  if cloud.needs_sign_in {
    let (expired, next) = expire_account(dispatch, next)
    return (@cmd.batch([command, expired]), next)
  }
  if next.conversation_rename is Some(rename) &&
    rename.id.source() is @conversation.CloudLive &&
    before.metadata_saves.get(rename.id.conversation())
    is Some({ edit: @cloud.Rename(_), .. }) &&
    !cloud.metadata_saves.contains(rename.id.conversation()) {
    let (finish, next) = match message {
      @cloud.EditFailed(_, _, _, error) =>
        update_msg(
          dispatch,
          ConversationRenameFailed(id=rename.id, message=Cloud(error)),
          { ..next, cloud: { ..next.cloud, notice: None, }, },
        )
      _ => next.finish_conversation_rename(rename)
    }
    return (@cmd.batch([command, finish]), next)
  }
  if message is @cloud.WatchEvent(epoch, session, _, @cloud.NativeEvent(frame)) &&
    epoch == before.epoch &&
    before.conversations.get(session) is Some(previous) &&
    previous.last_seq.map_or(false, seq => frame.seq > seq) &&
    next.cloud.conversations.get(session) is Some(current) &&
    current.last_seq == Some(frame.seq) &&
    (frame.task_id is None || frame.task_id == previous.task) {
    let error = match @wire.parse(frame.data) {
      Some(
        @wire.CommandError(error~)
        | @wire.SessionError(error~)
        | @wire.CompactionFailed(error~)
        | @wire.AutoCompactionFailed(error~),
      ) => Some(error)
      _ => None
    }
    if error is Some(error) {
      // A command diagnostic is not a chatting task failure. Use the same
      // transient error reporting as Local instead of changing run status.
      let (report, next) = next.notify_error(dispatch, error)
      return (@cmd.batch([command, report]), next)
    }
  }
  (command, next)
}

///|
fn Model::cloud_composer_starting(
  self : Model,
  owner : @interop.ConversationIdentity,
  conversation : @cloud.Conversation,
) -> Bool {
  (self.cloud.draft_identity() == Some(owner) && self.cloud.creating_session()) ||
  (
    conversation.watch_status != Disconnected &&
    (
      conversation.outgoing is Some(_) ||
      (conversation.sending && conversation.pending is Some(_))
    )
  )
}

///|
fn refresh_on_foreground(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  now_ms~ : Double,
) -> (@cmd.Cmd, Model) {
  let reload = if model.github_import is Some({ busy: None, .. }) {
    dispatch(GithubImport(Refresh))
  } else {
    @cmd.none
  }
  guard model.cloud_account() is Some(_) else { return (reload, model) }
  let (refresh, model) = update_cloud(
    dispatch,
    @cloud.ForegroundRefresh(now_ms~),
    model,
  )
  (@cmd.batch([reload, refresh]), model)
}

///|
fn Model::cloud_composer_input(self : Model) -> @composer.Input? {
  let owner = match self.cloud_draft_identity() {
    Some(owner) => Some(owner)
    None => self.cloud_identity()
  }
  guard owner is Some(owner) && !self.cloud.is_archived(owner.session()) else {
    return None
  }
  guard self.cloud.conversations.get(owner.session()) is Some(conversation) else {
    return None
  }
  let native_users = Map([])
  for event in conversation.document.events.unwrap_or([]) {
    if event.item is @protocol.User(user) {
      native_users[event.sequence] = user.content
    }
  }
  let history : Array[String] = []
  for record in conversation.records {
    if record.kind == "user" {
      let native = record.engine_sequence.bind(sequence => {
        native_users.get(sequence)
      })
      let text = match (native, record.data) {
        (Some(content), _) => content.text()
        (_, { "content": String(text), .. }) => text
        (_, { "content": Array(parts), .. }) =>
          parts
          .iter()
          .filter_map(part => {
            match part {
              { "type": "text", "text": String(text), .. } => Some(text)
              _ => None
            }
          })
          .join("")
        _ => continue
      }
      // Recall only the text without decoding the immutable image payloads.
      // Keep mention envelopes so the composer can restore their chips.
      if !text.is_blank() {
        history.push(text)
      }
    }
  }
  let input = self.dormant_composer_input()
  Some({
    ..input,
    identity: { ..input.identity, owner, },
    draft: conversation.initial_submission
    .unwrap_or(input.draft)
    .with_semantic_selection(
      if self.file_panel.owner == Some(owner) {
        // Model references are workspace-relative; the panel's slash root is
        // only a virtual URI path, never a machine filesystem root.
        self.file_panel.search.selected_semantic_reference(".")
      } else {
        None
      },
    ),
    shell_available: self.account is Some(_) && conversation.queue_edit is None,
    prediction: if conversation.shell_commands.is_empty() {
      conversation.prediction
    } else {
      None
    },
    prediction_source: conversation.prediction_source(
      ready=self.cloud.can_send(owner.session()) &&
        file_ctx(self).root() is Some(_),
    ),
    turn_id: conversation.task,
    goal: conversation.controls.input(),
    slash_commands: self.openseek_commands(
      editing_queue=conversation.queue_edit is Some(_),
    ),
    history,
    root: file_ctx(self).root(),
    cloud_access: self.account.map(account => {
      token: account.token,
      epoch: self.cloud.epoch,
    }),
    staged_attachments: conversation.initial_attachments,
    file_candidates: self.file_search().candidates,
    open_files: self.live_editor_files(),
    active_file: self.active_workspace_file(),
    installed_skills: self.cloud_skills,
    submission_sequence: conversation.submission_sequence,
    detach_pending_submission: conversation.should_detach_pending_submission(),
    file_index: if self.file_panel.owner == Some(owner) {
      self.composer_file_index()
    } else {
      @composer.FileIndexEmpty(epoch=self.file_panel.request_epoch)
    },
    presentation: {
      images_enabled: true,
      context: {
        let context = conversation.control_context()
        if !conversation.shell_commands.is_empty() {
          context.push(
            @composer.ShellCommandsRunning(
              commands=conversation.shell_commands.map(p => p.command),
              show_terminal=self.supports_terminal(),
            ),
          )
        }
        if self.cloud_display_status() is Some(Finished(ContextYield)) &&
          !conversation.controls.is_compacting() &&
          !conversation.controls.is_compact_queued() {
          context.push(
            @composer.ContextYieldNotice(
              continue_available=self.cloud.can_send(owner.session()) &&
                conversation.queue_edit is None,
            ),
          )
        }
        if conversation.watch_status == Reconnecting {
          context.push(@composer.ConnectionBanner(device_name=Some("Cloud")))
        }
        if conversation.controls.is_compacting() ||
          conversation.controls.is_compact_queued() {
          context.push(
            @composer.CompactionNotice(
              queued=!conversation.controls.is_compacting(),
            ),
          )
        }
        context
      },
      status: if self.cloud_draft_identity() == Some(owner) &&
        self.session_tray_editable() {
        self.cloud_draft_default_status()
      } else {
        []
      },
      placeholder: shell_text(self.locale, AskPlaceholder),
      starting: self.account is None && self.account_controls.connecting,
      disabled: self.account is None && self.account_controls.connecting,
      primary_action: if conversation.generating ||
        conversation.sending ||
        conversation.queue_edit is Some(_) {
        conversation.control_primary_action(
          if self.followup_behavior() is FollowupQueue {
            @composer.Queue
          } else {
            @composer.Steer
          },
        )
      } else {
        @composer.Send(available=self.cloud.can_send(owner.session()))
      },
    },
  })
}

///|
fn Model::latest_cloud_repo_branch(self : Model, repo : String) -> String {
  for item in self.cloud.sidebar_sessions() {
    if !item.archived &&
      item.github_resource is Some((item_repo, branch)) &&
      item_repo == repo &&
      !branch.is_empty() {
      return branch
    }
  }
  "main"
}

///|
fn Model::cloud_chat_rows(
  self : Model,
  archived~ : Bool = false,
  grouped~ : Bool = false,
  nested~ : Bool = false,
) -> Array[(RowStamp, @conversation.Input)] {
  guard self.cloud.user_id is Some(account) else { return [] }
  let pinned_keys = Set::from_array(self.pinned_conversations)
  self.cloud
  .sidebar_sessions()
  .filter(item => item.archived == archived)
  .map(item => {
    let row_id = @conversation.Id(
      source=@conversation.CloudLive,
      channel=account,
      conversation=item.id,
    )
    cloud_chat_row(
      item,
      account,
      self.locale,
      !self.cloud.sessions.is_empty(),
      self.screen is Chat &&
      self.cloud_identity() == Some(@interop.Cloud(account~, session=item.id)),
      self.cloud.conversations.get(item.id),
      self.cloud.deletions.contains(item.id) ||
      self.cloud.metadata_saves.contains(item.id),
      self.conversation_rename,
      pinned=pinned_keys.contains(row_id.key()),
      grouped~,
      nested~,
      pull_request=pull_request_badge(
        self.changes,
        self.locale,
        item.pull_requests,
        owner=@interop.Cloud(account~, session=item.id),
      ),
    )
  })
}

///|
fn Model::cloud_sidebar_groups(
  self : Model,
) -> (Array[@project.Input], Array[(RowStamp, @conversation.Input)]) {
  guard self.cloud.user_id is Some(account) else { return ([], []) }
  let pinned_keys = Set::from_array(self.pinned_conversations)
  let active_session = match (self.screen, self.cloud_identity()) {
    (Chat, Some(@interop.Cloud(account=owner, session~))) if owner == account =>
      Some(session)
    _ => None
  }
  let can_start = self.can_create_cloud_conversation()
  let repo_order : Array[String] = []
  let repo_rows : Map[String, Array[(RowStamp, @conversation.Input)]] = Map([])
  let loose_rows : Array[(RowStamp, @conversation.Input)] = []
  for item in self.cloud.sidebar_sessions() {
    if item.archived {
      continue
    }
    let row_id = @conversation.Id(
      source=@conversation.CloudLive,
      channel=account,
      conversation=item.id,
    )
    let is_repo = item.github_resource is Some(_)
    let stamped = cloud_chat_row(
      item,
      account,
      self.locale,
      !self.cloud.sessions.is_empty(),
      active_session == Some(item.id),
      self.cloud.conversations.get(item.id),
      self.cloud.deletions.contains(item.id) ||
      self.cloud.metadata_saves.contains(item.id),
      self.conversation_rename,
      pinned=pinned_keys.contains(row_id.key()),
      grouped=is_repo,
      nested=is_repo,
      pull_request=pull_request_badge(
        self.changes,
        self.locale,
        item.pull_requests,
        owner=@interop.Cloud(account~, session=item.id),
      ),
    )
    match item.github_resource {
      Some((repo, _)) =>
        match repo_rows.get(repo) {
          Some(existing) => existing.push(stamped)
          None => {
            repo_order.push(repo)
            repo_rows[repo] = [stamped]
          }
        }
      None => loose_rows.push(stamped)
    }
  }
  let stamped_repos : Array[(RowStamp, @project.Input)] = []
  for repo in repo_order {
    guard repo_rows.get(repo) is Some(stamped) && !stamped.is_empty() else {
      continue
    }
    let newest = ordered_by_recency(stamped.map(pair => (pair.0, pair.0)))[0]
    let conversations = ordered_conversations(stamped)
    let id = @project.Id(source="cloud.github", channel=account, root=repo)
    let activation = if conversations.any(c => c.active) {
      active_session
    } else {
      None
    }
    stamped_repos.push(
      (
        newest,
        {
          id,
          kind: @project.CloudGithub,
          title: repo,
          label: repo,
          host: None,
          activation,
          can_start,
          managed: false,
          reorderable: false,
          initial_folded: self.folded_projects.contains(id.key()),
          conversations,
        },
      ),
    )
  }
  (ordered_by_recency(stamped_repos), loose_rows)
}

///|
fn cloud_chat_stamp(item : @cloud.Session) -> RowStamp {
  item.updated_at.map_or(ComposingNow, ms => ActiveAt(ms))
}

///|
fn cloud_chat_title(
  item : @cloud.Session,
  locale : @i18n.Locale,
  grouped~ : Bool = false,
) -> String {
  if grouped {
    return item.title.unwrap_or(shell_text(locale, NewChatLabel))
  }
  match (item.title, item.github_resource) {
    (Some(title), Some((repo, _))) =>
      title + " · " + repo.split("/").last().unwrap().to_owned()
    (None, Some((repo, _))) => repo
    (title, None) => title.unwrap_or(shell_text(locale, NewChatLabel))
  }
}

///|
fn cloud_chat_row(
  item : @cloud.Session,
  account : String,
  locale : @i18n.Locale,
  confirmed : Bool,
  active : Bool,
  conversation : @cloud.Conversation?,
  pending : Bool,
  rename : ConversationRename?,
  pinned~ : Bool = false,
  grouped~ : Bool = false,
  nested~ : Bool = false,
  pull_request~ : @conversation.PullRequestBadge? = None,
) -> (RowStamp, @conversation.Input) {
  let archived = item.archived
  let id = @conversation.Id(
    source=if archived {
      @conversation.CloudArchived
    } else {
      @conversation.CloudLive
    },
    channel=account,
    conversation=item.id,
  )
  (
    cloud_chat_stamp(item),
    {
      id,
      title: item.title.unwrap_or(
        if grouped {
          shell_text(locale, NewChatLabel)
        } else {
          item.github_resource.map_or(shell_text(locale, NewChatLabel), r => r.0)
        },
      ),
      label: cloud_chat_title(item, locale, grouped~),
      nested,
      active,
      pinned: !archived && pinned,
      loading: active && conversation is Some({ loading: true, .. }),
      load_failed: conversation.map_or(false, conversation => {
        conversation.history_required && conversation.notice is Some(_)
      }),
      running: conversation.map_or(item.generating, conversation => {
        conversation.sending || conversation.generating
      }) ||
      item.generating ||
      pending,
      openable: true,
      rename: if confirmed {
        rename.bind(r => r.row_input(id))
      } else {
        None
      },
      trailing: if confirmed {
        [
          if archived {
            @conversation.Restore(title=shell_text(locale, RestoreHint))
          } else {
            @conversation.Archive(title=shell_text(locale, ArchiveHint))
          },
          @conversation.Delete(title=shell_text(locale, DeletePermanently)),
        ]
      } else {
        []
      },
      pull_request,
      origin: if !archived && item.github_resource is None {
        Some(Cloud)
      } else {
        None
      },
      run_mark: @conversation.RunMark::for_task(
        running=item.generating ||
          conversation.map_or(false, conversation => {
            conversation.sending || conversation.generating
          }),
        needs_input=!archived &&
          conversation.map_or(false, conversation => {
            conversation.awaits_approval()
          }),
        unseen_outcome=if !archived &&
          conversation is Some({ unseen_finish: true, .. } as conversation) {
          Some(
            match cloud_recorded_status(conversation) {
              Finished(Completed) => @conversation.Completed
              Failed | Errored => @conversation.Failed
              Finished(Aborted) => @conversation.Stopped
              _ => @conversation.Ended
            },
          )
        } else {
          None
        },
      ),
    },
  )
}
