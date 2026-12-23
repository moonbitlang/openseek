///|
fn add_unique_task(tasks : Array[String], id : String) -> Unit {
  if !id.is_empty() && !tasks.contains(id) {
    tasks.push(id)
  }
}

///|
/// Extract only the latest turn's `task_id` (invariant under `OlderLoaded`
/// prepends and multi-page `HistoryWindow` assembly), whether that task has a
/// durable `task_finished` record, and the highest observed event sequence.
fn cloud_latest_turn(conv : @cloud.Conversation) -> (String?, Bool, Int32) {
  let mut last_task : String? = None
  for i = conv.records.length() - 1; i >= 0; i = i - 1 {
    let id = conv.records[i].task_id
    if !id.is_empty() {
      last_task = Some(id)
      break
    }
  }
  if last_task is None {
    last_task = match conv.last_finished_task {
      Some(t) if !t.is_empty() => Some(t)
      _ =>
        match conv.task {
          Some(t) if !t.is_empty() => Some(t)
          _ => None
        }
    }
  }
  let has_task_finished = match last_task {
    Some(id) =>
      conv.records.any(r => r.task_id == id && r.kind == "task_finished")
    None => false
  }
  let mut max_seq = 0
  for event in conv.document.events.unwrap_or([]) {
    if event.sequence > max_seq {
      max_seq = event.sequence
    }
  }
  (last_task, has_task_finished, max_seq)
}

///|
fn cloud_artifacts_event_bumps_excerpt(
  session_id : String,
  before_seq : Int32?,
  after_seq : Int32?,
  artifacts_session : String,
) -> Bool {
  artifacts_session == session_id && before_seq != after_seq
}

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
fn Model::cloud_session(
  self : Model,
  account : String,
  session : String,
) -> @cloud.Session? {
  guard self.cloud.user_id == Some(account) else { return None }
  self.cloud.sidebar_sessions().iter().find_first(item => item.id == session)
}

///|
fn Model::cloud_title(self : Model) -> String {
  if self.cloud_identity() is None && self.cloud_draft_identity() is None {
    return @sidebar_messages.text(self.locale, Chats)
  }
  guard self.cloud_identity() is Some(Cloud(account~, session~)) &&
    self.cloud_session(account, session) is Some(item) else {
    return shell_text(self.locale, NewChatLabel)
  }
  if item.project_id() is Some(id) && self.cloud.project_name(id) is Some(name) {
    return item.title.map_or(name, title => title + " · " + name)
  }
  match item.github_resource {
    Some((repo, branch)) =>
      item.title.map_or(repo, title => title + " · " + repo) + " · " + branch
    None => item.title.unwrap_or(shell_text(self.locale, NewChatLabel))
  }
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
    let valid = epoch == model.cloud.epoch &&
      model.cloud.user_id is Some(account) &&
      model.cloud_account() == Some(account) &&
      model.cloud.conversations.contains(session) &&
      model.cloud.can_compose(session) &&
      !model.cloud.retired.contains(session)
    guard valid && model.cloud.user_id is Some(account) else {
      return match shell {
        Some(shell) =>
          cloud_shell_not_started(dispatch, model, shell.id, ShellUnavailable)
        None => (@cmd.none, model)
      }
    }
    let owner = @interop.Cloud(account~, session~)
    if shell is Some(shell) {
      return run_cloud_shell(dispatch, model, owner, shell)
    }
    // Only open an interactive terminal when this session is still in the
    // foreground; leaving the draft before creation completes allocates no
    // hidden background tab.
    guard model.screen is Chat &&
      model.cloud_identity() == Some(owner) &&
      model.terminal_ctx_for(owner) is Some(ctx) else {
      return (@cmd.none, model)
    }
    let (command, terminal) = model.terminal.open_terminal(ctx)
    return (command, { ..model, terminal, })
  }
  // Reopening an existing draft also uses Create, including during first Send.
  if (
      message is @cloud.Create &&
      model.cloud.creation is None &&
      !model.can_create_cloud_conversation()
    ) ||
    (message is @cloud.SetDestination(_) && model.cloud_account() is None) {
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
    | @cloud.ProjectReply(_, _, Ok(Removed(_, _)))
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
  let removed_selection = match model.selected_conversation {
    Some(CloudSelection(session~, ..) | CloudDraftSelection(id=session, ..)) =>
      removed.contains(session)
    _ => false
  }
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
  let cloud_excerpt_sync = model.cloud_excerpt_sync.copy()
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
    cloud_excerpt_sync.retain((owner, _) => keep(owner))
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
      cloud_excerpt_sync.remove(owner)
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
    cloud_excerpt_sync,
    docks,
    pending_previews,
    file_panel,
    screen: if message is (@cloud.Create | @cloud.SetDestination(_)) {
      Chat
    } else {
      model.screen
    },
    cloud_new_session_pending: if message
      is (@cloud.Create | @cloud.SetDestination(_)) {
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
      Open(CloudProjectDelete(account~, project~)) if cloud.user_id !=
        Some(account) ||
        cloud.project_name(project.id) != Some(project.name) =>
        model.delete_confirm.close()
      Open(CloudDelete(account~, session~, ..)) if cloud.user_id !=
        Some(account) ||
        cloud.retired.contains(session) => model.delete_confirm.close()
      other => other
    },
    api_setup: if message is (@cloud.Create | @cloud.SetDestination(_)) {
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
      is (@cloud.Create | @cloud.SetDestination(_)) &&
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
  let sync_map = next.cloud_excerpt_sync.copy()
  let bumped_excerpts : Map[String, Unit] = Map([])
  if before.user_id == next.cloud.user_id && before.user_id is Some(account) {
    for session, conversation in before.conversations {
      if conversation.generating &&
        next.cloud.conversations.get(session) is Some(after_conv) &&
        !after_conv.generating {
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
        bumped_excerpts[session] = ()
        let (before_last, before_has_finished, before_max_seq) = cloud_latest_turn(
          conversation,
        )
        let (after_last, after_has_finished, after_max_seq) = cloud_latest_turn(
          after_conv,
        )
        let is_loaded_here = match message {
          @cloud.Loaded(epoch, loaded_id, _, _) =>
            epoch == cloud.epoch && loaded_id == session
          _ => false
        }
        let prev_wm = sync_map.get(owner)
        let seen = match prev_wm {
          Some(wm) => wm.seen_tasks.copy()
          None => []
        }
        let prev_finished = match prev_wm {
          Some(wm) => wm.finished_tasks
          None => []
        }
        let finished = prev_finished.copy()
        if before_last is Some(t) {
          add_unique_task(seen, t)
          if before_has_finished {
            add_unique_task(finished, t)
          }
        }
        let mut next_seq = match prev_wm {
          Some(wm) => wm.max_seq
          None => 0
        }
        if before_max_seq > next_seq {
          next_seq = before_max_seq
        }
        if after_max_seq > next_seq {
          next_seq = after_max_seq
        }
        if is_loaded_here {
          if after_last is Some(t) {
            add_unique_task(seen, t)
            if after_has_finished {
              add_unique_task(finished, t)
            }
          }
          if after_conv.task is Some(t) {
            add_unique_task(seen, t)
          }
          if conversation.task is Some(t) {
            add_unique_task(seen, t)
          }
          sync_map[owner] = {
            seen_tasks: seen,
            finished_tasks: finished,
            max_seq: next_seq,
            absorb_request: None,
          }
        } else {
          // An explicit `task_finished` stream event always identifies the
          // settled task directly, even if an earlier HTTP `Loaded` already
          // persisted its `task_finished` record before SSE caught up.
          let explicit_finished_task : String? = match message {
            @cloud.StreamEvent(_, id, _, { kind: "task_finished", task_id, .. })
            | @cloud.WatchEvent(
              _,
              id,
              _,
              EngineEvent({ kind: "task_finished", task_id, .. }),
            ) if id == session && !task_id.is_empty() => Some(task_id)
            _ => None
          }
          // Otherwise guard BOTH `after_conv.task` and `conversation.task`
          // against stale already-finished task IDs (including records moved
          // to `other_history` during a mid-turn view toggle).
          fn is_known_finished(t : String) -> Bool {
            prev_finished.contains(t) ||
            conversation.records.any(r => {
              r.task_id == t && r.kind == "task_finished"
            }) ||
            conversation.other_history.map_or(false, other => {
              other.records.any(r => r.task_id == t && r.kind == "task_finished")
            })
          }
          let mut settled_known = false
          if explicit_finished_task is Some(t) {
            add_unique_task(seen, t)
            add_unique_task(finished, t)
            settled_known = true
          }
          if after_conv.task is Some(t) &&
            !t.is_empty() &&
            !is_known_finished(t) {
            add_unique_task(seen, t)
            add_unique_task(finished, t)
            settled_known = true
          }
          if conversation.task is Some(t) &&
            !t.is_empty() &&
            !is_known_finished(t) {
            add_unique_task(seen, t)
            add_unique_task(finished, t)
            settled_known = true
          }
          let absorb_request = if !settled_known && after_conv.history_reading {
            Some(after_conv.request)
          } else {
            None
          }
          sync_map[owner] = {
            seen_tasks: seen,
            finished_tasks: finished,
            max_seq: next_seq,
            absorb_request,
          }
        }
      }
    }
  }
  if cloud.user_id is Some(account) &&
    message
    is @cloud.WatchEvent(epoch, id, stream, ArtifactsChanged(session~, ..)) &&
    !bumped_excerpts.contains(id) &&
    epoch == cloud.epoch &&
    stream.active &&
    cloud.conversations.get(id) is Some(conversation) &&
    conversation.stream is Some(current_stream) &&
    physical_equal(current_stream, stream) &&
    cloud_artifacts_event_bumps_excerpt(
      id,
      before.conversations.get(id).bind(c => c.last_seq),
      conversation.last_seq,
      session,
    ) {
    next = next.bump_excerpt_revision(@interop.Cloud(account~, session=id))
    bumped_excerpts[id] = ()
  }
  if cloud.user_id is Some(account) &&
    message is @cloud.CachedHistoryLoaded(epoch, id, request, Some(_)) &&
    epoch == cloud.epoch &&
    before.conversations.get(id).bind(c => c.history_cache_request) ==
    Some(request) &&
    cloud.conversations.get(id) is Some(after) {
    let owner = @interop.Cloud(account~, session=id)
    if !sync_map.contains(owner) {
      let (last_task, has_finished, max_seq) = cloud_latest_turn(after)
      let seen : Array[String] = []
      let finished : Array[String] = []
      if last_task is Some(t) {
        seen.push(t)
        if has_finished {
          finished.push(t)
        }
      }
      sync_map[owner] = {
        seen_tasks: seen,
        finished_tasks: finished,
        max_seq,
        absorb_request: None,
      }
    }
  }
  let settled_history_reply : (Int32, String, Int32)? = match message {
    @cloud.Loaded(epoch, id, request, _)
    | @cloud.HistoryUnchanged(epoch, id, request, _) =>
      Some((epoch, id, request))
    _ => None
  }
  if cloud.user_id is Some(account) &&
    settled_history_reply is Some((epoch, id, request)) &&
    !bumped_excerpts.contains(id) &&
    epoch == cloud.epoch &&
    before.conversations.get(id).map(c => c.request) == Some(request) &&
    cloud.conversations.get(id) is Some(after) &&
    !after.generating {
    let owner = @interop.Cloud(account~, session=id)
    let (after_last, after_has_finished, after_max_seq) = cloud_latest_turn(
      after,
    )
    match sync_map.get(owner) {
      None => {
        let seen : Array[String] = []
        let finished : Array[String] = []
        if after_last is Some(t) {
          seen.push(t)
          if after_has_finished {
            finished.push(t)
          }
        }
        sync_map[owner] = {
          seen_tasks: seen,
          finished_tasks: finished,
          max_seq: after_max_seq,
          absorb_request: None,
        }
      }
      Some(prev) => {
        let has_new_task = match after_last {
          Some(t) => !prev.seen_tasks.contains(t)
          None => false
        }
        let became_finished = match after_last {
          Some(t) => after_has_finished && !prev.finished_tasks.contains(t)
          None => false
        }
        let seq_advanced_without_tasks = after_last is None &&
          prev.seen_tasks.is_empty() &&
          after_max_seq > prev.max_seq
        let has_newer_content = has_new_task ||
          became_finished ||
          seq_advanced_without_tasks
        let absorbing_this_request = prev.absorb_request == Some(request)
        let next_absorb = if absorbing_this_request &&
          !has_newer_content &&
          after.request > request &&
          after.history_reading {
          Some(after.request)
        } else {
          None
        }
        let seen = prev.seen_tasks.copy()
        let finished = prev.finished_tasks.copy()
        if after_last is Some(t) {
          add_unique_task(seen, t)
          if after_has_finished {
            add_unique_task(finished, t)
          }
        }
        let next_seq = if after_max_seq > prev.max_seq {
          after_max_seq
        } else {
          prev.max_seq
        }
        if has_newer_content && !absorbing_this_request {
          next = next.bump_excerpt_revision(owner)
        }
        sync_map[owner] = {
          seen_tasks: seen,
          finished_tasks: finished,
          max_seq: next_seq,
          absorb_request: next_absorb,
        }
      }
    }
  }
  if cloud.user_id is Some(account) &&
    message is @cloud.LoadFailed(epoch, id, request, _) &&
    epoch == cloud.epoch {
    let owner = @interop.Cloud(account~, session=id)
    if sync_map.get(owner) is Some(prev) && prev.absorb_request == Some(request) {
      sync_map[owner] = { ..prev, absorb_request: None, }
    }
  }
  let next = { ..next, file_panel, cloud_excerpt_sync: sync_map, }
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
  if message is @cloud.ProjectReply(epoch, request, result) &&
    before.epoch == epoch &&
    before.project_request == Some(request) &&
    !cloud.needs_sign_in {
    match (model.cloud_project_editor, result) {
      (Some(editor), Ok(Saved(project))) => {
        let closed = { ..next, cloud_project_editor: None, }
        if editor.project is None {
          let (open, draft) = switch_draft_to_cloud(
            dispatch,
            closed,
            destination=ExistingProject(project.id),
          )
          return (@cmd.batch([command, open]), draft)
        }
        return (command, closed)
      }
      (Some(editor), Err(error)) =>
        return (
          command,
          {
            ..next,
            cloud_project_editor: Some({ ..editor, error: Some(error), }),
          },
        )
      (None, Err(error)) => {
        let (notice, notified) = next.notify_cloud_error(dispatch, error)
        return (@cmd.batch([command, notice]), notified)
      }
      _ => ()
    }
  }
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
    let next = if !next.native_sidebar && created == Some(session) {
      let id = @conversation.Id(
        source=@conversation.CloudLive,
        channel=account,
        conversation=session,
      )
      next.with_sidebar_reveal(Some(id))
    } else {
      next
    }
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
  owner.bind(owner => self.cloud_composer_input_for(owner))
}

///|
/// Project one explicit Cloud conversation owner into `@composer.Input`
/// without mutating selection state. Keeps the owner's real Cloud root when
/// projected in the background so staged attachments are never discarded, and
/// permits local domestic guest drafts before credentials arrive.
fn Model::cloud_composer_input_for(
  self : Model,
  owner : @interop.ConversationIdentity,
) -> @composer.Input? {
  guard owner is @interop.Cloud(account~, session~) &&
    self.cloud.can_compose(session) &&
    self.cloud.conversations.get(session) is Some(conversation) else {
    return None
  }
  let is_draft = self.cloud.draft_identity() == Some(owner)
  let owner_allowed = if is_draft {
    self.cloud.user_id == Some(account) ||
    (self.cloud.user_id is None && account.is_empty())
  } else {
    self.cloud.user_id == Some(account) &&
    self.cloud_account() == Some(account) &&
    !self.cloud.retired.contains(session)
  }
  guard owner_allowed else { return None }
  let root = if is_draft {
    None
  } else if self.account is Some(_) {
    @resource.cloud_root(@cloud.cloud_origin, account, session)
  } else {
    None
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
    shell: self.composer_shell_availability(
      self.account is Some(_) && conversation.queue_edit is None,
    ),
    prediction: if conversation.shell_commands.is_empty() {
      conversation.prediction
    } else {
      None
    },
    prediction_source: conversation.prediction_source(
      ready=self.cloud.can_send(session) && root is Some(_),
    ),
    turn_id: conversation.task,
    goal: conversation.controls.input(),
    slash_commands: self.openseek_commands(
      editing_queue=conversation.queue_edit is Some(_),
    ),
    history,
    root,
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
              commands=conversation.shell_commands,
              show_terminal=self.supports_terminal(),
            ),
          )
        }
        if self.cloud_identity() == Some(owner) &&
          self.cloud_display_status() is Some(Finished(ContextYield)) &&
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
      } else if !is_draft &&
        conversation.records.is_empty() &&
        self.conversation_location(owner) is Some(Worktree(_, id)) {
        [
          @composer.WorktreeStatus({
            choice: BoundWorktree(id.0),
            enabled: false,
          }),
        ]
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
  let can_start = self.can_create_cloud_conversation() &&
    self.cloud.project_request is None
  let project_rows : Map[
    @workspace_types.ProjectId,
    Array[(RowStamp, @conversation.Input)],
  ] = Map([])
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
    let in_project = item.project_id() is Some(_)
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
      grouped=in_project,
      nested=in_project,
      pull_request=pull_request_badge(
        self.changes,
        self.locale,
        item.pull_requests,
        owner=@interop.Cloud(account~, session=item.id),
      ),
    )
    match item.project_id() {
      Some(id) =>
        match project_rows.get(id) {
          Some(existing) => existing.push(stamped)
          None => project_rows[id] = [stamped]
        }
      None => loose_rows.push(stamped)
    }
  }
  let projects : Array[(RowStamp, @project.Input)] = []
  for project in self.cloud.projects {
    let stamped = project_rows.get(project.id).unwrap_or([])
    let newest = ordered_by_recency(stamped.map(pair => (pair.0, pair.0)))
      .get(0)
      .unwrap_or(Unstamped)
    let conversations = ordered_conversations(stamped)
    let id = @project.Id(
      source="cloud.projects",
      channel=account,
      root=project.id.0,
    )
    let activation = if conversations.any(c => c.active) {
      active_session
    } else {
      None
    }
    projects.push(
      (
        newest,
        {
          id,
          kind: @project.CloudProject,
          title: project.name,
          label: project.name,
          host: None,
          activation,
          can_start,
          managed: self.cloud.project_request is None,
          reorderable: false,
          initial_folded: self.folded_projects.contains(id.key()),
          conversations,
        },
      ),
    )
  }
  (ordered_by_recency(projects), loose_rows)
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
      title: with_worktree_name(
        item.title.unwrap_or(
          if grouped {
            shell_text(locale, NewChatLabel)
          } else {
            item.github_resource.map_or(shell_text(locale, NewChatLabel), r => {
              r.0
            })
          },
        ),
        item.known_location(),
      ),
      label: with_worktree_name(
        cloud_chat_title(item, locale, grouped~),
        item.known_location(),
      ),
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
      origin: if !archived && item.project_id() is None {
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
