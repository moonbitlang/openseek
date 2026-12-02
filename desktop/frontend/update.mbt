///|
const TranscriptReloadMaxAttempts : Int32 = 3

///|
/// Write a large selection through the Host only after the user submits it.
/// This still sends every match and its source in one request. Proton 0.2.11
/// rejects serialized payloads above 1 MiB before the Host can write the file;
/// the Host's artifact-size limit does not make those requests transferable.
/// The callback identifies this submission without carrying its draft again.
fn PendingSemanticSubmission::materialize(
  self : PendingSemanticSubmission,
  dispatch : @cmd.Emit[Msg],
  owner : @interop.ConversationKey,
) -> @cmd.Cmd {
  let reference = self.reference
  let submission_id = self.submission_id
  let pattern_count = reference.patterns.length()
  let payload = reference.materialize_payload(root=reference.root)
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply : @protocol.MaterializeSemanticSelectionReply = @interop.bridge_request(
        owner.channel,
        @commands.fs_materialize_semantic_selection,
        payload,
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              SemanticSelectionMaterializationFailed(
                owner~,
                submission_id~,
                message=@interop.bridge_error_text(error),
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        dispatch(
          SemanticSelectionMaterialized(owner~, submission_id~, artifact={
            path: reply.path,
            pattern_count,
            match_count: reply.match_count,
          }),
        ),
      )
    })
    |> ignore
  })
}

///|
/// Show the Search explorer filtered to the selection a semantic composer chip
/// stands for. The chip is the live selection itself, so nothing is restored.
fn open_semantic_selection(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  let (open_cmd, opened) = open_explorer(
    dispatch,
    model,
    @fileeditor.ExplorerSearch,
  )
  let (filter_cmd, filtered) = update_msg(
    dispatch,
    FileEditor(
      @fileeditor.Search(
        @grep_search.SetSemanticResultFilter(
          @grep_search.SelectedSemanticResults,
        ),
      ),
    ),
    opened,
  )
  (@cmd.batch([open_cmd, filter_cmd]), filtered)
}

///|
/// Build the request for one transcript generation. Foreground loads may
/// activate a selected stored session; background refreshes only reconcile
/// the conversation already in the model.
fn session_snapshot_command(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  model : Model,
  session : String,
  generation : Int32,
  activate_on_success : Bool,
) -> @cmd.Cmd {
  let (workspace, archived) = match model.find_conversation(channel, session) {
    Some(conv) => (Some(conv.project()), conv.is_archived_read_only())
    None => (model.session_project(channel, session), false)
  }
  if activate_on_success {
    open_session(dispatch, channel, session, workspace~, generation~, archived~)
  } else {
    refresh_session(
      dispatch,
      channel,
      session,
      workspace~,
      generation~,
      archived~,
    )
  }
}

///|
/// Move the UI's focus to `channel`: refetch the focused-scoped mirrors
/// that BridgeReady only loads for the then-focused device (installed
/// skills), re-read the newly focused host's settings so its reply settles
/// the setup modal for that host, and reset the focused form state, so
/// nothing of the previous device's host bleeds through. The active
/// conversation is the caller's to place afterwards (an activation or a
/// rotation); until it does, nothing is selected. A no-op when focus is
/// already there — or when the page does not hold the channel. A browser
/// console may select its inert `Local` default while its required remote
/// device is unavailable; that transition only clears device-scoped state.
fn focus_channel(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  channel : @interop.ChannelId,
) -> (@cmd.Cmd, Model) {
  guard channel != model.focused else { return (@cmd.none, model) }
  let focus_cmd = if channel is Remote(id) &&
    model.ssh_ui.hosts.any(host => host.id == id) &&
    !model.ssh_online(id) {
    @cmd.none
  } else if model.device_state(channel) is Some(dev) {
    @cmd.batch([
      fetch_host_settings(dispatch, channel, dev.connection_generation),
      fetch_installed_skills(dispatch, channel),
      // Let update advance the catalog generations after focus moves. Calling
      // the request method against the old state would reuse an old token.
      dispatch(Codex(channel~, @codex.Msg::refresh())),
    ])
  } else if channel == @interop.ChannelId::Local {
    // Inert Local: a browser console whose required device is unavailable
    // (the desktop window always holds its Local channel, so it never gets
    // here). Focus returns to the default with nothing to fetch.
    @cmd.none
  } else {
    return (@cmd.none, model)
  }
  let (file_panel, unwatch_cmd) = model.file_panel.retire_watcher(
    dispatch.map(msg => FileEditor(msg)),
    file_ctx(model),
  )
  // A browser page works on the device it focuses: its next host route
  // names that device, and the caller places the conversation, which
  // completes the console's deferred boot. Route activation reads the
  // focused device's catalogs, so the previous device's readiness is
  // cleared and a connected device's lists are requested again; a device
  // still connecting clears and fetches them when its bridge comes up. The
  // desktop window's page device is its own host.
  let entered = !model.is_desktop && model.device_state(channel) is Some(_)
  let (console, navigation) = if entered {
    (
      { ..model.console, page_device: Some(channel.device_id()), booted: true, },
      { ..model.navigation, sessions: None, archived: None, },
    )
  } else {
    (model.console, model.navigation)
  }
  let (catalogs_cmd, model) = if entered &&
    model.device_state(channel) is Some({ bridge: Connected, .. }) {
    let (sessions_cmd, model) = request_sessions_refresh(
      dispatch, channel, model,
    )
    let (archived_cmd, model) = request_archived_refresh(
      dispatch, channel, model,
    )
    (@cmd.batch([sessions_cmd, archived_cmd]), model)
  } else {
    (@cmd.none, model)
  }
  let next = {
    ..model.reset_api_setup(),
    console,
    navigation,
    focused: channel,
    active_session: "",
    selected_conversation: None,
    conversation_load_failure: None,
    loading_conversation: None,
    installed_skills: [],
    // Codex is host-owned just like the other focused mirrors. Clear the
    // previous device's account and conversation list before its replies
    // can be mistaken for this device's sidebar section.
    codex: model.codex.reset_for_channel(),
    // The old HostConnection is already parked. Preserve the remaining
    // owner/root state until the post-dispatch sync retires its file-index
    // cache and re-roots against the newly focused host.
    file_panel,
  }
  // A cached snapshot makes the new host ready at once, so its provider must
  // own the default model before the caller places a fresh chat; the
  // refetch reply arrives too late for a chat that was already sent. Its
  // committed prompt default refills the Settings editor the same way.
  let focused = next
    .receive_default_prompt()
    .align_new_chats_with_provider(channel)
  let (balance_cmd, focused) = focused.refresh_api_balance(
    dispatch,
    force=false,
  )
  (
    @cmd.batch([
      @dialog.close("api-setup-dialog"),
      @dialog.close("codex-permission-dialog"),
      @dialog.close("worktree-archive-dialog"),
      focus_cmd,
      unwatch_cmd,
      catalogs_cmd,
      balance_cmd,
    ]),
    focused,
  )
}

///|
/// The OpenSession body against an explicit channel — the caller has
/// already moved focus there, so `channel == model.focused` throughout.
fn open_session_on(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  model : Model,
  session_id : String,
) -> (@cmd.Cmd, Model) {
  let owner : @interop.ConversationKey = { channel, session: session_id, }
  if session_id == model.active_session {
    let base = { ..model, screen: Chat, }.mark_visible_conversation_read()
    // Re-selecting is an explicit catch-up point for writes made by an
    // idle CLI or another client. It also restarts an exhausted retry
    // round; an existing request stays single-flight. A fresh chat has no
    // durable record to read, including when returning here from Skills.
    match model.find_conversation(channel, session_id) {
      Some(conv) if !(conv.sync is Reloading(..)) &&
        model.can_reload_transcript(conv) => {
        let (next, generation) = base.begin_transcript_reload(conv)
        let next = { ..next, loading_conversation: Some(owner), }
        if generation is Some(generation) {
          (
            session_snapshot_command(
              dispatch, channel, next, session_id, generation, true,
            ),
            next,
          )
        } else {
          (@cmd.none, next)
        }
      }
      _ =>
        (
          @cmd.none,
          {
            ..base,
            loading_conversation: if base.loading_conversation
              is Some(loading_owner) &&
              loading_owner == owner {
              Some(owner)
            } else {
              None
            },
          },
        )
    }
  } else if model.find_conversation(channel, session_id) is Some(conv) {
    // Switching focus; the transcript re-pins at the tail. The store is
    // also re-read behind the switch — the local copy may date from
    // before a reconnect, or another client may be driving this
    // conversation — and the current view stays on screen while the
    // reply is in flight. A failed/ongoing first load also needs to stay
    // attached even though it has no transcript yet.
    let reread = model.can_reload_transcript(conv) || !(conv.sync is Synced)
    let (model, generation) = if reread {
      model.begin_transcript_reload(conv)
    } else {
      (model.replace_conversation(conv), None)
    }
    let next = {
      ..model.activate(channel, session_id, conv.project()),
      screen: Chat,
      loading_conversation: if generation is Some(_) {
        Some(owner)
      } else {
        None
      },
    }.with_active_project(Some(conv.project()))
    let commands : Array[@cmd.Cmd] = []
    if generation is Some(generation) {
      commands.push(
        session_snapshot_command(
          dispatch, channel, next, session_id, generation, true,
        ),
      )
    }
    (@cmd.batch(commands), next)
  } else {
    // The sidebar item says which project store holds the session, while the
    // already-loaded worktree registry may place it in a specific checkout.
    // Join both snapshots before the conversation exists: no later registry
    // reply is guaranteed after a user opens an already-listed session.
    //
    // A session this page can place in no project is not openable: there is
    // no store to read it from. That is a row on its way out — its project
    // was detached — so the click is dropped rather than reported.
    guard model.session_project(channel, session_id) is Some(project) else {
      return (@cmd.none, model)
    }
    // Reopening a stored conversation recovers the model its session
    // recorded, not whatever was picked last in some other chat.
    let conversation = model.stored_conversation(
      channel,
      session_id,
      project,
      LiveRecord,
    )
    let conversation = {
      ..conversation,
      // A listed directory may still be an unsent draft with no transcript.
      system_prompt: model.draft_system_prompt(
        channel,
        conversation.engine_model,
      ),
    }
    let conversation = if model.device_state(channel) is Some(dev) {
      {
        ..conversation,
        workspace: dev.conversation_workspace(
          project,
          session_id,
          conversation.workspace,
        ),
      }
    } else {
      conversation
    }
    let (model, generation) = model.begin_transcript_reload(conversation)
    let next = { ..model, screen: Chat, loading_conversation: Some(owner), }.with_active_project(
      Some(project),
    )
    if generation is Some(generation) {
      (
        session_snapshot_command(
          dispatch, channel, next, session_id, generation, true,
        ),
        next,
      )
    } else {
      (@cmd.none, next)
    }
  }
}

///|
fn Model::live_selection(
  self : Model,
  channel : @interop.ChannelId,
  session : String,
) -> ConversationSelection? {
  self
  .session_project(channel, session)
  .map(workspace => { channel, session, workspace, record: LiveRecord, })
}

///|
/// Open one archived row against its archived durable twin. Reusing an
/// already-open archived transcript preserves its rendered snapshot while a
/// fresh generation catches up. A live same-id entry or an archived twin from
/// another store is replaced, so neither writable state nor an in-flight
/// snapshot can cross the store-qualified archive boundary.
fn Model::open_archived_session_on(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  session_id : String,
  workspace : @common.Uri,
) -> (@cmd.Cmd, Model) {
  let owner : @interop.ConversationKey = { channel, session: session_id, }
  let known = self.find_conversation(channel, session_id)
  let conversation = match known {
    Some(conv) if conv.is_archived_read_only() && conv.project() == workspace =>
      conv
    _ =>
      self.stored_conversation(channel, session_id, workspace, ArchivedRecord)
  }
  let conversation = if self.device_state(channel) is Some(dev) {
    {
      ..conversation,
      record: ArchivedRecord,
      workspace: dev.conversation_workspace(
        workspace,
        session_id,
        conversation.workspace,
      ),
    }
  } else {
    { ..conversation, record: ArchivedRecord, }
  }
  let (model, generation) = self.begin_transcript_reload(conversation)
  let next = {
    ..model.activate(channel, session_id, workspace),
    screen: Chat,
    loading_conversation: Some(owner),
  }.with_active_project(Some(workspace))
  if generation is Some(generation) {
    (
      session_snapshot_command(
        dispatch, channel, next, session_id, generation, true,
      ),
      next,
    )
  } else {
    (@cmd.none, next)
  }
}

///|
/// Issue a live-session list request with a page-lifetime token. The token is
/// advanced before the command leaves update, so any older same-connection
/// reply is stale even if it returns last.
fn request_sessions_refresh(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard model.device_state(channel) is Some(dev) else {
    return (@cmd.none, model)
  }
  let request_generation = dev.sessions_request_generation + 1
  (
    fetch_sessions(
      dispatch,
      channel,
      dev.connection_generation,
      request_generation,
    ),
    model.replace_device({
      ..dev,
      sessions_request_generation: request_generation,
    }),
  )
}

///|
/// The archived list is fetched independently from the live list and keeps
/// its own token, so a newer live-only refresh does not invalidate a useful
/// archived reply.
fn request_archived_refresh(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard model.device_state(channel) is Some(dev) else {
    return (@cmd.none, model)
  }
  let request_generation = dev.archived_request_generation + 1
  (
    fetch_archived(
      dispatch,
      channel,
      dev.connection_generation,
      request_generation,
    ),
    model.replace_device({
      ..dev,
      archived_request_generation: request_generation,
    }),
  )
}

///|
/// Finish an add without rotating the draft that requested it.
fn focus_added_project(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  project : @common.Uri,
  codex_draft : String?,
  model : Model,
) -> (@cmd.Cmd, Model) {
  if codex_draft is Some(id) {
    // The add belongs to the captured draft, not to whichever conversation
    // the user selects later. A superseded owner must not create a new chat.
    guard channel == model.focused &&
      model.codex_work_selected() &&
      model.codex.active_id() == Some(id) &&
      model.codex.composing_draft() &&
      @resource.path_for(project, channel) is Some(cwd) else {
      return (@cmd.none, model)
    }
    return update(
      dispatch,
      Codex(channel~, @codex.Msg::change_draft_project(cwd)),
      model.with_active_project(Some(project)),
    )
  }
  update(dispatch, NewChatIn(channel, Some(project)), model)
}

///|
/// Adopt one canonical workspace registry snapshot. Conversations from a
/// detached workspace leave this page with its sidebar section: their durable
/// records stay on disk and return when the directory is attached again. If
/// the active conversation leaves, select the newest remaining durable chat,
/// or rotate a fresh one into a project that stayed.
///
/// This is also the transition out of onboarding: a page with nothing on
/// screen — the app just started, or a project has been attached to a device
/// that had none — opens its first chat from here, because the registry is
/// the first thing that says a chat has anywhere to live.
fn adopt_projects(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  model : Model,
  paths : Array[@common.Uri],
) -> (@cmd.Cmd, Model) {
  guard model.device_state(channel) is Some(dev) else {
    return (@cmd.none, model)
  }
  // Retired standalone chats remain on disk, outside the project catalog.
  let paths = paths.filter(path => !dev.is_chat_workspace(path))
  // A pending add whose reply already resolved its registry row waits here
  // for that row to exist: the snapshot that contains it consumes the
  // pending and focuses. A snapshot without the row leaves it waiting —
  // a list read begun before our commit is still current-generation and
  // must not eat the focus the commit broadcast is about to deliver. An
  // unresolved pending stays untouched too: a snapshot alone cannot say
  // which row is ours (another client's commit broadcasts through this
  // same path), so it must never be guessed from one.
  let (focus_target, model) = match model.pending_project_adoption {
    Some(pending) if pending.channel == channel &&
      pending.resolved is Some(target) &&
      paths.contains(target) =>
      (
        Some((target, pending.codex_draft)),
        { ..model, pending_project_adoption: None, },
      )
    _ => (None, model)
  }
  let selected_detached = channel == model.focused &&
    model.conversation_selection() is Some(selected) &&
    selected.channel == channel &&
    !paths.contains(selected.workspace)
  let active_project = if dev.active_project is None ||
    (dev.active_project is Some(active) && paths.contains(active)) {
    dev.active_project
  } else {
    None
  }
  // Each workspace's worktree list and settings mirror refresh with the
  // adopted registry; a detached workspace's cached rows drop with its
  // section. One request token per collection covers the whole fan-out
  // round.
  let worktrees_request_generation = dev.worktrees_request_generation + 1
  let workspace_settings_request_generation = dev.workspace_settings_request_generation +
    1
  let commands : Array[@cmd.Cmd] = []
  if model.is_desktop &&
    channel is Remote(id) &&
    model.ssh_ui.hosts.any(host => host.id == id) {
    commands.push(save_ssh_projects(dispatch, id, paths))
  }
  for path in paths {
    commands.push(
      fetch_worktrees(
        dispatch,
        channel,
        path,
        dev.connection_generation,
        worktrees_request_generation,
      ),
    )
    commands.push(
      fetch_workspace_settings(
        dispatch,
        channel,
        path,
        dev.connection_generation,
        workspace_settings_request_generation,
      ),
    )
  }
  let worktrees = dev.worktrees.filter(group => paths.contains(group.project))
  let workspace_settings = dev.workspace_settings.filter(row => {
    paths.contains(row.project)
  })
  // The old whole-session snapshot can outlive the workspace commit
  // broadcast. Prune it immediately so neither the sidebar nor fallback
  // selection can retain a conversation whose store is no longer attached.
  let sessions = dev.sessions.filter(item => paths.contains(item.workspace))
  let conversations = model.conversations.filter(conv => {
    conv.device != channel || paths.contains(conv.project())
  })
  let loading_conversation = if model.loading_conversation is Some(owner) &&
    owner.channel == channel &&
    !conversations.any(conv => {
      conv.device == owner.channel && conv.session_id == owner.session
    }) {
    None
  } else {
    model.loading_conversation
  }
  let (refresh_cmd, next) = request_sessions_refresh(dispatch, channel, {
    ..model.replace_device({
      ..dev,
      sessions,
      projects: paths,
      project_catalog: Some(Ok(())),
      active_project,
      worktrees,
      worktrees_request_generation,
      workspace_settings,
      workspace_settings_request_generation,
    }),
    conversations,
    loading_conversation,
  })
  commands.push(refresh_cmd)
  if model.cloud_identity() is Some(_) ||
    model.cloud_draft_identity() is Some(_) {
    return (@cmd.batch(commands), next)
  }
  if selected_detached {
    // The detached OpenSeek selection may be hidden behind a Codex draft.
    // Clear that stale selection without changing the visible engine.
    let next = {
      ..next,
      active_session: "",
      selected_conversation: None,
      conversation_load_failure: None,
      loading_conversation: None,
    }
    if focus_target is Some((project, codex_draft)) {
      let (focus_cmd, focused) = focus_added_project(
        dispatch, channel, project, codex_draft, next,
      )
      commands.push(focus_cmd)
      commands.push(reveal_active_project())
      return (@cmd.batch(commands), focused)
    }
    if (next.screen is Codex && next.codex.has_active()) ||
      next.codex_project_adoption_pending() {
      // A broadcast can precede the add reply. Keep its captured draft
      // alive until the reply identifies the project to adopt.
      return (@cmd.batch(commands), next)
    }
    if sessions.get(0) is Some(fallback) {
      // The retained list is newest-first. Activate its first entry before
      // starting the reload so no render can address the detached session id
      // while the snapshot is in flight.
      let activated = next
        .activate(channel, fallback.id, fallback.workspace)
        .with_active_project(Some(fallback.workspace))
      // The session list names only the project store. Reconcile that broad
      // placement with the registry and any already-known conversation before
      // reloading: a retained Worktree must not be downgraded to Project, while
      // a session not yet materialized on this page still initializes from its
      // listed project.
      let activated = match activated.active_conversation() {
        Some(fallback_conv) =>
          activated.replace_conversation({
            ..fallback_conv,
            workspace: dev.conversation_workspace(
              fallback.workspace,
              fallback.id,
              fallback_conv.workspace,
            ),
          })
        // `activate` just placed this session, so it is on screen.
        None => activated
      }
      let (fallback_cmd, next) = open_session_on(
        dispatch,
        channel,
        activated,
        fallback.id,
      )
      commands.push(fallback_cmd)
      return (@cmd.batch(commands), next)
    }
    // Nothing is left to select on this device. Session ids are generated
    // inside a Cmd so update remains pure: clear the dead identity now, and
    // rotate a fresh chat into a project that survived (`target_project`
    // picks one). With no project left there is nowhere to rotate into, and
    // the view falls to onboarding until one is attached.
    if !paths.is_empty() {
      commands.push(rotate_session(dispatch, channel, next.navigation.revision))
    }
    return (
      @cmd.batch(commands),
      {
        ..next,
        active_session: "",
        selected_conversation: None,
        conversation_load_failure: None,
        loading_conversation: None,
        screen: Chat,
      },
    )
  }
  if focus_target is Some((project, codex_draft)) {
    // The confirmed add just committed: retarget its Codex draft or start a
    // fresh chat, then reveal the active project in a long sidebar.
    let (focus_cmd, focused) = focus_added_project(
      dispatch, channel, project, codex_draft, next,
    )
    commands.push(focus_cmd)
    commands.push(reveal_active_project())
    return (@cmd.batch(commands), focused)
  }
  // Nothing is on screen and this device now has somewhere to put a chat:
  // the app's own startup rotation lands here, because it is issued before
  // the registry has answered and has no project to place until it does.
  // A selected Codex task already occupies the screen even though it has no
  // OpenSeek conversation; a registry broadcast must not rotate it away.
  if channel == next.focused &&
    next.active_conversation() is None &&
    !(next.screen is Codex && next.codex.has_active()) &&
    !next.codex_project_adoption_pending() &&
    !paths.is_empty() {
    commands.push(rotate_session(dispatch, channel, next.navigation.revision))
  }
  (@cmd.batch(commands), next)
}

///|
/// Retry one failed generation without losing commits that arrived while its
/// snapshot was in flight. Three attempts form one bounded round. Exhaustion
/// keeps the buffer; a later commit/reconnect/open starts a fresh generation,
/// which is what an exhausted background round waits for.
fn retry_session_snapshot(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  model : Model,
  session : String,
  generation : Int32,
  activate_on_success : Bool,
  message : String,
) -> (@cmd.Cmd, Model) {
  guard model.find_conversation(channel, session) is Some(conv) &&
    conv.sync
    is Reloading(generation=current, attempt~, buffered~, reload_after_current~) &&
    current == generation else {
    return (@cmd.none, model)
  }
  if attempt < TranscriptReloadMaxAttempts {
    let next_attempt = attempt + 1
    let next = model.replace_conversation({
      ..conv,
      sync: Reloading(
        generation~,
        attempt=next_attempt,
        buffered=buffered.copy(),
        reload_after_current~,
      ),
    })
    let delay_ms = match next_attempt {
      2 => 250
      _ => 500
    }
    (
      @cmd.delay(
        session_snapshot_command(
          dispatch, channel, next, session, generation, activate_on_success,
        ),
        delay_ms,
      ),
      next,
    )
  } else {
    let failed = {
      ..conv,
      sync: ReloadFailed(generation~, buffered=buffered.copy()),
    }
    let next = model.replace_conversation(failed)
    let scroll = @cmd.none
    let owner : @interop.ConversationKey = { channel, session, }
    if activate_on_success &&
      model.loading_conversation is Some(loading_owner) &&
      loading_owner == owner {
      let blocking_failure = !next.selected_conversation_loaded()
      let (toast, next) = next.notify_error(
        dispatch,
        "\{TranscriptRefreshFailedNotice} (\{message})",
      )
      let (sessions, next) = if conv.is_archived_read_only() {
        request_archived_refresh(dispatch, channel, next)
      } else {
        request_sessions_refresh(dispatch, channel, next)
      }
      (
        @cmd.batch([toast, sessions, scroll]),
        {
          ..next,
          loading_conversation: None,
          conversation_load_failure: match next.host_selection() {
            Some(target) if blocking_failure &&
              target.channel == channel &&
              target.session == session => Some({ target, message, })
            _ => None
          },
        },
      )
    } else {
      (scroll, next)
    }
  }
}

///|
/// Fold one current-generation snapshot into its conversation. Lower
/// watermarks retry instead of rolling the transcript back; stale generations
/// are no-ops. Buffered gaps start one new background generation. A
/// foreground result activates only if it still owns `loading_conversation`.
fn apply_session_snapshot(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  model : Model,
  session : String,
  items : Array[@transcript.TranscriptItem],
  watermark : Int32,
  goal : @transcript.GoalStanding?,
  goal_markers : Array[(Int32, @transcript.GoalMarker)],
  generation : Int32,
  activate_on_success : Bool,
  prediction : @wire.PredictionRecord?,
) -> (@cmd.Cmd, Model) {
  guard model.find_conversation(channel, session) is Some(conv) &&
    conv.sync is Reloading(generation=current, reload_after_current~, ..) &&
    current == generation else {
    return (@cmd.none, model)
  }
  if watermark < conv.watermark {
    return retry_session_snapshot(
      dispatch,
      channel,
      model,
      session,
      generation,
      activate_on_success,
      "failed to load session \{session}: snapshot watermark moved backwards",
    )
  }
  let (conv, gapped) = conv.adopt_snapshot(
    items,
    watermark,
    goal~,
    goal_markers~,
  )
  let conv = conv.with_prediction(prediction)
  let mut next = model.replace_conversation(conv)
  let commands : Array[@cmd.Cmd] = []
  let owner : @interop.ConversationKey = { channel, session, }
  if activate_on_success &&
    model.loading_conversation is Some(loading_owner) &&
    loading_owner == owner {
    next = {
      ..next.activate(channel, session, conv.project()),
      loading_conversation: None,
      conversation_load_failure: None,
    }
    if next.fork_focus is Some(target) &&
      target.matches_record(channel, session, conv.project(), conv.record) {
      commands.push(@composer.focus_message_end())
      next = { ..next, fork_focus: None, }
    }
    // An archived transcript has no runnable checkout to inspect here. Its
    // retained workspace placement is still available to file links, but git
    // state is refreshed only after an unarchive turns the record live.
    if !conv.is_archived_read_only() {
      let (branch_cmd, probed) = probe_branch(
        dispatch,
        next,
        channel,
        session,
        next.conversation_root(conv),
      )
      next = probed
      commands.push(branch_cmd)
    }
  }
  if gapped || reload_after_current {
    guard next.find_conversation(channel, session) is Some(conv) else {
      return (@cmd.batch(commands), next)
    }
    let (reloading, next_generation) = next.begin_transcript_reload(conv)
    next = reloading
    if next_generation is Some(next_generation) {
      commands.push(
        session_snapshot_command(
          dispatch, channel, next, session, next_generation, false,
        ),
      )
    }
  }
  (@cmd.batch(commands), next)
}

///|
/// Whether an event the engine emits while idle (between turns) — the
/// compaction lifecycle, background-job notices, the failure of an
/// idle-time durable append, and the MCP failures of an engine that is still
/// starting — so the routing must match by last run id: the
/// run that owned the id has already cleared `active_run_id` by the time
/// these arrive.
fn is_idle_event(event : @transcript.EngineEvent) -> Bool {
  match event {
    CompactionStarted
    | CompactionFinished(_)
    | CompactionFailed(_)
    | SessionAppendFailed(_)
    | McpConfigFailed(..)
    | McpServerFailed(..)
    | McpToolsDropped(..)
    | BackgroundNotice(_) => true
    _ => false
  }
}

///|
fn is_steer_receipt(event : @transcript.EngineEvent) -> Bool {
  event is (SteerApplied(..) | SteerDropped(..))
}

///|
/// A chip's raw jump path as the root-relative form the panel and the host's
/// rooted ops speak. The steady state is the identity: chips
/// minted since the panel started recording relative names are already
/// relative. An older envelope can still carry an absolute path; those are
/// brought back inside against the conversation root, and `None` — an
/// absolute path outside anything this
/// conversation knows — means there is nothing the panel could open.
fn conversation_relative(
  model : Model,
  conv : Conversation,
  path : String,
) -> @pathx.Relative? {
  guard @resource.of_path(conv.device, path) is Some(absolute) else {
    // A string that is not a complete absolute path keeps its existing
    // workspace-relative interpretation.
    return Some(Relative(path))
  }
  if model.conversation_root(conv) is Some(root) &&
    @resource.relative_to(absolute, root) is Some(rest) &&
    !rest.is_root() {
    return Some(rest)
  }
  None
}

///|
/// Begin a non-transcript editor navigation. Transcript links capture this
/// page-lifetime token before their asynchronous host lookup; advancing it at
/// every competing navigation makes the user's latest action authoritative.
fn Model::begin_editor_navigation(self : Model) -> Model {
  {
    ..self,
    pending_review_context: None,
    file_panel: {
      ..self.file_panel,
      file_link_generation: self.file_panel.file_link_generation + 1,
    },
  }
}

///|
/// Open the shared Explorer picker on one of its three inventories. Dock and
/// panel visibility belong to the shell; inventory selection, focus, and any
/// host-backed refresh belong to fileeditor.
fn open_explorer(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  mode : @fileeditor.ExplorerMode,
) -> (@cmd.Cmd, Model) {
  let model = model.begin_editor_navigation()
  let screen = if model.screen is Codex { Screen::Codex } else { Chat }
  let next = {
    ..model,
    screen,
    right_panel_open: true,
    right_panel_menu_open: false,
    file_panel: { ..model.file_panel, tree_open: true, },
  }
  let next = next.with_dock_state(@dock.open_picker(next.dock_state()))
  let (cmd, file_panel) = @fileeditor.update(
    dispatch.map(msg => FileEditor(msg)),
    @fileeditor.ExplorerModeSelected(mode),
    next.file_panel,
    file_ctx(next),
  )
  // Opening the picker hides the focused launcher. Hand focus to the panel
  // first; inventory-specific commands can then focus their own input.
  (@cmd.batch([focus_dock_after_render(), cmd]), { ..next, file_panel, })
}

///|
/// Reveal a transcript-linked directory in the file picker. Retain existing
/// document tabs, keep the explorer open, and expand/load the target and each
/// ancestor without collapsing open rows.
fn reveal_local_directory(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  path : @pathx.Relative,
) -> (@cmd.Cmd, Model) {
  let (open_cmd, opened) = open_explorer(dispatch, model, ExplorerFiles)
  let mut model = opened
  let commands = [open_cmd]
  let segments : Array[String] = []
  for segment in path.0.split("/") {
    if segment.is_empty() {
      continue
    }
    segments.push(segment.to_owned())
    let directory = @pathx.Relative(segments.join("/"))
    let (command, file_panel) = @fileeditor.update(
      dispatch.map(msg => FileEditor(msg)),
      @fileeditor.DirExpand(directory),
      model.file_panel,
      file_ctx(model),
    )
    commands.push(command)
    model = { ..model, file_panel, }
  }
  let (reveal_cmd, file_panel) = @fileeditor.update(
    dispatch.map(msg => FileEditor(msg)),
    @fileeditor.RevealTreeDirectory(path),
    model.file_panel,
    file_ctx(model),
  )
  commands.push(reveal_cmd)
  (@cmd.batch(commands), { ..model, file_panel, })
}

///|
/// Bring a path into the workspace shown on screen. Codex file mentions come
/// from app-server's fuzzy search and are normally already relative; an
/// absolute value is accepted only inside the selected Codex thread's cwd.
fn Model::active_relative_path(self : Model, path : String) -> @pathx.Relative? {
  if self.screen is Codex {
    guard self.active_checkout() is Some(active) &&
      active.placement is Some(placement) &&
      placement.checkout_root() is Some(workspace) else {
      return None
    }
    if @resource.of_path(self.focused, path) is Some(absolute) {
      guard @resource.relative_to(absolute, workspace) is Some(rest) &&
        !rest.is_root() else {
        return None
      }
      return Some(rest)
    }
    return Some(Relative(path))
  }
  guard self.active_conversation() is Some(conv) else { return None }
  conversation_relative(self, conv, path)
}

///|
/// Run an accepted slash command against the active conversation and close the
/// completion menu. The command text is cleared from the composer; an unknown
/// id just dismisses the menu.
fn run_slash_command(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  command : String,
) -> (@cmd.Cmd, Model) {
  guard model.active_conversation() is Some(conv) &&
    !conv.is_archived_read_only() else {
    return (@cmd.none, model)
  }
  guard @engine_session.slash_action(command) is Some(action) else {
    return (@cmd.none, model)
  }
  apply_engine_action(
    dispatch,
    model.replace_conversation({ ..conv, task: "", }),
    { ..conv, task: "", },
    action,
  )
}

///|
/// Fold one engine event into its conversation. Returns the new conversation
/// and, when the event reported a failure the durable record will never carry,
/// the text to raise as a toast — the caller owns the dispatch a toast needs.
fn apply_engine_event(
  conv : Conversation,
  event : @transcript.EngineEvent,
  event_run_id : String?,
) -> (String?, Conversation) {
  let conv = {
    ..conv,
    turn: { ..conv.turn, live: conv.turn.live.event(event), },
  }
  // A retry notice lasts until the engine reports progress on the request it
  // is retrying; events about other work in the run leave it in place.
  let conv = if event.ends_retry() {
    { ..conv, turn: { ..conv.turn, retrying: None, }, }
  } else {
    conv
  }
  match event {
    AgentStep(step) => {
      // The next model request starts after every durable commit this page
      // already knows, including commits buffered during a reload. Advancing
      // the frontier per step prevents an earlier step's identical reasoning
      // from being mistaken for this step's commit.
      let reasoning_frontier = conv.durable_frontier()
      let cleared = conv.clear_streams()
      let conv = { ..cleared, turn: { ..cleared.turn, reasoning_frontier, }, }
      (
        None,
        // A step can only advance an open, uncancelled turn: after a Stop the
        // stage stays Cancelling (steering a dying turn is refused, so the
        // display must not flip the gate back open), and a stray step for a
        // closed run changes nothing.
        if conv.run is Open(run_id~, stage~) && !(stage is Cancelling) {
          { ..conv, run: Open(run_id~, stage=AtStep(step)), }
        } else {
          conv
        },
      )
    }
    // The engine is waiting out a backoff before reopening this step's
    // provider request. Drop every delta of the failed attempt so the
    // replacement stream cannot be concatenated with it, and show the retry
    // in the heartbeat until `ends_retry`; the step and every durable row
    // stay as they are.
    StreamRetry(attempt~, max_attempts~, reason~) => {
      let cleared = conv.clear_streams()
      (
        None,
        {
          ..cleared,
          turn: {
            ..cleared.turn,
            retrying: Some({ attempt, max_attempts, reason, }),
          },
        },
      )
    }
    AssistantDelta(_)
    | ReasoningDelta(_)
    | ReasoningMessage(_)
    | AssistantMessage(_) => (None, conv)
    // A background-job completion notice while idle. The durable record owns
    // the transcript card, and the completion is already surfaced to the
    // model as a steer — a toast would double it for an idle reader without
    // adding anything the card does not say.
    BackgroundNotice(_) => (None, conv)
    // A sub-run opened: the lane replaces the notice this used to be, so the
    // minutes it blocks for read as activity rather than silence. A repeated
    // id (a reconnect replaying the bracket) refreshes rather than doubles.
    // The lane docks above the composer, so opening one does not grow the
    // transcript and must not drag a pinned conversation down.
    // A workflow's brackets. The run is recorded for the Workflows tab; its
    // children arrive through the sub-run brackets the host synthesizes from
    // the run's sidecar (below), and resolve through `WorkflowEntryArrived`.
    // Nothing is dropped on close: a finished run is exactly what a reader
    // looks back over.
    WorkflowOpened(id~, first_child~, child_count~, ..) =>
      (
        None,
        {
          ..conv,
          workflows: @workflow.opened(
            conv.workflows,
            id~,
            session=conv.session_id,
            first_child~,
            child_count~,
          ),
        },
      )
    WorkflowClosed(id~) =>
      (None, { ..conv, workflows: @workflow.closed(conv.workflows, id~), })
    SubrunOpened(id~, kind~, label~) => {
      let subruns = conv.turn.subruns.filter(lane => lane.id != id)
      subruns.push({
        id,
        kind,
        label,
        steps: 0,
        activity: "",
        run: event_run_id,
      })
      (
        None,
        {
          ..conv,
          turn: { ..conv.turn, subruns, },
          // A child of a known workflow gets its row here, from the same
          // bracket that opened its lane.
          workflows: @workflow.child_opened(conv.workflows, id~, kind~, label~),
        },
      )
    }
    // Closed: always drop the lane. A captured sub-run already settles as the
    // durable tool brief, so repeating its status here would leave two
    // completion rows. Only an abnormal terminal status needs a local notice.
    //
    // The error goes in the retained OVERLAY, not in `messages`: the finish of
    // the enclosing run starts a snapshot whose `adopt_snapshot` replaces
    // `messages` wholesale, which would erase a non-durable error bubble.
    SubrunClosed(id~, status~, steps~, tokens~, unaccounted~) => {
      let closed = conv.turn.subruns.filter(lane => lane.id == id)
      let conv = {
        ..conv,
        turn: {
          ..conv.turn,
          subruns: conv.turn.subruns.filter(lane => lane.id != id),
        },
        workflows: @workflow.child_closed(
          conv.workflows,
          id~,
          status~,
          steps~,
          tokens~,
          unaccounted?,
        ),
      }
      if status == "captured" {
        (None, conv)
      } else {
        let kind = match closed {
          [lane, ..] => lane.kind
          [] => "subrun"
        }
        // Counts that are not the child's own account are not shown as if
        // they were: unknown spend is not zero spend.
        let cost = match unaccounted {
          Some(_) => "usage unknown"
          None => "\{steps} step(s) · \{@labels.compact_count(tokens)} tok"
        }
        (Some("\{kind} \{id}: \{status} · \{cost}"), conv)
      }
    }
    Usage(prompt_tokens~, completion_tokens~) =>
      (
        None,
        {
          ..conv,
          turn: {
            ..conv.turn,
            usage_tokens: prompt_tokens + completion_tokens,
          },
        },
      )
    ToolResult(..) => (None, conv)
    // The turn loop records this as an error `tool_result`; its commit is the
    // one canonical transcript source, just like a successful tool result.
    ToolCallDecodeError(..) => (None, conv)
    // A turn cannot end while a tool inside it is still blocked, so a terminal
    // event means the question died with the turn — the engine settles it as
    // cancelled on its way out. Clearing here is what stops a card from
    // outliving the run it belongs to and offering to answer nothing.
    AgentFinished(_)
    | ContextYield(_)
    | AgentAborted(_)
    | AgentSetupFailed(_) =>
      (None, { ..conv.clear_streams(), pending_approval: None, })
    MaxStepsExhausted =>
      (None, { ..conv.clear_streams(), pending_approval: None, })
    // A tool is blocked until this is answered. It replaces whatever card was
    // showing: the engine asks one question at a time, so an unretired older
    // one is a card this client failed to clear, not a second live question.
    ApprovalRequested(id~, tool_name~, detail~, body~) =>
      (
        None,
        {
          ..conv,
          pending_approval: Some({
            id,
            run_id: event_run_id,
            tool_name,
            detail,
            body: @engine_session.approval_display_body(tool_name, body),
            answered: false,
          }),
        },
      )
    // Settled — by this client, by another one, or by the engine's deadline.
    // Matched by id so a late settlement for an older question cannot retire
    // the card for a newer one.
    ApprovalResolved(id~) =>
      if conv.pending_approval is Some(pending) && pending.id == id {
        (None, { ..conv, pending_approval: None, })
      } else {
        (None, conv)
      }
    // The steer took effect at a step boundary. Its durable user item arrives
    // through `session.event`; the live event only settles pending UI.
    SteerApplied(content~, submission_id~) => {
      ignore(content)
      if submission_id is Some(submission_id) {
        let (next, _) = conv.acknowledge_steer(submission_id, event_run_id)
        // A queued row can receive its steer receipt before the direct queue
        // RPC reply. The receipt is stronger: the text was consumed.
        let (next, _) = next.remove_queued_input(submission_id)
        (None, next)
      } else {
        // Legacy receipt: lifecycle information only. Text is not ownership
        // in a multi-client session, even when it happens to match.
        (None, conv)
      }
    }
    // The steer raced the turn's end through the pipes and was rejected; the
    // text must not vanish silently.
    SteerDropped(content=_, submission_id~) =>
      if submission_id is Some(submission_id) {
        let (next, removed) = conv.reject_steer(submission_id, event_run_id)
        (if removed { Some(SteerDroppedNotice) } else { None }, next)
      } else {
        (None, conv)
      }
    AutoCompactionFinished(_) => (None, conv)
    CompactionStarted => (None, conv)
    CompactionFinished(_) => (None, conv)
    // An idle-time append the engine could not persist. It names what failed
    // but not which command asked for it, so nothing is settled on it — a
    // pending goal keeps waiting, since this may have been some other item's
    // append and its own may still land. What it does buy is the word: the
    // failure stops being silent, and the row's own text and actions are
    // what the user recovers with.
    SessionAppendFailed(error) => {
      let content = if error.is_blank() {
        "the engine could not save an item to this session"
      } else {
        "the engine could not save an item to this session: \{error}"
      }
      (Some(content), conv)
    }
    // The conversation runs on without the tools; the toast is the only
    // place the error appears, since the engine never records it.
    McpConfigFailed(path~, error~) =>
      (Some("MCP configuration \{path} was not loaded: \{error}"), conv)
    McpServerFailed(server~, error~) =>
      (Some("MCP server \{server} is unavailable: \{error}"), conv)
    McpToolsDropped(server~, limit~) =>
      (
        Some(
          "MCP server \{server} is missing some of its tools: the limit of \{limit} MCP tools was reached",
        ),
        conv,
      )
    CompactionFailed(reason) => {
      let content = if reason.is_blank() {
        "compaction failed"
      } else {
        "compaction failed: \{reason}"
      }
      (Some(content), conv)
    }
  }
}

///|
/// The selected OpenSeek conversation or Codex task, with its single resolved
/// directory placement. Owner identity remains separate because it fences
/// asynchronous replies even while placement is unresolved or missing.
priv struct ActiveCheckout {
  owner : @interop.ConversationKey
  placement : @interop.CheckoutPlacement?
}

///|
/// Select the same owner and placement for transcript links, Files, Terminal,
/// and language services. This is the only screen-dependent directory choice;
/// downstream packages merely project roots from `placement`.
fn Model::active_checkout(self : Model) -> ActiveCheckout? {
  if self.screen is Codex {
    guard self.codex.active_id() is Some(session) else { return None }
    return Some({
      owner: { channel: self.focused, session, },
      placement: self.codex.active_placement(self.focused),
    })
  }
  guard self.active_conversation() is Some(conv) else { return None }
  Some({
    owner: { channel: conv.device, session: conv.session_id, },
    placement: self.conversation_placement(conv),
  })
}

///|
/// The selected file source. Cloud never inherits a previous Host checkout;
/// the existing empty-session shell identity has no source on Cloud home.
fn file_ctx(model : Model) -> @fileeditor.Ctx {
  let active = (if model.cloud_selected() {
    None
  } else {
    model.active_checkout()
  }).unwrap_or({
    owner: { channel: model.focused, session: "", },
    placement: None,
  })
  // A cwd-less Codex task has a valid scratch Terminal identity but app-server
  // exposes no path that Files or language services may address. Keep the one
  // typed placement in Codex state, then project this capability as absent at
  // the file-editor boundary rather than inventing a directory.
  let file_placement = if model.cloud_selected() {
    None
  } else {
    match active.placement {
      Some(@interop.Scratch(root=None)) if model.screen is Codex => None
      placement => placement
    }
  }
  let active_conversation = model.find_conversation(
    active.owner.channel,
    active.owner.session,
  )
  let (engine_model, reasoning) = match active_conversation {
    Some(conv) => (conv.engine_model, model.conversation_reasoning(conv))
    None => (model.default_model, model.reasoning_for(model.default_model))
  }
  let file_body_visible = match model.dock_state().active {
    Some(File(_)) | Some(GitDiff(_)) | Some(FilePicker) => true
    None | Some(Browser(_)) | Some(Workflows) | Some(Jobs) | Some(Github) =>
      false
  }
  {
    // Keep the real identity even while placement is unresolved or missing.
    // Both panel packages use the typed checkout state to park host work; the
    // stable owner lets an interrupted changed-file review resume after Repair
    // without ever treating the project root as a fallback checkout.
    owner: model.dock_owner(),
    cloud_overview_open: model.overview_open &&
    model.screen is Chat &&
    model.cloud_identity() is Some(_),
    feedback_enabled: model.editor_feedback_enabled(),
    cloud_files: if model.cloud_selected() &&
      model.cloud_identity() is Some(@interop.Cloud(account~, ..)) &&
      model.cloud.user_id == Some(account) {
      model.account
      .filter(credentials => credentials.user.user_id == account)
      .map(credentials => @fileeditor.CloudFiles::{
        epoch: model.cloud.epoch,
        token: credentials.token,
      })
    } else {
      None
    },
    locale: model.locale,
    model: engine_model.to_string(),
    thinking: engine_model.thinking(reasoning),
    request_epoch: model.file_panel.request_epoch,
    // The native bridge and its watcher survive a page reload. Namespace the
    // panel's monotonic counter with this page's existing random identity so
    // a reloaded frontend cannot reuse the outgoing page's watcher token.
    watch_namespace: model.page_namespace + "-watch",
    placement: file_placement,
    dark_mode: model.display.theme.is_dark(model.system_dark),
    tree_layout: model.display.tree_layout,
    narrow: model.narrow,
    // The dock's projection: strip membership and the active tab are the
    // dock's truth, handed to the file subsystem read-only.
    // The dock preference survives Skills/Settings navigation, and an open
    // dock can instead show its browser or empty-strip launcher. CSS hides the
    // file body in all three cases. Report actual visibility so the file
    // subsystem parks its workspace watches and Changes refreshes off-screen.
    panel_open: model.right_panel_open &&
    (model.screen is Codex || (model.screen is Chat && file_body_visible)),
    open_files: @dock.file_paths(model.dock_state()),
    preview_files: model.preview.local_files(),
    preview_rechecks: model.preview.files_to_check(),
    active_file: @dock.active_file(model.dock_state()),
    open_history_diffs: @dock.history_diffs(model.dock_state()),
    active_history_diff: @dock.active_history_diff(model.dock_state()),
    github: model.github,
  }
}

///|
/// The terminal package's view of the active conversation. On the Codex page,
/// the selected app-server thread supplies the PTY session id and cwd. The
/// focused device owns every PTY opened from either source; a remote connection
/// is considered unavailable from its first socket loss because its old PTYs
/// are torn down at that boundary, even before the page escalates to BridgeLost.
fn terminal_ctx(model : Model) -> @terminal.Ctx {
  let cloud = match model.cloud_draft_identity() {
    Some(owner) => Some(owner)
    None => model.cloud_identity()
  }
  if model.cloud_selected() && cloud is Some(@interop.Cloud(account~, session~)) {
    return @terminal.Ctx::cloud(
      account~,
      session~,
      epoch=model.cloud.epoch,
      ready=model.cloud_draft_identity() is None &&
        model.account.map(credentials => credentials.user.user_id) ==
        Some(account) &&
        model.cloud.can_compose(session) &&
        !model.cloud.retired.contains(session),
      dark_mode=model.display.theme.is_dark(model.system_dark),
    )
  }
  if model.cloud_selected() {
    return @terminal.Ctx(
      channel=model.focused,
      session="",
      placement=None,
      dark_mode=model.display.theme.is_dark(model.system_dark),
      connected=false,
    )
  }
  let active = model
    .active_checkout()
    .unwrap_or({
      owner: { channel: model.focused, session: "", },
      placement: None,
    })
  let connected = match model.device_state(active.owner.channel) {
    Some(dev) => dev.bridge is Connected && dev.reconnect_failures == 0
    None => false
  }
  @terminal.Ctx(
    connection_notice?=match active.owner.channel {
      Remote(id) if model.ssh_ui.hosts.any(host => host.id == id) =>
        Some(ssh_connection_status(model, id))
      _ => None
    },
    host_name?=model.ssh_ui.hosts
      .iter()
      .find_first(host => {
        @interop.ChannelId::Remote(host.id) == active.owner.channel
      })
      .map(host => host.display_label()),
    channel=active.owner.channel,
    session=active.owner.session,
    placement=active.placement,
    dark_mode=model.display.theme.is_dark(model.system_dark),
    connected~,
  )
}

///|
/// Reconcile the file subsystem with the selected conversation's dock after
/// every message. The dock map already retains every strip, so switching
/// owners only changes this projection and re-roots the document table.
fn sync_file_panel(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (Model, @cmd.Cmd) {
  // The FilePicker tab hides the breadcrumb and its tree toggle, so whenever
  // it is the visible tab the explorer tree must be open.
  let file_panel = if model.file_panel_visible() &&
    model.dock_state().active is Some(FilePicker) &&
    !model.file_panel.tree_open {
    { ..model.file_panel, tree_open: true, }
  } else {
    model.file_panel
  }
  let (panel, cmd) = @fileeditor.sync(
    dispatch.map(msg => FileEditor(msg)),
    file_panel,
    file_ctx(model),
    review_context=if model.cloud_identity() is Some(owner) {
      if model.file_panel.owner == Some(owner) {
        model.file_panel.review_context
      } else {
        []
      }
    } else {
      @mention_context.review_changes(
        (if model.screen is Codex {
          model.codex_composer_input().draft.mentions
        } else {
          model.active_conversation().map(conv => conv.mentions).unwrap_or([])
        }).map(mention => mention.ref_),
      )
    },
  )
  ({ ..model, file_panel: panel, }, cmd)
}

///|
/// Whether a full-screen surface is drawn over the window. Every overlay
/// `view.mbt` appends after the shell (see its trailing `children.push`
/// block) belongs here: native views z-order above all HTML, so an overlay
/// this predicate forgets renders with the browser pane punched through it,
/// swallowing the clicks that land there.
fn covering_overlay(model : Model) -> Bool {
  (model.narrow && model.sidebar_open) ||
  model.management_dialog is Some(_) ||
  model.project_picker is Some(_) ||
  model.ssh_ui.editor_open ||
  model.ssh_ui.details is Some(_) ||
  model.cloud_subagents is Some(_) ||
  model.export_dialog.is_open() ||
  model.file_share_dialog.is_open() ||
  model.session_import_dialog.is_open() ||
  model.workspace_settings_dialog is Some(_) ||
  model.archive_confirm is Some(_) ||
  model.delete_confirm is Open(_) ||
  model.quick_open.is_open() ||
  model.api_setup_open ||
  model.update_ux is ConfirmingRestart(_) ||
  // Best effort: with the bridge gone the hide op may not deliver.
  model.bridge_state() is BridgeLost(_)
}

///|
/// Which browser page's native view belongs on screen: the active Browser
/// tab's, once it has a URL (a blank tab has no view yet) — and only while
/// the pane is actually visible and uncovered. Native views z-order above
/// all HTML, so anything the frontend draws over the pane area — the `+`
/// launcher popup, a dock tab menu, the narrow layout's sidebar drawer, a
/// custom select, the composer's Git popover, and every `covering_overlay` —
/// must hide the view rather than fight it.
fn desired_browser_view(model : Model) -> Int32? {
  let conversation_screen = model.screen is Chat || model.screen is Codex
  let git_details_open = match model.screen {
    Chat => model.git_details_open
    Codex => model.codex.git_details_open()
  }
  guard model.is_desktop &&
    conversation_screen &&
    model.right_panel_open &&
    !model.right_panel_menu_open &&
    !model.dock_tab_menu_open &&
    model.select_menu is None &&
    !git_details_open &&
    !covering_overlay(model) else {
    return None
  }
  guard @dock.active_browser(model.dock_state()) is Some(id) &&
    @preview.page(model.preview, id) is Some(page) &&
    page.url is Some(_) else {
    return None
  }
  // Explicit Cloud browser tabs, previews, and client-tool opens share placement.
  // Ordinary links keep their existing behavior.
  guard !model.cloud_selected() ||
    (page.cloud_preview && model.file_panel_visible()) else {
    return None
  }
  Some(id)
}

///|
fn browser_geometry(model : Model) -> BrowserGeometry {
  {
    desired: desired_browser_view(model),
    sidebar_open: model.sidebar_open,
    narrow: model.narrow,
    terminal_open: model.terminal.is_open(),
    right_panel_expanded: model.right_panel_expanded,
    tree_layout: model.display.tree_layout,
  }
}

///|
/// Reconcile the native view with the pane after every message. Hiding is
/// immediate; showing waits for a fresh pane measurement (the measured
/// rectangle comes back as `BrowserPaneMeasured`, which sends the bounds
/// and then the visibility flip). The geometry signature keeps this pass
/// from re-measuring when nothing placement-relevant changed — including
/// after the measurement message itself, which never alters the signature.
fn sync_browser_view(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (Model, @cmd.Cmd) {
  let pane = model.browser_pane
  match desired_browser_view(model) {
    None =>
      match pane.shown {
        Some(old) =>
          (
            { ..model, browser_pane: { shown: None, rect: None, geo: None, }, },
            browser_set_visible(dispatch, old, false),
          )
        None =>
          if pane.geo is Some(_) {
            // A measurement was requested but the view left the screen
            // before it landed; forget it so a later show re-measures.
            (
              {
                ..model,
                browser_pane: { shown: None, rect: None, geo: None, },
              },
              @cmd.none,
            )
          } else {
            (model, @cmd.none)
          }
      }
    Some(_) => {
      let geo = browser_geometry(model)
      if pane.geo is Some(measured) && measured == geo {
        (model, @cmd.none)
      } else {
        (
          { ..model, browser_pane: { ..pane, geo: Some(geo), }, },
          @cmd.batch([
            watch_browser_pane(dispatch),
            measure_browser_pane(dispatch),
          ]),
        )
      }
    }
  }
}

///|
/// Replace a selected record that disappeared while it was active or loading,
/// returning to an existing New chat draft or the supplied fresh id. The
/// removed record's composer state ends with it. List replies and identity
/// notifications share this transition because either can win their delivery
/// race.
fn replace_removed_selection(
  model : Model,
  channel : @interop.ChannelId,
  session : String,
  fresh_session : String,
  workspace : @common.Uri,
  record : ConversationRecord,
) -> Model {
  guard channel == model.focused &&
    model.conversation_selection() is Some(selected) &&
    selected.matches_record(channel, session, workspace, record) &&
    model.conversations
    .iter()
    .find_first(conv => {
      conv.device == channel &&
      conv.session_id == session &&
      conv.project() == workspace &&
      conv.is_archived_read_only() == (record is ArchivedRecord)
    })
    is Some(_) else {
    return model
  }
  let conversations = model.conversations.filter(conv => {
    conv.device != channel ||
    conv.session_id != session ||
    conv.project() != workspace ||
    conv.is_archived_read_only() != (record is ArchivedRecord)
  })
  let fallback = conversations
    .rev_iter()
    .find_first(conv => {
      conv.device == channel &&
      conv.project() == workspace &&
      model.conversation_is_new_chat(conv) &&
      conv.worth_keeping()
    })
  let fallback_session = match fallback {
    Some(draft) => draft.session_id
    None => fresh_session
  }
  let activated = { ..model, conversations, }
    .activate(channel, fallback_session, workspace)
    .with_active_project(Some(workspace))
  let activated = match fallback {
    Some(_) => activated
    None =>
      match activated.active_conversation() {
        Some(fresh) =>
          activated.replace_conversation({
            ..fresh,
            worktree_mode: model.default_worktree_mode(channel, workspace),
          })
        None => activated
      }
  }
  {
    ..activated,
    screen: Chat,
    loading_conversation: None,
    conversation_load_failure: None,
  }
}

///|
fn update(
  dispatch : @cmd.Emit[Msg],
  msg : Msg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  let previous = model
  let navigates = match msg {
    OpenCloudConversation(..)
    | OpenSession(_, _)
    | OpenArchivedSession(_, ..)
    | OpenSessionHere(_)
    | NewChat
    | NewChatIn(_, _)
    | CloudAction(@cloud.Create)
    | CodexOpenThread(_)
    | OpenCodex
    | NewChatRequested
    | ExplorerRequested(_)
    | NotificationLinkOpened(_) => true
    SidebarModeSelected(mode) => model.mode_switch_moves_column(mode)
    _ => false
  }
  let model = if navigates {
    {
      ..model,
      chat_navigation_generation: model.chat_navigation_generation + 1,
    }
  } else {
    model
  }
  let (cmd, model) = update_msg(dispatch, msg, model)
  let (cmd, model) = if model.cloud_subagents is Some(page) &&
    (
      model.screen != Chat ||
      model.cloud_identity() != Some(page.owner) ||
      previous.account.map(a => a.token) != model.account.map(a => a.token) ||
      model.cloud.epoch != page.epoch
    ) {
    (
      @cmd.batch([cmd, @dialog.close(CloudSubagentsDialog)]),
      { ..model, cloud_subagents: None, },
    )
  } else {
    (cmd, model)
  }
  let view : @protocol.CloudHistoryView = if model.minimal_transcript_effective() {
    Minimal
  } else {
    Detail
  }
  let (cmd, model) = if model.cloud.history_view != view {
    let (cloud, refresh) = model.cloud.switch_history_view(
      view,
      model.cloud_identity().map(owner => owner.session()),
      model.chat_navigation_generation,
      model.account.map(account => account.token),
      dispatch.map(message => CloudAction(message)),
    )
    (@cmd.batch([cmd, refresh]), { ..model, cloud, })
  } else {
    (cmd, model)
  }
  let model = match model.management_dialog {
    Some(Settings(section)) if !section.available(
        desktop=model.is_desktop,
        host=model.has_host(),
        account=model.account is Some(_),
      ) =>
      {
        ..model,
        management_dialog: Some(Settings(General)),
        select_menu: None,
      }
    _ => model
  }
  let model = if previous.account.map(a => a.token) !=
    model.account.map(a => a.token) ||
    (
      model.console.device_removal is Confirming(_) &&
      model.management_dialog is None
    ) {
    { ..model, console: { ..model.console, device_removal: Idle, }, }
  } else {
    model
  }
  let model = model.restore_message_approvals()
  let (cmd, model) = if model.artifact_followup is Some(followup) &&
    model.transcript_slot().map(slot => slot.key()) != Some(followup.slot) {
    (
      @cmd.batch([cmd, @dialog.close("artifact-followup-dialog")]),
      { ..model, artifact_followup: None, },
    )
  } else {
    (cmd, model)
  }
  let model = if navigates {
    { ..model, management_dialog: None, }
  } else {
    model
  }
  let (navigation_cmd, model) = reconcile_navigation(
    dispatch, msg, previous, model,
  )
  // Device availability and account/roster changes can alter the Skills
  // input without a picker action. Refresh that page when its target becomes
  // usable, or when its old target is no longer one of the account's libraries.
  let (skills_cmd, model) = if previous.management_dialog is Some(Skills) &&
    model.management_dialog is Some(Skills) &&
    !(msg is Skills(@skills.SelectLibrary(_))) {
    let before = previous.skills_input()
    let after = model.skills_input()
    if before.library != after.library {
      open_skills_library(dispatch, model)
    } else if !before.available() && after.available() {
      let (command, skills) = model.skills.opening(
        dispatch.map(msg => Skills(msg)),
        after,
      )
      (command, { ..model, skills, })
    } else {
      (@cmd.none, model)
    }
  } else {
    (@cmd.none, model)
  }
  let detail_was_open = previous.skills_detail_dialog_open()
  let detail_open = model.skills_detail_dialog_open()
  let dialog_cmd = if (previous.management_dialog is Some(_)) ==
    (model.management_dialog is Some(_)) {
    @cmd.none
  } else if model.management_dialog is Some(_) {
    @dialog.show("management-dialog")
  } else {
    @dialog.close("management-dialog")
  }
  let cmd = @cmd.batch([
    cmd,
    skills_cmd,
    if detail_was_open && !detail_open {
      @dialog.close("skill-detail-dialog")
    } else {
      @cmd.none
    },
    dialog_cmd,
    if previous.console.device_removal is Confirming(_) &&
      !(model.console.device_removal is Confirming(_)) {
      @dialog.close("remove-device-dialog")
    } else {
      @cmd.none
    },
    if previous.delete_confirm is Open(_) && !(model.delete_confirm is Open(_)) {
      @dialog.close("delete-chat-dialog")
    } else {
      @cmd.none
    },
    if !detail_was_open && detail_open {
      @dialog.show("skill-detail-dialog")
    } else {
      @cmd.none
    },
  ])
  let (preferences_cmd, model) = sync_account_preferences(
    dispatch, previous, model,
  )
  // The empty composer has no durable conversation. Its temporary tabs do
  // not reappear after leaving it, matching the old strip-switch behavior.
  let previous_owner = previous.dock_owner()
  let model = if previous_owner.session().is_empty() &&
    previous_owner != model.dock_owner() {
    let docks = model.docks.copy()
    docks.remove(previous_owner)
    { ..model, docks, }
  } else {
    model
  }
  // The native dialog must not cover the desktop's connection-lost screen.
  // Detaching a workspace or losing its device also dismisses it.
  let model = {
    ..model,
    workspace_settings_dialog: model.workspace_settings_dialog.filter(dialog => {
      !(model.is_desktop && model.bridge_state() is BridgeLost(_)) &&
      model
      .device_state(dialog.target.channel)
      .map_or(false, dev => dev.projects.contains(dialog.target.workspace))
    }),
  }
  // A retained selection is not a read receipt when a panel covers it.
  // Reconcile after every transition, including panel restore and resize.
  let model = model.mark_visible_conversation_read()
  let notification_badge_cmd = notification_badge_command(
    previous,
    model,
    msg is Init,
  )
  let composer_context_changed = model.selected_conversation !=
    previous.selected_conversation ||
    model.active_session != previous.active_session ||
    model.focused != previous.focused ||
    model.screen != previous.screen
  let model = if composer_context_changed {
    {
      ..model,
      composer_context_generation: previous.composer_context_generation + 1,
      select_menu: None,
    }
  } else {
    model
  }
  // Manual popovers sit above ordinary fixed backdrops in the browser's top
  // layer, so a newly covering surface must retire the root-owned select.
  let model = if !covering_overlay(previous) && covering_overlay(model) {
    { ..model, select_menu: None, }
  } else {
    model
  }
  // A registry refresh can retire the title control without changing the
  // active session. Do not leave its root menu flag hiding a native Browser
  // view after the control itself has disappeared.
  let model = if model.select_menu is Some(ProjectMenu) &&
    !model.can_choose_new_chat_project() {
    { ..model, select_menu: None, project_menu_query: "", }
  } else {
    model
  }
  // The query has meaning only while its exact menu is open. Context changes,
  // covering overlays, and selections close menus in several handlers; keep
  // all of those paths from reviving an old filter on the next fresh draft.
  let model = if model.select_menu is Some(ProjectMenu) ||
    model.project_menu_query.is_empty() {
    model
  } else {
    { ..model, project_menu_query: "", }
  }
  // On the narrow layout the sidebar is a full-screen drawer, so any
  // navigation that lands somewhere else — switching or creating a
  // conversation, opening Skills or Settings — closes it; centralizing the
  // rule here keeps every navigation handler drawer-agnostic. The Chat/Work
  // switch is the exception so the newly picked list stays visible.
  let model = if model.narrow &&
    model.sidebar_open &&
    !(msg is SidebarModeSelected(_)) &&
    (
      model.active_session != previous.active_session ||
      model.focused != previous.focused ||
      model.screen != previous.screen ||
      model.management_dialog != previous.management_dialog
    ) {
    { ..model, sidebar_open: false, }
  } else {
    model
  }
  // The sidebar lists one kind of conversation at a time, so a conversation
  // arriving on screen by any route — a click, Cmd+N, a toast, a restored
  // session — brings its own list with it. The stamp makes this an edge: the
  // header switch can browse the other list while the conversation stays up.
  let model = match model.sidebar_activation() {
    Some((sidebar_mode, _)) as revealed if revealed != model.sidebar_revealed =>
      { ..model, sidebar_mode, sidebar_revealed: revealed, }
    _ => model
  }
  let sidebar_mode_changed = model.sidebar_mode != previous.sidebar_mode
  let model = if sidebar_mode_changed {
    { ..model, session_search: @session_search.Model(), }
  } else {
    model
  }
  let session_search_hosts = model.session_search_hosts.reconcile(
    model.sidebar_mode,
    model.session_search.query(),
    model.devices,
  )
  let model = { ..model, session_search_hosts, }
  let sidebar_mode_cmd = if sidebar_mode_changed {
    @cmd.batch([
      save_sidebar_mode(model.sidebar_mode),
      @session_search.clear_input(focus=false),
    ])
  } else {
    @cmd.none
  }
  // The quick pick belongs to the focused conversation captured when it
  // opened, and to that conversation's concrete root. Both can change through
  // many messages — device/session switches, background pushes, connection
  // metadata, restored session data, a worktree registry broadcast — so the
  // package fences the palette once here rather than in every branch.
  let (quick_open_cmd, quick_open) = match model.quick_open_input() {
    Some(input) =>
      model.quick_open.reconcile(dispatch.map(msg => QuickOpen(msg)), input)
    // No checkout on screen is no owner to fence against — the palette has
    // nothing left to search, so it closes here for the same reason it does
    // when its conversation is replaced.
    None => model.quick_open.close()
  }
  let model = { ..model, quick_open, }
  // The composer's git popover belongs to the checkout that was on screen,
  // and is fenced the same way and for the same reason. It cannot rely on its
  // click-away listener here: a switch by keyboard — Cmd+N, Quick Open — makes
  // no click at all, and neither does a checkout losing its repository under
  // it. Left standing the flag would spring the popover open on the
  // conversation arriving, once its branch probe answered, and meanwhile keep
  // `desired_browser_view` hiding the native browser with no chip on screen to
  // click — a blank pane with nothing to explain it.
  //
  // The second clause is the invariant rather than a list of paths: no chip,
  // no popover, however the branch came to be gone.
  let model = if model.git_details_open &&
    (
      model.active_session != previous.active_session ||
      model.focused != previous.focused ||
      previous.cloud_identity() != model.cloud_identity() ||
      !(if model.cloud_identity() is Some(_) {
        model.cloud_git is Some(_)
      } else {
        model.active_conversation() is Some(conv) && conv.shows_git_chip()
      })
    ) {
    { ..model, git_details_open: false, }
  } else {
    model
  }
  let preview_generation = model.file_panel.file_link_generation
  let (preview_open_cmd, model) = model.open_pending_preview(dispatch)
  let preview_file_opened = model.file_panel.file_link_generation !=
    preview_generation
  let cmd = @cmd.batch([cmd, preview_open_cmd])
  // Panel visibility is root-owned because it controls both HTML layout and
  // host-backed editor/browser lifecycles. Reconcile every transition once
  // here, no matter which semantic action opened or closed the panel.
  let panel_visibility_changed = model.right_panel_open !=
    previous.right_panel_open
  // Resolved replies call `show_editor_at` before this reconciliation. A valid
  // open already mounts the Viewer and either shows the cached document or
  // starts its generation-tagged read, including when the same TabLoading
  // document existed before the message. Activating it again here would start
  // a second untagged read. Failed/out-of-workspace opens retain an error and
  // still take the generic path so an older active document is restored.
  let file_opened_with_panel = !previous.right_panel_open &&
    model.right_panel_open &&
    (preview_file_opened || msg.opens_file_before_panel_reconciliation(model)) &&
    model.file_panel.error is None &&
    @dock.active_file(model.dock_state()) is Some(_)
  let (panel_visibility_cmd, model) = if panel_visibility_changed &&
    !file_opened_with_panel {
    let (command, file_panel) = @fileeditor.panel_toggle_cmds(
      dispatch.map(msg => FileEditor(msg)),
      model.file_panel,
      file_ctx(model),
      opening=model.right_panel_open,
    )
    (command, { ..model, file_panel, })
  } else {
    (@cmd.none, model)
  }
  // Codex owns its Git popover flag, while the shell owns screen selection.
  // Leaving Codex closes the surface here so returning later cannot reopen a
  // popover for a task that is no longer the visible conversation.
  let model = if !(model.screen is Codex) && model.codex.git_details_open() {
    { ..model, codex: model.codex.with_git_details_closed(), }
  } else {
    model
  }
  let model = if model.cloud.epoch != previous.cloud.epoch {
    { ..model, cloud_connectors: @connectors.State::empty(), }
  } else {
    model
  }
  let ctx = file_ctx(model)
  let owns_panel = model.file_panel.owner == Some(ctx.owner)
  let source : (@github.GithubHost, String)? = match ctx.owner {
    Host(owner) =>
      ctx.placement
      .bind(placement => placement.checkout_root())
      .map(root => (@github.Desktop(owner.channel), root.path))
    Cloud(account~, session~) =>
      ctx.cloud_files.map(files => {
        (@github.Cloud(account~, session~, token=files.token), "/")
      })
  }
  let checkout = source.map(source => {
    let (host, cwd) = source
    let previous = model.github.scope.filter(scope => {
      scope.host == host && scope.cwd == cwd
    })
    @github.CheckoutScope::{
      host,
      cwd,
      head: if owns_panel {
        model.file_panel.git_actual_head
      } else {
        previous.bind(scope => scope.head)
      },
      branch: match (owns_panel, model.file_panel.git_graph) {
        (true, GitGraphReady(snapshot~, ..)) => snapshot.branch
        _ => previous.bind(scope => scope.branch)
      },
    }
  })
  let github_visible = model.file_panel_visible() &&
    (match ctx.owner {
      Cloud(..) => ctx.cloud_files is Some(_)
      Host(owner) =>
        model.devices.any(dev => {
          dev.channel == owner.channel &&
          dev.bridge is Connected &&
          dev.reconnect_failures == 0
        })
    })
  let (github_cmd, github) = @github.reconcile(
    dispatch.map(msg => Github(msg)),
    model.github,
    checkout,
    github_visible && model.dock_state().active is Some(Github),
    review_active=github_visible &&
      ctx.panel_open &&
      ctx.active_history_diff is None &&
      ctx.active_file
      .bind(path => model.file_panel.docs.get(path))
      .bind(doc => doc.review)
      is Some(_),
    review_busy=model.file_panel.github_review.busy &&
      model.file_panel.github_review.checkout == checkout,
  )
  let (cloud_git_cmd, model) = refresh_cloud_git(
    dispatch,
    { ..model, github, },
    previous,
    checkout,
  )
  let (model, panel_cmd) = sync_file_panel(dispatch, model)
  let model = {
    ..model,
    pending_review_context: model.pending_review_context.filter(pending => {
      pending.is_current(model)
    }),
  }
  // The launcher menu belongs to one dock owner. Conversation changes are
  // already explicit root transitions, so close it here instead of observing a
  // rendered owner marker through the DOM.
  let model = if model.right_panel_menu_open &&
    model.dock_owner() != previous.dock_owner() {
    { ..model, right_panel_menu_open: false, }
  } else {
    model
  }
  // The changes card reads attachments when the overview comes on screen
  // or switches to another conversation.
  let (overview_cmd, model) = match model.overview_conversation() {
    Some(conversation) if previous.overview_conversation() != Some(conversation) => {
      let (changes_cmd, changes) = @session_changes.update(
        dispatch.map(msg => Changes(msg)),
        Opened(conversation),
        model.changes,
        account?=model.account,
      )
      (changes_cmd, { ..model, changes, })
    }
    _ => (@cmd.none, model)
  }
  // Terminal input changes are reconciled as part of the root transition.
  // Host transport installation is declared separately by the root
  // subscriptions, so terminal reconciliation owns only terminal state.
  let terminal_emit = dispatch.map(msg => Terminal(msg))
  let terminal_input = model.terminal_input()
  let (terminal, terminal_cmd) = model.terminal.reconcile(
    terminal_emit, terminal_input,
  )
  let model = { ..model, terminal, }
  let owner = model.jobs_owner()
  let connected = match owner {
    Some(Cloud(_, connection)) => connection is Some(_)
    Some(Host(channel, _)) =>
      model.devices.any(dev => {
        dev.channel == channel &&
        dev.bridge is Connected &&
        dev.reconnect_failures == 0
      })
    None => false
  }
  // The Jobs panel reads the listing and the selected job's output; the
  // overview's background tasks card reads only the listing. Both describe
  // the conversation on screen, which is the jobs owner's.
  let watch : @jobs.Watch = if !connected {
    Unwatched
  } else if model.file_panel_visible() &&
    model.dock_state().active is Some(Jobs) {
    Panel
  } else if model.overview_conversation() is Some(_) {
    Summary
  } else {
    Unwatched
  }
  let (jobs_cmd, jobs) = @jobs.reconcile(
    dispatch.map(msg => Jobs(msg)),
    model.jobs,
    owner,
    watch,
  )
  let model = { ..model, jobs, }
  let (preview, reloads) = model.preview.take_file_reloads()
  let model = { ..model, preview, }
  let preview_cmd = @cmd.batch(
    reloads.filter_map(id => {
      @preview.page(preview, id)
      .bind(page => page.url)
      .map(url => {
        browser_op(dispatch, @commands.browser_reload, { id, }, quiet=false, on_error=message => {
          Preview(@preview.ReloadFailed(id~, url~, message~))
        })
      })
    }),
  )
  let (annotation_cmd, model) = reconcile_browser_annotation(dispatch, model)
  let (model, browser_cmd) = sync_browser_view(dispatch, model)
  (
    @cmd.batch([
      cmd,
      navigation_cmd,
      preferences_cmd,
      notification_badge_cmd,
      sidebar_mode_cmd,
      quick_open_cmd,
      panel_visibility_cmd,
      panel_cmd,
      if previous.editor_feedback_enabled() != model.editor_feedback_enabled() {
        @fileeditor.sync_feedback_permission(file_ctx(model))
      } else {
        @cmd.none
      },
      terminal_cmd,
      jobs_cmd,
      overview_cmd,
      cloud_git_cmd,
      github_cmd,
      browser_cmd,
      preview_cmd,
      annotation_cmd,
      if msg is Dock(TabClosed(_)) {
        focus_dock_after_render()
      } else {
        @cmd.none
      },
      sync_dock_visibility(
        model.dock_state().active != previous.dock_state().active ||
        model.dock_state().tabs != previous.dock_state().tabs ||
        model.dock_owner() != previous.dock_owner() ||
        panel_visibility_changed ||
        preview_file_opened ||
        msg.opens_file_before_panel_reconciliation(model) ||
        msg is Dock(TabActivated(_)),
      ),
    ]),
    model,
  )
}

///|
/// Host file selections first ask the host to classify the path, so only the
/// resolved editor reply opens a document during this transition. A Cloud
/// Quick Open pick names an indexed file and opens it synchronously.
fn Msg::opens_file_before_panel_reconciliation(
  self : Msg,
  model : Model,
) -> Bool {
  self is OpenPathResolved(_, Editor(_)) ||
  (model.cloud_selected() && self is QuickOpen(@quick_open.Pick(_)))
}

///|
fn close_dock_tabs(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  selection : @dock.CloseSelection,
) -> (@cmd.Cmd, Model) {
  let tabs = @dock.tabs_to_close(model.dock_state(), selection)
  guard !tabs.is_empty() else { return (@cmd.none, model) }
  let active = model.dock_state().active
  let commands : Array[@cmd.Cmd] = []
  let mut next = model
  // Close background tabs first so the active tab does not promote and mount
  // another tab that this same action is about to close. Routing every close
  // through the ordinary transition preserves document and browser teardown.
  for tab in tabs {
    if Some(tab) != active {
      let (command, updated) = update_msg(dispatch, Dock(TabClosed(tab)), next)
      commands.push(command)
      next = updated
    }
  }
  if active is Some(tab) && tabs.contains(tab) {
    let (command, updated) = update_msg(dispatch, Dock(TabClosed(tab)), next)
    commands.push(command)
    next = updated
  }
  // The menu disappears before its command runs. Keep subsequent keyboard
  // actions in the dock rather than leaving focus on the document body.
  commands.push(focus_dock_after_render())
  (
    @cmd.batch(commands),
    {
      ..next,
      right_panel_open: true,
      right_panel_menu_open: false,
      // Closing the final tab resets the panel in the ordinary close path.
      // Bulk close keeps the launcher open, so retain the user's chosen size.
      right_panel_expanded: model.right_panel_expanded,
    },
  )
}

///|
/// Hand a Codex composer action the shell does not own to the Codex package.
fn codex_composer_action(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  action : @composer.Action,
) -> (@cmd.Cmd, Model) {
  let channel = model.focused
  let (command, codex) = @codex.update(
    locale=model.locale,
    dispatch.map(next => Codex(channel~, next)),
    @codex.Msg::composer_action(action),
    model.codex,
    channel,
    url => open_external_link(dispatch, url),
  )
  (command, model.with_codex(codex))
}

///|
/// Take Codex's next state. The shell owns its approval menu's open state,
/// so the menu closes here once the mode can no longer change — a turn
/// started, from this page or another client — rather than staying open
/// behind a disabled trigger.
fn Model::with_codex(self : Model, codex : @codex.State) -> Model {
  let select_menu = if self.select_menu is Some(CodexPermissionMenu) &&
    !codex.can_choose_permission() {
    None
  } else {
    self.select_menu
  }
  { ..self, codex, select_menu, }
}

///|
fn update_msg(
  dispatch : @cmd.Emit[Msg],
  msg : Msg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  if ssh_open_target(msg, model) is Some(pending) {
    let (focus, model) = focus_channel(dispatch, model, Remote(pending.host))
    let (connect, model) = update_ssh(dispatch, Connect(pending.host), {
      ..model,
      screen: Chat,
      ssh_ui: { ..model.ssh_ui, pending_open: Some(pending), },
    })
    return (@cmd.batch([focus, connect]), model)
  }
  match msg {
    CustomModel(sub) => model.update_custom_model(dispatch, sub)
    Init => {
      // Both pages boot the same console; they differ only in where its
      // device comes from. A browser console asks the relay who is signed
      // in, and its connection and session rotation wait for the first
      // roster (`apply_roster`) because there is no channel to install before
      // sign-in. The desktop window owns its host outright, so its device is
      // already in place and it rotates the session at once. Component
      // subscriptions own their transcript and terminal DOM lifetimes.
      let device = if model.is_desktop {
        rotate_session(dispatch, model.focused, model.navigation.revision)
      } else if model.console.page_device == Some("host") {
        fetch_console_me(dispatch)
      } else {
        @cmd.none
      }
      // The sign-in page lists the relay's apps before anyone signs in.
      let (downloads_fetch, downloads) = if model.show_app_downloads() {
        @downloads.Model::load(fetch_downloads(dispatch))
      } else {
        (@cmd.none, model.downloads)
      }
      (
        @cmd.batch([
          downloads_fetch,
          fetch_account(
            dispatch,
            model.is_desktop,
            model.account_epoch,
            local_console=model.is_local_console(),
          ),
          @cmd.custom_cmd(_ => @cloud.discard_legacy_credential()),
          device,
          load_saved_settings(is_desktop=model.is_desktop, dispatch),
          watch_color_scheme(dispatch, model.is_desktop),
          request_sidebar_resize_mount(),
          measure_scrollbar_lane(),
        ]),
        { ..model, downloads, },
      )
    }
    DeleteCloudSession(account~, session~) => {
      guard model.cloud.user_id == Some(account) &&
        model.cloud.can_delete(session) &&
        model.cloud.sessions.iter().find_first(item => item.id == session)
        is Some(item) else {
        return (@cmd.none, model)
      }
      (
        @dialog.show("delete-chat-dialog"),
        {
          ..model,
          delete_confirm: Open(
            CloudDelete(
              account~,
              session~,
              title=item.title.unwrap_or(shell_text(model.locale, NewChatLabel)),
            ),
          ),
          delete_pending: None,
        },
      )
    }
    CloudAction(message) => update_cloud(dispatch, message, model)
    OpenCloudConversation(account~, session~) => {
      guard model.cloud.user_id == Some(account) &&
        !model.cloud.retired.contains(session) else {
        return (@cmd.none, model)
      }
      let (command, next) = update_cloud(dispatch, @cloud.Open(session), {
        ..model,
        screen: Chat,
        selected_conversation: Some(CloudSelection(account~, session~)),
        api_setup_open: false,
        loading_conversation: None,
        pending_project_adoption: None,
        project_picker: None,
        sidebar_mode: @sidebar.ChatMode,
        select_menu: None,
        sidebar_open: model.sidebar_open && !model.narrow,
      })
      (
        @cmd.batch([
          @dialog.close("project-picker-dialog"),
          @dialog.close("api-setup-dialog"),
          command,
        ]),
        next,
      )
    }
    Console(SignOutClicked) => sign_out_account(dispatch, model)
    Console(SignOutDone(token~)) => {
      guard token == model.account.map(account => account.token) else {
        return (@cmd.none, model)
      }
      expire_account(dispatch, model)
    }
    Console(msg) => update_console_msg(dispatch, msg, model)
    LanguageLoaded(preference, languages) => {
      let language = preference.unwrap_or(@i18n.Preference::System)
      let locale = language.resolve(languages)
      (
        apply_language(is_desktop=model.is_desktop, dispatch, locale),
        { ..model, display: { ..model.display, language, }, locale, },
      )
    }
    LanguageChanged(value, languages) => {
      guard @i18n.Preference::parse(value) is Some(language) else {
        return (@cmd.none, model)
      }
      let locale = language.resolve(languages)
      (
        @cmd.batch([
          apply_language(is_desktop=model.is_desktop, dispatch, locale),
          save_language(is_desktop=model.is_desktop, language, dispatch),
        ]),
        {
          ..model,
          display: { ..model.display, language, },
          locale,
          select_menu: None,
        },
      )
    }
    LanguageStorageFailed(message) =>
      // Report the failure without discarding the working in-memory choice.
      model.notify_notice(dispatch, LanguageStorageFailure(message))
    SystemLanguagesChanged(languages) => {
      let locale = model.display.language.resolve(languages)
      (
        apply_language(is_desktop=model.is_desktop, dispatch, locale),
        { ..model, locale, },
      )
    }
    WorkSidebarLayoutLoaded(layout) =>
      (
        @cmd.none,
        { ..model, display: { ..model.display, work_sidebar_layout: layout, }, },
      )
    CloudFollowupLoaded(value) => {
      guard !model.has_host() && value is Some(value) else {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        { ..model, cloud_followup_behavior: FollowupBehavior::parse(value), },
      )
    }
    SettingsLoaded(
      notification_corner~,
      tree_layout~,
      theme~,
      font_size~,
      fps_overlay_enabled~,
      minimal_transcript~,
      model=stored,
      conversation_approvals~,
      agent~,
      codex_model~,
      codex_effort~,
      openseek_effort~,
      glm_effort~,
    ) => {
      let theme = theme
        .map(value => Theme::parse(value, model.display.theme))
        .unwrap_or(model.display.theme)
      let app_font_size = match font_size.bind(AppFontSize::parse) {
        Some(size) => Some(size)
        None => model.display.app_font_size
      }
      // Startup runs before any conversation exists, so adopting the stored
      // tiers here is enough — every conversation minted afterwards reads
      // them.
      let default_model = stored
        .bind(value => parse_engine_model(value))
        .unwrap_or(model.default_model)
      let default_agent = agent
        .bind(AgentChoice::parse)
        .unwrap_or(model.default_agent)
      let openseek_reasoning = openseek_effort
        .bind(@protocol.Thinking::parse)
        .unwrap_or(model.openseek_reasoning)
      let glm_reasoning = glm_effort
        .bind(@protocol.Thinking::parse)
        .unwrap_or(model.glm_reasoning)
      // The stored Codex pick seeds Codex's own selection state. When the
      // catalog arrives, `with_models` keeps this id if it is still listed
      // and otherwise falls back to the catalog default — exactly the
      // semantics a stale stored preference should have.
      let (codex_cmd, codex) = if codex_model is Some(codex_model) &&
        !codex_model.is_blank() {
        @codex.update(
          locale=model.locale,
          dispatch.map(msg => Codex(channel=model.focused, msg)),
          @codex.Msg::model_changed(codex_model.trim().to_owned()),
          model.codex,
          model.focused,
          url => open_external_link(dispatch, url),
        )
      } else {
        (@cmd.none, model.codex)
      }
      let (codex_effort_cmd, codex) = if codex_effort is Some(codex_effort) &&
        !codex_effort.is_blank() {
        @codex.update(
          locale=model.locale,
          dispatch.map(msg => Codex(channel=model.focused, msg)),
          @codex.Msg::effort_changed(codex_effort.trim().to_owned()),
          codex,
          model.focused,
          url => open_external_link(dispatch, url),
        )
      } else {
        (@cmd.none, codex)
      }
      let next = {
        ..model,
        display: {
          ..model.display,
          notification_corner: notification_corner
          .map(NotificationCorner::parse)
          .unwrap_or(model.display.notification_corner),
          tree_layout: tree_layout
          .map(@fileeditor.TreeLayout::parse)
          .unwrap_or(model.display.tree_layout),
          theme,
          app_font_size,
          minimal_transcript,
        },
        fps_overlay_enabled,
        default_model,
        default_agent,
        conversation_approval_modes: conversation_approvals
        .map(parse_conversation_approvals)
        .unwrap_or([]),
        openseek_reasoning,
        glm_reasoning,
        codex,
      }
      // The localStorage read and the host settings request start together.
      // If the host won that race, reconcile the just-loaded model preference
      // now; otherwise `HostSettingsLoaded` performs the same fold later.
      let next = next.align_new_chats_with_provider(next.focused)
      (
        @cmd.batch([
          theme.apply(model.system_dark),
          apply_app_font_size(app_font_size),
          codex_cmd,
          codex_effort_cmd,
        ]),
        next,
      )
    }
    // The host's settings, from the bridge-time `settings.get` or a peer's
    // edit broadcast. Revisions order concurrent clients and RPC replies;
    // while this page has optimistic writes, keep only the newest status and
    // apply it once the last write settles.
    CodexComposerAction(action) =>
      match action {
        @composer.DraftSubmitted(..) if model.codex_project_adoption_pending() =>
          // The new project owns this draft as soon as Add is confirmed.
          // Do not start a thread in its old cwd while the registry settles.
          (@cmd.none, model)
        @composer.ModelMenuToggled(identity~) => {
          guard model.screen is Codex &&
            model.codex.accepts_composer_identity(identity, model.focused) else {
            return (@cmd.none, model)
          }
          update_msg(dispatch, ToggleSelectMenu(CodexModelMenu), model)
        }
        @composer.ReasoningMenuToggled(identity~) => {
          guard model.screen is Codex &&
            model.codex.accepts_composer_identity(identity, model.focused) else {
            return (@cmd.none, model)
          }
          update_msg(dispatch, ToggleSelectMenu(CodexReasoningMenu), model)
        }
        @composer.SelectMenuDismissed(identity~) => {
          guard model.screen is Codex &&
            model.codex.accepts_composer_identity(identity, model.focused) else {
            return (@cmd.none, model)
          }
          update_msg(dispatch, CloseSelectMenu, model)
        }
        @composer.ModelSelected(identity~, value~, draft~) => {
          guard model.screen is Codex &&
            model.codex.accepts_composer_identity(identity, model.focused) else {
            return (@cmd.none, model)
          }
          update_msg(dispatch, ModelPicked(value, draft~), model)
        }
        @composer.ReasoningSelected(identity~, value~) => {
          guard model.screen is Codex &&
            model.codex.accepts_composer_identity(identity, model.focused) else {
            return (@cmd.none, model)
          }
          update_msg(dispatch, CodexEffortPicked(value), model)
        }
        @composer.PermissionMenuToggled(identity~) => {
          guard model.screen is Codex &&
            model.codex.accepts_composer_identity(identity, model.focused) &&
            model.codex.can_open_permission_menu() else {
            return (@cmd.none, model)
          }
          update_msg(dispatch, ToggleSelectMenu(CodexPermissionMenu), model)
        }
        @composer.PermissionMenuDismissed(identity~) => {
          guard model.screen is Codex &&
            model.codex.accepts_composer_identity(identity, model.focused) else {
            return (@cmd.none, model)
          }
          update_msg(dispatch, CloseSelectMenu, model)
        }
        @composer.PermissionSelected(identity~, ..) => {
          guard model.screen is Codex &&
            model.codex.accepts_composer_identity(identity, model.focused) else {
            return (@cmd.none, model)
          }
          // The menu closes with the choice; Codex applies it, or asks to
          // confirm Full access first.
          let (_, closed) = update_msg(dispatch, CloseSelectMenu, model)
          codex_composer_action(dispatch, closed, action)
        }
        @composer.ReviewChangesOpened(identity~, selection~) => {
          guard model.screen is Codex &&
            model.codex.accepts_composer_identity(identity, model.focused) else {
            return (@cmd.none, model)
          }
          open_review_context(dispatch, model, selection)
        }
        @composer.MentionOpened(identity~, mention~) => {
          guard model.screen is Codex &&
            model.codex.accepts_composer_identity(identity, model.focused) else {
            return (@cmd.none, model)
          }
          if mention.ref_ is @mention_context.SemanticSearch(_) {
            return open_semantic_selection(dispatch, model)
          }
          guard @mention_context.target(mention.ref_) is Some(target) else {
            return (@cmd.none, model)
          }
          let range = if mention.range is Some(_) {
            mention.range
          } else {
            target.range
          }
          request_open_path(
            dispatch,
            model,
            target.file,
            range,
            annotation?=target.annotation,
          )
        }
        @composer.FileIndexEnsured(identity~) => {
          guard model.screen is Codex &&
            model.codex.accepts_composer_identity(identity, model.focused) else {
            return (@cmd.none, model)
          }
          update_msg(dispatch, FileEditor(@fileeditor.EnsureFileIndex), model)
        }
        _ => codex_composer_action(dispatch, model, action)
      }
    ComposerAction(@composer.FeedbackSignIn(identity~, draft~, held~)) => {
      guard model.accepts_composer_action(identity) &&
        !model.account_controls.connecting else {
        return (@cmd.none, model)
      }
      if !model.is_desktop {
        let saved : Json = {
          "owner": identity.owner.key(),
          "draft": draft,
          "held": match held {
            Some(command) => Json::string(command)
            None => Json::null()
          },
        }
        guard remember_feedback_login(saved.stringify()) else {
          return model.notify_error(
            dispatch, "Could not save the feedback draft for sign-in.",
          )
        }
      }
      begin_account_login(
        dispatch,
        model,
        rejected_token?=if model.is_desktop &&
          identity.owner is @interop.Host(_) {
          // The local publisher already expired the rejected host credential.
          None
        } else {
          model.account.map(account => account.token)
        },
      )
    }
    ComposerAction(@composer.FeedbackSubmitted(identity~, request~, message~)) =>
      model.submit_feedback(dispatch, identity, request, message)
    ComposerAction(action) => {
      if action is @composer.CommandResultRecovered(identity~) {
        return recover_command_result(model, identity)
      }
      if action
        is @composer.CommandResultSubmitted(identity~, id~, text~, choice~) {
        return submit_command_result(
          dispatch, model, identity, id, text, choice,
        )
      }
      if action.identity().owner is @interop.Cloud(..) {
        guard model.accepts_composer_action(action.identity()) else {
          return (@cmd.none, model)
        }
        let selected = model.cloud_identity() == Some(action.identity().owner) ||
          model.cloud_draft_identity() == Some(action.identity().owner)
        match action {
          @composer.GitDetailsToggled(..) if selected =>
            return update_msg(dispatch, ToggleGitDetails, model)
          @composer.ContextContinueRequested(identity~) => {
            guard selected &&
              model.cloud_display_status() is Some(Finished(ContextYield)) &&
              model.cloud_conversation() is Some({ queue_edit: None, .. }) else {
              return (@cmd.none, model)
            }
            return update_cloud(
              dispatch,
              @cloud.Submit(identity.owner, {
                task: shell_text(model.locale, ContinuePrompt),
                mentions: [],
                images: [],
              }),
              model,
            )
          }
          @composer.ShellCommandSubmitted(identity~, command~) =>
            return submit_cloud_shell(dispatch, model, identity.owner, command)
          @composer.ShellTerminalRequested(identity~, index~) => {
            guard model.cloud.conversations.get(identity.owner.session())
              is Some(conv) &&
              conv.shell_commands.get(index) is Some(pending) else {
              return (@cmd.none, model)
            }
            return update_msg(
              dispatch,
              Terminal(@terminal.RevealCommand(shell=pending.id)),
              model,
            )
          }
          @composer.StopRequested(identity~)
          | @composer.ApprovalAnswered(identity~, ..)
          | @composer.FollowupSubmitted(identity~, ..)
          | @composer.QueuedInputEditRequested(identity~, ..)
          | @composer.QueuedInputSteerRequested(identity~, ..)
          | @composer.QueuedInputDeleteRequested(identity~, ..)
          | @composer.SlashCommand(identity~, ..)
          | @composer.GoalEditStarted(identity~)
          | @composer.GoalCancelled(identity~)
          | @composer.GoalCleared(identity~)
          | @composer.GoalSubmitted(identity~, ..) =>
            return update_cloud(
              dispatch,
              @cloud.ControlAction(identity.owner, action),
              model,
            )
          @composer.DraftSubmitted(identity~, draft~) =>
            return update_cloud(
              dispatch,
              @cloud.Submit(identity.owner, draft),
              model,
            )
          @composer.DraftAttachmentsSubmitted(identity~, draft~, attachments~) =>
            return update_cloud(
              dispatch,
              @cloud.SubmitAttachments(identity.owner, draft, attachments),
              model,
            )
          @composer.MentionOpened(identity~, mention~) => {
            if mention.ref_ is @mention_context.SemanticSearch(_) &&
              model.cloud_identity() == Some(identity.owner) {
              return open_semantic_selection(dispatch, model)
            }
            guard mention.ref_
              is (File(..) | Annotation(side=WorkingRevision, ..)) &&
              @mention_context.target(mention.ref_) is Some(target) else {
              return (@cmd.none, model)
            }
            return open_cloud_file(
              dispatch,
              model,
              identity.owner,
              target.file,
              match mention.range {
                Some(_) => mention.range
                None => target.range
              },
              annotation?=target.annotation,
            )
          }
          @composer.ReviewContextChanged(identity~, selections~) => {
            guard model.cloud_identity() == Some(identity.owner) &&
              model.file_panel.owner == Some(identity.owner) else {
              return (@cmd.none, model)
            }
            return (
              @cmd.none,
              {
                ..model,
                file_panel: { ..model.file_panel, review_context: selections, },
              },
            )
          }
          @composer.ReviewChangesOpened(identity~, selection~) => {
            guard model.cloud_identity() == Some(identity.owner) else {
              return (@cmd.none, model)
            }
            return open_review_context(dispatch, model, selection)
          }
          @composer.FileIndexEnsured(identity~) => {
            guard model.cloud_identity() == Some(identity.owner) else {
              return (@cmd.none, model)
            }
            return update_msg(
              dispatch,
              FileEditor(@fileeditor.EnsureFileIndex),
              model,
            )
          }
          // All three options share the draft and server-save lifecycle.
          @composer.ApprovalMenuToggled(identity~)
          | @composer.ModelMenuToggled(identity~)
          | @composer.ReasoningMenuToggled(identity~) => {
            guard model.screen is Chat &&
              selected &&
              model.cloud.can_choose_settings(identity.owner.session()) else {
              return (@cmd.none, model)
            }
            return update_msg(
              dispatch,
              ToggleSelectMenu(
                match action {
                  @composer.ModelMenuToggled(..) => OpenSeekModelMenu
                  @composer.ReasoningMenuToggled(..) => OpenSeekReasoningMenu
                  _ => OpenSeekApprovalMenu
                },
              ),
              model,
            )
          }
          @composer.SelectMenuDismissed(..) => {
            guard selected else { return (@cmd.none, model) }
            return update_msg(dispatch, CloseSelectMenu, model)
          }
          @composer.ApprovalSelected(identity~, ..)
          | @composer.ModelSelected(identity~, ..)
          | @composer.ReasoningSelected(identity~, ..) => {
            guard selected &&
              identity.owner is @interop.Cloud(account~, session~) else {
              return (@cmd.none, model)
            }
            let edit = match action {
              @composer.ApprovalSelected(mode~, ..) =>
                @cloud.SetApproval(mode.wire())
              @composer.ModelSelected(value~, ..) => {
                guard ModelChoice::parse(value)
                  is Some(OpenSeekModel(Deepseek(engine_model))) else {
                  return (@cmd.none, model)
                }
                @cloud.SetModel(engine_model)
              }
              @composer.ReasoningSelected(value~, ..) => {
                guard @protocol.Thinking::parse(value) is Some(thinking) else {
                  return (@cmd.none, model)
                }
                @cloud.SetThinking(thinking)
              }
              _ => return (@cmd.none, model)
            }
            let (close, closed) = update_msg(dispatch, CloseSelectMenu, model)
            let (save, next) = update_cloud(
              dispatch,
              @cloud.Edit(account~, session~, edit~),
              closed,
            )
            return (@cmd.batch([close, save]), next)
          }
          _ => return (@cmd.none, model)
        }
      }
      match action {
        @composer.FeedbackSignIn(..)
        | @composer.FeedbackSubmitted(..)
        | @composer.DraftAttachmentsSubmitted(..)
        | @composer.CommandResultSubmitted(..)
        | @composer.CommandResultRecovered(..)
        | @composer.ReviewContextChanged(..) => (@cmd.none, model)
        @composer.ModelMenuToggled(..)
        | @composer.ReasoningMenuToggled(..)
        | @composer.SelectMenuDismissed(..)
        | @composer.ModelSelected(..)
        | @composer.ReasoningSelected(..)
        | @composer.ApprovalAnswered(..)
        | @composer.CodexRequestToggled(..)
        | @composer.CodexRequestAnswerChanged(..)
        | @composer.CodexQuestionChanged(..)
        | @composer.CodexRequestResponded(..)
        | @composer.PermissionMenuToggled(..)
        | @composer.PermissionMenuDismissed(..)
        | @composer.PermissionSelected(..)
        | @composer.GitDetailsToggled(..)
        | @composer.WorktreeModeToggled(..)
        | @composer.ApprovalMenuToggled(..)
        | @composer.ApprovalSelected(..)
        | @composer.ApiSetupRequested(..)
        | @composer.MoonBit365PrivacySettingsRequested(..)
        | @composer.MoonBit365PrivacyDismissed(..)
        | @composer.QueuedInputEditRequested(..)
        | @composer.QueuedInputSteerRequested(..)
        | @composer.QueuedInputDeleteRequested(..)
        | @composer.WorktreePlacementRetried(..)
        | @composer.MissingWorktreeRebuildRequested(..)
        | @composer.MissingWorktreeArchiveRequested(..)
        | @composer.ContextContinueRequested(..) => {
          let identity = action.identity()
          guard model.screen is Chat &&
            model.conversation_for_composer_action(identity) is Some(conv) &&
            conv.device == model.focused &&
            conv.session_id == model.active_session else {
            return (@cmd.none, model)
          }
          match action {
            // Continuing after a context yield is an ordinary submission of a
            // prompt the composer wrote, so it takes the same path the Send
            // button does rather than a second way to start a turn.
            @composer.ContextContinueRequested(identity~) =>
              update_msg(
                dispatch,
                ComposerAction(
                  @composer.DraftSubmitted(identity~, draft={
                    task: shell_text(model.locale, ContinuePrompt),
                    mentions: [],
                    images: [],
                  }),
                ),
                model,
              )
            @composer.ModelMenuToggled(..) =>
              update_msg(dispatch, ToggleSelectMenu(OpenSeekModelMenu), model)
            @composer.ReasoningMenuToggled(..) =>
              update_msg(
                dispatch,
                ToggleSelectMenu(OpenSeekReasoningMenu),
                model,
              )
            @composer.SelectMenuDismissed(..) =>
              update_msg(dispatch, CloseSelectMenu, model)
            @composer.ModelSelected(value~, draft~, ..) =>
              update_msg(dispatch, ModelPicked(value, draft~), model)
            @composer.ReasoningSelected(value~, ..) =>
              update_msg(dispatch, OpenSeekEffortPicked(value), model)
            @composer.ApprovalAnswered(allow~, ..) =>
              update_msg(dispatch, ApprovalAnswered(allow~), model)
            @composer.GitDetailsToggled(..) =>
              update_msg(dispatch, ToggleGitDetails, model)
            @composer.WorktreeModeToggled(..) =>
              update_msg(dispatch, ToggleWorktreeMode, model)
            @composer.ApiSetupRequested(..) =>
              update_msg(
                dispatch,
                if conv.prompt_ready() {
                  OpenApiSetup
                } else {
                  OpenSettingsAt(Engine)
                },
                model,
              )
            @composer.MoonBit365PrivacySettingsRequested(..) =>
              update_msg(dispatch, OpenSettingsAt(Engine), model)
            @composer.MoonBit365PrivacyDismissed(..) =>
              (
                save_moonbit365_privacy_notice_dismissed(),
                { ..model, moonbit365_privacy_notice: Dismissed, },
              )
            @composer.QueuedInputEditRequested(id~, ..) => {
              // The composer is frozen while a large semantic selection is
              // written for a submitted draft; loading a queued message over
              // that draft would lose it and retarget the send.
              guard conv.run is Open(stage~, ..) &&
                !(stage is Cancelling) &&
                conv.pending_semantic_submission is None &&
                !conv.saving_queue_edit() &&
                conv.queued_inputs.search_by(item => item.id == id)
                is Some(index) else {
                return (@cmd.none, model)
              }
              let item = conv.queued_inputs[index]
              (
                @cmd.none,
                model.replace_conversation({
                  ..conv,
                  task: editable_text(item.content),
                  images: item.images,
                  mentions: [],
                  composer_draft_present: true,
                  queue_edit: Some(Editing(id~)),
                }),
              )
            }
            @composer.QueuedInputSteerRequested(id~, ..) => {
              guard conv.run is Open(run_id~, stage~) &&
                !(stage is Cancelling) &&
                !conv.saving_queue_edit() else {
                return (@cmd.none, model)
              }
              guard conv.queued_inputs.search_by(item => item.id == id)
                is Some(index) &&
                !conv.pending_steers.any(input => input.submission_id == id) else {
                return (@cmd.none, model)
              }
              let item = conv.queued_inputs[index]
              let conv = conv.enqueue_steer(
                id,
                Some(run_id),
                item.content,
                editable_text(item.content),
                [],
                FollowupSteer,
                images=item.images,
              )
              (
                queue_openseek(
                  locale=model.locale,
                  dispatch,
                  conv.device,
                  conv.session_id,
                  @protocol.QueueSteer(id~),
                  run_id,
                ),
                model.replace_conversation(conv),
              )
            }
            @composer.QueuedInputDeleteRequested(id~, ..) => {
              guard conv.run is Open(run_id~, stage~) &&
                !(stage is Cancelling) &&
                !conv.saving_queue_edit() else {
                return (@cmd.none, model)
              }
              let editing = conv.queue_edit is Some(edit) && edit.id() == id
              // The edit being prepared for sending still targets this row.
              if editing && conv.pending_semantic_submission is Some(_) {
                return (@cmd.none, model)
              }
              (
                queue_openseek(
                  locale=model.locale,
                  dispatch,
                  conv.device,
                  conv.session_id,
                  @protocol.QueueWithdraw(id~),
                  run_id,
                ),
                if editing {
                  model.replace_conversation({
                    ..conv,
                    task: "",
                    images: [],
                    mentions: [],
                    composer_draft_present: false,
                    queue_edit: None,
                  })
                } else {
                  model
                },
              )
            }
            @composer.WorktreePlacementRetried(..) =>
              update_msg(dispatch, RetryWorktreePlacement, model)
            @composer.MissingWorktreeRebuildRequested(..) =>
              update_msg(dispatch, RepairWorktree, model)
            @composer.MissingWorktreeArchiveRequested(..) =>
              update_msg(
                dispatch,
                ArchiveSession(conv.device, conv.session_id),
                model,
              )
            // A running turn keeps the policy its engine started with; the
            // menu is locked meanwhile, so a late click changes nothing.
            @composer.ApprovalMenuToggled(..) =>
              if conv.is_running() {
                (@cmd.none, model)
              } else {
                update_msg(
                  dispatch,
                  ToggleSelectMenu(OpenSeekApprovalMenu),
                  model,
                )
              }
            @composer.ApprovalSelected(mode=approval, ..) => {
              let (_, closed) = update_msg(dispatch, CloseSelectMenu, model)
              guard !conv.is_running() else { return (@cmd.none, closed) }
              // The next start, compaction, or goal carries the choice, and
              // the host gives the conversation a new engine when it differs.
              (
                save_conversation_approval(
                  conversation_storage_key(conv.device, conv.session_id),
                  approval,
                ),
                closed.with_approval(conv.device, conv.session_id, approval),
              )
            }
            @composer.PermissionMenuToggled(..)
            | @composer.PermissionMenuDismissed(..)
            | @composer.PermissionSelected(..)
            | @composer.CodexRequestToggled(..)
            | @composer.CodexRequestAnswerChanged(..)
            | @composer.CodexQuestionChanged(..)
            | @composer.CodexRequestResponded(..) => (@cmd.none, model)
            _ => (@cmd.none, model)
          }
        }
        @composer.DraftSubmitted(identity~, draft~)
        | @composer.FollowupSubmitted(identity~, draft~, ..) => {
          guard model.conversation_for_composer_action(identity) is Some(conv) else {
            return (@cmd.none, model)
          }
          // The root model may already be preparing a large semantic snapshot
          // while the component still holds its previous local draft. Ignore
          // duplicate submit events until that preparation settles.
          if conv.pending_semantic_submission is Some(_) ||
            conv.saving_queue_edit() {
            return (@cmd.none, model)
          }
          let original_focus = model.focused
          let original_session = model.active_session
          // `Send` reads the selected conversation synchronously. Select the
          // action owner only for that update, then restore visible navigation
          // while retaining the targeted conversation's submission state.
          let target = {
            ..model.replace_conversation({
              ..conv,
              task: draft.task,
              images: draft.images,
              mentions: draft.mentions,
              composer_draft_present: true,
            }),
            focused: conv.device,
            active_session: conv.session_id,
          }
          let submit = match action {
            @composer.FollowupSubmitted(choice~, ..) => SendFollowup(choice)
            _ =>
              if original_focus == conv.device &&
                original_session == conv.session_id {
                Send
              } else {
                SendInBackground
              }
          }
          let (command, submitted) = update_msg(dispatch, submit, target)
          (
            command,
            {
              ..submitted,
              focused: original_focus,
              active_session: original_session,
            },
          )
        }
        @composer.DraftPresenceChanged(identity~, present~, cleared_source~) =>
          if model.conversation_for_composer_action(identity) is Some(conv) {
            let task = if !present &&
              cleared_source is Some(source) &&
              conv.task == source.task {
              ""
            } else {
              conv.task
            }
            let mentions = if !present &&
              cleared_source is Some(source) &&
              conv.mentions == source.mentions {
              []
            } else {
              conv.mentions
            }
            (
              @cmd.none,
              model.replace_conversation({
                ..conv,
                task,
                mentions,
                images: if !present &&
                  cleared_source is Some(source) &&
                  conv.images == source.images {
                  []
                } else {
                  conv.images
                },
                composer_draft_present: present,
              }),
            )
          } else {
            (@cmd.none, model)
          }
        @composer.ReviewChangesRemoved(identity~, selections~) => {
          guard model.conversation_for_composer_action(identity) is Some(conv) else {
            return (@cmd.none, model)
          }
          let mut draft : @composer.Draft = {
            task: conv.task,
            mentions: conv.mentions,
            images: conv.images,
          }
          for selection in selections {
            draft = draft.with_review_changes(selection, adding=false)
          }
          (
            @cmd.none,
            model.replace_conversation({ ..conv, mentions: draft.mentions, }),
          )
        }
        @composer.ReviewChangesOpened(identity~, selection~) => {
          guard model.conversation_for_composer_action(identity) is Some(_) else {
            return (@cmd.none, model)
          }
          open_review_context(dispatch, model, selection)
        }
        @composer.RootMentionRemoved(identity~, mention~) => {
          guard model.conversation_for_composer_action(identity) is Some(conv) else {
            return (@cmd.none, model)
          }
          (
            @cmd.none,
            model.replace_conversation({
              ..conv,
              mentions: conv.mentions.filter(existing => {
                existing.ref_ != mention.ref_
              }),
            }),
          )
        }
        @composer.ShellCommandSubmitted(identity~, command~) => {
          guard model.conversation_for_composer_action(identity) is Some(conv) else {
            return (@cmd.none, model)
          }
          submit_shell_command(dispatch, model, conv, command)
        }
        @composer.ShellTerminalRequested(identity~, index~) => {
          guard model.conversation_for_composer_action(identity) is Some(conv) &&
            conv.shell_commands.get(index) is Some(pending) else {
            return (@cmd.none, model)
          }
          update_msg(
            dispatch,
            Terminal(@terminal.RevealCommand(shell=pending.id)),
            model,
          )
        }
        @composer.SlashCommand(identity~, command~) => {
          guard model.conversation_for_composer_action(identity) is Some(conv) else {
            return (@cmd.none, model)
          }
          let (command, changed) = run_slash_command(
            dispatch,
            { ..model, focused: conv.device, active_session: conv.session_id, },
            command,
          )
          (
            command,
            {
              ..changed,
              focused: model.focused,
              active_session: model.active_session,
            },
          )
        }
        @composer.MentionOpened(identity~, mention~) => {
          guard model.conversation_for_composer_action(identity) is Some(conv) else {
            return (@cmd.none, model)
          }
          let selected = {
            ..model,
            focused: conv.device,
            active_session: conv.session_id,
          }
          let (command, opened) = if mention.ref_
            is @mention_context.SemanticSearch(_) {
            open_semantic_selection(dispatch, selected)
          } else {
            guard @mention_context.target(mention.ref_) is Some(target) else {
              return (@cmd.none, model)
            }
            let range = if mention.range is Some(_) {
              mention.range
            } else {
              target.range
            }
            request_open_path(
              dispatch,
              selected,
              target.file,
              range,
              annotation?=target.annotation,
              return_to?=model.active_checkout().map(active => active.owner),
            )
          }
          (
            command,
            {
              ..opened,
              focused: model.focused,
              active_session: model.active_session,
            },
          )
        }
        @composer.GoalCancelled(identity~) => {
          guard model.conversation_for_composer_action(identity) is Some(conv) else {
            return (@cmd.none, model)
          }
          apply_engine_action(dispatch, model, conv, @engine_session.CloseGoal)
        }
        @composer.GoalEditStarted(identity~) => {
          guard model.conversation_for_composer_action(identity) is Some(conv) else {
            return (@cmd.none, model)
          }
          let (command, changed) = update_msg(dispatch, OpenGoalEditor, {
            ..model,
            focused: conv.device,
            active_session: conv.session_id,
          })
          (
            command,
            {
              ..changed,
              focused: model.focused,
              active_session: model.active_session,
            },
          )
        }
        @composer.GoalCleared(identity~) => {
          guard model.conversation_for_composer_action(identity) is Some(conv) else {
            return (@cmd.none, model)
          }
          let (command, changed) = update_msg(dispatch, ClearGoal, {
            ..model,
            focused: conv.device,
            active_session: conv.session_id,
          })
          (
            command,
            {
              ..changed,
              focused: model.focused,
              active_session: model.active_session,
            },
          )
        }
        @composer.GoalSubmitted(identity~, draft~, prompt_present~) => {
          guard model.conversation_for_composer_action(identity) is Some(conv) else {
            return (@cmd.none, model)
          }
          guard conv.controls.edit is Some(_) else { return (@cmd.none, model) }
          let target = {
            ..model.replace_conversation({
              ..conv,
              controls: { ..conv.controls, edit: Some({ draft, }), },
              composer_draft_present: prompt_present,
            }),
            focused: conv.device,
            active_session: conv.session_id,
          }
          let (command, submitted) = update_msg(dispatch, SubmitGoal, target)
          (
            command,
            {
              ..submitted,
              focused: model.focused,
              active_session: model.active_session,
            },
          )
        }
        @composer.FileIndexEnsured(identity~) => {
          guard model.conversation_for_composer_action(identity) is Some(conv) else {
            return (@cmd.none, model)
          }
          let (command, indexed) = update_msg(
            dispatch,
            FileEditor(@fileeditor.EnsureFileIndex),
            { ..model, focused: conv.device, active_session: conv.session_id, },
          )
          (
            command,
            {
              ..indexed,
              focused: model.focused,
              active_session: model.active_session,
            },
          )
        }
        @composer.StopRequested(identity~) => {
          guard model.conversation_for_composer_action(identity) is Some(conv) else {
            return (@cmd.none, model)
          }
          let (command, stopped) = update_msg(dispatch, Stop, {
            ..model,
            focused: conv.device,
            active_session: conv.session_id,
          })
          (
            command,
            {
              ..stopped,
              focused: model.focused,
              active_session: model.active_session,
            },
          )
        }
      }
    }
    JumpToMention(index) => {
      guard model.active_conversation() is Some(conv) else {
        return (@cmd.none, model)
      }
      guard conv.mentions.get(index) is Some(mention) else {
        return (@cmd.none, model)
      }
      guard @mention_context.target(mention.ref_) is Some(target) else {
        return (@cmd.none, model)
      }
      // A draft chip still holds the full resolved range (columns included);
      // the envelope-shaped target range is the fallback.
      let range = if mention.range is Some(_) {
        mention.range
      } else {
        target.range
      }
      request_open_path(
        dispatch,
        model,
        target.file,
        range,
        annotation?=target.annotation,
      )
    }
    JumpToLocation(path~, range~, annotation~) =>
      request_open_path(dispatch, model, path, range, annotation?)
    TranscriptReviewChangesOpened(slot~, selection~) => {
      guard model.transcript_slot().map(active => active.key()) == Some(slot) else {
        return (@cmd.none, model)
      }
      open_review_context(dispatch, model, selection)
    }
    // Intercepted here rather than delegated to the fileeditor package: the
    // comment becomes an annotation chip on the composer draft, which only
    // this model knows about. `quote`/`range` come from the panel's viewer.
    FileEditor(@fileeditor.ReviewContextRevealFinished(source~, found=false)) => {
      guard model.file_panel.review_context_reveal is Some(selection) &&
        selection.source == source else {
        return (@cmd.none, model)
      }
      let (command, panel) = @fileeditor.update(
        dispatch.map(msg => FileEditor(msg)),
        @fileeditor.ReviewContextRevealFinished(source~, found=false),
        model.file_panel,
        file_ctx(model),
      )
      let (notice, next) = { ..model, file_panel: panel, }.notify_notice(
        dispatch,
        ReviewSelectionMismatch,
      )
      (@cmd.batch([command, notice]), next)
    }
    FileEditor(@fileeditor.ReviewContextChanged(owner~, selection~, adding~)) => {
      guard file_ctx(model).owner == owner &&
        model.file_panel.accepts_review_context(selection) else {
        return (@cmd.none, model)
      }
      if model.screen is Codex {
        return (
          @cmd.none,
          {
            ..model,
            codex: model.codex.with_review_changes(selection, adding~),
          },
        )
      }
      if owner is @interop.Cloud(..) {
        guard model.composer_input().quote_target() is Some(identity) &&
          identity.owner == owner else {
          return (@cmd.none, model)
        }
        return (
          dispatch(
            ComposerReply({
              identity,
              content: @composer.ReviewChanges(selection, adding~),
              images: [],
              send: false,
              accepted: @cmd.none,
              declined: @cmd.none,
            }),
          ),
          model,
        )
      }
      guard model.active_conversation() is Some(conv) else {
        return (@cmd.none, model)
      }
      let draft : @composer.Draft = {
        task: conv.task,
        mentions: conv.mentions,
        images: conv.images,
      }
      (
        @cmd.none,
        model.replace_conversation({
          ..conv,
          mentions: draft.with_review_changes(selection, adding~).mentions,
        }),
      )
    }
    FileEditor(
      EditorCommentAdded(..)
      | ApplyAllFeedback
      | ApplyEditorFeedback(_) as feedback,
    ) => update_editor_feedback(dispatch, feedback, model)
    ArtifactFollowupRequested(slot~, prompt~, title~, snapshot~) => {
      guard model.artifact_followup is None &&
        model.artifact_followup_target(slot) is Some(identity) else {
        return (@cmd.none, model)
      }
      (
        @dialog.show("artifact-followup-dialog"),
        {
          ..model,
          artifact_followup: Some({ slot, identity, prompt, title, snapshot, }),
        },
      )
    }
    ArtifactFollowupConfirmed => confirm_artifact_followup(dispatch, model)
    ArtifactFollowupDismissed =>
      (@cmd.none, { ..model, artifact_followup: None, })
    // Delivered to the component by boot, alongside the other component inputs.
    ComposerReply(_)
    | ComposerCommandResult(_)
    | TranscriptArtifactContextRequested(_, ..) => (@cmd.none, model)
    // Full-diff comments carry both line domains because a deletion has no
    // working-document position. Prefer the modified line for additions and
    // context; retain the original line for an original-only deletion. Only a
    // modified-side comment receives a concrete editor range, so reopening a
    // deleted-line chip cannot claim stale source columns.
    FileEditor(
      DiffCommentAdded(
        file~,
        original_line_number~,
        modified_line_number~,
        quote~,
        comment~,
        resource~,
        feedback_id~,
      ),
    ) => {
      let clear_feedback = match (resource, feedback_id) {
        (Some(resource), Some(feedback_id)) =>
          @fileeditor.remove_editor_feedback(resource, feedback_id)
        _ => @cmd.none
      }
      let (line_number, range, side) = match modified_line_number {
        Some(line_number) if line_number >= 1 => {
          let end_column = if quote.is_empty() { 1 } else { quote.length() + 1 }
          (
            line_number,
            Some(@common.Range(line_number, 1, line_number, end_column)),
            @mention_context.WorkingRevision,
          )
        }
        _ =>
          match original_line_number {
            Some(line_number) if line_number >= 1 =>
              (line_number, None, @mention_context.OriginalRevision)
            _ => return (clear_feedback, model)
          }
      }
      let end_column = if quote.is_empty() { 1 } else { quote.length() + 1 }
      let comment_range = range.unwrap_or(
        @common.Range(line_number, 1, line_number, end_column),
      )
      if resource.map_or(false, value => {
          value.resource().scheme == "openseek-cloud"
        }) {
        let command = resource
          .bind(resource => {
            model.cloud_feedback_reply(
              resource,
              @composer.Annotation(
                @composer.Mention::editor_annotation(
                  file.0,
                  comment_range,
                  quote,
                  comment,
                  side~,
                ),
              ),
              send=false,
              accepted=clear_feedback,
            )
          })
          .map_or(@cmd.none, reply => dispatch(ComposerReply(reply)))
        return (command, model)
      }
      if model.screen is Codex {
        return (
          clear_feedback,
          {
            ..model,
            codex: model.codex.with_editor_comment(
              file.0,
              comment_range,
              comment,
              quote,
              side~,
            ),
          },
        )
      }
      guard model.active_conversation() is Some(conv) else {
        return (clear_feedback, model)
      }
      let mentions = @composer.Draft::{
          images: conv.images,
          task: conv.task,
          mentions: conv.mentions,
        }.with_mention(
          @composer.Mention::editor_annotation(
            file.0,
            comment_range,
            quote,
            comment,
            side~,
          ),
        ).mentions
      (clear_feedback, model.replace_conversation({ ..conv, mentions, }))
    }
    // Search rows use the same ordinary positioned-open path as definition,
    // mention, and Quick Open navigation. An active picker is fulfilled in
    // place; an already-open file is activated.
    FileEditor(@fileeditor.SearchMatchSelected(path~, range~)) =>
      match model.cloud_identity() {
        Some(owner) =>
          open_cloud_file(dispatch, model, owner, path, Some(range))
        None => request_open_path(dispatch, model, path, Some(range))
      }
    SemanticSelectionMaterialized(owner~, submission_id~, artifact~) => {
      guard model.find_conversation(owner.channel, owner.session) is Some(conv) &&
        conv.pending_semantic_submission is Some(pending) &&
        pending.submission_id == submission_id else {
        return (@cmd.none, model)
      }
      // The composer was frozen while the file was written, so the only
      // thing that can differ from the captured snapshot is the Search
      // explorer selection. Whatever changed becomes the next draft, beside
      // the newly submitted turn.
      let next_mentions = conv.mentions.filter(mention => {
        !pending.mentions.any(existing => existing.ref_ == mention.ref_)
      })
      // The captured draft is the value the user submitted. Replace only the
      // matching semantic mention in that snapshot; other mentions are kept
      // in their original order and later UI edits cannot change this send.
      let mentions = pending.mentions.map(mention => {
        if mention.ref_ is @mention_context.SemanticSearch(current) &&
          current == pending.reference {
          {
            ..mention,
            ref_: @mention_context.SemanticSearchArtifact(artifact),
          }
        } else {
          mention
        }
      })
      let target = model.replace_conversation({
        ..conv,
        task: pending.task,
        mentions,
        composer_draft_present: true,
        pending_semantic_submission: None,
      })
      let original_focus = model.focused
      let original_session = model.active_session
      let target = {
        ..target,
        focused: owner.channel,
        active_session: owner.session,
      }
      let submit = pending.followup
        .map(choice => SendFollowup(choice))
        .unwrap_or(Send)
      let (command, submitted) = update_msg(dispatch, submit, target)
      let submitted = if !next_mentions.is_empty() &&
        submitted.find_conversation(owner.channel, owner.session)
        is Some(sent_conv) {
        submitted.replace_conversation({
          ..sent_conv,
          mentions: next_mentions,
          composer_draft_present: true,
        })
      } else {
        submitted
      }
      (
        command,
        {
          ..submitted,
          focused: original_focus,
          active_session: original_session,
        },
      )
    }
    SemanticSelectionMaterializationFailed(owner~, submission_id~, message~) => {
      guard model.find_conversation(owner.channel, owner.session) is Some(conv) &&
        conv.pending_semantic_submission is Some(pending) &&
        pending.submission_id == submission_id else {
        return (@cmd.none, model)
      }
      // Failure ends this send attempt. The composer already shows the
      // user's latest selection; only the frozen snapshot is dropped.
      let (toast, model) = model.notify_error(
        dispatch,
        "Could not prepare semantic-search selection: \{message}",
      )
      (
        toast,
        model.replace_conversation({
          ..conv,
          pending_semantic_submission: None,
        }),
      )
    }
    FileEditor(@fileeditor.SemanticSelectionChanged(owner~, reference~)) => {
      // Codex owns a separate composer state from OpenSeek. The file editor
      // still emits one shared selection event, so route it to the selected
      // Codex task before looking for an OpenSeek conversation. The exact
      // owner fence prevents a delayed selection from retargeting a newly
      // selected task or a different device.
      if model.screen is Codex {
        guard owner.channel == model.focused &&
          model.codex.active_id() is Some(session) &&
          session == owner.session else {
          return (@cmd.none, model)
        }
        return (
          @cmd.none,
          { ..model, codex: model.codex.with_semantic_selection(reference), },
        )
      }
      guard model.active_conversation() is Some(conv) &&
        conv.device == owner.channel &&
        conv.session_id == owner.session else {
        return (@cmd.none, model)
      }
      let draft : @composer.Draft = {
        task: conv.task,
        mentions: conv.mentions,
        images: [],
      }
      (
        @cmd.none,
        model.replace_conversation({
          ..conv,
          mentions: draft.with_semantic_selection(reference).mentions,
        }),
      )
    }
    FileEditor(
      @fileeditor.OfficeSelectionChanged(
        owner~,
        epoch~,
        path~,
        sig~,
        selection~,
      ),
    ) => {
      guard model.file_panel.accepts_office_callback(
        file_ctx(model),
        owner,
        epoch,
        path,
        sig,
      ) else {
        return (@cmd.none, model)
      }
      offer_office_selection(dispatch, model, owner, selection)
    }
    FileEditor(@fileeditor.OfficeFeedbackSubmitted(preview, text, apply~)) => {
      guard model.file_panel.pending_office_selection(file_ctx(model)) ==
        Some(preview) &&
        owns_office_selection(model, preview.owner) &&
        !text.trim().is_empty() else {
        return (@cmd.none, model)
      }
      let (command, model) = confirm_office_selection(
        model,
        preview,
        comment=text,
      )
      if apply {
        let (send, model) = update_msg(
          dispatch,
          FileEditor(@fileeditor.ApplyAllFeedback),
          model,
        )
        (@cmd.batch([command, send]), model)
      } else {
        (command, model)
      }
    }
    FileEditor(@fileeditor.OfficeRegionRequested) => {
      let ctx = file_ctx(model)
      guard model.file_panel.office_region_request is None &&
        !model.file_panel.has_pinned_office_selection(ctx) &&
        model.file_panel.pending_region_feedback(ctx) is None else {
        return (@cmd.none, model)
      }
      guard model.can_attach_pdf_capture() else {
        return model.notify_file_error(dispatch, @fileeditor.CaptureUnavailable)
      }
      let (command, panel) = model.file_panel.start_office_region(
        ctx,
        dispatch.map(msg => FileEditor(msg)),
      )
      (command, { ..model, file_panel: panel, })
    }
    FileEditor(@fileeditor.OfficeRegionFinished(request, result)) => {
      let ctx = file_ctx(model)
      guard model.file_panel.office_region_request == Some(request) &&
        owns_office_selection(model, request.owner) &&
        model.file_panel.accepts_office_region(ctx, request) else {
        return (@cmd.none, model)
      }
      let model = {
        ..model,
        file_panel: { ..model.file_panel, office_region_request: None, },
      }
      guard result is Some(result) else { return (@cmd.none, model) }
      guard model.can_attach_pdf_capture() else {
        return model.notify_file_error(dispatch, @fileeditor.CaptureUnavailable)
      }
      match result {
        Err(message) => model.notify_error(dispatch, message)
        Ok(capture) =>
          (
            @cmd.none,
            {
              ..model,
              file_panel: {
                ..model.file_panel,
                office_region: Some({
                  preview: { request, capture, },
                  comment: "",
                }),
              },
            },
          )
      }
    }
    FileEditor(@fileeditor.OfficeRegionSubmissionDeclined(preview)) => {
      guard model.file_panel
        .pending_office_region(file_ctx(model))
        .map(draft => draft.preview) ==
        Some(preview) else {
        return (@cmd.none, model)
      }
      model.notify_file_error(dispatch, @fileeditor.CaptureSubmissionDeclined)
    }
    FileEditor(@fileeditor.PdfCaptureRequested) => {
      // Text drafts and captured images own their source until submitted or
      // cancelled. Do not discard either while starting a replacement.
      guard !model.file_panel.has_pinned_office_selection(file_ctx(model)) &&
        model.file_panel.pending_region_feedback(file_ctx(model)) is None &&
        model.file_panel.office_region_request is None else {
        return (@cmd.none, model)
      }
      guard model.can_attach_pdf_capture() else {
        return model.notify_file_error(dispatch, @fileeditor.CaptureUnavailable)
      }
      (
        @fileeditor.capture_pdf_region(
          dispatch.map(msg => FileEditor(msg)),
          model.file_panel,
          file_ctx(model),
        ),
        { ..model, file_panel: { ..model.file_panel, pdf_capture: None, }, },
      )
    }
    FileEditor(
      @fileeditor.PdfCaptureFinished(
        owner~,
        epoch~,
        path~,
        sig~,
        generation~,
        result~,
      ),
    ) => {
      let ctx = file_ctx(model)
      guard ctx.panel_open &&
        owns_office_selection(model, owner) &&
        model.file_panel.accepts_pdf_callback(
          ctx, owner, epoch, path, sig, generation,
        ) else {
        return (@cmd.none, model)
      }
      guard model.can_attach_pdf_capture() else {
        return model.notify_file_error(dispatch, @fileeditor.CaptureUnavailable)
      }
      let capture = match result {
        Ok(capture) => capture
        Err(message) => return model.notify_error(dispatch, message)
      }
      let preview : @fileeditor.PdfCapturePreview = {
        id: model.file_panel.pdf_capture_id + 1L,
        owner,
        epoch,
        path,
        sig,
        generation,
        capture,
      }
      (
        @cmd.none,
        {
          ..model,
          file_panel: {
            ..model.file_panel,
            pdf_capture: Some({ preview, comment: "", }),
            pdf_capture_id: preview.id,
          },
        },
      )
    }
    FileEditor(@fileeditor.PdfCaptureSubmissionDeclined(preview)) => {
      guard model.file_panel
        .pending_pdf_capture(file_ctx(model))
        .map(draft => draft.preview) ==
        Some(preview) else {
        return (@cmd.none, model)
      }
      model.notify_file_error(dispatch, @fileeditor.CaptureSubmissionDeclined)
    }
    FileEditor(@fileeditor.OfficeSelectionConfirmed(preview)) =>
      confirm_office_selection(
        model,
        preview,
        comment?=model.file_panel.office_selection_comment,
      )
    FileEditor(
      @fileeditor.PdfSelectionChanged(
        owner~,
        epoch~,
        path~,
        sig~,
        generation~,
        selection~,
      ),
    ) => {
      guard model.file_panel.accepts_pdf_callback(
        file_ctx(model),
        owner,
        epoch,
        path,
        sig,
        generation,
      ) else {
        return (@cmd.none, model)
      }
      offer_office_selection(dispatch, model, owner, selection)
    }
    // The host classifies tree selections before the dock opens their viewer.
    FileEditor(FileSelected(path~, ..)) =>
      if model.cloud_selected() {
        guard file_ctx(model).root() is Some(root) else {
          return (@cmd.none, model)
        }
        open_cloud_relative(dispatch, model, root, path, None)
      } else {
        request_open_path(dispatch, model, path.0, None)
      }
    // A Changes row is the review action: open/activate the same ordinary file
    // tab, then let the file subsystem pair its working-tree document with the
    // row's HEAD path. Deleted rows have no working file but still use the
    // current path as their tab identity.
    FileEditor(ChangedFileSelected(change))
    | FileEditor(ChangedFileNavigated(change, _)) => {
      let ctx = file_ctx(model)
      guard ctx.root() is Some(_) &&
        (
          ctx.owner is @interop.Cloud(..) ||
          (ctx.placement is Some(value) && value.is_ready())
        ) else {
        return (@cmd.none, model)
      }
      guard ctx.root().map(root => @resource.join_relative(root, change.path))
        is Some(resource) else {
        return (@cmd.none, model)
      }
      let model = model.begin_editor_navigation()
      let had_active = @dock.active_file(model.dock_state()) is Some(_)
      let dock = if model.dock_state().active is Some(FilePicker) {
        @dock.resolve_pick(model.dock_state(), File(path=resource))
      } else {
        @dock.open_file(model.dock_state(), resource)
      }
      let model = model.with_dock_state(dock)
      let (cmd, panel) = @fileeditor.open_changed_document(
        dispatch.map(msg => FileEditor(msg)),
        model.file_panel,
        file_ctx(model),
        change,
        had_active~,
      )
      let panel = match msg {
        FileEditor(ChangedFileNavigated(_, last)) =>
          panel.with_review_navigation_destination(
            file_ctx(model),
            change,
            last,
          )
        _ =>
          panel.with_review_navigation_destination(
            file_ctx(model),
            change,
            false,
            cross_file=false,
          )
      }
      (cmd, { ..model, file_panel: panel, })
    }
    // Historical rows open immutable commit/path identities rather than
    // joining the ordinary filesystem tab projection.
    FileEditor(HistoricalFileSelected(diff)) => {
      let ctx = file_ctx(model)
      guard ctx.root() is Some(_) &&
        (
          ctx.owner is @interop.Cloud(..) ||
          (ctx.placement is Some(value) && value.is_ready())
        ) else {
        return (@cmd.none, model)
      }
      let model = model.begin_editor_navigation()
      let dock = @dock.open_history_diff(model.dock_state(), diff)
      let model = model.with_dock_state(dock)
      let (cmd, panel) = @fileeditor.open_history_diff(
        dispatch.map(msg => FileEditor(msg)),
        model.file_panel,
        file_ctx(model),
        diff,
      )
      (cmd, { ..model, file_panel: panel, })
    }
    // Definition/reference jumps share file routing. Their original owner
    // stamp rejects a language reply that outlived a conversation switch.
    FileEditor(OpenNavigationLocation(owner~, path~, range~, cloud_epoch~)) => {
      let ctx = file_ctx(model)
      guard model.file_panel.owner == Some(owner) &&
        ctx.owner == owner &&
        ctx.cloud_files.map(files => files.epoch) == cloud_epoch else {
        return (@cmd.none, model)
      }
      match owner {
        Host(_) => request_open_path(dispatch, model, path.path, Some(range))
        Cloud(..) => {
          let model = model.begin_editor_navigation()
          show_editor_resource(
            dispatch,
            model,
            path,
            Some(range),
            file_link_generation=model.file_panel.file_link_generation,
          )
        }
      }
    }
    // Definition/References providers live inside the imperative Viewer, but
    // their host failures belong on the app's ordinary toast rail. Fence the
    // callback by its original conversation and coalesce identical live
    // toasts: one user gesture can cause Viewer to ask more than once.
    FileEditor(
      @fileeditor.LanguageRequestFailed(owner~, message~, cloud_epoch~),
    ) => {
      let ctx = file_ctx(model)
      guard model.file_panel.owner == Some(owner) &&
        ctx.owner == owner &&
        ctx.cloud_files.map(files => files.epoch) == cloud_epoch else {
        return (@cmd.none, model)
      }
      if model.notifications.any(toast => toast.message == FileFailure(message)) {
        (@cmd.none, model)
      } else {
        model.notify_file_error(dispatch, message)
      }
    }
    // Keep watcher lifecycle state in the file-editor package, but present an
    // accepted current-generation failure on the app-owned toast rail. The
    // before/after check uses that package's owner/root/generation fencing and
    // also prevents a repeated host notification from stacking duplicates.
    FileEditor(
      @fileeditor.FileWatchFailed(channel~, root~, generation~, message~),
    ) => {
      let file_message = @fileeditor.FileWatchFailed(
        channel~,
        root~,
        generation~,
        message~,
      )
      let (cmd, panel) = @fileeditor.update(
        dispatch.map(next => FileEditor(next)),
        file_message,
        model.file_panel,
        file_ctx(model),
      )
      let next = { ..model, file_panel: panel, }
      if panel.watch_error is Some(err) &&
        err == message &&
        model.file_panel.watch_error != Some(message) &&
        !model.notifications.any(toast => toast.message == FileFailure(message)) {
        let (toast, next) = next.notify_file_error(dispatch, message)
        (@cmd.batch([cmd, toast]), next)
      } else {
        (cmd, next)
      }
    }
    QuickOpenOpen(provider) => open_quick_open(dispatch, model, provider)
    QuickOpen(msg) => update_quick_open(dispatch, model, msg)
    ToggleSelectMenu(menu) => {
      if menu is ProjectMenu && !model.can_choose_new_chat_project() {
        return (@cmd.none, model)
      }
      let select_menu = if model.select_menu is Some(open_menu) &&
        open_menu == menu {
        None
      } else {
        Some(menu)
      }
      (
        @cmd.none,
        {
          ..model,
          select_menu,
          project_menu_query: "",
          git_details_open: false,
          codex: model.codex.with_git_details_closed(),
        },
      )
    }
    CloseSelectMenu =>
      (@cmd.none, { ..model, select_menu: None, project_menu_query: "", })
    ProjectMenuQueryChanged(query) =>
      if model.select_menu is Some(ProjectMenu) &&
        model.can_choose_new_chat_project() {
        (@cmd.none, { ..model, project_menu_query: query, })
      } else {
        (@cmd.none, model)
      }
    ProjectMenuProjectChosen(workspace) => {
      let menu_open = model.select_menu is Some(ProjectMenu)
      let closed = { ..model, select_menu: None, project_menu_query: "", }
      guard menu_open &&
        model.can_choose_new_chat_project() &&
        @resource.belongs_to(workspace, model.focused) &&
        model.focused_device() is Some(dev) &&
        dev.projects.contains(workspace) &&
        model.new_chat_project() is Ok(Some(current)) else {
        return (@cmd.none, closed)
      }
      // The selected row is still actionable so keyboard and pointer behavior
      // are uniform, but choosing it must not rotate a second empty session.
      if current == workspace &&
        (
          model.screen != Codex ||
          model.codex.active_placement(model.focused) is Some(_)
        ) {
        (@cmd.none, closed)
      } else if model.screen is Codex {
        guard !model.codex.is_busy() &&
          @resource.path_for(workspace, model.focused) is Some(cwd) else {
          return (@cmd.none, closed)
        }
        update_msg(
          dispatch,
          Codex(channel=model.focused, @codex.Msg::change_draft_project(cwd)),
          closed.with_active_project(Some(workspace)),
        )
      } else {
        update_msg(dispatch, NewChatIn(model.focused, Some(workspace)), closed)
      }
    }
    ModelPicked(value, draft~) => {
      // Project adoption still owns this draft. Transferring it to another
      // engine would leave the pending add pointing at an abandoned owner.
      guard !(model.screen is Codex && model.codex_project_adoption_pending()) else {
        return (@cmd.none, model)
      }
      guard ModelChoice::parse(value) is Some(choice) else {
        return (@cmd.none, model)
      }
      let switches = match choice {
        CodexModel(_) | CodexUnavailablePick => model.screen is Chat
        OpenSeekModel(_) => model.screen is Codex
      }
      let model = if switches {
        {
          ..model,
          chat_navigation_generation: model.chat_navigation_generation + 1,
        }
      } else {
        model
      }
      let model = { ..model, select_menu: None, }
      match choice {
        OpenSeekModel(engine_model) =>
          if model.screen is Codex {
            // Transfer the same unsent conversation, including the component's
            // current draft. No id rotation or second sidebar row is needed.
            guard model.codex.composing_draft() &&
              model.codex.active_id() is Some(session) &&
              @resource.of_path(model.focused, model.codex.new_thread_cwd())
              is Some(workspace) else {
              return (@cmd.none, model)
            }
            let worktree_mode = model.codex.draft_worktree_mode()
            let (abandon_cmd, codex) = @codex.update(
              locale=model.locale,
              dispatch.map(msg => Codex(channel=model.focused, msg)),
              @codex.Msg::abandon_draft(),
              model.codex,
              model.focused,
              url => open_external_link(dispatch, url),
            )
            let conv = {
              ..empty_conversation(
                model.focused,
                session,
                workspace,
                model=engine_model,
                system_prompt?=model.draft_system_prompt(
                  model.focused,
                  engine_model,
                ),
              ),
              task: draft.task,
              mentions: draft.mentions,
              images: draft.images,
              composer_draft_present: !draft.is_empty(),
              worktree_mode,
            }
            let next = { ..model, codex, }
              .replace_conversation(conv)
              .activate(model.focused, session, workspace)
              .with_active_project(Some(workspace))
            (
              @cmd.batch([
                abandon_cmd,
                save_default_model(engine_model),
                save_default_agent(OpenSeekAgent),
              ]),
              {
                ..next,
                screen: Chat,
                default_model: engine_model,
                default_agent: OpenSeekAgent,
                loading_conversation: None,
              },
            )
          } else {
            // The selector changes the conversation on screen. While it is
            // a new chat the pick is also what the next new chat starts
            // from; once the conversation has started it belongs to that
            // session alone, which records it when the next turn runs (a
            // pick left unsent is not kept). A turn already in flight keeps
            // the model it was started with; this takes effect on the next.
            guard model.active_conversation() is Some(conv) else {
              return (@cmd.none, model)
            }
            let next = model.replace_conversation({ ..conv, engine_model, })
            if model.conversation_is_new_chat(conv) {
              (
                @cmd.batch([
                  save_default_model(engine_model),
                  save_default_agent(OpenSeekAgent),
                ]),
                {
                  ..next,
                  default_model: engine_model,
                  default_agent: OpenSeekAgent,
                },
              )
            } else {
              (@cmd.none, next)
            }
          }
        CodexModel(id) => {
          let (model_cmd, codex) = @codex.update(
            locale=model.locale,
            dispatch.map(msg => Codex(channel=model.focused, msg)),
            @codex.Msg::model_changed(id),
            model.codex,
            model.focused,
            url => open_external_link(dispatch, url),
          )
          let persist = @cmd.batch([
            model_cmd,
            save_codex_model(id),
            save_default_agent(CodexAgent),
          ])
          if model.screen is Codex {
            // A pick within the Codex group: the next thread start or turn
            // uses it, on the draft and stored-thread surfaces alike.
            (persist, { ..model, codex, default_agent: CodexAgent, })
          } else {
            guard model.composing_new_chat() &&
              model.active_conversation() is Some(conv) &&
              conv.controls.edit is None &&
              conv.controls.pending is None &&
              conv.pending_semantic_submission is None &&
              @resource.path_for(conv.project(), model.focused) is Some(cwd) else {
              return (@cmd.none, model)
            }
            let (start_cmd, codex) = @codex.update(
              locale=model.locale,
              dispatch.map(msg => Codex(channel=model.focused, msg)),
              @codex.Msg::start_draft(
                conv.session_id,
                cwd,
                draft~,
                worktree=conv.worktree_mode,
              ),
              codex,
              model.focused,
              url => open_external_link(dispatch, url),
            )
            (
              @cmd.batch([persist, start_cmd]),
              {
                ..model,
                codex,
                default_agent: CodexAgent,
                screen: Codex,
                selected_conversation: None,
                conversations: model.conversations.filter(item => {
                  item.device != conv.device ||
                  item.session_id != conv.session_id
                }),
                composer_entry_changes: [
                  ..model.composer_entry_changes,
                  @composer.Retire(
                    @interop.Host({
                      channel: conv.device,
                      session: conv.session_id,
                    }),
                  ),
                ],
                sidebar_open: model.sidebar_open && !model.narrow,
              },
            )
          }
        }
        CodexUnavailablePick =>
          // The Codex group's placeholder row: not a model, a doorway.
          // Sign-in and connection state live in the Settings page's Codex
          // group.
          update_msg(dispatch, OpenSettingsAt(Engine), model)
      }
    }
    CodexEffortPicked(value) => {
      let model = { ..model, select_menu: None, }
      let (effort_cmd, codex) = @codex.update(
        locale=model.locale,
        dispatch.map(msg => Codex(channel=model.focused, msg)),
        @codex.Msg::effort_changed(value),
        model.codex,
        model.focused,
        url => open_external_link(dispatch, url),
      )
      (
        @cmd.batch([effort_cmd, save_codex_reasoning_effort(value)]),
        { ..model, codex, },
      )
    }
    OpenSeekEffortPicked(value) => {
      guard @protocol.Thinking::parse(value) is Some(reasoning) else {
        return (@cmd.none, model)
      }
      guard model.active_conversation() is Some(conv) else {
        return (@cmd.none, model)
      }
      // Like the model pick: a new chat's choice is the page preference new
      // chats start from; a started conversation keeps it to itself.
      if !model.conversation_is_new_chat(conv) {
        (
          @cmd.none,
          {
            ..model.replace_conversation({ ..conv, reasoning: Some(reasoning), }),
            select_menu: None,
          },
        )
      } else if conv.engine_model is Glm(_) {
        (
          reasoning.save_for_glm(),
          { ..model, glm_reasoning: reasoning, select_menu: None, },
        )
      } else {
        (
          reasoning.save(),
          { ..model, openseek_reasoning: reasoning, select_menu: None, },
        )
      }
    }
    RefreshApiBalance => model.refresh_api_balance(dispatch, force=true)
    RetryHostSettings =>
      (
        fetch_host_settings(
          dispatch,
          model.focused,
          model.focused_connection_generation(),
        ),
        model.map_host_settings(model.focused, mirror => {
          ..mirror,
          error: None,
        }),
      )
    Prompt(msg) => {
      guard model.host_settings_loaded() && !model.host_settings_saving() else {
        return (@cmd.none, model)
      }
      if msg is @prompt.Edited(_) {
        let (command, default_prompt) = model.default_prompt.update(msg)
        return (command, { ..model, default_prompt, })
      }
      let (source, text) = match msg {
        @prompt.Selected(source) if source == "custom" ||
          source == "builtin_moonbit_guide" => (Some(source), None)
        @prompt.Save => {
          guard model.default_prompt.draft_text() is Some(text) else {
            return (@cmd.none, model)
          }
          (None, Some(text))
        }
        _ => return (@cmd.none, model)
      }
      let patch : @protocol.SettingsSetPayload = {
        provider: None,
        providers: None,
        followup_behavior: None,
        prompt_source: source,
        custom_prompt: text,
        models: None,
      }
      (
        push_host_settings(
          dispatch,
          model.focused,
          patch,
          model.focused_connection_generation(),
        ),
        {
          ..model.map_host_settings(model.focused, mirror => mirror.write_sent()),
          select_menu: None,
        },
      )
    }
    MaxStepsChanged(value) => (@cmd.none, { ..model, max_steps: value, })
    SetupApiKeyChanged(value) => {
      guard model.host_settings_loaded() else { return (@cmd.none, model) }
      (@cmd.none, { ..model, setup_api_key: value, })
    }
    ProviderChanged(value) => {
      guard model.host_settings() is Some({ endpoint, .. }) else {
        return (@cmd.none, model)
      }
      let provider = ApiProvider::parse(value)
      // The update channel no longer derives from the chat provider (only
      // the hosted chat proxy was retired; self-update and the relay stay
      // on the SeekMoon origin), so a provider switch leaves the update
      // answer alone.
      let push = push_host_settings(
        dispatch,
        model.focused,
        provider_settings_patch(provider),
        model.focused_connection_generation(),
      )
      let next = {
        ..model.edit_host_endpoint({ ..endpoint, provider, }),
        setup_api_key: "",
        select_menu: None,
      }.align_new_chats_with_provider(model.focused)
      // The switch can move the endpoint between usable and not. Inside the
      // setup modal the form simply re-renders for the new provider; a
      // switch that breaks a usable endpoint away from the Settings page
      // opens the modal — it is the announcement now, not a toast.
      let next = next.settle_api_setup()
      (
        @cmd.batch([
          push,
          next.api_setup_dialog(model.focused, was_open=model.api_setup_open),
        ]),
        next,
      )
    }
    FollowupBehaviorChanged(value) => {
      let behavior = FollowupBehavior::parse(value)
      if !model.has_host() {
        return (
          save_cloud_followup_behavior(behavior),
          { ..model, cloud_followup_behavior: behavior, select_menu: None, },
        )
      }
      guard model.host_settings() is Some({ endpoint, .. }) else {
        return (@cmd.none, model)
      }
      (
        push_host_settings(
          dispatch,
          model.focused,
          followup_behavior_patch(behavior),
          model.focused_connection_generation(),
        ),
        {
          ..model.edit_host_endpoint({
            ..endpoint,
            followup_behavior: behavior,
          }),
          select_menu: None,
        },
      )
    }
    CustomApiUrlChanged(value) => {
      guard model.host_settings() is Some({ endpoint, .. }) else {
        return (@cmd.none, model)
      }
      (
        push_host_settings(
          dispatch,
          model.focused,
          custom_url_settings_patch(value),
          model.focused_connection_generation(),
        ),
        model.edit_host_endpoint({
          ..endpoint,
          providers: endpoint.providers.insert(Custom, {
            ..endpoint.config(Custom),
            api_url: Some(value),
          }),
        }),
      )
    }
    NotificationCornerChanged(value) => {
      let corner = NotificationCorner::parse(value)
      (
        save_notification_corner(corner),
        {
          ..model,
          display: { ..model.display, notification_corner: corner, },
          select_menu: None,
        },
      )
    }
    TreeLayoutChanged(value) => {
      let layout = @fileeditor.TreeLayout::parse(value)
      // The dock flips purely in CSS, but the viewer cannot see its host
      // change size on its own — remeasure it (mount_cmds is idempotent and
      // carries the remeasure).
      (
        @cmd.batch([
          save_tree_layout(layout),
          @fileeditor.mount_cmds(dispatch.map(msg => FileEditor(msg))),
        ]),
        {
          ..model,
          display: { ..model.display, tree_layout: layout, },
          select_menu: None,
        },
      )
    }
    WorkSidebarLayoutChanged(value) => {
      guard WorkSidebarLayout::parse(value) is Some(layout) else {
        return (@cmd.none, model)
      }
      (
        save_work_sidebar_layout(layout),
        {
          ..model,
          display: { ..model.display, work_sidebar_layout: layout, },
          select_menu: None,
        },
      )
    }
    NotificationExpired(id) | DismissNotification(id) =>
      (
        @cmd.none,
        { ..model, notifications: model.notifications.filter(t => t.id != id), },
      )
    AccountLoaded(epoch, result) =>
      account_loaded(dispatch, model, epoch, result)
    AccountPreferencesChanged(enabled) =>
      change_account_preferences(dispatch, model, enabled)
    AccountPreferencesLoaded(request, result) =>
      account_preferences_loaded(dispatch, model, request, result)
    CloudSkillsLoaded(access, result) =>
      cloud_skills_loaded(dispatch, model, access, result)
    CloudSkillsExpired(access) =>
      if model.cloud_skills_access() == Some(access) {
        expire_account(dispatch, model)
      } else {
        (@cmd.none, model)
      }
    WebPush(msg) => {
      // Relay calls are the account's; a reply after sign-out has none.
      guard model.account is Some(account) else { return (@cmd.none, model) }
      let (web_push, command) = model.account_controls.web_push.update(
        msg,
        { token: account.token, locale: model.locale.tag(), },
        dispatch.map(msg => WebPush(msg)),
      )
      (
        command,
        { ..model, account_controls: { ..model.account_controls, web_push, }, },
      )
    }
    DeviceAccountExpired(channel, epoch, token) => {
      guard model.account.map(account => account.token) == Some(token) &&
        model.device_state(channel) is Some(device) &&
        device.websocket_epoch == epoch else {
        return (@cmd.none, model)
      }
      expire_account(dispatch, model)
    }
    RemoteStatusLoaded(status) =>
      (
        if model.is_desktop && !model.account_controls.connecting {
          fetch_account(dispatch, true, model.account_epoch)
        } else {
          @cmd.none
        },
        { ..model, remote_access: Some(status), },
      )
    RemoteAccessSet(enabled) =>
      (
        set_remote_access(dispatch, enabled),
        { ..model, remote_access_error: None, },
      )
    RemoteConnectClicked => begin_account_login(dispatch, model)
    AccountRetryClicked => {
      guard !model.account_controls.connecting else {
        return (@cmd.none, model)
      }
      let epoch = model.account_epoch + 1
      (
        fetch_account(
          dispatch,
          model.is_desktop,
          epoch,
          local_console=model.is_local_console(),
        ),
        {
          ..model,
          account_epoch: epoch,
          account_controls: { ..model.account_controls, error: None, },
        },
      )
    }
    RemoteCancelClicked => {
      guard model.is_desktop && model.account_controls.login is Some(Waiting) else {
        return (@cmd.none, model)
      }
      (
        cancel_remote(dispatch, model.account_epoch),
        {
          ..model,
          account_controls: {
            ..model.account_controls,
            login: Some(Cancelling(connect_pending=true, cancel_pending=true)),
            error: None,
          },
        },
      )
    }
    AccountLoginCancelled(epoch) => {
      guard model.account_controls.login is Some(_) else {
        return (@cmd.none, model)
      }
      account_loaded(dispatch, model, epoch, Ok(None))
    }
    AccountLoginTimedOut(epoch) => {
      guard model.account_controls.login is Some(_) else {
        return (@cmd.none, model)
      }
      account_loaded(dispatch, model, epoch, Err(SignInTimedOut))
    }
    AccountCancelFailed(epoch, failure) => {
      guard epoch == model.account_epoch &&
        model.account_controls.login is Some(Cancelling(connect_pending~, ..)) else {
        return (@cmd.none, model)
      }
      if !connect_pending {
        return account_loaded(
          dispatch,
          {
            ..model,
            account_controls: { ..model.account_controls, login: None, },
          },
          epoch,
          Err(failure),
        )
      }
      (
        @cmd.none,
        {
          ..model,
          account_controls: {
            ..model.account_controls,
            login: Some(Waiting),
            error: Some(failure),
          },
        },
      )
    }
    AccountCancelFinished(epoch) => {
      guard epoch == model.account_epoch &&
        model.account_controls.login is Some(Cancelling(connect_pending~, ..)) else {
        return (@cmd.none, model)
      }
      if !connect_pending {
        return (
          fetch_account(dispatch, true, epoch),
          {
            ..model,
            account_controls: { ..model.account_controls, login: None, },
          },
        )
      }
      (
        @cmd.none,
        {
          ..model,
          account_controls: {
            ..model.account_controls,
            login: Some(Cancelling(connect_pending=true, cancel_pending=false)),
          },
        },
      )
    }
    RemoteDisconnectClicked => sign_out_account(dispatch, model)
    RemoteAccessSetFailed(message) =>
      (@cmd.none, { ..model, remote_access_error: Some(message), })
    AppInfoLoaded(version~, console_url~) =>
      (@cmd.none, { ..model, app_version: version, console_url, })
    CheckForUpdates =>
      // A user-initiated check; never stacks on an in-flight one, never
      // interrupts a download already underway, and never clobbers a staged
      // download waiting for its restart.
      if model.update_ux
        is (CheckingForUpdate
        | ConfirmingRestart(..)
        | DownloadingUpdate(..)
        | UpdateReady(..)
        | RestartingForUpdate(..)) {
        (@cmd.none, model)
      } else {
        (
          check_for_updates(dispatch, explicit=true),
          { ..model, update_ux: CheckingForUpdate, },
        )
      }
    UpdateCheckFinished(result~, explicit~) => {
      // A stale reply must not clobber a flow the user has since started
      // (confirming, downloading); only the waiting states accept results.
      guard model.update_ux
        is (UpdateUnknown
        | CheckingForUpdate
        | UpToDate
        | UpdateCheckFailed(..)) else {
        return (@cmd.none, model)
      }
      match result {
        CheckFound(version~, installable=true, ..) =>
          // An installable release downloads itself — restarting into it
          // stays the user's call.
          (
            download_update(dispatch),
            {
              ..model,
              update_ux: DownloadingUpdate(version~, progress={
                downloaded_bytes: 0,
                total_bytes: None,
              }),
            },
          )
        CheckFound(version~, installable=false, unavailable_reason~) => {
          let (cmd, next) = if unavailable_reason is Some(reason) {
            model.notify_error(dispatch, reason)
          } else {
            (@cmd.none, model)
          }
          (
            cmd,
            { ..next, update_ux: UpdateAvailable(version~, installable=false), },
          )
        }
        CheckManualUpdate(version~, download_url~, message~) => {
          let (cmd, next) = if !explicit && message is Some(text) {
            model.notify_error(dispatch, text)
          } else {
            (@cmd.none, model)
          }
          (
            cmd,
            {
              ..next,
              update_ux: ManualUpdateRequired(version~, download_url~, message~),
            },
          )
        }
        CheckUpToDate =>
          (
            @cmd.none,
            {
              ..model
              // Only worth stating when the user asked; a quiet startup
              // check leaves nothing behind.
              ,
              update_ux: if explicit {
                UpToDate
              } else {
                UpdateUnknown
              },
            },
          )
        CheckUnreachable(reason~) =>
          // Offline is routine for the app, an answer for the user.
          if explicit {
            (
              @cmd.none,
              {
                ..model,
                update_ux: UpdateCheckFailed(
                  message=notice_text(
                    model.locale,
                    UpdateServer(reason.to_string()),
                  ),
                ),
              },
            )
          } else {
            (@cmd.none, { ..model, update_ux: UpdateUnknown, })
          }
        CheckMalformed(reason~) =>
          // A garbage manifest also happens under captive portals, so the
          // app asking stays quiet (the host logged it); the user asking
          // gets the truth.
          if explicit {
            (
              @cmd.none,
              {
                ..model,
                update_ux: UpdateCheckFailed(
                  message=notice_text(
                    model.locale,
                    UpdateReply(reason.to_string()),
                  ),
                ),
              },
            )
          } else {
            (@cmd.none, { ..model, update_ux: UpdateUnknown, })
          }
        CheckInstallInterrupted(version~) => {
          let (cmd, next) = model.notify_error(
            dispatch,
            @settings.text(model.locale, InstallInterrupted(version)),
          )
          (
            cmd,
            { ..next, update_ux: UpdateAvailable(version~, installable=true), },
          )
        }
        CheckBroken(version~, reason~) => {
          // A broken package entry can only be the publisher's fault:
          // loud both ways.
          let message = "MoonBit 365 \{version} is published but its package is unusable: \{reason}"
          let (cmd, next) = if explicit {
            (@cmd.none, model)
          } else {
            model.notify_error(dispatch, message)
          }
          (cmd, { ..next, update_ux: UpdateCheckFailed(message~), })
        }
      }
    }
    UpdateClicked =>
      // The one accent button walks the whole flow: from an offer it retries
      // the download (harmless while conversations run), from a staged
      // download it restarts — asking first when that would cut a
      // conversation off. The button does not render in other states, but a
      // stale click must not restart a download or replay an apply.
      match model.update_ux {
        UpdateAvailable(version~, installable=true) =>
          (
            download_update(dispatch),
            {
              ..model,
              update_ux: DownloadingUpdate(version~, progress={
                downloaded_bytes: 0,
                total_bytes: None,
              }),
            },
          )
        ManualUpdateRequired(download_url~, ..) =>
          (open_external_link(dispatch, download_url), model)
        UpdateReady(version~) =>
          if model.any_conversation_busy() {
            (
              @dialog.show("update-restart-dialog"),
              { ..model, update_ux: ConfirmingRestart(version~), },
            )
          } else {
            (
              apply_update(dispatch),
              { ..model, update_ux: RestartingForUpdate(version~), },
            )
          }
        _ => (@cmd.none, model)
      }
    ConfirmUpdateRestart =>
      if model.update_ux is ConfirmingRestart(version~) {
        (
          @cmd.batch([
            @dialog.close("update-restart-dialog"),
            apply_update(dispatch),
          ]),
          { ..model, update_ux: RestartingForUpdate(version~), },
        )
      } else {
        (@cmd.none, model)
      }
    CancelUpdateRestart =>
      if model.update_ux is ConfirmingRestart(version~) {
        // The download already happened; declining the restart just parks
        // the staged release until the user is ready.
        (@cmd.none, { ..model, update_ux: UpdateReady(version~), })
      } else {
        (@cmd.none, model)
      }
    UpdateDownloadProgress(downloaded_bytes~, total_bytes~) =>
      if model.update_ux is DownloadingUpdate(version~, ..) {
        (
          @cmd.none,
          {
            ..model,
            update_ux: DownloadingUpdate(version~, progress={
              downloaded_bytes,
              total_bytes,
            }),
          },
        )
      } else {
        // A late event must not revive a completed, failed, or never-started
        // download after the UI has moved to another state.
        (@cmd.none, model)
      }
    UpdateDownloaded(version~) =>
      if model.update_ux is DownloadingUpdate(..) {
        // Staged, not applied: swapping the bundle under the running app
        // waits for the user's restart, so nothing is pulled out from
        // beneath the process (or the person) mid-flight. The version shown
        // from here on is the one the host actually staged — its deliberate
        // re-check may have picked up a release newer than the one this
        // flow started from.
        (@cmd.none, { ..model, update_ux: UpdateReady(version~), })
      } else {
        (@cmd.none, model)
      }
    UpdateFailed(message~) => {
      // A failed download can be retried. A failed swap means the preflight
      // no longer considers this location replaceable, so withdraw the
      // button until a fresh check says otherwise. Both failures say why.
      let (cmd, next) = model.notify_error(dispatch, message)
      let update_ux = match next.update_ux {
        DownloadingUpdate(version~, ..) =>
          UpdateAvailable(version~, installable=true)
        RestartingForUpdate(version~) =>
          UpdateAvailable(version~, installable=false)
        other => other
      }
      (cmd, { ..next, update_ux, })
    }
    UpdateRestartReply(reply) =>
      if model.update_ux is RestartingForUpdate(version~) {
        match reply {
          CloseWindow => (close_window(), model)
          RestartRequested =>
            (@cmd.none, { ..model, update_ux: UpdateReady(version~), })
          RetryRestart(reason~) =>
            { ..model, update_ux: UpdateReady(version~), }.notify_error(
              dispatch, reason,
            )
        }
      } else {
        (@cmd.none, model)
      }
    OpenLocalApiSettings => {
      let (cmd, focused) = focus_channel(dispatch, model, Local)
      (
        @cmd.batch([cmd, @dialog.close("api-setup-dialog")]),
        {
          ..focused,
          management_dialog: Some(Settings(Engine)),
          setup_api_key: "",
          api_setup_open: false,
          select_menu: None,
        },
      )
    }
    OpenSetup =>
      (
        @dialog.close("api-setup-dialog"),
        {
          ..model,
          management_dialog: Some(Settings(General)),
          setup_api_key: "",
          api_setup_open: false,
          select_menu: None,
        },
      )
    CloudConnectors(epoch, msg) => {
      guard model.cloud.epoch == epoch && model.account is Some(account) else {
        return (@cmd.none, model)
      }
      let (cmd, cloud_connectors) = @connectors.update(
        dispatch.map(msg => CloudConnectors(epoch, msg)),
        msg,
        model.cloud_connectors,
        cloud_token=account.token,
        open_external=url => open_external_link(dispatch, url),
      )
      (cmd, { ..model, cloud_connectors, })
    }
    RefreshConnectors =>
      (
        @cmd.batch([
          if model.is_desktop {
            dispatch(Connectors(Refresh))
          } else {
            @cmd.none
          },
          if model.account is Some(_) {
            dispatch(CloudConnectors(model.cloud.epoch, Refresh))
          } else {
            @cmd.none
          },
        ]),
        model,
      )
    Connectors(msg) => {
      let (cmd, connectors) = @connectors.update(
        dispatch.map(msg => Connectors(msg)),
        msg,
        model.connectors,
        open_external=url => open_external_link(dispatch, url),
      )
      (cmd, { ..model, connectors, })
    }
    OpenSettingsAt(section) =>
      (
        @dialog.close("api-setup-dialog"),
        {
          ..model,
          management_dialog: Some(Settings(section)),
          api_setup_open: false,
          select_menu: None,
        },
      )
    CloseManagementDialog => (@cmd.none, { ..model, management_dialog: None, })
    Navigation(message) => update_navigation(dispatch, message, model)
    DismissApiSetup if !model.api_setup_open => (@cmd.none, model)
    DismissApiSetup =>
      (
        @cmd.none,
        { ..model, api_setup_open: false, api_setup_dismissed: true, },
      )
    OpenApiSetup =>
      if model.cloud_selected() {
        (@cmd.none, model)
      } else {
        (
          @dialog.show("api-setup-dialog"),
          { ..model, api_setup_open: true, api_setup_dismissed: false, },
        )
      }
    OpenCodexConfig =>
      (open_codex_config(locale=model.locale, dispatch, model.focused), model)
    CodexConfigOpenFailed(message) => model.notify_error(dispatch, message)
    OpenCodex => {
      let (cmd, codex) = @codex.update(
        locale=model.locale,
        dispatch.map(msg => Codex(channel=model.focused, msg)),
        @codex.Msg::refresh(),
        model.codex,
        model.focused,
        url => open_external_link(dispatch, url),
      )
      (
        cmd,
        {
          ..model,
          screen: Codex,
          sidebar_open: model.sidebar_open && !model.narrow,
          codex,
        },
      )
    }
    CodexDraftRotated(cwd~, id~) => {
      let (cmd, codex) = @codex.update(
        locale=model.locale,
        dispatch.map(msg => Codex(channel=model.focused, msg)),
        @codex.Msg::start_draft(id, cwd),
        model.codex,
        model.focused,
        url => open_external_link(dispatch, url),
      )
      (
        cmd,
        {
          ..model,
          screen: Codex,
          sidebar_open: model.sidebar_open && !model.narrow,
          codex,
        },
      )
    }
    CodexOpenThread(thread_id) => {
      let (cmd, codex) = @codex.update(
        locale=model.locale,
        dispatch.map(msg => Codex(channel=model.focused, msg)),
        @codex.Msg::open_thread(thread_id),
        model.codex,
        model.focused,
        url => open_external_link(dispatch, url),
      )
      (
        cmd,
        {
          ..model,
          screen: Codex,
          sidebar_open: model.sidebar_open && !model.narrow,
          codex,
        },
      )
    }
    CodexArchiveThread(thread_id) => {
      let (cmd, codex) = @codex.update(
        locale=model.locale,
        dispatch.map(msg => Codex(channel=model.focused, msg)),
        @codex.Msg::archive_thread(thread_id),
        model.codex,
        model.focused,
        url => open_external_link(dispatch, url),
      )
      (cmd, { ..model, codex, })
    }
    CodexUnarchiveThread(thread_id) => {
      let (cmd, codex) = @codex.update(
        locale=model.locale,
        dispatch.map(msg => Codex(channel=model.focused, msg)),
        @codex.Msg::unarchive_thread(thread_id),
        model.codex,
        model.focused,
        url => open_external_link(dispatch, url),
      )
      (cmd, { ..model, codex, })
    }
    Codex(channel~, msg) => {
      // A reply, approval request, or status event belongs to the host that
      // produced it. Device focus is the root authority boundary.
      if channel != model.focused {
        return (@cmd.none, model)
      }
      if model.codex_project_adoption_pending() && msg.is_account_action() {
        return (@cmd.none, model)
      }
      let (cmd, codex) = @codex.update(
        locale=model.locale,
        dispatch.map(next => Codex(channel~, next)),
        msg,
        model.codex,
        channel,
        url => open_external_link(dispatch, url),
      )
      let model = model.with_codex(codex)
      // The Codex transcript renders a failed restore as its notice; on any
      // other screen, such as the archived page Restore runs from, it is a
      // toast.
      match msg.restore_failure(locale=model.locale) {
        Some(message) if !(model.screen is Codex) => {
          let (toast, model) = model.notify_error(dispatch, message)
          (@cmd.batch([cmd, toast]), model)
        }
        _ => (cmd, model)
      }
    }
    ToggleSidebar =>
      (@cmd.none, { ..model, sidebar_open: !model.sidebar_open, })
    CloseSidebar => (@cmd.none, { ..model, sidebar_open: false, })
    SidebarModeSelected(sidebar_mode) => {
      guard model.work_available() else {
        return (@cmd.none, { ..model, sidebar_mode: ChatMode, })
      }
      if model.mode_switch_moves_column(sidebar_mode) {
        let location : @routes.Location = match sidebar_mode {
          ChatMode => { device: None, target: Cloud, }
          WorkMode => { device: model.console.page_device, target: ChatNew, }
        }
        let next = if sidebar_mode is WorkMode {
          { ..model, selected_conversation: None, }
        } else {
          model
        }
        let (cmd, next) = enter_location(
          dispatch,
          next,
          location,
          replace=false,
        )
        (
          cmd,
          {
            ..next,
            sidebar_mode,
            sidebar_revealed: None,
            sidebar_open: model.sidebar_open,
          },
        )
      } else {
        (@cmd.none, { ..model, sidebar_mode, })
      }
    }
    // A conversation already on screen has claimed the list, and a Cloud
    // destination shows the Chat list; the stored pick only decides what any
    // other empty page shows.
    SidebarModeLoaded(sidebar_mode) =>
      if !model.work_available() {
        (@cmd.none, { ..model, sidebar_mode: ChatMode, })
      } else if model.sidebar_revealed is None &&
        !(model.navigation.location is Some(location) &&
        location.target.is_cloud()) {
        (@cmd.none, { ..model, sidebar_mode, })
      } else {
        (@cmd.none, model)
      }
    WindowFocusChanged(focused) => {
      // Returning to a visible transcript marks its completed turn read.
      // Permission questions remain actionable until answered and therefore
      // continue to contribute to the independently derived badge count.
      let model = { ..model, window_focused: focused, }
      let cmd = if focused &&
        desired_browser_view(model) is Some(id) &&
        model.browser_pane.shown == Some(id) {
        // Reassert visibility when focus returns from the native page. On
        // Windows the host also restores its stacking above the main browser,
        // without taking keyboard focus away from the composer.
        browser_set_visible(dispatch, id, true)
      } else {
        @cmd.none
      }
      (cmd, model.mark_visible_conversation_read())
    }
    PageVisibilityChanged(hidden~) =>
      if hidden {
        (@cmd.none, { ..model, page_hidden: true, })
      } else {
        let devices = model.devices.map(dev => {
          if dev.reconnect_paused {
            if dev.bridge is Connected || dev.bridge is HostIncompatible {
              { ..dev, reconnect_paused: false, }
            } else {
              {
                ..dev,
                reconnect_attempt: dev.reconnect_attempt + 1,
                reconnect_paused: false,
              }
            }
          } else {
            dev
          }
        })
        (@cmd.none, { ..model, page_hidden: false, devices, })
      }
    ViewportResized(width~) => {
      // A minimized native window can report an empty client area.
      guard width > 0 else { return (@cmd.none, model) }
      let narrow = width <= NarrowBreakpoint
      // The embedded viewer only learns its host's size through layout(),
      // so any resize while a document is up remeasures it — same-side
      // resizes included (a rotation changes the host without crossing the
      // breakpoint).
      let cmds = if model.right_panel_open &&
        @dock.active_file(model.dock_state()) is Some(_) {
        [@fileeditor.request_viewer_remeasure()]
      } else {
        []
      }
      // A horizontal resize can move the right-anchored browser pane
      // without resizing it (`--editor-width` is fixed pixels after a
      // drag): its ResizeObserver stays silent and the geometry signature
      // never changes, so the resize itself must trigger the re-measure.
      if desired_browser_view(model) is Some(_) {
        cmds.push(measure_browser_pane(dispatch))
      }
      let cmd = @cmd.batch(cmds)
      if narrow == model.narrow {
        (cmd, model)
      } else if narrow {
        (
          cmd,
          {
            ..model,
            narrow,
            sidebar_open_before_drawer: model.sidebar_open,
            sidebar_open: false,
          },
        )
      } else {
        (
          cmd,
          { ..model, narrow, sidebar_open: model.sidebar_open_before_drawer, },
        )
      }
    }
    TestApiConnection(model_id) =>
      model.test_api_connection(dispatch, model_id~)
    ApiConnectionProbed(attempt, reply) => {
      guard model.api_connection_probe is Some(probe) &&
        probe.attempt == attempt &&
        probe.reply is None else {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        {
          ..model,
          api_connection_probe: Some({ ..probe, reply: Some(reply), }),
        },
      )
    }
    SaveApiKey => {
      guard model.host_settings() is Some({ endpoint, .. }) else {
        return (@cmd.none, model)
      }
      let api_key = model.setup_api_key.trim().to_owned()
      if api_key.is_empty() {
        (@cmd.none, model)
      } else {
        match endpoint.provider {
          // The key goes straight to the host's store; the mirror keeps
          // only its presence. The save never navigates — it lands on
          // whatever page the form (Settings or the modal over any screen)
          // was open over. A save that completes the setup retires the
          // modal optimistically; one that leaves it incomplete (Custom
          // with no URL yet) keeps the modal up mid-setup. A failed save
          // comes back as a toast.
          MoonBit365 => (@cmd.none, model)
          Deepseek | Glm | OpenRouter | Custom as provider => {
            let next = {
              ..model.edit_host_endpoint({
                ..endpoint,
                providers: endpoint.providers.insert(provider, {
                  ..endpoint.config(provider),
                  has_api_key: true,
                }),
              }),
              setup_api_key: "",
            }
            let next = next.settle_api_setup()
            (
              @cmd.batch([
                push_host_settings(
                  dispatch,
                  model.focused,
                  api_key_settings_patch(provider, api_key),
                  model.focused_connection_generation(),
                ),
                next.api_setup_dialog(
                  model.focused,
                  was_open=model.api_setup_open,
                ),
              ]),
              next,
            )
          }
        }
      }
    }
    OpenDownloads => {
      let (cmd, downloads) = model.downloads.open(fetch_downloads(dispatch))
      (cmd, { ..model, downloads, })
    }
    OpenAddDevice => {
      let (cmd, downloads) = model.downloads.open_add_device(
        fetch_downloads(dispatch),
      )
      (cmd, { ..model, downloads, })
    }
    Downloads(msg) =>
      (@cmd.none, { ..model, downloads: @downloads.Model::update(msg), })
    OpenSchedules => open_schedules(dispatch, model)
    SchedulePage(msg) => update_schedules(dispatch, msg, model)
    OpenSkills =>
      open_skills_library(dispatch, {
        ..model,
        management_dialog: Some(Skills),
      })
    Skills(msg) => {
      let (page_cmd, skills, outcome) = model.skills.handle(
        dispatch.map(next => Skills(next)),
        msg,
        model.skills_input(),
      )
      let model = { ..model, skills, }
      match outcome {
        // A settled skill operation changed a library the root owns; what
        // the page shows must come from its source, not a client-side guess.
        Some(LibraryChanged(library~)) =>
          (
            @cmd.batch([
              page_cmd,
              if model
                .skills_library_choices()
                .any(choice => choice.library == library && choice.available) {
                fetch_skills_library(dispatch, library, model.locale)
              } else {
                @cmd.none
              },
            ]),
            model,
          )
        Some(LibrarySelected(_)) => {
          let (open_cmd, model) = open_skills_library(dispatch, model)
          (@cmd.batch([page_cmd, open_cmd]), model)
        }
        None => (page_cmd, model)
      }
    }
    Send | SendFollowup(_) | SendInBackground | SendArtifactFollowup => {
      // Re-pinning is for the reader of this conversation's transcript.
      let scroll = if msg is SendInBackground {
        @cmd.none
      } else {
        @transcript_component.scroll_to_latest()
      }
      let followup = match msg {
        SendFollowup(choice) => Some(choice)
        _ => None
      }
      let followup_behavior = match msg {
        SendFollowup(@composer.SteerNow) => FollowupSteer
        SendFollowup(@composer.QueueNext) => FollowupQueue
        _ => model.followup_behavior()
      }
      guard model.active_conversation() is Some(conv) else {
        return (@cmd.none, model)
      }
      if conv.is_archived_read_only() || model.scheduled_session_read_only(conv) {
        return (@cmd.none, model)
      }
      // A large selection is not allowed to degrade to a prompt marker while
      // its immutable JSONL snapshot is still being written.
      if conv.pending_semantic_submission is Some(_) || conv.saving_queue_edit() {
        return (@cmd.none, model)
      }
      let checkout = model.conversation_placement(conv)
      // The outgoing prompt is the typed text with the chips folded in as the
      // `<user_mentions>` envelope. The envelope is itself valid prompt
      // content, so an explicitly attached chip can be sent without text.
      let task = @composer.Draft::{
          images: conv.images,
          task: conv.task,
          mentions: conv.mentions,
        }
        .prompt()
        .trim()
        .to_owned()
      // A failed artifact follow-up can be retried from its button. Only
      // composer submissions have a draft to restore after a refusal.
      let (draft, draft_mentions) = if msg is SendArtifactFollowup {
        ("", [])
      } else {
        (conv.task, conv.mentions)
      }
      let sendable = conv.prompt_ready() &&
        conv.draft_sendable() &&
        model.bridge_state() is Connected &&
        model.api_ready() &&
        checkout is Some(placement) &&
        !(placement is @interop.MissingWorktree(..))
      let large_reference = conv.mentions
        .iter()
        .filter_map(mention => {
          if mention.ref_ is @mention_context.SemanticSearch(reference) &&
            !reference.is_inlineable() {
            Some(reference)
          } else {
            None
          }
        })
        .nth(0)
      if sendable && large_reference is Some(reference) {
        let (model, submission_id) = model.allocate_submission_id()
        // The composer freezes on `pending_semantic_submission` so repeated
        // clicks are ignored while the Host writes the immutable snapshot.
        let pending_semantic_submission : PendingSemanticSubmission = {
          submission_id,
          reference,
          task: conv.task,
          mentions: conv.mentions.copy(),
          followup,
        }
        return (
          pending_semantic_submission.materialize(dispatch, {
            channel: conv.device,
            session: conv.session_id,
          }),
          model.replace_conversation({
            ..conv,
            pending_semantic_submission: Some(pending_semantic_submission),
          }),
        )
      }
      if !sendable {
        (@cmd.none, model)
      } else if conv.is_running() {
        // Submitting while this conversation's turn runs steers it: the text
        // is folded into the running turn at its next step boundary and
        // echoed back as a `steer_applied` event. A turn being cancelled
        // cannot be steered — the steer could outlive the dying turn in the
        // engine's queue and contaminate a later prompt — so the text stays
        // in the composer.
        if conv.run is Open(run_id~, stage~) && !(stage is Cancelling) {
          if conv.queue_edit is Some(Editing(id~)) {
            return (
              queue_openseek(
                locale=model.locale,
                dispatch,
                model.focused,
                conv.session_id,
                @protocol.QueueEdit(
                  id~,
                  text=task,
                  images=conv.images.map(image => image.url),
                ),
                run_id,
              ),
              // Freeze this edit until the RPC settles. Both UI and update
              // guards reject repeated saves without replacing its draft.
              model.replace_conversation({
                ..conv,
                queue_edit: Some(
                  Saving(id~, run_id~, mentions=conv.mentions.copy()),
                ),
              }),
            )
          }
          let (model, submission_id) = model.allocate_submission_id()
          let conv = conv.enqueue_steer(
            submission_id,
            Some(run_id),
            task,
            draft,
            draft_mentions,
            followup_behavior,
            images=conv.images,
          )
          let command = if followup_behavior is FollowupQueue {
            queue_openseek(
              locale=model.locale,
              dispatch,
              model.focused,
              conv.session_id,
              @protocol.QueueAdd(
                id=submission_id,
                text=task,
                images=conv.images.map(image => image.url),
              ),
              run_id,
            )
          } else {
            steer_openseek(
              dispatch,
              model.focused,
              conv.session_id,
              submission_id,
              task,
              run_id,
              images=conv.images.map(image => image.url),
            )
          }
          (
            @cmd.batch([command, scroll]),
            {
              ..model.replace_conversation({
                ..conv,
                task: "",
                images: [],
                mentions: [],
                composer_draft_present: false,
              }),
            },
          )
        } else {
          (@cmd.none, model)
        }
      } else if !(conv.controls.compaction is NotCompacting) {
        // A prompt submitted mid-compaction would sit in the serve engine's
        // queue behind it, where Stop (which cancels only the compaction)
        // cannot reach it — the user's cancel would not stop the submitted
        // work. A queued or just-requested compaction is the same gap one
        // step earlier: the command is on its way and compaction_started has
        // not yet arrived. The draft stays in the composer until the
        // compaction settles.
        (@cmd.none, model)
      } else {
        let (model, submission_id) = model.allocate_submission_id()
        // The worktree launch mode acts until a create has bound the
        // conversation; the eligibility must survive a rejected setup
        // attempt (see `wants_fresh_worktree`). Read before the pending
        // prompt below mutates the conversation.
        let fresh_worktree = conv.wants_fresh_worktree()
        let conv = {
          ..conv,
          pending_prompt: Some({
            submission_id,
            draft,
            mentions: draft_mentions.copy(),
            images: conv.images,
          }),
        }
        let next = {
          ..conv,
          task: "",
          images: [],
          mentions: [],
          composer_draft_present: false,
          run: Starting(submission_id~),
          // A turn starts from nothing observed. That includes the terminal
          // floor: the store may have advanced through an external CLI while
          // this page was idle, so only the real Started seam's causal
          // snapshot may establish this run's predecessor terminal.
          turn: RunState::for_run(conv.durable_frontier()),
          // The submit is the moment this run began as far as the user is
          // concerned: the wait they are watching starts here, not at the
          // host's `started`.
          run_started_ms: Some(@interop.now_ms()),
          // The session records what this turn runs on; a later pick in a
          // new chat must not move it.
          reasoning: Some(model.conversation_reasoning(conv)),
        }
        // The worktree launch mode's first submit creates the environment
        // (the host names it, binds this conversation) and starts inside
        // it, as one command; every other submit is a plain start — a
        // bound session's cwd comes from the host's registry.
        let payload = start_payload(
          task,
          conv.engine_model,
          model.conversation_reasoning(conv),
          model.max_steps,
          conv.session_id,
          submission_id,
          workspace=conv.project(),
          approval=model.approval_for(conv.device, conv.session_id),
          system_prompt?=conv.system_prompt,
          images=conv.images.map(image => image.url),
        )
        let start_cmd = if fresh_worktree &&
          conv.workspace is Project(root=workspace) {
          start_in_new_worktree(
            locale=model.locale,
            dispatch,
            model.focused,
            payload,
            workspace,
          )
        } else {
          start_openseek(
            dispatch,
            model.focused,
            payload,
            workspace=conv.project(),
          )
        }
        // Re-pin now, before the durable User item arrives, so the early
        // streamed work is visible even if the reader had scrolled up.
        (@cmd.batch([start_cmd, scroll]), model.replace_conversation(next))
      }
    }
    Stop => {
      guard model.active_conversation() is Some(conv) else {
        return (@cmd.none, model)
      }
      if conv.run is Open(run_id~, ..) {
        (
          cancel_openseek(locale=model.locale, dispatch, model.focused, run_id),
          model.replace_conversation({
            ..conv,
            run: Open(run_id~, stage=Cancelling),
          }),
        )
      } else {
        (@cmd.none, model)
      }
    }
    CloudMcpNotification(event) => {
      guard model.is_desktop else { return (@cmd.none, model) }
      match event {
        Questions(account~, snapshot~) =>
          update(
            dispatch,
            CloudQuestions(account~, @user_questions.Snapshot(snapshot)),
            model,
          )
        Input(account~, session~, text~, id~) =>
          update_cloud(
            dispatch,
            @cloud.QuestionInput(account~, session~, text~, id~),
            model,
          )
      }
    }
    CloudQuestions(account~, msg) => {
      guard model.account.map(a => a.user.user_id) == Some(account) else {
        return (@cmd.none, model)
      }
      let (command, questions) = model.cloud_questions.update(
        msg,
        Local,
        dispatch.map(msg => CloudQuestions(account~, msg)),
        submit=(answer, emit) => {
          if model.browser_questions is Some(browser) {
            return browser.answer(account, answer, dispatch, emit)
          }
          @cmd.attempt(
            result => {
              match result {
                Ok(snapshot) => emit(@user_questions.Snapshot(snapshot))
                Err(error) =>
                  emit(
                    @user_questions.Failed(
                      request=answer.id,
                      error=@interop.bridge_error_text(error),
                    ),
                  )
              }
            },
            () => {
              let reply = @interop.bridge_request(
                Local,
                @commands.cloud_mcp,
                @protocol.CloudMcpRequest::Answer(account~, answer~),
              )
              @json.from_json(reply)
            },
          )
        },
      )
      (command, { ..model, cloud_questions: questions, })
    }
    UserQuestions(channel~, connection_generation~, msg) => {
      guard model.device_state(channel) is Some(device) &&
        device.connection_generation == connection_generation else {
        return (@cmd.none, model)
      }
      let (command, questions) = device.questions.update(
        msg,
        channel,
        dispatch.map(msg => UserQuestions(channel~, connection_generation~, msg)),
      )
      (command, model.replace_device({ ..device, questions, }))
    }
    // Answering is refused once already answered, so a double click cannot
    // send two decisions for one question. The card is marked rather than
    // removed: it comes off screen when the engine says the question settled,
    // which is the only evidence the answer arrived.
    ApprovalAnswered(allow~) => {
      guard model.active_conversation() is Some(conv) &&
        conv.pending_approval is Some(pending) &&
        !pending.answered else {
        return (@cmd.none, model)
      }
      (
        approve_openseek(
          locale=model.locale,
          dispatch,
          model.focused,
          conv.session_id,
          pending.id,
          pending.run_id,
          allow~,
        ),
        model.replace_conversation({
          ..conv,
          pending_approval: Some({ ..pending, answered: true, }),
        }),
      )
    }
    ApprovalAnswerFailed(channel~, session~, id~) => {
      guard model.find_conversation(channel, session) is Some(conv) &&
        conv.pending_approval is Some(pending) &&
        pending.id == id else {
        return (@cmd.none, model)
      }
      if model.device_state(channel) is Some(device) &&
        device.approval_snapshot is Some(snapshot) &&
        snapshot.approvals.any(item => {
          item.session == session &&
          item.approval.id == id &&
          item.approval.run_id == pending.run_id &&
          item.approval.answered
        }) {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        model.replace_conversation({
          ..conv,
          pending_approval: Some({ ..pending, answered: false, }),
        }),
      )
    }
    NewChatRequested => {
      let target = if model.codex_work_selected() {
        model.codex
        .active_placement(model.focused)
        .bind(p => p.project_root())
        .map(project => (model.focused, project))
      } else {
        model
        .conversation_selection()
        .map(selection => (selection.channel, selection.workspace))
      }
      let mode : @sidebar.Mode = if !model.codex_work_selected() &&
        (
          model.cloud_identity() is Some(_) ||
          model.cloud_draft_identity() is Some(_)
        ) {
        ChatMode
      } else if target is Some((channel, project)) {
        if model
          .device_state(channel)
          .map_or(false, dev => dev.is_chat_workspace(project)) {
          ChatMode
        } else {
          WorkMode
        }
      } else {
        model.sidebar_mode
      }
      if mode is @sidebar.WorkMode {
        match target {
          Some((channel, project)) =>
            update(dispatch, NewChatIn(channel, Some(project)), model)
          None => update(dispatch, NewChat, model)
        }
      } else {
        update(dispatch, CloudAction(@cloud.Create), model)
      }
    }
    TranscriptLinkOpened(slot~, path~) => {
      guard model.transcript_slot().map(current => current.key()) == Some(slot) else {
        return (@cmd.none, model)
      }
      update_msg(dispatch, OpenFile(path), model)
    }
    TranscriptLocationOpened(slot~, target) => {
      guard model.transcript_slot().map(current => current.key()) == Some(slot) else {
        return (@cmd.none, model)
      }
      if model.cloud_selected() {
        guard model.cloud_identity() is Some(owner) else {
          return (@cmd.none, model)
        }
        return open_cloud_file(
          dispatch,
          model,
          owner,
          target.file,
          target.range,
        )
      }
      update_msg(
        dispatch,
        JumpToLocation(
          path=target.file,
          range=target.range,
          annotation=target.annotation,
        ),
        model,
      )
    }
    NewChat => {
      if model.at_blank_new_page() {
        return (@cmd.none, model)
      }
      let model = model.request_new_navigation()
      // A fresh conversation can start at any time: the current one keeps
      // running in the background and stays one sidebar click away. It lands
      // in the active workspace — the one the on-screen conversation uses —
      // and starts with whichever agent the model chip was last picked from.
      let model = { ..model, selected_conversation: None, }
      if model.default_agent is CodexAgent {
        new_codex_chat(
          dispatch,
          model,
          model.focused_device().bind(dev => dev.active_project),
        )
      } else {
        (
          rotate_session(dispatch, model.focused, model.navigation.revision),
          { ..model, loading_conversation: None, },
        )
      }
    }
    NewChatIn(channel, workspace) => {
      let blank = model.at_blank_new_page()
      let current_project = if model.screen is Codex {
        @resource.of_path(model.focused, model.codex.new_thread_cwd())
      } else {
        model.active_conversation().map(conv => conv.project())
      }
      if blank && model.focused == channel && current_project == workspace {
        return (@cmd.none, model)
      }
      // Moving a blank entry to a project keeps the engine already visible,
      // even if a deep link differs from the remembered default agent.
      let use_codex = if blank {
        model.screen is Codex
      } else {
        model.default_agent is CodexAgent
      }
      let model = model.request_new_navigation()
      // A workspace section's own "new chat": the fresh conversation lands in
      // that project, and the workspace stays active for the next one. The
      // sidebar components reveal the active row themselves, so no disclosure
      // state needs unfolding here. The explicit channel lets this handler
      // move device selection before creating the chat.
      guard model.device_state(channel) is Some(_) else {
        return (@cmd.none, model)
      }
      let (focus_cmd, model) = focus_channel(dispatch, model, channel)
      let model = {
        ..model.with_active_project(workspace),
        selected_conversation: None,
        loading_conversation: None,
      }
      let (start_cmd, model) = if use_codex {
        new_codex_chat(dispatch, model, workspace)
      } else {
        (rotate_session(dispatch, channel, model.navigation.revision), model)
      }
      (@cmd.batch([focus_cmd, start_cmd]), model)
    }
    ToggleWorktreeMode => {
      // One predicate with the chip that offers this — see
      // `can_choose_launch_mode`. Two spellings of "may still choose" is how
      // the toggle stayed live through a placement chain the chip had
      // already committed to.
      //
      // The chip decides only THIS conversation. The workspace's default for
      // future chats is its own durable setting, edited on the workspace
      // settings page — a per-chat exception must not silently rewrite it.
      guard model.active_conversation() is Some(conv) else {
        return (@cmd.none, model)
      }
      if model.can_choose_launch_mode(conv) && conv.workspace is Project(..) {
        (
          @cmd.none,
          model.replace_conversation({
            ..conv,
            worktree_mode: !conv.worktree_mode,
          }),
        )
      } else {
        (@cmd.none, model)
      }
    }
    RetryWorktreePlacement => {
      guard model.active_conversation() is Some(conv) &&
        model.conversation_placement(conv) is None &&
        model.device_state(conv.device) is Some(dev) else {
        return (@cmd.none, model)
      }
      let workspace = conv.project()
      let request_generation = dev.worktrees_request_generation + 1
      (
        fetch_worktrees(
          dispatch,
          conv.device,
          workspace,
          dev.connection_generation,
          request_generation,
        ),
        model.replace_device({
          ..dev,
          worktrees_request_generation: request_generation,
        }),
      )
    }
    RepairWorktree => {
      guard model.active_conversation() is Some(conv) else {
        return (@cmd.none, model)
      }
      guard model.conversation_placement(conv)
        is Some(@interop.MissingWorktree(..)) &&
        conv.workspace is Worktree(project=workspace, ..) else {
        return (@cmd.none, model)
      }
      (
        repair_worktree_cmd(
          locale=model.locale,
          dispatch,
          conv.device,
          workspace.path,
          conv.session_id,
        ),
        model,
      )
    }
    ConfirmArchiveDiscard =>
      match model.archive_confirm {
        Some(confirm) => {
          // The dialog's confirm IS the force: retry the archive discarding
          // the worktree's uncommitted changes. Same generation dance as
          // the plain archive click.
          guard model.device_state(confirm.channel) is Some(dev) else {
            return (
              @dialog.close("chat-worktree-archive-dialog"),
              { ..model, archive_confirm: None, },
            )
          }
          let sessions_request_generation = dev.sessions_request_generation + 1
          let archived_request_generation = dev.archived_request_generation + 1
          (
            @cmd.batch([
              @dialog.close("chat-worktree-archive-dialog"),
              archive_session(
                dispatch,
                confirm.channel,
                confirm.session,
                dev.connection_generation,
                sessions_request_generation,
                archived_request_generation,
                force=true,
              ),
            ]),
            {
              ..model.replace_device({
                ..dev,
                sessions_request_generation,
                archived_request_generation,
              }),
              archive_confirm: None,
            },
          )
        }
        None => (@cmd.none, model)
      }
    CancelArchiveDiscard => (@cmd.none, { ..model, archive_confirm: None, })
    ConfirmDeleteSession =>
      match model.delete_confirm {
        Open(CloudDelete(account~, session~, ..)) => {
          guard model.cloud.user_id == Some(account) else {
            return (
              @cmd.none,
              { ..model, delete_confirm: model.delete_confirm.close(), },
            )
          }
          update_cloud(dispatch, @cloud.Delete(session), {
            ..model,
            delete_confirm: model.delete_confirm.close(),
          })
        }
        Open(HostDelete(confirm)) => {
          guard model.device_state(confirm.channel) is Some(dev) else {
            return (
              @cmd.none,
              { ..model, delete_confirm: model.delete_confirm.close(), },
            )
          }
          let sessions = match confirm.target {
            LiveChat(checkout~) =>
              return (
                // Confirming agrees to exactly what the dialog showed.
                delete_session(dispatch, confirm.channel, confirm.key, checkout),
                {
                  ..model,
                  delete_confirm: model.delete_confirm.close(),
                  // The delete can still come back to be confirmed again.
                  delete_pending: Some((confirm.channel, confirm.key)),
                  deletes_in_flight: model.confirm_delete(
                    confirm.channel,
                    confirm.key,
                    LiveRecord,
                    dev.sessions,
                  ),
                },
              )
            ArchivedChat(sessions~) => sessions
          }
          let archived_request_generation = dev.archived_request_generation + 1
          (
            delete_archived_session(
              dispatch,
              confirm.channel,
              confirm.key,
              sessions,
              dev.connection_generation,
              archived_request_generation,
            ),
            {
              ..model.replace_device({ ..dev, archived_request_generation, }),
              delete_confirm: model.delete_confirm.close(),
              // The host can announce the deletion before this reply, which
              // the announcement then makes stale.
              deletes_in_flight: model.confirm_delete(
                confirm.channel,
                confirm.key,
                ArchivedRecord,
                dev.archived,
              ),
            },
          )
        }
        Empty | Closed(_) => (@cmd.none, model)
      }
    // Closing the dialog leaves `delete_pending` alone. No question is out
    // while a dialog is open, and the confirm button's click also reaches the
    // backdrop: that second message must not drop the delete's own answer.
    CancelDeleteSession =>
      (@cmd.none, { ..model, delete_confirm: model.delete_confirm.close(), })
    SessionRotated(owner) => {
      guard model.cloud_identity() is None &&
        (
          model.navigation.new_chat_requested ||
          !model.navigation.location.map_or(false, location => {
            location.target.is_cloud()
          })
        ) else {
        return (@cmd.none, model)
      }
      // A delayed rotation is owned by the channel that requested it. A focus
      // switch overtakes it; activating the old owner's id here would yank the
      // user back to the host they already left.
      // A chat happens in a project. A rotation that arrives with none to
      // land in — every project was detached while it was in flight — has
      // nowhere to put the fresh session, and the view stays on onboarding.
      guard owner.channel == model.focused &&
        model.device_state(owner.channel) is Some(dev) &&
        dev.target_project() is Some(project) else {
        return (@cmd.none, model)
      }
      let existing = model.find_conversation(owner.channel, owner.session)
      let activated = model
        .activate(owner.channel, owner.session, project)
        .with_active_project(Some(project))
      // A rotation creates the conversation, so stamp it with the workspace
      // it was asked into and that workspace's saved default. An existing
      // conversation keeps its own choice if the reply is replayed.
      let conversations = activated.conversations.map(conv => {
        if conv.device == owner.channel &&
          conv.session_id == owner.session &&
          conv.messages.is_empty() &&
          !conv.is_running() {
          {
            ..conv,
            workspace: Project(root=project),
            worktree_mode: if existing is Some(existing) {
              existing.worktree_mode
            } else {
              dev.default_worktree_mode(project)
            },
          }
        } else {
          conv
        }
      })
      (
        @cmd.none,
        {
          ..activated,
          conversations,
          screen: Chat,
          loading_conversation: None,
        },
      )
    }
    Ssh(msg) => update_ssh(dispatch, msg, model)
    PickProject(channel) => {
      // Focus moves for the surrounding UI, while the picker itself keeps
      // `channel` as its owner through every later navigation and confirm.
      guard model.device_state(channel) is Some(_) &&
        model.can_pick_project(channel) else {
        return (@cmd.none, model)
      }
      let (focus_cmd, model) = focus_channel(dispatch, model, channel)
      // Retire Quick Open first. The picker's capture-phase keys claim Enter
      // and Escape for the browse session, so a palette left standing would
      // paint over the picker while every keystroke went to the picker behind
      // it. The palette holds nothing worth preserving — unlike the picker's
      // own browse position, which is why it refuses to reopen over itself.
      let (quick_open_cmd, quick_open) = model.quick_open.close()
      let (browse_cmd, picker) = @project_picker.State::open(
        channel,
        dispatch.map(msg => ProjectPicker(msg)),
      )
      (
        @cmd.batch([focus_cmd, quick_open_cmd, browse_cmd]),
        {
          ..model,
          // A newer project choice supersedes any outstanding chat allocation.
          // Its directory may still be created, but its reply must not adopt it.
          quick_open,
          project_picker: Some(picker),
        },
      )
    }
    AddProjectRequested =>
      // The chord acts on the focused device, like the sidebar section's ＋.
      // While the picker is already open it does nothing: restarting the
      // browse would yank the listing back to home mid-navigation.
      if model.project_picker is Some(_) {
        (@cmd.none, model)
      } else {
        update(dispatch, PickProject(model.focused), model)
      }
    ProjectPicker(msg) => {
      // SSH closes the native picker while keeping its browse state to resume.
      if msg is @project_picker.Close && model.project_picker is None {
        return (@cmd.none, model)
      }
      // A suspended picker still owns its outstanding browse reply. Retain
      // that reply so cancelling SSH returns to a usable directory listing.
      if model.project_picker is None &&
        model.ssh_ui.return_picker is Some(picker) {
        let (cmd, next, _) = @project_picker.State::handle(
          locale=model.locale,
          picker,
          dispatch.map(msg => ProjectPicker(msg)),
          msg,
        )
        return (
          cmd,
          { ..model, ssh_ui: { ..model.ssh_ui, return_picker: next, }, },
        )
      }
      let model = if msg is @project_picker.Close {
        { ..model, ssh_ui: { ..model.ssh_ui, pick_after_connect: None, }, }
      } else {
        model
      }
      match model.project_picker {
        Some(picker) => {
          let (cmd, next, outcome) = @project_picker.State::handle(
            locale=model.locale,
            picker,
            dispatch.map(msg => ProjectPicker(msg)),
            msg,
          )
          let model = {
            ..model,
            project_picker: next,
            ssh_ui: {
              ..model.ssh_ui,
              pick_after_connect: if next is None {
                None
              } else {
                model.ssh_ui.pick_after_connect
              },
            },
          }
          match outcome {
            None => (cmd, model)
            // A failed browse or create leaves the previous listing usable.
            Some(@project_picker.Outcome::Failed(message)) => {
              let (toast, model) = model.notify_error(dispatch, message)
              (@cmd.batch([cmd, toast]), model)
            }
            // Confirm registers the directory the host last listed — always
            // something it confirmed exists — never raw pasted text; a paste
            // navigates (and validates) first. The pending adoption later
            // focuses the project the add committed.
            Some(@project_picker.Outcome::Picked(channel, path)) => {
              let (add_cmd, next) = adopt_picked_directory(
                dispatch, channel, path, model,
              )
              (@cmd.batch([cmd, add_cmd]), next)
            }
          }
        }
        None => (@cmd.none, model)
      }
    }
    RemoveProject(channel, path) =>
      // The row itself leaves with the registry commit broadcast; its open
      // "…" menu is component state and leaves with the keyed row.
      if @resource.belongs_to(path, channel) {
        (remove_project(dispatch, channel, path.path), model)
      } else {
        (@cmd.none, model)
      }
    OpenWorkspaceSettings(channel, workspace) =>
      (
        @cmd.none,
        {
          ..model,
          workspace_settings_dialog: Some({
            target: { channel, workspace, },
            pending_save: None,
            error: None,
          }),
        },
      )
    CloseWorkspaceSettings =>
      (@cmd.none, { ..model, workspace_settings_dialog: None, })
    WorkspaceDefaultModeChosen(channel, workspace, value) => {
      guard model.device_state(channel) is Some(dev) else {
        return (@cmd.none, model)
      }
      let worktree_mode = value == "worktree"
      // Apply optimistically under a fresh token, so a slower list reply
      // cannot roll the dialog's select back; the commit broadcast lands on a
      // newer token still. The failure path re-reads the disk state.
      let request_generation = dev.workspace_settings_request_generation + 1
      (
        save_workspace_settings(
          dispatch,
          channel,
          workspace,
          connection_generation=dev.connection_generation,
          request_generation~,
          worktree_mode~,
        ),
        model
        .begin_workspace_settings_save(channel, workspace, request_generation)
        .replace_device({
          ..dev.with_workspace_settings(
            workspace,
            worktree_mode,
            generation=request_generation,
          ),
          workspace_settings_request_generation: request_generation,
        }),
      )
    }
    WorkspaceSubmodulesChosen(channel, workspace, value) => {
      guard model.device_state(channel) is Some(dev) &&
        dev.workspace_settings_row(workspace) is Some(row) else {
        return (@cmd.none, model)
      }
      let checkout_submodules = match value {
        "checkout" => true
        "skip" => false
        _ => return (@cmd.none, model)
      }
      // Preserve the workspace's launch mode locally and patch only the
      // submodule field on disk. The generation fence has the same job as
      // the launch-mode edit above: an older read cannot undo this choice.
      let request_generation = dev.workspace_settings_request_generation + 1
      (
        save_workspace_settings(
          dispatch,
          channel,
          workspace,
          connection_generation=dev.connection_generation,
          request_generation~,
          checkout_submodules~,
        ),
        model
        .begin_workspace_settings_save(channel, workspace, request_generation)
        .replace_device({
          ..dev.with_workspace_settings(
            workspace,
            row.worktree_mode,
            generation=request_generation,
            checkout_submodules~,
          ),
          workspace_settings_request_generation: request_generation,
        }),
      )
    }
    WorkspaceSubmoduleTimeoutChosen(channel, workspace, value) => {
      guard model.device_state(channel) is Some(dev) &&
        dev.workspace_settings_row(workspace) is Some(row) else {
        return (@cmd.none, model)
      }
      let submodule_checkout_timeout_seconds = match value {
        "5" => 5
        "10" => 10
        "30" => 30
        "60" => 60
        _ => return (@cmd.none, model)
      }
      // Patch only the timeout and keep both neighboring workspace choices.
      // A fresh generation prevents an older read from undoing this select.
      let request_generation = dev.workspace_settings_request_generation + 1
      (
        save_workspace_settings(
          dispatch,
          channel,
          workspace,
          connection_generation=dev.connection_generation,
          request_generation~,
          submodule_checkout_timeout_seconds~,
        ),
        model
        .begin_workspace_settings_save(channel, workspace, request_generation)
        .replace_device({
          ..dev.with_workspace_settings(
            workspace,
            row.worktree_mode,
            generation=request_generation,
            checkout_submodules=row.checkout_submodules,
            submodule_checkout_timeout_seconds~,
          ),
          workspace_settings_request_generation: request_generation,
        }),
      )
    }
    ArchiveSession(channel, session_id) => {
      // Archiving acts on the row's own device and never moves focus.
      guard model.device_state(channel) is Some(dev) else {
        return (@cmd.none, model)
      }
      let sessions_request_generation = dev.sessions_request_generation + 1
      let archived_request_generation = dev.archived_request_generation + 1
      (
        archive_session(
          dispatch,
          channel,
          session_id,
          dev.connection_generation,
          sessions_request_generation,
          archived_request_generation,
        ),
        model.replace_device({
          ..dev,
          sessions_request_generation,
          archived_request_generation,
        }),
      )
    }
    UnarchiveSession(channel, session_id) => {
      guard model.device_state(channel) is Some(dev) else {
        return (@cmd.none, model)
      }
      let sessions_request_generation = dev.sessions_request_generation + 1
      let archived_request_generation = dev.archived_request_generation + 1
      (
        unarchive_session(
          dispatch,
          channel,
          session_id,
          dev.connection_generation,
          sessions_request_generation,
          archived_request_generation,
        ),
        model.replace_device({
          ..dev,
          sessions_request_generation,
          archived_request_generation,
        }),
      )
    }
    DeleteSession(channel, key, record) => {
      // Only a currently listed row may open the destructive dialog; stale
      // clicks cannot authorize deletion of an identity no longer shown.
      guard model.device_state(channel) is Some(dev) &&
        key.workspace_payload(channel) is Some(_) else {
        return (@cmd.none, model)
      }
      if record is LiveRecord {
        guard dev.sessions.any(item => key.matches(item)) else {
          return (@cmd.none, model)
        }
        // A live chat may take a worktree checkout with it. Only the host
        // knows; the dialog opens on its answer.
        return (
          check_delete_session(dispatch, channel, key),
          { ..model, delete_pending: Some((channel, key)), },
        )
      }
      guard dev.archived.iter().find_first(item => key.matches(item))
        is Some(item) else {
        return (@cmd.none, model)
      }
      let sessions : Array[String] = [key.session]
      for row in @transcript.session_tree(dev.archived) {
        if key.matches(row.item) {
          for child in row.children {
            sessions.push(child.id)
          }
        }
      }
      (
        @dialog.show("delete-chat-dialog"),
        {
          ..model,
          delete_confirm: Open(
            HostDelete({
              channel,
              key,
              title: session_item_label(item),
              target: ArchivedChat(sessions~),
            }),
          ),
          delete_pending: None,
        },
      )
    }
    ConversationRenameRequested(id~, label~, scope~) =>
      // One edit at a time: a save still in flight keeps its field, so its
      // failure has somewhere to be shown.
      if (
          id.source() is (@conversation.OpenSeekLive | @conversation.CodexLive) ||
          (
            id.source() is @conversation.CloudLive &&
            model.cloud.user_id == Some(id.channel()) &&
            model.cloud.can_edit(id.conversation(), @cloud.Rename(label))
          )
        ) &&
        !(model.conversation_rename is Some({ saving: true, .. })) {
        (
          focus_conversation_rename(),
          {
            ..model,
            conversation_rename: Some({
              id,
              scope,
              original: label,
              draft: label,
              saving: false,
              focus_left: false,
            }),
          },
        )
      } else {
        (@cmd.none, model)
      }
    ConversationRenameEdited(id~, edit~) =>
      match model.conversation_rename {
        Some(rename) if rename.id == id =>
          model.edit_conversation_rename(dispatch, rename, edit)
        _ => (@cmd.none, model)
      }
    ConversationRenameSucceeded(id) =>
      match model.conversation_rename {
        Some(rename) if rename.id == id =>
          model.finish_conversation_rename(rename)
        _ => (@cmd.none, model)
      }
    ConversationRenameFailed(id~, message~) =>
      model.fail_conversation_rename(dispatch, id, RenameFailure(message))
    NotificationClicked(run_id~) => {
      // Cloud payloads reuse the existing account-scoped conversation key.
      // A notification from a signed-out account cannot open another account.
      if model.account.map(account => account.user.user_id) ==
        model.cloud.user_id &&
        model.cloud.user_id is Some(account) {
        for session in model.cloud.sessions {
          let owner : @interop.ConversationIdentity = Cloud(
            account~,
            session=session.id,
          )
          if owner.key() == run_id && !session.archived {
            return update_msg(
              dispatch,
              OpenCloudConversation(account~, session=session.id),
              {
                ..model,
                management_dialog: None,
                chat_navigation_generation: model.chat_navigation_generation + 1,
              },
            )
          }
        }
      }
      // Local payloads retain their owning run ID. A
      // finished run usually matches by last run id; a permission request
      // still owns the active run while its tool waits for the answer.
      let conv = if model.conversation_by_last_run(Local, run_id) is Some(conv) {
        Some(conv)
      } else {
        model.conversation_by_run(Local, run_id)
      }
      if conv is Some(conv) {
        update_msg(dispatch, OpenSession(conv.device, conv.session_id), {
          ..model,
          management_dialog: None,
          chat_navigation_generation: model.chat_navigation_generation + 1,
        })
      } else {
        (@cmd.none, model)
      }
    }
    NotificationLinkOpened(path) => {
      guard follow_page_path(dispatch, path, model) is Some((visit, next)) else {
        return (@cmd.none, model)
      }
      // A notification says the conversation moved on; a copy cached from
      // before catches up the way re-selecting it does.
      guard next.navigation.location is Some({ target: Session(session), .. }) &&
        next.active_session == session else {
        return (visit, next)
      }
      let (reload, next) = open_session_on(
        dispatch,
        next.focused,
        next,
        session,
      )
      (@cmd.batch([visit, reload]), next)
    }
    UserMessageEditRequested(slot~, sequence~, draft~) =>
      model.edit_user_message(dispatch, slot, sequence, draft)
    ForkRequested(slot~, through~) =>
      model.request_fork(dispatch, slot, through)
    ForkCompleted(pending, result, fresh_session~) =>
      model.finish_fork(dispatch, pending, result, fresh_session~)
    // A transcript link naming a session on the device already focused. It
    // delegates rather than duplicating: the sub-run child this opens is an
    // ordinary durable session, and `OpenSession` is how one is opened.
    OpenSessionHere(session_id) =>
      update_msg(dispatch, OpenSession(model.focused, session_id), model)
    OpenSession(channel, session_id) =>
      // Selecting a conversation always returns to the chat — including
      // re-selecting the active one from the Skills page. The explicit channel
      // may also move device selection before the focused-scoped mirrors
      // refetch and the conversation opens there; current sidebar rows pass
      // the selected channel.
      if session_id.is_empty() {
        (@cmd.none, model)
      } else {
        // A row click that raced its device's removal has nowhere to go.
        guard model.device_state(channel) is Some(_) else {
          return (@cmd.none, model)
        }
        let (focus_cmd, model) = focus_channel(dispatch, model, channel)
        guard model.live_selection(channel, session_id) is Some(target) else {
          return (@cmd.none, model)
        }
        let model = {
          ..model,
          selected_conversation: Some(HostSelection(target)),
          conversation_load_failure: None,
          screen: Chat,
        }
        let (cmd, model) = open_session_on(dispatch, channel, model, session_id)
        (@cmd.batch([focus_cmd, cmd]), model)
      }
    RetrySelectedConversation => {
      if model.selected_conversation is Some(CloudSelection(account~, session~)) {
        return update_msg(
          dispatch,
          OpenCloudConversation(account~, session~),
          model,
        )
      }
      match model.host_selection() {
        Some(selection) if selection.record is LiveRecord =>
          update_msg(
            dispatch,
            OpenSession(selection.channel, selection.session),
            { ..model, conversation_load_failure: None, },
          )
        Some(selection) if selection.record is ArchivedRecord =>
          update_msg(
            dispatch,
            OpenArchivedSession(
              selection.channel,
              session=selection.session,
              workspace=selection.workspace,
            ),
            { ..model, conversation_load_failure: None, },
          )
        _ => (@cmd.none, model)
      }
    }
    OpenArchivedSession(channel, session~, workspace~) => {
      guard !session.is_empty() && model.device_state(channel) is Some(dev) else {
        return (@cmd.none, model)
      }
      // The row may have been restored while its click was queued. Re-read
      // the current archived index and use its placement rather than opening
      // a stale archived target or trusting an obsolete workspace hint.
      let key : ArchiveRecordKey = { session, workspace, }
      guard dev.archived.any(item => key.matches(item)) &&
        !(dev.archive_override(key) is Some(ArchiveLive)) else {
        return (@cmd.none, model)
      }
      let (focus_cmd, model) = focus_channel(dispatch, model, channel)
      let model = {
        ..model,
        selected_conversation: Some(
          HostSelection({ channel, session, workspace, record: ArchivedRecord, }),
        ),
        conversation_load_failure: None,
        screen: Chat,
      }
      let (cmd, model) = model.open_archived_session_on(
        dispatch, channel, session, workspace,
      )
      (@cmd.batch([focus_cmd, cmd]), model)
    }
    ColorSchemeChanged(dark) => {
      let model = { ..model, system_dark: dark, }
      match model.display.theme {
        System =>
          (
            @cmd.batch([
              System.apply(dark),
              browser_set_theme_for_pages(dispatch, model, dark),
            ]),
            model,
          )
        Light | Dark => (@cmd.none, model)
      }
    }
    MinimalTranscriptChanged(enabled) =>
      (
        save_minimal_transcript(enabled),
        { ..model, display: { ..model.display, minimal_transcript: enabled, }, },
      )
    FpsOverlayChanged(enabled) =>
      (save_fps_overlay(enabled), { ..model, fps_overlay_enabled: enabled, })
    ThemeChanged(value) => {
      let theme = Theme::parse(value, model.display.theme)
      let model = { ..model, select_menu: None, }
      if theme == model.display.theme {
        (@cmd.none, model)
      } else {
        (
          @cmd.batch([
            theme.apply(model.system_dark),
            browser_set_theme_for_pages(
              dispatch,
              model,
              theme.is_dark(model.system_dark),
            ),
            theme.save(),
          ]),
          { ..model, display: { ..model.display, theme, }, },
        )
      }
    }
    FontSizeAdjusted(delta) =>
      (
        @cmd.custom_cmd(scheduler => {
          let size = (AppFontSize::current().base_pixels() + delta).clamp(
            min=AppFontSizeMinPixels,
            max=AppFontSizeMaxPixels,
          )
          scheduler.add(dispatch(FontSizeChanged(size.to_string())))
        }),
        model,
      )
    FontSizeChanged(value) => {
      let model = { ..model, select_menu: None, }
      guard AppFontSize::parse(value) is Some(app_font_size) else {
        return (@cmd.none, model)
      }
      if Some(app_font_size) == model.display.app_font_size {
        (@cmd.none, model)
      } else {
        (
          @cmd.batch([
            apply_app_font_size(Some(app_font_size)),
            app_font_size.save(),
          ]),
          {
            ..model,
            display: { ..model.display, app_font_size: Some(app_font_size), },
          },
        )
      }
    }
    OpenFile(path) => {
      if model.cloud_selected() {
        if path.has_prefix("https://") ||
          path.has_prefix("http://") ||
          path.has_prefix("mailto:") {
          return (open_external_link(dispatch, path), model)
        }
        guard model.cloud_identity() is Some(owner) else {
          return (@cmd.none, model)
        }
        return open_cloud_file(dispatch, model, owner, path, None)
      }
      request_open_path(dispatch, model, path, None)
    }
    RevealFile(path) => {
      guard model.is_desktop &&
        model.active_checkout() is Some(active) &&
        active.owner.channel is Local else {
        return (@cmd.none, model)
      }
      let target = match model.session_file_target(path) {
        Some(target) => Some(target)
        None =>
          active.placement
          .bind(placement => placement.checkout_root())
          .map(root => (root, path))
      }
      guard target is Some((cwd, relative)) else { return (@cmd.none, model) }
      (
        reveal_file(
          dispatch,
          active.owner.channel,
          active.owner.session,
          cwd,
          relative,
        ),
        model,
      )
    }
    OpenPathResolved(context, reply) =>
      finish_open_path(dispatch, model, context, reply)
    CloudGitLoaded(generation, value) =>
      if generation == model.cloud_git_generation {
        (@cmd.none, { ..model, cloud_git: value, })
      } else {
        (@cmd.none, model)
      }
    ToggleGitDetails => {
      let opening = !model.git_details_open
      let model = { ..model, git_details_open: opening, }
      guard opening && model.cloud_identity() is None else {
        return (@cmd.none, model)
      }
      // Opening it is a request for current information, and everything it
      // shows goes stale on its own: CI finishes minutes after the run that
      // started it, and the working tree keeps moving. Nothing else looks
      // again until the next run, so without this the chip's tint can sit on
      // "running" long after the checks settled.
      //
      // The branch probe is the refresh — it re-counts the lines and, through
      // its reply, re-runs the pull-request lookup, which is the same path
      // every run boundary takes, in-flight fencing and all.
      guard model.active_conversation() is Some(conv) else {
        return (@cmd.none, model)
      }
      probe_branch(
        dispatch,
        model,
        conv.device,
        conv.session_id,
        model.conversation_root(conv),
      )
    }
    CloseGitDetails => (@cmd.none, { ..model, git_details_open: false, })
    ToggleOverview => {
      let overview_open = !model.overview_open
      (save_overview_open(overview_open), { ..model, overview_open, })
    }
    CloseOverview =>
      if model.overview_open {
        update_msg(dispatch, ToggleOverview, model)
      } else {
        (@cmd.none, model)
      }
    OverviewLoaded(overview_open) => (@cmd.none, { ..model, overview_open, })
    MoonBit365PrivacyNoticeLoaded(dismissed) => {
      let moonbit365_privacy_notice : MoonBit365PrivacyNoticeState = match
        model.moonbit365_privacy_notice {
        Dismissed => Dismissed
        Pending | Shown => if dismissed { Dismissed } else { Shown }
      }
      (@cmd.none, { ..model, moonbit365_privacy_notice, })
    }
    Overview(msg) =>
      (
        @cmd.none,
        {
          ..model,
          overview: @conversation_overview.update(msg, model.overview),
        },
      )
    TranscriptLoadOlder(slot) => {
      guard model.transcript_slot()
        is Some(CloudTranscriptSlot(owner) as active) &&
        active.key() == slot else {
        return (@cmd.none, model)
      }
      update_cloud(dispatch, @cloud.LoadOlder(owner.session()), model)
    }
    TranscriptLeft(slot~, scroll~) =>
      (
        @cmd.none,
        {
          ..model,
          transcript_scroll: model.transcript_scroll.insert(slot, scroll),
        },
      )
    ToggleRightPanel => {
      let opening = !model.right_panel_open
      // A direct visibility toggle has no later semantic action to fence old
      // editor replies. Actions such as OpenFile and JumpToLocation spend
      // their own navigation generation before opening the panel.
      let model = if !opening || model.dock_state().active is Some(_) {
        model.begin_editor_navigation()
      } else {
        model
      }
      let model = {
        ..model,
        right_panel_open: opening,
        right_panel_menu_open: false,
        right_panel_expanded: if opening {
          model.right_panel_expanded
        } else {
          false
        },
      }
      (@cmd.none, model)
    }
    CloseRightPanel =>
      if model.right_panel_open {
        update_msg(dispatch, ToggleRightPanel, model)
      } else {
        (@cmd.none, model)
      }
    ToggleRightPanelMenu =>
      (
        @cmd.none,
        { ..model, right_panel_menu_open: !model.right_panel_menu_open, },
      )
    ToggleRightPanelExpanded => {
      guard model.right_panel_open else { return (@cmd.none, model) }
      let model = {
        ..model,
        right_panel_menu_open: false,
        right_panel_expanded: !model.right_panel_expanded,
        sidebar_open: model.right_panel_expanded && model.sidebar_open,
      }
      let cmd = if @dock.active_file(model.dock_state()) is Some(_) {
        @fileeditor.request_viewer_remeasure()
      } else {
        @cmd.none
      }
      (cmd, model)
    }
    CloseRightPanelMenu =>
      (@cmd.none, { ..model, right_panel_menu_open: false, })
    DockTabMenuChanged(open) =>
      (
        @cmd.none,
        {
          ..model,
          dock_tab_menu_open: open,
          right_panel_menu_open: if open {
            false
          } else {
            model.right_panel_menu_open
          },
        },
      )
    CloseDockTabs(selection) => close_dock_tabs(dispatch, model, selection)
    OpenGoalEditor => {
      guard model.active_conversation() is Some(conv) else {
        return (@cmd.none, model)
      }
      if conv.is_archived_read_only() {
        return (@cmd.none, model)
      }
      apply_engine_action(dispatch, model, conv, @engine_session.EditGoal)
    }
    GoalDraftEdited(draft) => {
      guard model.active_conversation() is Some(conv) else {
        return (@cmd.none, model)
      }
      if conv.is_archived_read_only() {
        return (@cmd.none, model)
      }
      if conv.controls.edit is Some(_) {
        (
          @cmd.none,
          model.replace_conversation({
            ..conv,
            controls: { ..conv.controls, edit: Some({ draft, }), },
          }),
        )
      } else {
        (@cmd.none, model)
      }
    }
    SubmitGoal => {
      guard model.active_conversation() is Some(conv) else {
        return (@cmd.none, model)
      }
      if conv.is_archived_read_only() || model.scheduled_session_read_only(conv) {
        return (@cmd.none, model)
      }
      guard conv.controls.edit is Some(edit) else { return (@cmd.none, model) }
      apply_engine_action(
        dispatch,
        model,
        conv,
        @engine_session.SetGoal(edit.draft),
      )
    }
    ClearGoal => {
      // Always send it, mirrored or not: the row lags the engine by one
      // durable commit, so a clear racing an in-flight set must not be
      // dropped on the mirror's say-so. A tombstone on a goalless session is
      // a harmless no-op the engine still confirms.
      //
      // The ✕ belongs to the conversation on screen, and so does the edit it
      // closes — neither can reach a neighbour's.
      guard model.active_conversation() is Some(conv) else {
        return (@cmd.none, model)
      }
      if conv.is_archived_read_only() {
        return (@cmd.none, model)
      }
      apply_engine_action(dispatch, model, conv, @engine_session.ClearGoal)
    }
    CloseGoalEditor => {
      guard model.active_conversation() is Some(conv) else {
        return (@cmd.none, model)
      }
      apply_engine_action(dispatch, model, conv, @engine_session.CloseGoal)
    }
    FileEditor(@fileeditor.GithubReview(CheckAvailability)) =>
      update_msg(dispatch, Github(@github.RefreshCurrent), model)
    FileEditor(@fileeditor.GithubReview(Refresh)) if !model.github.has_open_pr() =>
      update_msg(dispatch, Github(@github.RefreshCurrent), model)
    FileEditor(@fileeditor.UpdatePullRequest) => {
      guard model.file_panel.github_review.review is Some(review) &&
        model.file_panel.github_review.checkout is Some(checkout) &&
        model.github.scope == Some(checkout) &&
        !model.file_panel.github_review.busy else {
        return (@cmd.none, model)
      }
      update_msg(dispatch, Github(@github.UpdatePullRequest(review.url)), model)
    }
    FileEditor(msg) => {
      // Download handoffs and errors belong to the account, even after
      // navigation leaves the initiating file panel.
      if msg
        is (@fileeditor.FileDownloadReady(owner~, auth_epoch~, ..)
        | @fileeditor.FileDownloaded(owner~, auth_epoch~, ..)) {
        guard owner is @interop.Cloud(account~, ..) &&
          model.cloud.epoch == auth_epoch &&
          model.account is Some(credentials) &&
          credentials.user.user_id == account else {
          return (@cmd.none, model)
        }
      }
      if msg
        is @fileeditor.FileDownloadReady(
          owner~,
          auth_epoch~,
          generation~,
          path~,
          bytes~,
        ) {
        return (
          @fileeditor.browser_download(
            dispatch.map(next => FileEditor(next)),
            owner,
            auth_epoch,
            generation,
            path,
            bytes,
          ),
          model,
        )
      }
      let preview = if msg
        is @fileeditor.StatsLoaded(owner~, epoch~, stats~, ..) &&
        model.file_panel.owner == Some(owner) &&
        model.file_panel.request_epoch == epoch {
        let mut preview = model.preview
        for stat in stats {
          preview = preview.observe_file(stat.path, stat.signature)
        }
        preview
      } else {
        model.preview
      }
      let model = { ..model, preview, }
      let (cmd, panel) = @fileeditor.update(
        dispatch.map(msg => FileEditor(msg)),
        msg,
        model.file_panel,
        file_ctx(model),
      )
      if msg is @fileeditor.FileDownloaded(result=Err(message), ..) {
        let (notice, next) = { ..model, file_panel: panel, }.notify_file_error(
          dispatch, message,
        )
        return (@cmd.batch([cmd, notice]), next)
      }
      // The host can discover a closed/replaced PR while loading comments.
      // Feed that observation back through the one discovery owner. A retired
      // comment request must never invalidate a newer checkout's status.
      let github = if msg
        is @fileeditor.GithubReview(Loaded(epoch, Ok(ReviewLoaded(review)), _)) &&
        epoch == model.file_panel.github_review.epoch &&
        review.map(pr => pr.url) != model.github.current_url() {
        model.github.invalidate_current()
      } else {
        model.github
      }
      let next = { ..model, file_panel: panel, github, }
      let (reveal_cmd, next) = finish_review_context_load(
        dispatch,
        msg,
        model.file_panel,
        next,
      )
      if model.github.review_pending &&
        msg is @fileeditor.ChangesLoaded(owner~, generation~, files~, ..) &&
        model.file_panel.owner == Some(owner) &&
        model.file_panel.changes_generation == generation &&
        panel.changes_generation == generation &&
        panel.changes is ChangeListReady(refreshing=false, ..) {
        let next = {
          ..next,
          github: { ..next.github, review_pending: false, },
        }
        // Only the Review navigation initiated by checkout may open a file.
        // A newer user selection wins while the snapshot is being fetched.
        if next.dock_state().active is Some(FilePicker) &&
          next.file_panel.explorer_mode is ExplorerChanges &&
          files
          .iter()
          .filter(file => {
            !(file.kind is (ChangeUntracked | ChangeSubmodule | ChangeSymlink))
          })
          .next()
          is Some(change) {
          let (open_cmd, next) = update_msg(
            dispatch,
            FileEditor(ChangedFileSelected(change)),
            next,
          )
          return (@cmd.batch([cmd, reveal_cmd, open_cmd]), next)
        }
        (@cmd.batch([cmd, reveal_cmd]), next)
      } else {
        (@cmd.batch([cmd, reveal_cmd]), next)
      }
    }
    Dock(msg) => {
      // The strip machine is pure; the cross-package effects of the
      // transition — showing or dropping documents, mounting hosts — are
      // commanded here off the before/after difference.
      let before = model.dock_state()
      let dock = @dock.update(msg, before)
      // Only a real non-empty -> empty strip transition closes the panel.
      // An already-empty panel is the launcher surface, so a stale close must
      // leave it open. Reset the other visibility bits just like the explicit
      // panel toggle does, keeping the root-owned panel state consistent.
      let model = if !before.tabs.is_empty() && dock.tabs.is_empty() {
        {
          ..model,
          right_panel_open: false,
          right_panel_menu_open: false,
          right_panel_expanded: false,
        }.with_dock_state(dock)
      } else {
        model.with_dock_state(dock)
      }
      let femit = dispatch.map(msg => FileEditor(msg))
      match msg {
        TabActivated(_) =>
          if dock.active != before.active {
            // A tab selection is newer than any transcript link still waiting
            // on its host lookup, even when the selected tab is not a file.
            let model = model.begin_editor_navigation()
            if @dock.active_file(dock) is Some(path) {
              let cmds : Array[@cmd.Cmd] = []
              if @dock.active_file(before) is None {
                // The file body was CSS-hidden behind the browser pane or
                // the picker overlay; the viewer must re-measure its host on
                // return.
                cmds.push(@fileeditor.request_viewer_remeasure())
              }
              let (cmd, panel) = @fileeditor.activate(
                femit,
                model.file_panel,
                file_ctx(model),
                path,
              )
              cmds.push(cmd)
              (@cmd.batch(cmds), { ..model, file_panel: panel, })
            } else if @dock.active_history_diff(dock) is Some(diff) {
              let cmds : Array[@cmd.Cmd] = []
              if @dock.active_history_diff(before) is None {
                cmds.push(@fileeditor.request_viewer_remeasure())
              }
              let (cmd, panel) = @fileeditor.activate_history_diff(
                femit,
                model.file_panel,
                file_ctx(model),
                diff,
              )
              cmds.push(cmd)
              (@cmd.batch(cmds), { ..model, file_panel: panel, })
            } else {
              (@cmd.none, model)
            }
          } else {
            (@cmd.none, model)
          }
        TabClosed(tab) =>
          // A stale close (racing another close) leaves the strip — and so
          // the document table — untouched.
          if before.tabs.search_by(entry => entry == tab) is Some(_) {
            // When the closed tab was on screen and a file tab inherits it,
            // its document must be shown; a file close routes through
            // close_document (which also drops the document), the other
            // kinds activate directly.
            let next_file = @dock.active_file(dock)
            let next_history = @dock.active_history_diff(dock)
            let was_active = before.active is Some(active_tab) &&
              active_tab == tab
            // Closing any file tab is newer than a pending transcript link:
            // even an inactive tab must stay closed when that link's delayed
            // host lookup returns. Other tab kinds compete only when closing
            // them changes the active destination.
            let closes_file = match tab {
              File(_) | GitDiff(_) => true
              _ => false
            }
            let model = if closes_file ||
              (was_active && dock.active != before.active) {
              model.begin_editor_navigation()
            } else {
              model
            }
            match tab {
              File(path~) => {
                let (cmd, panel) = @fileeditor.close_document(
                  femit,
                  model.file_panel,
                  file_ctx(model),
                  path,
                  next=next_file,
                  was_active~,
                )
                if was_active && next_history is Some(diff) {
                  let (history_cmd, panel) = @fileeditor.activate_history_diff(
                    femit,
                    panel,
                    file_ctx(model),
                    diff,
                  )
                  (
                    @cmd.batch([cmd, history_cmd]),
                    { ..model, file_panel: panel, },
                  )
                } else {
                  (cmd, { ..model, file_panel: panel, })
                }
              }
              GitDiff(diff~) => {
                let panel = @fileeditor.close_history_diff(
                  model.file_panel,
                  diff,
                )
                if was_active && next_file is Some(path) {
                  let (cmd, panel) = @fileeditor.activate(
                    femit,
                    panel,
                    file_ctx(model),
                    path,
                  )
                  (cmd, { ..model, file_panel: panel, })
                } else if was_active && next_history is Some(next) {
                  let (cmd, panel) = @fileeditor.activate_history_diff(
                    femit,
                    panel,
                    file_ctx(model),
                    next,
                  )
                  (cmd, { ..model, file_panel: panel, })
                } else {
                  (@cmd.none, { ..model, file_panel: panel, })
                }
              }
              Browser(id~) => {
                let cmds : Array[@cmd.Cmd] = [browser_close_view(dispatch, id)]
                // Closing owns the native view's teardown. Retire its cached
                // placement at the same transition so the outer browser sync
                // does not enqueue a hide behind the close; the ordered bridge
                // lane would then try to hide a view the host already removed.
                // Clearing `geo` also makes a successor Browser tab re-measure.
                let browser_pane = if model.browser_pane.shown is Some(shown_id) &&
                  shown_id == id {
                  { shown: None, rect: None, geo: None, }
                } else {
                  model.browser_pane
                }
                let model = {
                  ..model,
                  preview: @preview.close_page(model.preview, id),
                  browser_pane,
                }
                if was_active && next_file is Some(path) {
                  cmds.push(@fileeditor.request_viewer_remeasure())
                  let (cmd, panel) = @fileeditor.activate(
                    femit,
                    model.file_panel,
                    file_ctx(model),
                    path,
                  )
                  cmds.push(cmd)
                  (@cmd.batch(cmds), { ..model, file_panel: panel, })
                } else if was_active && next_history is Some(diff) {
                  cmds.push(@fileeditor.request_viewer_remeasure())
                  let (cmd, panel) = @fileeditor.activate_history_diff(
                    femit,
                    model.file_panel,
                    file_ctx(model),
                    diff,
                  )
                  cmds.push(cmd)
                  (@cmd.batch(cmds), { ..model, file_panel: panel, })
                } else {
                  (@cmd.batch(cmds), model)
                }
              }
              // Neither tab owns a document: closing one while active hands
              // focus to a neighbouring file or diff, and otherwise nothing.
              FilePicker | Workflows | Jobs | Github =>
                if was_active && next_file is Some(path) {
                  let (cmd, panel) = @fileeditor.activate(
                    femit,
                    model.file_panel,
                    file_ctx(model),
                    path,
                  )
                  (cmd, { ..model, file_panel: panel, })
                } else if was_active && next_history is Some(diff) {
                  let (cmd, panel) = @fileeditor.activate_history_diff(
                    femit,
                    model.file_panel,
                    file_ctx(model),
                    diff,
                  )
                  (cmd, { ..model, file_panel: panel, })
                } else {
                  (@cmd.none, model)
                }
            }
          } else {
            (@cmd.none, model)
          }
      }
    }
    Preview(msg) => {
      // A navigation replaces the page realm, so reapply the app theme both
      // at commit time and after loading settles. The first call minimizes a
      // mismatched flash; the second covers engines whose document element
      // did not exist at the earlier event.
      let theme_cmd = match msg {
        @preview.Msg::Navigated(id~, ..) =>
          browser_set_theme(
            dispatch,
            id,
            model.display.theme.is_dark(model.system_dark),
          )
        @preview.Msg::LoadingChanged(id~, loading~) =>
          if loading {
            @cmd.none
          } else {
            browser_set_theme(
              dispatch,
              id,
              model.display.theme.is_dark(model.system_dark),
            )
          }
        _ => @cmd.none
      }
      let navigating = match msg {
        @preview.Msg::Navigated(id~, ..) => Some(id)
        @preview.Msg::LoadingChanged(id~, loading=true) => Some(id)
        _ => None
      }
      let (cancel_cmd, model) = if model.browser_annotation is Some(session) &&
        session.state is Selecting &&
        navigating == Some(session.id) {
        update_browser_annotation(dispatch, Cancel, model)
      } else {
        (@cmd.none, model)
      }
      (
        @cmd.batch([theme_cmd, cancel_cmd]),
        { ..model, preview: @preview.update(msg, model.preview), },
      )
    }
    BrowserAnnotation(msg) => update_browser_annotation(dispatch, msg, model)
    CloudBrowserOpenRequested(account~, request~, session~, url~) => {
      guard model.is_desktop &&
        model.account.map(a => a.user.user_id) == Some(account) else {
        return (@cmd.none, model)
      }
      let owner = @interop.Cloud(account~, session~)
      let (id, next) = model.add_browser_tab(owner, url~, cloud_preview=true)
      (
        browser_open(
          dispatch,
          id,
          url,
          model.display.theme.is_dark(model.system_dark),
          Some({ channel: Local, session, }),
          request~,
        ),
        next,
      )
    }
    BrowserOpenRequested(request~, session~, url~) => {
      // Native views exist only in the desktop window, whose conversations
      // are all on the local channel.
      let owner : @interop.ConversationKey = { channel: Local, session, }
      open_browser_tab(dispatch, model, Some(owner), url~, request~)
    }
    BrowserTabRequested => {
      let model = model.begin_editor_navigation()
      let (cmd, model) = open_browser_tab(
        dispatch,
        model,
        model.dock_owner().host(),
        cloud_preview=model.cloud_selected(),
      )
      (@cmd.batch([cmd, focus_browser_address()]), model)
    }
    ExplorerRequested(mode) => open_explorer(dispatch, model, mode)
    // The Workflows tab: opened like the explorer inventories, keeping the
    // right panel on screen with its launcher menu closed.
    // A subagent job's transcript opens like any session from the sidebar;
    // an archived parent's children are archived with it, so they open from
    // the archive, in the parent's workspace.
    Jobs(OpenSession(session_id)) =>
      match (model.jobs.owner, model.host_selection()) {
        (Some(Host(_, { archived: true, session: parent, .. })), Some(selected)) if selected.session ==
          parent =>
          update(
            dispatch,
            OpenArchivedSession(
              selected.channel,
              session=session_id,
              workspace=selected.workspace,
            ),
            model,
          )
        _ => update(dispatch, OpenSessionHere(session_id), model)
      }
    Jobs(msg) => {
      let (cmd, jobs) = @jobs.update(
        locale=model.locale,
        dispatch.map(msg => Jobs(msg)),
        msg,
        model.jobs,
      )
      (cmd, { ..model, jobs, })
    }
    Changes(msg) => {
      let (cmd, changes) = @session_changes.update(
        dispatch.map(msg => Changes(msg)),
        msg,
        model.changes,
        account?=model.account,
      )
      let mut next = { ..model, changes, }
      if msg is (Listed(_, ..) | Removed(_, _, _)) &&
        changes.conversation is Some(Host(conversation)) &&
        changes.phase is (Loaded(artifacts) | Reloading(artifacts)) &&
        next.device_state(conversation.channel) is Some(dev) {
        let urls = extract_pull_request_urls(artifacts)
        next = next.replace_device(
          dev.with_session_pull_requests(conversation.session, urls),
        )
      }
      (cmd, next)
    }
    Github(msg) => {
      let completed = msg is @github.CheckedOut(epoch, _) &&
        epoch == model.github.checkout_epoch &&
        model.github.checking_out() &&
        !(msg is @github.CheckedOut(_, Ok(CheckoutNeedsConfirmation)))
      let succeeded = completed &&
        msg is @github.CheckedOut(_, Ok(CheckoutSuccess(_)))
      let enter_review = succeeded && model.github.active
      let (cmd, github) = @github.update(
        dispatch.map(msg => Github(msg)),
        msg,
        model.github,
      )
      let model = {
        ..model,
        github: if completed && !enter_review {
          { ..github, review_pending: false, }
        } else {
          github
        },
      }
      guard completed else { return (cmd, model) }
      let (git_cmd, model) = if model.screen is Codex {
        let (git_cmd, codex) = model.codex.refresh_git(
          dispatch.map(msg => Codex(channel=model.focused, msg)),
          model.focused,
        )
        (git_cmd, { ..model, codex, })
      } else if model.active_conversation() is Some(conv) {
        probe_branch(
          dispatch,
          model,
          conv.device,
          conv.session_id,
          model.conversation_root(conv),
        )
      } else {
        (@cmd.none, model)
      }
      let (review_cmd, model) = if enter_review {
        let model = {
          ..model,
          file_panel: {
            ..model.file_panel,
            github_review: {
              ..model.file_panel.github_review.reset_checkout(),
              enabled: true,
            },
          },
        }
        open_explorer(dispatch, model, ExplorerChanges)
      } else {
        (@cmd.none, model)
      }
      let (update_cmd, model) = if succeeded {
        update_msg(dispatch, FileEditor(@fileeditor.PullRequestUpdated), model)
      } else {
        (@cmd.none, model)
      }
      (@cmd.batch([cmd, git_cmd, review_cmd, update_cmd]), model)
    }
    GithubRequested =>
      (
        @cmd.none,
        { ..model, right_panel_open: true, right_panel_menu_open: false, }.with_dock_state(
          @dock.open_github(model.dock_state()),
        ),
      )
    JobsRequested =>
      (
        @cmd.none,
        { ..model, right_panel_open: true, right_panel_menu_open: false, }.with_dock_state(
          @dock.open_jobs(model.dock_state()),
        ),
      )
    WorkflowsRequested =>
      (
        @cmd.none,
        { ..model, right_panel_open: true, right_panel_menu_open: false, }.with_dock_state(
          @dock.open_workflows(model.dock_state()),
        ),
      )
    BrowserAddressEdited(value) =>
      match @dock.active_browser(model.dock_state()) {
        Some(id) =>
          (
            @cmd.none,
            {
              ..model,
              preview: @preview.update(
                @preview.Msg::InputChanged(id~, value~),
                model.preview,
              ),
            },
          )
        None => (@cmd.none, model)
      }
    BrowserNavigateSubmitted => {
      guard @dock.active_browser(model.dock_state()) is Some(id) &&
        @preview.page(model.preview, id) is Some(page) &&
        @preview.normalize_url(page.input) is Some(url) else {
        return (@cmd.none, model)
      }
      // A committed browser navigation is newer than any pending transcript
      // file link. Spend the token only after validation so an invalid address
      // draft remains a pure no-op.
      let model = model.begin_editor_navigation()
      // A blank tab's first navigation creates the native view; later ones
      // navigate the existing view.
      let (cmd, pane) = if page.url is Some(_) {
        // `browser.navigate` builds the view back when it is gone — a create
        // the host refused, or one a reload's `close_all` swept — and a
        // rebuilt view arrives hidden at a placeholder size. No view op is
        // acknowledged, so the cached placement may describe a view that
        // never existed; forgetting it has the next sync measure and place
        // whatever the host actually has now.
        (
          browser_navigate(
            dispatch,
            id,
            url,
            model.display.theme.is_dark(model.system_dark),
            model.dock_owner().host(),
          ),
          { shown: None, rect: None, geo: None, },
        )
      } else {
        // The blank tab's own placement is already absent (a page without a
        // URL is never the desired view), so the create needs no reset.
        (
          browser_open(
            dispatch,
            id,
            url,
            model.display.theme.is_dark(model.system_dark),
            model.dock_owner().host(),
          ),
          model.browser_pane,
        )
      }
      (
        cmd,
        {
          ..model,
          preview: @preview.navigate(model.preview, id, url),
          browser_pane: pane,
        },
      )
    }
    BrowserBack =>
      (
        browser_history_for_active(dispatch, model, @commands.browser_back),
        model,
      )
    BrowserForward =>
      (
        browser_history_for_active(dispatch, model, @commands.browser_forward),
        model,
      )
    BrowserReload =>
      (
        browser_history_for_active(dispatch, model, @commands.browser_reload),
        model,
      )
    BrowserOpenExternal => {
      guard @dock.active_browser(model.dock_state()) is Some(id) &&
        @preview.page(model.preview, id) is Some(page) &&
        page.url is Some(url) else {
        return (@cmd.none, model)
      }
      (open_external_link(dispatch, url), model)
    }
    AppToggleMaximizedRequested =>
      if model.is_desktop {
        (
          browser_op(
            dispatch,
            @commands.app_toggle_maximized,
            @protocol.NoPayload,
            quiet=false,
          ),
          model,
        )
      } else {
        (@cmd.none, model)
      }
    AppDeveloperToolsRequested =>
      (
        browser_op(
          dispatch,
          @commands.app_open_devtools,
          @protocol.NoPayload,
          quiet=false,
        ),
        model,
      )
    AppCloseWindowRequested => {
      guard model.is_desktop else { return (@cmd.none, model) }
      (
        browser_op(
          dispatch,
          @commands.app_close_window,
          @protocol.NoPayload,
          quiet=false,
        ),
        model,
      )
    }
    CloseActiveDockTab => {
      guard model.is_desktop else { return (@cmd.none, model) }
      match model.dock_state().active {
        Some(tab) => {
          let (cmd, model) = update_msg(dispatch, Dock(TabClosed(tab)), model)
          (@cmd.batch([cmd, focus_dock_after_render()]), model)
        }
        None => (@cmd.none, model)
      }
    }
    BrowserPaneMeasured(rect~) => {
      // A rectangle for a view that already left the screen (or a zero
      // rectangle from the observer watching a hidden pane) is stale.
      guard desired_browser_view(model) is Some(id) &&
        rect.width > 0 &&
        rect.height > 0 else {
        return (@cmd.none, model)
      }
      let pane = model.browser_pane
      let cmds : Array[@cmd.Cmd] = []
      if pane.rect != Some(rect) || pane.shown != Some(id) {
        cmds.push(browser_set_bounds(dispatch, id, rect))
      }
      if pane.shown != Some(id) {
        // Bounds land before visibility so the view never flashes at its
        // previous place.
        if pane.shown is Some(old) {
          cmds.push(browser_set_visible(dispatch, old, false))
        }
        cmds.push(browser_set_visible(dispatch, id, true))
      }
      (
        @cmd.batch(cmds),
        {
          ..model,
          browser_pane: { ..pane, shown: Some(id), rect: Some(rect), },
        },
      )
    }
    Terminal(@terminal.LinkActivated(url~)) =>
      update_msg(dispatch, ExternalLinkClicked(url), model)
    Terminal(
      @terminal.CommandFinished(shell~, exit_code~, output~, truncated~) as msg,
    ) => {
      // The panel sees it too: the result is read, so the tab can retire.
      let (retire, terminal) = model.terminal.handle(
        dispatch.map(next => Terminal(next)),
        msg,
        model.terminal_input(),
      )
      let (send, model) = shell_command_finished(
        dispatch,
        { ..model, terminal, },
        shell,
        exit_code,
        output,
        truncated,
      )
      (@cmd.batch([retire, send]), model)
    }
    Terminal(@terminal.CommandNotStarted(shell~, message~)) =>
      match model.conversation_by_shell(shell) {
        Some(conv) =>
          shell_not_started(
            dispatch,
            model,
            conv.device,
            conv.session_id,
            shell,
            message,
          )
        None => cloud_shell_not_started(dispatch, model, shell, Raw(message))
      }
    RunShellCommand(channel~, session~, id~, command~, attempt~) =>
      run_shell_command(dispatch, model, channel, session, id, command, attempt)
    ShellNotStarted(channel~, session~, id~, message~) =>
      shell_not_started(dispatch, model, channel, session, id, message)
    Terminal(@terminal.InputFailed(message~)) =>
      model.notify_error(dispatch, message)
    Terminal(msg) => {
      if model.cloud_selected() &&
        (
          msg is @terminal.NewTerminal ||
          (msg is @terminal.ToggleTerminal && !model.terminal.is_open())
        ) &&
        model.cloud_identity() is None {
        let (create, model) = if model.cloud_draft_identity() is None {
          update_cloud(dispatch, @cloud.Create, model)
        } else {
          (@cmd.none, model)
        }
        guard model.cloud_draft_identity() is Some(owner) else {
          return (create, model)
        }
        let (start, model) = update_cloud(
          dispatch,
          @cloud.TerminalRequested(owner, None),
          model,
        )
        return (@cmd.batch([create, start]), model)
      }
      let (cmd, terminal) = model.terminal.handle(
        dispatch.map(next => Terminal(next)),
        msg,
        model.terminal_input(),
      )
      (cmd, { ..model, terminal, })
    }
    HostActionFailed(message) => model.notify_error(dispatch, message)
    ShareFile(path) => model.share_file(dispatch, path)
    PreviewOpenRequested(request) => (@cmd.none, model.queue_preview(request))
    OpenNextPreview => (@cmd.none, model)
    PreviewFile(path) => model.preview_file(dispatch, path)
    CloudFilePreviewCreated(owner~, auth_epoch~, result~) => {
      let ctx = file_ctx(model)
      guard ctx.owner == owner &&
        ctx.cloud_files is Some({ epoch: current, .. }) &&
        current == auth_epoch else {
        return (@cmd.none, model)
      }
      match result {
        Ok(url) => open_user_link(dispatch, model, url, cloud_preview=true)
        Err(failure) => model.notify_file_error(dispatch, failure)
      }
    }
    DownloadFile(path) => {
      guard model.workspace_file(path) is Some(file) else {
        return (@cmd.none, model)
      }
      update_msg(
        dispatch,
        FileEditor(
          @fileeditor.DownloadFile(desktop=model.is_desktop, path=file),
        ),
        model,
      )
    }
    OpenExport(channel, source) => {
      let (cmd, export_dialog) = model.export_dialog.open(source, channel~)
      (cmd, { ..model, export_dialog, })
    }
    SessionSearch(msg) => {
      let results = model.sidebar_component_input().search_results()
      let (cmd, session_search, selected) = model.session_search.update(
        msg, results,
      )
      let command = match selected {
        Some(id) => SidebarDispatcher::{ emit: dispatch, }.conversation_open(id)
        None => @cmd.none
      }
      (@cmd.batch([cmd, command]), { ..model, session_search, })
    }
    SessionSearchBodyLoaded(channel~, generation~, result~) =>
      (
        @cmd.none,
        {
          ..model,
          session_search_hosts: model.session_search_hosts.apply_reply(
            channel, generation, result,
          ),
        },
      )
    OpenCloudTranscriptChild(owner, child) => {
      guard model.transcript_slot() is Some(CloudTranscriptSlot(active)) &&
        active == owner else {
        return (@cmd.none, model)
      }
      open_cloud_subagent(dispatch, model, child)
    }
    CloudSubagentsLoaded(generation, result) => {
      guard model.cloud_subagents_generation == generation &&
        model.cloud_subagents is Some(page) else {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        { ..model, cloud_subagents: Some({ ..page, content: Some(result), }), },
      )
    }
    CloudSubagentMarkdown(index) => {
      guard model.cloud_subagents is Some(page) else {
        return (@cmd.none, model)
      }
      let preview = if page.preview == Some(index) { None } else { Some(index) }
      (@cmd.none, { ..model, cloud_subagents: Some({ ..page, preview, }), })
    }
    CloudSubagentLink(path) => {
      guard model.cloud_subagents is Some(page) &&
        model.cloud_identity() == Some(page.owner) else {
        return (@cmd.none, model)
      }
      let (open, model) = update_msg(dispatch, OpenFile(path), {
        ..model,
        cloud_subagents: None,
      })
      (@cmd.batch([@dialog.close(CloudSubagentsDialog), open]), model)
    }
    CloseCloudSubagents =>
      (@dialog.close(CloudSubagentsDialog), { ..model, cloud_subagents: None, })
    OpenCloudExport => {
      guard model.cloud_identity() is Some(identity) else {
        return (@cmd.none, model)
      }
      let (command, export_dialog) = model.export_dialog.open_cloud(
        session=identity.session(),
      )
      (command, { ..model, export_dialog, })
    }
    OpenSessionImport(channel, workspace) => {
      guard model.session_import_target(channel, workspace) is Some(target) else {
        return (@cmd.none, model)
      }
      let (cmd, session_import_dialog) = model.session_import_dialog.open(
        Host(target),
      )
      (cmd, { ..model, session_import_dialog, })
    }
    OpenCloudImport => {
      guard model.cloud_account() is Some(account) else {
        return (@cmd.none, model)
      }
      let (cmd, session_import_dialog) = model.session_import_dialog.open(
        Cloud(account~),
      )
      (cmd, { ..model, session_import_dialog, })
    }
    SessionImport(msg) => {
      let (cmd, session_import_dialog, imported) = model.session_import_dialog.update(
        dispatch.map(msg => SessionImport(msg)),
        msg,
        account?=model.account,
      )
      let model = { ..model, session_import_dialog, }
      match imported {
        Some((Host(target), session_id)) =>
          open_host_import(dispatch, cmd, model, target, session_id)
        Some((Cloud(account~), session)) => {
          // An import that finishes after a sign-out or account switch
          // belongs to an account this page no longer shows.
          guard model.cloud_account() == Some(account) else {
            return (cmd, model)
          }
          let (refresh, model) = update_cloud(dispatch, @cloud.Refresh, model)
          let (open, model) = update_msg(
            dispatch,
            OpenCloudConversation(account~, session~),
            {
              ..model,
              management_dialog: None,
              chat_navigation_generation: model.chat_navigation_generation + 1,
            },
          )
          (@cmd.batch([cmd, refresh, open]), model)
        }
        None => (cmd, model)
      }
    }
    ExportDialog(message) | FileShareDialog(message) => {
      let file = msg is FileShareDialog(_)
      let (login, model) = if message is @export_dialog.SignIn {
        // Leave the dialog retryable while the rejected account is clearing.
        guard !model.account_controls.connecting else {
          return (@cmd.none, model)
        }
        begin_account_login(dispatch, model)
      } else {
        (@cmd.none, model)
      }
      let dialog = if file {
        model.file_share_dialog
      } else {
        model.export_dialog
      }
      let expired = dialog.account_expired(message)
      let (cmd, dialog) = dialog.update(
        dispatch.map(next => {
          if file {
            FileShareDialog(next)
          } else {
            ExportDialog(next)
          }
        }),
        message,
        account?=model.account,
        desktop=model.is_desktop,
        sign_in=login,
      )
      let next = if file {
        { ..model, file_share_dialog: dialog, }
      } else {
        { ..model, export_dialog: dialog, }
      }
      if expired && model.account is Some(_) {
        let (logout, next) = expire_account(dispatch, next)
        return (@cmd.batch([cmd, logout]), next)
      }
      (cmd, next)
    }
    ExternalLinkClicked(url) => open_user_link(dispatch, model, url)
    FromDevice(channel, msg) => update_device_msg(dispatch, channel, msg, model)
  }
}

///|
fn open_user_link(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  url : String,
  cloud_preview~ : Bool = false,
) -> (@cmd.Cmd, Model) {
  // Web links open in the dock's Browser tabs by default — the
  // toolbar's open-external button hands the page to the system
  // browser when its chrome or logins are needed. Non-web schemes
  // (mailto:, vscode:, …) and remote consoles (no native views) keep
  // the external path. A same-URL tab already in this strip
  // re-activates instead of duplicating.
  //
  // Only from conversation screens: the capture listener behind this
  // message is document-wide, so it also reports anchors on screens where
  // the dock is not rendered and a tab would be invisible. Chat and Codex
  // deliberately share this route — their PR links must open in the same
  // built-in Browser instead of changing behavior with the conversation
  // provider. Settings' device-page link is the clearest external case:
  // it wants the browser where the user is already signed in.
  if !model.is_desktop {
    (open_browser_link(url), model)
  } else if model.management_dialog is None && @preview.is_web_url(url) {
    // Opening or reusing a Browser tab is a newer dock navigation than a
    // transcript text-file link still waiting on `host.open_path`. Spend the
    // shared token before either branch so its delayed reply cannot put a
    // file back over the URL the user chose later.
    let model = model.begin_editor_navigation()
    // The scan is over this strip's tabs, not the global page map: a
    // parked conversation may hold the same URL, and matching its page
    // first would shadow this strip's own tab forever.
    let reuse = for tab in model.dock_state().tabs {
      if tab is Browser(id~) &&
        @preview.page(model.preview, id) is Some(page) &&
        page.url is Some(page_url) &&
        page_url == url &&
        page.cloud_preview == cloud_preview {
        break Some(id)
      }
    } nobreak {
      None
    }
    match reuse {
      Some(id) => {
        let dock = @dock.open_browser(model.dock_state(), id)
        // The reuse matched this page's optimistic URL mirror, which can
        // drift from what the native view actually shows — a host op that
        // failed, or a reload's `close_all` that swept the view. Focusing
        // alone would present the stale page under the clicked URL, so a
        // reuse re-navigates: `browser.navigate` rebuilds the view when
        // it is gone, and dropping the pane placement makes the next sync
        // measure and show whatever the host has now.
        (
          browser_navigate(
            dispatch,
            id,
            url,
            model.display.theme.is_dark(model.system_dark),
            model.dock_owner().host(),
          ),
          {
            ..model,
            preview: @preview.navigate(model.preview, id, url),
            browser_pane: {
              shown: model.browser_pane.shown.filter(shown => shown != id),
              rect: None,
              geo: None,
            },
            right_panel_open: true,
            right_panel_menu_open: false,
          }.with_dock_state(dock),
        )
      }
      None =>
        open_browser_tab(
          dispatch,
          model,
          model.dock_owner().host(),
          url~,
          cloud_preview~,
        )
    }
  } else {
    (open_external_link(dispatch, url), model)
  }
}

///|
/// Settle one definitively refused initial prompt: restore its draft and
/// placement state, and report the refusal. Nothing durable will ever carry
/// it — the prompt was refused before anything was written — so it is a toast
/// rather than a transcript row.
fn Model::reject_start(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  session : String,
  submission_id : String,
  message : String,
) -> (@cmd.Cmd, Model) {
  guard self.find_conversation(channel, session) is Some(conv) else {
    return (@cmd.none, self)
  }
  let (rejected, removed) = conv.reject_pending_prompt(submission_id)
  guard removed else { return (@cmd.none, self) }
  let next = if conv.run is Starting(submission_id=current) &&
    current == submission_id {
    { ..rejected.clear_streams(), run: NoRun(ended=Some(RunFailed)), }
  } else {
    rejected
  }
  let (notice, updated) = self
    .replace_conversation(next)
    .notify_error(dispatch, message)
  if updated.device_state(channel) is Some(dev) {
    // A checkout deleted outside the app cannot publish a registry
    // notification. Refresh placement after every rejected workspace start;
    // a newly missing row then exposes Repair/Archive immediately.
    let request_generation = dev.worktrees_request_generation + 1
    (
      @cmd.batch([
        notice,
        fetch_worktrees(
          dispatch,
          channel,
          conv.project(),
          dev.connection_generation,
          request_generation,
        ),
      ]),
      updated.replace_device({
        ..dev,
        worktrees_request_generation: request_generation,
      }),
    )
  } else {
    (notice, updated)
  }
}

///|
/// Reconcile the selected Codex task from one authoritative worktree registry
/// snapshot. List replies and live broadcasts have different freshness rules,
/// but once their caller accepts them they must project the same host-owned row
/// into Files, Terminal, language services, Git and skills.
fn Model::apply_codex_worktree_snapshot(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  workspace : @common.Uri,
  rows : Array[WorktreeRow],
) -> (@cmd.Cmd, Model) {
  guard channel == self.focused && self.codex.active_id() is Some(thread_id) else {
    return (@cmd.none, self)
  }
  for row in rows {
    if row.codex_thread is Some(thread) &&
      thread == thread_id &&
      row.path is Some(path) {
      let (command, codex) = @codex.update(
        locale=self.locale,
        dispatch.map(msg => Codex(channel~, msg)),
        @codex.Msg::worktree_changed(
          thread_id,
          workspace.path,
          row.name,
          path.path,
          row.present,
        ),
        self.codex,
        channel,
        url => open_external_link(dispatch, url),
      )
      return (command, { ..self, codex, })
    }
  }
  (@cmd.none, self)
}

///|
/// Catch up the transcript of a sub-run child the reader is looking at.
///
/// A child's record is written by a process the host manages no writer for, so
/// no follower broadcasts its commits (`backend/engine/follower` runs one per
/// host-managed writer) and `session.load` answered it with a one-shot read.
/// Every signal that the child moved therefore has to drive its own catch-up,
/// and there are exactly two: the probe's progress push while it runs, and the
/// finish. Both matter — the host cancels the probe at `subrun_finished`
/// without a final poll (`backend/engine/engine.mbt`), and the probe sleeps
/// before it reads, so the child's last writes — its report among them — reach
/// a reader through the finish or not at all.
///
/// `active_session` alone does not mean visible: a reader on Skills or
/// Settings has one, and reloading behind those screens would be work nobody
/// can see.
fn refresh_visible_subrun_child(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  session : String,
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard model.screen is Chat &&
    channel == model.focused &&
    session == model.active_session &&
    model.find_conversation(channel, session) is Some(child) &&
    model.can_reload_transcript(child) else {
    return (@cmd.none, model)
  }
  // Coalesce rather than drop. `begin_transcript_reload` is single-flight and
  // answers a signal arriving mid-read with `None`, which is right for a user
  // re-selecting a row and wrong here: the probe publishes only when the child
  // ADVANCED, so a dropped signal can be the last one ever sent — a child that
  // then finishes would strand this transcript one step short with nothing
  // left to correct it.
  let (next, generation) = model.ensure_transcript_reload_after_current(child)
  match generation {
    // A background refresh, never `activate_on_success`: the foreground path
    // pulls the UI to Chat, calls `Model::activate` (pruning other
    // conversations and clearing their unseen-finish marks), and remounts the
    // transcript component — and the remount is what would discard a reader's
    // scroll position and open disclosures. None of that belongs here.
    Some(generation) =>
      (
        session_snapshot_command(
          dispatch, channel, next, session, generation, false,
        ),
        next,
      )
    // Already reloading; the follow-up generation is now armed.
    None => (@cmd.none, next)
  }
}

///|
/// One device channel's messages — its connection lifecycle, its
/// notification stream, and every generation-fenced reply. The arms are
/// the same handlers `update_msg` held before the channel split; `channel`
/// names the device the message came from.
fn update_device_msg(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  msg : DeviceMsg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard model.device_state(channel) is Some(dev) else {
    return (@cmd.none, model)
  }
  match msg {
    InstalledSkillsLoaded(items, builtin_errors~) => {
      let shown = model.skills_input().library == Host(channel)
      let model = {
        ..model,
        installed_skills: if channel == model.focused {
          items
        } else {
          model.installed_skills
        },
        skills: model.skills.with_installed(Host(channel), items),
      }
      guard shown else { return (@cmd.none, model) }
      let (cmd, skills) = model.skills
        .with_builtin_errors(Host(channel), builtin_errors)
        .sync_library(dispatch.map(msg => Skills(msg)), model.skills_input())
      (cmd, { ..model, skills, })
    }
    InstalledSkillsFailed(message) =>
      if model.skills_input().library == Host(channel) {
        (
          @cmd.none,
          { ..model, skills: model.skills.with_library_error(message), },
        )
      } else {
        (@cmd.none, model)
      }
    // A running sub-run advanced. Two independent readers care: the PARENT's
    // dock lane, and — when the reader is looking at the child itself — the
    // CHILD's transcript. Neither is a precondition for the other. A lane
    // whose parent conversation is gone must not suppress the refresh of a
    // child on screen, and a child nobody is viewing must not suppress the
    // lane.
    // A resolved call of a workflow: refines the row its brackets created, or
    // creates one when they were missed. Routed like sub-run progress, by the
    // parent session the entry names; a conversation that is gone drops it.
    WorkflowEntryArrived(channel, entry) => {
      let model = match model.find_conversation(channel, entry.session) {
        Some(conv) =>
          model.replace_conversation({
            ..conv,
            workflows: @workflow.entry(conv.workflows, entry),
          })
        None => model
      }
      (@cmd.none, model)
    }
    SubrunProgressed(id~, session~, steps~, activity~) => {
      // Route by the CHILD session id, not by the sub-run id: `sr-N` is only
      // unique within its parent engine, so two conversations can both have
      // an `sr-1` in flight. The conversation on screen is not necessarily
      // the one that launched this child either — a background turn keeps
      // running while the user reads something else.
      //
      // An id with no lane is a push that outraced (or outlived) its
      // brackets — dropped, not resurrected, since only a bracket knows a
      // sub-run exists.
      let model = if @transcript.subrun_parent(session) is Some(parent) &&
        model.find_conversation(channel, parent) is Some(conv) {
        let subruns = conv.turn.subruns.map(lane => {
          if lane.id == id {
            { ..lane, steps, activity, }
          } else {
            lane
          }
        })
        if subruns == conv.turn.subruns {
          model
        } else {
          model.replace_conversation({
            ..conv,
            turn: { ..conv.turn, subruns, },
          })
        }
      } else {
        model
      }
      refresh_visible_subrun_child(dispatch, channel, session, model)
    }
    SkillsChanged =>
      if channel == model.focused ||
        (
          model.skills.selection() is Some({ library: Host(selected), .. }) &&
          channel == selected
        ) {
        (fetch_installed_skills(dispatch, channel), model)
      } else {
        // Other devices are read when their library or conversation is opened.
        (@cmd.none, model)
      }
    BridgeReady => {
      let connection_generation = dev.connection_generation + 1
      let sessions_request_generation = dev.sessions_request_generation + 1
      let archived_request_generation = dev.archived_request_generation + 1
      let projects_request_generation = dev.projects_request_generation + 1
      // Capture the exact per-session lifecycle frontier before issuing the
      // unversioned runs snapshot. A live Started or Finished received before
      // its reply then wins over both stale positive rows and stale absence.
      let run_frontier = model.run_snapshot_frontier(channel)
      let commands = [
        fetch_sessions(
          dispatch, channel, connection_generation, sessions_request_generation,
        ),
        // In-flight runs, so a page that joined (or reconnected) mid-run
        // learns each live run's identity — the resync half of the
        // protocol's reconnect story (docs/remote-protocol.md).
        fetch_runs(dispatch, channel, run_frontier, connection_generation),
        @user_questions.fetch(
          channel,
          dispatch.map(msg => {
            UserQuestions(channel~, connection_generation~, msg)
          }),
        ),
        fetch_archived(
          dispatch, channel, connection_generation, archived_request_generation,
        ),
        fetch_projects(
          dispatch, channel, connection_generation, projects_request_generation,
        ),
        fetch_host_settings(dispatch, channel, connection_generation),
      ]
      if channel == Local && model.is_desktop {
        commands.push(ssh_load(dispatch))
      }
      // Both the composer and the independently selected Skills library
      // refresh their own device after its connection is restored.
      if channel == model.focused ||
        (
          model.skills.selection() is Some({ library: Host(selected), .. }) &&
          channel == selected
        ) {
        commands.push(fetch_installed_skills(dispatch, channel))
      }
      if channel == model.focused {
        // Codex conversations are always visible in the global sidebar, so
        // populate that focused-host catalog on bridge readiness rather than
        // waiting for a separate Codex page to be opened.
        commands.push(dispatch(Codex(channel~, @codex.Msg::refresh())))
        // Self-update and the relay sign-in are the desktop window's alone
        // (see `is_desktop`); a browser never checks, so neither UI
        // materializes there. The startup update check rides here so it
        // only runs once the bridge can carry it.
        if model.is_desktop {
          commands.push(fetch_system_appearance(dispatch))
          commands.push(model.fetch_app_info(dispatch))
          commands.push(check_for_updates(dispatch, explicit=false))
          commands.push(fetch_remote_status(dispatch))
        }
      }
      // Delta streams are not replayable across a connection boundary; keep
      // none of the pre-gap fragment, or the first post-gap delta would splice
      // onto stale text. Compaction has no wire resync in this protocol: an
      // local queued/requested/in-flight marker is released here so a missed
      // terminal event cannot disable Send forever. Any receipt still pending
      // at this boundary can no longer arrive, so its entry ends here. If the
      // host still compacts, its next prompt rejection is a transient,
      // visible local failure.
      let conversations = model.conversations.map(conv => {
        if conv.device == channel {
          let conv = conv.clear_streams().forget_awaiting_inputs()
          {
            ..conv,
            controls: conv.controls.observe_compaction(
              queued=false,
              compacting=false,
              baseline=true,
            ),
            pending_approval: None,
          }
        } else {
          conv
        }
      })
      let model = model.replace_device({
        ..dev,
        bridge: Connected,
        reconnect_failures: 0,
        reconnect_paused: false,
        connection_generation,
        approval_snapshot: None,
        questions: dev.questions.reconnecting(),
        sessions_request_generation,
        archived_request_generation,
        projects_request_generation,
        archive_overrides: [],
        session_pull_requests: {},
        project_catalog: None,
        // Worktree notifications are not replayed across a connection gap.
        // Keep every workspace blocked until this connection returns a fresh
        // list (or a newer `worktree.changed` broadcast) instead of trusting
        // placement cached before the disconnect.
        worktrees: [],
        // Same rule for the settings mirror: a default changed by another
        // client during the gap must not be copied into a chat created
        // before this connection's re-read lands. Absent rows read as the
        // safe Local default.
        workspace_settings: [],
        // Replies from writes issued on the dead bridge carry their captured
        // generation and are ignored below. The new host may have restarted
        // its in-memory settings revision, so its first authoritative status
        // starts a fresh monotonic round.
        host_settings: HostSettingsMirror::loading(),
      })
      let model = if channel == model.focused {
        if model.api_setup_open {
          commands.push(@dialog.close("api-setup-dialog"))
        }
        { ..model.reset_api_setup(), conversations, }
      } else {
        { ..model, conversations, }
      }
      // The resync's other half: whatever landed while this client was away
      // (another client's prompts, items a still-running turn completed, a
      // finished run's verdict) exists only in the store. Reads happen
      // exactly where this client was absent: the conversation on screen
      // re-reads now, every other one re-reads when opened (`OpenSession`
      // always reloads). An in-flight user load keeps right of way.
      let model = if channel == model.focused {
        match model.find_conversation(channel, model.active_session) {
          Some(conv) if (
              model.can_reload_transcript(conv) || conv.sync is Reloading(..)
            ) &&
            model.loading_conversation is None => {
            // A real engine pump can restart while the transport remains
            // open. If an older read is already in flight, it may carry a
            // pre-ready cut, so require one follow-up generation rather than
            // treating the old single-flight request as sufficient.
            let (model, generation) = model.ensure_transcript_reload_after_current(
              conv,
            )
            if generation is Some(generation) {
              commands.push(
                session_snapshot_command(
                  dispatch,
                  channel,
                  model,
                  conv.session_id,
                  generation,
                  false,
                ),
              )
            }
            model
          }
          _ => model
        }
      } else {
        model
      }
      // Attachment changes are not replayed across a connection gap.
      let model = if model.changes.conversation is Some(Host(conversation)) &&
        conversation.channel == channel {
        let (cmd, changes) = @session_changes.update(
          dispatch.map(msg => Changes(msg)),
          Changed(Host(conversation)),
          model.changes,
        )
        commands.push(cmd)
        { ..model, changes, }
      } else {
        model
      }
      guard channel == model.focused else {
        return (@cmd.batch(commands), model)
      }
      (
        @cmd.batch(commands),
        {
          // The host this bridge just (re)connected to may be a fresh
          // process with no filesystem watcher; forgetting what was watched
          // makes the post-dispatch panel sync re-issue `fs.watch` instead
          // of reading the stale record as "already placed". An unusable
          // endpoint does not route anywhere from here: the settings
          // snapshot this connection fetches decides whether the API-setup
          // modal opens.
          ..model,
          file_panel: { ..model.file_panel, watching: None, },
        },
      )
    }
    BridgeUnavailable(message) =>
      (@cmd.none, model.replace_device({ ..dev, bridge: BridgeLost(message), }))
    // Only the desktop window's local host ships with its frontend. SSH hosts
    // can use an explicitly selected executable from a different build.
    HostMismatched =>
      if model.is_desktop && channel is Local {
        update_device_msg(dispatch, channel, BridgeReady, model)
      } else {
        (
          @cmd.none,
          model.replace_device({
            ..dev,
            bridge: HostIncompatible,
            reconnect_paused: false,
          }),
        )
      }
    ChannelDown(websocket_epoch~) => {
      // A close callback may already be queued when sign-out retires a
      // device. If the same relay id is later re-added, it owns a new epoch
      // and must not inherit the retired connection's failure or timer.
      guard websocket_epoch == dev.websocket_epoch else {
        return (@cmd.none, model)
      }
      // Count the loss and schedule the next attempt. Because the attempt
      // comes back through this function, a removed or re-added device fails
      // the state/epoch guards and its old loop simply ends.
      let failures = dev.reconnect_failures + 1
      let bridge = if failures >= WsLostAfter {
        BridgeLost(
          match model.locale {
            SimplifiedChinese =>
              "无法连接 MoonBit 365。请确认 MoonBit 365 正在运行，然后重新打开此页面。"
            TraditionalChinese =>
              "無法連線 MoonBit 365。請確認 MoonBit 365 正在執行，然後重新開啟此頁面。"
            Japanese =>
              "MoonBit 365 に接続できません。MoonBit 365 が起動していることを確認して、このページを開き直してください。"
            English =>
              "Can't reach MoonBit 365. Make sure MoonBit 365 is running, then reopen this page."
            Spanish =>
              "No se puede conectar con MoonBit 365. Comprueba que esté en ejecución y vuelve a abrir esta página."
          },
        )
      } else {
        Connecting
      }
      if model.page_hidden {
        (
          @cmd.none,
          model.replace_device({
            ..dev,
            bridge,
            reconnect_failures: failures,
            reconnect_paused: true,
          }),
        )
      } else {
        (
          @cmd.delay(
            dispatch(
              FromDevice(
                channel,
                ReconnectDue(websocket_epoch~, attempt=dev.reconnect_attempt),
              ),
            ),
            reconnect_delay(failures),
          ),
          model.replace_device({
            ..dev,
            bridge,
            reconnect_failures: failures,
            reconnect_paused: false,
          }),
        )
      }
    }
    ReconnectDue(websocket_epoch~, attempt~) => {
      guard websocket_epoch == dev.websocket_epoch &&
        attempt == dev.reconnect_attempt else {
        return (@cmd.none, model)
      }
      guard !(dev.bridge is Connected || dev.bridge is HostIncompatible) else {
        return (@cmd.none, model)
      }
      if model.page_hidden {
        (@cmd.none, model.replace_device({ ..dev, reconnect_paused: true, }))
      } else {
        (
          @cmd.none,
          model.replace_device({
            ..dev,
            reconnect_attempt: dev.reconnect_attempt + 1,
            reconnect_paused: false,
          }),
        )
      }
    }
    FilePanel(msg) => {
      // The file panel serves the focused conversation; a background
      // device's fs/diagnostics noise must not re-stat or redraw it.
      guard channel == model.focused else { return (@cmd.none, model) }
      update_msg(dispatch, FileEditor(msg), model)
    }
    HostSettingsLoadFailed(message, connection_generation~) => {
      guard connection_generation == dev.connection_generation else {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        model.map_host_settings(channel, mirror => {
          ..mirror,
          error: Some(message),
        }),
      )
    }
    HostSettingsLoaded(settings, connection_generation~) => {
      guard connection_generation is None ||
        (connection_generation is Some(gen) && gen == dev.connection_generation) else {
        return (@cmd.none, model)
      }
      // A `settings.changed` broadcast (generation None) arrives from every
      // connected device; each lands on its own device's mirror.
      let mirror = dev.host_settings
      if !mirror.accepts(settings) {
        (@cmd.none, model)
      } else if mirror.saves > 0 {
        (
          @cmd.none,
          model.map_host_settings(channel, mirror => mirror.hold(settings)),
        )
      } else {
        // The settled mirror decides the modal (`settle_api_setup`); the
        // dismissal flag — not the mirror, which a reconnect clears — is
        // what keeps a "Not now" quiet across snapshots.
        let next = model.apply_host_settings(channel, settings)
        let next = if channel == next.focused {
          next.settle_api_setup()
        } else {
          next
        }
        next.settled(dispatch, channel, was_open=model.api_setup_open)
      }
    }
    HostSettingsApplied(settings, connection_generation~) => {
      guard connection_generation == dev.connection_generation else {
        return (@cmd.none, model)
      }
      // A save may settle after the user switched devices; it settles on
      // the device it was issued against.
      let mirror = dev.host_settings.write_settled().hold(settings)
      let next = model.map_host_settings(channel, _ => mirror)
      if mirror.saves > 0 {
        (next.api_setup_dialog(channel, was_open=model.api_setup_open), next)
      } else {
        next
        .flush_host_settings(channel)
        .settled(dispatch, channel, was_open=model.api_setup_open)
      }
    }
    ApiBalanceLoaded(reply, request~) =>
      (@cmd.none, model.receive_api_balance(channel, reply, request))
    HostSettingsSaveFailed(message, connection_generation~) => {
      guard connection_generation == dev.connection_generation else {
        return (@cmd.none, model)
      }
      let mirror = dev.host_settings.write_settled()
      let settled = mirror.saves == 0
      let next = model.map_host_settings(channel, _ => mirror)
      let next = if settled { next.flush_host_settings(channel) } else { next }
      let (notice, notified) = next.notify_notice(
        dispatch,
        SaveSettings(message.to_string()),
      )
      let commands = [
        notice,
        next.api_setup_dialog(channel, was_open=model.api_setup_open),
      ]
      if settled {
        // No successful reply may follow to correct the optimistic form.
        // An authoritative get (same-revision statuses are accepted) restores
        // host truth after a definite or ambiguous write failure.
        commands.push(
          fetch_host_settings(dispatch, channel, dev.connection_generation),
        )
      }
      (@cmd.batch(commands), notified)
    }
    SteerUndelivered(session~, submission_id~, text~, run_id~) => {
      // The response path failed and the host may or may not have taken the
      // steer. Neither answer is knowable here and neither is worth guessing
      // at: the entry ends, and the transcript says what actually happened.
      ignore(text)
      if model.find_conversation(channel, session) is Some(conv) {
        let (next, changed) = conv.acknowledge_steer(
          submission_id,
          Some(run_id),
        )
        if changed {
          (@cmd.none, model.replace_conversation(next))
        } else {
          (@cmd.none, model)
        }
      } else {
        (@cmd.none, model)
      }
    }
    SteerRejected(session~, submission_id~, run_id~) =>
      // A concrete `steered:false` cannot later commit. Retire the queue entry
      // and restore its exact draft; a later same-text submission is unrelated.
      if model.find_conversation(channel, session) is Some(conv) {
        let (next, removed) = conv.reject_steer(submission_id, Some(run_id))
        if removed {
          model
          .replace_conversation(next)
          .notify_error(dispatch, SteerDroppedNotice)
        } else {
          (@cmd.none, model)
        }
      } else {
        (@cmd.none, model)
      }
    QueueAccepted(session~, action~, run_id~) => {
      guard model.find_conversation(channel, session) is Some(conv) else {
        return (@cmd.none, model)
      }
      let next = match action {
        @protocol.QueueAdd(id~, ..) => {
          let (next, _) = conv.acknowledge_steer(id, Some(run_id))
          next
        }
        @protocol.QueueEdit(id~, text=content, images~) => {
          let queued_inputs = conv.queued_inputs.copy()
          // The engine may already have consumed the item while the save
          // response was travelling back. Still settle the accepted draft.
          if queued_inputs.search_by(item => item.id == id) is Some(index) {
            queued_inputs[index] = {
              id,
              content,
              images: images.map(url => { name: "Image", url, }),
            }
          }
          // A held shell result may have taken ownership of the composer.
          // Reflect the accepted queue edit without consuming that new draft.
          guard conv.queue_edit
            is Some(
              Saving(id=saving_id, run_id=saving_run, ..)
              | SavingDetached(id=saving_id, run_id=saving_run),
            ) &&
            saving_id == id &&
            saving_run == run_id else {
            return (
              @cmd.none,
              model.replace_conversation({ ..conv, queued_inputs, }),
            )
          }
          if conv.queue_edit is Some(SavingDetached(..)) {
            return (
              @cmd.none,
              model.replace_conversation({
                ..conv,
                queued_inputs,
                queue_edit: None,
              }),
            )
          }
          // Editors can attach context while the composer is locked. Consume
          // only unchanged mentions from the submitted snapshot; new or
          // updated selections belong to the next draft.
          let mentions = match conv.queue_edit {
            Some(Saving(mentions=submitted, ..)) => {
              let mut remaining : @composer.Draft = {
                task: "",
                images: [],
                mentions: conv.mentions.filter(mention => {
                  !submitted.contains(mention)
                }),
              }
              // Review chips merge selections from the same source. Remove
              // the submitted lines from that union, preserving later ones.
              for mention in submitted {
                if mention.ref_ is ReviewChanges(selection) {
                  remaining = remaining.with_review_changes(
                    selection,
                    adding=false,
                  )
                }
              }
              remaining.mentions
            }
            _ => conv.mentions
          }
          let next = {
            ..conv,
            queued_inputs,
            task: "",
            images: [],
            mentions,
            composer_draft_present: false,
            queue_edit: None,
          }
          return (
            @cmd.none,
            {
              ..model.replace_conversation(next),
              submission_sequence: model.submission_sequence + 1,
            },
          )
        }
        @protocol.QueueWithdraw(id~) | @protocol.QueueSteer(id~) => {
          let (next, _) = conv.remove_queued_input(id)
          next
        }
      }
      (@cmd.none, model.replace_conversation(next))
    }
    QueueEditRejected(session~, id~, run_id~, message~) => {
      guard model.find_conversation(channel, session) is Some(conv) &&
        conv.queue_edit
        is Some(
          Saving(id=saving_id, run_id=saving_run, ..)
          | SavingDetached(id=saving_id, run_id=saving_run),
        ) &&
        saving_id == id &&
        saving_run == run_id else {
        return (@cmd.none, model)
      }
      model
      .replace_conversation({
        ..conv,
        queue_edit: if conv.queue_edit is Some(Saving(..)) &&
          conv.queued_inputs.any(item => item.id == id) {
          Some(Editing(id~))
        } else {
          None
        },
      })
      .notify_error(dispatch, message)
    }
    QueueAddRejected(session~, submission_id~, run_id~) =>
      if model.find_conversation(channel, session) is Some(conv) {
        let (next, removed) = conv.reject_steer(submission_id, Some(run_id))
        if removed {
          let (next, _) = next.remove_queued_input(submission_id)
          model
          .replace_conversation(next)
          .notify_error(
            dispatch,
            match model.locale {
              SimplifiedChinese =>
                "消息未加入队列（发送时任务已结束），已放回输入框。"
              TraditionalChinese =>
                "訊息未加入佇列（傳送時任務已結束），已放回輸入框。"
              Japanese =>
                "送信時にタスクが終了したため、メッセージをキューに追加せず入力欄に戻しました。"
              English =>
                "Message was not queued (the task ended as you sent it) — it is back in the composer."
              Spanish =>
                "El mensaje no se añadió a la cola (la tarea terminó mientras lo enviabas); está de nuevo en el cuadro de redacción."
            },
          )
        } else {
          (@cmd.none, model)
        }
      } else {
        (@cmd.none, model)
      }
    QueueSteerRejected(session~, submission_id~, run_id~, message~) =>
      if model.find_conversation(channel, session) is Some(conv) {
        let (next, removed) = conv.acknowledge_steer(
          submission_id,
          Some(run_id),
        )
        if removed {
          model.replace_conversation(next).notify_error(dispatch, message)
        } else {
          (@cmd.none, model)
        }
      } else {
        (@cmd.none, model)
      }
    CancelNotOpen(run_id~) => {
      guard model.conversation_by_run(channel, run_id) is Some(conv) else {
        return (@cmd.none, model)
      }
      // The id-addressed reply is authoritative: this exact run is no longer
      // open at the host. Close the optimistic Cancelling phase immediately,
      // then ask for the saved settlement so the ordinary Finished path can
      // recover its outcome and refresh the transcript. A successor that won
      // the race has another id and is left untouched by the guard above.
      let closed = conv.clear_streams().forget_steers_for_run(run_id)
      let closed = if closed.pending_approval
        is Some({ run_id: Some(owner), .. }) &&
        owner == run_id {
        { ..closed, pending_approval: None, }
      } else {
        closed
      }
      let updated = model.replace_conversation({
        ..closed,
        run: NoRun(ended=None),
        last_run_id: Some(run_id),
      })
      (
        fetch_runs(
          dispatch,
          channel,
          updated.run_snapshot_frontier(channel),
          dev.connection_generation,
        ),
        updated,
      )
    }
    CancelFailed(run_id~, message~) => {
      guard model.conversation_by_run(channel, run_id) is Some(conv) &&
        conv.run is Open(run_id=current, stage=Cancelling) &&
        current == run_id else {
        return (@cmd.none, model)
      }
      // Stop was optimistic. If delivery failed, hand the control back while
      // a runs snapshot determines whether the engine is in fact still live.
      let retryable = model.replace_conversation({
        ..conv,
        run: Open(run_id~, stage=AtStep(None)),
      })
      let (notice, notified) = retryable.notify_error(dispatch, message)
      (
        @cmd.batch([
          notice,
          fetch_runs(
            dispatch,
            channel,
            notified.run_snapshot_frontier(channel),
            dev.connection_generation,
          ),
        ]),
        notified,
      )
    }
    SessionsLoaded(items, connection_generation~, request_generation~) => {
      guard connection_generation == dev.connection_generation &&
        request_generation == dev.sessions_request_generation else {
        return (@cmd.none, model)
      }
      // Whole-list replies have no store revision. An identity notification
      // delivered after this request was issued wins for its session: remove
      // newly archived rows and retain newly unarchived rows from the current
      // model when the stale reply omitted them.
      let items = items.filter(item => {
        let disposition = dev.archive_override({
          session: item.id,
          workspace: item.workspace,
        })
        !dev.is_chat_workspace(item.workspace) &&
        disposition != Some(ArchiveStored) &&
        disposition != Some(ArchiveDeleted)
      })
      for fact in dev.archive_overrides {
        if fact.disposition is ArchiveLive &&
          !items.any(item => fact.key.matches(item)) {
          for current in dev.sessions {
            if fact.key.matches(current) {
              items.push(current)
            }
          }
        }
      }
      // A commit or Started broadcast can materialize a conversation before
      // session.list tells this page which durable store owns it. Reconcile
      // that provisional placement from the list before any later send: an
      // empty workspace hint here would otherwise fork the same session into
      // the default store.
      let conversations = model.conversations.map(conv => {
        if conv.device == channel {
          let mut project = conv.project()
          for item in items {
            if item.id == conv.session_id {
              project = item.workspace
            }
          }
          {
            ..conv,
            workspace: dev.conversation_workspace(
              project,
              conv.session_id,
              conv.workspace,
            ),
          }
        } else {
          conv
        }
      })
      let mut active_project = dev.active_project
      if channel == model.focused {
        for item in items {
          if item.id == model.active_session {
            active_project = Some(item.workspace)
          }
        }
      }
      let mut next = {
        ..model.replace_device({ ..dev, sessions: items, active_project, }),
        conversations,
      }
      let commands : Array[@cmd.Cmd] = []
      // A client can miss session.changed while disconnected. A live row from
      // this connection is then the first proof that a cached read-only record
      // was restored elsewhere. Reclassify it before the archived-list reply:
      // the override admits new commits immediately, and the new transcript
      // generation fences the archived request started by BridgeReady.
      for conv in next.conversations {
        let key : ArchiveRecordKey = {
          session: conv.session_id,
          workspace: conv.project(),
        }
        if conv.device == channel &&
          conv.is_archived_read_only() &&
          items.any(item => key.matches(item)) {
          let foreground = channel == next.focused &&
            next.active_session == conv.session_id
          next = next.with_archive_override(channel, key, ArchiveLive)
          let (updated, generation) = next.begin_transcript_reload({
            ..conv,
            record: LiveRecord,
            sync: Synced,
          })
          next = if foreground {
            {
              ..updated,
              loading_conversation: Some({ channel, session: conv.session_id, }),
            }
          } else {
            updated
          }
          if generation is Some(generation) {
            commands.push(
              session_snapshot_command(
                dispatch,
                channel,
                next,
                conv.session_id,
                generation,
                foreground,
              ),
            )
          }
        }
      }
      // A start or a goal may have been accepted just before the connection
      // vanished, while the first BridgeReady load raced persistence and
      // returned empty. The session list is later durable proof that a record
      // now exists: use that edge to retry exactly the unresolved recoveries.
      for conv in next.conversations {
        if conv.device == channel &&
          conv.awaits_durable_proof() &&
          !(conv.sync is Reloading(..)) &&
          items.any(item => item.id == conv.session_id) {
          let (updated, generation) = next.begin_transcript_reload(conv)
          next = updated
          if generation is Some(generation) {
            commands.push(
              session_snapshot_command(
                dispatch,
                channel,
                next,
                conv.session_id,
                generation,
                false,
              ),
            )
          }
        }
      }
      let pr_urls = collect_session_pull_requests(
        items,
        dev.session_pull_requests,
      )
      let (pr_cmd, next) = batch_lookup_pull_requests(
        dispatch,
        channel,
        pr_urls,
        force=false,
        next,
      )
      commands.push(pr_cmd)
      (@cmd.batch(commands), next)
    }
    ProjectsLoaded(
      paths,
      connection_generation~,
      request_generation~,
      chat_root~,
    ) => {
      guard connection_generation == dev.connection_generation &&
        request_generation == dev.projects_request_generation else {
        return (@cmd.none, model)
      }
      // The registry snapshot is also the authority for what this page may
      // keep open. `adopt_projects` drops conversations from detached
      // stores; their durable records remain on disk and return through the
      // next session list after the workspace is attached again.
      adopt_projects(
        dispatch,
        channel,
        model.replace_device({ ..dev, chat_root, }),
        paths,
      )
    }
    ProjectsLoadFailed(message~, connection_generation~, request_generation~) => {
      guard connection_generation == dev.connection_generation &&
        request_generation == dev.projects_request_generation else {
        return (@cmd.none, model)
      }
      // A failed read preserves the last inventory and any independent add
      // still waiting for its commit. Only mutation failures settle an add.
      model
      .replace_device({ ..dev, project_catalog: Some(Err(message)), })
      .notify_notice(dispatch, WorkspaceFailure(message))
    }
    ProjectsChanged(paths, chat_root~) => {
      // The post-commit broadcast is newer than every list request issued so
      // far. Advance the token before applying it, so an older list reply can
      // never roll any client back after this canonical mutation order.
      let next = model.replace_device({
        ..dev,
        chat_root,
        projects_request_generation: dev.projects_request_generation + 1,
      })
      adopt_projects(dispatch, channel, next, paths)
    }
    ProjectAddCommitted(added~, paths~) => {
      // Identity resolution for a pending add-and-focus. This reply is the
      // canonical list right after our own commit, so the picked directory
      // is in it — as picked, or under its realpath spelling, in which case
      // it is the reply's one row we did not already know. Anything else
      // (concurrent commits landed between our known snapshot and ours) is
      // not provably ours: stand down rather than guess. `added` pairs the
      // reply with its confirm: a reply for a directory the pending is not
      // about answers a superseded confirm and is ignored outright — the
      // current confirm's own reply is still on its way.
      guard model.pending_project_adoption is Some(pending) &&
        pending.channel == channel &&
        pending.requested == added else {
        return (@cmd.none, model)
      }
      let target = if paths.contains(pending.picked) {
        Some(pending.picked)
      } else {
        match paths.filter(path => !pending.known.contains(path)) {
          [added] => Some(added)
          _ => None
        }
      }
      guard target is Some(target) else {
        return (@cmd.none, { ..model, pending_project_adoption: None, })
      }
      if dev.projects.contains(target) {
        // The commit broadcast beat this reply and the row already exists:
        // focus it now, the way the row's own ＋ does.
        let cleared = { ..model, pending_project_adoption: None, }
        let (focus_cmd, focused) = focus_added_project(
          dispatch,
          channel,
          target,
          pending.codex_draft,
          cleared,
        )
        (@cmd.batch([focus_cmd, reveal_active_project()]), focused)
      } else {
        // The row is not on this page yet; the snapshot that brings it
        // finishes the focus.
        (
          @cmd.none,
          {
            ..model,
            pending_project_adoption: Some({
              ..pending,
              resolved: Some(target),
            }),
          },
        )
      }
    }
    ProjectFailed(message) => {
      // A failed mutation also settles any confirmed add still waiting to
      // focus its project: nothing was committed on its behalf.
      let model = if model.pending_project_adoption is Some(pending) &&
        pending.channel == channel {
        { ..model, pending_project_adoption: None, }
      } else {
        model
      }
      model.notify_notice(dispatch, WorkspaceFailure(message.to_string()))
    }
    WorkspaceSettingsLoaded(
      workspace~,
      worktree_mode~,
      checkout_submodules~,
      submodule_checkout_timeout_seconds~,
      connection_generation~,
      request_generation~,
    ) => {
      // The same per-workspace staleness fence as `WorktreesLoaded` — plus a
      // registry-membership check, because pruning a detached workspace's
      // row also discards the generation it was applied under. Without the
      // membership check, a straggler reply issued before the detach would
      // pass the reset (-1) fence and resurrect a row that could outlive a
      // reattach until the fresh fan-out answers.
      guard dev.projects.contains(workspace) &&
        connection_generation == dev.connection_generation &&
        request_generation > dev.workspace_settings_generation(workspace) else {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        model.replace_device(
          dev.with_workspace_settings(
            workspace,
            worktree_mode,
            generation=request_generation,
            checkout_submodules~,
            submodule_checkout_timeout_seconds~,
          ),
        ),
      )
    }
    WorkspaceSettingsChanged(
      workspace~,
      worktree_mode~,
      checkout_submodules~,
      submodule_checkout_timeout_seconds~,
    ) => {
      // A broadcast can race the detach commit the same way a reply can
      // (the hub orders them per client, so an attach is always processed
      // before settings broadcasts that follow it).
      guard dev.projects.contains(workspace) else { return (@cmd.none, model) }
      // The post-commit broadcast is newer than every list request issued so
      // far; advance the mint and stamp this workspace's row with the new
      // token so an older reply for it can never roll the broadcast back.
      let workspace_settings_request_generation = dev.workspace_settings_request_generation +
        1
      (
        @cmd.none,
        model.replace_device({
          ..dev.with_workspace_settings(
            workspace,
            worktree_mode,
            generation=workspace_settings_request_generation,
            checkout_submodules~,
            submodule_checkout_timeout_seconds~,
          ),
          workspace_settings_request_generation,
        }),
      )
    }
    WorkspaceSettingsSaveFinished(
      workspace~,
      connection_generation~,
      request_generation~,
      result~,
    ) => {
      guard dev.projects.contains(workspace) &&
        connection_generation == dev.connection_generation else {
        return (@cmd.none, model)
      }
      match result {
        Ok(_) =>
          (
            @cmd.none,
            model.finish_workspace_settings_save(
              channel,
              workspace,
              request_generation,
              None,
            ),
          )
        Err(message) => {
          // Preserve the failure notification and authoritative re-read;
          // only the matching pending write may change dialog feedback.
          let reread_generation = dev.workspace_settings_request_generation + 1
          let notice = SaveWorkspace(
            workspace.path.to_string(),
            message.to_string(),
          )
          let message = notice_text(model.locale, notice)
          let model = model.finish_workspace_settings_save(
            channel,
            workspace,
            request_generation,
            Some(message),
          )
          let (toast, next) = model.notify_notice(dispatch, notice)
          (
            @cmd.batch([
              toast,
              fetch_workspace_settings(
                dispatch,
                channel,
                workspace,
                dev.connection_generation,
                reread_generation,
              ),
            ]),
            next.replace_device({
              ..dev,
              workspace_settings_request_generation: reread_generation,
            }),
          )
        }
      }
    }
    WorktreesLoaded(
      rows,
      workspace~,
      connection_generation~,
      request_generation~,
    ) => {
      // The staleness fence is per workspace: this reply is stale only when
      // THIS workspace's rows were already applied under a newer token — a
      // broadcast for a sibling workspace must not discard it.
      guard connection_generation == dev.connection_generation &&
        request_generation > dev.worktree_generation(workspace) else {
        return (@cmd.none, model)
      }
      let next_dev = dev.with_worktrees(
        workspace,
        rows,
        generation=request_generation,
      )
      let next = model.replace_device(next_dev)
      // A fresh list can be the first proof that a binding disappeared while
      // this client was disconnected. Spend one Git request number just like
      // the live broadcast path: every conversation unbound by this snapshot
      // must reject branch and pull-request answers still in flight for the
      // checkout that no longer owns it.
      let (fence, next) = next.mint_git_request()
      let conversations = next.rebind_project_conversations(
        channel,
        workspace,
        next_dev,
        fence~,
      )
      // The list reply is the reconnect catch-up path: live
      // `worktree.changed` notifications are not replayed after a gap, so the
      // accepted snapshot must also repair the selected Codex task's placement.
      { ..next, conversations, }.apply_codex_worktree_snapshot(
        dispatch, channel, workspace, rows,
      )
    }
    WorktreesFailed(
      workspace~,
      connection_generation~,
      request_generation~,
      message~,
    ) => {
      // A later snapshot or broadcast for this workspace makes an older
      // failure irrelevant, just as a dead connection's rejection must not
      // pop over the newly connected UI.
      guard connection_generation == dev.connection_generation &&
        request_generation > dev.worktree_generation(workspace) else {
        return (@cmd.none, model)
      }
      model.notify_notice(
        dispatch,
        ListWorktrees(workspace.path.to_string(), message.to_string()),
      )
    }
    WorktreesChanged(rows, workspace~) => {
      // The post-commit broadcast is newer than every list request issued so
      // far; advance the mint and stamp this workspace's rows with the new
      // token so an older reply for it can never roll the broadcast back.
      let worktrees_request_generation = dev.worktrees_request_generation + 1
      let next_dev = {
        ..dev.with_worktrees(
          workspace,
          rows,
          generation=worktrees_request_generation,
        ),
        worktrees_request_generation,
      }
      let next = model.replace_device(next_dev)
      // Every conversation this broadcast unbinds is unbound at the same
      // instant, so one spent request number fences all of their probes.
      let (fence, next) = next.mint_git_request()
      // Only an actual registry-row removal unbinds its conversations. Archive
      // keeps the row with `present: false`, so it passes through unchanged and
      // later Unarchive still surfaces Repair. Stand down any staged confirm
      // only when the placement itself disappeared.
      let conversations = next.rebind_project_conversations(
        channel,
        workspace,
        next_dev,
        fence~,
      )
      // An open discard dialog whose mapping just disappeared (a protocol
      // client explicitly removed the worktree) must close too:
      // confirming it later would fire a stale forced archive.
      let archive_confirm = match next.archive_confirm {
        Some(confirm) if confirm.channel == channel &&
          next.find_conversation(channel, confirm.session) is Some(conv) &&
          conv.project() == workspace &&
          !rows.any(row => row.sessions.contains(confirm.session)) => None
        other => other
      }
      let close = if next.archive_confirm is Some(_) && archive_confirm is None {
        @dialog.close("chat-worktree-archive-dialog")
      } else {
        @cmd.none
      }
      let next = { ..next, conversations, archive_confirm, }
      // `worktree.create` commits and broadcasts the owner row before the
      // initiating frontend receives its turn reply. Apply the same accepted
      // snapshot transition as reconnect, so every frontend displaying this
      // Codex task moves its native roots together.
      let (command, next) = next.apply_codex_worktree_snapshot(
        dispatch, channel, workspace, rows,
      )
      (@cmd.batch([close, command]), next)
    }
    WorktreeCreated(workspace~, name~, session~) => {
      // The chain's checkout exists: bind the composing conversation, so
      // the chip shows and a retried submit reuses the same environment.
      guard model.find_conversation(channel, session) is Some(conv) &&
        conv.workspace is Project(root=current) &&
        current == workspace else {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        model.replace_conversation({
          ..conv,
          workspace: Worktree(project=workspace, name~),
          worktree_mode: false,
        }),
      )
    }
    ArchiveNeedsForce(session~, refusal~) =>
      // The host refused to archive over the worktree's uncommitted
      // changes; stage the discard-confirmation dialog, whose confirm
      // retries with force.
      (
        @dialog.show("chat-worktree-archive-dialog"),
        { ..model, archive_confirm: Some({ channel, session, refusal, }), },
      )
    DeleteStopped(key~, checkout~) =>
      update_device_msg(
        dispatch,
        channel,
        DeleteChecked(key~, checkout=Some(checkout)),
        model.settle_delete(channel, key),
      )
    DeleteChecked(key~, checkout~) => {
      // Only the question still outstanding opens a dialog, and only for a
      // chat still listed, titled from the record as it is listed now.
      guard model.delete_pending is Some((asked_channel, asked)) &&
        asked_channel == channel &&
        asked == key &&
        dev.sessions.iter().find_first(item => key.matches(item)) is Some(item) else {
        return (@cmd.none, model)
      }
      (
        @dialog.show("delete-chat-dialog"),
        {
          ..model,
          delete_confirm: Open(
            HostDelete({
              channel,
              key,
              title: session_item_label(item),
              target: LiveChat(checkout~),
            }),
          ),
          delete_pending: None,
        },
      )
    }
    // Navigation owns the load error; retain the last successful inventory.
    ArchivedFailed(..) => (@cmd.none, model)
    ArchivedLoaded(
      items,
      connection_generation~,
      request_generation~,
      fresh_session~,
    ) => {
      guard connection_generation == dev.connection_generation &&
        request_generation == dev.archived_request_generation else {
        return (@cmd.none, model)
      }
      // A newer unarchive notification wins over an older whole-list reply;
      // a newer archive notification is supplemented from the current list
      // when that reply predates the move.
      let items = items.filter(item => {
        let disposition = dev.archive_override({
          session: item.id,
          workspace: item.workspace,
        })
        !dev.is_chat_workspace(item.workspace) &&
        disposition != Some(ArchiveLive) &&
        disposition != Some(ArchiveDeleted)
      })
      for fact in dev.archive_overrides {
        if fact.disposition is ArchiveStored &&
          !items.any(item => fact.key.matches(item)) {
          for current in dev.archived {
            if fact.key.matches(current) {
              items.push(current)
            }
          }
        }
      }
      // An archive mutation response can beat its session.changed callback.
      // Treat a newly observed archived row as a local tombstone immediately,
      // so a stale live-list reply cannot reopen it in that delivery gap.
      let mut next = model
      for item in items {
        let key : ArchiveRecordKey = {
          session: item.id,
          workspace: item.workspace,
        }
        if next.archive_override(channel, key) is None {
          next = next.with_archive_override(channel, key, ArchiveStored)
        }
      }
      let archived_now = (id : String, workspace : @common.Uri) => {
        items.any(item => item.id == id && item.workspace == workspace)
      }
      // The selected row may still be loading while another conversation is
      // active. Its exact store-qualified identity, not `active_session`, owns
      // the fallback when an archive reply removes it.
      if next.conversation_selection() is Some(selected) &&
        selected.record is LiveRecord &&
        archived_now(selected.session, selected.workspace) {
        next = replace_removed_selection(
          next,
          channel,
          selected.session,
          fresh_session,
          selected.workspace,
          LiveRecord,
        )
      }
      let conversations = next.conversations.filter(conv => {
        conv.device != channel ||
        !archived_now(conv.session_id, conv.project()) ||
        conv.is_archived_read_only()
      })
      guard next.device_state(channel) is Some(ndev) else {
        return (@cmd.none, { ..next, conversations, })
      }
      let sessions = ndev.sessions.filter(item => {
        !archived_now(item.id, item.workspace)
      })
      (
        @cmd.none,
        {
          ..next.replace_device({ ..ndev, archived: items, sessions, }),
          conversations,
        },
      )
    }
    ArchivedDeleted(
      key~,
      sessions~,
      items~,
      connection_generation~,
      request_generation~,
      fresh_session~,
    ) => {
      guard connection_generation == dev.connection_generation &&
        request_generation == dev.archived_request_generation else {
        return (@cmd.none, model)
      }
      // Install the permanent tombstone before folding the unversioned list
      // reply. The ordinary ArchivedLoaded reconciliation then rejects both
      // this stale row and any later live-list copy of it.
      let mut tombstoned = model
      for session in sessions {
        tombstoned = tombstoned.with_archive_override(
          channel,
          { session, workspace: key.workspace, },
          ArchiveDeleted,
        )
      }
      // The selected archived row may still be loading. Replace that exact
      // selection before removing its backing conversation.
      if tombstoned.conversation_selection() is Some(selected) &&
        selected.record is ArchivedRecord &&
        selected.channel == channel &&
        selected.workspace == key.workspace &&
        sessions.contains(selected.session) {
        tombstoned = replace_removed_selection(
          tombstoned,
          channel,
          selected.session,
          fresh_session,
          key.workspace,
          ArchivedRecord,
        )
      }
      if tombstoned.device_state(channel) is Some(ndev) {
        tombstoned = tombstoned.replace_device({
          ..ndev,
          sessions: ndev.sessions.filter(item => {
            item.workspace != key.workspace || !sessions.contains(item.id)
          }),
          archived: ndev.archived.filter(item => {
            item.workspace != key.workspace || !sessions.contains(item.id)
          }),
        })
      }
      let conversations = tombstoned.conversations.filter(conv => {
        conv.device != channel ||
        conv.project() != key.workspace ||
        !sessions.contains(conv.session_id)
      })
      update_device_msg(
        dispatch,
        channel,
        ArchivedLoaded(
          items,
          connection_generation~,
          request_generation~,
          fresh_session~,
        ),
        {
          ..tombstoned,
          conversations,
          delete_confirm: tombstoned.delete_confirm.close(),
        },
      )
    }
    ArchiveFailed(message) => {
      // A definitive refusal usually means this page no longer matches the
      // host's stores — the record moved, or its workspace detached while
      // this sidebar still showed it. Re-adopt the registry snapshot (which
      // prunes detached conversations and refreshes the live list) and the
      // archived list, so the state that made the click possible heals
      // instead of failing identically forever.
      let projects_request_generation = dev.projects_request_generation + 1
      let refresh = fetch_projects(
        dispatch,
        channel,
        dev.connection_generation,
        projects_request_generation,
      )
      let model = model.replace_device({ ..dev, projects_request_generation, })
      let (archived, model) = request_archived_refresh(dispatch, channel, model)
      let (toast, model) = model.notify_notice(
        dispatch,
        ArchiveFailure(message.to_string()),
      )
      (@cmd.batch([refresh, archived, toast]), model)
    }
    DeleteFailed(message, deleting~) => {
      let model = match deleting {
        Some(key) => model.settle_delete(channel, key)
        None => model
      }
      // Either list may be what this page had wrong: the delete targets a
      // live row as well as an archived one.
      let (sessions, model) = request_sessions_refresh(dispatch, channel, model)
      let (archived, model) = request_archived_refresh(dispatch, channel, model)
      let (toast, model) = model.notify_notice(
        dispatch,
        DeleteFailure(message.to_string()),
      )
      (@cmd.batch([sessions, archived, toast]), model)
    }
    WorktreeFailed(message) => model.notify_error(dispatch, message)
    SessionsFailed(message~, connection_generation~, request_generation~) => {
      guard connection_generation == dev.connection_generation &&
        request_generation == dev.sessions_request_generation else {
        return (@cmd.none, model)
      }
      model.notify_notice(dispatch, ListSessions(message.to_string()))
    }
    // Another client archived, restored, or deleted a conversation. Both
    // sidebar lists are stale, but this identity-bearing fact takes effect
    // immediately and remains authoritative over in-flight replies.
    SessionsChanged(change~, key~, fresh_session~) => {
      let (sessions, model) = request_sessions_refresh(dispatch, channel, model)
      let (archived, model) = request_archived_refresh(dispatch, channel, model)
      let (schedules, model) = if model.wants_schedule_updates() &&
        model.focused == channel {
        request_schedules(dispatch, model, List)
      } else {
        (@cmd.none, model)
      }
      let commands = @cmd.batch([sessions, archived, schedules])
      guard model.device_state(channel) is Some(dev) else {
        return (commands, model)
      }
      if change == "deleted" {
        // A record is deleted out of the archive or straight out of the live
        // store; the selection can hold only one of the two.
        let editing_source = model.conversation_fork is Some(pending) &&
          pending.is_edit() &&
          pending.source.channel == channel &&
          pending.source.session == key.session &&
          pending.source.workspace == key.workspace
        let changed = if !editing_source && fresh_session is Some(fresh) {
          let changed = replace_removed_selection(
            model,
            channel,
            key.session,
            fresh,
            key.workspace,
            ArchivedRecord,
          )
          replace_removed_selection(
            changed,
            channel,
            key.session,
            fresh,
            key.workspace,
            LiveRecord,
          )
        } else {
          model
        }
        let sessions = dev.sessions.filter(item => !key.matches(item))
        let archived = dev.archived.filter(item => !key.matches(item))
        let conversations = changed.conversations.filter(conv => {
          editing_source ||
          conv.device != channel ||
          conv.session_id != key.session ||
          conv.project() != key.workspace
        })
        let confirm = match changed.delete_confirm {
          Open(HostDelete(confirm)) if confirm.channel == channel &&
            confirm.key == key => changed.delete_confirm.close()
          other => other
        }
        let next = changed
          .replace_device({ ..dev, sessions, archived, })
          .with_archive_override(channel, key, ArchiveDeleted)
        return (
          commands,
          {
            ..next,
            conversations,
            delete_confirm: confirm,
            // Every delete of this chat is settled by its removal.
            deletes_in_flight: next.deletes_in_flight.filter(entry => {
              entry.channel != channel || entry.key != key
            }),
          },
        )
      }
      if change == "unarchived" {
        let mut restored : @transcript.SessionListItem? = None
        for item in dev.archived {
          if key.matches(item) {
            restored = Some(item)
          }
        }
        let archived = dev.archived.filter(item => !key.matches(item))
        let sessions = dev.sessions.copy()
        if restored is Some(item) &&
          !sessions.any(current => key.matches(current)) {
          sessions.push(item)
        }
        let next = model
          .replace_device({ ..dev, sessions, archived, })
          .with_archive_override(channel, key, ArchiveLive)
        let next = match next.host_selection() {
          Some(selected) if selected.matches_record(
              channel,
              key.session,
              key.workspace,
              ArchivedRecord,
            ) =>
            {
              ..next,
              selected_conversation: Some(
                HostSelection({ ..selected, record: LiveRecord, }),
              ),
            }
          _ => next
        }
        // Fence an archived read that was already in flight, then re-read the
        // now-live record. The transcript stays visible while this new
        // generation settles; only the record source and composer capability
        // change immediately.
        if next.find_conversation(channel, key.session) is Some(conv) &&
          conv.project() == key.workspace &&
          conv.is_archived_read_only() {
          let (next, generation) = next.begin_transcript_reload({
            ..conv,
            record: LiveRecord,
            sync: Synced,
          })
          if generation is Some(generation) {
            let foreground = channel == next.focused &&
              next.active_session == key.session &&
              next.session_project(channel, key.session)
              is Some(session_workspace) &&
              session_workspace == key.workspace
            let next = if foreground {
              {
                ..next,
                loading_conversation: Some({ channel, session: key.session, }),
              }
            } else {
              next
            }
            return (
              @cmd.batch([
                commands,
                session_snapshot_command(
                  dispatch,
                  channel,
                  next,
                  key.session,
                  generation,
                  foreground,
                ),
              ]),
              next,
            )
          }
          return (commands, next)
        }
        return (commands, next)
      }
      if change != "archived" {
        return (commands, model)
      }
      // Invalidate the live target before either async list reply. Keeping a
      // placeholder archived entry also blocks a late session.event from
      // rematerializing it during this window.
      let sessions = dev.sessions.filter(item => !key.matches(item))
      let conversations = model.conversations.filter(conv => {
        conv.device != channel ||
        conv.session_id != key.session ||
        conv.project() != key.workspace ||
        conv.is_archived_read_only()
      })
      let archived = dev.archived.copy()
      if !archived.any(item => key.matches(item)) {
        let mut item : @transcript.SessionListItem = {
          id: key.session,
          title: None,
          workspace: key.workspace,
          workspace_name: "",
          updated_at_ms: None,
          model_settings: None,
          pull_requests: [],
        }
        for live in dev.sessions {
          if key.matches(live) {
            item = live
          }
        }
        archived.push(item)
      }
      let overridden = model.with_archive_override(channel, key, ArchiveStored)
      let overridden = match overridden.device_state(channel) {
        Some(ndev) => overridden.replace_device({ ..ndev, sessions, archived, })
        None => overridden
      }
      let selected_archived = model.conversation_selection() is Some(selected) &&
        selected.matches_record(channel, key.session, key.workspace, LiveRecord)
      let next = {
        ..overridden,
        conversations: if selected_archived {
          model.conversations
        } else {
          conversations
        },
      }
      if selected_archived && fresh_session is Some(fresh) {
        (
          commands,
          replace_removed_selection(
            next,
            channel,
            key.session,
            fresh,
            key.workspace,
            LiveRecord,
          ),
        )
      } else {
        (commands, { ..next, conversations, })
      }
    }
    SessionLoaded(
      session~,
      items~,
      watermark~,
      goal~,
      goal_markers~,
      prediction~,
      generation~,
    ) =>
      apply_session_snapshot(
        dispatch, channel, model, session, items, watermark, goal, goal_markers,
        generation, true, prediction,
      )
    SessionRefreshed(
      session~,
      items~,
      watermark~,
      goal~,
      goal_markers~,
      prediction~,
      generation~,
    ) =>
      apply_session_snapshot(
        dispatch, channel, model, session, items, watermark, goal, goal_markers,
        generation, false, prediction,
      )
    SessionLoadFailed(session~, message~, generation~) =>
      retry_session_snapshot(
        dispatch, channel, model, session, generation, true, message,
      )
    SessionRefreshFailed(session~, generation~) =>
      retry_session_snapshot(
        dispatch,
        channel,
        model,
        session,
        generation,
        false,
        "failed to refresh session \{session}",
      )
    PredictionReceived(session~, prediction~) =>
      if model.find_conversation(channel, session) is Some(conv) {
        (
          @cmd.none,
          model.replace_conversation(conv.with_prediction(Some(prediction))),
        )
      } else {
        (@cmd.none, model)
      }
    SessionCommitted(session~, sequence~, ts~, item~, session_root~) => {
      // The commit names its own store — the exact durable identity rather
      // than a guess. Commits do not precede `agent.connected` (readiness
      // precedes every forwarded notification), but if one ever did, the
      // listing/live guess is what places it.
      //
      // A store this page cannot resolve to a project places nothing: the
      // record could not be told apart from a same-id one in another store,
      // so the commit is dropped rather than attached to a guess.
      guard (match dev.bridge {
          Connected => dev.placement_for_store_root(session_root)
          _ => model.session_project(channel, session)
        })
        is Some(commit_project) else {
        return (@cmd.none, model)
      }
      // Archiving removes live client state after the hub's ordered final
      // commit. A stale/replayed commit seen after that local fact must not
      // resurrect the archived record as a live hidden conversation.
      let key : ArchiveRecordKey = { session, workspace: commit_project, }
      let archived = match dev.archive_override(key) {
        Some(ArchiveStored | ArchiveDeleted) => true
        Some(ArchiveLive) => false
        None => dev.archived.any(item => key.matches(item))
      }
      if archived {
        return (@cmd.none, model)
      }
      // The page holds at most one conversation per (channel, id), so the
      // one this id finds may stand for another store's record — and that
      // record's watermark says nothing about this store's commits. Only a
      // conversation placed in the committed store can have seen them.
      let first_commit_unseen = match
        model.find_conversation(channel, session) {
        Some(conv) if conv.project() == commit_project =>
          !conv.has_seen_durable_sequence(sequence)
        _ => true
      }
      // The listing is store-qualified, so ask whether THIS record is listed:
      // a same-id row from another store is a different durable record and
      // must not suppress the reload that gives this one its sidebar row.
      let listed = dev.sessions.any(item => {
        item.id == session && item.workspace == commit_project
      })
      let refresh_sessions = sequence == 1 && !listed && first_commit_unseen
      // A short foreign run can commit and finish before either the session
      // list or run resync reaches this page. Materialize hidden client state
      // from the commit itself: sequence 1 projects immediately; a later
      // sequence exposes a gap and follows the normal snapshot recovery path.
      let model = if model.find_conversation(channel, session) is None {
        model.replace_conversation(
          model.stored_conversation(
            channel,
            session,
            commit_project,
            LiveRecord,
          ),
        )
      } else {
        model
      }
      let (commit_cmd, next) = if model.find_conversation(channel, session)
        is Some(conv) {
        let commit : BufferedCommit = { sequence, ts, item, }
        match conv.sync {
          // A read is in flight: buffer — its snapshot's watermark decides
          // whether this commit is already contained once it lands.
          Reloading(..) =>
            (@cmd.none, model.replace_conversation(conv.buffer_commit(commit)))
          // A new commit is also a retry signal after a bounded round stopped.
          ReloadFailed(..) => {
            let (model, generation) = model.begin_transcript_reload(
              conv.buffer_commit(commit),
            )
            if generation is Some(generation) {
              (
                session_snapshot_command(
                  dispatch, channel, model, session, generation, false,
                ),
                model,
              )
            } else {
              (@cmd.none, model)
            }
          }
          Synced =>
            if sequence <= conv.watermark {
              // Old news: the snapshot (or an earlier commit) already
              // carried it. Re-broadcasts are safe by construction.
              (@cmd.none, model)
            } else if sequence == conv.watermark + 1 {
              let (changed, next) = conv.apply_commit(sequence, item, ts?)
              (
                if changed {
                  @cmd.none
                } else {
                  @cmd.none
                },
                model.replace_conversation({ ..next, watermark: sequence, }),
              )
            } else {
              // A gap: this client missed a broadcast (kicked as a slow
              // subscriber, a host restart, an external writer). The record
              // is the source of truth — re-read it, buffering from here.
              let (model, generation) = model.begin_transcript_reload(conv)
              guard model.find_conversation(channel, session) is Some(reloading) else {
                return (@cmd.none, model)
              }
              let model = model.replace_conversation(
                reloading.buffer_commit(commit),
              )
              if generation is Some(generation) {
                (
                  session_snapshot_command(
                    dispatch, channel, model, session, generation, false,
                  ),
                  model,
                )
              } else {
                (@cmd.none, model)
              }
            }
        }
      } else {
        (@cmd.none, model)
      }
      // A live Started can overtake the store write and the BridgeReady list
      // request can therefore miss a newly-created session. Sequence one is
      // the first durable proof that the record exists; refresh the list so
      // clients that learned the commit first still converge on the store's
      // project grouping.
      if refresh_sessions {
        let (sessions, next) = request_sessions_refresh(dispatch, channel, next)
        (@cmd.batch([commit_cmd, sessions]), next)
      } else {
        (commit_cmd, next)
      }
    }
    BranchLoaded(session~, branch~, diffstat~, generation~, base_hint~) => {
      guard model.find_conversation(channel, session) is Some(conv) else {
        return (@cmd.none, model)
      }
      // A probe that is still counting untracked files while a later one has
      // already answered would otherwise put its older branch and totals back
      // on screen, where nothing would correct them until the next refresh.
      guard generation == conv.branch_generation else {
        return (@cmd.none, model)
      }
      let conv = { ..conv, branch, diffstat, diffstat_hint: base_hint, }
      // The pull-request lookup rides on the branch answer rather than on the
      // four places that ask for it: whatever refreshes the branch — a run
      // starting, a session opening, a run finishing — is exactly when the
      // branch's pull request can have changed too.
      guard branch is Some(branch) && !branch.is_empty() else {
        // Not a repository any more: an answer about the branch it used to
        // have would only mislead, including one still on its way.
        let (fence, model) = model.mint_git_request()
        return (
          @cmd.none,
          model.replace_conversation(conv.forget_pull_request(fence~)),
        )
      }
      // A lookup already in flight for this same branch is not stacked on —
      // but it is marked stale, because its answer was gathered before this
      // refresh asked for one. Dropping the refresh outright would leave the
      // chip describing the repository as it was when a run started, with
      // nothing scheduled to correct it.
      if conv.pull_request is Some(probe) &&
        probe.probing &&
        probe.branch == branch {
        let pull_request = Some({ ..probe, stale: true, })
        return (
          @cmd.none,
          model.replace_conversation({ ..conv, pull_request, }),
        )
      }
      probe_pull_request(dispatch, model, channel, conv, branch)
    }
    PullRequestLoaded(
      session~,
      branch~,
      generation~,
      queried~,
      pull_request~,
      compare_url~,
    ) => {
      guard model.find_conversation(channel, session) is Some(conv) else {
        return (@cmd.none, model)
      }
      // Matched by which request this answers, not by branch: a checkout that
      // moves X → Y → X leaves two lookups for X in flight, and if the newer
      // settles first, matching by name would let the older overwrite it.
      guard generation == conv.pull_request_generation else {
        return (@cmd.none, model)
      }
      // Read before the answer overwrites it: whether a refresh landed while
      // this lookup was in flight.
      let stale = conv.pull_request is Some(probe) && probe.stale
      // Labelled with the branch the host actually read from `HEAD`. When the
      // checkout moved mid-flight the two differ, and the answer is filed
      // under what it describes — where `settled_probe` hides it until the
      // branch chip catches up, instead of showing it against this one.
      let settled : PullRequestProbe = {
        branch: queried.unwrap_or(branch),
        probing: false,
        stale: false,
        pull_request,
        compare_url,
      }
      let conv = { ..conv, pull_request: Some(settled), }
      // A refresh arrived while this lookup was in flight: its answer predates
      // that refresh, so run one more against the branch now checked out.
      if stale && conv.branch is Some(current) && !current.is_empty() {
        return probe_pull_request(dispatch, model, channel, conv, current)
      }
      let model = model.replace_conversation(conv)
      let model = if pull_request is Some(pr) {
        let (_, changes) = @session_changes.update(
          dispatch.map(msg => Changes(msg)),
          RecordSummary({
            number: pr.number,
            title: pr.title,
            state: match pr.state {
              PullRequestOpen if pr.draft => Draft
              PullRequestOpen => Open
              PullRequestMerged => Merged
              PullRequestClosed => Closed
            },
            url: pr.url,
          }),
          model.changes,
        )
        { ..model, changes, }
      } else {
        model
      }
      // This answer may have named a base nobody knew when the diffstat beside
      // it was measured — the first pull request a session sees, or one that
      // has been retargeted since. Until it is measured again the popover
      // reports a span from the wrong place, which on a stacked pull request
      // is not a rounding error but the whole branch below this one. Measuring
      // again settles the hint, so this asks at most once per base.
      guard conv.settled_probe() is Some(probe) &&
        probe.pull_request is Some(answer) &&
        conv.diffstat_hint != Some(answer.base) else {
        return (@cmd.none, model)
      }
      probe_branch(
        dispatch,
        model,
        channel,
        session,
        model.conversation_root(conv),
      )
    }
    Started(
      run_id~,
      session~,
      model=selected_model,
      max_steps~,
      session_root~,
      submission_id~,
    ) => {
      // This run's durable store, classified exactly the way a commit's root
      // is: Started precedes the first commit, so on a fresh connection this
      // is the placement the conversation is born with — and the projects
      // registry it would otherwise be resolved against may still be in
      // flight. A rootless legacy event has no store to classify.
      let started_project = if dev.bridge is Connected &&
        session_root is Some(root) {
        dev.placement_for_store_root(root)
      } else {
        dev.project_for_session_root(session_root)
      }
      // A delete tombstone outranks unversioned list replies and replayed
      // commits, but it must not hide a later same-id incarnation forever.
      // Started precedes every commit of an accepted run and carries the
      // host-selected durable store, so it is the first exact creation fact
      // that can safely retire the tombstone. Rootless legacy events cannot
      // distinguish same-id records in different stores and leave it intact.
      let model = match (session_root, started_project) {
        (Some(_), Some(workspace)) => {
          let key : ArchiveRecordKey = { session, workspace, }
          if dev.archive_override(key) is Some(ArchiveDeleted) {
            model.with_archive_override(channel, key, ArchiveLive)
          } else {
            model
          }
        }
        _ => model
      }
      // A run another client started may reach us with no local conversation
      // for its session (an `agent.runs` resync on a fresh page, or a live
      // start for a session this client never opened): materialize one, so
      // the run is trackable — streamable, cancellable, steerable — from
      // every client, not just the one that sent the prompt. A run this
      // client sent is already `Starting` when its `started` arrives (the
      // send handler flips the phase before the request leaves). Repeating
      // the same open id is idempotent; a distinct id replacing a stale open
      // run is foreign and first settles that old run's transient state.
      let existing = match model.find_conversation(channel, session) {
        Some(conv) => conv
        None => {
          // A conversation is created inside a project. With neither the
          // run's own store nor a listing to place this session, there is no
          // directory to track it in and no store to read it from, so the
          // run is left alone rather than materialized nowhere.
          guard (match started_project {
              Some(project) => Some(project)
              None => model.session_project(channel, session)
            })
            is Some(project) else {
            return (@cmd.none, model)
          }
          empty_conversation(
            channel,
            session,
            project,
            // A conversation this page is meeting for the first time takes
            // the tier its run is on — the run is what its session records
            // next, so it is newer evidence than the listing's record. The
            // record's reasoning still applies; the run does not report one.
            // A conversation the page already holds keeps its own tier — see
            // below.
            model=selected_model,
            reasoning?=model
              .recorded_model(channel, session, project, LiveRecord)
              .map(recorded => recorded.reasoning),
          )
        }
      }
      let existing = match started_project {
        Some(project) =>
          {
            ..existing,
            workspace: dev.conversation_workspace(
              project,
              session,
              existing.workspace,
            ),
          }
        // A rootless legacy event asserts nothing: the run's own store is
        // authoritative for where the record lives, but an event that names
        // none must not move a placement the user chose. That reconcile
        // belongs to the session list.
        None => existing
      }
      // An automatically promoted follow-up is still transient until this
      // ordinary Started boundary. Retire its in-memory queue row here; the
      // corresponding User commit is the first durable representation of it.
      let existing = if submission_id is Some(id) &&
        existing.queued_inputs.any(item => item.id == id) {
        let (without_queue, _) = existing.remove_queued_input(id)
        {
          ..without_queue,
          pending_steers: without_queue.pending_steers.filter(input => {
            input.submission_id != id
          }),
        }
      } else {
        existing
      }
      let owned = submission_id is Some(id) &&
        existing.has_initial_submission(id)
      let current_start = submission_id is Some(id) &&
        existing.run is Starting(submission_id=current) &&
        current == id
      let same_open = existing.run is Open(run_id=current, ..) &&
        current == run_id
      let conv = existing
      let (conv, foreign, stale_terminal) = match conv.run {
        Starting(..) if owned && current_start => (conv, false, false)
        // A foreign run starting says nothing about this client's own start,
        // which is still in flight and still owns its receipt path — a late
        // rejection must remain able to restore that draft.
        Starting(..) => (conv, true, false)
        Open(run_id=current, ..) if current == run_id => (conv, false, false)
        Open(run_id=previous_run, ..) =>
          (
            conv.clear_streams().forget_steers_for_run(previous_run),
            true,
            false,
          )
        NoRun(..) if existing.last_run_id is Some(last) && last == run_id =>
          (conv, false, true)
        NoRun(..) => (conv, true, false)
      }
      // The prompt bubble is not appended at this lifecycle boundary. Durable
      // transcript snapshots and `session.event` commits are its only sources.
      // A foreign run means the store holds a lifecycle boundary this client
      // cannot infer from item kinds: a delayed User may still belong to the
      // prior run as a steer. Re-read active and background conversations
      // alike; commits buffer until that snapshot establishes the new run's
      // terminal floor. If an older read is already in flight, mark one
      // follow-up generation: its pre-Started cut may drain commits, but may
      // not establish this run's floor.
      // Every newly observed Started boundary gets a post-Started snapshot,
      // including an owned local start. External/CLI turns may have advanced
      // the store while this page was idle without a follower broadcasting
      // them; reusing Send's stale terminal floor would let that older
      // terminal be mistaken for this run's. The host admits this Started
      // only after its predecessor's final drain, so this read is the first
      // safe place to establish the new floor.
      let refresh = foreign || current_start
      let run = if stale_terminal {
        conv.run
      } else {
        match conv.run {
          Open(run_id=current, stage~) if current == run_id =>
            Open(run_id=current, stage~)
          _ => Open(run_id~, stage=Opened)
        }
      }
      let sync = if refresh &&
        conv.sync
        is Reloading(generation~, attempt~, buffered~, reload_after_current=_) {
        Reloading(generation~, attempt~, buffered~, reload_after_current=true)
      } else {
        conv.sync
      }
      // A Started that opens a different run starts its turn from nothing:
      // the fragment, sub-run lanes and token count the previous turn
      // accumulated belong to that turn, not this one. A repeat of the open
      // run's Started, or a late one for a run already settled, keeps what it
      // has.
      let turn : RunState = if stale_terminal || same_open {
        conv.turn
      } else {
        RunState::for_run(conv.durable_frontier())
      }
      // `foreign` is exactly the question the elapsed span needs answered: a
      // run this page did not submit and wait for has an age that started
      // before we were watching. Keeping the previous run's start would date
      // the new one from a moment it never had; the span is simply omitted
      // until a submit of ours establishes one.
      let run_started_ms = if foreign { None } else { conv.run_started_ms }
      let conv = {
        ..conv,
        run,
        turn,
        run_started_ms,
        sync,
        // The tier is deliberately NOT re-established from the run. A start
        // is always older than the composer: the user may have flipped the
        // chip for the next turn while this one was still being spawned, and
        // a turn another client started says nothing about what this user
        // intends to send. The chip means "what your next turn runs on", so
        // only the chip changes it.
        last_run_id: Some(run_id),
      }
      let (updated, generation) = if refresh {
        model.begin_transcript_reload(conv)
      } else {
        (model.replace_conversation(conv), None)
      }
      // Probe the root projected from the reconciled conversation.
      let (branch_cmd, updated) = probe_branch(
        dispatch,
        updated,
        channel,
        session,
        updated.conversation_root(conv),
      )
      let commands = [branch_cmd]
      if generation is Some(generation) {
        commands.push(
          session_snapshot_command(
            dispatch, channel, updated, session, generation, false,
          ),
        )
      }
      // The model rode in on the conversation above; max steps is still one
      // global setting, so sync it only when this start belongs to the
      // conversation on screen. A slow background start (the user switched
      // chats mid-spawn) must not overwrite a value the user has since
      // changed for the now-active conversation.
      if channel == updated.focused && session == updated.active_session {
        (@cmd.batch(commands), { ..updated, max_steps: max_steps.to_string(), })
      } else {
        (@cmd.batch(commands), updated)
      }
    }
    RunsLoaded(
      approval_generation~,
      runs~,
      settled~,
      approvals~,
      live~,
      frontier~,
      connection_generation~,
    ) => {
      guard connection_generation == dev.connection_generation else {
        return (@cmd.none, model)
      }
      // Accept the snapshot as one state transition. No intermediate replayed
      // Started row is rendered, and a later BridgeReady invalidates both its
      // positive rows and its negative frontier together.
      let commands : Array[@cmd.Cmd] = []
      let mut next = model
      let accepted_settlements : Array[RecoveredSettlement] = []
      let settled_sessions : Array[String] = []
      for settlement in settled {
        if !accepted_settlements.any(item => item.run_id == settlement.run_id) &&
          model.matched_settlement_frontier(channel, frontier, settlement)
          is Some(_) {
          accepted_settlements.push(settlement)
          if !settled_sessions.contains(settlement.session) {
            settled_sessions.push(settlement.session)
          }
        }
      }
      // Validate positive rows against the same immutable request-time model,
      // before a predecessor settlement mutates it. One atomic host snapshot
      // may legitimately contain completed r1 and active successor r2 for the
      // same session; both pieces must survive that hand-off.
      let accepted_runs : Array[RecoveredRun] = []
      let admitted_run_sessions : Array[String] = []
      for run in runs {
        let duplicates_settlement = accepted_settlements.any(item => {
          item.session == run.session && item.run_id == run.run_id
        })
        if !duplicates_settlement &&
          !admitted_run_sessions.contains(run.session) &&
          model.matches_run_snapshot_frontier(channel, frontier, run.session) {
          accepted_runs.push(run)
          admitted_run_sessions.push(run.session)
        }
      }
      // A completion selected by this request is stronger than mere absence.
      // Replay it before active rows and negative settlement, but only while
      // the page still has the exact owner captured at request time. A
      // Starting owner first gains the host run id so the ordinary Finished
      // transition can retire or restore its exact initial submission.
      // A session can carry an older run selector and a newer unbound prompt
      // selector at the same cut. Apply run-owned evidence first, then the
      // submission-owned completion that controls the current composer gate.
      let ordered_settlements : Array[RecoveredSettlement] = []
      for settlement in accepted_settlements {
        if model.matched_settlement_frontier(channel, frontier, settlement)
          is Some(SettlementByRun) {
          ordered_settlements.push(settlement)
        }
      }
      for settlement in accepted_settlements {
        if model.matched_settlement_frontier(channel, frontier, settlement)
          is Some(SettlementBySubmission(_)) {
          ordered_settlements.push(settlement)
        }
      }
      for settlement in ordered_settlements {
        guard model.matched_settlement_frontier(channel, frontier, settlement)
          is Some(owner) else {
          continue
        }
        if owner is SettlementBySubmission(submission_id) &&
          next.find_conversation(channel, settlement.session) is Some(conv) {
          // The settlement names the run this submission opened, so the
          // prompt in flight finally has its answer.
          let (settled, _) = conv.settle_pending_prompt(submission_id)
          next = next.replace_conversation({
            ..settled,
            run: Open(run_id=settlement.run_id, stage=Opened),
            turn: RunState::empty(),
            last_run_id: Some(settlement.run_id),
          })
        }
        let (cmd, updated) = update_device_msg(
          dispatch,
          channel,
          Finished(
            run_id=settlement.run_id,
            status=settlement.status,
            answer=None,
          ),
          next,
        )
        commands.push(cmd)
        next = updated
      }
      for run in accepted_runs {
        let (cmd, updated) = update_device_msg(
          dispatch,
          channel,
          Started(
            run_id=run.run_id,
            session=run.session,
            model=run.model,
            max_steps=run.max_steps,
            session_root=run.session_root,
            submission_id=run.submission_id,
          ),
          next,
        )
        commands.push(cmd)
        next = updated
      }
      // Do not let the older negative-set logic re-anchor a completion that
      // just supplied an exact durable frontier (notably sequence zero).
      let unsettled_frontier = frontier.filter(captured => {
        !settled_sessions.contains(captured.session)
      })
      let (settled_cmd, settled) = update_device_msg(
        dispatch,
        channel,
        RunsSettled(live~, frontier=unsettled_frontier),
        next,
      )
      commands.push(settled_cmd)
      let seeded = settled.with_approval_snapshot(channel, {
        generation: approval_generation,
        approvals,
      })
      (@cmd.batch(commands), seeded)
    }
    PreviewRequested(request) =>
      if channel == Local {
        update_msg(dispatch, PreviewOpenRequested(request), model)
      } else {
        (@cmd.none, model)
      }
    CloudMcpEvent(event) =>
      if channel == Local {
        update_msg(dispatch, CloudMcpNotification(event), model)
      } else {
        (@cmd.none, model)
      }
    QuestionsChanged(snapshot) =>
      update_msg(
        dispatch,
        UserQuestions(
          channel~,
          connection_generation=dev.connection_generation,
          @user_questions.Snapshot(snapshot),
        ),
        model,
      )
    ApprovalsChanged(snapshot) => {
      if dev.approval_snapshot is Some(previous) &&
        snapshot.generation <= previous.generation {
        return (@cmd.none, model)
      }
      let commands : Array[@cmd.Cmd] = []
      for recovered in snapshot.approvals {
        let pending = recovered.approval
        let already_known = dev.approval_snapshot.map_or(false, previous => {
          previous.approvals.any(item => {
            item.session == recovered.session &&
            item.approval.id == pending.id &&
            item.approval.run_id == pending.run_id
          })
        })
        if !already_known &&
          !pending.answered &&
          model.find_conversation(channel, recovered.session) is Some(_) {
          if approval_system_notification(
              channel,
              pending.run_id,
              ApprovalRequested(
                id=pending.id,
                tool_name=pending.tool_name,
                detail=pending.detail,
                body=pending.body,
              ),
            )
            is Some(notification) {
            commands.push(notification.command(locale=model.locale))
          }
        }
      }
      (@cmd.batch(commands), model.with_approval_snapshot(channel, snapshot))
    }
    RunsSettled(live~, frontier~) => {
      // A conversation still showing an open run the host no longer has: the
      // run ended while this client was away, and its terminal event will
      // never be replayed, so the phase settles here. How it ended is
      // unknowable (`ended=None`); the verdict text lives in the store and
      // arrives through the usual reads — the active conversation reloads at
      // `BridgeReady`, the rest when opened. Only a lifecycle state that still
      // exactly matches this request's per-session frontier may settle; live
      // Started/Finished transitions received meanwhile are newer truth.
      let settled = model.conversations.map(conv => {
        if conv.device != channel {
          return conv
        }
        for captured in frontier {
          if captured.session == conv.session_id {
            return match captured.state {
              SnapshotOpen(run_id~) if conv.run is Open(run_id=current, ..) &&
                current == run_id &&
                !live.contains(run_id) =>
                // The runs reply proves this run is over. Its submissions can
                // no longer acquire a receipt, so they end with it; the
                // transcript, not a local notice, says what the run recorded.
                {
                  ..conv.clear_streams().forget_steers_for_run(run_id),
                  run: NoRun(ended=None),
                  last_run_id: Some(run_id),
                }
              SnapshotIdle(last_run_id=Some(run_id)) if conv.run is NoRun(..) &&
                conv.last_run_id is Some(current) &&
                current == run_id =>
                // The run this conversation last owned is idle at the host,
                // so nothing it carried is still in flight.
                conv.forget_steers_for_run(run_id)
              SnapshotStarting(submission_id~) if conv.run
                is Starting(submission_id=current) &&
                current == submission_id => {
                // The host has no record of this start, so the prompt never
                // opened a run. Close the local lifecycle and let the entry
                // go with it.
                let (settled, _) = conv.settle_pending_prompt(submission_id)
                { ..settled.clear_streams(), run: NoRun(ended=None), }
              }
              _ => conv
            }
          }
        }
        conv
      })
      (@cmd.none, { ..model, conversations: settled, })
    }
    ArtifactsChanged(session) => {
      let key : @interop.ConversationKey = { channel, session, }
      let owned_by_overview = model.changes.conversation == Some(Host(key))
      let (cmd, changes) = @session_changes.update(
        dispatch.map(msg => Changes(msg)),
        Changed(Host(key)),
        model.changes,
      )
      // When the overview is already watching this conversation, its own
      // `Listed` reply updates the sidebar too; otherwise sync any session
      // shown in the sidebar so its PR badge stays live without extra RPCs.
      let known_in_sidebar = dev.sessions.any(item => item.id == session) ||
        model.find_conversation(channel, session) is Some(_)
      let sync_cmd = if !owned_by_overview && known_in_sidebar {
        sync_session_artifacts_cmd(dispatch, channel, session)
      } else {
        @cmd.none
      }
      (@cmd.batch([cmd, sync_cmd]), { ..model, changes, })
    }
    SessionArtifactsSynced(session~, result) =>
      match result {
        Ok(artifacts) => {
          let urls = extract_pull_request_urls(artifacts.artifacts)
          let next = model.replace_device(
            dev.with_session_pull_requests(session, urls),
          )
          batch_lookup_pull_requests(dispatch, channel, urls, force=false, next)
        }
        Err(_) => (@cmd.none, model)
      }
    JobsChanged(session) => {
      let (jobs_cmd, model) = if model.jobs.owner is Some(Host(host, scope)) &&
        host == channel &&
        scope.session == session {
        let (cmd, jobs) = @jobs.update(
          locale=model.locale,
          dispatch.map(msg => Jobs(msg)),
          Poll,
          model.jobs,
        )
        (cmd, { ..model, jobs, })
      } else {
        (@cmd.none, model)
      }
      // A child of this session on screen is reloaded too: its probe reports
      // only while it advances, and its job's end is what brings its last
      // writes (its report among them).
      if @transcript.subrun_parent(model.active_session) is Some(parent) &&
        parent == session {
        let (child_cmd, model) = refresh_visible_subrun_child(
          dispatch,
          channel,
          model.active_session,
          model,
        )
        (@cmd.batch([jobs_cmd, child_cmd]), model)
      } else {
        (jobs_cmd, model)
      }
    }
    Engine(run_id, event, session~) => {
      // Native command events share one reducer with Cloud. Host lifecycle
      // and durable-commit synchronization stay on their existing paths.
      let next = if model.find_conversation(channel, session) is Some(conv) &&
        (
          run_id is None ||
          conv.last_run_id == run_id ||
          @engine_session.is_idle_event(event)
        ) {
        model.replace_conversation({
          ..conv,
          controls: conv.controls.event(event),
        })
      } else {
        model
      }
      let model = next
      guard @transcript.decode_engine_event(event) is Some(event) else {
        return (@cmd.none, model)
      }
      // Compaction and background notices happen between turns, so their
      // events arrive after the run that owned `run_id` cleared
      // `active_run_id` — or with no run id at all (an engine spawned just
      // to compact). The host stamps them with their session, which covers
      // that case too; the conversation that last held the id remains the
      // owner of a trailing steer receipt.
      let conv = if run_id is Some(id) &&
        model.conversation_by_run(channel, id) is Some(conv) {
        Some(conv)
      } else if is_steer_receipt(event) && run_id is Some(id) {
        // Host settling receipts may intentionally trail the terminal event;
        // an even newer Started can already have replaced last_run_id. Prefer
        // the exact pending-steer match before falling back to the last run owner.
        let exact = match event {
          SteerApplied(submission_id=Some(submission_id), ..) =>
            model.conversation_by_pending_steer(channel, submission_id, id)
          SteerDropped(submission_id=Some(submission_id), ..) =>
            model.conversation_by_pending_steer(channel, submission_id, id)
          _ => None
        }
        if exact is Some(conv) {
          Some(conv)
        } else {
          model.conversation_by_last_run(channel, id)
        }
      } else if is_idle_event(event) {
        model.find_conversation(channel, session)
      } else {
        None
      }
      if conv is Some(conv) {
        let approval_notification = approval_system_notification(
          channel, run_id, event,
        )
        let (report, next) = apply_engine_event(conv, event, run_id)
        let updated = model.replace_conversation(next)
        // The finish is a sub-run child's terminal refresh boundary, and the
        // only one it has. The host cancels the progress probe here without a
        // final poll, and the probe sleeps before it reads — so everything the
        // child wrote since the last tick, which is where its report lands,
        // reaches a reader watching that transcript through this event or not
        // at all.
        let (finished_cmd, updated) = if event is SubrunClosed(id~, ..) {
          refresh_visible_subrun_child(
            dispatch,
            channel,
            "\{conv.session_id}-\{id}",
            updated,
          )
        } else {
          (@cmd.none, updated)
        }
        let (report_cmd, updated) = if report is Some(text) {
          updated.notify_error(dispatch, text)
        } else {
          let command = match approval_notification {
            Some(notification) => notification.command(locale=updated.locale)
            None => @cmd.none
          }
          (command, updated)
        }
        (@cmd.batch([finished_cmd, report_cmd]), updated)
      } else {
        (@cmd.none, model)
      }
    }
    // Everything else the panel owns (tree, viewer, diagnostics) is the
    // fileeditor package's business; route it there and adopt its state.
    StartResponded(session~, submission_id~, run_id~, status~, exit_code~) => {
      guard model.find_conversation(channel, session) is Some(conv) &&
        conv.has_initial_submission(submission_id) else {
        return (@cmd.none, model)
      }
      // The id-bearing reply always settles its exact submission, even when
      // Finished A and Started B overtook A's RPC response. Only lifecycle
      // mutation remains conditional on A still owning the conversation.
      let owns_lifecycle = match conv.run {
        Starting(submission_id=current) => current == submission_id
        Open(run_id=current, ..) => current == run_id
        NoRun(..) => conv.last_run_id is Some(last) && last == run_id
      }
      // A prompt is sent once. Whatever the host answered, this submission's
      // entry has served its purpose — it existed to recognize this reply —
      // and nothing downstream reconciles it against the record.
      let (conv, _) = conv.settle_pending_prompt(submission_id)
      if status == "accepted" {
        let missed_started = owns_lifecycle &&
          conv.run is Starting(submission_id=current) &&
          current == submission_id
        let late_abnormal = conv.run is NoRun(..) &&
          conv.last_run_id is Some(owner) &&
          owner == run_id &&
          !(conv.run is NoRun(ended=Some(RunFinished(outcome))) &&
          outcome is (Completed | ContextYield | MaxStepsExhausted))
        let settled = conv
        // The reply still opens the lifecycle when its Started notification
        // was delayed. A very short run may already be finished; never
        // resurrect that settled phase.
        let next = if owns_lifecycle {
          match settled.run {
            NoRun(..) => settled
            Open(run_id=current, stage~) if current == run_id =>
              {
                ..settled,
                run: Open(run_id=current, stage~),
                last_run_id: Some(run_id),
              }
            // This page submitted and is now being told the run it was
            // waiting for opened: the submit is still where the user's wait
            // began, so the span carries over.
            Starting(..) =>
              {
                ..settled,
                run: Open(run_id~, stage=Opened),
                last_run_id: Some(run_id),
              }
            // Some other run opened — reconnect adopting one already in
            // flight, or a turn started elsewhere. Its age is not this page's
            // to know, and the previous run's start would be a lie.
            _ =>
              {
                ..settled,
                run: Open(run_id~, stage=Opened),
                last_run_id: Some(run_id),
                run_started_ms: None,
              }
          }
        } else {
          settled
        }
        let (updated, generation) = if missed_started || late_abnormal {
          model.ensure_transcript_reload_after_current(next)
        } else {
          (model.replace_conversation(next), None)
        }
        let (branch_cmd, updated) = probe_branch(
          dispatch,
          updated,
          channel,
          session,
          updated.conversation_root(settled),
        )
        let commands = [branch_cmd]
        if generation is Some(generation) {
          commands.push(
            session_snapshot_command(
              dispatch, channel, updated, session, generation, false,
            ),
          )
        }
        (@cmd.batch(commands), updated)
      } else {
        // The process result closes a still-live run. Whether its User append
        // reached the store is the record's question, not this reply's, and
        // the reload below is what answers it.
        ignore(status)
        ignore(exit_code)
        let closed = if owns_lifecycle {
          conv.forget_steers_for_run(run_id)
        } else {
          conv
        }
        let next = if owns_lifecycle {
          match closed.run {
            Starting(..) | Open(..) =>
              {
                ..closed.clear_streams(),
                run: NoRun(ended=Some(RunFailed)),
                last_run_id: Some(run_id),
              }
            NoRun(..) => closed
          }
        } else {
          closed
        }
        let (model, generation) = model.ensure_transcript_reload_after_current(
          next,
        )
        let (sessions, model) = request_sessions_refresh(
          dispatch, channel, model,
        )
        let commands = [
          sessions,
          fetch_runs(
            dispatch,
            channel,
            model.run_snapshot_frontier(channel),
            dev.connection_generation,
          ),
        ]
        if generation is Some(generation) {
          commands.push(
            session_snapshot_command(
              dispatch, channel, model, session, generation, false,
            ),
          )
        }
        (@cmd.batch(commands), model)
      }
    }
    StartUndelivered(session~, submission_id~, message~) =>
      if model.find_conversation(channel, session) is Some(conv) {
        // The response path failed, so whether the host took this prompt is
        // unknowable here. Nothing guesses on the client's behalf: the entry
        // ends and the reload below shows what the record actually holds.
        ignore(message)
        let owns_submission = conv.has_initial_submission(submission_id)
        let (settled, changed) = conv.settle_pending_prompt(submission_id)
        if !owns_submission {
          (@cmd.none, model)
        } else {
          let next = if conv.run is Starting(submission_id=current) &&
            current == submission_id {
            { ..settled.clear_streams(), run: NoRun(ended=Some(RunFailed)), }
          } else {
            // A Started push/response for another run won the race. An
            // uncorrelated transport failure must never close that open run.
            settled
          }
          let updated = model.replace_conversation(next)
          let (sessions, updated) = request_sessions_refresh(
            dispatch, channel, updated,
          )
          let commands = [
            sessions,
            fetch_runs(
              dispatch,
              channel,
              updated.run_snapshot_frontier(channel),
              dev.connection_generation,
            ),
          ]
          if changed {
            commands.push(@cmd.none)
          }
          (@cmd.batch(commands), updated)
        }
      } else {
        (@cmd.none, model)
      }
    StartRejected(session~, submission_id~, message~) =>
      model.reject_start(dispatch, channel, session, submission_id, message)
    WorktreeSetupFailed(session~, submission_id~, message~) =>
      model.reject_start(dispatch, channel, session, submission_id, message)
    Error(run_id~, message~, diagnostics~, exit_code~) => {
      // Agent-side semantic errors are lifecycle-only here; their durable
      // status is classified by the subsequent Finished event. Process
      // diagnostics carry `exit_code` and have no durable twin.
      let conv = if run_id is Some(run_id) {
        if model.conversation_by_run(channel, run_id) is Some(conv) {
          Some(conv)
        } else {
          model.conversation_by_last_run(channel, run_id)
        }
      } else if channel == model.focused {
        model.active_conversation()
      } else {
        None
      }
      if conv is Some(conv) {
        if run_id is Some(_) && exit_code is None {
          return (@cmd.none, model)
        }
        let content = if diagnostics is Some(diagnostics) &&
          !diagnostics.is_blank() {
          "\{message}\n\n\{diagnostics}"
        } else {
          message
        }
        // Neither kind belongs to a durable event: the record will never
        // carry either, and the transcript is where durable events go. Both
        // are reported as toasts, and the top bar's `Errored` status is what
        // stands once the toast dismisses itself.
        let settled = model.replace_conversation(
          if conv.run is NoRun(..) {
            { ..conv, run: NoRun(ended=Some(RunErrored)), }
          } else {
            conv
          },
        )
        settled.notify_error(dispatch, content)
      } else {
        (@cmd.none, model)
      }
    }
    SessionCommandDelivered(session~, id~, command~, delivery~, message~) => {
      guard model.find_conversation(channel, session) is Some(conv) else {
        return (@cmd.none, model)
      }
      let relevant = conv.controls.awaits(command, id)
      let next = model.replace_conversation({
        ..conv,
        controls: conv.controls.delivered(command, id, delivery),
      })
      guard message is Some(message) &&
        (relevant || delivery is @engine_session.Rejected) else {
        return (@cmd.none, next)
      }
      let message = if delivery is @engine_session.Unknown &&
        command is (@wire.GoalSet(..) | @wire.GoalClear) {
        let detail = if conv.controls.pending is Some({ request: Clearing, .. }) {
          " — check the goal row before clearing it again"
        } else {
          " — check the goal row before setting it again"
        }
        (match model.locale {
          SimplifiedChinese => "无法确认目标是否已送达（"
          TraditionalChinese => "無法確認目標是否已送達（"
          Japanese => "目標が届いたか確認できません（"
          English => "Goal delivery could not be confirmed ("
          Spanish => "No se pudo confirmar la entrega del objetivo ("
        }) +
        message +
        ")" +
        detail
      } else {
        message
      }
      next.notify_error(dispatch, message)
    }
    Finished(run_id~, status~, answer~) =>
      if (if model.conversation_by_run(channel, run_id) is Some(conv) {
          Some(conv)
        } else {
          // RunsSettled may have closed the phase first; Finished is still the
          // authoritative outcome for the conversation that last owned it.
          model.conversation_by_last_run(channel, run_id)
        })
        is Some(conv) {
        let first_finish = !(conv.run is NoRun(ended=Some(RunFinished(_))) &&
          conv.last_run_id is Some(last) &&
          last == run_id)
        // Missing receipts are not guessed dropped. Keep exact-id ownership
        // briefly and show a truthful unconfirmed notice behind the durable
        // terminal boundary; a trailing receipt may still settle it.
        //
        // The run is over, so nothing it carried can still acquire a receipt.
        // Whether each submission reached the store is the record's question;
        // the transcript answers it without a local placeholder.
        let outcome = RunOutcome::parse(status)
        let settled_inputs = conv.clear_streams().forget_steers_for_run(run_id)
        // A dead/aborted serve process loses its controller-owned queue. A
        // normal terminal keeps it for the Started boundary that immediately
        // promotes the next ordinary prompt.
        let settled_inputs = match outcome {
          Aborted | RunFailed | Unknown(_) =>
            {
              ..settled_inputs,
              queued_inputs: [],
              // The queue is lost. Retire its pending save so a trailing
              // acceptance cannot consume the retained composer draft.
              queue_edit: None,
              pending_steers: settled_inputs.pending_steers.filter(input => {
                input.behavior is FollowupSteer
              }),
            }
          Completed | ContextYield | MaxStepsExhausted => settled_inputs
        }
        // A question belonging to this run goes with it. The engine settles
        // its own on the way out, so what reaches here is the engine that
        // could not — a killed process emits no `approval_resolved` — and
        // nothing else would ever retire the card, there being no deadline
        // behind the question. The host drops its copy on the same evidence.
        let settled_inputs = if settled_inputs.pending_approval
          is Some({ run_id: Some(owner), .. }) &&
          owner == run_id {
          { ..settled_inputs, pending_approval: None, }
        } else {
          settled_inputs
        }
        let base = {
          ..settled_inputs,
          run: NoRun(ended=Some(RunFinished(outcome))),
          last_run_id: Some(run_id),
          // A finish the user watched happen needs no reminder. Every other
          // completion is unread until its transcript is actually visible.
          unseen_finish: !model.conversation_is_visible(
            conv.device,
            conv.session_id,
          ),
        }
        // The finished run just appended to the durable store, so the
        // sidebar list (and this conversation's title) may have changed —
        // and the turn may have created the repository or switched branches.
        let mut next = model.replace_conversation(base)
        let (sessions, requested) = request_sessions_refresh(
          dispatch, channel, next,
        )
        next = requested
        let (branch_cmd, probed) = probe_branch(
          dispatch,
          next,
          channel,
          conv.session_id,
          next.conversation_root(conv),
        )
        next = probed
        let commands = [sessions, branch_cmd]
        // Only the embedded desktop page owns system notifications. Remote
        // browser pages never have the notification extension, and replaying
        // the same Finished boundary must not post a second notification.
        if first_finish && channel is Local {
          commands.push(
            FinishedSystemNotification::{ payload: run_id, status, answer, }.command(
              locale=next.locale,
            ),
          )
        }
        // The turn's edits routinely land in files the editor panel never
        // shows — paths its pruned watcher does not cover — so the settled
        // boundary re-checks the active MoonBit file's module. The panel's
        // owner fence drops a finish from a conversation it is not showing.
        if first_finish {
          let (panel_cmd, panel_next) = update_msg(
            dispatch,
            FileEditor(
              RunSettled(
                owner=@interop.Host({ channel, session: conv.session_id, }),
              ),
            ),
            next,
          )
          commands.push(panel_cmd)
          next = panel_next
          // The run just spent from the provider balance or MoonBit 365 quota;
          // re-read it so the composer can warn before the next turn fails.
          if channel == next.focused {
            let (balance, refreshed) = next.refresh_api_balance(
              dispatch,
              force=true,
            )
            commands.push(balance)
            next = refreshed
          }
        }
        // A run that recorded nothing needs this pass as much as any other:
        // the read answers "this conversation is empty" rather than failing,
        // so the reconciliation ends in Synced either way.
        if first_finish && !base.session_id.is_empty() {
          match base.sync {
            Reloading(generation~, attempt~, buffered~, reload_after_current~) =>
              // The current snapshot may have been captured before this
              // Finished boundary. Do not start a concurrent read; remember
              // to run exactly one fresh generation after it settles.
              if !reload_after_current {
                next = next.replace_conversation({
                  ..base,
                  sync: Reloading(
                    generation~,
                    attempt~,
                    buffered~,
                    reload_after_current=true,
                  ),
                })
              }
            Synced | ReloadFailed(..) => {
              let (reloading, generation) = next.begin_transcript_reload(base)
              next = reloading
              if generation is Some(generation) {
                commands.push(
                  session_snapshot_command(
                    dispatch,
                    channel,
                    next,
                    base.session_id,
                    generation,
                    false,
                  ),
                )
              }
            }
          }
        }
        (@cmd.batch(commands), next)
      } else {
        // Even when this page missed both Started and every commit, the list
        // can reveal the finished durable session for a later open.
        request_sessions_refresh(dispatch, channel, model)
      }
  }
}

// Purity and state-transition tests for the update handlers that back the
// streaming, session, and multi-conversation integration. Commands are
// opaque, so the tests assert on the returned model only.

///|
fn test_dispatch() -> @cmd.Emit[Msg] {
  Emit(_ => @cmd.none)
}

///|
/// Test-only: a device-scoped message as the page's one channel delivers it.
fn on_home(msg : DeviceMsg) -> Msg {
  FromDevice(@interop.ChannelId::Local, msg)
}

///|
/// Test-only: `update` with a device message on the page's one channel.
fn update_dev(
  dispatch : @cmd.Emit[Msg],
  msg : DeviceMsg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  update(dispatch, on_home(msg), model)
}

///|
/// A frontend resource fixture with the same validation as protocol input.
/// Keeping it as a channel method makes the owning device explicit in tests.
fn @interop.ChannelId::test_resource(
  self : @interop.ChannelId,
  path : String,
) -> @common.Uri raise {
  guard @resource.of_path(self, path) is Some(resource) else {
    fail("test resource path was invalid: \{path}")
  }
  resource
}

///|
/// The project every conversation fixture on this device belongs to. A
/// conversation is workspace-owned now, so the shared test model attaches
/// one project and puts its conversation in it.
fn @interop.ChannelId::test_project(self : @interop.ChannelId) -> @common.Uri {
  // Valid by construction; a total fixture keeps every test using
  // `test_model` free of a synthetic error effect.
  match @resource.of_path(self, "/work") {
    Some(root) => root
    None => @common.Uri::file("/work")
  }
}

///|
/// The durable store the fixture conversation's records live in — the store
/// root a commit or start for a conversation in `test_project` carries.
/// Derived from that project so the two cannot drift apart.
fn @interop.ChannelId::test_store_root(
  self : @interop.ChannelId,
) -> @common.Uri {
  let path = self.test_project().path + "/.openseek"
  match @resource.of_path(self, path) {
    Some(root) => root
    None => @common.Uri::file(path)
  }
}

///|
/// The worktree registry mirror a placement needs before it resolves. Rows
/// stay empty: the fixture conversation works in the project root.
fn @interop.ChannelId::test_worktrees(
  self : @interop.ChannelId,
) -> ProjectWorktrees {
  { project: self.test_project(), rows: [], generation: 0, }
}

///|
fn test_conversation() -> Conversation {
  empty_conversation(
    @interop.ChannelId::Local,
    "desktop-test",
    @interop.ChannelId::Local.test_project(),
    system_prompt=@prompt.Model::new().text(Deepseek(V4Pro)),
  )
}

///|
fn test_reloading(buffered : Array[BufferedCommit]) -> TranscriptSync {
  Reloading(generation=1, attempt=1, buffered~, reload_after_current=false)
}

///|
fn running_conversation() -> Conversation {
  { ..test_conversation(), run: Open(run_id="r7", stage=Opened), }
}

///|
fn large_semantic_reference_for_test() -> @mention_context.SemanticSearchReference {
  let matches : Array[@protocol.SemanticSelectionMatch] = []
  for index in 0..<101 {
    matches.push({
      rule_id: "rule",
      description: Some("test rule"),
      file: "src/file-\{index}.mbt",
      start_line: 1,
      start_column: 1,
      end_line: 1,
      end_column: 8,
      matched_source: "inspect(value)",
    })
  }
  {
    id: "semantic-search-send-test",
    root: "/work",
    patterns: ["inspect($(x:arg))"],
    include_glob: "",
    exclude_glob: "",
    matches,
  }
}

///|
fn test_model() -> Model {
  {
    ..initial_model(desktop=false)
    // The headless test runtime has no window to ask about focus, so the
    // model boots browser-shaped and every test here then runs
    // desktop-shaped: on an explicit Local channel, signed in to its own host.
    ,
    devices: [
      {
        ..empty_device_state(@interop.ChannelId::Local),
        bridge: Connected,
        projects: [@interop.ChannelId::Local.test_project()],
        project_catalog: Some(Ok(())),
        worktrees: [@interop.ChannelId::Local.test_worktrees()],
        // The shared fixture represents a connected desktop after its
        // initial settings snapshot. Loading-state tests opt back into
        // `HostSettingsMirror::loading()`. BYOK means a ready app has a key
        // saved: without one, the composer's send gate stays shut and every
        // submission test would first need to configure an endpoint.
        // Setup-flow tests load their own keyless settings payloads instead.
        host_settings: HostSettingsMirror::loading().apply(
          host_settings(provider="deepseek", has_deepseek_key=true),
        ),
      },
    ],
    focused: @interop.ChannelId::Local,
    console: local_console_state(login_return_to="/console/"),
    sidebar_mode: WorkMode,
    active_session: "desktop-test",
    conversations: [test_conversation()],
  }
}

///|
/// The focused host's settings state (snapshot, writes in flight, deferred
/// status); a loading one when the page holds no device.
fn Model::host_settings_mirror(self : Model) -> HostSettingsMirror {
  self
  .focused_device()
  .map(dev => dev.host_settings)
  .unwrap_or(HostSettingsMirror::loading())
}

///|
/// Rewrite the focused host's settings state.
fn Model::with_host_settings(
  self : Model,
  f : (HostSettingsMirror) -> HostSettingsMirror,
) -> Model {
  self.map_host_settings(self.focused, f)
}

///|
/// Rewrite the focused host's loaded endpoint, keeping its revision; a
/// fixture that is still loading starts from the zero-config endpoint at
/// revision 0.
fn Model::with_host_endpoint(
  self : Model,
  provider? : ApiProvider,
  custom_api_url? : String,
  followup_behavior? : FollowupBehavior,
  deepseek_key_saved? : Bool,
  glm_key_saved? : Bool,
  openrouter_key_saved? : Bool,
  custom_key_saved? : Bool,
) -> Model {
  self.with_host_settings(mirror => {
    let current = mirror.current.unwrap_or(host_settings(provider="deepseek"))
    let endpoint = current.endpoint
    let mut providers = endpoint.providers
    for
      (name, key) in [
        (Deepseek, deepseek_key_saved),
        (Glm, glm_key_saved),
        (OpenRouter, openrouter_key_saved),
        (Custom, custom_key_saved),
      ] {
      if key is Some(has_api_key) {
        let config = providers
          .get(name)
          .unwrap_or({ api_url: None, has_api_key: false, })
        providers = providers.insert(name, { ..config, has_api_key, })
      }
    }
    if custom_api_url is Some(url) {
      let config = providers
        .get(Custom)
        .unwrap_or({ api_url: None, has_api_key: false, })
      providers = providers.insert(Custom, { ..config, api_url: Some(url), })
    }
    let endpoint = {
      provider: provider.unwrap_or(endpoint.provider),
      providers,
      followup_behavior: followup_behavior.unwrap_or(endpoint.followup_behavior),
    }
    { ..mirror, current: Some({ ..current, endpoint, }), }
  })
}

///|
/// The focused host's loaded endpoint.
fn Model::test_endpoint(self : Model) -> HostEndpoint raise {
  guard self.host_settings() is Some(settings) else {
    fail("the focused host has no settings snapshot")
  }
  settings.endpoint
}

///|
/// A file below the active checkout, keyed the way the dock and document
/// table hold it.
fn Model::test_file(self : Model, path : String) -> @common.Uri raise {
  guard self.workspace_resource(@pathx.Relative(path)) is Some(file) else {
    fail("test model must carry a checkout root")
  }
  file
}

///|
/// Test-only: the focused device's state; raising keeps a broken model a
/// test failure rather than a silent mismatch.
fn Model::dev(self : Model) -> DeviceState raise {
  guard self.focused_device() is Some(dev) else {
    fail("the model holds no focused device")
  }
  dev
}

///|
/// Test-only: the conversation on screen. A test that reads it has already
/// put one there, so its absence is a broken fixture; raising says so where
/// production code must instead take `active_conversation`'s `None` branch
/// and render onboarding.
fn Model::active(self : Model) -> Conversation raise {
  guard self.active_conversation() is Some(conv) else {
    fail("the model holds no active conversation")
  }
  conv
}

///|
/// Test-only: transform the focused device's state, e.g. seeding a session
/// list on `test_model()`.
fn Model::with_dev(
  self : Model,
  transform : (DeviceState) -> DeviceState,
) -> Model raise {
  self.replace_device(transform(self.dev()))
}

///|
/// Test-only: the durable rows the sidebar would show for `ids`, all in the
/// fixture project's store. Opening a conversation reads its store from its
/// row, so a test that opens one has to list it first.
fn Model::with_listed(self : Model, ids : Array[String]) -> Model raise {
  self.with_dev(dev => {
    ..dev,
    sessions: ids.map(id => {
      (
        {
          id,
          title: Some(""),
          workspace: @interop.ChannelId::Local.test_project(),
          workspace_name: "work",
          updated_at_ms: None,
          model_settings: None,
          pull_requests: [],
        } : @transcript.SessionListItem)
    }),
  })
}

///|
fn sessions_loaded(
  items : Array[@transcript.SessionListItem],
  request_generation~ : Int32 = 0,
) -> Msg {
  on_home(SessionsLoaded(items, connection_generation=0, request_generation~))
}

///|
/// A lane belongs to its turn. The finish bracket that retires it is not
/// replayed, so a dropped connection or an engine that dies mid-sub-run must
/// not leave a pulsing lane behind.
test "a lane outlives neither its run nor a missing finish bracket" {
  let conv = { ..test_conversation(), run: Open(run_id="r1", stage=Opened), }
  let (_, opened) = apply_engine_event(
    conv,
    SubrunOpened(id="sr-1", kind="explore", label="where is X"),
    Some("r1"),
  )
  inspect(opened.visible_subruns().length(), content="1")
  // The run settles without a finish bracket ever arriving.
  let settled = { ..opened, run: NoRun(ended=Some(RunFailed)), }
  inspect(settled.visible_subruns().length(), content="0")
  // And the stranded lane does not reappear inside the NEXT turn.
  let next_turn = { ..settled, run: Open(run_id="r2", stage=Opened), }
  inspect(next_turn.visible_subruns().length(), content="0")
}

///|
/// A captured sub-run already has a durable tool brief, so closing its live
/// lane must not report a second completion. An abnormal close has no
/// successful tool brief to explain it, and no durable event of its own, so it
/// is reported to the user directly.
test "sub-run completion reports only abnormal terminal status" {
  let conv = { ..test_conversation(), run: Open(run_id="r1", stage=Opened), }
  let (_, opened) = apply_engine_event(
    conv,
    SubrunOpened(id="sr-1", kind="explore", label="where is X"),
    Some("r1"),
  )
  let (captured_report, closed) = apply_engine_event(
    opened,
    SubrunClosed(
      id="sr-1",
      status="captured",
      steps=37,
      tokens=12_449,
      unaccounted=None,
    ),
    Some("r1"),
  )
  assert_true(captured_report is None)
  inspect(closed.visible_subruns().length(), content="0")
  // The successful tool brief is the only completion row.
  inspect(closed.messages.length(), content="0")
  let (_, reopened) = apply_engine_event(
    closed,
    SubrunOpened(id="sr-2", kind="review", label="check the change"),
    Some("r1"),
  )
  let (failure_report, failed) = apply_engine_event(
    reopened,
    SubrunClosed(
      id="sr-2",
      status="failed",
      steps=4,
      tokens=901,
      unaccounted=None,
    ),
    Some("r1"),
  )
  inspect(failed.visible_subruns().length(), content="0")
  // The failed tool has no successful brief and no durable event of its own,
  // so the failure is reported as a toast rather than as a transcript row.
  assert_true(
    failure_report is Some("review sr-2: failed · 4 step(s) · 901 tok"),
  )
}

///|
test "viewport resize restores the wide sidebar independently of the narrow drawer" {
  let dispatch = test_dispatch()
  for open in [true, false] {
    let wide = { ..test_model(), narrow: false, sidebar_open: open, }
    let (_, minimized) = update(dispatch, ViewportResized(width=0), wide)
    assert_false(minimized.narrow)
    assert_eq(minimized.sidebar_open, open)
    let (_, narrow) = update(dispatch, ViewportResized(width=760), minimized)
    assert_true(narrow.narrow)
    assert_false(narrow.sidebar_open)
    let (_, drawer) = update(dispatch, ToggleSidebar, narrow)
    let (_, resized) = update(dispatch, ViewportResized(width=390), drawer)
    assert_true(resized.sidebar_open)
    let (_, restored) = update(dispatch, ViewportResized(width=761), resized)
    assert_false(restored.narrow)
    assert_eq(restored.sidebar_open, open)
  }
}

///|
test "Cloud preferences are local while device settings retain their owner" {
  let emit = test_dispatch()
  let host = test_model()
  let cloud = {
    ..host,
    devices: [],
    console: { ..host.console, page_device: None, },
    cloud_followup_behavior: FollowupSteer,
    select_menu: Some(FollowupBehaviorMenu),
  }
  for
    msg in [
      CloudFollowupLoaded(Some("queue")),
      FollowupBehaviorChanged("queue"),
    ] {
    let (_, next) = update_msg(emit, msg, cloud)
    let (_, repeated) = update_msg(emit, msg, cloud)
    assert_true(next.followup_behavior() is FollowupQueue)
    assert_true(next.followup_behavior() == repeated.followup_behavior())
    assert_true(next.select_menu == repeated.select_menu)
    if msg is FollowupBehaviorChanged(_) {
      assert_true(next.select_menu is None)
    }
  }
  let (_, missing) = update_msg(emit, CloudFollowupLoaded(None), cloud)
  assert_true(missing.followup_behavior() == cloud.followup_behavior())
  for
    model in [host, host.with_host_settings(_ => HostSettingsMirror::loading())] {
    let (_, loaded) = update_msg(
      emit,
      CloudFollowupLoaded(Some("queue")),
      model,
    )
    assert_true(loaded == model)
  }
}

///|
test "device-less sidebar mode stays Chat for loaded and selected Work preferences" {
  let dispatch = test_dispatch()
  let base = test_model()
  let cloud = {
    ..base,
    devices: [],
    console: { ..base.console, page_device: None, },
    sidebar_mode: WorkMode,
  }
  for message in [SidebarModeLoaded(WorkMode), SidebarModeSelected(WorkMode)] {
    let (_, once) = update_msg(dispatch, message, cloud)
    let (_, twice) = update_msg(dispatch, message, cloud)
    assert_true(once.sidebar_mode is ChatMode)
    assert_true(once.sidebar_mode == twice.sidebar_mode)
    for host in [base, { ..base, devices: [], }] {
      let (_, selected) = update_msg(dispatch, message, {
        ..host,
        sidebar_mode: ChatMode,
      })
      let (_, repeated) = update_msg(dispatch, message, {
        ..host,
        sidebar_mode: ChatMode,
      })
      assert_true(selected.sidebar_mode is WorkMode)
      assert_true(selected.sidebar_mode == repeated.sidebar_mode)
    }
  }
}

///|
test "the narrow drawer closes when navigation lands elsewhere" {
  let dispatch = test_dispatch()
  let (_, narrow) = update(dispatch, ViewportResized(width=390), test_model())
  let (_, opened) = update(dispatch, ToggleSidebar, narrow)
  assert_true(opened.sidebar_open)
  // Navigating to the Skills page from the drawer closes it; on the wide
  // layout the same navigation leaves the sidebar column alone.
  let (_, settled) = update(dispatch, OpenSkills, opened)
  assert_false(settled.sidebar_open)
  let (_, wide) = update(dispatch, ViewportResized(width=1280), settled)
  let (_, back) = update(dispatch, OpenSetup, wide)
  assert_true(back.sidebar_open)
}

///|
fn archived_loaded(
  items : Array[@transcript.SessionListItem],
  request_generation~ : Int32 = 0,
) -> Msg {
  on_home(
    ArchivedLoaded(
      items,
      connection_generation=0,
      request_generation~,
      fresh_session="desktop-archive-replacement",
    ),
  )
}

///|
fn running_model() -> Model {
  test_model().replace_conversation(running_conversation())
}

///|
test "an approval notification click opens its local conversation" {
  let dispatch = test_dispatch()
  let remote : @interop.ChannelId = Remote("d-remote")
  let home = running_model()
  let model = {
    ..home,
    devices: [
      home.devices[0],
      { ..empty_device_state(remote), bridge: Connected, },
    ],
    focused: remote,
    active_session: "",
  }
  let (_, opened) = update(dispatch, NotificationClicked(run_id="r7"), model)
  assert_true(opened.focused is Local)
  assert_eq(opened.active_session, "desktop-test")
}

///|
fn encoded_start_workspace(conv : Conversation) -> String? {
  let payload = start_payload(
    "continue",
    Deepseek(V4Pro),
    ThinkingMax,
    "1000",
    conv.session_id,
    "test-submission",
    workspace=conv.project(),
    approval=ApprovalAsk,
    system_prompt?=conv.system_prompt,
  )
  let json = payload.to_json()
  guard json is Object(fields) else { return None }
  @jsonx.json_text(fields, "workspace")
}

///|
test "runs resync names exact Starting Open and Idle owners" {
  let starting = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      "starting-session",
      @interop.ChannelId::Local.test_project(),
    ),
    run: Starting(submission_id="submission-starting"),
  }
  let open = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      "open-session",
      @interop.ChannelId::Local.test_project(),
    ),
    run: Open(run_id="run-open", stage=Opened),
  }
  let idle = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      "idle-session",
      @interop.ChannelId::Local.test_project(),
    ),
    last_run_id: Some("run-idle"),
  }
  let empty = empty_conversation(
    @interop.ChannelId::Local,
    "never-started",
    @interop.ChannelId::Local.test_project(),
  )
  let model = test_model()
    .replace_conversation(starting)
    .replace_conversation(open)
    .replace_conversation(idle)
    .replace_conversation(empty)
  let json = runs_payload(
    model.run_snapshot_frontier(@interop.ChannelId::Local),
  ).to_json()
  guard json is { "known": Array(known), .. } else {
    fail("runs payload omitted known selectors")
  }
  inspect(known.length(), content="3")
  assert_true(
    known.contains({
      "session": "starting-session",
      "submission_id": "submission-starting",
    }),
  )
  assert_true(
    known.contains({ "session": "open-session", "run_id": "run-open" }),
  )
  assert_true(
    known.contains({ "session": "idle-session", "run_id": "run-idle" }),
  )
}

///|
fn with_pending_steers(
  conv : Conversation,
  texts : Array[String],
  run_id~ : String = "r7",
) -> Conversation {
  let mut next = conv
  for index, text in texts {
    next = next.enqueue_steer(
      "test-steer-\{index}",
      Some(run_id),
      text,
      text,
      [],
      FollowupSteer,
    )
  }
  next
}

///|
fn with_pending_prompt(
  conv : Conversation,
  id : String,
  text : String,
) -> Conversation {
  {
    ..conv,
    pending_prompt: Some({
      images: [],
      submission_id: id,
      draft: text,
      mentions: [],
    }),
  }
}

///|
/// Run A has finished but its exact start response is still in flight; run B
/// has already been sent and announced on the same conversation.
fn second_run_started_before_first_response() -> (Model, String)? {
  let dispatch = test_dispatch()
  let first = with_pending_prompt(
    { ..test_conversation(), run: Starting(submission_id="first-start"), },
    "first-start",
    "first prompt",
  )
  let (_, first_started) = update_dev(
    dispatch,
    Started(
      run_id="r-first",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=Some("first-start"),
    ),
    test_model().replace_conversation(first),
  )
  let (_, first_finished) = update_dev(
    dispatch,
    Finished(run_id="r-first", status="finished", answer=None),
    first_started,
  )
  let (_, reconciled) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[],
      watermark=1,
      generation=1,
    ),
    first_finished,
  )
  let (_, post_finish) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[],
      watermark=1,
      generation=2,
    ),
    reconciled,
  )
  guard post_finish.active_conversation() is Some(idle) else { return None }
  let drafted = post_finish.replace_conversation({
    ..idle,
    task: "second prompt",
  })
  let (_, sending) = update(dispatch, Send, drafted)
  guard sending.active_conversation() is Some(sent) &&
    sent.run is Starting(submission_id=second_submission) else {
    return None
  }
  let (_, second_started) = update_dev(
    dispatch,
    Started(
      run_id="r-second",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=Some(second_submission),
    ),
    sending,
  )
  Some((second_started, second_submission))
}

///|
/// Run A ended with one steer receipt still in flight, then run B started.
fn second_run_started_before_first_steer_receipt() -> Model? {
  let dispatch = test_dispatch()
  let first = with_pending_steers(running_conversation(), ["late steer"])
  let (_, first_finished) = update_dev(
    dispatch,
    Finished(run_id="r7", status="finished", answer=None),
    running_model().replace_conversation(first),
  )
  // A second local run is admitted only after the prior durable terminal has
  // reconciled. The old steer receipt may still trail that boundary.
  let (_, reconciled) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[],
      watermark=1,
      generation=1,
    ),
    first_finished,
  )
  guard reconciled.active_conversation() is Some(idle) else { return None }
  let drafted = reconciled.replace_conversation({
    ..idle,
    task: "second prompt",
  })
  let (_, sending) = update(dispatch, Send, drafted)
  guard sending.active_conversation() is Some(sent) &&
    sent.run is Starting(submission_id=second_submission) else {
    return None
  }
  let (_, second_started) = update_dev(
    dispatch,
    Started(
      run_id="r8",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=Some(second_submission),
    ),
    sending,
  )
  Some(second_started)
}

///|
test "assistant deltas accumulate into the streaming response" {
  let dispatch = test_dispatch()
  let (_, first) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.AssistantDelta(content="Hello"),
      session="desktop-test",
    ),
    running_model(),
  )
  let (_, second) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.AssistantDelta(content=", world"),
      session="desktop-test",
    ),
    first,
  )
  assert_eq(second.active().turn.live.response, Some("Hello, world"))
  inspect(second.active().messages.length(), content="0")
}

///|
test "update is pure: replaying a delta on the same model is idempotent" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    turn: {
      ..running_conversation().turn,
      live: { ..running_conversation().turn.live, response: Some("partial"), },
    },
  })
  let (_, once) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.AssistantDelta(content="!"),
      session="desktop-test",
    ),
    model,
  )
  let (_, twice) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.AssistantDelta(content="!"),
      session="desktop-test",
    ),
    model,
  )
  assert_eq(once.active().turn.live.response, Some("partial!"))
  assert_eq(twice.active().turn.live.response, Some("partial!"))
}

///|
test "deltas from an unknown run are dropped" {
  let dispatch = test_dispatch()
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r99"),
      @wire.AssistantDelta(content="stale"),
      session="desktop-test",
    ),
    running_model(),
  )
  assert_eq(next.active().turn.live.response, None)
}

///|
test "reasoning message waits for its durable commit" {
  let dispatch = test_dispatch()
  let model = running_model()
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ReasoningMessage(content="full thought"),
      session="desktop-test",
    ),
    model,
  )
  inspect(next.active().messages.length(), content="0")
  assert_eq(
    next.active().turn.live.reasoning,
    Some({ content: "full thought", complete: true, }),
  )
}

///|
test "reasoning deltas accumulate and answer output closes the live stream" {
  let dispatch = test_dispatch()
  let (_, first) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ReasoningDelta(content="first"),
      session="desktop-test",
    ),
    running_model(),
  )
  let (_, second) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ReasoningDelta(content=" line"),
      session="desktop-test",
    ),
    first,
  )
  assert_eq(
    second.active().turn.live.reasoning,
    Some({ content: "first line", complete: false, }),
  )
  let (_, answered) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.AssistantDelta(content="answer"),
      session="desktop-test",
    ),
    second,
  )
  assert_eq(
    answered.active().turn.live.reasoning,
    Some({ content: "first line", complete: true, }),
  )
  // Once the stream is semantically complete, a delayed delta cannot revive
  // or extend it.
  let (_, late) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ReasoningDelta(content=" late"),
      session="desktop-test",
    ),
    answered,
  )
  assert_eq(
    late.active().turn.live.reasoning,
    answered.active().turn.live.reasoning,
  )
}

///|
test "an empty remote reasoning settlement clears the partial preview" {
  let dispatch = test_dispatch()
  let (_, partial) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ReasoningDelta(content="first line"),
      session="desktop-test",
    ),
    running_model(),
  )
  let (_, settled) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ReasoningMessage(content=""),
      session="desktop-test",
    ),
    partial,
  )
  assert_eq(settled.active().turn.live.reasoning, None)
  assert_eq(settled.active().reasoning_for_render(), (None, false))
}

///|
test "a matching durable commit de-duplicates without mutating the preview" {
  let dispatch = test_dispatch()
  let live = running_model().replace_conversation({
    ..running_conversation(),
    turn: {
      ..running_conversation().turn,
      live: {
        ..running_conversation().turn.live,
        reasoning: Some({ content: "think", complete: true, }),
      },
    },
  })
  let (_, committed) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=1,
      ts=None,
      item=@protocol.Assistant({
        content: "answer",
        tool_calls: None,
        reasoning_content: Some("think"),
        is_replay: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    live,
  )
  assert_eq(
    committed.active().turn.live.reasoning,
    Some({ content: "think", complete: true, }),
  )
  assert_eq(committed.active().reasoning_for_render(), (None, true))
  assert_eq(committed.active().messages.length(), 1)
  assert_true(
    committed.active().messages[0].kind
    is Assistant(reasoning=Some("think"), ..),
  )
}

///|
test "commit-first reasoning keeps late prefixes and de-duplicates when sealed" {
  let dispatch = test_dispatch()
  let commit = SessionCommitted(
    session="desktop-test",
    sequence=1,
    ts=None,
    item=@protocol.Assistant({
      content: "answer",
      tool_calls: None,
      reasoning_content: Some("complete thought"),
      is_replay: None,
    }),
    session_root=@interop.ChannelId::Local.test_store_root(),
  )
  let (_, committed) = update_dev(dispatch, commit, running_model())
  let (_, partial) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ReasoningDelta(content="complete"),
      session="desktop-test",
    ),
    committed,
  )
  assert_eq(partial.active().reasoning_for_render(), (Some("complete"), false))
  let (_, completed) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ReasoningMessage(content="complete thought"),
      session="desktop-test",
    ),
    partial,
  )
  assert_eq(
    completed.active().turn.live.reasoning,
    Some({ content: "complete thought", complete: true, }),
  )
  assert_eq(completed.active().reasoning_for_render(), (None, true))
}

///|
test "a delayed untagged commit cannot truncate a newer reasoning stream" {
  let dispatch = test_dispatch()
  let (_, partial) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ReasoningDelta(content="shared"),
      session="desktop-test",
    ),
    running_model(),
  )
  let (_, committed) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=1,
      ts=None,
      item=@protocol.Assistant({
        content: "older answer",
        tool_calls: None,
        reasoning_content: Some("shared"),
        is_replay: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    partial,
  )
  assert_eq(
    committed.active().turn.live.reasoning,
    Some({ content: "shared", complete: false, }),
  )
  assert_eq(committed.active().reasoning_for_render(), (Some("shared"), false))
  let (_, continued) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ReasoningDelta(content=" future"),
      session="desktop-test",
    ),
    committed,
  )
  assert_eq(
    continued.active().turn.live.reasoning,
    Some({ content: "shared future", complete: false, }),
  )
}

///|
test "a later run does not confuse identical historical reasoning for its commit" {
  let dispatch = test_dispatch()
  let historical = {
    ..running_conversation(),
    messages: [
      {
        kind: Assistant(
          reasoning=Some("shared opening"),
          prose=Some("older answer"),
          calls=[],
          replay=false,
          finished=false,
          end_sequence=None,
        ),
        ts: None,
        sequence: Some(2),
      },
    ],
    watermark: 3,
    turn: RunState::for_run(3),
  }
  let model = running_model().replace_conversation(historical)
  let (_, partial) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ReasoningDelta(content="shared opening"),
      session="desktop-test",
    ),
    model,
  )
  assert_eq(
    partial.active().reasoning_for_render(),
    (Some("shared opening"), false),
  )
  let (_, complete) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ReasoningMessage(content="shared opening"),
      session="desktop-test",
    ),
    partial,
  )
  assert_eq(
    complete.active().turn.live.reasoning,
    Some({ content: "shared opening", complete: true, }),
  )
}

///|
test "a new model step advances past identical reasoning from the prior step" {
  let previous_step = {
    ..running_conversation(),
    messages: [
      {
        kind: Assistant(
          reasoning=Some("shared opening"),
          prose=None,
          calls=[],
          replay=false,
          finished=false,
          end_sequence=None,
        ),
        ts: None,
        sequence: Some(2),
      },
    ],
    watermark: 2,
    turn: {
      ..RunState::for_run(0),
      live: {
        ..RunState::for_run(0).live,
        reasoning: Some({ content: "old live", complete: true, }),
      },
    },
  }
  let (_, next_step) = apply_engine_event(
    previous_step,
    AgentStep(Some(2)),
    Some("r7"),
  )
  assert_eq(next_step.turn.live.reasoning, None)
  assert_eq(next_step.turn.reasoning_frontier, 2)
  let (_, live) = apply_engine_event(
    next_step,
    ReasoningDelta("shared opening"),
    Some("r7"),
  )
  assert_eq(live.reasoning_for_render(), (Some("shared opening"), false))
}

///|
test "a new run frontier includes commits already buffered by reload" {
  let dispatch = test_dispatch()
  let buffered : BufferedCommit = {
    sequence: 3,
    ts: None,
    item: @protocol.Assistant({
      content: "older answer",
      tool_calls: None,
      reasoning_content: Some("shared opening"),
      is_replay: None,
    }),
  }
  let conv = {
    ..test_conversation(),
    watermark: 1,
    sync: test_reloading([buffered]),
  }
  let (_, started) = update_dev(
    dispatch,
    Started(
      run_id="r7",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=None,
    ),
    test_model().replace_conversation(conv),
  )
  assert_eq(started.active().turn.reasoning_frontier, 3)
}

///|
test "the run heartbeat projects the phase it is derived from" {
  assert_eq(test_conversation().run_heartbeat(), None)
  let stage_of = (conv : Conversation) => {
    conv.run_heartbeat().map(run => run.stage)
  }
  assert_eq(stage_of(running_conversation()), Some(Working))
  assert_eq(
    stage_of({
      ..running_conversation(),
      run: Open(run_id="r7", stage=AtStep(None)),
    }),
    Some(Working),
  )
  assert_eq(
    stage_of({
      ..running_conversation(),
      run: Open(run_id="r7", stage=Cancelling),
    }),
    Some(Stopping),
  )
  // The send is accepted but no run id exists yet: still worth a row, or the
  // gap between submitting and `started` reads as a dropped prompt.
  assert_eq(
    stage_of({ ..test_conversation(), run: Starting(submission_id="sub-1"), }),
    Some(Starting),
  )
  // A finished run leaves nothing behind — the answer is the status.
  assert_eq(
    stage_of({
      ..running_conversation(),
      run: NoRun(ended=Some(RunFinished(Completed))),
    }),
    None,
  )
}

///|
test "the run heartbeat carries only the facts the page actually has" {
  let full = {
    ..running_conversation(),
    run_started_ms: Some(1_000.0),
    turn: { ..running_conversation().turn, usage_tokens: 12_345, },
  }
  assert_eq(
    full.run_heartbeat(),
    Some({
      stage: Working,
      step: None,
      started_ms: Some(1_000.0),
      tokens: 12_345,
    }),
  )
  // A run adopted from a reconnect has no start this page witnessed. The
  // composer omits the span rather than dating it from when we noticed.
  assert_eq(
    { ..full, run_started_ms: None, }.run_heartbeat().map(run => run.started_ms),
    Some(None),
  )
}

///|
test "the local transcript heartbeat distinguishes a step from live reasoning" {
  let running = running_model()
  assert_true(
    running.local_transcript_run(running.active())
    is Some({ stage: Working, step: None, .. }),
  )
  let (_, stepped) = update_dev(
    test_dispatch(),
    Engine(Some("r7"), @wire.AgentStep(step=2), session="desktop-test"),
    running,
  )
  assert_true(
    stepped.local_transcript_run(stepped.active())
    is Some({ stage: Working, step: Some(2), .. }),
  )
  let (_, reasoning) = update_dev(
    test_dispatch(),
    Engine(
      Some("r7"),
      @wire.ReasoningDelta(content="thinking"),
      session="desktop-test",
    ),
    stepped,
  )
  assert_true(
    reasoning.local_transcript_run(reasoning.active())
    is Some({ stage: Thinking, step: Some(2), .. }),
  )
}

///|
test "assistant message only settles the transient response" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    turn: {
      ..running_conversation().turn,
      live: { ..running_conversation().turn.live, response: Some("answ"), },
    },
  })
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.AssistantMessage(content="answer"),
      session="desktop-test",
    ),
    model,
  )
  assert_eq(next.active().turn.live.response, None)
  inspect(next.active().messages.length(), content="0")
}

///|
test "agent setup failure is lifecycle-only until its durable terminal" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    turn: {
      ..running_conversation().turn,
      live: {
        ..running_conversation().turn.live,
        response: Some("partial answer"),
      },
    },
  })
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.AgentSetupFailed(error="could not initialize"),
      session="desktop-test",
    ),
    model,
  )
  assert_eq(next.active().turn.live.response, None)
  inspect(next.active().messages.length(), content="0")
}

///|
test "a new agent step clears the live stream" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    turn: {
      ..running_conversation().turn,
      live: { ..running_conversation().turn.live, response: Some("left"), },
    },
  })
  let (_, next) = update_dev(
    dispatch,
    Engine(Some("r7"), @wire.AgentStep(step=2), session="desktop-test"),
    model,
  )
  assert_eq(next.active().turn.live.response, None)
}

///|
test "a stream retry clears previews and shows the retry until a delta lands" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    run: Open(run_id="r7", stage=AtStep(Some(2))),
    turn: {
      ..running_conversation().turn,
      live: {
        response: Some("left"),
        reasoning: Some({ content: "old thought", complete: false, }),
      },
    },
  })
  let (_, retrying) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.StreamRetry(
        attempt=2,
        max_attempts=5,
        reason="Stream ended before [DONE]",
      ),
      session="desktop-test",
    ),
    model,
  )
  let conv = retrying.active()
  assert_eq(conv.turn.live.response, None)
  assert_eq(conv.turn.live.reasoning, None)
  assert_true(conv.run is Open(run_id="r7", stage=AtStep(Some(2))))
  assert_true(
    conv.run_heartbeat()
    is Some(
      {
        stage: Retrying(
          attempt=2,
          max_attempts=5,
          reason="Stream ended before [DONE]",
        ),
        ..
      },
    ),
  )
  // The replacement attempt's first delta ends the notice.
  let (_, streaming) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.AssistantDelta(content="again"),
      session="desktop-test",
    ),
    retrying,
  )
  assert_eq(streaming.active().turn.live.response, Some("again"))
  assert_true(
    streaming.active().run_heartbeat()
    is Some({ stage: Working, step: Some(2), .. }),
  )
}

///|
test "a retry notice ends at the model's next progress, not at unrelated events" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    run: Open(run_id="r7", stage=AtStep(Some(2))),
  })
  let (_, retrying) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.StreamRetry(attempt=2, max_attempts=5, reason="connection reset"),
      session="desktop-test",
    ),
    model,
  )
  // A background job finishing while the engine waits says nothing about
  // the request being retried.
  let (_, still) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.BackgroundNotice(content="job done"),
      session="desktop-test",
    ),
    retrying,
  )
  assert_true(
    still.active().run_heartbeat()
    is Some({ stage: Retrying(attempt=2, ..), .. }),
  )
  // A tool-only response streams no deltas; its usage report is the first
  // sign the replacement attempt completed.
  let (_, resumed) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.Usage(usage={
        prompt_tokens: 10,
        completion_tokens: 5,
        total_tokens: 15,
        prompt_cache_hit_tokens: 0,
        prompt_cache_miss_tokens: 0,
      }),
      session="desktop-test",
    ),
    still,
  )
  assert_true(
    resumed.active().run_heartbeat()
    is Some({ stage: Working, step: Some(2), .. }),
  )
}

///|
test "finished run clears any leftover stream" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    turn: {
      ..running_conversation().turn,
      live: { ..running_conversation().turn.live, response: Some("leftover"), },
    },
  })
  let (_, next) = update_dev(
    dispatch,
    Finished(run_id="r7", status="finished", answer=Some("done")),
    model,
  )
  assert_eq(next.active().turn.live.response, None)
  inspect(next.active().is_running(), content="false")
}

///|
test "finished run reloads the named durable session for an old host" {
  let dispatch = test_dispatch()
  let (_, finished) = update_dev(
    dispatch,
    Finished(run_id="r7", status="finished", answer=Some("done")),
    running_model(),
  )
  guard finished.active().sync
    is Reloading(generation=1, reload_after_current=false, ..) else {
    fail("Finished did not start the compatibility snapshot")
  }
  // Old hosts send no session.event; their post-Finished full snapshot is
  // therefore the only canonical source the commit-aware frontend consumes.
  let (_, loaded) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[
        {
          kind: User(content=Content([Text("question")])),
          ts: None,
          sequence: None,
        },
        {
          kind: Assistant(
            reasoning=None,
            prose=Some("done"),
            calls=[],
            replay=false,
            finished=false,
            end_sequence=None,
          ),
          ts: None,
          sequence: None,
        },
      ],
      watermark=3,
      generation=1,
    ),
    finished,
  )
  inspect(loaded.active().messages.length(), content="2")
  assert_eq(loaded.active().messages[1].text(), Some("done"))
  inspect(loaded.active().watermark, content="3")
  assert_true(loaded.active().sync is Synced)
}

///|
test "Finished queues one follow-up behind an older in-flight snapshot" {
  let dispatch = test_dispatch()
  let model = {
    ..running_model().replace_conversation({
      ..running_conversation(),
      sync: test_reloading([]),
    }),
    transcript_request_generation: 1,
  }
  let finish : DeviceMsg = Finished(run_id="r7", status="finished", answer=None)
  let (_, finished) = update_dev(dispatch, finish, model)
  guard finished.active().sync
    is Reloading(generation=1, reload_after_current=true, ..) else {
    fail("Finished did not remember the post-boundary reload")
  }
  // A duplicate lifecycle notification is idempotent: it is not a second
  // durable boundary and must not queue another generation.
  let (_, duplicate) = update_dev(dispatch, finish, finished)
  guard duplicate.active().sync
    is Reloading(generation=1, reload_after_current=true, ..) else {
    fail("duplicate Finished changed the queued follow-up")
  }
  let (_, followed) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[],
      watermark=0,
      generation=1,
    ),
    duplicate,
  )
  guard followed.active().sync
    is Reloading(generation=2, reload_after_current=false, ..) else {
    fail("the older snapshot did not hand off to one fresh generation")
  }
}

///|
test "a finish the user watched leaves no unseen dot" {
  let dispatch = test_dispatch()
  let (_, next) = update_dev(
    dispatch,
    Finished(run_id="r7", status="finished", answer=Some("done")),
    running_model(),
  )
  inspect(next.active().unseen_finish, content="false")
}

///|
test "a finish in an unfocused window still needs attention" {
  let dispatch = test_dispatch()
  let model = { ..running_model(), window_focused: false, }
  let (_, next) = update_dev(
    dispatch,
    Finished(run_id="r7", status="finished", answer=Some("done")),
    model,
  )
  inspect(next.active().unseen_finish, content="true")
  inspect(next.notification_badge_count(), content="1")
  let (_, focused) = update(dispatch, WindowFocusChanged(true), next)
  inspect(focused.active().unseen_finish, content="false")
  inspect(focused.notification_badge_count(), content="0")
}

///|
test "a finish behind settings stays unread until the chat is reopened" {
  let dispatch = test_dispatch()
  let model = { ..running_model(), management_dialog: Some(Settings(General)), }
  let (_, next) = update_dev(
    dispatch,
    Finished(run_id="r7", status="finished", answer=Some("done")),
    model,
  )
  inspect(next.active().unseen_finish, content="true")
  inspect(next.notification_badge_count(), content="1")
  let (_, opened) = update(dispatch, CloseManagementDialog, next)
  assert_true(opened.screen is Chat)
  inspect(opened.active().unseen_finish, content="false")
  inspect(opened.notification_badge_count(), content="0")
}

///|
test "a background finish marks its conversation until it is opened" {
  let dispatch = test_dispatch()
  // The run belongs to "desktop-test"; the user is looking at another chat.
  let model = { ..running_model(), active_session: "desktop-elsewhere", }
  let (_, next) = update_dev(
    dispatch,
    Finished(run_id="r7", status="finished", answer=Some("done")),
    model,
  )
  guard next.find_conversation(@interop.ChannelId::Local, "desktop-test")
    is Some(conv) else {
    fail("conversation missing")
  }
  inspect(conv.unseen_finish, content="true")
  let opened = next.activate(
    @interop.ChannelId::Local,
    "desktop-test",
    @interop.ChannelId::Local.test_project(),
  )
  guard opened.find_conversation(@interop.ChannelId::Local, "desktop-test")
    is Some(seen) else {
    fail("conversation missing after activate")
  }
  inspect(seen.unseen_finish, content="false")
}

///|
test "an idle background notice is absorbed without a toast" {
  let dispatch = test_dispatch()
  // The run already finished: `active_run_id` is cleared, only the last-run
  // memory ties the id back to its conversation — so the event still reaches
  // `apply_engine_event`, which must raise nothing.
  let model = test_model().replace_conversation({
    ..test_conversation(),
    last_run_id: Some("r7"),
  })
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.BackgroundNotice(content="background job bg-1 finished (exit=0)"),
      session="desktop-test",
    ),
    model,
  )
  assert_true(next.notifications.is_empty())
}

///|
test "new chat keeps the model intact until the rotation lands" {
  let dispatch = test_dispatch()
  let model = {
    ..running_model(),
    loading_conversation: Some({ channel: Local, session: "desktop-stale", }),
  }
  let (_, next) = update(dispatch, NewChat, model)
  inspect(next.active().is_running(), content="true")
  assert_true(next.loading_conversation is None)
}

///|
test "generated session ids include a random suffix" {
  let id = generated_session_id()
  let parts = [..id.split("-")]
  inspect(parts.length(), content="5")
  inspect(parts[0], content="desktop")
  inspect(parts[1].length(), content="8")
  inspect(parts[2].length(), content="6")
  inspect(parts[3].length(), content="3")
  inspect(parts[4].length(), content="9")
  let _ = @string.parse_int(parts[1]) catch {
    _ => fail("expected numeric date")
  }
  let _ = @string.parse_int(parts[2]) catch {
    _ => fail("expected numeric time")
  }
  let _ = @string.parse_int(parts[3]) catch {
    _ => fail("expected numeric millis")
  }
  let _ = @string.parse_int(parts[4]) catch {
    _ => fail("expected numeric salt")
  }
}

///|
test "session rotation activates a fresh conversation, keeping the old one" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..running_conversation(),
    messages: [
      { kind: User(content=Content([Text("hi")])), ts: None, sequence: None, },
    ],
  })
  let (_, next) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "desktop-fresh", }),
    model,
  )
  inspect(next.active_session, content="desktop-fresh")
  inspect(next.active().messages.length(), content="0")
  inspect(next.active().turn.usage_tokens, content="0")
  assert_true(next.display_status() is Ready)
  // The previous conversation keeps running in the background.
  guard next.find_conversation(@interop.ChannelId::Local, "desktop-test")
    is Some(old) else {
    fail("expected the old conversation to survive")
  }
  inspect(old.is_running(), content="true")
  inspect(old.messages.length(), content="1")
}

///|
test "session rotation prunes abandoned empty conversations" {
  let dispatch = test_dispatch()
  let (_, first) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "desktop-a", }),
    test_model(),
  )
  let (_, second) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "desktop-b", }),
    first,
  )
  // "desktop-test" and "desktop-a" had no transcript, no draft, no run.
  inspect(second.conversations.length(), content="1")
  inspect(second.active_session, content="desktop-b")
}

///|
test "a delayed rotation cannot steal focus from another channel" {
  let dispatch = test_dispatch()
  let remote : @interop.ChannelId = Remote("d-remote")
  let model = {
    ..test_model(),
    devices: [
      { ..empty_device_state(@interop.ChannelId::Local), bridge: Connected, },
      { ..empty_device_state(remote), bridge: Connected, },
    ],
  }
  let (_, next) = update(
    dispatch,
    SessionRotated({ channel: remote, session: "remote-late", }),
    model,
  )
  assert_true(next.focused is Local)
  inspect(next.active_session, content="desktop-test")
  assert_true(next.find_conversation(remote, "remote-late") is None)
}

///|
test "sessions loaded replaces the sidebar list" {
  let dispatch = test_dispatch()
  let items : Array[@transcript.SessionListItem] = [
    {
      id: "desktop-a",
      title: Some("first question"),
      workspace: @interop.ChannelId::Local.test_project(),
      workspace_name: "",
      updated_at_ms: None,
      model_settings: None,
      pull_requests: [],
    },
  ]
  let (_, once) = update(dispatch, sessions_loaded(items), test_model())
  let (_, twice) = update(dispatch, sessions_loaded(items), test_model())
  inspect(once.dev().sessions.length(), content="1")
  inspect(once.dev().sessions[0].id, content="desktop-a")
  inspect(twice.dev().sessions.length(), content="1")
}

///|
test "session list assigns a commit-first conversation to its durable workspace" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/work/foreign")
  let (_, committed) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-foreign",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("arrived before the list")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    test_model(),
  )
  guard committed.find_conversation(
      @interop.ChannelId::Local,
      "desktop-foreign",
    )
    is Some(provisional) else {
    fail("commit did not materialize its conversation")
  }
  // The commit's own store places it immediately; the listing that follows
  // is what moves it to the project the host groups it under.
  assert_eq(
    provisional.workspace,
    Project(root=@interop.ChannelId::Local.test_project()),
  )
  let (_, listed) = update(
    dispatch,
    sessions_loaded(
      [
        {
          id: "desktop-foreign",
          title: Some("arrived before the list"),
          workspace,
          workspace_name: "foreign",
          updated_at_ms: None,
          model_settings: None,
          pull_requests: [],
        },
      ],
      request_generation=committed.dev().sessions_request_generation,
    ),
    committed.activate(
      @interop.ChannelId::Local,
      "desktop-foreign",
      @interop.ChannelId::Local.test_project(),
    ),
  )
  guard listed.find_conversation(@interop.ChannelId::Local, "desktop-foreign")
    is Some(reconciled) else {
    fail("listed conversation disappeared")
  }
  assert_eq(reconciled.workspace, Project(root=workspace))
  assert_eq(listed.dev().active_project, Some(workspace))
  assert_true(encoded_start_workspace(reconciled) is Some("/work/foreign"))
}

///|
test "a rooted commit places its conversation without waiting for the list" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/work/foreign")
  let store = @interop.ChannelId::Local.test_resource("/work/foreign/.openseek")
  let model = test_model().with_dev(dev => { ..dev, projects: [workspace], })
  let (_, committed) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-foreign",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("arrived before the list")]),
        submission_id: None,
      }),
      session_root=store,
    ),
    model,
  )
  guard committed.find_conversation(
      @interop.ChannelId::Local,
      "desktop-foreign",
    )
    is Some(placed) else {
    fail("rooted commit did not materialize its conversation")
  }
  assert_eq(placed.workspace, Project(root=workspace))
  // A registered project's own store is matched exactly rather than guessed
  // from a missing listing.
  let (_, registered) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-registered",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("hi")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    committed,
  )
  guard registered.find_conversation(
      @interop.ChannelId::Local,
      "desktop-registered",
    )
    is Some(known) else {
    fail("rooted commit for a registered store did not materialize")
  }
  assert_eq(
    known.workspace,
    Project(root=@interop.ChannelId::Local.test_project()),
  )
  // The projects registry reply may still be in flight on a fresh
  // connection: a store outside the mirrored registry is still a project
  // store, and its layout (`<project>/.openseek`) names the project.
  let (_, unseen) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-unseen",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("hi")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_resource(
        "/work/unseen/.openseek",
      ),
    ),
    registered,
  )
  guard unseen.find_conversation(@interop.ChannelId::Local, "desktop-unseen")
    is Some(pending) else {
    fail("unregistered-store commit did not materialize its conversation")
  }
  assert_eq(
    pending.workspace,
    Project(root=@interop.ChannelId::Local.test_resource("/work/unseen")),
  )
}

///|
/// A same-id row from another store is a different durable record: it must
/// not suppress the list reload that gives the committed record its own row.
test "a commit for an unlisted store refreshes past a same-id row" {
  let dispatch = test_dispatch()
  let listed = @interop.ChannelId::Local.test_project()
  let other = @interop.ChannelId::Local.test_resource("/other")
  let store = @interop.ChannelId::Local.test_resource("/other/.openseek")
  let model = test_model().with_dev(dev => {
    ..dev,
    projects: [listed, other],
    sessions: [
      {
        id: "desktop-shared",
        title: Some("listed copy"),
        workspace: listed,
        workspace_name: "work",
        updated_at_ms: None,
        model_settings: None,
        pull_requests: [],
      },
      {
        id: "desktop-listed-only",
        title: Some("listed chat"),
        workspace: listed,
        workspace_name: "work",
        updated_at_ms: None,
        model_settings: None,
        pull_requests: [],
      },
    ],
  })
  let (_, committed) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-shared",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("hi")]),
        submission_id: None,
      }),
      session_root=store,
    ),
    model,
  )
  assert_eq(committed.dev().sessions_request_generation, 1)
  // The store that is already listed asks for nothing: this exact record has
  // its row, and the conversation is new to the page either way.
  let (_, same_store) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-listed-only",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("hi")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    committed,
  )
  assert_eq(same_store.dev().sessions_request_generation, 1)
}

///|
/// The unseen-commit gate has the same hazard as the listing check: the page
/// holds one conversation per (channel, id), so a record in one project that
/// already consumed sequence one must not make another project store's first
/// commit look like old news.
test "a commit for an unlisted store refreshes past a same-id watermark" {
  let dispatch = test_dispatch()
  let listed = @interop.ChannelId::Local.test_project()
  let other = @interop.ChannelId::Local.test_resource("/other")
  let store = @interop.ChannelId::Local.test_resource("/other/.openseek")
  let model = test_model().with_dev(dev => {
    ..dev,
    projects: [listed, other],
    sessions: [
      {
        id: "desktop-shared",
        title: Some("listed copy"),
        workspace: listed,
        workspace_name: "work",
        updated_at_ms: None,
        model_settings: None,
        pull_requests: [],
      },
    ],
  })
  // The listed record consumes its own first commit, so the page now holds
  // that project's conversation at watermark one.
  let (_, first) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-shared",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("listed")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    model,
  )
  assert_eq(first.dev().sessions_request_generation, 0)
  guard first.find_conversation(@interop.ChannelId::Local, "desktop-shared")
    is Some(consumed) else {
    fail("listed commit did not materialize its conversation")
  }
  assert_eq(consumed.watermark, 1)
  // The other store's own first commit is a different durable record: it is
  // unlisted, and the listed watermark must not suppress its reload.
  let (_, committed) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-shared",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("other project")]),
        submission_id: None,
      }),
      session_root=store,
    ),
    first,
  )
  assert_eq(committed.dev().sessions_request_generation, 1)
}

///|
test "a background session list updates only its channel's same-id workspace" {
  let dispatch = test_dispatch()
  let remote : @interop.ChannelId = Remote("d-remote")
  let local_conv = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      "shared",
      @interop.ChannelId::Local.test_project(),
    ),
    workspace: Project(root=@interop.ChannelId::Local.test_resource("/local")),
  }
  let remote_conv = {
    ..empty_conversation(remote, "shared", remote.test_project()),
    workspace: Project(root=remote.test_resource("/remote-old")),
  }
  let model = {
    ..test_model(),
    devices: [
      { ..empty_device_state(@interop.ChannelId::Local), bridge: Connected, },
      { ..empty_device_state(remote), bridge: Connected, },
    ],
    active_session: "shared",
    conversations: [local_conv, remote_conv],
  }
  let (_, next) = update(
    dispatch,
    FromDevice(
      remote,
      SessionsLoaded(
        [
          {
            id: "shared",
            title: Some("remote"),
            workspace: remote.test_resource("/remote-new"),
            workspace_name: "remote-new",
            updated_at_ms: None,
            model_settings: None,
            pull_requests: [],
          },
        ],
        connection_generation=0,
        request_generation=0,
      ),
    ),
    model,
  )
  guard next.find_conversation(@interop.ChannelId::Local, "shared")
    is Some(local_conv) &&
    next.find_conversation(remote, "shared") is Some(remote_conv) else {
    fail("same-id conversations disappeared")
  }
  assert_true(
    local_conv.workspace is Project(root=workspace) &&
    workspace.path == "/local",
  )
  assert_true(
    remote_conv.workspace is Project(root=workspace) &&
    workspace.path == "/remote-new",
  )
}

///|
test "session list assigns a Started-first conversation to its durable workspace" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/work/started-first")
  let (_, started) = update_dev(
    dispatch,
    Started(
      run_id="foreign-run",
      session="desktop-started-first",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=Some(@interop.ChannelId::Local.test_store_root()),
      submission_id=None,
    ),
    test_model(),
  )
  guard started.find_conversation(
      @interop.ChannelId::Local,
      "desktop-started-first",
    )
    is Some(provisional) else {
    fail("Started did not materialize its conversation")
  }
  // The run's own store places it immediately; the listing that follows is
  // what moves it to the project the host groups it under.
  assert_eq(
    provisional.workspace,
    Project(root=@interop.ChannelId::Local.test_project()),
  )
  let (_, listed) = update(
    dispatch,
    sessions_loaded([
      {
        id: "desktop-started-first",
        title: Some("arrived before the list"),
        workspace,
        workspace_name: "started-first",
        updated_at_ms: None,
        model_settings: None,
        pull_requests: [],
      },
    ]),
    started,
  )
  guard listed.find_conversation(
      @interop.ChannelId::Local,
      "desktop-started-first",
    )
    is Some(reconciled) else {
    fail("listed conversation disappeared")
  }
  assert_eq(reconciled.workspace, Project(root=workspace))
  assert_true(
    encoded_start_workspace(reconciled) is Some("/work/started-first"),
  )
}

///|
test "Started places a foreign conversation from its host session root" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/C:/work/core")
  let model = test_model().with_dev(dev => { ..dev, projects: [workspace], })
  let (_, started) = update_dev(
    dispatch,
    Started(
      run_id="foreign-run",
      session="desktop-workspace-run",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=Some(
        @interop.ChannelId::Local.test_resource("/C:/work/core/.openseek"),
      ),
      submission_id=None,
    ),
    model,
  )
  guard started.find_conversation(
      @interop.ChannelId::Local,
      "desktop-workspace-run",
    )
    is Some(foreign) else {
    fail("Started did not materialize its conversation")
  }
  assert_eq(foreign.workspace, Project(root=workspace))
  inspect(started.active_session, content="desktop-test")
}

///|
test "sessions failure pops a toast without touching the transcript" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation(),
    messages: [
      { kind: User(content=Content([Text("hi")])), ts: None, sequence: None, },
    ],
  })
  let (_, next) = update_dev(
    dispatch,
    SessionsFailed(
      message="engine exploded",
      connection_generation=model.dev().connection_generation,
      request_generation=model.dev().sessions_request_generation,
    ),
    model,
  )
  inspect(next.notifications.length(), content="1")
  inspect(
    next.notifications[0].message.text(English),
    content="Session list unavailable: engine exploded",
  )
  inspect(next.active().messages.length(), content="1")
}

///|
test "open session is a no-op for the current session" {
  let dispatch = test_dispatch()
  let (_, next) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-test"),
    test_model(),
  )
  inspect(next.active_session, content="desktop-test")
  inspect(next.conversations.length(), content="1")
}

///|
test "the jobs panel opens a subagent's session like the sidebar does" {
  let dispatch = test_dispatch()
  let model = test_model()
  let (_, next) = update(
    dispatch,
    Jobs(OpenSession("desktop-test-sr-2")),
    model,
  )
  guard next.host_selection() is Some(selection) else {
    fail("expected the subagent's session to be selected")
  }
  inspect(selection.session, content="desktop-test-sr-2")
  assert_true(
    next.loading_conversation
    is Some({ channel: Local, session: "desktop-test-sr-2", }),
  )
}

///|
test "a sub-run child opens through its parent before the store lists it" {
  // The Workflows tab offers a click into a child the sidebar has not listed
  // yet (the inventory refreshes at connect, archive and unarchive, not when
  // a child appears mid-run). The child's session lives in its parent's
  // store, so the parent's placement is its own.
  let dispatch = test_dispatch()
  let model = test_model()
  assert_true(
    model.session_project(@interop.ChannelId::Local, "desktop-test-sr-2")
    is Some(_),
  )
  let (_, next) = update(dispatch, OpenSessionHere("desktop-test-sr-2"), model)
  // The click selects the child and starts its first load; the view switches
  // when the snapshot lands, as for any session opened from the sidebar.
  guard next.host_selection() is Some(selection) else {
    fail("expected the child to be selected")
  }
  inspect(selection.session, content="desktop-test-sr-2")
  assert_eq(selection.workspace, @interop.ChannelId::Local.test_project())
  assert_true(
    next.loading_conversation
    is Some({ channel: Local, session: "desktop-test-sr-2", }),
  )
  guard next.find_conversation(@interop.ChannelId::Local, "desktop-test-sr-2")
    is Some(child) else {
    fail("expected the child conversation to exist, loading")
  }
  assert_true(child.sync is Reloading(..))
  inspect(
    next.transcript_request_generation,
    content="\{model.transcript_request_generation + 1}",
  )
  // A child of a parent this page knows nothing about is still unplaceable.
  let (_, same) = update(dispatch, OpenSessionHere("elsewhere-sr-2"), model)
  inspect(same.active_session, content="desktop-test")
}

///|
test "open session keeps live state on screen while re-reading the store" {
  let dispatch = test_dispatch()
  let background = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      "desktop-bg",
      @interop.ChannelId::Local.test_project(),
    ),
    run: Open(run_id="r9", stage=Opened),
    messages: [
      {
        kind: User(content=Content([Text("background task")])),
        ts: None,
        sequence: None,
      },
    ],
    turn: {
      ..empty_conversation(
        @interop.ChannelId::Local,
        "desktop-bg",
        @interop.ChannelId::Local.test_project(),
      ).turn,
      live: {
        ..empty_conversation(
          @interop.ChannelId::Local,
          "desktop-bg",
          @interop.ChannelId::Local.test_project(),
        ).turn.live,
        response: Some("mid-stream"),
      },
    },
  }
  let model = running_model().replace_conversation(background)
  let (_, once) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-bg"),
    model,
  )
  let (_, twice) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-bg"),
    model,
  )
  inspect(once.active_session, content="desktop-bg")
  // The live state stays on screen; the store re-read happens behind it
  // (this client may have been absent for part of this conversation).
  assert_eq(once.active().turn.live.response, Some("mid-stream"))
  inspect(once.active().is_running(), content="true")
  assert_true(
    once.loading_conversation
    is Some({ channel: Local, session: "desktop-bg", }),
  )
  // The previous conversation is still running in the background.
  guard once.find_conversation(@interop.ChannelId::Local, "desktop-test")
    is Some(old) else {
    fail("expected the old conversation to survive")
  }
  inspect(old.is_running(), content="true")
  inspect(twice.active_session, content="desktop-bg")
}

///|
test "reconnect refresh is single-flight and preserves its commit buffer" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation(),
    messages: [
      { kind: User(content=Content([Text("kept")])), ts: None, sequence: None, },
    ],
    watermark: 1,
  })
  let (_, refreshing) = update_dev(dispatch, BridgeReady, model)
  guard refreshing.active().sync is Reloading(generation=1, attempt=1, ..) else {
    fail("expected the first reconnect refresh")
  }
  let (_, buffered) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=3,
      ts=None,
      item=@protocol.User({
        content: Content([Text("future")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    refreshing,
  )
  let (_, reconnected_again) = update_dev(dispatch, BridgeReady, buffered)
  guard reconnected_again.active().sync
    is Reloading(generation=1, attempt=1, buffered=commits, ..) else {
    fail("a second reconnect started another generation")
  }
  inspect(commits.length(), content="1")
  inspect(commits[0].sequence, content="3")
}

///|
test "BridgeReady clears every non-replayable stream and compaction phase" {
  let dispatch = test_dispatch()
  let active = {
    ..test_conversation(),
    controls: { ..test_conversation().controls, compaction: Queued, },
    turn: {
      ..test_conversation().turn,
      live: { ..test_conversation().turn.live, response: Some("old answer"), },
    },
  }
  let background = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      "desktop-bg",
      @interop.ChannelId::Local.test_project(),
    ),
    controls: {
      ..empty_conversation(
        @interop.ChannelId::Local,
        "desktop-bg",
        @interop.ChannelId::Local.test_project(),
      ).controls,
      compaction: Compacting,
    },
    turn: {
      ..empty_conversation(
        @interop.ChannelId::Local,
        "desktop-bg",
        @interop.ChannelId::Local.test_project(),
      ).turn,
      live: {
        ..empty_conversation(
          @interop.ChannelId::Local,
          "desktop-bg",
          @interop.ChannelId::Local.test_project(),
        ).turn.live,
        response: Some("background answer"),
      },
    },
  }
  let model = test_model()
    .replace_conversation(active)
    .replace_conversation(background)
  let (_, next) = update_dev(dispatch, BridgeReady, model)
  for conv in next.conversations {
    assert_eq(conv.turn.live.response, None)
    assert_true(conv.controls.compaction is NotCompacting)
  }
}

///|
test "BridgeReady clears focused host settings until the refetch lands" {
  let dispatch = test_dispatch()
  let model = {
    ..test_model()
    .with_host_endpoint(
      custom_api_url="https://old.example/chat",
      custom_key_saved=true,
      provider=Custom,
    )
    .with_host_settings(mirror => { ..mirror, saves: 1, }),
    setup_api_key: "old-key",
  }
  let (_, next) = update_dev(dispatch, BridgeReady, model)
  assert_false(next.host_settings_loaded())
  assert_true(next.host_settings_mirror() == HostSettingsMirror::loading())
  assert_true(next.api_provider() is Deepseek)
  inspect(next.setup_api_key, content="")
}

///|
/// A reconnect invalidates every path-based fact: the worktree mirror is
/// dropped, so this conversation's placement is unknown again and nothing may
/// keep addressing the root the dead connection confirmed. Both the watcher
/// and the file index must retire and stay retired until a fresh index is
/// built against a re-confirmed root.
test "a reconnect retires the file index watcher until placement returns" {
  let dispatch = test_dispatch()
  let model = test_model()
  let owner : @interop.ConversationKey = {
    channel: @interop.ChannelId::Local,
    session: "desktop-test",
  }
  let root = @interop.ChannelId::Local.test_project()
  let watched : @fileeditor.WatchedPaths = {
    owner,
    root,
    files: [],
    directories: [],
    recursive: true,
  }
  let panel = {
    ..model.file_panel,
    owner: Some(@interop.Host(owner)),
    placement: @fileeditor.PlacementLive(@interop.WorkspaceRoot(root~)),
    watching: Some(watched),
    watch_generation: 7,
  }
  let model = { ..model, file_panel: panel, }
  let file_emit = dispatch.map(msg => FileEditor(msg))
  let (_, loading) = @fileeditor.update(
    file_emit,
    @fileeditor.EnsureFileIndex,
    panel,
    file_ctx(model),
  )
  let (_, ready) = @fileeditor.update(
    file_emit,
    @fileeditor.FilesIndexed(
      owner=@interop.Host(owner),
      epoch=loading.request_epoch,
      files=[],
      truncated=false,
    ),
    loading,
    file_ctx(model),
  )
  let model = { ..model, file_panel: ready, }
  let (_, reconnected) = update_dev(dispatch, BridgeReady, model)
  // A reconnect drops the worktree mirror, so this conversation's placement
  // is unknown again. Both the watcher and the index retire rather than keep
  // addressing a root the new connection has not confirmed.
  assert_true(reconnected.file_panel.watching is None)
  assert_false(reconnected.file_panel.index is @fileeditor.IndexReady(..))
  // The registry answering does not by itself resurrect them: nothing is
  // watched again until a fresh index is built against the confirmed root.
  let (_, placed) = update_dev(
    dispatch,
    WorktreesLoaded(
      [],
      workspace=@interop.ChannelId::Local.test_project(),
      connection_generation=reconnected.dev().connection_generation,
      request_generation=reconnected.dev().worktrees_request_generation,
    ),
    reconnected,
  )
  assert_true(placed.file_panel.watching is None)
  assert_eq(placed.dev().worktrees.length(), 1)
}

///|
test "device focus retires the outgoing watcher and file index" {
  let dispatch = test_dispatch()
  let remote : @interop.ChannelId = Remote("remote-device")
  let model = test_model()
  let owner : @interop.ConversationKey = {
    channel: @interop.ChannelId::Local,
    session: "desktop-test",
  }
  let root = @interop.ChannelId::Local.test_project()
  let devices = model.devices.copy()
  devices.push({ ..empty_device_state(remote), bridge: Connected, })
  let conversations = model.conversations.copy()
  conversations.push(
    empty_conversation(remote, "remote-session", remote.test_project()),
  )
  let panel = {
    ..model.file_panel,
    owner: Some(@interop.Host(owner)),
    placement: @fileeditor.PlacementLive(@interop.WorkspaceRoot(root~)),
    watching: Some({ owner, root, files: [], directories: [], recursive: true, }),
    watch_generation: 7,
  }
  let model = { ..model, devices, conversations, file_panel: panel, }
  let (_, loading) = @fileeditor.update(
    dispatch.map(msg => FileEditor(msg)),
    @fileeditor.EnsureFileIndex,
    panel,
    file_ctx(model),
  )
  assert_true(loading.index is @fileeditor.IndexLoading(_))
  let (_, next) = update(dispatch, OpenSession(remote, "remote-session"), {
    ..model,
    file_panel: loading,
  })
  // The old Local HostConnection receives `fs.unwatch` before the common sync
  // replaces its owner. That sync also retires the in-flight Local index key;
  // the new remote conversation starts without either resource.
  assert_eq(next.focused, remote)
  assert_true(
    next.file_panel.owner
    is Some(@interop.Host({ channel: Remote("remote-device"), .. })),
  )
  assert_true(next.file_panel.watching is None)
  assert_eq(next.file_panel.watch_generation, 8)
  assert_true(next.file_panel.index is @fileeditor.IndexEmpty)
}

///|
test "BridgeReady resets only conversations owned by its channel" {
  let dispatch = test_dispatch()
  let background : @interop.ChannelId = Remote("d-bg")
  let local_conv = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      "shared",
      @interop.ChannelId::Local.test_project(),
    ),
    controls: {
      ..empty_conversation(
        @interop.ChannelId::Local,
        "shared",
        @interop.ChannelId::Local.test_project(),
      ).controls,
      compaction: Queued,
    },
    turn: {
      ..empty_conversation(
        @interop.ChannelId::Local,
        "shared",
        @interop.ChannelId::Local.test_project(),
      ).turn,
      live: {
        ..empty_conversation(
          @interop.ChannelId::Local,
          "shared",
          @interop.ChannelId::Local.test_project(),
        ).turn.live,
        response: Some("local answer"),
      },
    },
  }
  let remote = {
    ..empty_conversation(background, "shared", background.test_project()),
    controls: {
      ..empty_conversation(background, "shared", background.test_project()).controls,
      compaction: Compacting,
    },
    turn: {
      ..empty_conversation(background, "shared", background.test_project()).turn,
      live: {
        ..empty_conversation(background, "shared", background.test_project()).turn.live,
        response: Some("remote answer"),
      },
    },
  }
  let model = {
    ..test_model(),
    devices: [
      { ..empty_device_state(@interop.ChannelId::Local), bridge: Connected, },
      { ..empty_device_state(background), bridge: Connected, },
    ],
    active_session: "shared",
    conversations: [local_conv, remote],
  }
  let (_, next) = update(dispatch, FromDevice(background, BridgeReady), model)
  guard next.find_conversation(@interop.ChannelId::Local, "shared")
    is Some(kept) &&
    next.find_conversation(background, "shared") is Some(reset) else {
    fail("same-id conversations were not preserved")
  }
  assert_eq(kept.turn.live.response, Some("local answer"))
  assert_true(kept.controls.compaction is Queued)
  assert_eq(reset.turn.live.response, None)
  assert_true(reset.controls.compaction is NotCompacting)
}

///|
test "socket losses mark the bridge lost at the third consecutive drop" {
  let dispatch = test_dispatch()
  let channel : @interop.ChannelId = Remote("d1")
  let model = {
    ..initial_model(desktop=false),
    devices: [{ ..empty_device_state(channel), bridge: Connected, }],
    focused: channel,
  }
  let (_, one) = update(
    dispatch,
    FromDevice(channel, ChannelDown(websocket_epoch=0)),
    model,
  )
  let (_, due) = update(
    dispatch,
    FromDevice(channel, ReconnectDue(websocket_epoch=0, attempt=0)),
    one,
  )
  inspect(due.dev().reconnect_attempt, content="1")
  let (_, again) = update(
    dispatch,
    FromDevice(channel, ChannelDown(websocket_epoch=0)),
    model,
  )
  assert_true(
    one.bridge_state() is Connecting && again.bridge_state() is Connecting,
  )
  assert_eq(one.dev().reconnect_failures, again.dev().reconnect_failures)
  assert_eq(one.dev().reconnect_attempt, again.dev().reconnect_attempt)
  assert_true(model.bridge_state() is Connected)
  assert_eq(model.dev().reconnect_failures, 0)
  // Terminal retirement is covered by the terminal component's disconnect
  // test; the application state owns only the reconnect policy now.
  let (_, two) = update(
    dispatch,
    FromDevice(channel, ChannelDown(websocket_epoch=0)),
    due,
  )
  inspect(two.dev().reconnect_failures, content="2")
  assert_true(one.bridge_state() is Connecting)
  assert_true(two.bridge_state() is Connecting)
  let (_, three) = update(
    dispatch,
    FromDevice(channel, ChannelDown(websocket_epoch=0)),
    two,
  )
  assert_true(three.bridge_state() is BridgeLost(_))
  let (_, four) = update(
    dispatch,
    FromDevice(channel, ChannelDown(websocket_epoch=0)),
    three,
  )
  assert_true(four.bridge_state() is BridgeLost(_))
  assert_true(four.display_status() is Reconnecting)
}

///|
test "BridgeReady resets the reconnect failure count" {
  let dispatch = test_dispatch()
  let channel : @interop.ChannelId = Remote("d1")
  let model = {
    ..initial_model(desktop=false),
    devices: [
      {
        ..empty_device_state(channel),
        reconnect_failures: 2,
        bridge: BridgeLost("gone"),
      },
    ],
    focused: channel,
  }
  let (_, next) = update(dispatch, FromDevice(channel, BridgeReady), model)
  inspect(next.dev().reconnect_failures, content="0")
  assert_true(next.bridge_state() is Connected)
}

///|
test "late reconnect ticks cannot act on removed or re-added devices" {
  let dispatch = test_dispatch()
  let channel : @interop.ChannelId = Remote("gone")
  let model = test_model()
  let (_, next) = update(
    dispatch,
    FromDevice(channel, ReconnectDue(websocket_epoch=1, attempt=0)),
    model,
  )
  inspect(next.devices.length(), content="1")
  assert_true(next.device_state(channel) is None)
  // Reusing the relay id after sign-out is not reusing the connection. The
  // page-wide epoch survives account teardown and advances when the roster
  // adopts the same id again.
  let roster : Array[DeviceMeta] = [
    { id: "same", name: "Mac", hostname: None, online: true, },
  ]
  let console_model = {
    ..console_test_model(),
    console: empty_console_state(Some("same"), None),
  }
  let (_, signed) = update(
    dispatch,
    Console(MeLoaded(login="o", avatar="")),
    console_model,
  )
  let (_, first) = update(
    dispatch,
    Console(RosterLoaded(roster, generation=1)),
    signed,
  )
  let same : @interop.ChannelId = Remote("same")
  guard first.device_state(same) is Some(first_dev) else {
    fail("first device connection missing")
  }
  inspect(first_dev.websocket_epoch, content="1")
  let (_, out) = update(dispatch, Console(MeUnauthorized), first)
  let (_, signed_again) = update(
    dispatch,
    Console(MeLoaded(login="o", avatar="")),
    out,
  )
  let (_, current) = update(
    dispatch,
    Console(RosterLoaded(roster, generation=2)),
    signed_again,
  )
  guard current.device_state(same) is Some(current_dev) else {
    fail("re-added device connection missing")
  }
  inspect(current_dev.websocket_epoch, content="2")
  let (_, stale) = update(
    dispatch,
    FromDevice(same, ReconnectDue(websocket_epoch=1, attempt=0)),
    current,
  )
  assert_true(stale.devices == current.devices)
  inspect(stale.websocket_epoch, content="2")
}

///|
test "hidden browser pages pause offline reconnects until returning to foreground" {
  let scheduled : Array[Msg] = []
  let dispatch = @cmd.Emit(msg => {
    scheduled.push(msg)
    @cmd.none
  })
  let offline : @interop.ChannelId = Remote("d_offline")
  let online : @interop.ChannelId = Remote("d_online")
  let incompatible : @interop.ChannelId = Remote("d_mismatch")
  let model = {
    ..initial_model(desktop=false),
    devices: [
      { ..empty_device_state(offline), bridge: Connected, websocket_epoch: 1, },
      { ..empty_device_state(online), bridge: Connected, websocket_epoch: 2, },
      {
        ..empty_device_state(incompatible),
        bridge: HostIncompatible,
        websocket_epoch: 3,
      },
    ],
    focused: offline,
  }
  // A drop while already hidden defers reconnection instead of scheduling a timer.
  let (_, hidden) = update(dispatch, PageVisibilityChanged(hidden=true), model)
  let (_, hidden_again) = update(
    dispatch,
    PageVisibilityChanged(hidden=true),
    hidden,
  )
  assert_true(hidden == hidden_again)
  let (_, dropped_hidden) = update(
    dispatch,
    FromDevice(offline, ChannelDown(websocket_epoch=1)),
    hidden,
  )
  assert_eq(scheduled.length(), 0)
  guard dropped_hidden.device_state(offline) is Some(dev_paused) else {
    fail("offline device missing")
  }
  assert_eq(dev_paused.reconnect_failures, 1)
  assert_eq(dev_paused.reconnect_attempt, 0)
  assert_true(dev_paused.reconnect_paused)
  // Returning to the foreground resumes only the paused offline device once.
  let (_, resumed) = update(
    dispatch,
    PageVisibilityChanged(hidden=false),
    dropped_hidden,
  )
  let (_, resumed_again) = update(
    dispatch,
    PageVisibilityChanged(hidden=false),
    resumed,
  )
  assert_true(resumed == resumed_again)
  guard resumed.device_state(offline) is Some(dev_resumed) else {
    fail("offline device missing after resume")
  }
  assert_eq(dev_resumed.reconnect_attempt, 1)
  assert_false(dev_resumed.reconnect_paused)
  guard resumed.device_state(online) is Some(dev_online) else {
    fail("online device missing")
  }
  assert_eq(dev_online.reconnect_attempt, 0)
  guard resumed.device_state(incompatible) is Some(dev_incompatible) else {
    fail("incompatible device missing")
  }
  assert_eq(dev_incompatible.reconnect_attempt, 0)
  // A timer scheduled before hiding defers when it fires while hidden, and a
  // stale tick from the previous attempt is ignored after foreground resume.
  let (_, dropped_visible) = update(
    dispatch,
    FromDevice(offline, ChannelDown(websocket_epoch=1)),
    resumed,
  )
  assert_eq(scheduled.length(), 1)
  assert_true(
    scheduled[0]
    is FromDevice(
      Remote("d_offline"),
      ReconnectDue(websocket_epoch=1, attempt=1),
    ),
  )
  let (_, hidden_mid_backoff) = update(
    dispatch,
    PageVisibilityChanged(hidden=true),
    dropped_visible,
  )
  let (_, deferred) = update(
    dispatch,
    FromDevice(offline, ReconnectDue(websocket_epoch=1, attempt=1)),
    hidden_mid_backoff,
  )
  guard deferred.device_state(offline) is Some(dev_deferred) else {
    fail("deferred device missing")
  }
  assert_eq(dev_deferred.reconnect_attempt, 1)
  assert_true(dev_deferred.reconnect_paused)
  let (_, resumed_second) = update(
    dispatch,
    PageVisibilityChanged(hidden=false),
    deferred,
  )
  guard resumed_second.device_state(offline) is Some(dev_second) else {
    fail("resumed device missing")
  }
  assert_eq(dev_second.reconnect_attempt, 2)
  assert_false(dev_second.reconnect_paused)
  let (_, stale_tick) = update(
    dispatch,
    FromDevice(offline, ReconnectDue(websocket_epoch=1, attempt=1)),
    resumed_second,
  )
  assert_true(stale_tick.devices == resumed_second.devices)
}

///|
test "an explicit rejected fresh start does not force reconnect reloads" {
  let dispatch = test_dispatch()
  let conv = with_pending_prompt(
    { ..test_conversation(), run: Starting(submission_id="rejected-id"), },
    "rejected-id",
    "try this",
  )
  let (_, rejected) = update_dev(
    dispatch,
    StartRejected(
      session="desktop-test",
      submission_id="rejected-id",
      message="host refused",
    ),
    test_model().replace_conversation(conv),
  )
  inspect(rejected.active().pending_steers.length(), content="0")
  let (_, reconnected) = update_dev(dispatch, BridgeReady, rejected)
  assert_true(reconnected.active().sync is Synced)
  inspect(reconnected.transcript_request_generation, content="0")
}

///|
test "open session tracks the latest load and ignores stale replies" {
  let dispatch = test_dispatch()
  let (_, loading_a) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-a"),
    test_model().with_listed(["desktop-a", "desktop-b"]),
  )
  inspect(loading_a.active_session, content="desktop-test")
  assert_true(
    loading_a.loading_conversation
    is Some({ channel: Local, session: "desktop-a", }),
  )
  let (_, loading_b) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-b"),
    loading_a,
  )
  assert_true(
    loading_b.loading_conversation
    is Some({ channel: Local, session: "desktop-b", }),
  )
  let a_items : Array[@transcript.TranscriptItem] = [
    {
      kind: User(content=Content([Text("old selection")])),
      ts: None,
      sequence: None,
    },
  ]
  let (_, after_a) = update_dev(
    dispatch,
    SessionLoaded(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-a",
      items=a_items,
      watermark=0,
      generation=1,
    ),
    loading_b,
  )
  inspect(after_a.active_session, content="desktop-test")
  assert_true(
    after_a.loading_conversation
    is Some({ channel: Local, session: "desktop-b", }),
  )
  let b_items : Array[@transcript.TranscriptItem] = [
    {
      kind: User(content=Content([Text("latest selection")])),
      ts: None,
      sequence: None,
    },
  ]
  let (_, after_b) = update_dev(
    dispatch,
    SessionLoaded(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-b",
      items=b_items,
      watermark=0,
      generation=2,
    ),
    after_a,
  )
  inspect(after_b.active_session, content="desktop-b")
  assert_true(after_b.loading_conversation is None)
  assert_eq(after_b.active().messages[0].text(), Some("latest selection"))
}

///|
test "a restored session keeps the placement its listing named" {
  let dispatch = test_dispatch()
  let session = "desktop-restored"
  let (_, listed) = update(
    dispatch,
    sessions_loaded([
      {
        id: session,
        title: Some("restored"),
        workspace: @interop.ChannelId::Local.test_project(),
        workspace_name: "work",
        updated_at_ms: None,
        model_settings: None,
        pull_requests: [],
      },
    ]),
    test_model(),
  )
  let (_, loading) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, session),
    listed,
  )
  guard loading.find_conversation(@interop.ChannelId::Local, session)
    is Some(before) else {
    fail("conversation was not materialized for loading")
  }
  assert_true(
    loading.conversation_root(before) is Some(root) && root.path == "/work",
  )
  let (_, restored) = update_dev(
    dispatch,
    SessionLoaded(
      session~,
      items=[],
      watermark=0,
      goal=None,
      goal_markers=[],
      prediction=None,
      generation=1,
    ),
    loading,
  )
  assert_eq(restored.active_session, session)
  // Placement stays stable across transcript restoration: it follows the
  // project the listing named, not anything the transcript carries.
  assert_true(restored.active().workspace is Project(..))
  assert_true(
    restored.conversation_root(restored.active()) is Some(root) &&
    root.path == "/work",
  )
  assert_true(
    file_ctx(restored).placement is Some(placement) &&
    placement.checkout_root() is Some(root) &&
    root.path == "/work",
  )
}

///|
test "same-id session loads are fenced by channel owner" {
  let dispatch = test_dispatch()
  let remote : @interop.ChannelId = Remote("d-remote")
  let local_conv = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      "shared",
      @interop.ChannelId::Local.test_project(),
    ),
    messages: [
      {
        kind: User(content=Content([Text("local")])),
        ts: None,
        sequence: None,
      },
    ],
  }
  let remote_conv = {
    ..empty_conversation(remote, "shared", remote.test_project()),
    messages: [
      {
        kind: User(content=Content([Text("remote")])),
        ts: None,
        sequence: None,
      },
    ],
  }
  let model = {
    ..test_model(),
    devices: [
      { ..empty_device_state(@interop.ChannelId::Local), bridge: Connected, },
      { ..empty_device_state(remote), bridge: Connected, },
    ],
    active_session: "shared",
    conversations: [local_conv, remote_conv],
  }
  let (_, loading_remote) = update(
    dispatch,
    OpenSession(remote, "shared"),
    model,
  )
  let (_, loading_local) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "shared"),
    loading_remote,
  )
  assert_true(
    loading_local.loading_conversation
    is Some({ channel: Local, session: "shared", }),
  )
  let (_, remote_reply) = update(
    dispatch,
    FromDevice(
      remote,
      SessionLoaded(
        goal=None,
        goal_markers=[],
        prediction=None,
        session="shared",
        items=[
          {
            kind: Assistant(
              reasoning=None,
              prose=Some("remote loaded"),
              calls=[],
              replay=false,
              finished=false,
              end_sequence=None,
            ),
            ts: None,
            sequence: None,
          },
        ],
        watermark=1,
        generation=1,
      ),
    ),
    loading_local,
  )
  assert_true(remote_reply.focused is Local)
  assert_eq(remote_reply.active().messages[0].text(), Some("local"))
  assert_true(
    remote_reply.loading_conversation
    is Some({ channel: Local, session: "shared", }),
  )
  guard remote_reply.find_conversation(remote, "shared") is Some(loaded) else {
    fail("remote conversation disappeared")
  }
  assert_eq(loaded.messages[0].text(), Some("remote loaded"))
}

///|
test "reselecting a synced active session reloads idle external writes" {
  let dispatch = test_dispatch()
  let model = test_model().with_dev(dev => {
    ..dev,
    sessions: [
      {
        id: "desktop-test",
        title: Some(""),
        workspace: @interop.ChannelId::Local.test_project(),
        workspace_name: "",
        updated_at_ms: None,
        model_settings: None,
        pull_requests: [],
      },
    ],
  })
  let (_, reloading) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-test"),
    model,
  )
  assert_true(
    reloading.loading_conversation
    is Some({ channel: Local, session: "desktop-test", }),
  )
  guard reloading.active().sync is Reloading(generation=1, attempt=1, ..) else {
    fail("expected active reselect to catch up")
  }
  let (_, still_single_flight) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-test"),
    reloading,
  )
  inspect(still_single_flight.transcript_request_generation, content="1")
  guard still_single_flight.active().sync
    is Reloading(generation=1, attempt=1, ..) else {
    fail("active reselect duplicated an in-flight request")
  }
  let (_, loaded) = update_dev(
    dispatch,
    SessionLoaded(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[
        {
          kind: Assistant(
            reasoning=None,
            prose=Some("written elsewhere"),
            calls=[],
            replay=false,
            finished=false,
            end_sequence=None,
          ),
          ts: None,
          sequence: None,
        },
      ],
      watermark=1,
      generation=1,
    ),
    still_single_flight,
  )
  inspect(loaded.active().messages.length(), content="1")
  assert_eq(loaded.active().messages[0].text(), Some("written elsewhere"))
  inspect(loaded.active().watermark, content="1")
  assert_true(loaded.active().sync is Synced)
}

///|
test "returning to a fresh active chat does not load a missing session" {
  let dispatch = test_dispatch()
  let model = {
    ..test_model().replace_conversation({
      ..test_conversation(),
      task: "unsent draft",
    }),
    management_dialog: Some(Skills),
  }
  let (_, next) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-test"),
    model,
  )
  assert_true(next.screen is Chat)
  assert_true(next.loading_conversation is None)
  inspect(next.transcript_request_generation, content="0")
  assert_true(next.active().sync is Synced)
  inspect(next.active().task, content="unsent draft")
}

///|
test "pruning and reopening cannot reuse a transcript request token" {
  let dispatch = test_dispatch()
  let (_, opening) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-pruned"),
    test_model().with_listed(["desktop-pruned"]),
  )
  guard opening.find_conversation(@interop.ChannelId::Local, "desktop-pruned")
    is Some(first) &&
    first.sync is Reloading(generation=1, ..) else {
    fail("expected the original request")
  }
  let pruned = opening.activate(
    @interop.ChannelId::Local,
    "desktop-other",
    @interop.ChannelId::Local.test_project(),
  )
  assert_true(
    pruned.find_conversation(@interop.ChannelId::Local, "desktop-pruned")
    is None,
  )
  let (_, reopened) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-pruned"),
    pruned,
  )
  guard reopened.find_conversation(@interop.ChannelId::Local, "desktop-pruned")
    is Some(second) &&
    second.sync is Reloading(generation=2, ..) else {
    fail("reopened conversation reused its old request token")
  }
  let (_, stale) = update_dev(
    dispatch,
    SessionLoaded(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-pruned",
      items=[
        {
          kind: User(content=Content([Text("late old snapshot")])),
          ts: None,
          sequence: None,
        },
      ],
      watermark=9,
      generation=1,
    ),
    reopened,
  )
  assert_true(
    stale.loading_conversation
    is Some({ channel: Local, session: "desktop-pruned", }),
  )
  guard stale.find_conversation(@interop.ChannelId::Local, "desktop-pruned")
    is Some(current) &&
    current.sync is Reloading(generation=2, ..) else {
    fail("late reply changed the reopened conversation")
  }
  inspect(current.messages.length(), content="0")
  inspect(current.watermark, content="0")
  let (_, fresh) = update_dev(
    dispatch,
    SessionLoaded(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-pruned",
      items=[
        {
          kind: User(content=Content([Text("fresh snapshot")])),
          ts: None,
          sequence: None,
        },
      ],
      watermark=1,
      generation=2,
    ),
    stale,
  )
  inspect(fresh.active_session, content="desktop-pruned")
  assert_eq(fresh.active().messages[0].text(), Some("fresh snapshot"))
}

///|
test "archive removal and reopening cannot reuse a transcript request token" {
  let dispatch = test_dispatch()
  let (_, opening) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-archived"),
    test_model().with_listed(["desktop-archived"]),
  )
  let (_, archived) = update(
    dispatch,
    archived_loaded([archived_item("desktop-archived")]),
    opening,
  )
  assert_true(
    archived.find_conversation(@interop.ChannelId::Local, "desktop-archived")
    is Some(conv) &&
    conv.is_archived_read_only(),
  )
  let (_, restored) = update(dispatch, archived_loaded([]), archived)
  // Archiving pruned the live row; the list refresh that follows an
  // unarchive is what puts it back, and the row is what names its store.
  let (_, reopened) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-archived"),
    restored.with_listed(["desktop-archived"]),
  )
  guard reopened.find_conversation(
      @interop.ChannelId::Local,
      "desktop-archived",
    )
    is Some(current) &&
    current.sync is Reloading(generation=2, ..) else {
    fail("archive removal allowed a request token to be reused")
  }
  let (_, stale) = update_dev(
    dispatch,
    SessionLoaded(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-archived",
      items=[
        {
          kind: User(content=Content([Text("late archived snapshot")])),
          ts: None,
          sequence: None,
        },
      ],
      watermark=4,
      generation=1,
    ),
    reopened,
  )
  guard stale.find_conversation(@interop.ChannelId::Local, "desktop-archived")
    is Some(unchanged) &&
    unchanged.sync is Reloading(generation=2, ..) else {
    fail("late pre-archive reply changed the reopened conversation")
  }
  inspect(unchanged.messages.length(), content="0")
  inspect(unchanged.watermark, content="0")
}

///|
test "an abandoned session load retries silently" {
  let dispatch = test_dispatch()
  let (_, loading) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-a"),
    test_model().with_listed(["desktop-a"]),
  )
  let (_, abandoned) = update(dispatch, NewChat, loading)
  let (_, next) = update_dev(
    dispatch,
    SessionLoadFailed(
      session="desktop-a",
      message="failed to load session desktop-a",
      generation=1,
    ),
    abandoned,
  )
  assert_true(next.loading_conversation is None)
  inspect(next.active().messages.length(), content="0")
  inspect(next.notifications.length(), content="0")
}

///|
test "a foreground load preserves state through retries and reports exhaustion" {
  let dispatch = test_dispatch()
  let (_, loading) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-a"),
    test_model().with_listed(["desktop-a"]),
  )
  let failure = SessionLoadFailed(
    session="desktop-a",
    message="failed to load session desktop-a: no such file",
    generation=1,
  )
  let (_, retrying2) = update_dev(dispatch, failure, loading)
  assert_true(
    retrying2.loading_conversation
    is Some({ channel: Local, session: "desktop-a", }),
  )
  inspect(retrying2.notifications.length(), content="0")
  guard retrying2.find_conversation(@interop.ChannelId::Local, "desktop-a")
    is Some(conv2) &&
    conv2.sync is Reloading(attempt=2, ..) else {
    fail("expected the second foreground attempt")
  }
  let (_, retrying3) = update_dev(dispatch, failure, retrying2)
  guard retrying3.find_conversation(@interop.ChannelId::Local, "desktop-a")
    is Some(conv3) &&
    conv3.sync is Reloading(attempt=3, ..) else {
    fail("expected the third foreground attempt")
  }
  let (_, next) = update_dev(dispatch, failure, retrying3)
  assert_true(next.loading_conversation is None)
  inspect(next.notifications.length(), content="1")
  inspect(
    next.notifications[0].message.text(English),
    content="Transcript refresh failed repeatedly. New commits are buffered; reopen the conversation or wait for the next update to retry. (failed to load session desktop-a: no such file)",
  )
  guard next.find_conversation(@interop.ChannelId::Local, "desktop-a")
    is Some(failed) else {
    fail("expected the failed conversation")
  }
  assert_true(failed.sync is ReloadFailed(..))
  assert_true(
    next.notifications[0].message
    .text(English)
    .has_prefix(TranscriptRefreshFailedNotice),
  )
  // The conversation on screen keeps its transcript and status untouched.
  inspect(next.active().messages.length(), content="0")
  assert_true(next.display_status() is Ready)
}

///|
test "a host action failure pops a toast" {
  let dispatch = test_dispatch()
  let (_, next) = update(
    dispatch,
    HostActionFailed("open path failed: no opener"),
    test_model(),
  )
  inspect(next.notifications.length(), content="1")
  inspect(
    next.notifications[0].message.text(English),
    content="open path failed: no opener",
  )
}

///|
test "a file-link host failure is visible only for the latest navigation" {
  let dispatch = test_dispatch()
  let model = test_model()
  let owner : @interop.ConversationKey = {
    channel: model.focused,
    session: model.active().session_id,
  }
  let newer = model.begin_editor_navigation()
  let (_, stale) = update(
    dispatch,
    OpenPathResolved(FileOpenContext::new(owner, 0), Refused("old path failed")),
    newer,
  )
  inspect(stale.notifications.length(), content="0")
  let (_, current) = update(
    dispatch,
    OpenPathResolved(
      FileOpenContext::new(owner, 1),
      Refused("current path failed"),
    ),
    newer,
  )
  inspect(current.notifications.length(), content="1")
  inspect(
    current.notifications[0].message.text(English),
    content="current path failed",
  )
}

///|
test "a Codex file-link failure is fenced by the selected Codex task" {
  let dispatch = test_dispatch()
  let codex = @codex.State::from_thread_snapshot({
    "thread": {
      "id": "codex-thread-1",
      "preview": "Open a file",
      "cwd": "/work/codex-project",
      "turns": [],
    },
  })
  let model = { ..test_model(), codex, screen: Codex, }.begin_editor_navigation()
  let hidden_openseek : @interop.ConversationKey = {
    channel: model.focused,
    session: model.active().session_id,
  }
  let codex_owner : @interop.ConversationKey = {
    channel: model.focused,
    session: "codex-thread-1",
  }
  let (_, hidden) = update(
    dispatch,
    OpenPathResolved(
      FileOpenContext::new(hidden_openseek, 1),
      Refused("hidden OpenSeek failure"),
    ),
    model,
  )
  inspect(hidden.notifications.length(), content="0")
  let message = OpenPathResolved(
    FileOpenContext::new(codex_owner, 1),
    Refused("Codex path failed"),
  )
  let (_, first) = update(dispatch, message, model)
  let (_, second) = update(dispatch, message, model)
  inspect(first.notifications.length(), content="1")
  inspect(
    first.notifications[0].message.text(English),
    content="Codex path failed",
  )
  assert_true(first.notifications == second.notifications)
  assert_eq(first.notification_seq, second.notification_seq)
}

///|
test "opening an external link is a pure model transition" {
  let dispatch = test_dispatch()
  let base = test_model()
  let (_, first) = update(
    dispatch,
    ExternalLinkClicked("https://example.com/docs"),
    base,
  )
  let (_, second) = update(
    dispatch,
    ExternalLinkClicked("https://example.com/docs"),
    base,
  )
  inspect(first.active_session, content="desktop-test")
  inspect(second.active_session, content="desktop-test")
  inspect(first.notifications.length(), content="0")
  inspect(second.notifications.length(), content="0")
}

///|
test "run semantic errors never duplicate their terminal commit" {
  let dispatch = test_dispatch()
  let semantic = Error(
    run_id=Some("r7"),
    message="engine error",
    diagnostics=None,
    exit_code=None,
  )
  let terminal = SessionCommitted(
    session="desktop-test",
    sequence=1,
    ts=None,
    item=@protocol.Terminal(@protocol.Failed("engine error")),
    session_root=@interop.ChannelId::Local.test_store_root(),
  )
  let (_, semantic_first) = update_dev(dispatch, semantic, running_model())
  let (_, committed_after) = update_dev(dispatch, terminal, semantic_first)
  inspect(committed_after.active().messages.length(), content="1")
  let (_, committed_first) = update_dev(dispatch, terminal, running_model())
  let (_, semantic_after) = update_dev(dispatch, semantic, committed_first)
  inspect(semantic_after.active().messages.length(), content="1")
}

///|
test "a process-exit error reports its host diagnostics as a toast" {
  let dispatch = test_dispatch()
  let (_, next) = update_dev(
    dispatch,
    Error(
      run_id=Some("r7"),
      message="engine process exited",
      diagnostics=Some("fatal stderr"),
      exit_code=Some(9),
    ),
    running_model(),
  )
  // The record will never carry this text, so the transcript is the wrong
  // place for it: no durable event can ever say where it belongs.
  inspect(next.notifications.length(), content="1")
  assert_true(
    next.notifications[0].message.text(English).contains("fatal stderr"),
  )
}

///|
test "agent error decoder preserves exit codes and normalizes missing messages" {
  guard error_msg({
      run_id: Some("r7"),
      message: Some("exited"),
      exit_code: Some(9),
      diagnostics: None,
    })
    is Some(Error(exit_code=Some(9), ..)) else {
    fail("expected the exit code")
  }
  guard error_msg({
      run_id: None,
      message: None,
      exit_code: None,
      diagnostics: None,
    })
    is Some(Error(message="error", ..)) else {
    fail("expected the generic error label")
  }
}

///|
test "session loaded swaps the active conversation onto the stored session" {
  let dispatch = test_dispatch()
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      messages: [
        {
          kind: User(content=Content([Text("old chat")])),
          ts: None,
          sequence: None,
        },
      ],
      turn: {
        ..test_conversation().turn,
        usage_tokens: 42,
        live: { ..test_conversation().turn.live, response: Some("leftover"), },
      },
    })
    // The stored session is opened from its sidebar row, which is what
    // names the store it is read from.
    .with_dev(dev => {
      ..dev,
      sessions: [
        {
          id: "desktop-stored",
          title: Some("stored"),
          workspace: @interop.ChannelId::Local.test_project(),
          workspace_name: "work",
          updated_at_ms: None,
          model_settings: None,
          pull_requests: [],
        },
      ],
    })
  let (_, loading) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-stored"),
    model,
  )
  let items : Array[@transcript.TranscriptItem] = [
    {
      kind: User(content=Content([Text("stored question")])),
      ts: None,
      sequence: None,
    },
    {
      kind: Assistant(
        reasoning=None,
        prose=Some("stored answer"),
        calls=[],
        replay=false,
        finished=false,
        end_sequence=None,
      ),
      ts: None,
      sequence: None,
    },
  ]
  let (_, once) = update_dev(
    dispatch,
    SessionLoaded(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-stored",
      items~,
      watermark=0,
      generation=1,
    ),
    loading,
  )
  let (_, twice) = update_dev(
    dispatch,
    SessionLoaded(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-stored",
      items~,
      watermark=0,
      generation=1,
    ),
    loading,
  )
  inspect(once.active_session, content="desktop-stored")
  inspect(once.active().messages.length(), content="2")
  assert_eq(once.active().messages[0].text(), Some("stored question"))
  assert_eq(once.active().turn.live.response, None)
  inspect(once.active().turn.usage_tokens, content="0")
  assert_eq(
    once.active().workspace,
    Project(root=@interop.ChannelId::Local.test_project()),
  )
  assert_true(once.display_status() is Ready)
  inspect(twice.active().messages.length(), content="2")
}

///|
test "session loaded adopts the store transcript and keeps live run state" {
  let dispatch = test_dispatch()
  let model = running_model().with_listed(["desktop-stored"])
  let items : Array[@transcript.TranscriptItem] = [
    { kind: User(content=Content([Text("stored")])), ts: None, sequence: None, },
  ]
  // The active conversation runs; loading some other stored session is fine.
  let (_, loading_other) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-stored"),
    model,
  )
  let (_, other) = update_dev(
    dispatch,
    SessionLoaded(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-stored",
      items~,
      watermark=0,
      generation=1,
    ),
    loading_other,
  )
  inspect(other.active_session, content="desktop-stored")
  guard other.find_conversation(@interop.ChannelId::Local, "desktop-test")
    is Some(live) else {
    fail("expected the running conversation to survive")
  }
  inspect(live.is_running(), content="true")
  // A load reply for the running conversation itself adopts the store's
  // transcript — the source of truth for completed items — while the live
  // run state (phase, streaming buffers) rides across untouched.
  let streaming = running_model().replace_conversation({
    ..running_conversation(),
    turn: {
      ..running_conversation().turn,
      live: { ..running_conversation().turn.live, response: Some("mid-step"), },
    },
  })
  let loading_same = {
    ..streaming.replace_conversation({
      ..streaming.active(),
      sync: test_reloading([]),
    }),
    loading_conversation: Some({ channel: Local, session: "desktop-test", }),
  }
  let (_, same) = update_dev(
    dispatch,
    SessionLoaded(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items~,
      watermark=0,
      generation=1,
    ),
    loading_same,
  )
  inspect(same.active().messages.length(), content="1")
  assert_eq(same.active().messages[0].text(), Some("stored"))
  inspect(same.active().is_running(), content="true")
  assert_eq(same.active().turn.live.response, Some("mid-step"))
}

///|
test "started routes by session without restating its placement" {
  let dispatch = test_dispatch()
  let (_, next) = update_dev(
    dispatch,
    Started(
      run_id="r7",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=None,
    ),
    test_model(),
  )
  // A rootless Started names no store, so it must not restate placement: the
  // conversation keeps the project it already had.
  assert_true(next.active().workspace is Project(..))
  assert_true(
    next.conversation_root(next.active()) is Some(root) && root.path == "/work",
  )
  inspect(next.active().is_running(), content="true")
  guard next.active().run is Open(run_id="r7", ..) else {
    fail("expected the run id to be recorded")
  }
  // A run this client did not send: the store gained its prompt, so the
  // on-screen conversation re-reads it in the background, buffering commits
  // until the snapshot lands. The user-load marker stays free.
  assert_true(next.active().sync is Reloading(..))
  assert_true(next.loading_conversation is None)
}

///|
test "started decoder preserves optional placement and submission id" {
  guard started_msg(@interop.ChannelId::Local, {
      run_id: "r7",
      submission_id: Some("submission-7"),
      engine: None,
      model: Some("deepseek-v4-pro"),
      max_steps: Some(1000),
      session: "desktop-test",
      session_root: Some("/work/core/.openseek"),
    })
    is Some(Started(session_root~, submission_id~, ..)) else {
    fail("placement or submission id was lost while decoding Started")
  }
  assert_true(
    session_root is Some(resource) && resource.path == "/work/core/.openseek",
  )
  assert_eq(submission_id, Some("submission-7"))
}

///|
test "host path decoders reject relative placement and diagnostic paths" {
  let payload : @protocol.StartedPayload = {
    run_id: "r7",
    submission_id: None,
    engine: None,
    model: Some("deepseek-v4-pro"),
    max_steps: Some(1000),
    session: "desktop-test",
    session_root: Some("relative/session-root"),
  }
  assert_true(started_msg(@interop.ChannelId::Local, payload) is None)
  assert_true(
    RecoveredRun::from_started(@interop.ChannelId::Local, payload) is None,
  )
  assert_true(
    diagnostics_msg(@interop.ChannelId::Local, {
      root: "relative/workspace",
      path: "relative/file.mbt",
      diagnostics: [],
    })
    is None,
  )
}

///|
test "started for an unknown session materializes its conversation" {
  let dispatch = test_dispatch()
  let (_, next) = update_dev(
    dispatch,
    Started(
      run_id="r7",
      session="desktop-ghost",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=Some(@interop.ChannelId::Local.test_store_root()),
      submission_id=None,
    ),
    test_model(),
  )
  // Another client's run is now trackable here: cancellable, steerable,
  // and its events route to a real conversation.
  guard next.find_conversation(@interop.ChannelId::Local, "desktop-ghost")
    is Some(ghost) else {
    fail("expected the foreign run's conversation to materialize")
  }
  inspect(ghost.is_running(), content="true")
  guard ghost.run is Open(run_id="r7", ..) else {
    fail("expected the run id to be recorded")
  }
  // No bubble is synthesized from the pushed task — the durable transcript's
  // only sources are snapshots and commits, and the prompt's own commit (or
  // the read when this conversation is opened) brings it.
  inspect(ghost.messages.length(), content="0")
  // Focus stays where the user is.
  inspect(next.active_session, content="desktop-test")
  inspect(next.active().is_running(), content="false")
  // A run whose store this page cannot place has no directory to work in
  // and no store to read from, so there is nothing to materialize.
  let (_, rootless) = update_dev(
    dispatch,
    Started(
      run_id="r8",
      session="desktop-rootless",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=None,
    ),
    test_model(),
  )
  assert_true(
    rootless.find_conversation(@interop.ChannelId::Local, "desktop-rootless")
    is None,
  )
}

///|
/// Started is where a foreign conversation gets its placement, and it
/// precedes the first commit — so on a fresh connection, whose projects
/// registry is still in flight, the run's own store root has to name the
/// project. Otherwise terminal and file operations would have nowhere to
/// point until the session list lands.
test "started places a conversation before the registry arrives" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/work/foreign")
  let store = @interop.ChannelId::Local.test_resource("/work/foreign/.openseek")
  fn start(model, session, session_root) {
    let (_, next) = update_dev(
      dispatch,
      Started(
        run_id="r9",
        session~,
        model=Deepseek(V4Pro),
        max_steps=1000,
        session_root~,
        submission_id=None,
      ),
      model,
    )
    next
  }

  // The registry is empty: the store layout is the only evidence, and it
  // names the project.
  let unregistered = start(test_model(), "desktop-foreign", Some(store))
  guard unregistered.find_conversation(
      @interop.ChannelId::Local,
      "desktop-foreign",
    )
    is Some(placed) else {
    fail("expected the foreign run's conversation to materialize")
  }
  assert_eq(placed.workspace, Project(root=workspace))
  // A registered project resolves the same way it always did.
  let registered = start(
    test_model().with_dev(dev => { ..dev, projects: [workspace], }),
    "desktop-registered",
    Some(store),
  )
  guard registered.find_conversation(
      @interop.ChannelId::Local,
      "desktop-registered",
    )
    is Some(known) else {
    fail("expected the registered run's conversation to materialize")
  }
  assert_eq(known.workspace, Project(root=workspace))
}

///|
test "a run boundary discards the previous turn's live state whole" {
  let dispatch = test_dispatch()
  let lane : @subrun.Lane = {
    id: "sub-1",
    kind: "task",
    label: "sub-run",
    steps: 2,
    activity: "running",
    run: Some("r-old"),
  }
  let conv = {
    ..running_conversation(),
    run: Open(run_id="r-old", stage=AtStep(Some(3))),
    turn: {
      live: { response: Some("old answer fragment"), reasoning: None, },
      retrying: None,
      reasoning_frontier: 0,
      subruns: [lane],
      usage_tokens: 4200,
    },
  }
  let (_, next) = update_dev(
    dispatch,
    Started(
      run_id="r-new",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=None,
    ),
    running_model().replace_conversation(conv),
  )
  // Nothing the previous turn accumulated belongs to this one, and none of it
  // has to be cleared field by field to stay out.
  guard next.active().run is Open(run_id="r-new", ..) else {
    fail("expected the new run to replace the old id")
  }
  assert_eq(next.active().turn.live.response, None)
  inspect(next.active().turn.subruns.length(), content="0")
  inspect(next.active().turn.usage_tokens, content="0")
}

///|
test "a distinct started id replaces a stale open run as foreign" {
  let dispatch = test_dispatch()
  let conv = with_pending_steers(
    {
      ..running_conversation(),
      run: Open(run_id="r-old", stage=AtStep(Some(3))),
      turn: {
        ..running_conversation().turn,
        live: {
          ..running_conversation().turn.live,
          response: Some("old answer fragment"),
        },
      },
      run_started_ms: Some(1_000.0),
    },
    ["old steer"],
    run_id="r-old",
  )
  let model = running_model().replace_conversation(conv)
  let (_, next) = update_dev(
    dispatch,
    Started(
      run_id="r-new",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=None,
    ),
    model,
  )
  guard next.active().run is Open(run_id="r-new", stage=Opened) else {
    fail("expected the new run to replace the stale id")
  }
  assert_eq(next.active().turn.live.response, None)
  inspect(next.active().pending_steers.length(), content="0")
  // The replaced run took its pending input with it and left no placeholder:
  // what the turn actually recorded is in the transcript.
  guard next.active().sync is Reloading(generation=1, attempt=1, ..) else {
    fail("a foreign replacement did not refresh the transcript")
  }
  // The replaced run's start belonged to the run that just lost the seat.
  // Carrying it over would age the new run from a moment it never had.
  assert_eq(next.active().run_started_ms, None)
}

///|
test "a repeated started id is idempotent" {
  let dispatch = test_dispatch()
  let conv = with_pending_steers(
    {
      ..running_conversation(),
      run: Open(run_id="r7", stage=AtStep(Some(4))),
      turn: {
        ..running_conversation().turn,
        live: {
          ..running_conversation().turn.live,
          response: Some("current fragment"),
        },
      },
    },
    ["current steer"],
  )
  let model = running_model().replace_conversation(conv)
  let (_, next) = update_dev(
    dispatch,
    Started(
      run_id="r7",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=None,
    ),
    model,
  )
  guard next.active().run is Open(run_id="r7", stage=AtStep(Some(4))) else {
    fail("a repeated start reset the live run stage")
  }
  assert_eq(next.active().turn.live.response, Some("current fragment"))
  inspect(next.active().pending_steers.length(), content="1")
  assert_eq(next.active().pending_steers[0].content, "current steer")
  inspect(next.transcript_request_generation, content="0")
  assert_true(next.active().sync is Synced)
}

///|
test "a start failure cannot close a run opened by a winning push" {
  let dispatch = test_dispatch()
  let starting_conv = with_pending_prompt(
    { ..test_conversation(), run: Starting(submission_id="mine"), },
    "mine",
    "my competing prompt",
  )
  let starting = test_model().replace_conversation(starting_conv)
  let (_, opened) = update_dev(
    dispatch,
    Started(
      run_id="r-foreign",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=Some("theirs"),
    ),
    starting,
  )
  let opened = opened.replace_conversation(
    with_pending_steers(
      {
        ..opened.active(),
        turn: {
          ..opened.active().turn,
          live: {
            ..opened.active().turn.live,
            response: Some("foreign fragment"),
          },
        },
      },
      ["steer for foreign run"],
      run_id="r-foreign",
    ),
  )
  let (_, failed) = update_dev(
    dispatch,
    StartRejected(
      session="desktop-test",
      submission_id="mine",
      message="start was rejected",
    ),
    opened,
  )
  guard failed.active().run is Open(run_id="r-foreign", stage=Opened) else {
    fail("the local failure closed the already-open run")
  }
  assert_eq(failed.active().turn.live.response, Some("foreign fragment"))
  inspect(failed.active().pending_steers.length(), content="1")
  inspect(
    failed.active().pending_steers[0].content,
    content="steer for foreign run",
  )
  inspect(failed.active().task, content="my competing prompt")
  inspect(failed.notifications.length(), content="1")
  inspect(
    failed.notifications[0].message.text(English),
    content="start was rejected",
  )
  guard failed.active().sync is Reloading(generation=1, ..) else {
    fail("the raced start failure did not catch up the transcript")
  }
}

///|
test "a start failure closes only a still-starting run" {
  let dispatch = test_dispatch()
  let conv = with_pending_prompt(
    {
      ..test_conversation(),
      run: Starting(submission_id="prompt-id"),
      turn: {
        ..test_conversation().turn,
        live: { ..test_conversation().turn.live, response: Some("partial"), },
      },
    },
    "prompt-id",
    "prompt",
  )
  let model = test_model().replace_conversation(conv)
  let (_, failed) = update_dev(
    dispatch,
    StartRejected(
      session="desktop-test",
      submission_id="prompt-id",
      message="start failed",
    ),
    model,
  )
  assert_true(failed.active().run is NoRun(ended=Some(RunFailed)))
  assert_eq(failed.active().turn.live.response, None)
  inspect(failed.notifications.length(), content="1")
  inspect(failed.active().task, content="prompt")
  inspect(failed.transcript_request_generation, content="0")
}

///|
test "a matching Started establishes the run after an undelivered response" {
  let dispatch = test_dispatch()
  let conv = with_pending_prompt(
    { ..test_conversation(), run: Starting(submission_id="prompt-id"), },
    "prompt-id",
    "accepted prompt",
  )
  let (_, failed) = update_dev(
    dispatch,
    StartUndelivered(
      session="desktop-test",
      submission_id="prompt-id",
      message="connection lost",
    ),
    test_model().replace_conversation(conv),
  )
  let (_, started) = update_dev(
    dispatch,
    Started(
      run_id="r-recovered",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=Some("prompt-id"),
    ),
    failed,
  )
  // The lost response ended the entry and left no notice behind; a Started
  // that arrives anyway is still the run's exact identity.
  assert_true(started.active().run is Open(run_id="r-recovered", ..))
  inspect(started.active().pending_steers.length(), content="0")
}

///|
test "an accepted start response opens the run without Started" {
  let dispatch = test_dispatch()
  let conv = with_pending_prompt(
    { ..test_conversation(), run: Starting(submission_id="prompt-id"), },
    "prompt-id",
    "prompt",
  )
  let (_, responded) = update_dev(
    dispatch,
    StartResponded(
      session="desktop-test",
      submission_id="prompt-id",
      run_id="r-response",
      status="accepted",
      exit_code=0,
    ),
    test_model().replace_conversation(conv),
  )
  assert_true(responded.active().run is Open(run_id="r-response", ..))
  assert_true(responded.active().last_run_id is Some("r-response"))
  // The reply is the entry's last consumer: a prompt is sent once.
  inspect(responded.active().pending_steers.length(), content="0")
  assert_true(responded.active().sync is Reloading(generation=1, ..))
  let (_, started) = update_dev(
    dispatch,
    Started(
      run_id="r-response",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=Some("prompt-id"),
    ),
    responded,
  )
  // The delayed Started is idempotent with the response-first recovery: it
  // neither drops nor queues a second generation.
  assert_true(started.active().sync is Reloading(generation=1, ..))
  let (_, loaded) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[
        {
          kind: User(content=Content([Text("external prompt")])),
          ts: None,
          sequence: None,
        },
        {
          kind: Assistant(
            reasoning=None,
            prose=Some("external answer"),
            calls=[],
            replay=false,
            finished=false,
            end_sequence=None,
          ),
          ts: None,
          sequence: None,
        },
        {
          kind: User(content=Content([Text("prompt")])),
          ts: None,
          sequence: None,
        },
      ],
      watermark=4,
      generation=1,
    ),
    started,
  )
  assert_true(loaded.active().sync is Synced)
  inspect(loaded.active().pending_steers.length(), content="0")
}

///|
test "an old-host Started without an id is settled by the exact start response" {
  let dispatch = test_dispatch()
  let conv = with_pending_prompt(
    { ..test_conversation(), run: Starting(submission_id="prompt-id"), },
    "prompt-id",
    "prompt",
  )
  let (_, started) = update_dev(
    dispatch,
    Started(
      run_id="r-old-host",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=None,
    ),
    test_model().replace_conversation(conv),
  )
  assert_true(started.active().run is Open(run_id="r-old-host", ..))
  assert_true(started.active().pending_prompt is Some(_))
  let (_, responded) = update_dev(
    dispatch,
    StartResponded(
      session="desktop-test",
      submission_id="prompt-id",
      run_id="r-old-host",
      status="accepted",
      exit_code=0,
    ),
    started,
  )
  // The id-less Started could not settle the entry; the exact response can.
  assert_true(responded.active().run is Open(run_id="r-old-host", ..))
  inspect(responded.active().pending_steers.length(), content="0")
}

///|
test "a late accepted response settles run A without replacing open run B" {
  let dispatch = test_dispatch()
  guard second_run_started_before_first_response() is Some(result) else {
    fail("expected the second prompt to be starting")
  }
  let (second_started, second_submission) = result
  let (_, responded) = update_dev(
    dispatch,
    StartResponded(
      session="desktop-test",
      submission_id="first-start",
      run_id="r-first",
      status="accepted",
      exit_code=0,
    ),
    second_started,
  )
  assert_true(responded.active().run is Open(run_id="r-second", ..))
  assert_true(responded.active().last_run_id is Some("r-second"))
  guard responded.active().pending_prompt is Some(still_pending) else {
    fail("the late reply consumed the newer submission")
  }
  inspect(still_pending.submission_id, content=second_submission)
}

///|
test "a late failed response for durable run A cannot disturb open run B" {
  let dispatch = test_dispatch()
  guard second_run_started_before_first_response() is Some(result) else {
    fail("expected the second prompt to be starting")
  }
  let (second_started, second_submission) = result
  let (_, responded) = update_dev(
    dispatch,
    StartResponded(
      session="desktop-test",
      submission_id="first-start",
      run_id="r-first",
      status="failed",
      exit_code=1,
    ),
    second_started,
  )
  assert_true(responded.active().run is Open(run_id="r-second", ..))
  assert_true(responded.active().last_run_id is Some("r-second"))
  guard responded.active().pending_prompt is Some(still_pending) else {
    fail("the late reply consumed the newer submission")
  }
  inspect(still_pending.submission_id, content=second_submission)
}

///|
test "runs settled closes runs the host no longer has, sparing live and starting ones" {
  let dispatch = test_dispatch()
  // A run that ended while this client was away: its terminal event is
  // gone for good, so only the `agent.runs` reply can close it.
  let stale = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      "desktop-stale",
      @interop.ChannelId::Local.test_project(),
    ),
    run: Open(run_id="r9", stage=AtStep(Some(4))),
    turn: {
      ..empty_conversation(
        @interop.ChannelId::Local,
        "desktop-stale",
        @interop.ChannelId::Local.test_project(),
      ).turn,
      live: {
        ..empty_conversation(
          @interop.ChannelId::Local,
          "desktop-stale",
          @interop.ChannelId::Local.test_project(),
        ).turn.live,
        response: Some("mid-step"),
      },
    },
  }
  // A send still in flight has no run id yet; its own `started` (or
  // failure) is coming and must be the one to settle it.
  let starting = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      "desktop-starting",
      @interop.ChannelId::Local.test_project(),
    ),
    run: Starting(submission_id="pending-start"),
  }
  let model = running_model()
    .replace_conversation(stale)
    .replace_conversation(starting)
  let (_, next) = update_dev(
    dispatch,
    RunsSettled(live=["r7"], frontier=[
      {
        session: "desktop-test",
        state: SnapshotOpen(run_id="r7"),
        initial_ids: [],
      },
      {
        session: "desktop-stale",
        state: SnapshotOpen(run_id="r9"),
        initial_ids: [],
      },
    ]),
    model,
  )
  // Run 7 is still in flight on the host: untouched.
  inspect(next.active().is_running(), content="true")
  guard next.find_conversation(@interop.ChannelId::Local, "desktop-stale")
    is Some(settled) else {
    fail("expected the stale conversation")
  }
  inspect(settled.is_running(), content="false")
  assert_eq(settled.turn.live.response, None)
  guard settled.run is NoRun(ended=None) else {
    fail("expected the stale run to settle without a verdict")
  }
  guard next.find_conversation(@interop.ChannelId::Local, "desktop-starting")
    is Some(sending) else {
    fail("expected the starting conversation")
  }
  assert_true(sending.run is Starting(..))
}

///|
test "reconnect runs snapshot settles only its captured Starting submission" {
  let dispatch = test_dispatch()
  let conv = with_pending_prompt(
    { ..test_conversation(), run: Starting(submission_id="pre-gap-start"), },
    "pre-gap-start",
    "maybe accepted",
  )
  let (_, bridged) = update_dev(
    dispatch,
    BridgeReady,
    test_model().replace_conversation(conv),
  )
  // The gap ended the entry: no receipt can cross it.
  inspect(bridged.active().pending_steers.length(), content="0")
  let (_, settled) = update_dev(
    dispatch,
    RunsSettled(
      live=[],
      frontier=bridged.run_snapshot_frontier(@interop.ChannelId::Local),
    ),
    bridged,
  )
  assert_true(settled.active().run is NoRun(ended=None))
}

///|
test "reconnect recovers a Finished notification dropped behind a slow page" {
  let dispatch = test_dispatch()
  // The host has already finished r7, but this page missed that one live
  // notification and still presents the run as open.
  let (_, bridged) = update_dev(dispatch, BridgeReady, running_model())
  let frontier = bridged.run_snapshot_frontier(@interop.ChannelId::Local)
  let (_, recovered) = update_dev(
    dispatch,
    RunsLoaded(
      approval_generation=0,
      runs=[],
      settled=[
        {
          run_id: "r7",
          session: "desktop-test",
          submission_id: None,
          status: "finished",
        },
      ],
      approvals=[],
      live=[],
      frontier~,
      connection_generation=bridged.dev().connection_generation,
    ),
    bridged,
  )
  assert_true(
    recovered.active().run is NoRun(ended=Some(RunFinished(Completed))),
  )
  assert_true(recovered.active().last_run_id is Some("r7"))
}

///|
test "an old empty runs snapshot cannot close a start sent after reconnect" {
  let dispatch = test_dispatch()
  let (_, bridged) = update_dev(dispatch, BridgeReady, test_model())
  // A reconnect clears the host-settings mirror; the refetch that follows
  // restores the saved key (the BYOK fixture is a ready app).
  let (_, ready) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="deepseek", has_deepseek_key=true),
      connection_generation=None,
    ),
    bridged,
  )
  // A reconnect drops the worktree mirror and re-requests it; path-based work
  // stays parked until it answers, so restore it before sending.
  let ready = ready.with_dev(dev => {
    ..dev,
    worktrees: [@interop.ChannelId::Local.test_worktrees()],
  })
  let drafted = ready.replace_conversation({
    ..ready.active(),
    task: "new prompt",
  })
  let (_, sent) = update(dispatch, Send, drafted)
  assert_true(sent.active().run is Starting(..))
  // The submit is where the user's wait begins, so the elapsed span the tail
  // lane reports has to be established here — before any host round trip.
  assert_true(sent.active().run_started_ms is Some(_))
  let (_, stale_snapshot) = update_dev(
    dispatch,
    RunsSettled(live=[], frontier=[]),
    sent,
  )
  assert_true(stale_snapshot.active().run is Starting(..))
}

///|
test "an older start rejection cannot close the current start" {
  let dispatch = test_dispatch()
  let old = with_pending_prompt(
    test_conversation(),
    "older-start",
    "older prompt",
  )
  let current = with_pending_prompt(
    { ..old, run: Starting(submission_id="current-start"), },
    "current-start",
    "current prompt",
  )
  let (_, next) = update_dev(
    dispatch,
    StartRejected(
      session="desktop-test",
      submission_id="older-start",
      message="older start rejected",
    ),
    test_model().replace_conversation(current),
  )
  assert_true(next.active().run is Starting(submission_id="current-start"))
  guard next.active().pending_prompt is Some(pending) else {
    fail("the older rejection consumed the current submission")
  }
  inspect(pending.submission_id, content="current-start")
}

///|
test "a Started racing ahead of an older runs response stays open" {
  let dispatch = test_dispatch()
  let frontier = test_model().run_snapshot_frontier(@interop.ChannelId::Local)
  let (_, started) = update_dev(
    dispatch,
    Started(
      run_id="r-after-snapshot",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=Some("foreign-new"),
    ),
    test_model(),
  )
  let (_, stale_snapshot) = update_dev(
    dispatch,
    RunsSettled(live=[], frontier~),
    started,
  )
  assert_true(
    stale_snapshot.active().run is Open(run_id="r-after-snapshot", ..),
  )
}

///|
test "a stale runs snapshot cannot replay a foreign run after BridgeReady" {
  let dispatch = test_dispatch()
  let (_, generation_one) = update_dev(dispatch, BridgeReady, test_model())
  let stale = RunsLoaded(
    approval_generation=0,
    runs=[
      {
        run_id: "old-run",
        session: "old-session",
        model: Deepseek(V4Pro),
        max_steps: 1000,
        session_root: None,
        submission_id: None,
      },
    ],
    settled=[],
    approvals=[],
    live=["old-run"],
    frontier=generation_one.run_snapshot_frontier(@interop.ChannelId::Local),
    connection_generation=generation_one.dev().connection_generation,
  )
  let (_, generation_two) = update_dev(dispatch, BridgeReady, generation_one)
  // The current generation's empty answer wins first. The delayed older
  // answer must then be rejected whole, before replaying its Started row.
  let (_, current) = update_dev(
    dispatch,
    RunsLoaded(
      approval_generation=0,
      runs=[],
      settled=[],
      approvals=[],
      live=[],
      frontier=generation_two.run_snapshot_frontier(@interop.ChannelId::Local),
      connection_generation=generation_two.dev().connection_generation,
    ),
    generation_two,
  )
  let (_, once) = update_dev(dispatch, stale, current)
  let (_, twice) = update_dev(dispatch, stale, current)
  assert_true(
    once.find_conversation(@interop.ChannelId::Local, "old-session") is None,
  )
  assert_true(
    twice.find_conversation(@interop.ChannelId::Local, "old-session") is None,
  )
  inspect(once.dev().connection_generation, content="2")
  inspect(twice.dev().connection_generation, content="2")
}

///|
test "a settlement captured for an older Starting owner cannot close its successor" {
  let dispatch = test_dispatch()
  let old = with_pending_prompt(
    { ..test_conversation(), run: Starting(submission_id="old-owner"), },
    "old-owner",
    "old prompt",
  )
  let frontier = test_model()
    .replace_conversation(old)
    .run_snapshot_frontier(@interop.ChannelId::Local)
  let current = with_pending_prompt(
    { ..old, run: Starting(submission_id="new-owner"), },
    "new-owner",
    "new prompt",
  )
  let model = test_model().replace_conversation(current)
  let (_, unchanged) = update_dev(
    dispatch,
    RunsLoaded(
      approval_generation=0,
      runs=[],
      settled=[
        {
          run_id: "old-run",
          session: "desktop-test",
          submission_id: Some("old-owner"),
          status: "failed",
        },
      ],
      approvals=[],
      live=[],
      frontier~,
      connection_generation=model.dev().connection_generation,
    ),
    model,
  )
  assert_true(unchanged.active().run is Starting(submission_id="new-owner"))
  assert_true(unchanged.active().pending_prompt is Some(_))
}

///|
test "an older positive runs row cannot replace a newer Started" {
  let dispatch = test_dispatch()
  let model = running_model()
  let frontier = model.run_snapshot_frontier(@interop.ChannelId::Local)
  let (_, finished) = update_dev(
    dispatch,
    Finished(run_id="r7", status="finished", answer=None),
    model,
  )
  let (_, newer) = update_dev(
    dispatch,
    Started(
      run_id="r8",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=None,
    ),
    finished,
  )
  let (_, stale) = update_dev(
    dispatch,
    RunsLoaded(
      approval_generation=0,
      runs=[
        {
          run_id: "r7",
          session: "desktop-test",
          model: Deepseek(V4Pro),
          max_steps: 1000,
          session_root: None,
          submission_id: None,
        },
      ],
      settled=[],
      approvals=[],
      live=["r7"],
      frontier~,
      connection_generation=0,
    ),
    newer,
  )
  assert_true(stale.active().run is Open(run_id="r8", ..))
  assert_true(stale.active().last_run_id is Some("r8"))
}

///|
test "an older positive runs row cannot resurrect a finished run" {
  let dispatch = test_dispatch()
  let model = running_model()
  let frontier = model.run_snapshot_frontier(@interop.ChannelId::Local)
  let (_, finished) = update_dev(
    dispatch,
    Finished(run_id="r7", status="finished", answer=None),
    model,
  )
  let (_, stale) = update_dev(
    dispatch,
    RunsLoaded(
      approval_generation=0,
      runs=[
        {
          run_id: "r7",
          session: "desktop-test",
          model: Deepseek(V4Pro),
          max_steps: 1000,
          session_root: None,
          submission_id: None,
        },
      ],
      settled=[],
      approvals=[],
      live=["r7"],
      frontier~,
      connection_generation=0,
    ),
    finished,
  )
  assert_true(stale.active().run is NoRun(ended=Some(RunFinished(Completed))))
  assert_true(stale.active().last_run_id is Some("r7"))
}

///|
test "Finished after RunsSettled fills the last run outcome idempotently" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    last_run_id: Some("r7"),
  })
  let (_, settled) = update_dev(
    dispatch,
    RunsSettled(
      live=[],
      frontier=model.run_snapshot_frontier(@interop.ChannelId::Local),
    ),
    model,
  )
  assert_true(settled.active().run is NoRun(ended=None))
  let finish : DeviceMsg = Finished(run_id="r7", status="finished", answer=None)
  let (_, once) = update_dev(dispatch, finish, settled)
  let (_, twice) = update_dev(dispatch, finish, once)
  assert_true(once.active().run is NoRun(ended=Some(RunFinished(Completed))))
  assert_true(twice.active().run is NoRun(ended=Some(RunFinished(Completed))))
}

///|
test "a failed response after durable Finished cannot resurrect its prompt" {
  let dispatch = test_dispatch()
  let conv = with_pending_prompt(
    { ..test_conversation(), run: Starting(submission_id="fast-start"), },
    "fast-start",
    "fast prompt",
  )
  let (_, started) = update_dev(
    dispatch,
    Started(
      run_id="r-fast",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=Some("fast-start"),
    ),
    test_model().replace_conversation(conv),
  )
  assert_true(started.active().pending_prompt is Some(_))
  let (_, finished) = update_dev(
    dispatch,
    Finished(run_id="r-fast", status="finished", answer=None),
    started,
  )
  assert_true(
    finished.active().run is NoRun(ended=Some(RunFinished(Completed))),
  )
  let (_, failed) = update_dev(
    dispatch,
    StartResponded(
      session="desktop-test",
      submission_id="fast-start",
      run_id="r-fast",
      status="failed",
      exit_code=1,
    ),
    finished,
  )
  assert_true(failed.active().run is NoRun(ended=Some(RunFinished(Completed))))
  inspect(failed.active().pending_steers.length(), content="0")
  let (_, empty) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[],
      watermark=0,
      generation=1,
    ),
    failed,
  )
  assert_true(empty.active().run is NoRun(ended=Some(RunFinished(Completed))))
  inspect(empty.active().pending_steers.length(), content="0")
}

///|
test "an accepted response consumes a fast-finished prompt without reopening" {
  let dispatch = test_dispatch()
  let conv = with_pending_prompt(
    {
      ..test_conversation(),
      run: NoRun(ended=Some(RunFinished(Completed))),
      last_run_id: Some("r-fast"),
    },
    "fast-start",
    "fast prompt",
  )
  let (_, accepted) = update_dev(
    dispatch,
    StartResponded(
      session="desktop-test",
      submission_id="fast-start",
      run_id="r-fast",
      status="accepted",
      exit_code=0,
    ),
    test_model().replace_conversation(conv),
  )
  assert_true(
    accepted.active().run is NoRun(ended=Some(RunFinished(Completed))),
  )
  inspect(accepted.active().pending_steers.length(), content="0")
}

///|
test "concurrent conversations keep their streams apart" {
  let dispatch = test_dispatch()
  let second = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      "desktop-second",
      @interop.ChannelId::Local.test_project(),
    ),
    run: Open(run_id="r8", stage=Opened),
  }
  let model = running_model().replace_conversation(second)
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r8"),
      @wire.AssistantDelta(content="for B"),
      session="desktop-second",
    ),
    model,
  )
  // Run 8 belongs to the background conversation; the active one is untouched.
  assert_eq(next.active().turn.live.response, None)
  guard next.find_conversation(@interop.ChannelId::Local, "desktop-second")
    is Some(bg) else {
    fail("expected the background conversation")
  }
  assert_eq(bg.turn.live.response, Some("for B"))
}

///|
test "a background run finishes without disturbing the conversation on screen" {
  let dispatch = test_dispatch()
  let second = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      "desktop-second",
      @interop.ChannelId::Local.test_project(),
    ),
    run: Open(run_id="r8", stage=Opened),
    messages: [
      {
        kind: User(content=Content([Text("background ask")])),
        ts: None,
        sequence: None,
      },
    ],
  }
  let model = running_model().replace_conversation(second)
  let (_, next) = update_dev(
    dispatch,
    Finished(run_id="r8", status="finished", answer=Some("done")),
    model,
  )
  guard next.find_conversation(@interop.ChannelId::Local, "desktop-second")
    is Some(bg) else {
    fail("expected the background conversation")
  }
  inspect(bg.is_running(), content="false")
  assert_true(bg.run is NoRun(ended=Some(RunFinished(_))))
  // The conversation on screen is still running its own turn.
  inspect(next.active().is_running(), content="true")
  assert_true(next.display_status() is Running)
}

///|
test "send while running queues a steer instead of a prompt" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    task: "focus on the tests",
  })
  let (_, once) = update(dispatch, Send, model)
  let (_, twice) = update(dispatch, Send, model)
  inspect(once.active().task, content="")
  inspect(once.active().pending_steers.length(), content="1")
  assert_eq(once.active().pending_steers[0].content, "focus on the tests")
  // The steer is pending, not part of the transcript yet.
  inspect(once.active().messages.length(), content="0")
  inspect(once.active().is_running(), content="true")
  inspect(twice.active().pending_steers.length(), content="1")
  inspect(
    twice.active().pending_steers[0].content,
    content="focus on the tests",
  )
}

///|
test "a cancelling turn cannot be steered; the text stays in the composer" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    run: Open(run_id="r7", stage=Cancelling),
    task: "too late",
  })
  let (_, next) = update(dispatch, Send, model)
  inspect(next.active().task, content="too late")
  inspect(next.active().pending_steers.length(), content="0")
}

///|
test "a Stop reply for an already-ended run retires Stopping" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    run: Open(run_id="r7", stage=Cancelling),
  })
  let (_, next) = update_dev(dispatch, CancelNotOpen(run_id="r7"), model)
  assert_true(next.active().run is NoRun(ended=None))
  assert_eq(next.active().last_run_id, Some("r7"))
}

///|
test "a failed Stop becomes retryable instead of staying Stopping" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    run: Open(run_id="r7", stage=Cancelling),
  })
  let (_, next) = update_dev(
    dispatch,
    CancelFailed(run_id="r7", message="cancel transport failed"),
    model,
  )
  assert_true(next.active().run is Open(run_id="r7", stage=AtStep(None)))
  assert_true(
    next.notifications.any(item => {
      item.message.text(English).contains("cancel transport failed")
    }),
  )
}

///|
test "an old empty cancel reply cannot close a successor" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    run: Open(run_id="r8", stage=Opened),
  })
  let (_, next) = update_dev(dispatch, CancelNotOpen(run_id="r7"), model)
  assert_true(next.active().run is Open(run_id="r8", stage=Opened))
}

///|
test "steer_applied only settles pending UI until its commit" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation(
    with_pending_steers(running_conversation(), ["go left"]),
  )
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.SteerApplied(
        kind="prompt",
        content=Content([Text("go left")]),
        submission_id=Some("test-steer-0"),
      ),
      session="desktop-test",
    ),
    model,
  )
  inspect(next.active().pending_steers.length(), content="0")
  inspect(next.active().messages.length(), content="0")
}

///|
test "a legacy text-only steer receipt cannot claim local ownership" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation(
    with_pending_steers(running_conversation(), ["go left"]),
  )
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.SteerApplied(
        kind="prompt",
        content=Content([Text("go left")]),
        submission_id=None,
      ),
      session="desktop-test",
    ),
    model,
  )
  inspect(next.active().pending_steers.length(), content="1")
}

///|
test "a live commit dates its row on arrival, buffered or applied straight" {
  let dispatch = test_dispatch()
  let stamped = (session, sequence, ts) => {
    SessionCommitted(
      session~,
      sequence~,
      ts=Some(ts),
      item=@protocol.User({
        content: Content([Text("question")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    )
  }
  // The contiguous-commit path a running conversation takes: the row must
  // carry its stamp now, not only after the next snapshot reload.
  let (_, direct) = update_dev(
    dispatch,
    stamped("desktop-test", 1, 1781144351123),
    running_model(),
  )
  assert_true(direct.active().messages[0].ts is Some(1781144351123))
  // The same stamp survives the buffer a reconnect drains commits through.
  let (_, reconnecting) = update_dev(dispatch, BridgeReady, running_model())
  let (_, buffered) = update_dev(
    dispatch,
    stamped("desktop-test", 1, 1781144352000),
    reconnecting,
  )
  let (_, drained) = update_dev(
    dispatch,
    SessionRefreshed(
      session="desktop-test",
      items=[],
      watermark=0,
      generation=1,
      goal=None,
      goal_markers=[],
      prediction=None,
    ),
    buffered,
  )
  assert_true(drained.active().messages[0].ts is Some(1781144352000))
}

///|
test "a canonical user commit never settles a local steer" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation(
    with_pending_steers(running_conversation(), ["go left"]),
  )
  let (_, committed) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("go left")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    model,
  )
  inspect(committed.active().messages.length(), content="1")
  inspect(committed.active().pending_steers.length(), content="1")
}

///|
test "a snapshot never settles a local steer by text" {
  let dispatch = test_dispatch()
  let conv = with_pending_steers(
    {
      ..running_conversation(),
      messages: [
        {
          kind: User(content=Content([Text("same")])),
          ts: None,
          sequence: None,
        },
      ],
      watermark: 1,
      sync: test_reloading([]),
    },
    ["same"],
  )
  let model = running_model().replace_conversation(conv)
  let (_, loaded) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[
        {
          kind: User(content=Content([Text("same")])),
          ts: None,
          sequence: None,
        },
      ],
      watermark=1,
      generation=1,
    ),
    model,
  )
  inspect(loaded.active().pending_steers.length(), content="1")
}

///|
test "steer_dropped settles the pending steer with a visible notice" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation(
    with_pending_steers(running_conversation(), ["go left"]),
  )
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.SteerDropped(
        content=Content([Text("go left")]),
        submission_id=Some("test-steer-0"),
      ),
      session="desktop-test",
    ),
    model,
  )
  inspect(next.active().pending_steers.length(), content="0")
  inspect(next.active().task, content="go left")
  inspect(next.notifications.length(), content="1")
  assert_true(
    next.notifications[0].message.text(English).contains("back in the composer"),
  )
}

///|
test "an identical-text settle removes exactly one pending entry" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation(
    with_pending_steers(running_conversation(), ["again", "again"]),
  )
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.SteerApplied(
        kind="prompt",
        content=Content([Text("again")]),
        submission_id=Some("test-steer-0"),
      ),
      session="desktop-test",
    ),
    model,
  )
  inspect(next.active().pending_steers.length(), content="1")
  assert_eq(next.active().pending_steers[0].content, "again")
  inspect(next.active().pending_steers[0].submission_id, content="test-steer-1")
}

///|
test "a late exact applied receipt retracts a run-end unconfirmed notice" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation(
    with_pending_steers(running_conversation(), ["lost"]),
  )
  let (_, finished) = update_dev(
    dispatch,
    Finished(run_id="r7", status="finished", answer=Some("")),
    model,
  )
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.SteerApplied(
        kind="prompt",
        content=Content([Text("lost")]),
        submission_id=Some("test-steer-0"),
      ),
      session="desktop-test",
    ),
    finished,
  )
  inspect(next.active().pending_steers.length(), content="0")
}

///|
test "a trailing applied receipt for run A settles after run B Started" {
  let dispatch = test_dispatch()
  guard second_run_started_before_first_steer_receipt() is Some(started) else {
    fail("expected the second prompt to be starting")
  }
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.SteerApplied(
        kind="prompt",
        content=Content([Text("late steer")]),
        submission_id=Some("test-steer-0"),
      ),
      session="desktop-test",
    ),
    started,
  )
  assert_true(next.active().run is Open(run_id="r8", ..))
  assert_true(next.active().last_run_id is Some("r8"))
  inspect(next.active().pending_steers.length(), content="0")
  assert_true(next.active().pending_prompt is Some(_))
}

///|
test "a trailing dropped receipt for run A cannot close run B" {
  let dispatch = test_dispatch()
  guard second_run_started_before_first_steer_receipt() is Some(started) else {
    fail("expected the second prompt to be starting")
  }
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.SteerDropped(
        content=Content([Text("late steer")]),
        submission_id=Some("test-steer-0"),
      ),
      session="desktop-test",
    ),
    started,
  )
  // Run A ended when B replaced it, taking A's pending steer with it, so the
  // trailing receipt has nothing left to settle. What it must not do is
  // disturb B.
  assert_true(next.active().run is Open(run_id="r8", ..))
  assert_true(next.active().last_run_id is Some("r8"))
  inspect(next.active().pending_steers.length(), content="0")
  assert_true(next.active().pending_prompt is Some(_))
  inspect(next.active().task, content="")
}

///|
test "a foreign background run schedules one causal read after Started" {
  let dispatch = test_dispatch()
  let session = "desktop-background"
  let conv = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      session,
      @interop.ChannelId::Local.test_project(),
    ),
    watermark: 1,
    sync: test_reloading([]),
  }
  let model = {
    ..test_model().replace_conversation(conv),
    transcript_request_generation: 1,
  }
  // This previous-run answer arrived behind a snapshot whose read cut was
  // already taken, but before the next run's lifecycle announcement.
  let (_, buffered_answer) = update_dev(
    dispatch,
    SessionCommitted(
      session~,
      sequence=2,
      ts=None,
      item=@protocol.Assistant({
        content: "previous answer",
        tool_calls: None,
        reasoning_content: None,
        is_replay: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    model,
  )
  let (_, started) = update_dev(
    dispatch,
    Started(
      run_id="foreign-next",
      session~,
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=None,
    ),
    buffered_answer,
  )
  guard started.find_conversation(@interop.ChannelId::Local, session)
    is Some(started_conv) else {
    fail("missing background conversation")
  }
  assert_true(
    started_conv.sync is Reloading(generation=1, reload_after_current=true, ..),
  )
  let (_, buffered_terminal) = update_dev(
    dispatch,
    SessionCommitted(
      session~,
      sequence=3,
      ts=None,
      item=@protocol.Terminal(@protocol.Finished("previous answer")),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    started,
  )
  let (_, buffered_user) = update_dev(
    dispatch,
    SessionCommitted(
      session~,
      sequence=4,
      ts=None,
      item=@protocol.User({
        content: Content([Text("current question")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    buffered_terminal,
  )
  // Generation 1 predates Started. It may drain the ordered buffer, and the
  // causal read it scheduled still runs after it.
  let (_, after_old_cut) = update_dev(
    dispatch,
    SessionRefreshed(
      session~,
      items=[],
      watermark=1,
      goal=None,
      goal_markers=[],
      prediction=None,
      generation=1,
    ),
    buffered_user,
  )
  guard after_old_cut.find_conversation(@interop.ChannelId::Local, session)
    is Some(after_old) else {
    fail("missing conversation after old snapshot")
  }
  assert_true(after_old.sync is Reloading(generation=2, ..))
  let (_, causal) = update_dev(
    dispatch,
    SessionRefreshed(
      session~,
      items=[
        {
          kind: Assistant(
            reasoning=None,
            prose=Some("previous answer"),
            calls=[],
            replay=false,
            finished=false,
            end_sequence=None,
          ),
          ts: None,
          sequence: None,
        },
        {
          kind: User(content=Content([Text("current question")])),
          ts: None,
          sequence: None,
        },
      ],
      watermark=4,
      goal=None,
      goal_markers=[],
      prediction=None,
      generation=2,
    ),
    after_old_cut,
  )
  guard causal.find_conversation(@interop.ChannelId::Local, session)
    is Some(current) else {
    fail("missing conversation after causal snapshot")
  }
  assert_true(current.sync is Synced)
  inspect(current.messages.length(), content="2")
}

///|
test "buffered commits are delivery, not applied chronology" {
  let dispatch = test_dispatch()
  let conv = {
    ..running_conversation(),
    watermark: 1,
    sync: test_reloading([]),
  }
  let model = test_model().replace_conversation(conv)
  let (_, user) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=2,
      ts=None,
      item=@protocol.User({
        content: Content([Text("current question")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    model,
  )
  let (_, answer) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=3,
      ts=None,
      item=@protocol.Assistant({
        content: "current answer",
        tool_calls: None,
        reasoning_content: None,
        is_replay: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    user,
  )
  let (_, terminal) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=4,
      ts=None,
      item=@protocol.Terminal(@protocol.Finished("current answer")),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    answer,
  )
  // Buffered state is delivery, not applied chronology: three commits have
  // arrived and none of them has moved the transcript.
  inspect(terminal.active().watermark, content="1")
  inspect(terminal.active().messages.length(), content="0")
  let (_, loaded) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[],
      watermark=1,
      generation=1,
    ),
    terminal,
  )
  // The snapshot lands and the ordered buffer drains on top of it. The
  // terminal projects no row of its own.
  inspect(loaded.active().watermark, content="4")
  inspect(loaded.active().messages.length(), content="2")
}

///|
test "a reloading transcript does not hold up a steer" {
  let dispatch = test_dispatch()
  // The record is what a turn writes, not a precondition for submitting to
  // one. Reading it is the transcript's problem; the engine takes the text
  // either way, and the record is where it shows up.
  let conv = {
    ..running_conversation(),
    task: "steer while reloading",
    sync: test_reloading([]),
  }
  let model = running_model().replace_conversation(conv)
  let (_, next) = update(dispatch, Send, model)
  inspect(next.active().task, content="")
  inspect(next.active().pending_steers.length(), content="1")
}

///|
test "a trailing applied receipt settles after an empty runs snapshot" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation(
    with_pending_steers(running_conversation(), ["late applied"]),
  )
  let frontier = model.run_snapshot_frontier(@interop.ChannelId::Local)
  let (_, settled) = update_dev(
    dispatch,
    RunsSettled(live=[], frontier~),
    model,
  )
  let (_, applied) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.SteerApplied(
        kind="prompt",
        content=Content([Text("late applied")]),
        submission_id=Some("test-steer-0"),
      ),
      session="desktop-test",
    ),
    settled,
  )
  inspect(applied.active().pending_steers.length(), content="0")
}

///|
test "a trailing dropped receipt after an empty runs snapshot changes nothing" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation(
    with_pending_steers(running_conversation(), ["late dropped"]),
  )
  let frontier = model.run_snapshot_frontier(@interop.ChannelId::Local)
  let (_, settled) = update_dev(
    dispatch,
    RunsSettled(live=[], frontier~),
    model,
  )
  let (_, dropped) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.SteerDropped(
        content=Content([Text("late dropped")]),
        submission_id=Some("test-steer-0"),
      ),
      session="desktop-test",
    ),
    settled,
  )
  // The snapshot already ended the run and its pending steer; a receipt that
  // trails it owns nothing.
  inspect(dropped.active().pending_steers.length(), content="0")
  inspect(dropped.active().task, content="")
}

///|
test "the official endpoint requires a key, a custom endpoint a URL" {
  let official = test_model().with_host_endpoint(
    deepseek_key_saved=false,
    provider=Deepseek,
  )
  assert_false(official.api_ready())
  assert_true(official.display_status() is ApiKeyRequired)
  assert_true(official.with_host_endpoint(deepseek_key_saved=true).api_ready())
  // The GLM provider is gated on its own key, never DeepSeek's.
  let glm = test_model().with_host_endpoint(
    deepseek_key_saved=true,
    glm_key_saved=false,
    provider=Glm,
  )
  assert_false(glm.api_ready())
  assert_true(glm.display_status() is ApiKeyRequired)
  assert_true(glm.with_host_endpoint(glm_key_saved=true).api_ready())
  let custom = test_model().with_host_endpoint(
    custom_api_url="",
    provider=Custom,
  )
  assert_false(custom.api_ready())
  assert_true(custom.display_status() is SetupRequired)
  let configured = custom.with_host_endpoint(
    custom_api_url="https://proxy.example/chat/completions",
  )
  assert_true(configured.api_ready())
}

///|
test "OpenRouter setup requires only its own stored key" {
  let openrouter = test_model().with_host_endpoint(
    deepseek_key_saved=true,
    custom_key_saved=false,
    provider=OpenRouter,
  )
  assert_false(openrouter.api_ready())
  let keyed = openrouter.with_host_endpoint(openrouter_key_saved=true)
  assert_true(keyed.api_ready())
  // Model choice belongs to the chat, just as with the official endpoint.
  assert_true({ ..keyed, default_model: Deepseek(V4Pro), }.api_ready())
}

///|
test "loaded UI preferences parse their wire names" {
  let dispatch = test_dispatch()
  let (_, restored) = update(
    dispatch,
    SettingsLoaded(
      notification_corner=Some("top-left"),
      tree_layout=None,
      theme=Some("dark"),
      font_size=Some("15"),
      fps_overlay_enabled=true,
      minimal_transcript=false,
      model=Some("deepseek-v4-flash"),
      conversation_approvals=Some("[\"local/desktop-test\", 7]"),
      agent=Some("codex"),
      codex_model=Some("gpt-5.4-codex"),
      codex_effort=Some("xhigh"),
      openseek_effort=Some("high"),
      glm_effort=Some("max"),
    ),
    test_model(),
  )
  assert_true(restored.display.notification_corner is TopLeft)
  assert_true(restored.display.theme is Dark)
  assert_eq(restored.display.app_font_size, Some(AppFontSize(15)))
  assert_true(restored.default_model is Deepseek(V4Flash))
  assert_true(restored.default_agent is CodexAgent)
  assert_true(restored.openseek_reasoning is ThinkingHigh)
  assert_true(restored.glm_reasoning is ThinkingMax)
  // Its stored approval choice comes back too; a malformed row is skipped.
  assert_true(
    restored.approval_for(@interop.ChannelId::Local, "desktop-test")
    is ApprovalAsk,
  )
  assert_true(
    restored.approval_for(@interop.ChannelId::Local, "other") is ApprovalReview,
  )
  // Unknown stored values fall back to the defaults.
  let (_, unknown) = update(
    dispatch,
    SettingsLoaded(
      notification_corner=None,
      tree_layout=None,
      theme=Some("broken"),
      font_size=Some("broken"),
      fps_overlay_enabled=false,
      minimal_transcript=false,
      model=None,
      conversation_approvals=None,
      agent=Some("broken"),
      codex_model=None,
      codex_effort=None,
      openseek_effort=Some("broken"),
      glm_effort=Some("broken"),
    ),
    test_model(),
  )
  assert_true(unknown.display.notification_corner is BottomRight)
  assert_true(unknown.display.theme is System)
  assert_true(unknown.default_model is Deepseek(V4Flash))
  assert_true(unknown.openseek_reasoning is ThinkingHigh)
  assert_true(unknown.glm_reasoning is ThinkingOff)
  assert_true(unknown.default_agent is OpenSeekAgent)
}

///|
test "the model selector switches one conversation, not the app" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation(
    empty_conversation(
      @interop.ChannelId::Local,
      "other-chat",
      @interop.ChannelId::Local.test_project(),
    ),
  )
  let (_, flash) = update(
    dispatch,
    ModelPicked("openseek:deepseek-v4-flash", draft={
      task: "",
      mentions: [],
      images: [],
    }),
    model,
  )
  assert_true(flash.active().engine_model is Deepseek(V4Flash))
  // The handler is pure: applying the same message to the same model produces
  // the same selected/default/stored model state.
  let (_, flash_again) = update(
    dispatch,
    ModelPicked("openseek:deepseek-v4-flash", draft={
      task: "",
      mentions: [],
      images: [],
    }),
    model,
  )
  @debug.assert_eq(
    flash.active().engine_model,
    flash_again.active().engine_model,
  )
  @debug.assert_eq(flash.default_model, flash_again.default_model)
  // The conversation next door keeps the tier it was already on.
  guard flash.find_conversation(@interop.ChannelId::Local, "other-chat")
    is Some(other) else {
    fail("the second conversation vanished")
  }
  assert_true(other.engine_model is Deepseek(V4Pro))
  // The tier just picked is what conversations opened afterwards start from.
  assert_true(flash.default_model is Deepseek(V4Flash))
  assert_true(
    flash
    .activate(
      @interop.ChannelId::Local,
      "fresh-chat",
      @interop.ChannelId::Local.test_project(),
    )
    .active().engine_model
    is Deepseek(V4Flash),
  )
  let (_, pro) = update(
    dispatch,
    ModelPicked("openseek:deepseek-v4-pro", draft={
      task: "",
      mentions: [],
      images: [],
    }),
    flash,
  )
  assert_true(pro.active().engine_model is Deepseek(V4Pro))
}

///|
test "a start never overrides the tier picked for the next turn" {
  let dispatch = test_dispatch()
  // The selector stays live while a turn spawns, so the user can change it for the
  // next turn before this one's `Started` arrives. The start is older than
  // that choice and must not undo it — the same holds for a turn another
  // client began, which says nothing about what this user means to send.
  let (_, queued) = update(
    dispatch,
    ModelPicked("openseek:deepseek-v4-flash", draft={
      task: "",
      mentions: [],
      images: [],
    }),
    test_model(),
  )
  assert_true(queued.active().engine_model is Deepseek(V4Flash))
  let (_, ran) = update_dev(
    dispatch,
    Started(
      run_id="r1",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=None,
    ),
    queued,
  )
  assert_true(ran.active().engine_model is Deepseek(V4Flash))
}

///|
/// `test_model` with `session` listed on the local host, carrying the model
/// record its `model.json` would report.
fn with_listed_session(
  model : Model,
  session : String,
  model_settings : @protocol.SessionModelSettings?,
) -> Model raise {
  model.with_dev(dev => {
    ..dev,
    sessions: [..dev.sessions, { ..archived_item(session), model_settings, }],
  })
}

///|
test "reopening a stored session recovers the model it recorded" {
  // The page default and preference say flash/high; the session's record
  // says pro/max, and that is what reopening it must show and send.
  let model = with_listed_session(
    test_model(),
    "stored-chat",
    Some({ model: "deepseek-v4-pro", thinking: ThinkingMax, }),
  )
  let reopened = model.activate(
    @interop.ChannelId::Local,
    "stored-chat",
    @interop.ChannelId::Local.test_project(),
  )
  assert_true(reopened.active().engine_model is Deepseek(V4Pro))
  assert_true(reopened.conversation_reasoning(reopened.active()) is ThinkingMax)
  // A session without a record opens on the page's defaults.
  let unrecorded = with_listed_session(test_model(), "old-chat", None).activate(
    @interop.ChannelId::Local,
    "old-chat",
    @interop.ChannelId::Local.test_project(),
  )
  assert_true(unrecorded.active().engine_model is Deepseek(V4Flash))
  assert_true(
    unrecorded.conversation_reasoning(unrecorded.active()) is ThinkingHigh,
  )
}

///|
test "a recorded model belongs to its own store's record" {
  // One id listed live in one project and archived in another: each record
  // has its own model.json, and neither may answer for the other.
  let project = @interop.ChannelId::Local.test_project()
  guard @resource.of_path(@interop.ChannelId::Local, "/elsewhere")
    is Some(other) else {
    fail("no fixture path")
  }
  let model = with_listed_session(
    test_model(),
    "dup",
    Some({ model: "deepseek-v4-pro", thinking: ThinkingMax, }),
  )
  let model = model.with_dev(dev => {
    ..dev,
    archived: [
      {
        ..archived_item("dup"),
        workspace: other,
        model_settings: Some({ model: "deepseek-flash", thinking: ThinkingOff, }),
      },
    ],
  })
  let live = model.recorded_model(
    @interop.ChannelId::Local,
    "dup",
    project,
    LiveRecord,
  )
  assert_true(
    live is Some({ engine_model: Deepseek(V4Pro), reasoning: ThinkingMax, }),
  )
  let archived = model.recorded_model(
    @interop.ChannelId::Local,
    "dup",
    other,
    ArchivedRecord,
  )
  assert_true(
    archived
    is Some({ engine_model: Deepseek(V4Flash), reasoning: ThinkingOff, }),
  )
  assert_true(
    model.recorded_model(@interop.ChannelId::Local, "dup", other, LiveRecord)
    is None,
  )
}

///|
test "picks in a started conversation leave new chats' defaults alone" {
  let dispatch = test_dispatch()
  let stored = with_listed_session(
    test_model(),
    "stored-chat",
    Some({ model: "deepseek-v4-pro", thinking: ThinkingMax, }),
  ).activate(
    @interop.ChannelId::Local,
    "stored-chat",
    @interop.ChannelId::Local.test_project(),
  )
  let (_, flash) = update(
    dispatch,
    ModelPicked("openseek:deepseek-v4-flash", draft={
      task: "",
      mentions: [],
      images: [],
    }),
    stored,
  )
  let (_, off) = update(dispatch, OpenSeekEffortPicked("no"), flash)
  assert_true(off.active().engine_model is Deepseek(V4Flash))
  assert_true(off.conversation_reasoning(off.active()) is ThinkingOff)
  assert_true(off.default_model is Deepseek(V4Flash))
  assert_true(off.openseek_reasoning is ThinkingHigh)
  // The same picks while composing a new chat do move the defaults.
  let fresh = off.activate(
    @interop.ChannelId::Local,
    "fresh-chat",
    @interop.ChannelId::Local.test_project(),
  )
  let (_, pro) = update(
    dispatch,
    ModelPicked("openseek:deepseek-v4-pro", draft={
      task: "",
      mentions: [],
      images: [],
    }),
    fresh,
  )
  let (_, max) = update(dispatch, OpenSeekEffortPicked("max"), pro)
  assert_true(max.default_model is Deepseek(V4Pro))
  assert_true(max.openseek_reasoning is ThinkingMax)
}

///|
test "model switches transfer one draft and retire the old owner actions" {
  let dispatch = test_dispatch()
  let before = test_model().replace_conversation({
    ..test_conversation(),
    composer_draft_present: true,
    worktree_mode: true,
  })
  let identity = before.composer_input().identity
  let draft : @composer.Draft = {
    task: "Inspect this screenshot 👀",
    mentions: [],
    images: [{ name: "screen.png", url: "data:image/png;base64,cGlj", }],
  }
  let action = ComposerAction(
    @composer.ModelSelected(identity~, value="codex:gpt-5.4-codex", draft~),
  )
  let (_, switched) = update(dispatch, action, before)
  let (_, repeated) = update(dispatch, action, before)
  assert_true(switched.screen is Codex)
  assert_true(switched.default_agent is CodexAgent)
  assert_true(switched.active_conversation() is None)
  assert_true(switched.codex.active_id() == Some(identity.owner.session()))
  assert_true(switched.codex_composer_input().draft == draft)
  assert_true(switched.codex == repeated.codex)
  assert_true(
    switched.composer_entry_changes == repeated.composer_entry_changes,
  )
  assert_true(switched.codex.draft_worktree_mode())
  assert_true(before.active_conversation() is Some(_))
  assert_true(before.composer_entry_changes.is_empty())
  let codex_identity = switched.codex_composer_input().identity
  let edited = { ..draft, task: "Edited in Codex", }
  let back_action = CodexComposerAction(
    @composer.ModelSelected(
      identity=codex_identity,
      value="openseek:deepseek-v4-pro",
      draft=edited,
    ),
  )
  let (_, back) = update(dispatch, back_action, switched)
  let (_, back_repeated) = update(dispatch, back_action, switched)
  assert_true(back.screen is Chat)
  assert_true(!back.codex.composing_draft())
  assert_true(back.composer_input().draft == edited)
  assert_true(back.composer_input() == back_repeated.composer_input())
  assert_true(back.codex == back_repeated.codex)
  assert_true(back.active().worktree_mode)
  assert_eq(back.active_session, identity.owner.session())
  assert_true(back.conversation_for_composer_action(identity) is None)
  assert_true(
    !back.codex.accepts_composer_identity(codex_identity, back.focused),
  )
  let (_, stale) = update(dispatch, action, back)
  assert_true(stale.screen is Chat)
  assert_true(stale.composer_input().draft == edited)
  // Returning again must use the latest draft, including an intentional clear.
  let empty : @composer.Draft = { task: "", mentions: [], images: [], }
  let (_, again) = update(
    dispatch,
    ComposerAction(
      @composer.ModelSelected(
        identity=back.composer_input().identity,
        value="codex:gpt-5.4-codex",
        draft=empty,
      ),
    ),
    back,
  )
  assert_true(again.codex_composer_input().draft == empty)
  assert_true(
    !again.codex.accepts_composer_identity(codex_identity, again.focused),
  )
  assert_true(again.active_conversation() is None)
}

///|
test "Codex composer retirements stay monotonic across device focus" {
  let dispatch = test_dispatch()
  let source = @interop.ChannelId::Local
  let remote = @interop.ChannelId::Remote("remote-device")
  let initial = test_model()
  let initial = {
    ..initial,
    devices: [..initial.devices, empty_device_state(remote)],
  }
  let (_, started) = update(
    dispatch,
    Codex(channel=source, @codex.Msg::start_draft("local-draft", "/local")),
    initial,
  )
  let old_identity = started.codex_composer_input().identity
  let (_, retired) = update(
    dispatch,
    Codex(channel=source, @codex.Msg::abandon_draft()),
    started,
  )
  let old_retirements = retired.codex_composer_input().entry_changes
  assert_eq(old_retirements.length(), 1)
  let (_, focused) = focus_channel(dispatch, retired, remote)
  assert_true(focused.codex_composer_input().entry_changes == old_retirements)
  assert_true(!focused.codex.has_active())
  let (_, remote_started) = update(
    dispatch,
    Codex(channel=remote, @codex.Msg::start_draft("remote-draft", "/remote")),
    focused,
  )
  let (_, remote_retired) = update(
    dispatch,
    Codex(channel=remote, @codex.Msg::abandon_draft()),
    remote_started,
  )
  let retirements = remote_retired.codex_composer_input().entry_changes
  assert_eq(retirements.length(), 2)
  assert_true(retirements[0] == old_retirements[0])
  assert_true(
    retirements[1] ==
    @composer.Retire(
      @interop.Host({ channel: remote, session: "remote-draft", }),
    ),
  )
  let (_, returned) = focus_channel(dispatch, remote_retired, source)
  let (_, reopened) = update(
    dispatch,
    Codex(channel=source, @codex.Msg::start_draft("local-draft", "/local")),
    returned,
  )
  assert_true(reopened.codex_composer_input().entry_changes == retirements)
  assert_true(!reopened.codex.accepts_composer_identity(old_identity, source))
  assert_true(retired.codex_composer_input().entry_changes == old_retirements)
}

///|
test "a goal editor cannot lose its draft through an agent switch" {
  let before = test_model().replace_conversation({
    ..test_conversation(),
    controls: {
      ..test_conversation().controls,
      edit: Some({ draft: "Keep this goal", }),
    },
  })
  assert_true(before.openseek_model_chip(before.active()).disabled)
  let (_, after) = update(
    test_dispatch(),
    ModelPicked("codex:gpt-5.4-codex", draft={
      task: "",
      mentions: [],
      images: [],
    }),
    before,
  )
  assert_true(after.screen is Chat)
  assert_true(after.active().controls.edit == before.active().controls.edit)
  assert_true(after.composer_entry_changes.is_empty())
}

///|
test "an agent switch cannot discard a pending goal write" {
  let dispatch = test_dispatch()
  let (_, pending) = update(
    dispatch,
    SubmitGoal,
    test_model().replace_conversation({
      ..test_conversation(),
      controls: {
        ..test_conversation().controls,
        edit: Some({ draft: "Keep this goal", }),
      },
    }),
  )
  assert_true(pending.active().controls.edit is None)
  assert_true(pending.openseek_model_chip(pending.active()).disabled)
  let (_, after) = update(
    dispatch,
    ModelPicked("codex:gpt-5.4-codex", draft={
      task: "",
      mentions: [],
      images: [],
    }),
    pending,
  )
  assert_true(after.screen is Chat)
  assert_true(
    after.active().controls.pending == pending.active().controls.pending,
  )
  guard after.active().controls.pending is Some(command) else {
    fail("pending goal must remain recoverable")
  }
  let (_, rejected) = update_dev(
    dispatch,
    SessionCommandDelivered(
      session="desktop-test",
      id=command.id,
      message=Some("disk full"),
      command=@wire.GoalClear,
      delivery=@engine_session.Rejected,
    ),
    after,
  )
  assert_true(
    rejected.active().controls.edit is Some({ draft: "Keep this goal", }),
  )
  assert_true(rejected.active().controls.pending is None)
}

///|
test "an agent switch cannot discard a pending semantic submission" {
  let before = test_model().replace_conversation({
    ..test_conversation(),
    pending_semantic_submission: Some({
      submission_id: "pending-semantic-send",
      reference: large_semantic_reference_for_test(),
      task: "Inspect these matches",
      mentions: [],
      followup: None,
    }),
  })
  assert_true(before.openseek_model_chip(before.active()).disabled)
  let (_, after) = update(
    test_dispatch(),
    ModelPicked("codex:gpt-5.4-codex", draft={
      task: "Inspect these matches",
      mentions: [],
      images: [],
    }),
    before,
  )
  assert_true(after.screen is Chat)
  assert_true(after.default_agent is OpenSeekAgent)
  assert_true(
    after.active().pending_semantic_submission ==
    before.active().pending_semantic_submission,
  )
  assert_true(after.composer_entry_changes.is_empty())
}

///|
test "a begun conversation never changes agents" {
  let dispatch = test_dispatch()
  let (_, ran) = update_dev(
    dispatch,
    Started(
      run_id="r1",
      session="desktop-test",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=None,
      submission_id=None,
    ),
    test_model(),
  )
  let (_, unchanged) = update(
    dispatch,
    ModelPicked("codex:gpt-5.4-codex", draft={
      task: "",
      mentions: [],
      images: [],
    }),
    ran,
  )
  assert_true(unchanged.screen is Chat)
  assert_true(unchanged.default_agent is OpenSeekAgent)
}

///|
test "an OpenSeek pick on a composing Codex draft hands the chat back" {
  let dispatch = test_dispatch()
  let (_, drafting) = update(
    dispatch,
    CodexDraftRotated(cwd="/work", id="desktop-draft-1"),
    test_model(),
  )
  assert_true(drafting.screen is Codex)
  assert_true(drafting.codex.composing_draft())
  let (_, back) = update(
    dispatch,
    ModelPicked("openseek:deepseek-v4-flash", draft={
      task: "",
      mentions: [],
      images: [],
    }),
    drafting,
  )
  assert_false(back.codex.composing_draft())
  assert_true(back.default_agent is OpenSeekAgent)
  assert_true(back.default_model is Deepseek(V4Flash))
}

///|
test "the Codex group's placeholder row opens Settings" {
  let dispatch = test_dispatch()
  let (_, opened) = update(
    dispatch,
    ModelPicked("codex.unavailable", draft={
      task: "",
      mentions: [],
      images: [],
    }),
    test_model(),
  )
  // Sign-in and connection state live in the Settings page's Codex group.
  assert_true(opened.management_dialog is Some(Settings(Engine)))
  // A placeholder pick is a doorway, not a model: nothing was selected.
  assert_true(opened.default_agent is OpenSeekAgent)
}

///|
test "Codex threads share the Projects section's project rows" {
  let codex = @codex.State::from_thread_snapshot({
    "thread": {
      "id": "codex-thread-1",
      "cwd": "/work",
      "projectRoot": "/work",
      "preview": "Codex task",
      "updatedAt": 2000,
      "turns": [],
    },
  })
  let model = { ..test_model(), codex, screen: Codex, }.with_dev(dev => {
    ..dev,
    sessions: [
      {
        id: "desktop-newer",
        title: Some("after the Codex task"),
        workspace: @interop.ChannelId::Local.test_project(),
        workspace_name: "work",
        updated_at_ms: Some(3_000_000.0),
        model_settings: None,
        pull_requests: [],
      },
      {
        id: "desktop-older",
        title: Some("before the Codex task"),
        workspace: @interop.ChannelId::Local.test_project(),
        workspace_name: "work",
        updated_at_ms: Some(1_000_000.0),
        model_settings: None,
        pull_requests: [],
      },
    ],
  })
  let dev = model.dev()
  let project = model.work_sidebar_projects(
    dev,
    model.codex_sidebar_context(dev),
  )[0].project_input()
  // The fixture's unsent OpenSeek chat is represented by its project rather
  // than a child row. Durable history still interleaves newest-first across
  // both agents.
  let order = project.conversations.map(row => row.id.conversation())
  assert_eq(order, ["desktop-newer", "codex-thread-1", "desktop-older"])
  assert_true(project.conversations[1].id.source() is @conversation.CodexLive)
  assert_true(project.conversations[1].nested)
  // With the Codex page on screen, its active task claims the activation.
  assert_eq(project.activation, Some("codex-thread-1"))
  assert_eq(model.sidebar_activation(), Some((WorkMode, "codex-thread-1")))
}

///|
test "a conversation first met through a live run adopts its tier" {
  let dispatch = test_dispatch()
  // No local choice exists to contradict the run, so its tier is the best
  // evidence available — and it lands on that conversation alone, moving
  // neither the chat on screen nor the default new chats start from.
  let (_, background) = update_dev(
    dispatch,
    Started(
      run_id="r2",
      session="background-chat",
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=Some(@interop.ChannelId::Local.test_store_root()),
      submission_id=None,
    ),
    // The chat on screen sits on the page default, so the run's other tier
    // contrasts with both of the things it must not move.
    test_model().replace_conversation({
      ..test_conversation(),
      engine_model: Deepseek(V4Flash),
    }),
  )
  guard background.find_conversation(
      @interop.ChannelId::Local,
      "background-chat",
    )
    is Some(conv) else {
    fail("the background run materialized no conversation")
  }
  assert_true(conv.engine_model is Deepseek(V4Pro))
  assert_true(background.active().engine_model is Deepseek(V4Flash))
  assert_true(background.default_model is Deepseek(V4Flash))
}

///|
fn host_settings(
  provider~ : String,
  revision~ : Int32 = 0,
  has_deepseek_key~ : Bool = false,
  has_glm_key~ : Bool = false,
  has_openrouter_key~ : Bool = false,
  has_custom_key~ : Bool = false,
  custom_api_url~ : String = "",
  models~ : Array[@protocol.CustomModel] = [],
) -> HostSettings {
  HostSettings::from_status({
    revision,
    provider,
    providers: {
      "deepseek": { api_url: None, has_api_key: has_deepseek_key, },
      "glm": { api_url: None, has_api_key: has_glm_key, },
      "openrouter": { api_url: None, has_api_key: has_openrouter_key, },
      "custom": { api_url: Some(custom_api_url), has_api_key: has_custom_key, },
    },
    followup_behavior: "steer",
    prompt_source: "builtin_moonbit_guide",
    custom_prompt: "",
    models,
  })
}

///|
test "the OpenRouter provider restores independently of Custom" {
  let restored = test_model().apply_host_settings(
    Local,
    host_settings(provider="openrouter", has_openrouter_key=true),
  )
  assert_true(restored.api_provider() is OpenRouter)
  assert_true(restored.api_ready())
}

///|
test "host settings edits wait for the focused host snapshot" {
  let dispatch = test_dispatch()
  // Model a queued DOM message from the old Settings page after focus already
  // moved. The loading mirror is authoritative: none of these stale events
  // may be applied to the replacement host.
  let loading = {
    ..test_model().with_host_settings(_ => HostSettingsMirror::loading()),
    setup_api_key: "old-device-key",
  }
  let messages : Array[Msg] = [
    SetupApiKeyChanged("queued-key"),
    ProviderChanged("custom"),
    CustomApiUrlChanged("https://new.example/chat"),
    SaveApiKey,
  ]
  for message in messages {
    let (_, once) = update(dispatch, message, loading)
    let (_, twice) = update(dispatch, message, loading)
    assert_true(once.host_settings_mirror() == HostSettingsMirror::loading())
    assert_eq(once.setup_api_key, loading.setup_api_key)
    assert_true(twice.host_settings_mirror() == HostSettingsMirror::loading())
    assert_eq(twice.setup_api_key, loading.setup_api_key)
  }
}

///|
test "an unusable first settings snapshot opens the setup modal" {
  let dispatch = test_dispatch()
  // A hosted-provider value left by an older build parses as the BYOK
  // default: keyless DeepSeek, which needs setup.
  let (_, zero_config) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="openseek"),
      connection_generation=None,
    ),
    test_model(),
  )
  assert_true(zero_config.screen is Chat)
  assert_true(zero_config.api_setup_open)
  assert_true(zero_config.api_provider() is Deepseek)
  assert_true(zero_config.display_status() is ApiKeyRequired)
  let (_, keyless) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="deepseek"),
      connection_generation=None,
    ),
    test_model(),
  )
  assert_true(keyless.screen is Chat)
  assert_true(keyless.api_setup_open)
  assert_true(keyless.display_status() is ApiKeyRequired)
  let (_, restored) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="deepseek", has_deepseek_key=true),
      connection_generation=None,
    ),
    test_model(),
  )
  assert_true(restored.screen is Chat)
  assert_true(!restored.api_setup_open)
  assert_true(restored.test_endpoint().config(Deepseek).has_api_key)
}

///|
test "the setup modal tracks endpoint usability without toasts" {
  let dispatch = test_dispatch()
  let (_, keyless) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="deepseek"),
      connection_generation=None,
    ),
    test_model(),
  )
  assert_true(keyless.api_setup_open)
  // The modal is the announcement; a toast under it would double-signal.
  assert_eq(keyless.notifications.length(), 0)
  // A snapshot that is usable closes the modal.
  let (_, ready) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="deepseek", has_deepseek_key=true),
      connection_generation=None,
    ),
    { ..test_model(), api_setup_open: true, },
  )
  assert_true(!ready.api_setup_open)
  assert_eq(ready.notifications.length(), 0)
  // A later change that breaks a usable endpoint reopens the modal.
  let (_, broken) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="custom", custom_api_url=""),
      connection_generation=None,
    ),
    test_model().with_host_endpoint(
      provider=Custom,
      custom_api_url="https://ok.example/chat",
    ),
  )
  assert_true(broken.api_setup_open)
  // "Not now" dismisses; an unrelated payload that leaves the endpoint
  // unusable does not re-announce it.
  let (_, dismissed) = update(dispatch, DismissApiSetup, {
    ..broken,
    api_setup_open: true,
  })
  assert_true(!dismissed.api_setup_open)
  let (_, still) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="deepseek"),
      connection_generation=None,
    ),
    dismissed,
  )
  assert_true(!still.api_setup_open)
  // Opening Settings from the gear closes the modal.
  let (_, on_settings) = update(dispatch, OpenSetup, {
    ..broken,
    api_setup_open: true,
  })
  assert_true(on_settings.management_dialog is Some(Settings(General)))
  assert_true(!on_settings.api_setup_open)
  // Breaking while the Settings page is open does not pop the modal over
  // the form; the guide there already explains it.
  let (_, mid_edit) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="custom", custom_api_url=""),
      connection_generation=None,
    ),
    {
      ..test_model().with_host_endpoint(
        provider=Custom,
        custom_api_url="https://ok.example/chat",
      ),
      management_dialog: Some(Settings(Engine)),
    },
  )
  assert_true(!mid_edit.api_setup_open)
}

///|
test "switching to a provider missing its key or URL opens the setup modal" {
  let dispatch = test_dispatch()
  // The BYOK fixture is ready (a key is saved); switching to Custom with
  // no URL takes the endpoint from usable to not. Off the Settings page
  // the setup modal is the announcement — no toast underneath it.
  let (_, switched) = update(dispatch, ProviderChanged("custom"), test_model())
  assert_true(switched.api_provider() is Custom)
  assert_true(switched.api_setup_open)
  assert_eq(switched.notifications.length(), 0)
  // A switch that stays usable stays quiet.
  let (_, kept) = update(
    dispatch,
    ProviderChanged("deepseek"),
    test_model().with_host_endpoint(
      provider=Custom,
      custom_api_url="https://ok.example/chat",
    ),
  )
  assert_true(!kept.api_setup_open)
  // Switching back to a provider the stored key makes usable retires the
  // modal that the break opened.
  let (_, back) = update(dispatch, ProviderChanged("deepseek"), switched)
  assert_true(back.api_provider() is Deepseek)
  assert_true(!back.api_setup_open)
}

///|
test "the GLM provider aligns only a fresh chat to its model family" {
  let dispatch = test_dispatch()
  let (_, glm) = update(
    dispatch,
    ProviderChanged("glm"),
    test_model().with_host_endpoint(glm_key_saved=true),
  )
  assert_true(glm.api_provider() is Glm)
  assert_true(glm.default_model is Glm(G53))
  assert_true(glm.active().engine_model is Glm(G53))
  // GLM's forced-thinking default is the shared low wire value, independent
  // from the High preference DeepSeek keeps.
  assert_true(glm.reasoning_for(glm.active().engine_model) is ThinkingOff)
  assert_true(glm.openseek_reasoning is ThinkingHigh)
  // A host snapshot on a later launch performs the same alignment even
  // though the page-local model preference loads before host settings do.
  let (_, restored) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="glm", has_glm_key=true),
      connection_generation=None,
    ),
    test_model(),
  )
  assert_true(restored.default_model is Glm(G53))
  assert_true(restored.active().engine_model is Glm(G53))
  // Startup is order-independent: if the host's GLM snapshot arrives before
  // localStorage, the later DeepSeek model preference cannot reintroduce a
  // mismatched fresh chat.
  let (_, preferences_after_host) = update(
    dispatch,
    SettingsLoaded(
      notification_corner=None,
      tree_layout=None,
      theme=None,
      font_size=None,
      fps_overlay_enabled=false,
      minimal_transcript=false,
      model=Some("deepseek-v4-pro"),
      conversation_approvals=None,
      agent=None,
      codex_model=None,
      codex_effort=None,
      openseek_effort=None,
      glm_effort=None,
    ),
    restored,
  )
  assert_true(preferences_after_host.default_model is Glm(G53))
  assert_true(preferences_after_host.active().engine_model is Glm(G53))
  // Once a conversation has begun, its pinned model remains explicit and
  // visible for the user to change rather than being rewritten by Settings.
  let (_, running) = update(dispatch, ProviderChanged("glm"), running_model())
  assert_true(running.api_provider() is Glm)
  assert_true(running.default_model is Glm(G53))
  assert_true(running.active().engine_model is Deepseek(V4Pro))
  assert_true(running.display_status() is Running)
}

///|
fn model_with_custom_entries() -> Model {
  let entries : Array[@protocol.CustomModel] = [
    {
      id: "gemini-4-hydrogen",
      label: Some("Gemini 4 Hydrogen"),
      context_window: @protocol.DefaultCustomModelContextWindow,
    },
    {
      id: "gemini-4-neon",
      label: None,
      context_window: @protocol.DefaultCustomModelContextWindow,
    },
  ]
  test_model().with_host_settings(mirror => {
    let current = mirror.current.unwrap_or(host_settings(provider="deepseek"))
    { ..mirror, current: Some({ ..current, models: entries, }), }
  })
}

///|
test "switching to and from the custom provider aligns fresh chats and guards unserved models" {
  let dispatch = test_dispatch()
  let custom_ready = model_with_custom_entries().with_host_endpoint(
    custom_api_url="https://openrouter.ai/api/v1",
    custom_key_saved=true,
  )
  // Switching to Custom aligns a fresh chat to the first saved entry.
  let (_, switched) = update(dispatch, ProviderChanged("custom"), custom_ready)
  assert_true(switched.default_model is Custom("gemini-4-hydrogen", ..))
  assert_true(switched.active().engine_model is Custom("gemini-4-hydrogen", ..))
  assert_eq(
    switched.openseek_model_chip(switched.active()).groups[0].options.map(o => {
      o.label
    }),
    ["Gemini 4 Hydrogen", "gemini-4-neon"],
  )
  // A begun chat keeps its model visible, marked unserved, with Send disabled.
  let (_, begun_switched) = update(
    dispatch,
    ProviderChanged("custom"),
    custom_ready.replace_conversation(running_conversation()),
  )
  assert_true(begun_switched.active().engine_model is Deepseek(V4Pro))
  assert_eq(
    begun_switched.openseek_model_chip(begun_switched.active()).groups[0].options.map(o => {
        o.label
      },
    ),
    ["Gemini 4 Hydrogen", "gemini-4-neon", "DeepSeek Pro (not served here)"],
  )
  let unserved = switched.replace_conversation({
    ..test_conversation(),
    engine_model: Deepseek(V4Pro),
  })
  let unserved_input = unserved.composer_input()
  guard unserved_input.presentation.primary_action is Send(available~) else {
    fail("expected Send action")
  }
  assert_false(available)
  assert_false(unserved_input.presentation.images_enabled)
  // Switching back to DeepSeek stops a custom entry from running on a begun chat,
  // while aligning a fresh chat to DeepSeek's default.
  let on_entry = switched.replace_conversation({
    ..running_conversation(),
    engine_model: Custom(
      "gemini-4-hydrogen",
      context_window=@protocol.DefaultCustomModelContextWindow,
    ),
  })
  let (_, back_to_ds) = update(dispatch, ProviderChanged("deepseek"), on_entry)
  assert_eq(
    back_to_ds.openseek_model_chip(back_to_ds.active()).groups[0].options.map(o => {
      o.label
    }),
    ["DeepSeek Pro", "DeepSeek Flash", "Gemini 4 Hydrogen (not served here)"],
  )
  let (_, fresh_ds) = update(
    dispatch,
    ProviderChanged("deepseek"),
    switched.replace_conversation({
      ..test_conversation(),
      engine_model: Custom(
        "gemini-4-hydrogen",
        context_window=@protocol.DefaultCustomModelContextWindow,
      ),
    }),
  )
  assert_true(fresh_ds.active().engine_model is Deepseek(V4Flash))
  // A custom endpoint with no saved model disables both Send and the model menu.
  let empty = test_model().with_host_endpoint(
    provider=Custom,
    custom_api_url="https://openrouter.ai/api/v1",
    custom_key_saved=true,
  )
  guard empty.composer_input().presentation.primary_action is Send(available~) else {
    fail("expected Send action")
  }
  assert_false(available)
  assert_true(empty.openseek_model_chip(empty.active()).disabled)
}

///|
test "deleting and re-adding custom models aligns fresh chats without rewriting started ones" {
  let dispatch = test_dispatch()
  let (_, switched) = update(
    dispatch,
    ProviderChanged("custom"),
    model_with_custom_entries().with_host_endpoint(
      custom_api_url="https://openrouter.ai/api/v1",
      custom_key_saved=true,
    ),
  )
  let with_started = switched.replace_conversation({
    ..running_conversation(),
    session_id: "started-custom",
    engine_model: Custom(
      "gemini-4-hydrogen",
      context_window=@protocol.DefaultCustomModelContextWindow,
    ),
  })
  let base_settings = with_started.host_settings().unwrap()
  let status : @protocol.SettingsStatusPayload = {
    revision: base_settings.revision + 1,
    provider: "custom",
    providers: {
      "custom": {
        api_url: Some("https://openrouter.ai/api/v1/chat/completions"),
        has_api_key: true,
      },
    },
    models: [
      {
        id: "gemini-4-neon",
        label: None,
        context_window: @protocol.DefaultCustomModelContextWindow,
      },
    ],
    followup_behavior: "steer",
    prompt_source: "builtin_moonbit_guide",
    custom_prompt: "",
  }
  let (_, after_delete) = update_dev(
    dispatch,
    HostSettingsApplied(
      HostSettings::from_status(status),
      connection_generation=with_started.focused_connection_generation(),
    ),
    with_started,
  )
  assert_true(after_delete.default_model is Custom("gemini-4-neon", ..))
  assert_true(
    after_delete.find_conversation(Local, "desktop-test").unwrap().engine_model
    is Custom("gemini-4-neon", ..),
  )
  assert_true(
    after_delete.find_conversation(Local, "started-custom").unwrap().engine_model
    is Custom("gemini-4-hydrogen", ..),
  )
  let (_, emptied) = update_dev(
    dispatch,
    HostSettingsLoaded(
      HostSettings::from_status({
        ..status,
        revision: status.revision + 1,
        models: [],
      }),
      connection_generation=None,
    ),
    after_delete,
  )
  assert_true(emptied.default_model is Deepseek(V4Flash))
  let (_, readded) = update_dev(
    dispatch,
    HostSettingsLoaded(
      HostSettings::from_status({
        ..status,
        revision: status.revision + 2,
        models: [
          {
            id: "gemini-4-argon",
            label: None,
            context_window: @protocol.DefaultCustomModelContextWindow,
          },
        ],
      }),
      connection_generation=None,
    ),
    emptied,
  )
  assert_true(readded.default_model is Custom("gemini-4-argon", ..))
  assert_true(
    readded.find_conversation(Local, "desktop-test").unwrap().engine_model
    is Custom("gemini-4-argon", ..),
  )
}

///|
test "a built-in id saved under Custom runs with built-in controls and custom label" {
  let with_ds_flash = test_model()
    .with_host_settings(mirror => {
      let current = mirror.current.unwrap_or(host_settings(provider="custom"))
      {
        ..mirror,
        current: Some({
          ..current,
          models: [
            {
              id: "deepseek-flash",
              label: Some("Custom DS Flash"),
              context_window: 131_072,
            },
          ],
        }),
      }
    })
    .with_host_endpoint(
      provider=Custom,
      custom_api_url="https://gateway.example/v1",
      custom_key_saved=true,
    )
    .replace_conversation({
      ..test_conversation(),
      engine_model: Deepseek(V4Flash),
    })
  let input = with_ds_flash.composer_input()
  guard input.presentation.primary_action is Send(available~) else {
    fail("expected Send action")
  }
  assert_true(available)
  assert_true(input.presentation.images_enabled)
  assert_true(
    with_ds_flash.openseek_reasoning_chip(with_ds_flash.active()) is Some(_),
  )
  assert_eq(
    with_ds_flash.selected_model_name(Deepseek(V4Flash)),
    "Custom DS Flash",
  )
  let (_, official) = update(
    test_dispatch(),
    ProviderChanged("deepseek"),
    with_ds_flash,
  )
  assert_eq(official.selected_model_name(Deepseek(V4Flash)), "DeepSeek Flash")
}

///|
test "a dismissal survives the mirror reset a reconnect performs" {
  let dispatch = test_dispatch()
  let (_, keyless) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="deepseek"),
      connection_generation=None,
    ),
    test_model(),
  )
  let (_, dismissed) = update(dispatch, DismissApiSetup, keyless)
  // A reconnect resets the mirror to loading; the refetched snapshot must
  // not re-pop the modal on every WS flap — dismissal is the user's answer
  // for the session.
  let (_, cleared) = update_dev(dispatch, BridgeReady, dismissed)
  assert_true(!cleared.api_setup_open)
  let (_, reconnected) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="deepseek"),
      connection_generation=None,
    ),
    cleared,
  )
  assert_true(!reconnected.api_setup_open)
  // A usable endpoint re-arms the announcement: the next break prompts
  // again even after an earlier "Not now".
  let (_, ready) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="deepseek", has_deepseek_key=true),
      connection_generation=None,
    ),
    reconnected,
  )
  assert_true(!ready.api_setup_open)
  let (_, broken) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="deepseek"),
      connection_generation=None,
    ),
    ready,
  )
  assert_true(broken.api_setup_open)
}

///|
test "the composer's BYOK notice outlives a dismissal and reopens the modal" {
  let dispatch = test_dispatch()
  let (_, keyless) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="deepseek"),
      connection_generation=None,
    ),
    test_model(),
  )
  let (_, dismissed) = update(dispatch, DismissApiSetup, keyless)
  // Quiet must not mean lost: the notice stays while the endpoint is
  // unusable, dismissal or not.
  assert_true(dismissed.api_setup_banner_visible())
  // A loading mirror is not a verdict; a reconnect must not flash it.
  let (_, reconnected) = update_dev(dispatch, BridgeReady, dismissed)
  assert_true(!reconnected.api_setup_banner_visible())
  // A usable endpoint retires the notice with the modal.
  assert_true(!test_model().api_setup_banner_visible())
  // Its "Set up" reopens the modal, and reopening cancels the dismissal so
  // the next settled snapshot leaves the modal the user asked for alone.
  let (_, reopened) = update(dispatch, OpenApiSetup, dismissed)
  assert_true(reopened.api_setup_open)
  let (_, still_open) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="deepseek"),
      connection_generation=None,
    ),
    reopened,
  )
  assert_true(still_open.api_setup_open)
}

///|
test "a custom endpoint reads as usable only from a plausible URL" {
  let custom = test_model().with_host_endpoint(
    provider=Custom,
    deepseek_key_saved=false,
  )
  // A prefix mid-typing must not arm Send or retire the setup modal.
  assert_true(!custom.with_host_endpoint(custom_api_url="").api_ready())
  assert_true(!custom.with_host_endpoint(custom_api_url="h").api_ready())
  assert_true(!custom.with_host_endpoint(custom_api_url="https://").api_ready())
  assert_true(
    !custom.with_host_endpoint(custom_api_url="ftp://host").api_ready(),
  )
  assert_true(
    custom.with_host_endpoint(custom_api_url="https://host").api_ready(),
  )
  assert_true(
    custom
    .with_host_endpoint(custom_api_url=" https://host/chat/completions ")
    .api_ready(),
  )
  assert_true(
    custom
    .with_host_endpoint(custom_api_url="http://127.0.0.1:8080")
    .api_ready(),
  )
}

///|
test "clearing the mirror never leaves an orphaned setup modal" {
  // A modal left up over a loading mirror would render default data with
  // every control disabled; close it with the mirror it was showing.
  let dispatch = test_dispatch()
  let open = {
    ..test_model().with_host_endpoint(deepseek_key_saved=false),
    api_setup_open: true,
  }
  let (_, reconnected) = update_dev(dispatch, BridgeReady, open)
  assert_true(!reconnected.api_setup_open)
}

///|
test "saving from the setup modal stays on the page it opened over" {
  let dispatch = test_dispatch()
  // The modal renders over any screen; completing setup from it must not
  // yank the user to Chat.
  let over_skills = {
    ..test_model().with_host_endpoint(deepseek_key_saved=false),
    management_dialog: Some(Skills),
    api_setup_open: true,
  }
  let (_, typed) = update(dispatch, SetupApiKeyChanged("sk-test"), over_skills)
  let (_, saved) = update(dispatch, SaveApiKey, typed)
  assert_true(saved.management_dialog is Some(Skills))
  assert_true(!saved.api_setup_open)
  // A save that leaves the setup incomplete (Custom, no URL yet) keeps the
  // modal up mid-setup instead of dumping the user on Settings.
  let custom_half = {
    ..test_model().with_host_endpoint(provider=Custom, custom_api_url=""),
    api_setup_open: true,
  }
  let (_, keyed) = update(
    dispatch,
    SetupApiKeyChanged("sk-custom"),
    custom_half,
  )
  let (_, still_open) = update(dispatch, SaveApiKey, keyed)
  assert_true(still_open.screen is Chat)
  assert_true(still_open.api_setup_open)
}

///|
test "saving the key from the setup modal retires it" {
  let dispatch = test_dispatch()
  let open = {
    ..test_model().with_host_endpoint(deepseek_key_saved=false),
    api_setup_open: true,
  }
  let (_, typed) = update(dispatch, SetupApiKeyChanged("sk-test"), open)
  let (_, saved) = update(dispatch, SaveApiKey, typed)
  assert_true(saved.test_endpoint().config(Deepseek).has_api_key)
  assert_true(saved.screen is Chat)
  assert_true(!saved.api_setup_open)
  assert_eq(saved.setup_api_key, "")
}

///|
test "a settled host save that completes the setup closes the modal" {
  // A custom URL typed into the modal is saved optimistically; the host's
  // applied confirmation is what retires the modal, not mid-typing.
  let typing = {
    ..test_model()
    .with_host_endpoint(
      provider=Custom,
      custom_api_url="https://ok.example/chat",
    )
    .with_host_settings(mirror => { ..mirror, saves: 1, }),
    api_setup_open: true,
    select_menu: Some(ApiProviderMenu),
  }
  let closed = typing.flush_host_settings(Local)
  assert_true(!closed.api_setup_open)
  assert_true(closed.select_menu is None)
  // The same host reconciliation must not close the API selector when it is
  // owned by the Settings page rather than an open setup modal.
  let page = {
    ..typing,
    management_dialog: Some(Settings(Engine)),
    api_setup_open: false,
    select_menu: Some(ApiProviderMenu),
  }.flush_host_settings(Local)
  assert_true(page.select_menu == Some(ApiProviderMenu))
  // A flush that leaves the endpoint unusable keeps the modal up.
  let still = {
    ..test_model().with_host_settings(_ => {
      ..HostSettingsMirror::loading(),
      deferred: Some(host_settings(provider="deepseek")),
    }),
    api_setup_open: true,
  }
  assert_true(still.flush_host_settings(Local).api_setup_open)
}

///|
test "a background device's settings broadcast lands on its own mirror" {
  let dispatch = test_dispatch()
  let background : @interop.ChannelId = Remote("d_bg")
  let home = test_model()
  let model = {
    ..home,
    devices: [
      home.devices[0],
      { ..empty_device_state(background), bridge: Connected, },
    ],
  }
  let (_, settled) = update(
    dispatch,
    FromDevice(
      background,
      HostSettingsLoaded(
        host_settings(provider="glm", revision=3),
        connection_generation=None,
      ),
    ),
    model,
  )
  // The form (and the setup modal) keep the focused host's state.
  assert_true(settled.host_settings_mirror() == model.host_settings_mirror())
  assert_true(settled.api_ready())
  assert_true(!settled.api_setup_open)
  guard settled.device_state(background) is Some(dev) &&
    dev.host_settings.current is Some(current) else {
    fail("the background device keeps its own snapshot")
  }
  assert_true(current.endpoint.provider is Glm)
  assert_eq(current.revision, 3)
}

///|
test "host settings are deferred while this client's writes are in flight" {
  let dispatch = test_dispatch()
  let model = test_model().with_host_settings(mirror => { ..mirror, saves: 1, })
  // A broadcast (or a stale get reply) arriving mid-write must not clobber
  // the optimistic mirror.
  let (_, ignored) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="deepseek", revision=1),
      connection_generation=None,
    ),
    model,
  )
  assert_true(ignored.api_provider() is Deepseek)
  inspect(ignored.host_settings_mirror().saves, content="1")
  // The write's own reply reconciles once it is the last one out.
  let (_, settled) = update_dev(
    dispatch,
    HostSettingsApplied(
      host_settings(provider="deepseek", revision=2, has_deepseek_key=true),
      connection_generation=0,
    ),
    model,
  )
  inspect(settled.host_settings_mirror().saves, content="0")
  assert_true(settled.api_provider() is Deepseek)
  assert_true(settled.test_endpoint().config(Deepseek).has_api_key)
  assert_true(settled.host_settings() is Some({ revision: 2, .. }))
  // With more writes still out, even a reply only decrements.
  let stacked = model.with_host_settings(mirror => { ..mirror, saves: 2, })
  let (_, still_pending) = update_dev(
    dispatch,
    HostSettingsApplied(
      host_settings(provider="deepseek", revision=1),
      connection_generation=0,
    ),
    stacked,
  )
  inspect(still_pending.host_settings_mirror().saves, content="1")
  assert_true(still_pending.api_provider() is Deepseek)
}

///|
test "a newer peer broadcast beats a delayed local settings reply" {
  let dispatch = test_dispatch()
  let model = test_model()
    .with_host_settings(mirror => {
      ..mirror,
      current: mirror.current.map(current => { ..current, revision: 5, }),
    })
    .with_host_endpoint(provider=Custom)
    .with_host_settings(mirror => { ..mirror, saves: 1, })
  let (_, broadcast) = update_dev(
    dispatch,
    HostSettingsLoaded(
      host_settings(provider="deepseek", revision=7),
      connection_generation=None,
    ),
    model,
  )
  // Preserve the optimistic form until the local RPC settles.
  assert_true(broadcast.api_provider() is Custom)
  let (_, settled) = update_dev(
    dispatch,
    HostSettingsApplied(
      host_settings(provider="openseek", revision=6),
      connection_generation=0,
    ),
    broadcast,
  )
  assert_true(settled.api_provider() is Deepseek)
  assert_true(settled.host_settings() is Some({ revision: 7, .. }))
  inspect(settled.host_settings_mirror().saves, content="0")
}

///|
test "focusing a host with cached settings aligns the default model first" {
  let dispatch = test_dispatch()
  let home = test_model()
  let remote : @interop.ChannelId = Remote("d_glm")
  let model = {
    ..home,
    devices: [
      home.devices[0],
      {
        ..empty_device_state(remote),
        bridge: Connected,
        host_settings: HostSettingsMirror::loading().apply(
          host_settings(provider="glm", has_glm_key=true),
        ),
      },
    ],
    default_model: Deepseek(V4Pro),
  }
  let (_, focused) = focus_channel(dispatch, model, remote)
  assert_true(focused.api_ready())
  assert_true(focused.default_model is Glm(G53))
  // A host still loading leaves the preference for its reply to align.
  let loading = model.map_host_settings(remote, _ => {
    HostSettingsMirror::loading()
  })
  let (_, pending) = focus_channel(dispatch, loading, remote)
  assert_true(pending.default_model is Deepseek(V4Pro))
}

///|
test "a background host's provider change aligns its retained draft" {
  let dispatch = test_dispatch()
  let home = test_model()
  let remote : @interop.ChannelId = Remote("d_b")
  // The fresh Local chat stays retained while the user works on `d_b`.
  assert_true(home.composing_new_chat())
  let model = {
    ..home,
    devices: [
      home.devices[0],
      {
        ..empty_device_state(remote),
        bridge: Connected,
        host_settings: HostSettingsMirror::loading().apply(
          host_settings(provider="deepseek", has_deepseek_key=true),
        ),
      },
    ],
    focused: remote,
  }
  let (_, changed) = update(
    dispatch,
    FromDevice(
      Local,
      HostSettingsLoaded(
        host_settings(provider="glm", revision=1, has_glm_key=true),
        connection_generation=None,
      ),
    ),
    model,
  )
  guard changed.find_conversation(Local, "desktop-test") is Some(draft) else {
    fail("the retained draft stays")
  }
  assert_true(draft.engine_model is Glm(G53))
  // The default model follows the focused host, not the background one.
  assert_true(changed.default_model == model.default_model)
}

///|
test "a settings write settles on the device it was sent to" {
  let dispatch = test_dispatch()
  let home = test_model()
  let remote : @interop.ChannelId = Remote("d_b")
  // The user saved on Local twice, then moved to `d_b` while the writes
  // were out; `d_b` has a write of its own in flight.
  let model = {
    ..home,
    devices: [
      {
        ..home.devices[0],
        host_settings: { ..home.devices[0].host_settings, saves: 2, },
      },
      {
        ..empty_device_state(remote),
        bridge: Connected,
        host_settings: {
          ..HostSettingsMirror::loading().apply(
            host_settings(provider="custom", custom_api_url="https://b.example"),
          ),
          saves: 1,
        },
      },
    ],
    focused: remote,
  }
  let (_, applied) = update(
    dispatch,
    FromDevice(
      Local,
      HostSettingsApplied(
        host_settings(provider="glm", revision=7),
        connection_generation=0,
      ),
    ),
    model,
  )
  assert_true(applied.host_settings_mirror() == model.host_settings_mirror())
  guard applied.device_state(Local) is Some(home_dev) else {
    fail("Local stays connected")
  }
  assert_eq(home_dev.host_settings.saves, 1)
  assert_true(home_dev.host_settings.deferred is Some({ revision: 7, .. }))
  let (_, failed) = update(
    dispatch,
    FromDevice(
      Local,
      HostSettingsSaveFailed("old host failed", connection_generation=0),
    ),
    applied,
  )
  assert_true(failed.host_settings_mirror() == model.host_settings_mirror())
  guard failed.device_state(Local) is Some(home_dev) &&
    home_dev.host_settings.current is Some(current) else {
    fail("Local keeps its snapshot")
  }
  // The last write out flushes the newest status held for that device, and
  // the failure is still the user's to see.
  assert_eq(home_dev.host_settings.saves, 0)
  assert_true(current.endpoint.provider is Glm)
  assert_eq(failed.notifications.length(), 1)
}

///|
test "the notification-corner setting parses its wire names" {
  let dispatch = test_dispatch()
  let (_, moved) = update(
    dispatch,
    NotificationCornerChanged("top-right"),
    test_model(),
  )
  assert_true(moved.display.notification_corner is TopRight)
  let (_, unknown) = update(
    dispatch,
    NotificationCornerChanged("nowhere"),
    moved,
  )
  assert_true(unknown.display.notification_corner is BottomRight)
}

///|
test "the tree-layout setting parses its wire names" {
  let dispatch = test_dispatch()
  let (_, docked) = update(
    dispatch,
    TreeLayoutChanged("bottom-panel"),
    test_model(),
  )
  assert_true(docked.display.tree_layout is BottomPanel)
  // An unknown stored value falls back to the default right sidebar.
  let (_, unknown) = update(dispatch, TreeLayoutChanged("floating"), docked)
  assert_true(unknown.display.tree_layout is RightSidebar)
}

///|
test "update is pure: a provider change is idempotent" {
  let dispatch = test_dispatch()
  let model = {
    ..test_model().with_host_endpoint(deepseek_key_saved=false),
    setup_api_key: "typed",
  }
  let (_, once) = update(dispatch, ProviderChanged("deepseek"), model)
  let (_, twice) = update(dispatch, ProviderChanged("deepseek"), model)
  assert_true(once.api_provider() is Deepseek)
  assert_true(twice.api_provider() is Deepseek)
  inspect(once.setup_api_key, content="")
  inspect(twice.setup_api_key, content="")
  inspect(once.host_settings_mirror().saves, content="1")
  inspect(twice.host_settings_mirror().saves, content="1")
  assert_true(once.display_status() is ApiKeyRequired)
  assert_true(twice.display_status() is ApiKeyRequired)
}

///|
test "saving a key marks the active provider credential only" {
  let dispatch = test_dispatch()
  let deepseek = {
    ..test_model().with_host_endpoint(
      provider=Deepseek,
      deepseek_key_saved=false,
    ),
    setup_api_key: "  sk-new  ",
    management_dialog: Some(Settings(Engine)),
  }
  let (_, saved_deepseek) = update(dispatch, SaveApiKey, deepseek)
  assert_true(saved_deepseek.test_endpoint().config(Deepseek).has_api_key)
  assert_false(saved_deepseek.test_endpoint().config(Custom).has_api_key)
  inspect(saved_deepseek.setup_api_key, content="")
  inspect(saved_deepseek.host_settings_mirror().saves, content="1")
  // The save never navigates: a key saved on the Settings page leaves the
  // user on the form they were filling in.
  assert_true(saved_deepseek.management_dialog is Some(Settings(Engine)))
  // Each provider's flag is independent: switching to Custom and saving
  // marks only the custom credential.
  let custom = {
    ..test_model().with_host_endpoint(
      provider=Custom,
      deepseek_key_saved=false,
      custom_api_url="https://proxy.example/chat/completions",
    ),
    setup_api_key: "  sk-custom-new  ",
    management_dialog: Some(Settings(Engine)),
  }
  let (_, saved_custom) = update(dispatch, SaveApiKey, custom)
  assert_false(saved_custom.test_endpoint().config(Deepseek).has_api_key)
  assert_true(saved_custom.test_endpoint().config(Custom).has_api_key)
  assert_true(saved_custom.management_dialog is Some(Settings(Engine)))
  // A GLM key lands in the GLM slot alone.
  let glm = {
    ..test_model().with_host_endpoint(
      provider=Glm,
      deepseek_key_saved=false,
      glm_key_saved=false,
    ),
    setup_api_key: "  glm-new  ",
    management_dialog: Some(Settings(Engine)),
  }
  let (_, saved_glm) = update(dispatch, SaveApiKey, glm)
  assert_true(saved_glm.test_endpoint().config(Glm).has_api_key)
  assert_false(saved_glm.test_endpoint().config(Deepseek).has_api_key)
  assert_false(saved_glm.test_endpoint().config(Custom).has_api_key)
  assert_true(saved_glm.management_dialog is Some(Settings(Engine)))
  let openrouter = {
    ..test_model().with_host_endpoint(
      provider=OpenRouter,
      deepseek_key_saved=false,
      custom_key_saved=false,
    ),
    setup_api_key: "  sk-openrouter-new  ",
    management_dialog: Some(Settings(Engine)),
  }
  let (_, saved_openrouter) = update(dispatch, SaveApiKey, openrouter)
  assert_true(saved_openrouter.test_endpoint().config(OpenRouter).has_api_key)
  assert_false(saved_openrouter.test_endpoint().config(Deepseek).has_api_key)
}

///|
/// Conversation navigation must still work beneath Settings.
test "sidebar navigation leaves the settings page" {
  let dispatch = test_dispatch()
  let model = { ..test_model(), management_dialog: Some(Settings(Engine)), }
  let (_, next) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "s-fresh", }),
    model,
  )
  assert_true(next.screen is Chat)
}

///|
/// A `git.branch` reply for the test conversation.
fn branch_reply(
  branch : String,
  generation~ : Int32 = 0,
  session~ : String = "desktop-test",
  diffstat? : DiffStat,
  base_hint? : String,
) -> DeviceMsg {
  BranchLoaded(
    session~,
    branch=Some(branch),
    diffstat~,
    generation~,
    base_hint~,
  )
}

///|
/// A `git.pull_request` reply for the test conversation. `queried` defaults to
/// the branch asked about, which is the ordinary case: only a checkout that
/// moved mid-request makes them differ.
fn pull_request_reply(
  branch : String,
  generation~ : Int32,
  queried? : String,
  pull_request? : PullRequest,
  compare_url? : String,
) -> DeviceMsg {
  PullRequestLoaded(
    session="desktop-test",
    branch~,
    generation~,
    queried=Some(queried.unwrap_or(branch)),
    pull_request~,
    compare_url~,
  )
}

///|
/// The probe a lookup for `branch` leaves behind while it runs.
fn probing_for(
  branch : String,
  pull_request? : PullRequest,
  compare_url? : String,
) -> PullRequestProbe {
  { branch, probing: true, stale: false, pull_request, compare_url, }
}

///|
/// One pull request, varied per test by field update.
fn test_pull_request() -> PullRequest {
  {
    number: 710,
    title: "Add a changed-files explorer",
    state: PullRequestOpen,
    draft: true,
    url: "https://github.test/acme/app/pull/710",
    base: "main",
    additions: 2972,
    deletions: 287,
    changed_files: 18,
    checks: Some({ passed: 1, failed: 0, pending: 3, }),
  }
}

///|
test "a branch reply lands on its conversation and an empty one hides it" {
  let dispatch = test_dispatch()
  let stat : DiffStat = {
    added: 12,
    removed: 3,
    files: 2,
    base: Some("origin/main"),
    partial: false,
  }
  let (_, named) = update_dev(
    dispatch,
    branch_reply("feature/x", diffstat=stat),
    test_model(),
  )
  assert_true(named.active().branch is Some("feature/x"))
  assert_eq(named.active().diffstat, Some(stat))
  // A named branch is also what the pull-request lookup keys on, and the
  // lookup it issued is on record so a second reply cannot stack another.
  assert_eq(named.active().pull_request, Some(probing_for("feature/x")))
  assert_eq(named.active().pull_request_generation, 1)
  let (_, cleared) = update_dev(dispatch, branch_reply(""), named)
  assert_true(cleared.active().branch is Some(""))
  // A workspace that stopped being a repository keeps no pull request from
  // the branch it used to have — and the lookup still running for it is
  // retired rather than left holding a number the next one would reuse.
  assert_eq(cleared.active().pull_request, None)
  assert_eq(cleared.active().pull_request_generation, 2)
  let (_, overtaken) = update_dev(
    dispatch,
    pull_request_reply(
      "feature/x",
      generation=1,
      pull_request=test_pull_request(),
    ),
    cleared,
  )
  assert_eq(overtaken.active().pull_request, None)
  // A reply for an unknown session is dropped.
  let (_, ignored) = update_dev(
    dispatch,
    branch_reply("main", session="desktop-gone"),
    test_model(),
  )
  assert_true(ignored.active().branch is None)
}

///|
test "a superseded branch probe cannot put its older answer back" {
  let dispatch = test_dispatch()
  // Two probes in flight: a run's start and its finish, or either of those and
  // the popover being opened. The first is still counting untracked files.
  let (_, first) = probe_branch(
    dispatch,
    test_model(),
    @interop.ChannelId::Local,
    "desktop-test",
    None,
  )
  let (_, second) = probe_branch(
    dispatch,
    first,
    @interop.ChannelId::Local,
    "desktop-test",
    None,
  )
  assert_eq(second.active().branch_generation, 2)
  let newer : DiffStat = {
    added: 9,
    removed: 0,
    files: 1,
    base: Some("origin/main"),
    partial: false,
  }
  let (_, settled) = update_dev(
    dispatch,
    branch_reply("feature/new", generation=2, diffstat=newer),
    second,
  )
  assert_eq(settled.active().diffstat, Some(newer))
  // The slower first probe answers last, and is discarded: nothing would have
  // corrected its stale totals until the next refresh.
  let (_, overtaken) = update_dev(
    dispatch,
    branch_reply("feature/old", generation=1),
    settled,
  )
  assert_true(overtaken.active().branch is Some("feature/new"))
  assert_eq(overtaken.active().diffstat, Some(newer))
}

///|
test "a pull-request reply only lands on the branch it was asked about" {
  let dispatch = test_dispatch()
  // Measured from the base the answers below report, so settling one asks for
  // nothing further and this stays about which reply lands where.
  let (_, probing) = update_dev(
    dispatch,
    branch_reply("feature/x", base_hint="main"),
    test_model(),
  )
  let answer = test_pull_request()
  // A reply from a lookup that has since been superseded is dropped. The
  // branch name cannot decide this: a checkout that moves X → Y → X leaves two
  // lookups for X in flight at once, so which request answered is the question.
  let (_, stale) = update_dev(
    dispatch,
    pull_request_reply("feature/x", generation=0, pull_request=answer),
    probing,
  )
  assert_eq(stale.active().pull_request.unwrap().pull_request, None)
  assert_true(stale.active().pull_request.unwrap().probing)
  // The host answers about whatever `HEAD` said when it ran. An answer that
  // came back describing a different branch is filed under that branch, not
  // under the one the lookup was issued for — so the chip, which only shows a
  // probe matching the checked-out branch, does not show it against this one.
  let (_, moved) = update_dev(
    dispatch,
    pull_request_reply(
      "feature/x",
      generation=1,
      queried="feature/y",
      pull_request=answer,
    ),
    probing,
  )
  assert_eq(moved.active().pull_request.unwrap().branch, "feature/y")
  assert_eq(moved.active().settled_probe(), None)
  let (_, settled) = update_dev(
    dispatch,
    PullRequestLoaded(
      session="desktop-test",
      branch="feature/x",
      generation=1,
      queried=Some("feature/x"),
      pull_request=Some(answer),
      compare_url=None,
    ),
    probing,
  )
  assert_eq(
    settled.active().pull_request,
    Some({ ..probing_for("feature/x", pull_request=answer), probing: false, }),
  )
  // Refreshing the same branch keeps that answer on screen while it re-probes,
  // so the chip does not blink on every run boundary. A new request means a new
  // number; the answer it carries is the old one's, kept only until this lookup
  // replaces it.
  let (_, refreshing) = update_dev(
    dispatch,
    branch_reply("feature/x", base_hint="main"),
    settled,
  )
  assert_eq(
    refreshing.active().pull_request,
    Some(probing_for("feature/x", pull_request=answer)),
  )
  assert_eq(refreshing.active().pull_request_generation, 2)
}

///|
test "a pull request's base is measured from as soon as it is known" {
  let dispatch = test_dispatch()
  // The first probe of a session has no pull request to ask about, so the host
  // measured from its own guess and said so.
  let guessed : DiffStat = {
    added: 2467,
    removed: 51,
    files: 24,
    base: Some("origin/main"),
    partial: false,
  }
  let (_, probing) = update_dev(
    dispatch,
    branch_reply("feature/y", diffstat=guessed),
    test_model(),
  )
  assert_eq(probing.active().diffstat_hint, None)
  let branch_generation = probing.active().branch_generation
  // The lookup comes back naming a base no local rule would have guessed: this
  // branch sits on another one, so the totals on screen are the stack's, not
  // this branch's. Settling therefore asks for another measurement.
  let stacked = { ..test_pull_request(), base: "feature/x", }
  let (_, settled) = update_dev(
    dispatch,
    pull_request_reply("feature/y", generation=1, pull_request=stacked),
    probing,
  )
  assert_true(settled.active().branch_generation > branch_generation)
  // That measurement answers with the base it was given, which is what stops
  // the next settled answer from asking again.
  let measured : DiffStat = {
    ..guessed,
    added: 41,
    base: Some("origin/feature/x"),
  }
  let (_, remeasured) = update_dev(
    dispatch,
    branch_reply(
      "feature/y",
      generation=settled.active().branch_generation,
      diffstat=measured,
      base_hint="feature/x",
    ),
    settled,
  )
  assert_eq(remeasured.active().diffstat, Some(measured))
  assert_eq(remeasured.active().diffstat_hint, Some("feature/x"))
  let (_, quiet) = update_dev(
    dispatch,
    pull_request_reply(
      "feature/y",
      generation=remeasured.active().pull_request_generation,
      pull_request=stacked,
    ),
    remeasured,
  )
  assert_eq(
    quiet.active().branch_generation,
    remeasured.active().branch_generation,
  )
}

///|
test "a checkout that returns to a branch does not accept the older lookup" {
  let dispatch = test_dispatch()
  // X, then away to Y, then back to X: the first X lookup is still running,
  // and a second one for the same branch is now in flight beside it.
  let (_, first) = update_dev(dispatch, branch_reply("feature/x"), test_model())
  assert_eq(first.active().pull_request_generation, 1)
  let (_, away) = update_dev(dispatch, branch_reply("feature/y"), first)
  let (_, back) = update_dev(dispatch, branch_reply("feature/x"), away)
  assert_eq(back.active().pull_request_generation, 3)
  fn answered(generation : Int32, number : Int32) {
    pull_request_reply("feature/x", generation~, pull_request={
      ..test_pull_request(),
      number,
    })
  }

  fn picked(model : Model) raise {
    model.active().pull_request.unwrap().pull_request.unwrap().number
  }

  // The newer one settles first.
  let (_, settled) = update_dev(dispatch, answered(3, 710), back)
  assert_eq(picked(settled), 710)
  // The older one for the same branch arrives afterwards. Matching by name
  // would take it; matching by request does not.
  let (_, overtaken) = update_dev(dispatch, answered(1, 404), settled)
  assert_eq(picked(overtaken), 710)
}

///|
test "a reopened conversation does not accept the old record's replies" {
  let dispatch = test_dispatch()
  let (_, probing) = update_dev(
    dispatch,
    branch_reply("feature/x"),
    test_model(),
  )
  let generation = probing.active().pull_request_generation
  // Archiving and reopening the same session does not clear the record, it
  // builds a new one — counters included, which is why they cannot live there.
  let reopened = probing.replace_conversation(test_conversation())
  assert_eq(reopened.active().pull_request_generation, 0)
  let (_, again) = update_dev(dispatch, branch_reply("feature/x"), reopened)
  assert_true(again.active().pull_request_generation > generation)
  // The lookup the first record left running answers now, for a checkout the
  // reopened conversation has not confirmed anything about yet.
  let (_, late) = update_dev(
    dispatch,
    pull_request_reply(
      "feature/x",
      generation~,
      pull_request=test_pull_request(),
    ),
    again,
  )
  assert_eq(late.active().pull_request.unwrap().pull_request, None)
}

///|
test "a refresh during a lookup is run afterwards, not dropped" {
  let dispatch = test_dispatch()
  let refresh = branch_reply("feature/x")
  let (_, probing) = update_dev(dispatch, refresh, test_model())
  assert_true(probing.active().pull_request.unwrap().probing)
  // A run finishing while the run-start lookup is still in flight does not
  // stack a second request — but the answer it is waiting on was gathered
  // before that run's work, so it must not be the last word either.
  let (_, queued) = update_dev(dispatch, refresh, probing)
  assert_eq(
    queued.active().pull_request,
    Some({ ..probing_for("feature/x"), stale: true, }),
  )
  // Settling that lookup therefore issues another rather than leaving the
  // composer describing the repository as it was when the run started.
  let compare = "https://github.test/acme/app/compare/feature/x"
  let (_, followed) = update_dev(
    dispatch,
    pull_request_reply("feature/x", generation=1, compare_url=compare),
    queued,
  )
  guard followed.active().pull_request is Some(probe) else {
    fail("the queued refresh dropped the probe")
  }
  assert_true(probe.probing)
  assert_false(probe.stale)
  // Its answer stays on screen while the follow-up runs.
  assert_true(probe.compare_url is Some(_))
  // With nothing queued, settling is the end of it.
  let (_, quiet) = update_dev(
    dispatch,
    pull_request_reply("feature/x", generation=1),
    probing,
  )
  assert_false(quiet.active().pull_request.unwrap().probing)
  // A queued retry after an answer about a branch the checkout has left drops
  // that answer instead of relabelling it: carrying it over would reintroduce
  // exactly the mismatch the reply's own branch is there to prevent. The retry
  // is a new request, so it carries the next number.
  let (_, elsewhere) = update_dev(
    dispatch,
    pull_request_reply(
      "feature/x",
      generation=1,
      queried="feature/y",
      pull_request=test_pull_request(),
    ),
    queued,
  )
  assert_eq(elsewhere.active().pull_request, Some(probing_for("feature/x")))
  assert_eq(elsewhere.active().pull_request_generation, 2)
}

///|
test "custom select menus switch and dismiss deterministically" {
  let dispatch = test_dispatch()
  let base = test_model()
  let (_, opened) = update(dispatch, ToggleSelectMenu(OpenSeekModelMenu), base)
  assert_true(opened.select_menu == Some(OpenSeekModelMenu))
  // The transition is pure: replaying the same message against the same
  // model produces the same open menu rather than consulting DOM state.
  let (_, replayed) = update(
    dispatch,
    ToggleSelectMenu(OpenSeekModelMenu),
    base,
  )
  assert_true(replayed.select_menu == opened.select_menu)
  let (_, switched) = update(
    dispatch,
    ToggleSelectMenu(OpenSeekReasoningMenu),
    opened,
  )
  assert_true(switched.select_menu == Some(OpenSeekReasoningMenu))
  let (_, closed) = update(dispatch, CloseSelectMenu, switched)
  assert_true(closed.select_menu is None)
  let (_, closed_again) = update(dispatch, CloseSelectMenu, closed)
  assert_true(closed_again.select_menu is None)
  // Selecting a valid row closes the popup in the same state transition that
  // applies the value; no native menu is left to close itself afterwards.
  let (_, reopened) = update(
    dispatch,
    ToggleSelectMenu(OpenSeekModelMenu),
    closed_again,
  )
  let (_, picked) = update(
    dispatch,
    ModelPicked("openseek:deepseek-v4-flash", draft={
      task: "",
      mentions: [],
      images: [],
    }),
    reopened,
  )
  assert_true(picked.select_menu is None)
  let (_, reasoning_open) = update(
    dispatch,
    ToggleSelectMenu(OpenSeekReasoningMenu),
    picked,
  )
  let (_, effort_picked) = update(
    dispatch,
    OpenSeekEffortPicked("high"),
    reasoning_open,
  )
  assert_true(effort_picked.select_menu is None)
  let (_, settings_open) = update(
    dispatch,
    ToggleSelectMenu(ThemeMenu),
    effort_picked,
  )
  assert_true(settings_open.select_menu == Some(ThemeMenu))
  let (_, theme_picked) = update(dispatch, ThemeChanged("dark"), settings_open)
  assert_true(theme_picked.display.theme is Dark)
  assert_true(theme_picked.select_menu is None)
  let (_, open_before_switch) = update(
    dispatch,
    ToggleSelectMenu(OpenSeekModelMenu),
    theme_picked,
  )
  let (_, context_switched) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "desktop-other", }),
    open_before_switch,
  )
  assert_true(context_switched.select_menu is None)
}

///|
test "a covering overlay dismisses an open custom select" {
  let dispatch = test_dispatch()
  let base = { ..test_model(), select_menu: Some(OpenSeekModelMenu), }
  let (_, lost) = update(
    dispatch,
    FromDevice(Local, BridgeUnavailable("bridge stopped")),
    base,
  )
  assert_true(lost.bridge_state() is BridgeLost(_))
  assert_true(lost.select_menu is None)
}

///|
test "GLM and DeepSeek remember independent reasoning choices" {
  let dispatch = test_dispatch()
  let glm = test_model().replace_conversation({
    ..test_conversation(),
    engine_model: Glm(G53),
  })
  guard glm.openseek_reasoning_chip(glm.active()) is Some(control) else {
    fail("GLM reasoning control was hidden")
  }
  assert_eq(control.selected, "no")
  assert_eq(control.options[0].label, "Low")
  assert_eq(control.title, "Reasoning effort: Low")
  // Max is not DeepSeek's default, so the two sides stay distinguishable.
  let (_, glm_max) = update(dispatch, OpenSeekEffortPicked("max"), glm)
  assert_true(glm_max.glm_reasoning is ThinkingMax)
  assert_true(glm_max.openseek_reasoning is ThinkingHigh)
  let deepseek = glm_max.replace_conversation({
    ..glm_max.active(),
    engine_model: Deepseek(V4Pro),
  })
  let (_, deepseek_off) = update(dispatch, OpenSeekEffortPicked("no"), deepseek)
  assert_true(deepseek_off.openseek_reasoning is ThinkingOff)
  assert_true(deepseek_off.glm_reasoning is ThinkingMax)
}

///|
test "the composer's git details popover toggles shut again" {
  let dispatch = test_dispatch()
  // The popover has no trigger without a branch, so a conversation that has
  // one is where this starts — the flag cannot be raised otherwise.
  let (_, on_branch) = update_dev(
    dispatch,
    branch_reply("feature/x"),
    test_model(),
  )
  assert_false(on_branch.git_details_open)
  let (_, opened) = update(dispatch, ToggleGitDetails, on_branch)
  assert_true(opened.git_details_open)
  // Opening re-probes (the command is not inspectable here), which must not
  // disturb what is already on screen: the answer stays until its reply lands.
  assert_eq(opened.active().pull_request, on_branch.active().pull_request)
  assert_eq(opened.active().diffstat, on_branch.active().diffstat)
  let (_, closed) = update(dispatch, ToggleGitDetails, opened)
  assert_false(closed.git_details_open)
  // Switching conversations closes it, and so does the branch going away under
  // the conversation on screen. Neither produces a click for the dismissal
  // listener to see, and with no chip rendered nothing is left to click the
  // popover shut — the flag would go on hiding the native browser with no
  // visible cause.
  let (_, switched) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "desktop-other", }),
    opened,
  )
  assert_eq(switched.active_session, "desktop-other")
  assert_false(switched.git_details_open)
  let (_, lost) = update_dev(
    dispatch,
    branch_reply("", generation=opened.active().branch_generation),
    opened,
  )
  assert_false(lost.active().shows_git_chip())
  assert_false(lost.git_details_open)
  // Dismissal is idempotent where the toggle is not: the click that closes the
  // popover also reaches whatever it landed on, and a second dismissal — from
  // a page that dispatched one on its own — must not bring it back.
  let (_, dismissed) = update(dispatch, CloseGitDetails, opened)
  assert_false(dismissed.git_details_open)
  let (_, still_closed) = update(dispatch, CloseGitDetails, dismissed)
  assert_false(still_closed.git_details_open)
}

///|
test "right-panel menu closes without reopening on a second dismissal" {
  let dispatch = test_dispatch()
  // Right-panel actions update the root's single visibility state directly.
  let (_, docked) = update(dispatch, ToggleRightPanel, desktop_model())
  // The empty strip is the launcher's deliberate open state. A delayed close
  // for a tab that is already gone must not collapse that surface.
  let (_, empty) = update(
    dispatch,
    Dock(TabClosed(@dock.DockTab::FilePicker)),
    docked,
  )
  assert_true(empty.right_panel_open)
  let (_, menued) = update(dispatch, ToggleRightPanelMenu, empty)
  assert_true(menued.right_panel_menu_open)
  let (_, unmenued) = update(dispatch, CloseRightPanelMenu, menued)
  assert_false(unmenued.right_panel_menu_open)
  let (_, unmenued_twice) = update(dispatch, CloseRightPanelMenu, unmenued)
  assert_false(unmenued_twice.right_panel_menu_open)
  let (_, expanded) = update(dispatch, ToggleRightPanelExpanded, unmenued_twice)
  assert_true(expanded.right_panel_expanded)
  assert_false(expanded.right_panel_menu_open)
  let (_, restored) = update(dispatch, ToggleRightPanelExpanded, expanded)
  assert_false(restored.right_panel_expanded)
  let (_, expanded_again) = update(dispatch, ToggleRightPanelExpanded, restored)
  let (_, hidden) = update(dispatch, ToggleRightPanel, expanded_again)
  assert_false(hidden.right_panel_open)
  assert_false(hidden.right_panel_expanded)
  let (_, still_hidden) = update(dispatch, ToggleRightPanelExpanded, hidden)
  assert_true(still_hidden == hidden)
}

///|
test "right-panel menu closes when the dock owner changes" {
  let model = desktop_model()
    .with_listed(["desktop-test", "other"])
    .test_open_dock_conversation("desktop-test")
  let menued = { ..model, right_panel_open: true, right_panel_menu_open: true, }
  let switched = menued.test_open_dock_conversation("other")
  assert_eq(switched.dock_owner().session(), "other")
  assert_false(switched.right_panel_menu_open)
}

///|
/// An archived row in `channel`'s fixture project store — where the fixture
/// conversation's record lives, so an archive fact about it addresses that
/// same durable identity.
fn archived_item(
  id : String,
  channel~ : @interop.ChannelId = Local,
) -> @transcript.SessionListItem {
  {
    id,
    title: Some(""),
    workspace: channel.test_project(),
    workspace_name: "work",
    updated_at_ms: None,
    model_settings: None,
    pull_requests: [],
  }
}

///|
/// An archived row in `test_project` — the store the fixture conversation
/// lives in, so an archive fact about it addresses the same durable identity.
fn placed_archived_item(id : String) -> @transcript.SessionListItem {
  {
    id,
    title: Some(""),
    workspace: @interop.ChannelId::Local.test_project(),
    workspace_name: "work",
    updated_at_ms: None,
    model_settings: None,
    pull_requests: [],
  }
}

///|
test "opening an archived row creates a read-only transcript owner" {
  let dispatch = test_dispatch()
  let item = archived_item("desktop-archived")
  let model = test_model().with_dev(dev => { ..dev, archived: [item], })
  let open = OpenArchivedSession(
    @interop.ChannelId::Local,
    session=item.id,
    workspace=item.workspace,
  )
  let (_, loading) = update(dispatch, open, model)
  inspect(loading.active_session, content="desktop-archived")
  assert_true(loading.active().record is ArchivedRecord)
  guard loading.active().sync is Reloading(generation=1, attempt=1, ..) else {
    fail("the archived transcript did not begin its first read")
  }
  assert_true(
    loading.loading_conversation
    is Some({ channel: Local, session: "desktop-archived", }),
  )
  // Re-selecting the same row stays single-flight; it does not mint a second
  // generation that could overtake the first archived snapshot.
  let (_, selected_again) = update(dispatch, open, loading)
  guard selected_again.active().sync is Reloading(generation=1, ..) else {
    fail("re-selecting an archived row replaced the in-flight generation")
  }
}

///|
test "switching same-id archived stores fences the first transcript load" {
  let dispatch = test_dispatch()
  let first = @interop.ChannelId::Local.test_resource("/first")
  let second = @interop.ChannelId::Local.test_resource("/second")
  let first_item : @transcript.SessionListItem = {
    ..archived_item("desktop-shared"),
    workspace: first,
    workspace_name: "first",
    updated_at_ms: None,
  }
  let second_item : @transcript.SessionListItem = {
    ..first_item,
    workspace: second,
    workspace_name: "second",
    updated_at_ms: None,
  }
  let model = test_model().with_dev(dev => {
    ..dev,
    archived: [first_item, second_item],
    projects: [first, second],
  })
  let (_, loading_first) = update(
    dispatch,
    OpenArchivedSession(
      @interop.ChannelId::Local,
      session=first_item.id,
      workspace=first_item.workspace,
    ),
    model,
  )
  guard loading_first.active().sync is Reloading(generation=1, ..) else {
    fail("the first archived store did not begin loading")
  }
  assert_eq(loading_first.active().workspace, Project(root=first))
  let (_, loading_second) = update(
    dispatch,
    OpenArchivedSession(
      @interop.ChannelId::Local,
      session=second_item.id,
      workspace=second_item.workspace,
    ),
    loading_first,
  )
  guard loading_second.active().sync is Reloading(generation=2, ..) else {
    fail("the second archived store reused the first request generation")
  }
  assert_eq(loading_second.active().workspace, Project(root=second))
  let (_, stale_first) = update_dev(
    dispatch,
    SessionLoaded(
      session=first_item.id,
      items=[
        {
          kind: Assistant(
            reasoning=None,
            prose=Some("first store answer"),
            calls=[],
            replay=false,
            finished=false,
            end_sequence=None,
          ),
          ts: None,
          sequence: Some(1),
        },
      ],
      watermark=1,
      goal=None,
      goal_markers=[],
      prediction=None,
      generation=1,
    ),
    loading_second,
  )
  inspect(stale_first.active().messages.length(), content="0")
  assert_eq(stale_first.active().workspace, Project(root=second))
  let (_, loaded_second) = update_dev(
    dispatch,
    SessionLoaded(
      session=second_item.id,
      items=[
        {
          kind: Assistant(
            reasoning=None,
            prose=Some("second store answer"),
            calls=[],
            replay=false,
            finished=false,
            end_sequence=None,
          ),
          ts: None,
          sequence: Some(1),
        },
      ],
      watermark=1,
      goal=None,
      goal_markers=[],
      prediction=None,
      generation=2,
    ),
    stale_first,
  )
  inspect(loaded_second.active().messages.length(), content="1")
  assert_eq(
    loaded_second.active().messages[0].text(),
    Some("second store answer"),
  )
}

///|
test "archived transcripts reject record-changing actions in update" {
  let dispatch = test_dispatch()
  let archived = {
    ..test_conversation(),
    record: ArchivedRecord,
    task: "must stay unsent",
    controls: {
      ..test_conversation().controls,
      edit: Some({ draft: "must stay unset", }),
    },
  }
  let model = test_model().replace_conversation(archived)
  let (_, sent) = update(dispatch, Send, model)
  assert_true(sent.active().run is NoRun(ended=None))
  inspect(sent.active().task, content="must stay unsent")
  let (_, goal) = update(dispatch, SubmitGoal, model)
  assert_true(goal.active().controls.pending is None)
  assert_true(goal.active().controls.edit is Some(_))
  let (_, compacted) = run_slash_command(dispatch, model, "compact")
  assert_true(compacted.active().controls.compaction is NotCompacting)
  inspect(compacted.active().task, content="must stay unsent")
}

///|
test "an archived snapshot stays open across archived-list reconciliation" {
  let dispatch = test_dispatch()
  let item = archived_item("desktop-archived")
  let model = test_model().with_dev(dev => { ..dev, archived: [item], })
  let (_, loading) = update(
    dispatch,
    OpenArchivedSession(
      @interop.ChannelId::Local,
      session=item.id,
      workspace=item.workspace,
    ),
    model,
  )
  let (_, loaded) = update_dev(
    dispatch,
    SessionLoaded(
      goal=None,
      goal_markers=[],
      prediction=None,
      session=item.id,
      items=[
        {
          kind: Assistant(
            reasoning=None,
            prose=Some("archived answer"),
            calls=[],
            replay=false,
            finished=false,
            end_sequence=None,
          ),
          ts: None,
          sequence: Some(1),
        },
      ],
      watermark=1,
      generation=1,
    ),
    loading,
  )
  assert_true(loaded.active().record is ArchivedRecord)
  assert_eq(loaded.active().messages[0].text(), Some("archived answer"))
  let (_, reconciled) = update(dispatch, archived_loaded([item]), loaded)
  inspect(reconciled.active_session, content="desktop-archived")
  assert_true(reconciled.active().record is ArchivedRecord)
  assert_eq(reconciled.active().messages[0].text(), Some("archived answer"))
}

///|
test "unarchiving an open transcript fences its archived snapshot" {
  let dispatch = test_dispatch()
  let item = archived_item("desktop-archived")
  let archived = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      item.id,
      @interop.ChannelId::Local.test_project(),
    ),
    record: ArchivedRecord,
    messages: [
      {
        kind: Assistant(
          reasoning=None,
          prose=Some("visible archived answer"),
          calls=[],
          replay=false,
          finished=false,
          end_sequence=None,
        ),
        ts: None,
        sequence: Some(1),
      },
    ],
    watermark: 1,
  }
  let model = {
    ..test_model()
    .replace_conversation(archived)
    .with_dev(dev => { ..dev, archived: [item], }),
    active_session: item.id,
    transcript_request_generation: 1,
  }
  let (_, restoring) = update_dev(
    dispatch,
    SessionsChanged(
      change="unarchived",
      key={ session: item.id, workspace: item.workspace, },
      fresh_session=None,
    ),
    model,
  )
  assert_true(restoring.active().record is LiveRecord)
  guard restoring.active().sync is Reloading(generation=2, ..) else {
    fail("unarchive did not fence the archived read with a live generation")
  }
  let (_, stale) = update_dev(
    dispatch,
    SessionLoaded(
      goal=None,
      goal_markers=[],
      prediction=None,
      session=item.id,
      items=[
        {
          kind: Assistant(
            reasoning=None,
            prose=Some("late archived answer"),
            calls=[],
            replay=false,
            finished=false,
            end_sequence=None,
          ),
          ts: None,
          sequence: Some(1),
        },
      ],
      watermark=1,
      generation=1,
    ),
    restoring,
  )
  assert_true(stale.active().record is LiveRecord)
  assert_eq(stale.active().messages[0].text(), Some("visible archived answer"))
}

///|
test "session.changed decoder preserves archive invalidation identity" {
  let store = @interop.ChannelId::Local.test_project()
  guard session_changed_msg(@interop.ChannelId::Local, {
      change: "archived",
      session: "desktop-old",
      workspace: store.path,
    })
    is Some(
      SessionsChanged(change="archived", key=archived, fresh_session=Some(_)),
    ) else {
    fail("archive invalidation was not decoded")
  }
  assert_true(archived == { session: "desktop-old", workspace: store, })
  guard session_changed_msg(@interop.ChannelId::Local, {
      change: "deleted",
      session: "desktop-old",
      workspace: store.path,
    })
    is Some(
      SessionsChanged(change="deleted", key=deleted, fresh_session=Some(_)),
    ) else {
    fail("delete invalidation was not decoded")
  }
  assert_true(deleted == { session: "desktop-old", workspace: store, })
  // Every durable record lives in a workspace store, so a notification that
  // names none identifies no record and is refused outright.
  assert_true(
    session_changed_msg(@interop.ChannelId::Local, {
      change: "archived",
      session: "desktop-old",
      workspace: "",
    })
    is None,
  )
}

///|
test "archived deletion confirmation owns one visible conversation family" {
  let dispatch = test_dispatch()
  let parent = archived_item("desktop-parent")
  let child = archived_item("desktop-parent-sr-1")
  let model = test_model().with_dev(dev => {
    ..dev,
    archived: [parent, child, archived_item("desktop-other")],
  })
  let (_, staged) = update(
    dispatch,
    DeleteSession(
      @interop.ChannelId::Local,
      {
        session: "desktop-parent",
        workspace: @interop.ChannelId::Local.test_project(),
      },
      ArchivedRecord,
    ),
    model,
  )
  guard staged.delete_confirm is Open(HostDelete(confirm)) else {
    fail("delete confirmation was not staged")
  }
  assert_true(
    confirm.key ==
    {
      session: "desktop-parent",
      workspace: @interop.ChannelId::Local.test_project(),
    },
  )
  // The record's blank title falls back to its id: the dialog names what the
  // archived list showed, not whatever label the click happened to carry.
  assert_eq(confirm.title, "desktop-parent")
  guard confirm.target is ArchivedChat(sessions~) else {
    fail("an archived row staged a live delete")
  }
  assert_true(sessions.contains("desktop-parent"))
  assert_true(sessions.contains("desktop-parent-sr-1"))
  let (_, cancelled) = update(dispatch, CancelDeleteSession, staged)
  assert_true(cancelled.delete_confirm is Closed(_))
  let (_, cancelled_twice) = update(dispatch, CancelDeleteSession, cancelled)
  assert_true(cancelled_twice.delete_confirm is Closed(_))
  let (_, confirmed) = update(dispatch, ConfirmDeleteSession, staged)
  assert_true(confirmed.delete_confirm is Closed(_))
  assert_eq(confirmed.dev().archived_request_generation, 1)
  let (_, confirmed_twice) = update(dispatch, ConfirmDeleteSession, confirmed)
  assert_eq(confirmed_twice.dev().archived_request_generation, 1)
}

///|
test "deleting a live chat asks the host first and confirms what it reported" {
  let dispatch = test_dispatch()
  let key : ArchiveRecordKey = {
    session: "desktop-parent",
    workspace: @interop.ChannelId::Local.test_project(),
  }
  let model = test_model().with_dev(dev => {
    ..dev,
    sessions: [
      placed_archived_item("desktop-parent"),
      placed_archived_item("desktop-parent-sr-1"),
    ],
    archived: [placed_archived_item("desktop-archived-only")],
  })
  // The click stages nothing by itself: the dialog waits for the host's
  // account of what goes with the chat.
  let (_, asked) = update(
    dispatch,
    DeleteSession(@interop.ChannelId::Local, key, LiveRecord),
    model,
  )
  assert_true(asked.delete_confirm is Empty)
  let clean : @protocol.CheckoutRemoval = {
    worktree: "wt-1",
    dirty_paths: [],
    dirty_path_count: 0,
  }
  let dirty : @protocol.CheckoutRemoval = {
    worktree: "wt-1",
    dirty_paths: ["notes.txt", "todo.md"],
    dirty_path_count: 5,
  }
  // An answer about a row that is not a listed live chat opens nothing — a
  // same-id archived row is a different record.
  let (_, unlisted) = update_dev(
    dispatch,
    DeleteChecked(
      key={ ..key, session: "desktop-archived-only", },
      checkout=None,
    ),
    asked,
  )
  assert_true(unlisted.delete_confirm is Empty)
  let (_, staged) = update_dev(
    dispatch,
    DeleteChecked(key~, checkout=Some(clean)),
    asked,
  )
  guard staged.delete_confirm is Open(HostDelete(confirm)) else {
    fail("the host's answer staged no confirmation")
  }
  assert_true(confirm.key == key)
  assert_eq(confirm.title, "desktop-parent")
  assert_true(confirm.target == LiveChat(checkout=Some(clean)))
  // The row stays listed until the host announces the deletion, and the
  // archived list is not this request's to refresh.
  let (_, confirmed) = update(dispatch, ConfirmDeleteSession, staged)
  assert_true(confirmed.delete_confirm is Closed(_))
  assert_eq(confirmed.dev().sessions.length(), 2)
  assert_eq(confirmed.dev().archived_request_generation, 0)
  // A checkout that turned dirty after the check comes back from the delete
  // itself, and the same dialog asks again with the changed paths. The
  // confirming click also reaches the backdrop, whose Cancel must not lose
  // that answer.
  let (_, bubbled) = update(dispatch, CancelDeleteSession, confirmed)
  let (_, refused) = update_dev(
    dispatch,
    DeleteChecked(key~, checkout=Some(dirty)),
    bubbled,
  )
  guard refused.delete_confirm is Open(HostDelete(again)) else {
    fail("a refused delete staged no second confirmation")
  }
  assert_true(again.target == LiveChat(checkout=Some(dirty)))
  assert_true(refused.archive_confirm is None)
  // A later click overtakes an earlier question. The first chat's answer
  // opens nothing, whichever order the two arrive in, so a dialog never
  // changes its chat under the pointer.
  let other : ArchiveRecordKey = { ..key, session: "desktop-parent-sr-1", }
  let (_, overtaken) = update(
    dispatch,
    DeleteSession(@interop.ChannelId::Local, other, LiveRecord),
    asked,
  )
  let (_, late) = update_dev(
    dispatch,
    DeleteChecked(key~, checkout=None),
    overtaken,
  )
  assert_true(!(late.delete_confirm is Open(_)))
  let (_, current) = update_dev(
    dispatch,
    DeleteChecked(key=other, checkout=None),
    late,
  )
  guard current.delete_confirm is Open(HostDelete(latest)) else {
    fail("the latest question staged no confirmation")
  }
  assert_true(latest.key == other)
  let (_, stale) = update_dev(
    dispatch,
    DeleteChecked(key~, checkout=Some(dirty)),
    current,
  )
  assert_true(stale.delete_confirm == current.delete_confirm)
  // Nothing reopens after Cancel: an answer opens its dialog once.
  let (_, cancelled) = update(dispatch, CancelDeleteSession, current)
  let (_, reopened) = update_dev(
    dispatch,
    DeleteChecked(key=other, checkout=None),
    cancelled,
  )
  assert_true(reopened.delete_confirm is Closed(_))
}

///|
test "the delete confirmation states what the host reported" {
  let body = (target : DeleteTarget) => {
    let confirm : DeleteConfirm = {
      channel: @interop.ChannelId::Local,
      key: {
        session: "desktop-parent",
        workspace: @interop.ChannelId::Local.test_project(),
      },
      title: "Fix the parser",
      target,
    }
    confirm.message()
  }
  let plain = body(LiveChat(checkout=None))
  assert_true(plain.contains("Fix the parser"))
  assert_true(plain.contains("Project files and Git branches will remain."))
  assert_false(plain.contains("worktree"))
  assert_true(body(ArchivedChat(sessions=["desktop-parent"])) == plain)
  let clean = body(
    LiveChat(
      checkout=Some({ worktree: "wt-1", dirty_paths: [], dirty_path_count: 0, }),
    ),
  )
  assert_true(clean.contains("its worktree checkout wt-1 is removed"))
  assert_true(clean.contains("ignored files"))
  assert_false(clean.contains("uncommitted changes"))
  let dirty = body(
    LiveChat(
      checkout=Some({
        worktree: "wt-1",
        dirty_paths: ["notes.txt", "todo.md"],
        dirty_path_count: 5,
      }),
    ),
  )
  assert_true(dirty.contains("That checkout has uncommitted changes."))
  assert_true(dirty.contains("Changed paths: notes.txt, todo.md, and 3 more."))
}

///|
test "a deleted live chat leaves the screen for a fresh one" {
  let dispatch = test_dispatch()
  let item = placed_archived_item("desktop-test")
  let child = placed_archived_item("desktop-test-sr-1")
  let model = test_model().with_dev(dev => { ..dev, sessions: [item, child], })
  assert_eq(model.active_session, "desktop-test")
  let (_, deleted) = update_dev(
    dispatch,
    SessionsChanged(
      change="deleted",
      key={ session: item.id, workspace: item.workspace, },
      fresh_session=Some("desktop-fresh"),
    ),
    model,
  )
  inspect(deleted.active_session, content="desktop-fresh")
  assert_true(
    deleted.find_conversation(@interop.ChannelId::Local, "desktop-test") is None,
  )
  assert_true(deleted.dev().sessions == [child])
  // A stale whole-list reply cannot bring the row back.
  assert_true(
    deleted.archive_override(@interop.ChannelId::Local, {
      session: item.id,
      workspace: item.workspace,
    })
    is Some(ArchiveDeleted),
  )
}

///|
test "archived deletion keeps same-id rows in other stores" {
  let dispatch = test_dispatch()
  let project = @interop.ChannelId::Local.test_resource("/project")
  let unplaced = archived_item("shared")
  let project_parent : @transcript.SessionListItem = {
    ..archived_item("shared"),
    workspace: project,
    workspace_name: "project",
    updated_at_ms: None,
  }
  let project_child : @transcript.SessionListItem = {
    ..project_parent,
    id: "shared-sr-1",
  }
  // The other store's live row deliberately comes first. Store-qualified
  // active deletion must use the open conversation, not this same-id row.
  let model = {
    ..test_model()
    .replace_conversation({
      ..empty_conversation(
        @interop.ChannelId::Local,
        "shared",
        @interop.ChannelId::Local.test_project(),
      ),
      workspace: Project(root=project),
      record: ArchivedRecord,
      task: "project draft",
    })
    .with_dev(dev => {
      ..dev,
      sessions: [unplaced],
      archived: [unplaced, project_parent, project_child],
    }),
    active_session: "shared",
  }
  let key : ArchiveRecordKey = { session: "shared", workspace: project, }
  let (_, staged) = update(
    dispatch,
    DeleteSession(@interop.ChannelId::Local, key, ArchivedRecord),
    model,
  )
  guard staged.delete_confirm is Open(HostDelete(confirm)) else {
    fail("delete confirmation was not staged")
  }
  assert_true(confirm.key == key)
  guard confirm.target is ArchivedChat(sessions~) else {
    fail("an archived row staged a live delete")
  }
  assert_eq(sessions, ["shared", "shared-sr-1"])
  let response_model = staged.with_dev(dev => {
    ..dev,
    archived_request_generation: 1,
  })
  let (_, deleted) = update_dev(
    dispatch,
    ArchivedDeleted(
      key~,
      sessions~,
      items=[unplaced, project_parent, project_child],
      connection_generation=0,
      request_generation=1,
      fresh_session="desktop-fresh",
    ),
    response_model,
  )
  assert_true(deleted.dev().archived == [unplaced])
  inspect(deleted.active_session, content="desktop-fresh")
  inspect(deleted.active().task, content="")
}

///|
test "delete response tombstones a family before stale list replies" {
  let dispatch = test_dispatch()
  let parent = archived_item("desktop-parent")
  let child = archived_item("desktop-parent-sr-1")
  let other = archived_item("desktop-other")
  let model = {
    ..test_model().with_dev(dev => {
      ..dev,
      archived_request_generation: 1,
      archived: [parent, child, other],
      sessions: [parent, child],
    }),
    conversations: [
      {
        ..empty_conversation(
          @interop.ChannelId::Local,
          "desktop-parent",
          @interop.ChannelId::Local.test_project(),
        ),
        record: ArchivedRecord,
        task: "keep local draft",
      },
      empty_conversation(
        @interop.ChannelId::Local,
        "desktop-parent-sr-1",
        @interop.ChannelId::Local.test_project(),
      ),
    ],
    active_session: "desktop-parent",
  }
  let deleted_msg = ArchivedDeleted(
    key={
      session: "desktop-parent",
      workspace: @interop.ChannelId::Local.test_project(),
    },
    sessions=["desktop-parent", "desktop-parent-sr-1"],
    items=[parent, child, other],
    connection_generation=0,
    request_generation=1,
    fresh_session="desktop-fresh",
  )
  let (_, deleted) = update_dev(dispatch, deleted_msg, model)
  let (_, same_input) = update_dev(dispatch, deleted_msg, model)
  inspect(deleted.active_session, content="desktop-fresh")
  assert_eq(same_input.active_session, deleted.active_session)
  assert_eq(same_input.active().task, deleted.active().task)
  inspect(deleted.active().task, content="")
  assert_eq(deleted.dev().archived.length(), 1)
  assert_eq(deleted.dev().archived[0].id, "desktop-other")
  assert_false(deleted.dev().sessions.contains(parent))
  assert_false(deleted.dev().sessions.contains(child))
  assert_true(
    deleted.find_conversation(@interop.ChannelId::Local, "desktop-parent")
    is None,
  )
  assert_true(
    deleted.find_conversation(@interop.ChannelId::Local, "desktop-parent-sr-1")
    is None,
  )
  let (_, stale_live) = update_dev(
    dispatch,
    SessionsLoaded(
      [parent, child],
      connection_generation=0,
      request_generation=0,
    ),
    deleted,
  )
  assert_false(stale_live.dev().sessions.contains(parent))
  assert_false(stale_live.dev().sessions.contains(child))
}

///|
test "a new Started incarnation retires its exact deleted tombstone" {
  let dispatch = test_dispatch()
  let deleted_item = archived_item("desktop-recreated")
  let project = @interop.ChannelId::Local.test_resource("/project")
  let model = test_model().with_dev(dev => {
    ..dev,
    archived_request_generation: 1,
    archived: [deleted_item],
    projects: [project],
  })
  let (_, deleted) = update_dev(
    dispatch,
    ArchivedDeleted(
      key={
        session: deleted_item.id,
        workspace: @interop.ChannelId::Local.test_project(),
      },
      sessions=[deleted_item.id],
      items=[deleted_item],
      connection_generation=0,
      request_generation=1,
      fresh_session="desktop-fresh",
    ),
    model,
  )
  assert_true(
    deleted
    .dev()
    .archive_override({
      session: deleted_item.id,
      workspace: @interop.ChannelId::Local.test_project(),
    })
    is Some(ArchiveDeleted),
  )
  // A same-id creation in another store is unrelated and cannot lift the
  // tombstone selected here.
  let (_, unrelated) = update_dev(
    dispatch,
    Started(
      run_id="unrelated-run",
      session=deleted_item.id,
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=Some(
        @interop.ChannelId::Local.test_resource("/project/.openseek"),
      ),
      submission_id=None,
    ),
    deleted,
  )
  assert_true(
    unrelated
    .dev()
    .archive_override({
      session: deleted_item.id,
      workspace: @interop.ChannelId::Local.test_project(),
    })
    is Some(ArchiveDeleted),
  )
  let (_, started) = update_dev(
    dispatch,
    Started(
      run_id="recreated-run",
      session=deleted_item.id,
      model=Deepseek(V4Pro),
      max_steps=1000,
      session_root=Some(@interop.ChannelId::Local.test_store_root()),
      submission_id=None,
    ),
    deleted,
  )
  assert_true(
    started
    .dev()
    .archive_override({
      session: deleted_item.id,
      workspace: @interop.ChannelId::Local.test_project(),
    })
    is Some(ArchiveLive),
  )
  let (_, committed) = update_dev(
    dispatch,
    SessionCommitted(
      session=deleted_item.id,
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("new incarnation")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    started,
  )
  guard committed.find_conversation(@interop.ChannelId::Local, deleted_item.id)
    is Some(recreated) else {
    fail("the recreated conversation stayed hidden")
  }
  guard recreated.sync is Reloading(generation~, buffered~, ..) else {
    fail("the recreated conversation did not retain its first commit")
  }
  inspect(buffered.length(), content="1")
  inspect(buffered[0].sequence, content="1")
  let (_, reconciled) = update_dev(
    dispatch,
    SessionRefreshed(
      session=deleted_item.id,
      items=[],
      watermark=0,
      goal=None,
      goal_markers=[],
      prediction=None,
      generation~,
    ),
    committed,
  )
  guard reconciled.find_conversation(@interop.ChannelId::Local, deleted_item.id)
    is Some(recreated) else {
    fail("the recreated conversation disappeared after its snapshot")
  }
  assert_true(
    recreated.messages.any(message => message.text() == Some("new incarnation")),
  )
}

///|
test "deleted broadcast is immediate and idempotent" {
  let dispatch = test_dispatch()
  let item = archived_item("desktop-gone")
  let project = @interop.ChannelId::Local.test_resource("/project")
  let same_id_project : @transcript.SessionListItem = {
    ..item,
    workspace: project,
    workspace_name: "project",
    updated_at_ms: None,
  }
  let model = {
    ..test_model()
    .replace_conversation({
      ..empty_conversation(
        @interop.ChannelId::Local,
        "desktop-gone",
        @interop.ChannelId::Local.test_project(),
      ),
      record: ArchivedRecord,
      task: "carry this draft",
    })
    .with_dev(dev => {
      ..dev,
      sessions: [item, same_id_project],
      archived: [item, same_id_project],
    }),
    active_session: "desktop-gone",
  }
  let deleted_msg = SessionsChanged(
    change="deleted",
    key={
      session: "desktop-gone",
      workspace: @interop.ChannelId::Local.test_project(),
    },
    fresh_session=Some("desktop-fresh"),
  )
  let (_, deleted) = update_dev(dispatch, deleted_msg, model)
  let (_, same_input) = update_dev(dispatch, deleted_msg, model)
  inspect(deleted.active_session, content="desktop-fresh")
  assert_eq(same_input.active_session, deleted.active_session)
  assert_eq(same_input.active().task, deleted.active().task)
  inspect(deleted.active().task, content="")
  assert_true(
    deleted.find_conversation(@interop.ChannelId::Local, "desktop-gone") is None,
  )
  assert_false(deleted.dev().sessions.contains(item))
  assert_false(deleted.dev().archived.contains(item))
  assert_true(deleted.dev().sessions.contains(same_id_project))
  assert_true(deleted.dev().archived.contains(same_id_project))
  let (_, deleted_twice) = update_dev(dispatch, deleted_msg, deleted)
  assert_false(deleted_twice.dev().sessions.contains(item))
  assert_false(deleted_twice.dev().archived.contains(item))
}

///|
test "deleted broadcast rotates the active conversation's exact store" {
  let dispatch = test_dispatch()
  let unplaced = archived_item("shared")
  let project = @interop.ChannelId::Local.test_resource("/project")
  let project_item : @transcript.SessionListItem = {
    ..unplaced,
    workspace: project,
    workspace_name: "project",
    updated_at_ms: None,
  }
  let model = {
    ..test_model()
    .replace_conversation({
      ..empty_conversation(
        @interop.ChannelId::Local,
        "shared",
        @interop.ChannelId::Local.test_project(),
      ),
      workspace: Project(root=project),
      record: ArchivedRecord,
      task: "project draft",
    })
    .with_dev(dev => { ..dev, sessions: [unplaced], archived: [project_item], }),
    active_session: "shared",
  }
  let (_, deleted) = update_dev(
    dispatch,
    SessionsChanged(
      change="deleted",
      key={ session: "shared", workspace: project, },
      fresh_session=Some("desktop-fresh"),
    ),
    model,
  )
  inspect(deleted.active_session, content="desktop-fresh")
  inspect(deleted.active().task, content="")
  assert_true(deleted.dev().sessions == [unplaced])
  assert_true(deleted.dev().archived.is_empty())
}

///|
test "archive facts rotate the open conversation's exact store" {
  let dispatch = test_dispatch()
  let unplaced = archived_item("shared")
  let project = @interop.ChannelId::Local.test_resource("/project")
  let project_item : @transcript.SessionListItem = {
    ..unplaced,
    workspace: project,
    workspace_name: "project",
    updated_at_ms: None,
  }
  // The other store's row deliberately comes first: session_project("shared")
  // resolves to it, while the conversation actually open on screen belongs to
  // the project store being archived.
  let model = {
    ..test_model()
    .replace_conversation({
      ..empty_conversation(
        @interop.ChannelId::Local,
        "shared",
        @interop.ChannelId::Local.test_project(),
      ),
      workspace: Project(root=project),
      task: "project draft",
    })
    .with_dev(dev => { ..dev, sessions: [unplaced, project_item], }),
    active_session: "shared",
  }
  let (_, notified) = update_dev(
    dispatch,
    SessionsChanged(
      change="archived",
      key={ session: "shared", workspace: project, },
      fresh_session=Some("notification-fresh"),
    ),
    model,
  )
  inspect(notified.active_session, content="notification-fresh")
  inspect(notified.active().task, content="")
  assert_true(
    notified.find_conversation(@interop.ChannelId::Local, "shared") is None,
  )
  assert_true(notified.dev().sessions == [unplaced])
  let (_, listed) = update(dispatch, archived_loaded([project_item]), model)
  inspect(listed.active_session, content="desktop-archive-replacement")
  inspect(listed.active().task, content="")
  assert_true(
    listed.find_conversation(@interop.ChannelId::Local, "shared") is None,
  )
  assert_true(listed.dev().sessions == [unplaced])
}

///|
test "archive broadcast invalidates the active send target before list replies" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/work/archived")
  let mention : Mention = { ref_: Skill(name="draft-skill"), range: None, }
  // The open conversation, not the sidebar row below, is the store owner
  // that the archive notification must retire.
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      workspace: Project(root=workspace),
      task: "must not target archived session",
      mentions: [mention],
    })
    .with_dev(dev => {
      ..dev.with_workspace_settings(workspace, true, generation=1),
      sessions: [
        {
          ..placed_archived_item("desktop-test"),
          workspace,
          workspace_name: "archived",
          updated_at_ms: None,
        },
      ],
      worktrees: [{ project: workspace, rows: [], generation: 1, }],
    })
  let (_, invalidated) = update_dev(
    dispatch,
    SessionsChanged(
      change="archived",
      key={ session: "desktop-test", workspace, },
      fresh_session=Some("desktop-fresh"),
    ),
    model,
  )
  inspect(invalidated.active_session, content="desktop-fresh")
  assert_true(
    invalidated.find_conversation(@interop.ChannelId::Local, "desktop-test")
    is None,
  )
  inspect(invalidated.active().session_id, content="desktop-fresh")
  assert_eq(invalidated.dev().active_project, Some(workspace))
  assert_eq(invalidated.active().workspace, Project(root=workspace))
  assert_true(invalidated.active().worktree_mode)
  inspect(invalidated.active().task, content="")
  assert_true(invalidated.active().mentions.is_empty())
  assert_true(invalidated.dev().archived.any(item => item.id == "desktop-test"))
  assert_false(
    invalidated.dev().sessions.any(item => item.id == "desktop-test"),
  )
  // Even before either sidebar refresh returns, the next submit belongs to
  // the replacement conversation; no live state can target the archived id.
  let drafted = invalidated.replace_conversation({
    ..invalidated.active(),
    task: "safe replacement",
  })
  let (_, sent) = update(dispatch, Send, drafted)
  inspect(sent.active_session, content="desktop-fresh")
  inspect(sent.active().session_id, content="desktop-fresh")
  assert_true(sent.active().run is Starting(..))
  assert_true(
    sent.find_conversation(@interop.ChannelId::Local, "desktop-test") is None,
  )
}

///|
test "an archive response arriving before its notification discards the draft once" {
  let dispatch = test_dispatch()
  let model = test_model()
    .replace_conversation({ ..test_conversation(), task: "keep this draft", })
    .with_dev(dev => {
      ..dev,
      sessions: [placed_archived_item("desktop-test")],
    })
  let (_, responded) = update(
    dispatch,
    archived_loaded([placed_archived_item("desktop-test")]),
    model,
  )
  inspect(responded.active_session, content="desktop-archive-replacement")
  inspect(responded.active().task, content="")
  let (_, notified) = update_dev(
    dispatch,
    SessionsChanged(
      change="archived",
      key={
        session: "desktop-test",
        workspace: @interop.ChannelId::Local.test_project(),
      },
      fresh_session=Some("desktop-notification-replacement"),
    ),
    responded,
  )
  // The late duplicate only refreshes the tombstone; it cannot rotate the
  // fallback composer a second time.
  inspect(notified.active_session, content="desktop-archive-replacement")
  inspect(notified.active().task, content="")
}

///|
test "archiving a pending start discards its composer without ownership" {
  let dispatch = test_dispatch()
  let sent_mention : Mention = { ref_: Skill(name="sent-skill"), range: None, }
  let newer_mention : Mention = {
    ref_: Skill(name="newer-skill"),
    range: None,
  }
  let pending = {
    ..test_conversation(),
    pending_prompt: Some({
      images: [],
      submission_id: "pending-start",
      draft: "original draft",
      mentions: [sent_mention],
    }),
  }
  let model = test_model()
    .replace_conversation({
      ..pending,
      run: Starting(submission_id="pending-start"),
      task: "typed afterward",
      mentions: [newer_mention],
    })
    .with_dev(dev => {
      ..dev,
      sessions: [placed_archived_item("desktop-test")],
    })
  let (_, next) = update_dev(
    dispatch,
    SessionsChanged(
      change="archived",
      key={
        session: "desktop-test",
        workspace: @interop.ChannelId::Local.test_project(),
      },
      fresh_session=Some("desktop-restored"),
    ),
    model,
  )
  inspect(next.active_session, content="desktop-restored")
  inspect(next.active().task, content="")
  assert_true(next.active().mentions.is_empty())
  assert_true(next.active().run is NoRun(ended=None))
  inspect(next.active().pending_steers.length(), content="0")
}

///|
test "an archive notification wins over a stale live-list reply" {
  let dispatch = test_dispatch()
  let item = placed_archived_item("desktop-test")
  let model = test_model().with_dev(dev => { ..dev, sessions: [item], })
  let (_, invalidated) = update_dev(
    dispatch,
    SessionsChanged(
      change="archived",
      key={
        session: "desktop-test",
        workspace: @interop.ChannelId::Local.test_project(),
      },
      fresh_session=Some("desktop-safe"),
    ),
    model,
  )
  let (_, stale) = update(
    dispatch,
    sessions_loaded([item], request_generation=1),
    invalidated,
  )
  assert_false(stale.dev().sessions.any(current => current.id == item.id))
  assert_true(stale.dev().archived.any(current => current.id == item.id))
  inspect(stale.active_session, content="desktop-safe")
}

///|
test "a background archive removes only its channel's same-id conversation" {
  let dispatch = test_dispatch()
  let remote : @interop.ChannelId = Remote("d-remote")
  let local_conv = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      "shared",
      @interop.ChannelId::Local.test_project(),
    ),
    messages: [
      {
        kind: User(content=Content([Text("local")])),
        ts: None,
        sequence: None,
      },
    ],
  }
  let remote_conv = {
    ..empty_conversation(remote, "shared", remote.test_project()),
    messages: [
      {
        kind: User(content=Content([Text("remote")])),
        ts: None,
        sequence: None,
      },
    ],
  }
  let model = {
    ..test_model(),
    devices: [
      { ..empty_device_state(@interop.ChannelId::Local), bridge: Connected, },
      { ..empty_device_state(remote), bridge: Connected, },
    ],
    active_session: "shared",
    conversations: [local_conv, remote_conv],
  }
  let (_, next) = update(
    dispatch,
    FromDevice(
      remote,
      ArchivedLoaded(
        [archived_item("shared", channel=remote)],
        connection_generation=0,
        request_generation=0,
        fresh_session="remote-fresh",
      ),
    ),
    model,
  )
  assert_true(next.focused is Local)
  inspect(next.active_session, content="shared")
  guard next.find_conversation(@interop.ChannelId::Local, "shared")
    is Some(kept) else {
    fail("the focused same-id conversation was removed")
  }
  assert_eq(kept.messages[0].text(), Some("local"))
  assert_true(next.find_conversation(remote, "shared") is None)
}

///|
test "an unarchive notification wins over a stale archived-list reply" {
  let dispatch = test_dispatch()
  let item = archived_item("desktop-old")
  let model = test_model().with_dev(dev => { ..dev, archived: [item], })
  let (_, restored) = update_dev(
    dispatch,
    SessionsChanged(
      change="unarchived",
      key={
        session: "desktop-old",
        workspace: @interop.ChannelId::Local.test_project(),
      },
      fresh_session=None,
    ),
    model,
  )
  let (_, stale) = update(
    dispatch,
    archived_loaded([item], request_generation=1),
    restored,
  )
  assert_false(stale.dev().archived.any(current => current.id == item.id))
  assert_true(stale.dev().sessions.any(current => current.id == item.id))
}

///|
test "BridgeReady replaces archive overrides with fresh-list truth" {
  let dispatch = test_dispatch()
  let item = archived_item("desktop-old")
  let archived = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      item.id,
      @interop.ChannelId::Local.test_project(),
    ),
    record: ArchivedRecord,
    messages: [
      {
        kind: Assistant(
          reasoning=None,
          prose=Some("cached archived answer"),
          calls=[],
          replay=false,
          finished=false,
          end_sequence=None,
        ),
        ts: None,
        sequence: Some(1),
      },
    ],
    watermark: 1,
  }
  let model = {
    ..test_model()
    .with_archive_override(
      @interop.ChannelId::Local,
      {
        session: "desktop-old",
        workspace: @interop.ChannelId::Local.test_project(),
      },
      ArchiveStored,
    )
    .with_dev(dev => { ..dev, archived: [item], })
    .replace_conversation(archived),
    active_session: item.id,
  }
  let (_, ready) = update_dev(dispatch, BridgeReady, model)
  inspect(ready.dev().connection_generation, content="1")
  inspect(ready.dev().archive_overrides.length(), content="0")
  let (_, live) = update_dev(
    dispatch,
    SessionsLoaded([item], connection_generation=1, request_generation=1),
    ready,
  )
  guard live.find_conversation(@interop.ChannelId::Local, item.id)
    is Some(restored) else {
    fail("the freshly live record disappeared during reconnect")
  }
  assert_true(restored.record is LiveRecord)
  assert_true(
    live
    .dev()
    .archive_override({ session: item.id, workspace: item.workspace, })
    is Some(ArchiveLive),
  )
  guard restored.sync is Reloading(generation=2, ..) else {
    fail("fresh live-list truth did not fence the archived reload")
  }
  let (_, stale_archived) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session=item.id,
      items=[
        {
          kind: Assistant(
            reasoning=None,
            prose=Some("late archived answer"),
            calls=[],
            replay=false,
            finished=false,
            end_sequence=None,
          ),
          ts: None,
          sequence: Some(1),
        },
      ],
      watermark=1,
      generation=1,
    ),
    live,
  )
  assert_true(stale_archived.active().record is LiveRecord)
  assert_eq(
    stale_archived.active().messages[0].text(),
    Some("cached archived answer"),
  )
  let (_, live_again) = update_dev(
    dispatch,
    SessionsLoaded([item], connection_generation=1, request_generation=1),
    ready,
  )
  guard live_again.find_conversation(@interop.ChannelId::Local, item.id)
    is Some(restored_again) else {
    fail("the repeated live-list update dropped the restored record")
  }
  assert_true(restored_again.record is LiveRecord)
  guard restored_again.sync is Reloading(generation=2, ..) else {
    fail("the reconnect transition was not idempotent")
  }
  let (_, reconciled) = update_dev(
    dispatch,
    ArchivedLoaded(
      [],
      connection_generation=1,
      request_generation=1,
      fresh_session="desktop-unused",
    ),
    stale_archived,
  )
  assert_true(reconciled.dev().sessions.any(current => current.id == item.id))
  inspect(reconciled.dev().archived.length(), content="0")
  let (_, stale) = update_dev(
    dispatch,
    ArchivedLoaded(
      [item],
      connection_generation=0,
      request_generation=1,
      fresh_session="desktop-stale",
    ),
    reconciled,
  )
  inspect(stale.dev().archived.length(), content="0")
}

///|
test "an older same-connection live list cannot replace a newer reply" {
  let dispatch = test_dispatch()
  let old : @transcript.SessionListItem = {
    id: "desktop-listed",
    title: Some("old title"),
    workspace: @interop.ChannelId::Local.test_project(),
    workspace_name: "",
    updated_at_ms: None,
    model_settings: None,
    pull_requests: [],
  }
  let current = { ..old, title: Some("current title"), }
  let model = test_model().with_dev(dev => {
    ..dev,
    sessions_request_generation: 2,
  })
  let (_, newest) = update_dev(
    dispatch,
    SessionsLoaded([current], connection_generation=0, request_generation=2),
    model,
  )
  let (_, stale) = update_dev(
    dispatch,
    SessionsLoaded([old], connection_generation=0, request_generation=1),
    newest,
  )
  inspect(stale.dev().sessions.length(), content="1")
  assert_true(stale.dev().sessions[0].title is Some("current title"))
}

///|
test "an older same-connection archived list cannot replace a newer reply" {
  let dispatch = test_dispatch()
  let old : @transcript.SessionListItem = {
    id: "desktop-archived",
    title: Some("old title"),
    workspace: @interop.ChannelId::Local.test_project(),
    workspace_name: "",
    updated_at_ms: None,
    model_settings: None,
    pull_requests: [],
  }
  let current = { ..old, title: Some("current title"), }
  let model = test_model().with_dev(dev => {
    ..dev,
    archived_request_generation: 2,
  })
  let (_, newest) = update_dev(
    dispatch,
    ArchivedLoaded(
      [current],
      connection_generation=0,
      request_generation=2,
      fresh_session="desktop-unused",
    ),
    model,
  )
  let (_, stale) = update_dev(
    dispatch,
    ArchivedLoaded(
      [old],
      connection_generation=0,
      request_generation=1,
      fresh_session="desktop-unused",
    ),
    newest,
  )
  inspect(stale.dev().archived.length(), content="1")
  assert_true(stale.dev().archived[0].title is Some("current title"))
}

///|
test "an archived background session drops its live state, active stays" {
  let dispatch = test_dispatch()
  let model = {
    ..test_model(),
    conversations: [
      test_conversation(),
      empty_conversation(
        @interop.ChannelId::Local,
        "desktop-old",
        @interop.ChannelId::Local.test_project(),
      ),
    ],
  }
  let (_, next) = update(
    dispatch,
    archived_loaded([archived_item("desktop-old")]),
    model,
  )
  inspect(next.dev().archived.length(), content="1")
  inspect(next.dev().archived[0].id, content="desktop-old")
  assert_true(
    next.find_conversation(@interop.ChannelId::Local, "desktop-old") is None,
  )
  inspect(next.active_session, content="desktop-test")
}

///|
test "an archived-list reply immediately replaces the active conversation" {
  let dispatch = test_dispatch()
  let (_, next) = update(
    dispatch,
    archived_loaded([placed_archived_item("desktop-test")]),
    test_model(),
  )
  assert_true(
    next.find_conversation(@interop.ChannelId::Local, "desktop-test") is None,
  )
  inspect(next.active_session, content="desktop-archive-replacement")
  inspect(next.dev().archived[0].id, content="desktop-test")
}

///|
test "an archive failure pops a toast that a click or its timer dismisses" {
  let dispatch = test_dispatch()
  let (_, failed) = update_dev(
    dispatch,
    ArchiveFailed("zip missing"),
    test_model(),
  )
  inspect(failed.notifications.length(), content="1")
  inspect(
    failed.notifications[0].message.text(English),
    content="Archive failed: zip missing",
  )
  let id = failed.notifications[0].id
  // A stale timer (the toast is already gone) must not touch a later toast.
  let (_, dismissed) = update(dispatch, DismissNotification(id), failed)
  inspect(dismissed.notifications.length(), content="0")
  let (_, again) = update_dev(
    dispatch,
    ArchiveFailed("still missing"),
    dismissed,
  )
  let (_, expired) = update(dispatch, NotificationExpired(id), again)
  inspect(expired.notifications.length(), content="1")
  inspect(
    expired.notifications[0].message.text(English),
    content="Archive failed: still missing",
  )
}

///|
test "toast ids only ever grow, so timers and toasts stay paired" {
  let dispatch = test_dispatch()
  let (_, first) = update_dev(dispatch, ArchiveFailed("one"), test_model())
  let (_, second) = update_dev(
    dispatch,
    SessionsFailed(
      message="two",
      connection_generation=first.dev().connection_generation,
      request_generation=first.dev().sessions_request_generation,
    ),
    first,
  )
  inspect(second.notifications.length(), content="2")
  assert_true(second.notifications[0].id != second.notifications[1].id)
  inspect(second.notification_seq, content="2")
}

///|
test "the color-scheme watcher only changes a system-following theme" {
  let dispatch = test_dispatch()
  let system = { ..test_model(), system_dark: false, }
  let (_, dark) = update(dispatch, ColorSchemeChanged(true), system)
  assert_true(dark.display.theme is System)
  assert_true(dark.system_dark)
  let fixed = { ..dark, display: { ..dark.display, theme: Light, }, }
  let (_, changed_host) = update(dispatch, ColorSchemeChanged(false), fixed)
  assert_true(changed_host.display.theme is Light)
  assert_false(changed_host.system_dark)
}

///|
test "theme settings switch fixed palettes and are idempotent" {
  let dispatch = test_dispatch()
  let system = { ..test_model(), system_dark: true, }
  let (_, first) = update(dispatch, ThemeChanged("dark"), system)
  let (_, repeated) = update(dispatch, ThemeChanged("dark"), first)
  assert_true(first.display.theme is Dark)
  assert_true(repeated.display.theme is Dark)
  assert_true(first.system_dark && repeated.system_dark)
  let (_, following) = update(dispatch, ThemeChanged("system"), first)
  assert_true(following.display.theme is System)
  assert_true(following.system_dark)
  let (_, light) = update(dispatch, ThemeChanged("light"), first)
  assert_true(light.display.theme is Light)
  let (_, unchanged) = update(dispatch, ThemeChanged("unknown"), system)
  assert_true(unchanged.display.theme is System)
}

///|
test "selecting a conversation returns from the skills page to the chat" {
  let dispatch = test_dispatch()
  let (_, opened) = update(dispatch, OpenSkills, test_model())
  assert_true(opened.management_dialog is Some(Skills))

  // Re-selecting the active conversation is enough to switch back…
  let (_, back) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-test"),
    opened,
  )
  assert_true(back.screen is Chat)

  // A requested rotation also navigates; an unrelated startup callback must
  // not pull a user away from a management page or deep link.
  let (_, requested) = update(dispatch, NewChat, opened)
  let (_, rotated) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "desktop-fresh", }),
    requested,
  )
  assert_true(rotated.screen is Chat)
}

///|
test "Codex sidebar selection uses the main conversation screen" {
  let dispatch = test_dispatch()
  let codex = @codex.State::from_thread_snapshot({
    "thread": {
      "id": "codex-thread-1",
      "preview": "Shared sidebar",
      "cwd": "/work/codex-project",
      "turns": [],
    },
  })
  let wide = { ..test_model(), codex, sidebar_open: true, }
  let (_, opened) = update(dispatch, CodexOpenThread("codex-thread-1"), wide)
  assert_true(opened.screen is Codex)
  assert_true(opened.sidebar_open)
  assert_true(opened.codex.active_id() is Some("codex-thread-1"))
  assert_true(
    opened.file_panel.owner
    is Some(@interop.Host({ channel: Local, session: "codex-thread-1", })),
  )
  let workspace = @interop.ChannelId::Local.test_resource("/work/codex-project")
  guard opened.active_checkout() is Some(active) else {
    fail("selected Codex task did not project an active checkout")
  }
  assert_eq(active.owner, {
    channel: @interop.ChannelId::Local,
    session: "codex-thread-1",
  })
  assert_eq(
    active.placement.bind(value => value.checkout_root()),
    Some(workspace),
  )
  assert_true(opened.conversation_root(opened.active()) != Some(workspace))
  assert_true(file_ctx(opened).placement is Some(@interop.WorkspaceRoot(..)))
  assert_eq(
    file_ctx(opened).placement.bind(value => value.checkout_root()),
    Some(workspace),
  )
  let opened_terminal = terminal_ctx(opened)
  inspect(opened_terminal.session, content="codex-thread-1")
  assert_true(opened_terminal.placement is Some(@interop.WorkspaceRoot(..)))
  assert_eq(
    opened_terminal.placement.bind(value => value.checkout_root()),
    Some(workspace),
  )
  assert_true(opened_terminal.connected)

  // The same input and model produce the same state; the bridge call remains
  // an opaque Cmd and is not executed inside the reducer.
  let (_, opened_again) = update(
    dispatch,
    CodexOpenThread("codex-thread-1"),
    wide,
  )
  assert_true(opened_again.screen is Codex)
  assert_true(opened_again.sidebar_open)
  assert_true(opened_again.codex.active_id() is Some("codex-thread-1"))
  assert_true(
    opened_again.file_panel.owner
    is Some(@interop.Host({ channel: Local, session: "codex-thread-1", })),
  )
}

///|
test "Codex events from a background device cannot mutate the focused host" {
  let dispatch = test_dispatch()
  let model = test_model()
  let (_, next) = update(
    dispatch,
    Codex(
      channel=@interop.ChannelId::Remote("background"),
      @codex.Msg::status_changed({ "status": "ready" }),
    ),
    model,
  )
  assert_true(next.codex == model.codex)
  assert_eq(next.focused, model.focused)
}

///|
test "cwd-less Codex tasks keep Files unavailable and use scratch Terminal" {
  let codex = @codex.State::from_thread_snapshot({
    "thread": { "id": "codex-scratch-1", "preview": "No cwd yet", "turns": [] },
  })
  let model = { ..test_model(), codex, screen: Codex, }
  let files = file_ctx(model)
  inspect(files.owner.session(), content="codex-scratch-1")
  assert_true(files.placement is None)

  // The owner remains stable for async fencing. Terminal identifies the
  // host-lazy scratch group by task id without inventing a Files directory.
  let terminal = terminal_ctx(model)
  inspect(terminal.session, content="codex-scratch-1")
  assert_true(terminal.placement is Some(@interop.Scratch(root=None)))
  assert_true(terminal.connected)
}

///|
test "Codex sidebar actions close only the narrow drawer" {
  let dispatch = test_dispatch()
  let narrow = {
    ..test_model(),
    narrow: true,
    sidebar_open: true,
    screen: Chat,
  }
  let (_, opened) = update(dispatch, OpenCodex, narrow)
  assert_true(opened.screen is Codex)
  assert_false(opened.sidebar_open)

  // Opening a dialog does not turn the underlying blank chat into a
  // different destination. New chat dismisses it without replacing the draft.
  let (_, ready) = update(
    dispatch,
    Codex(
      channel=narrow.focused,
      @codex.Msg::status_changed({ "status": "ready" }),
    ),
    {
      ..narrow,
      management_dialog: Some(Settings(General)),
      default_agent: CodexAgent,
    },
  )
  let (_, creating) = update(dispatch, NewChat, ready)
  assert_true(creating.screen is Chat)
  assert_true(creating.management_dialog is None)
  assert_false(creating.sidebar_open)

  // Archiving from the shared sidebar acts on that row without changing the
  // OpenSeek conversation currently occupying the main pane.
  let (_, archiving) = update(
    dispatch,
    CodexArchiveThread("codex-thread-1"),
    narrow,
  )
  assert_true(archiving.screen is Chat)
}

///|
test "an unreadable library becomes the focused page's notice" {
  let dispatch = test_dispatch()
  let home = test_model()
  // Both devices are known, so a background reply reaches the handler proper
  // instead of being dropped for want of a device state.
  let paired = {
    ..home,
    devices: [
      home.devices[0],
      { ..empty_device_state(Remote("d_b")), bridge: Connected, },
    ],
  }
  let (_, noticed) = update(
    dispatch,
    FromDevice(Local, InstalledSkillsFailed("library unreadable")),
    paired,
  )
  assert_true(
    noticed.skills == paired.skills.with_library_error("library unreadable"),
  )

  // The page is the focused host's; a background device says nothing on it.
  let (_, quiet) = update(
    dispatch,
    FromDevice(Remote("d_b"), InstalledSkillsFailed("other host")),
    noticed,
  )
  assert_true(quiet.skills == noticed.skills)
}

///|
test "installed skills replies are scoped to their source device" {
  let dispatch = test_dispatch()
  let home = test_model()
  let focused = {
    ..home,
    devices: [
      home.devices[0],
      { ..empty_device_state(Remote("d_b")), bridge: Connected, },
    ],
    console: {
      ..home.console,
      roster: home.console.roster +
      [{ id: "d_b", name: "Device B", hostname: None, online: true, }],
    },
    focused: Remote("d_b"),
    installed_skills: [],
  }
  let old_host : Array[@skills.InstalledItem] = [
    {
      id: "old",
      name: "old",
      description: "",
      source: "old/source@1.0.0",
      registry: Some({ module_name: "old/source", }),
      builtin: false,
      enabled: true,
    },
  ]
  let errors : Array[@protocol.BuiltinSkillError] = [
    {
      registry: { module_name: "builtin/missing", },
      message: "Registry offline",
    },
  ]
  let (_, ignored) = update(
    dispatch,
    FromDevice(Local, InstalledSkillsLoaded(old_host, builtin_errors=errors)),
    focused,
  )
  assert_eq(ignored.installed_skills.length(), 0)
  assert_true(ignored.skills == focused.skills)
  let new_host : Array[@skills.InstalledItem] = [
    {
      id: "new",
      name: "new",
      description: "",
      source: "new/source@1.0.0",
      registry: Some({ module_name: "new/source", }),
      builtin: false,
      enabled: true,
    },
  ]
  let (_, applied) = update(
    dispatch,
    FromDevice(
      Remote("d_b"),
      InstalledSkillsLoaded(new_host, builtin_errors=errors),
    ),
    ignored,
  )
  assert_eq(applied.installed_skills.length(), 1)
  assert_eq(applied.installed_skills[0].id, "new")
  assert_true(
    applied.skills ==
    ignored.skills.with_builtin_errors(Host(Remote("d_b")), errors),
  )
  let (_, missing) = update(
    dispatch,
    FromDevice(Remote("d_b"), InstalledSkillsLoaded([], builtin_errors=errors)),
    applied,
  )
  assert_eq(missing.installed_skills.length(), 0)
  assert_true(missing.skills == applied.skills)
  let (_, recovered) = update(
    dispatch,
    FromDevice(
      Remote("d_b"),
      InstalledSkillsLoaded(new_host, builtin_errors=[]),
    ),
    missing,
  )
  assert_true(
    recovered.skills ==
    missing.skills.with_builtin_errors(Host(Remote("d_b")), []),
  )
  assert_true(recovered.skills != missing.skills)
}

///|
test "file editor context reports the file body actual visibility" {
  let model = test_model()
  let path = @pathx.Relative("src/main.mbt")
  let file_model = { ..model, right_panel_open: true, }.with_dock_state({
    tabs: [File(path=model.test_file(path.0))],
    active: Some(File(path=model.test_file(path.0))),
  })
  assert_true(file_ctx(file_model).panel_open)
  assert_false(file_ctx({ ..file_model, right_panel_open: false, }).panel_open)
  let picker_model = file_model.with_dock_state({
    tabs: [FilePicker],
    active: Some(FilePicker),
  })
  assert_true(file_ctx(picker_model).panel_open)
  let browser_model = file_model.with_dock_state({
    tabs: [Browser(id=1)],
    active: Some(Browser(id=1)),
  })
  assert_false(file_ctx(browser_model).panel_open)
  let launcher_model = file_model.with_dock_state(@dock.DockState::empty())
  assert_false(file_ctx(launcher_model).panel_open)
  assert_true(
    file_ctx({ ..file_model, management_dialog: Some(Skills), }).panel_open,
  )
  assert_true(
    file_ctx({ ..file_model, management_dialog: Some(Settings(General)), }).panel_open,
  )
}

///|
test "only synchronous file-open messages suppress panel reactivation" {
  let host = test_model()
  let owner : @interop.ConversationKey = {
    channel: Local,
    session: "desktop-test",
  }
  let identity : ComposerActionIdentity = {
    owner: @interop.Host(owner),
    archive_generation: 0,
  }
  assert_false(JumpToMention(0).opens_file_before_panel_reconciliation(host))
  assert_false(
    ComposerAction(
      @composer.MentionOpened(identity~, mention={
        ref_: File(path="a.mbt"),
        range: None,
      }),
    ).opens_file_before_panel_reconciliation(host),
  )
  assert_false(
    CodexComposerAction(
      @composer.MentionOpened(identity~, mention={
        ref_: File(path="a.mbt"),
        range: None,
      }),
    ).opens_file_before_panel_reconciliation(host),
  )
  assert_false(
    JumpToLocation(path="a.mbt", range=None, annotation=None).opens_file_before_panel_reconciliation(
      host,
    ),
  )
  assert_false(
    QuickOpen(@quick_open.Pick(0)).opens_file_before_panel_reconciliation(host),
  )
  assert_true(
    OpenPathResolved(
      FileOpenContext::new(owner, 1),
      Editor({ path: "a.mbt", line: Some(1), column: None, }),
    ).opens_file_before_panel_reconciliation(host),
  )
  // This only starts the asynchronous host lookup. The later OpenPathResolved is
  // the message that actually opens the document.
  assert_false(OpenFile("a.mbt").opens_file_before_panel_reconciliation(host))
  assert_false(ToggleRightPanel.opens_file_before_panel_reconciliation(host))
}

///|
test "JumpToMention opens the editor panel and selects the mention's file" {
  let dispatch = test_dispatch()
  let mention : Mention = {
    ref_: Symbol(name="parse_hover", file="src/main.mbt", line=5),
    range: Some(@common.Range(5, 1, 5, 12)),
  }
  let model = test_model().replace_conversation({
    ..test_conversation(),
    mentions: [mention],
  })
  let (_, next) = update(dispatch, JumpToMention(0), model)
  assert_false(next.right_panel_open)
  assert_true(next.dock_state().tabs.is_empty())
  let next = next.test_resolve_editor("src/main.mbt")
  assert_true(next.right_panel_open)
  assert_true(next.active_workspace_file() is Some(Relative("src/main.mbt")))
  assert_eq(next.file_panel.file_link_generation, 1)
  // The document table follows the strip: the jumped-to file has an entry.
  assert_true(next.file_panel.docs.contains(model.test_file("src/main.mbt")))
  let resource = model.test_file("pkg.generated.mbti")
  let path = resource.path
  for
    (range, annotation) in [
      (Some(@common.Range(5, 2, 8, 12)), None),
      (None, Some("review note")),
    ] {
    let modes = Map([(resource, @fileeditor.MbtiDiagram)])
    let base = {
      ..next,
      file_panel: { ..next.file_panel, mbti_view_modes: modes, },
    }
    let (_, pending) = update(
      dispatch,
      JumpToLocation(path~, range~, annotation~),
      base,
    )
    let response = OpenPathResolved(
      FileOpenContext::new(
        file_ctx(pending).owner.host().unwrap(),
        pending.file_panel.file_link_generation,
        range?,
        annotation?,
      ),
      Editor({ path, line: None, column: None, }),
    )
    let (_, opened) = update(dispatch, response, pending)
    assert_true(
      opened.file_panel.mbti_view_modes.get(resource) is Some(MbtiSource),
    )
  }
}

///|
test "directory reveal opens the explorer and keeps it open when prior files settle" {
  let dispatch = test_dispatch()
  for filename in ["report.pdf", "extensionless"] {
    let (_, pending) = update(dispatch, OpenFile(filename), test_model())
    let opened = pending.test_resolve_editor(filename)
    let owner = file_ctx(opened).owner
    let file = opened.test_file(filename)
    let file_loaded = FileEditor(
      @fileeditor.FileLoaded(
        owner~,
        epoch=opened.file_panel.request_epoch,
        path=file,
        name=filename,
        file=@fileeditor.Office(
          data_base64="JVBERi0xLjc=",
          media_type="application/pdf",
          sig="pdf:1",
        ),
        file_link_generation=Some(opened.file_panel.file_link_generation),
        review_generation=None,
        range=None,
        annotation=None,
      ),
    )
    let (_, loaded) = update(dispatch, file_loaded, opened)
    assert_true(loaded.file_panel.docs[file].state is @fileeditor.TabPdf(..))
    let starting = if filename == "report.pdf" { loaded } else { opened }
    let (_, hidden) = update(dispatch, ToggleRightPanel, starting)
    assert_false(hidden.right_panel_open)
    let hidden = {
      ..hidden,
      file_panel: { ..hidden.file_panel, explorer_mode: ExplorerSearch, },
    }
    let (_, pending) = update(dispatch, OpenFile("src/nested"), hidden)
    let (_, revealed) = update(
      dispatch,
      OpenPathResolved(
        FileOpenContext::new(
          owner.host().unwrap(),
          pending.file_panel.file_link_generation,
        ),
        Directory({ path: "src/nested", }),
      ),
      pending,
    )
    assert_true(revealed.right_panel_open)
    assert_true(revealed.file_panel.explorer_mode is ExplorerFiles)
    assert_true(revealed.file_panel.expanded.contains(Relative("src")))
    assert_true(revealed.file_panel.expanded.contains(Relative("src/nested")))
    assert_true(revealed.file_panel.tree_open)
    assert_true(revealed.dock_state().active is Some(FilePicker))
    let (_, settled) = update(dispatch, file_loaded, revealed)
    assert_true(settled.file_panel.docs[file].state is @fileeditor.TabPdf(..))
    assert_true(settled.file_panel.tree_open)
  }
}

///|
test "resolved transcript files and directories stay in the right panel" {
  let dispatch = test_dispatch()
  let model = test_model()
  let owner : @interop.ConversationKey = {
    channel: Local,
    session: "desktop-test",
  }
  let (_, file_pending) = update(dispatch, OpenFile("src/main.mbt"), model)
  let (_, file) = update(
    dispatch,
    OpenPathResolved(
      FileOpenContext::new(owner, 1),
      Editor({ path: "src/main.mbt", line: None, column: None, }),
    ),
    file_pending,
  )
  assert_true(file.right_panel_open)
  assert_true(file.active_workspace_file() is Some(Relative("src/main.mbt")))
  // Direct transcript file links keep the file tree closed until requested.
  assert_false(file.file_panel.tree_open)

  let (_, directory_pending) = update(dispatch, OpenFile("src"), model)
  let directory_msg = OpenPathResolved(
    FileOpenContext::new(owner, 1),
    Directory({ path: "src", }),
  )
  let (_, directory) = update(dispatch, directory_msg, directory_pending)
  assert_true(directory.right_panel_open)
  assert_true(directory.dock_state().active is Some(FilePicker))
  assert_true(
    @fileeditor.editor_classes(directory.file_panel, file_ctx(directory)).contains(
      "tree-open",
    ),
  )
  assert_true(directory.file_panel.expanded.contains(Relative("src")))
  // Opening the explorer sets tree_open; selecting a file on wide screens keeps it open.
  assert_true(directory.file_panel.tree_open)
  let (_, child_pending) = update(
    dispatch,
    FileEditor(FileSelected(path=Relative("src/main.mbt"), name="main.mbt")),
    directory,
  )
  let child = child_pending.test_resolve_editor("src/main.mbt")
  assert_true(child.active_workspace_file() is Some(Relative("src/main.mbt")))
  assert_true(child.file_panel.tree_open)
  // Repeating the same link is a reveal, not the row's collapse toggle.
  let (_, repeated) = update(dispatch, directory_msg, directory)
  assert_true(repeated.file_panel.expanded.contains(Relative("src")))
  let desktop = { ..model, is_desktop: true, }
  let (_, pending) = update(dispatch, OpenFile("report.pdf"), desktop)
  let browser_msg = OpenPathResolved(
    FileOpenContext::new(owner, 1),
    Browser("/work/project/report.pdf"),
  )
  let (_, browser) = update(dispatch, browser_msg, pending)
  assert_true(browser.right_panel_open)
  assert_true(@dock.active_browser(browser.dock_state()) is Some(_))
  assert_eq(browser.preview.pages.length(), 1)
  let (_, reused) = update(dispatch, browser_msg, browser)
  assert_eq(reused.preview.pages.length(), 1)
  let (_, stale) = update(
    dispatch,
    OpenPathResolved(FileOpenContext::new(owner, 0), Browser("/tmp/stale.pdf")),
    reused,
  )
  assert_eq(stale.preview.pages.length(), 1)
  let (_, remote_console) = update(dispatch, browser_msg, {
    ..pending,
    is_desktop: false,
  })
  assert_eq(remote_console.preview.pages.length(), 0)
  let (_, other_owner) = update(
    dispatch,
    OpenPathResolved(
      FileOpenContext::new({ channel: Local, session: "other", }, 1),
      Browser("/tmp/other.pdf"),
    ),
    pending,
  )
  assert_eq(other_owner.preview.pages.length(), 0)
  // Tree picks are classified even without a PDF suffix, and fulfill the picker.
  let (_, picker) = update(dispatch, ExplorerRequested(ExplorerFiles), desktop)
  for name in ["report", "report.pdf", "report.txt"] {
    let pick = FileEditor(FileSelected(path=Relative(name), name~))
    let (_, pending) = update(dispatch, pick, picker)
    let (_, repeated) = update(dispatch, pick, picker)
    assert_eq(
      pending.file_panel.file_link_generation,
      repeated.file_panel.file_link_generation,
    )
    assert_true(pending.dock_state() == picker.dock_state())
    let response = OpenPathResolved(
      FileOpenContext::new(owner, pending.file_panel.file_link_generation),
      Browser("/work/project/" + name),
    )
    let (_, opened) = update(dispatch, response, pending)
    let (_, replayed) = update(dispatch, response, pending)
    assert_true(opened.dock_state() == replayed.dock_state())
    assert_false(opened.dock_state().tabs.contains(@dock.DockTab::FilePicker))
    assert_eq(opened.dock_state().tabs.length(), 1)
    assert_true(@dock.active_browser(opened.dock_state()) is Some(_))
  }
  // A mention from another conversation parks its result under that owner.
  let target_owner : @interop.ConversationKey = {
    channel: Local,
    session: "background",
  }
  let background = desktop.replace_conversation({
    ..test_conversation(),
    session_id: target_owner.session,
  })
  let mention_msg = ComposerAction(
    @composer.MentionOpened(
      identity={ owner: @interop.Host(target_owner), archive_generation: 0, },
      mention={ ref_: File(path="report"), range: None, },
    ),
  )
  let (_, pending) = update(dispatch, mention_msg, background)
  assert_eq(pending.active_session, background.active_session)
  assert_eq(
    pending.file_panel.file_link_generation,
    background.file_panel.file_link_generation + 1,
  )
  let response = OpenPathResolved(
    FileOpenContext::new(
      target_owner,
      pending.file_panel.file_link_generation,
      return_to=owner,
    ),
    Browser("/work/project/report"),
  )
  let (_, parked) = update(dispatch, response, pending)
  let (_, replayed) = update(dispatch, response, pending)
  assert_eq(parked.active_session, background.active_session)
  assert_true(parked.dock_state() == replayed.dock_state())
  assert_true(parked.dock_owner() == @interop.Host(owner))
  assert_true(parked.dock_state().active is None)
  assert_true(
    parked.docks.get(@interop.Host(target_owner))
    is Some({ active: Some(Browser(..)), .. }),
  )
  let (_, obsolete) = update(
    dispatch,
    response,
    pending.begin_editor_navigation(),
  )
  assert_eq(obsolete.preview.pages.length(), 0)
}

///|
test "update is pure: a resolved transcript position opens its owning file" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/work/project")
  let worktree = @interop.ChannelId::Local.test_resource(
    "/work/project/.worktrees/wt-4",
  )
  let main_file = @resource.join_relative(worktree, Relative("src/main.mbt"))
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      workspace: Worktree(project=workspace, name="wt-4"),
    })
    .with_dev(dev => {
      ..dev,
      projects: [workspace],
      worktrees: [
        {
          project: workspace,
          rows: [
            {
              name: "wt-4",
              sessions: ["desktop-test"],
              codex_thread: None,
              path: Some(worktree),
              present: true,
            },
          ],
          generation: 1,
        },
      ],
    })
  let owner : @interop.ConversationKey = {
    channel: @interop.ChannelId::Local,
    session: "desktop-test",
  }
  // Spending the generation is part of the pure click transition, before the
  // host command runs. Replaying the same input therefore produces the same
  // token rather than consulting hidden state.
  let (_, first_pending) = update(dispatch, OpenFile("src/main.mbt:1"), model)
  let (_, replayed_pending) = update(
    dispatch,
    OpenFile("src/main.mbt:1"),
    model,
  )
  assert_eq(first_pending.file_panel.file_link_generation, 1)
  assert_eq(replayed_pending.file_panel.file_link_generation, 1)
  let (_, latest_pending) = update(
    dispatch,
    OpenFile("src/main.mbt:2738:17"),
    first_pending,
  )
  assert_eq(latest_pending.file_panel.file_link_generation, 2)
  // Routing is asynchronous: a path that later goes to the system must not
  // open an empty panel while the host is still classifying it.
  assert_false(latest_pending.right_panel_open)
  // The panel may already be showing another document while this host lookup
  // is pending. Closing that open panel is a newer user decision; its delayed
  // reply cannot reopen the panel.
  let panel_open_pending = { ..latest_pending, right_panel_open: true, }
  let (_, panel_closed) = update(dispatch, ToggleRightPanel, panel_open_pending)
  assert_false(panel_closed.right_panel_open)
  assert_eq(panel_closed.file_panel.file_link_generation, 3)
  let (_, after_closed_reply) = update(
    dispatch,
    OpenPathResolved(
      FileOpenContext::new(owner, 2),
      Editor({ path: "src/main.mbt", line: Some(2738), column: Some(17), }),
    ),
    panel_closed,
  )
  assert_false(after_closed_reply.right_panel_open)
  assert_true(after_closed_reply.dock_state().active is None)
  // Revealing an existing tab is also a newer dock navigation. The pending
  // reply cannot replace the file the user chose to bring back on screen.
  let hidden_pending = { ..latest_pending, right_panel_open: false, }.with_dock_state(
    @dock.open_file(latest_pending.dock_state(), model.test_file("README.md")),
  )
  let (_, panel_opened) = update(dispatch, ToggleRightPanel, hidden_pending)
  assert_true(panel_opened.right_panel_open)
  assert_eq(panel_opened.file_panel.file_link_generation, 3)
  assert_true(
    panel_opened.active_workspace_file() is Some(Relative("README.md")),
  )
  let (_, after_opened_reply) = update(
    dispatch,
    OpenPathResolved(
      FileOpenContext::new(owner, 2),
      Editor({ path: "src/main.mbt", line: Some(2738), column: Some(17), }),
    ),
    panel_opened,
  )
  assert_true(
    after_opened_reply.active_workspace_file() is Some(Relative("README.md")),
  )
  assert_false(
    after_opened_reply.dock_state().tabs.contains(
      @dock.DockTab::File(path=main_file),
    ),
  )
  // The first host reply is stale as soon as the second click happens.
  let (_, old_host_reply) = update(
    dispatch,
    OpenPathResolved(
      FileOpenContext::new(owner, 1),
      Editor({ path: "src/main.mbt", line: Some(1), column: None, }),
    ),
    latest_pending,
  )
  assert_true(old_host_reply.dock_state().active is None)
  let msg = OpenPathResolved(
    FileOpenContext::new(owner, 2),
    Editor({ path: "src/main.mbt", line: Some(2738), column: Some(17), }),
  )
  let (_, first) = update(dispatch, msg, latest_pending)
  let (_, second) = update(dispatch, msg, latest_pending)
  assert_true(first.active_workspace_file() is Some(Relative("src/main.mbt")))
  assert_true(first.right_panel_open)
  assert_true(second.active_workspace_file() is Some(Relative("src/main.mbt")))
  assert_true(first.file_panel.docs.contains(main_file))
  assert_true(second.file_panel.docs.contains(main_file))
  // A later ordinary navigation of the same loading file owns its read with
  // the same generation token. If that newer read fails first, the older
  // positioned success cannot fill the failed tab afterward.
  let (_, ordinary_pending) = update(
    dispatch,
    FileEditor(
      @fileeditor.OpenNavigationLocation(
        owner=@interop.Host(owner),
        path=main_file,
        cloud_epoch=None,
        range=@common.Range(9, 1, 9, 4),
      ),
    ),
    first,
  )
  let ordinary_pending = ordinary_pending.test_resolve_editor("src/main.mbt")
  assert_eq(ordinary_pending.file_panel.file_link_generation, 3)
  let (_, ordinary_failed) = update(
    dispatch,
    FileEditor(
      @fileeditor.FileFailed(
        owner=@interop.Host(owner),
        epoch=ordinary_pending.file_panel.request_epoch,
        path=main_file,
        file_link_generation=Some(3),
        review_generation=None,
        message=@fileeditor.Diagnostic("newer ordinary read failed"),
      ),
    ),
    ordinary_pending,
  )
  assert_true(
    ordinary_failed.file_panel.docs.get(main_file)
    is Some(
      {
        state: @fileeditor.TabReadFailed(
          @fileeditor.Diagnostic("newer ordinary read failed"),
        ),
        ..
      },
    ),
  )
  let (_, old_after_failure) = update(
    dispatch,
    FileEditor(
      @fileeditor.FileLoaded(
        owner=@interop.Host(owner),
        epoch=ordinary_failed.file_panel.request_epoch,
        path=main_file,
        name="main.mbt",
        file=@fileeditor.Content(content="old", sig="1:3"),
        file_link_generation=Some(2),
        review_generation=None,
        range=Some(@common.Range(2738, 17, 2738, 17)),
        annotation=None,
      ),
    ),
    ordinary_failed,
  )
  assert_true(old_after_failure == ordinary_failed)
  // Both host replies can arrive in click order while the corresponding file
  // reads settle in reverse. The older read may finish the loading document,
  // but it cannot move the Viewer back to its stale position.
  let (_, old_file_reply) = update(
    dispatch,
    FileEditor(
      @fileeditor.FileLoaded(
        owner=@interop.Host(owner),
        epoch=first.file_panel.request_epoch,
        path=main_file,
        name="main.mbt",
        file=@fileeditor.Content(content="old", sig="1:3"),
        file_link_generation=Some(1),
        review_generation=None,
        range=Some(@common.Range(1, 1, 1, 1)),
        annotation=None,
      ),
    ),
    first,
  )
  assert_true(
    old_file_reply.file_panel.docs.get(main_file)
    is Some({ state: @fileeditor.TabLoaded(content="old", ..), .. }),
  )
  // A stale failure likewise makes its loading tab retryable without raising
  // a panel-wide error or applying the old position.
  let (_, old_file_failure) = update(
    dispatch,
    FileEditor(
      @fileeditor.FileFailed(
        owner=@interop.Host(owner),
        epoch=first.file_panel.request_epoch,
        path=main_file,
        file_link_generation=Some(1),
        review_generation=None,
        message=@fileeditor.Diagnostic("old read failed"),
      ),
    ),
    first,
  )
  assert_true(old_file_failure.file_panel.error is None)
  assert_true(
    old_file_failure.file_panel.docs.get(main_file)
    is Some(
      {
        state: @fileeditor.TabReadFailed(
          @fileeditor.Diagnostic("old read failed"),
        ),
        ..
      },
    ),
  )
  // The current failure is authoritative even if the stale success filled the
  // cache first, so the superseded snapshot cannot survive the failed read.
  let (_, current_file_failure) = update(
    dispatch,
    FileEditor(
      @fileeditor.FileFailed(
        owner=@interop.Host(owner),
        epoch=first.file_panel.request_epoch,
        path=main_file,
        file_link_generation=Some(2),
        review_generation=None,
        message=@fileeditor.Diagnostic("current read failed"),
      ),
    ),
    old_file_reply,
  )
  assert_true(current_file_failure.file_panel.error is None)
  assert_true(
    current_file_failure.file_panel.docs.get(main_file)
    is Some(
      {
        state: @fileeditor.TabReadFailed(
          @fileeditor.Diagnostic("current read failed"),
        ),
        ..
      },
    ),
  )
  let (_, current_file_reply) = update(
    dispatch,
    FileEditor(
      @fileeditor.FileLoaded(
        owner=@interop.Host(owner),
        epoch=first.file_panel.request_epoch,
        path=main_file,
        name="main.mbt",
        file=@fileeditor.Content(content="new", sig="2:3"),
        file_link_generation=Some(2),
        review_generation=None,
        range=Some(@common.Range(2738, 17, 2738, 17)),
        annotation=None,
      ),
    ),
    old_file_reply,
  )
  assert_true(
    current_file_reply.file_panel.docs.get(main_file)
    is Some({ state: @fileeditor.TabLoaded(content="new", ..), .. }),
  )
  // Closing an inactive file tab is also newer than a pending positioned
  // link to that file. Its delayed host reply must not recreate the tab.
  let (_, other_file) = update(
    dispatch,
    FileEditor(FileSelected(path=Relative("README.md"), name="README.md")),
    current_file_reply,
  )
  let other_file = other_file.test_resolve_editor("README.md")
  assert_true(other_file.active_workspace_file() is Some(Relative("README.md")))
  let (_, inactive_pending) = update(
    dispatch,
    OpenFile("src/main.mbt:40"),
    other_file,
  )
  let pending_generation = inactive_pending.file_panel.file_link_generation
  let (_, inactive_closed) = update(
    dispatch,
    Dock(TabClosed(@dock.DockTab::File(path=main_file))),
    inactive_pending,
  )
  assert_eq(
    inactive_closed.file_panel.file_link_generation,
    pending_generation + 1,
  )
  assert_false(
    inactive_closed.dock_state().tabs.contains(
      @dock.DockTab::File(path=main_file),
    ),
  )
  let (_, after_inactive_reply) = update(
    dispatch,
    OpenPathResolved(
      FileOpenContext::new(owner, pending_generation),
      Editor({ path: "src/main.mbt", line: Some(40), column: None, }),
    ),
    inactive_closed,
  )
  assert_false(
    after_inactive_reply.dock_state().tabs.contains(
      @dock.DockTab::File(path=main_file),
    ),
  )
  // A later tree pick competes with the transcript request just like a newer
  // transcript click: it advances the same token before opening its document.
  let (_, tree_opened) = update(
    dispatch,
    FileEditor(FileSelected(path=Relative("README.md"), name="README.md")),
    latest_pending,
  )
  let tree_opened = tree_opened.test_resolve_editor("README.md")
  assert_eq(tree_opened.file_panel.file_link_generation, 3)
  let (_, delayed_transcript_reply) = update(
    dispatch,
    OpenPathResolved(
      FileOpenContext::new(owner, 2),
      Editor({ path: "src/main.mbt", line: Some(2738), column: Some(17), }),
    ),
    tree_opened,
  )
  assert_true(
    delayed_transcript_reply.active_workspace_file()
    is Some(Relative("README.md")),
  )
  assert_false(delayed_transcript_reply.file_panel.docs.contains(main_file))
  // A delayed reply from another conversation cannot open a tab here.
  let (_, stale) = update(
    dispatch,
    OpenPathResolved(
      FileOpenContext::new({ ..owner, session: "another-session", }, 2),
      Editor({
        path: "/work/project/src/main.mbt",
        line: Some(1),
        column: None,
      }),
    ),
    latest_pending,
  )
  assert_true(stale.dock_state().active is None)
  assert_false(stale.file_panel.docs.contains(main_file))
}

///|
test "JumpToMention is a no-op for a chip without a resolved location" {
  let dispatch = test_dispatch()
  let mention : Mention = { ref_: Skill(name="review-pr"), range: None, }
  let model = test_model().replace_conversation({
    ..test_conversation(),
    mentions: [mention],
  })
  let (_, next) = update(dispatch, JumpToMention(0), model)
  assert_false(next.right_panel_open)
  assert_true(next.dock_state().active is None)
}

///|
test "EditorCommentAdded attaches a deduplicated annotation chip" {
  let dispatch = test_dispatch()
  let model = test_model()
  let absolute = @interop.ChannelId::Local.test_resource(
    "/work/project/src/main.mbt",
  )
  // The chip path arrives workspace-relative from the panel (recorded when
  // the file was shown); the resource URI only routes the bubble removal.
  let msg : Msg = FileEditor(
    EditorCommentAdded(
      resource=@fileeditor.ModelUri::of(absolute),
      file=Relative("src/main.mbt"),
      range=@common.Range(5, 1, 6, 3),
      quote="fn parse_hover() {",
      comment="rename this",
      feedback_id="viewer-feedback-0",
    ),
  )
  let (_, next) = update(dispatch, msg, model)
  let mentions = next.active().mentions
  assert_eq(mentions.length(), 1)
  assert_true(
    mentions[0].ref_
    is Annotation(file="src/main.mbt", start_line=5, end_line=6, ..),
  )
  // Submitting the identical comment again is a no-op, not a second chip.
  let (_, again) = update(dispatch, msg, next)
  assert_eq(again.active().mentions.length(), 1)
}

///|
test "ApplyAllFeedback queues the attached annotation on a running task" {
  let dispatch = test_dispatch()
  let model = running_model()
  let (_, batched) = update(
    dispatch,
    FileEditor(
      EditorCommentAdded(
        resource=@fileeditor.ModelUri::of(
          @interop.ChannelId::Local.test_resource("/work/project/README.md"),
        ),
        file=Relative("README.md"),
        range=@common.Range(3, 1, 6, 46),
        quote="DeepSeek, Kimi, and Z.AI GLM models",
        comment="make this clearer",
        feedback_id="viewer-feedback-immediate",
      ),
    ),
    model,
  )
  assert_eq(batched.active().mentions.length(), 1)
  for
    feedback in [
      @fileeditor.ApplyAllFeedback,
      @fileeditor.ApplyEditorFeedback(
        @fileeditor.ModelUri::of(
          @interop.ChannelId::Local.test_resource("/work/project/README.md"),
        ),
      ),
    ] {
    let (_, applied) = update(dispatch, FileEditor(feedback), batched)
    assert_true(applied.active().mentions.is_empty())
    assert_eq(applied.active().pending_steers.length(), 1)
    let steer = applied.active().pending_steers[0]
    assert_eq(steer.mentions.length(), 1)
    // Clearing the active composer preserves the selection in the queued draft.
    assert_eq(batched.active().mentions, steer.mentions)
    assert_eq(
      steer.content,
      (
        #|<user_mentions>
        #|<annotation file="README.md" lines="3-6">
        #|<quote>
        #|DeepSeek, Kimi, and Z.AI GLM models
        #|</quote>
        #|<user_comment>
        #|make this clearer
        #|</user_comment>
        #|</annotation>
        #|</user_mentions>
      ),
    )
  }
}

///|
test "DiffCommentAdded preserves modified and original-only line identity" {
  let dispatch = test_dispatch()
  let file = @pathx.Relative("src/main.mbt")
  let added : Msg = FileEditor(
    DiffCommentAdded(
      file~,
      original_line_number=None,
      modified_line_number=Some(7),
      quote="let answer = 42",
      comment="name this constant",
      resource=None,
      feedback_id=None,
    ),
  )
  let (_, with_added) = update(dispatch, added, test_model())
  let added_mentions = with_added.active().mentions
  assert_eq(added_mentions.length(), 1)
  assert_true(
    added_mentions[0].ref_
    is Annotation(
      file="src/main.mbt",
      start_line=7,
      end_line=7,
      quote="let answer = 42",
      comment="name this constant",
      side=@mention_context.WorkingRevision,
    ),
  )
  assert_eq(added_mentions[0].range, Some(@common.Range(7, 1, 7, 16)))
  let deleted : Msg = FileEditor(
    DiffCommentAdded(
      file~,
      original_line_number=Some(3),
      modified_line_number=None,
      quote="obsolete()",
      comment="good removal",
      resource=None,
      feedback_id=None,
    ),
  )
  let (_, with_deleted) = update(dispatch, deleted, with_added)
  let deleted_mentions = with_deleted.active().mentions
  assert_eq(deleted_mentions.length(), 2)
  assert_true(
    deleted_mentions[1].ref_
    is Annotation(
      file="src/main.mbt",
      start_line=3,
      end_line=3,
      quote="obsolete()",
      comment="good removal",
      side=@mention_context.OriginalRevision,
    ),
  )
  assert_eq(deleted_mentions[1].range, None)
}

///|
test "Codex original-side diff feedback queues in the Codex draft" {
  let dispatch = test_dispatch()
  let codex = @codex.State::from_thread_snapshot({
    "thread": {
      "id": "codex-thread-original-feedback",
      "cwd": "/work/project",
      "preview": "Review",
      "turns": [
        { "id": "codex-turn-original", "status": "inProgress", "items": [] },
      ],
    },
  })
  let model = { ..test_model(), codex, screen: Codex, }
  let (_, batched) = update(
    dispatch,
    FileEditor(
      DiffCommentAdded(
        file=Relative("src/main.mbt"),
        original_line_number=Some(3),
        modified_line_number=None,
        quote="obsolete()",
        comment="keep this removal",
        resource=None,
        feedback_id=None,
      ),
    ),
    model,
  )
  assert_true(batched.active().mentions.is_empty())
  let draft = batched.codex_composer_input().draft
  assert_eq(draft.mentions.length(), 1)
  assert_true(
    draft.mentions[0].ref_
    is Annotation(
      file="src/main.mbt",
      start_line=3,
      end_line=3,
      quote="obsolete()",
      comment="keep this removal",
      side=@mention_context.OriginalRevision,
    ),
  )
  assert_eq(draft.mentions[0].range, None)
  let (_, applied) = update(
    dispatch,
    FileEditor(@fileeditor.ApplyAllFeedback),
    batched,
  )
  let queued = applied.codex.transcript_items()
  assert_eq(queued.length(), 1)
  guard queued[0].kind is @transcript.User(content=prompt) else {
    fail("expected the queued feedback as a user prompt")
  }
  assert_true(prompt.contains("side=\"original\""))
  assert_true(prompt.contains("keep this removal"))
}

///|
test "original-revision diff comment chip does not navigate into the working file" {
  let dispatch = test_dispatch()
  let original_comment : Mention = {
    ref_: Annotation(
      file="src/main.mbt",
      start_line=3,
      end_line=3,
      quote="obsolete()",
      comment="good removal",
      side=@mention_context.OriginalRevision,
    ),
    range: None,
  }
  let model = test_model().replace_conversation({
    ..test_conversation(),
    mentions: [original_comment],
  })
  let (_, next) = update(dispatch, JumpToMention(0), model)
  assert_false(next.right_panel_open)
  assert_true(next.dock_state().active is None)
}

///|
test "Codex editor comments use annotation context, not textarea text or OpenSeek chat" {
  let dispatch = test_dispatch()
  let codex = @codex.State::from_thread_snapshot({
    "thread": {
      "id": "codex-thread-1",
      "cwd": "/work/project",
      "preview": "Review",
      "turns": [],
    },
  })
  let model = { ..test_model(), codex, screen: Codex, }
  let msg : Msg = FileEditor(
    EditorCommentAdded(
      resource=@fileeditor.ModelUri::of(
        @interop.ChannelId::Local.test_resource("/work/project/src/main.mbt"),
      ),
      file=Relative("src/main.mbt"),
      range=@common.Range(5, 1, 6, 3),
      quote="fn parse_hover() {",
      comment="rename this",
      feedback_id="viewer-feedback-codex",
    ),
  )
  let (_, once) = update(dispatch, msg, model)
  let (_, twice) = update(dispatch, msg, model)
  assert_true(once.active().mentions.is_empty())
  assert_true(twice.active().mentions.is_empty())
  assert_eq(once.codex.draft_text(), twice.codex.draft_text())
  // The textarea stays untouched. Codex owns the annotation chip and sends
  // its file/range/comment/quote through the shared mention envelope.
  assert_eq(once.codex.draft_text(), "")
}

///|
test "Codex semantic selection becomes a composer chip" {
  let dispatch = test_dispatch()
  let reference = large_semantic_reference_for_test()
  let codex = @codex.State::from_thread_snapshot({
    "thread": {
      "id": "codex-thread-semantic-selection",
      "cwd": "/work/project",
      "preview": "Semantic selection",
      "turns": [],
    },
  })
  let model = { ..test_model(), codex, screen: Codex, }
  let owner : @interop.ConversationKey = {
    channel: @interop.ChannelId::Local,
    session: "codex-thread-semantic-selection",
  }
  let (_, selected) = update(
    dispatch,
    FileEditor(
      @fileeditor.SemanticSelectionChanged(owner~, reference=Some(reference)),
    ),
    model,
  )
  let mentions = selected.codex_composer_input().draft.mentions
  assert_eq(mentions.length(), 1)
  assert_true(
    mentions[0].ref_ is @mention_context.SemanticSearch(current) &&
    current == reference,
  )

  let (_, cleared) = update(
    dispatch,
    FileEditor(@fileeditor.SemanticSelectionChanged(owner~, reference=None)),
    selected,
  )
  assert_true(cleared.codex_composer_input().draft.mentions.is_empty())
}

///|
test "Codex ApplyAllFeedback steers the running task through its composer" {
  let dispatch = test_dispatch()
  let codex = @codex.State::from_thread_snapshot({
    "thread": {
      "id": "codex-thread-feedback",
      "cwd": "/work/project",
      "preview": "Review",
      "turns": [
        { "id": "codex-turn-feedback", "status": "inProgress", "items": [] },
      ],
    },
  })
  let model = { ..test_model(), codex, screen: Codex, }
  let (_, batched) = update(
    dispatch,
    FileEditor(
      EditorCommentAdded(
        resource=@fileeditor.ModelUri::of(
          @interop.ChannelId::Local.test_resource("/work/project/README.md"),
        ),
        file=Relative("README.md"),
        range=@common.Range(3, 1, 6, 46),
        quote="DeepSeek, Kimi, and Z.AI GLM models",
        comment="make this clearer",
        feedback_id="viewer-feedback-codex-immediate",
      ),
    ),
    model,
  )
  let before = batched.codex_composer_input()
  assert_eq(before.draft.mentions.length(), 1)
  for
    feedback in [
      @fileeditor.ApplyAllFeedback,
      @fileeditor.ApplyEditorFeedback(
        @fileeditor.ModelUri::of(
          @interop.ChannelId::Local.test_resource("/work/project/README.md"),
        ),
      ),
    ] {
    let (_, applied) = update(dispatch, FileEditor(feedback), batched)
    assert_eq(
      before.draft.mentions,
      batched.codex_composer_input().draft.mentions,
    )
    let queued = applied.codex.transcript_items()
    assert_eq(queued.length(), 1)
    guard queued[0].kind is @transcript.User(content=prompt) else {
      fail("expected the queued comment as a user prompt")
    }
    assert_eq(
      prompt.text(),
      (
        #|<user_mentions>
        #|<annotation file="README.md" lines="3-6">
        #|<quote>
        #|DeepSeek, Kimi, and Z.AI GLM models
        #|</quote>
        #|<user_comment>
        #|make this clearer
        #|</user_comment>
        #|</annotation>
        #|</user_mentions>
      ),
    )
  }
}

///|
test "chip jumps relativize legacy absolute paths against the roots" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/work/project")
  // A project conversation uses its project root.
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      workspace: Project(root=workspace),
    })
    .with_dev(dev => {
      ..dev,
      worktrees: [{ project: workspace, rows: [], generation: 1, }],
    })
  let model = {
    ..model,
    file_panel: {
      ..model.file_panel,
      owner: Some(
        @interop.Host({
          channel: @interop.ChannelId::Remote("previous"),
          session: "previous-session",
        }),
      ),
      tree_open: false,
      explorer_mode: @fileeditor.ExplorerChanges,
      changes_generation: 7,
      watch_generation: 11,
    },
  }
  let (_, next) = update(
    dispatch,
    JumpToLocation(
      path="/work/project/src/main.mbt",
      range=Some(@common.Range(5, 1, 5, 1)),
      annotation=None,
    ),
    model,
  )
  let next = next.test_resolve_editor("/work/project/src/main.mbt")
  assert_true(next.active_workspace_file() is Some(Relative("src/main.mbt")))
  assert_false(next.file_panel.tree_open)
  assert_true(next.file_panel.explorer_mode is @fileeditor.ExplorerChanges)
  // The eager re-root retains 7. The jump keeps the explorer hidden while the
  // file is active, so Changes waits until the pane is shown before refreshing.
  assert_true(next.file_panel.changes_generation == 7)
  // The fresh watch spends the next page-lifetime identity; resetting the
  // eager panel to zero would let an older generation 1 push collide here.
  assert_eq(next.file_panel.watch_generation, 12)
  // The registry can still be loading; once loaded, the project root remains
  // the conversation root when no worktree row binds this session.
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      workspace: Project(root=workspace),
    })
    .with_dev(dev => {
      ..dev,
      worktrees: [{ project: workspace, rows: [], generation: 1, }],
    })
  let (_, next) = update(
    dispatch,
    JumpToLocation(
      path="/work/project/src/main.mbt",
      range=Some(@common.Range(5, 1, 5, 1)),
      annotation=None,
    ),
    model,
  )
  let next = next.test_resolve_editor("/work/project/src/main.mbt")
  assert_true(next.active_workspace_file() is Some(Relative("src/main.mbt")))
  // Outside files share the same dock and document table, with no workspace
  // membership and no error.
  let (_, outside) = update(
    dispatch,
    JumpToLocation(
      path="/elsewhere/note.md",
      range=Some(@common.Range(1, 1, 1, 1)),
      annotation=None,
    ),
    model,
  )
  let outside = outside.test_resolve_editor("/elsewhere/note.md")
  let external = @interop.ChannelId::Local.test_resource("/elsewhere/note.md")
  assert_true(@dock.active_file(outside.dock_state()) == Some(external))
  assert_true(outside.file_panel.docs.contains(external))
  assert_true(outside.active_workspace_file() is None)
  assert_true(outside.file_panel.error is None)
}

///|
test "RevealDirectory(\"\") opens the workspace breadcrumb picker" {
  let dispatch = test_dispatch()
  let model = test_model()
  let owner : @interop.ConversationKey = {
    channel: Local,
    session: "desktop-test",
  }
  let dock = @dock.open_file(model.dock_state(), model.test_file("README.md"))
  let panel = {
    ..model.file_panel,
    owner: Some(@interop.Host(owner)),
    tree_open: false,
    highlighted: Some(Relative("src")),
  }
  let (_, next) = update(
    dispatch,
    FileEditor(RevealDirectory(@pathx.Relative::root())),
    { ..model, file_panel: panel, right_panel_open: true, }.with_dock_state(
      dock,
    ),
  )
  // The active tab and docked explorer stay put while the picker opens.
  assert_true(next.active_workspace_file() is Some(Relative("README.md")))
  assert_false(next.file_panel.tree_open)
  assert_true(next.file_panel.highlighted is Some(Relative("")))
}

///|
test "RevealDirectory loads an uncached breadcrumb directory" {
  let dispatch = test_dispatch()
  let model = test_model()
  let panel = {
    ..model.file_panel,
    owner: Some(@interop.Host({ channel: Local, session: "desktop-test", })),
  }
  let (_, next) = update(
    dispatch,
    FileEditor(RevealDirectory(Relative("src/foo"))),
    { ..model, file_panel: panel, },
  )
  assert_true(next.file_panel.expanded.is_empty())
  assert_true(next.file_panel.loading.contains(Relative("src/foo")))
  assert_true(next.file_panel.highlighted is Some(Relative("src/foo")))
}

///|
test "RevealDirectory on an already-cached directory needs no reload" {
  let dispatch = test_dispatch()
  let model = test_model()
  let children : Map[@pathx.Relative, Array[@fileeditor.FileEntry]] = Map([
    (Relative("src/foo"), []),
  ])
  let panel = {
    ..model.file_panel,
    owner: Some(@interop.Host({ channel: Local, session: "desktop-test", })),
    children,
  }
  let (_, next) = update(
    dispatch,
    FileEditor(RevealDirectory(Relative("src/foo"))),
    { ..model, file_panel: panel, },
  )
  assert_true(next.file_panel.expanded.is_empty())
  assert_false(next.file_panel.loading.contains(Relative("src/foo")))
  assert_true(next.file_panel.highlighted is Some(Relative("src/foo")))
}

///|
test "HighlightCleared only clears a highlight that still matches" {
  let dispatch = test_dispatch()
  let model = test_model()
  // Rooted in the active session, or the post-dispatch `sync` re-roots the
  // panel and clears the highlight itself.
  let panel = {
    ..model.file_panel,
    owner: Some(@interop.Host({ channel: Local, session: "desktop-test", })),
    highlighted: Some(Relative("src")),
  }
  let (_, stale) = update(
    dispatch,
    FileEditor(HighlightCleared(Relative("old"))),
    { ..model, file_panel: panel, },
  )
  assert_true(stale.file_panel.highlighted is Some(Relative("src")))
  let (_, cleared) = update(
    dispatch,
    FileEditor(HighlightCleared(Relative("src"))),
    { ..model, file_panel: panel, },
  )
  assert_true(cleared.file_panel.highlighted is None)
}

///|
/// A prompt submitted mid-compaction must not start: the serve engine would
/// queue it behind the compaction, out of Stop's reach. The draft stays put.
test "a prompt submitted during compaction stays in the composer" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation(),
    controls: { ..test_conversation().controls, compaction: Compacting, },
    task: "do the thing",
  })
  let (_, next) = update(dispatch, Send, model)
  inspect(next.active().task, content="do the thing")
  inspect(next.active().messages.length(), content="0")
}

///|
/// A `/compact` sent mid-turn queues behind the open run in the engine. The
/// composer must say so immediately, swallow a duplicate, and keep the send
/// gate held through the gap between the turn's end and the engine's
/// compaction_started.
test "a mid-turn /compact stays visibly queued until compaction starts" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..running_conversation(),
    last_run_id: Some("r7"),
  })
  let (_, queued) = run_slash_command(dispatch, model, "compact")
  assert_true(queued.active().controls.compaction is Queued)
  // One compaction at a time: the repeat is swallowed, not re-sent.
  let (_, again) = run_slash_command(dispatch, queued, "compact")
  assert_true(again.active().controls.compaction is Queued)
  // The turn ends before compaction_started arrives; a prompt sent into
  // that gap would queue behind the compaction, out of Stop's reach.
  let (_, ended) = update_dev(
    dispatch,
    Finished(run_id="r7", status="completed", answer=None),
    again,
  )
  assert_true(ended.active().controls.compaction is Queued)
  let drafted = ended.replace_conversation({
    ..ended.active(),
    task: "next prompt",
  })
  let (_, held) = update(dispatch, Send, drafted)
  inspect(held.active().task, content="next prompt")
  // The engine reaches the queued compaction: queued flips into compacting.
  let (_, started) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.CompactionStarted(from_sequence=1, to_sequence=2),
      session="desktop-test",
    ),
    held,
  )
  assert_true(started.active().controls.compaction is Compacting)
}

///|
/// An idle `/compact` has no engine acknowledgment yet — the host may still
/// be spawning a serve engine for it (a resumed conversation compacted
/// before its first prompt) — but the request must hold the send gate
/// immediately: a prompt sent into that window would be consumed and
/// rejected by the host instead of held in the composer.
test "an idle /compact holds the send gate until the engine confirms" {
  let dispatch = test_dispatch()
  let (_, requested) = run_slash_command(dispatch, test_model(), "compact")
  assert_true(requested.active().controls.compaction is Requested)
  // A repeat while the request is in flight is swallowed, not re-sent.
  let (_, again) = run_slash_command(dispatch, requested, "compact")
  assert_true(again.active().controls.compaction is Requested)
  // A draft sent during the spawn/write window stays in the composer.
  let drafted = again.replace_conversation({
    ..again.active(),
    task: "next prompt",
  })
  let (_, held) = update(dispatch, Send, drafted)
  inspect(held.active().task, content="next prompt")
  inspect(held.active().messages.length(), content="0")
  // The engine confirms; the session stamp routes it (no run id exists yet).
  let (_, started) = update_dev(
    dispatch,
    Engine(
      None,
      @wire.CompactionStarted(from_sequence=1, to_sequence=2),
      session="desktop-test",
    ),
    held,
  )
  assert_true(started.active().controls.compaction is Compacting)
}

///|
/// Rabbita purity: the automatic-checkpoint semantic event is lifecycle-only;
/// its Summary card comes from the durable commit.
test "update is pure: automatic checkpoint waits for its commit" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    turn: {
      ..running_conversation().turn,
      live: { ..running_conversation().turn.live, response: Some("partial"), },
    },
  })
  let (_, once) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.AutoCompactionFinished(
        from_sequence=1,
        to_sequence=2,
        summary="checkpoint recap",
      ),
      session="desktop-test",
    ),
    model,
  )
  let (_, twice) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.AutoCompactionFinished(
        from_sequence=1,
        to_sequence=2,
        summary="checkpoint recap",
      ),
      session="desktop-test",
    ),
    model,
  )
  assert_eq(once.active().turn.live.response, Some("partial"))
  assert_eq(twice.active().turn.live.response, Some("partial"))
  assert_true(
    once.active().controls.compaction is NotCompacting &&
    twice.active().controls.compaction is NotCompacting,
  )
}

///|
/// Rabbita purity: context-yield guidance is a deterministic model update.
/// The raw stream event clears partial streams but does not close the run;
/// the host's following Finished message owns that transition.
test "update is pure: context yield waits for its commit" {
  let dispatch = test_dispatch()
  let answer = "[context ceiling] continue in a new turn"
  let model = running_model().replace_conversation({
    ..running_conversation(),
    turn: {
      ..running_conversation().turn,
      live: { ..running_conversation().turn.live, response: Some("partial"), },
    },
  })
  let (_, once) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ContextYield(to_sequence=2, answer~),
      session="desktop-test",
    ),
    model,
  )
  let (_, twice) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ContextYield(to_sequence=2, answer~),
      session="desktop-test",
    ),
    model,
  )
  assert_eq(once.active().turn.live.response, None)
  assert_eq(twice.active().turn.live.response, None)
  assert_true(once.active().is_running() && twice.active().is_running())
}

///|
/// The successful ceiling path re-opens Send without synthesizing durable
/// transcript items. Its Summary and guidance arrive through commits.
test "context yield settles after its automatic checkpoint" {
  let dispatch = test_dispatch()
  let answer = "[context ceiling] continue in a new turn"
  let (_, checkpointed) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.AutoCompactionFinished(
        from_sequence=1,
        to_sequence=2,
        summary="checkpoint recap",
      ),
      session="desktop-test",
    ),
    running_model(),
  )
  let (_, yielded) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ContextYield(to_sequence=2, answer~),
      session="desktop-test",
    ),
    checkpointed,
  )
  assert_true(yielded.active().is_running())
  let (_, settled) = update_dev(
    dispatch,
    Finished(run_id="r7", status="context_yield", answer=Some(answer)),
    yielded,
  )
  assert_true(settled.active().controls.compaction is NotCompacting)
  assert_false(settled.active().is_running())
  guard settled.display_status() is Finished(outcome) else {
    fail("expected a finished status")
  }
  assert_true(outcome is ContextYield)
  inspect(outcome.label(), content="Context limit reached")
  assert_true(settled.display_status().kind() is Warn)
}

///|
/// Compaction completion settles lifecycle state; its Summary is commit-only.
test "compaction_finished waits for its durable summary" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation(),
    controls: { ..test_conversation().controls, compaction: Compacting, },
    last_run_id: Some("r7"),
  })
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.CompactionFinished(
        from_sequence=1,
        to_sequence=2,
        summary="earlier turns compacted",
      ),
      session="desktop-test",
    ),
    model,
  )
  assert_true(next.active().controls.compaction is NotCompacting)
}

///|
/// A conversation resumed and compacted before its first prompt of this
/// app-lifetime has no run id anywhere — the spawned engine stamps run 0 and
/// the conversation's `last_run_id` is still `None` — so compaction events
/// must route by the session the host stamps on them.
test "compaction events route by session when no run id matches" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation(),
    last_run_id: None,
  })
  let (_, started) = update_dev(
    dispatch,
    Engine(
      None,
      @wire.CompactionStarted(from_sequence=1, to_sequence=2),
      session="desktop-test",
    ),
    model,
  )
  assert_true(started.active().controls.compaction is Compacting)
  let (_, next) = update_dev(
    dispatch,
    Engine(
      None,
      @wire.CompactionFinished(
        from_sequence=1,
        to_sequence=2,
        summary="earlier turns compacted",
      ),
      session="desktop-test",
    ),
    started,
  )
  assert_true(next.active().controls.compaction is NotCompacting)
}

///|
/// The host synthesizes compaction_failed when the engine dies with a
/// compaction still queued behind the dead turn; that terminal event must
/// settle the queued notice like any other compaction failure.
test "compaction_failed settles a still-queued compaction" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation(),
    controls: { ..test_conversation().controls, compaction: Queued, },
    last_run_id: Some("r7"),
  })
  let (_, next) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.CompactionFailed(error="engine exited"),
      session="desktop-test",
    ),
    model,
  )
  assert_true(next.active().controls.compaction is NotCompacting)
  inspect(next.notifications.length(), content="1")
}

///|
/// A rejected compact request (no engine, host error) never produces
/// compaction events, so the rejection itself clears the queued notice and
/// reports the error.
test "rejected compact delivery clears the queued notice and reports the error" {
  let dispatch = test_dispatch()
  let (_, model) = run_slash_command(dispatch, running_model(), "compact")
  let id = model.active().controls.compact_request.unwrap()
  let (_, next) = update_dev(
    dispatch,
    SessionCommandDelivered(
      session="desktop-test",
      id~,
      command=@wire.Compact,
      delivery=@engine_session.Rejected,
      message=Some("no engine"),
    ),
    model,
  )
  assert_true(next.active().controls.compaction is NotCompacting)
  inspect(next.notifications.length(), content="1")
  inspect(next.notifications[0].message.text(English), content="no engine")
}

///|
test "AppInfoLoaded replaces the displayed package version idempotently" {
  let dispatch = test_dispatch()
  let info = AppInfoLoaded(
    version="0.2.0",
    console_url=Some("http://127.0.0.1:27183/device/host/chat"),
  )
  let (_, once) = update(dispatch, info, test_model())
  let (_, twice) = update(dispatch, info, once)
  assert_eq(once.app_version, "0.2.0")
  assert_eq(once.console_url, Some("http://127.0.0.1:27183/device/host/chat"))
  assert_eq(twice.app_version, once.app_version)
  assert_eq(twice.notification_seq, once.notification_seq)
}

///|
test "a check finding an installable release downloads it by itself" {
  let dispatch = test_dispatch()
  let found = CheckFound(
    version="0.2.0",
    installable=true,
    unavailable_reason=None,
  )
  // The quiet startup check and the user asking from Settings download the
  // same way; only the restart waits for a click.
  for explicit in [false, true] {
    let (_, next) = update(
      dispatch,
      UpdateCheckFinished(result=found, explicit~),
      test_model(),
    )
    assert_true(next.update_ux is DownloadingUpdate(version="0.2.0", ..))
    assert_eq(next.notifications.length(), 0)
  }
}

///|
test "an unavailable startup update reports why without offering Update" {
  let dispatch = test_dispatch()
  let model = test_model()
  let msg = UpdateCheckFinished(
    result=CheckFound(
      version="0.2.0",
      installable=false,
      unavailable_reason=Some("Move MoonBit365.app to Applications."),
    ),
    explicit=false,
  )
  let (_, first) = update(dispatch, msg, model)
  let (_, replayed) = update(dispatch, msg, model)
  for result in [first, replayed] {
    assert_true(
      result.update_ux is UpdateAvailable(version="0.2.0", installable=false),
    )
    assert_eq(result.notifications.length(), 1)
    inspect(
      result.notifications[0].message.text(English),
      content="Move MoonBit365.app to Applications.",
    )
    assert_eq(result.notification_seq, 1)
  }
}

///|
test "a package-less release stays informational" {
  let dispatch = test_dispatch()
  let (_, model) = update(
    dispatch,
    UpdateCheckFinished(
      result=CheckFound(
        version="0.2.0",
        installable=false,
        unavailable_reason=None,
      ),
      explicit=false,
    ),
    test_model(),
  )
  assert_true(
    model.update_ux is UpdateAvailable(version="0.2.0", installable=false),
  )
  assert_eq(model.notifications.length(), 0)
}

///|
test "quiet startup outcomes leave no trace; explicit ones answer" {
  let dispatch = test_dispatch()
  for
    result in [
      CheckUpToDate,
      CheckUnreachable(reason="offline"),
      CheckMalformed(reason="not json"),
    ] {
    let (_, silent) = update(
      dispatch,
      UpdateCheckFinished(result~, explicit=false),
      test_model(),
    )
    assert_true(silent.update_ux is UpdateUnknown)
    assert_eq(silent.notifications.length(), 0)
  }
  let (_, ok) = update(
    dispatch,
    UpdateCheckFinished(result=CheckUpToDate, explicit=true),
    test_model(),
  )
  assert_true(ok.update_ux is UpToDate)
  let (_, offline) = update(
    dispatch,
    UpdateCheckFinished(
      result=CheckUnreachable(reason="offline"),
      explicit=true,
    ),
    test_model(),
  )
  assert_true(
    offline.update_ux is UpdateCheckFailed(..) &&
    offline.update_ux is UpdateCheckFailed(message~) &&
    message.contains("offline"),
  )
}

///|
test "a broken package entry is loud even when the app asked" {
  let dispatch = test_dispatch()
  let (_, model) = update(
    dispatch,
    UpdateCheckFinished(
      result=CheckBroken(version="0.2.0", reason="url is not https"),
      explicit=false,
    ),
    test_model(),
  )
  assert_eq(model.notifications.length(), 1)
  assert_true(
    model.notifications[0].message.text(English).contains("url is not https"),
  )
  assert_true(model.update_ux is UpdateCheckFailed(..))
}

///|
test "manual update stores the download link and surfaces migration notices" {
  let dispatch = test_dispatch()
  let (_, with_notice) = update(
    dispatch,
    UpdateCheckFinished(
      result=CheckManualUpdate(
        version="0.3.0",
        download_url="https://moonbit365.com/desktop/releases/v0.3.0/MoonBit365.dmg",
        message=Some("Download the new installer."),
      ),
      explicit=false,
    ),
    test_model(),
  )
  assert_true(
    with_notice.update_ux
    is ManualUpdateRequired(
      version="0.3.0",
      download_url="https://moonbit365.com/desktop/releases/v0.3.0/MoonBit365.dmg",
      message=Some("Download the new installer."),
    ),
  )
  assert_eq(with_notice.notifications.length(), 1)
  let (_, clicked) = update(dispatch, UpdateClicked, with_notice)
  assert_true(clicked.update_ux == with_notice.update_ux)
  // A plain manual download (for example Windows) stays quiet on startup.
  let (_, quiet) = update(
    dispatch,
    UpdateCheckFinished(
      result=CheckManualUpdate(
        version="0.3.0",
        download_url="https://moonbit365.com/desktop/releases/v0.3.0/MoonBit365-windows-x64-setup.exe",
        message=None,
      ),
      explicit=false,
    ),
    test_model(),
  )
  assert_eq(quiet.notifications.length(), 0)
  assert_true(quiet.update_ux is ManualUpdateRequired(version="0.3.0", ..))
  // A late background failure cannot clear an already-resolved manual offer.
  let (_, preserved) = update(
    dispatch,
    UpdateCheckFinished(
      result=CheckUnreachable(reason="timed out"),
      explicit=false,
    ),
    quiet,
  )
  assert_true(preserved.update_ux == quiet.update_ux)
}

///|
test "a finished download stages the release; restarting stays a click away" {
  let dispatch = test_dispatch()
  let downloading = {
    ..test_model(),
    update_ux: DownloadingUpdate(version="0.2.0", progress={
      downloaded_bytes: 0,
      total_bytes: None,
    }),
  }
  let progress = UpdateDownloadProgress(
    downloaded_bytes=42,
    total_bytes=Some(100),
  )
  let (_, progressed) = update(dispatch, progress, downloading)
  let (_, replayed) = update(dispatch, progress, downloading)
  assert_true(progressed.update_ux == replayed.update_ux)
  assert_true(
    progressed.update_ux
    is DownloadingUpdate(
      version="0.2.0",
      progress={ downloaded_bytes: 42, total_bytes: Some(100), },
    ),
  )
  // Downloaded stages the release instead of swapping it: restarting is the
  // user's call.
  let (_, staged) = update(
    dispatch,
    UpdateDownloaded(version="0.2.0"),
    progressed,
  )
  assert_true(staged.update_ux is UpdateReady(version="0.2.0"))
  // With nothing running, the restart click applies immediately.
  let (_, clicked) = update(dispatch, UpdateClicked, staged)
  assert_true(clicked.update_ux is RestartingForUpdate(version="0.2.0"))
}

///|
test "the staged version comes from the host, not the stale check" {
  let dispatch = test_dispatch()
  let downloading = {
    ..test_model(),
    update_ux: DownloadingUpdate(version="0.2.0", progress={
      downloaded_bytes: 0,
      total_bytes: None,
    }),
  }
  // The host's download-time re-check staged a release newer than the one
  // this flow started from; the notification's version wins.
  let (_, staged) = update(
    dispatch,
    UpdateDownloaded(version="0.2.1"),
    downloading,
  )
  assert_true(staged.update_ux is UpdateReady(version="0.2.1"))
}

///|
test "clicking the restored offer retries the download" {
  let dispatch = test_dispatch()
  let available = {
    ..test_model(),
    update_ux: UpdateAvailable(version="0.2.0", installable=true),
  }
  // A retry starts the download again; it is harmless while conversations
  // run, so it does not ask first.
  let (_, clicked) = update(dispatch, UpdateClicked, available)
  assert_true(clicked.update_ux is DownloadingUpdate(version="0.2.0", ..))
}

///|
test "a staged release survives stale check replies and re-check clicks" {
  let dispatch = test_dispatch()
  let staged = { ..test_model(), update_ux: UpdateReady(version="0.2.0"), }
  let (_, after_reply) = update(
    dispatch,
    UpdateCheckFinished(result=CheckUpToDate, explicit=false),
    staged,
  )
  assert_true(after_reply.update_ux is UpdateReady(version="0.2.0"))
  let (_, after_click) = update(dispatch, CheckForUpdates, staged)
  assert_true(after_click.update_ux is UpdateReady(version="0.2.0"))
}

///|
test "restarting asks first while a conversation runs" {
  let dispatch = test_dispatch()
  let busy = {
    ..test_model().replace_conversation({
      ..test_conversation(),
      run: Starting(submission_id="pending-update"),
    }),
    update_ux: UpdateReady(version="0.2.0"),
  }
  let (_, asked) = update(dispatch, UpdateClicked, busy)
  assert_true(asked.update_ux is ConfirmingRestart(version="0.2.0"))
  // Cancel parks the staged release; confirm applies it.
  let (_, kept) = update(dispatch, CancelUpdateRestart, asked)
  assert_true(kept.update_ux is UpdateReady(version="0.2.0"))
  let (_, confirmed) = update(dispatch, ConfirmUpdateRestart, asked)
  assert_true(confirmed.update_ux is RestartingForUpdate(version="0.2.0"))
}

///|
test "a failed download says why and restores the offer" {
  let dispatch = test_dispatch()
  let downloading = {
    ..test_model(),
    update_ux: DownloadingUpdate(version="0.2.0", progress={
      downloaded_bytes: 42,
      total_bytes: Some(100),
    }),
  }
  let (_, failed) = update(
    dispatch,
    UpdateFailed(message="digest mismatch"),
    downloading,
  )
  assert_eq(failed.notifications.length(), 1)
  assert_true(
    failed.notifications[0].message.text(English).contains("digest mismatch"),
  )
  assert_true(
    failed.update_ux is UpdateAvailable(version="0.2.0", installable=true),
  )
}

///|
test "a failed apply says why and withdraws the offer" {
  let dispatch = test_dispatch()
  let restarting = {
    ..test_model(),
    update_ux: RestartingForUpdate(version="0.2.0"),
  }
  let msg = UpdateFailed(message="the app location became read-only")
  let (_, first) = update(dispatch, msg, restarting)
  let (_, replayed) = update(dispatch, msg, restarting)
  for failed in [first, replayed] {
    assert_eq(failed.notifications.length(), 1)
    assert_true(
      failed.notifications[0].message.text(English).contains("read-only"),
    )
    assert_eq(failed.notification_seq, 1)
    assert_true(
      failed.update_ux is UpdateAvailable(version="0.2.0", installable=false),
    )
  }
}

///|
test "a stale check reply cannot clobber a download in flight" {
  let dispatch = test_dispatch()
  let downloading = {
    ..test_model(),
    update_ux: DownloadingUpdate(version="0.2.0", progress={
      downloaded_bytes: 42,
      total_bytes: Some(100),
    }),
  }
  let (_, next) = update(
    dispatch,
    UpdateCheckFinished(result=CheckUpToDate, explicit=false),
    downloading,
  )
  assert_true(next.update_ux is DownloadingUpdate(version="0.2.0", ..))
}

///|
test "late update progress cannot revive an available release" {
  let dispatch = test_dispatch()
  let available = {
    ..test_model(),
    update_ux: UpdateAvailable(version="0.2.0", installable=true),
  }
  let msg = UpdateDownloadProgress(downloaded_bytes=42, total_bytes=Some(100))
  let (_, first) = update(dispatch, msg, available)
  let (_, replayed) = update(dispatch, msg, available)
  assert_true(first.update_ux == available.update_ux)
  assert_true(replayed.update_ux == available.update_ux)
}

///|
test "switching the chat provider leaves the update answer alone" {
  let dispatch = test_dispatch()
  let available = {
    ..test_model(),
    update_ux: UpdateAvailable(version="0.2.0", installable=true),
  }
  // A retired hosted-provider value lands on the BYOK default and the
  // update channel no longer derives from the chat provider.
  let (_, switched) = update(
    dispatch,
    ProviderChanged("openseek-staging"),
    available,
  )
  assert_true(switched.api_provider() is Deepseek)
  assert_true(switched.update_ux is UpdateAvailable(..))
  let (_, kept) = update(dispatch, ProviderChanged("custom"), available)
  assert_true(kept.api_provider() is Custom)
  assert_true(kept.update_ux is UpdateAvailable(..))
}

///|
test "send does not show a prompt until its commit lands" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation(),
    task: "build the thing",
  })
  let (_, sent) = update(dispatch, Send, model)
  // Starting the request changes lifecycle/composer state only.
  inspect(sent.active().messages.length(), content="0")
  inspect(sent.active().watermark, content="0")
  // The durable commit is the first point the prompt becomes transcript.
  let (_, committed) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("build the thing")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    sent,
  )
  inspect(committed.active().messages.length(), content="1")
  guard committed.active().messages[0].kind is User(..) else {
    fail("expected a user item")
  }
  inspect(committed.active().watermark, content="1")
}

///|
test "a replayed commit at or below the watermark is dropped" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation(),
    messages: [
      {
        kind: User(content=Content([Text("already there")])),
        ts: None,
        sequence: None,
      },
    ],
    watermark: 2,
  })
  let (_, next) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=2,
      ts=None,
      item=@protocol.User({
        content: Content([Text("already there")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    model,
  )
  inspect(next.active().messages.length(), content="1")
  inspect(next.active().watermark, content="2")
}

///|
test "a commit past the frontier buffers and flips into a reload" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation(),
    watermark: 1,
  })
  let (_, next) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=5,
      ts=None,
      item=@protocol.User({
        content: Content([Text("from the future")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    model,
  )
  // The gap means missed broadcasts; nothing is applied out of order.
  inspect(next.active().messages.length(), content="0")
  inspect(next.active().watermark, content="1")
  guard next.active().sync is Reloading(buffered~, ..) else {
    fail("expected a reload in flight")
  }
  inspect(buffered.length(), content="1")
  inspect(buffered[0].sequence, content="5")
}

///|
test "commits buffer while a reload is in flight" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation(),
    sync: test_reloading([]),
  })
  let (_, next) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=3,
      ts=None,
      item=@protocol.User({
        content: Content([Text("mid-reload")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    model,
  )
  inspect(next.active().messages.length(), content="0")
  guard next.active().sync is Reloading(buffered~, ..) else {
    fail("expected the reload to stay in flight")
  }
  inspect(buffered.length(), content="1")
}

///|
test "a snapshot drains buffered commits in sequence order" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation()
    // Out of arrival order on purpose; the drain sorts by sequence.
    ,
    sync: test_reloading([
      {
        sequence: 4,
        ts: None,
        item: @protocol.User({
          content: Content([Text("four")]),
          submission_id: None,
        }),
      },
      {
        sequence: 3,
        ts: None,
        item: @protocol.User({
          content: Content([Text("three")]),
          submission_id: None,
        }),
      },
    ]),
  })
  let (_, next) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[
        {
          kind: User(content=Content([Text("one")])),
          ts: None,
          sequence: None,
        },
        {
          kind: Assistant(
            reasoning=None,
            prose=Some("two"),
            calls=[],
            replay=false,
            finished=false,
            end_sequence=None,
          ),
          ts: None,
          sequence: None,
        },
      ],
      watermark=2,
      generation=1,
    ),
    model,
  )
  inspect(next.active().messages.length(), content="4")
  assert_eq(next.active().messages[2].text(), Some("three"))
  assert_eq(next.active().messages[3].text(), Some("four"))
  inspect(next.active().watermark, content="4")
  assert_true(next.active().sync is Synced)
}

///|
test "a snapshot already containing the buffered commits drops them" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation(),
    sync: test_reloading([
      {
        sequence: 2,
        ts: None,
        item: @protocol.User({
          content: Content([Text("dup")]),
          submission_id: None,
        }),
      },
    ]),
  })
  let (_, next) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[
        {
          kind: User(content=Content([Text("one")])),
          ts: None,
          sequence: None,
        },
        {
          kind: User(content=Content([Text("dup")])),
          ts: None,
          sequence: None,
        },
      ],
      watermark=2,
      generation=1,
    ),
    model,
  )
  inspect(next.active().messages.length(), content="2")
  inspect(next.active().watermark, content="2")
  assert_true(next.active().sync is Synced)
}

///|
test "a snapshot with a still-gapped buffer keeps reloading" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation(),
    sync: test_reloading([
      {
        sequence: 9,
        ts: None,
        item: @protocol.User({
          content: Content([Text("far")]),
          submission_id: None,
        }),
      },
    ]),
  })
  let (_, next) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[
        {
          kind: User(content=Content([Text("one")])),
          ts: None,
          sequence: None,
        },
      ],
      watermark=2,
      generation=1,
    ),
    model,
  )
  inspect(next.active().watermark, content="2")
  guard next.active().sync is Reloading(buffered~, ..) else {
    fail("expected another reload for the remaining gap")
  }
  inspect(buffered.length(), content="1")
  inspect(buffered[0].sequence, content="9")
}

///|
test "background retries preserve buffered commits until a later success" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation(),
    messages: [
      { kind: User(content=Content([Text("kept")])), ts: None, sequence: None, },
    ],
    watermark: 1,
    sync: test_reloading([
      {
        sequence: 3,
        ts: None,
        item: @protocol.User({
          content: Content([Text("x")]),
          submission_id: None,
        }),
      },
    ]),
  })
  let model = { ..model, transcript_request_generation: 1, }
  let failure = SessionRefreshFailed(session="desktop-test", generation=1)
  let (_, retrying2) = update_dev(dispatch, failure, model)
  guard retrying2.active().sync is Reloading(attempt=2, buffered=buffered2, ..) else {
    fail("expected the second background attempt")
  }
  inspect(buffered2.length(), content="1")
  let (_, retrying3) = update_dev(dispatch, failure, retrying2)
  guard retrying3.active().sync is Reloading(attempt=3, ..) else {
    fail("expected the third background attempt")
  }
  let (_, failed) = update_dev(dispatch, failure, retrying3)
  guard failed.active().sync is ReloadFailed(buffered=failed_buffer, ..) else {
    fail("expected bounded retry exhaustion")
  }
  inspect(failed_buffer.length(), content="1")
  inspect(failed.active().messages.length(), content="1")
  inspect(failed.notifications.length(), content="0")
  // The next commit starts a fresh generation without applying out of order.
  let (_, retrying) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=2,
      ts=None,
      item=@protocol.User({
        content: Content([Text("next")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    failed,
  )
  guard retrying.active().sync
    is Reloading(generation=2, buffered=retry_buffer, ..) else {
    fail("expected a new generation")
  }
  inspect(retry_buffer.length(), content="2")
  let (_, healed) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[
        {
          kind: User(content=Content([Text("kept")])),
          ts: None,
          sequence: None,
        },
      ],
      watermark=1,
      generation=2,
    ),
    retrying,
  )
  inspect(healed.active().messages.length(), content="3")
  assert_eq(healed.active().messages[1].text(), Some("next"))
  assert_eq(healed.active().messages[2].text(), Some("x"))
  inspect(healed.active().watermark, content="3")
  assert_true(healed.active().sync is Synced)
}

///|
test "reopening an active failed reload restarts it and keeps the buffer" {
  let dispatch = test_dispatch()
  let model = test_model().replace_conversation({
    ..test_conversation(),
    messages: [
      { kind: User(content=Content([Text("kept")])), ts: None, sequence: None, },
    ],
    watermark: 1,
    sync: ReloadFailed(generation=1, buffered=[
      {
        sequence: 2,
        ts: None,
        item: @protocol.User({
          content: Content([Text("two")]),
          submission_id: None,
        }),
      },
    ]),
  })
  let model = { ..model, transcript_request_generation: 1, }
  let (_, reopened) = update(
    dispatch,
    OpenSession(@interop.ChannelId::Local, "desktop-test"),
    model,
  )
  assert_true(
    reopened.loading_conversation
    is Some({ channel: Local, session: "desktop-test", }),
  )
  guard reopened.active().sync
    is Reloading(generation=2, attempt=1, buffered~, ..) else {
    fail("expected the active click to restart the reload")
  }
  inspect(buffered.length(), content="1")
  let (_, loaded) = update_dev(
    dispatch,
    SessionLoaded(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[
        {
          kind: User(content=Content([Text("kept")])),
          ts: None,
          sequence: None,
        },
      ],
      watermark=1,
      generation=2,
    ),
    reopened,
  )
  assert_true(loaded.loading_conversation is None)
  inspect(loaded.active().messages.length(), content="2")
  inspect(loaded.active().watermark, content="2")
  assert_true(loaded.active().sync is Synced)
}

///|
test "stale and lower-watermark snapshots cannot overwrite current state" {
  let dispatch = test_dispatch()
  let current_root = @interop.ChannelId::Local.test_resource("/work/current")
  let model = test_model().replace_conversation({
    ..test_conversation(),
    workspace: Project(root=current_root),
    messages: [
      {
        kind: User(content=Content([Text("current")])),
        ts: None,
        sequence: None,
      },
    ],
    watermark: 5,
    sync: Reloading(
      generation=2,
      attempt=1,
      buffered=[
        {
          sequence: 6,
          ts: None,
          item: @protocol.User({
            content: Content([Text("six")]),
            submission_id: None,
          }),
        },
      ],
      reload_after_current=false,
    ),
  })
  let (_, stale) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[
        {
          kind: User(content=Content([Text("stale generation")])),
          ts: None,
          sequence: None,
        },
      ],
      watermark=9,
      generation=1,
    ),
    model,
  )
  assert_eq(stale.active().messages[0].text(), Some("current"))
  inspect(stale.active().watermark, content="5")
  assert_eq(stale.active().workspace, Project(root=current_root))
  guard stale.active().sync is Reloading(generation=2, attempt=1, ..) else {
    fail("stale generation changed the active reload")
  }
  let (_, lower) = update_dev(
    dispatch,
    SessionRefreshed(
      goal=None,
      goal_markers=[],
      prediction=None,
      session="desktop-test",
      items=[
        {
          kind: User(content=Content([Text("older snapshot")])),
          ts: None,
          sequence: None,
        },
      ],
      watermark=4,
      generation=2,
    ),
    stale,
  )
  assert_eq(lower.active().messages[0].text(), Some("current"))
  inspect(lower.active().watermark, content="5")
  assert_eq(lower.active().workspace, Project(root=current_root))
  guard lower.active().sync is Reloading(generation=2, attempt=2, buffered~, ..) else {
    fail("lower watermark did not retry the current generation")
  }
  inspect(buffered.length(), content="1")
}

///|
test "tool decode semantics wait for their durable error tool result" {
  let dispatch = test_dispatch()
  let semantic = DeviceMsg::Engine(
    Some("r7"),
    @wire.ToolCallDecodeError(
      tool_call_id="call",
      tool_name="edit",
      error="invalid arguments",
    ),
    session="desktop-test",
  )
  // The engine records the response with its undecodable call, then the
  // error result that closes it; the semantic event is only news.
  let call = SessionCommitted(
    session="desktop-test",
    sequence=1,
    ts=None,
    item=@protocol.Assistant({
      content: "",
      tool_calls: Some([{ id: "c1", name: "edit", arguments: "{", }]),
      reasoning_content: None,
      is_replay: None,
    }),
    session_root=@interop.ChannelId::Local.test_store_root(),
  )
  let result = SessionCommitted(
    session="desktop-test",
    sequence=2,
    ts=None,
    item=@protocol.ToolResult({
      data: None,
      tool_call_id: "c1",
      tool_name: "edit",
      content: Content([Text("invalid arguments")]),
      is_error: true,
      brief: None,
    }),
    session_root=@interop.ChannelId::Local.test_store_root(),
  )
  let (_, semantic_first) = update_dev(dispatch, semantic, running_model())
  inspect(semantic_first.active().messages.length(), content="0")
  let (_, called) = update_dev(dispatch, call, semantic_first)
  let (_, committed_after) = update_dev(dispatch, result, called)
  inspect(committed_after.active().messages.length(), content="1")
  guard committed_after.active().messages[0].kind is Assistant(calls=[edit], ..) else {
    fail("expected the response carrying the failed call")
  }
  assert_true(
    edit.outcome
    is Done(content=Content([Text("invalid arguments")]), is_error=true, ..),
  )
  let (_, called_first) = update_dev(dispatch, call, running_model())
  let (_, committed_first) = update_dev(dispatch, result, called_first)
  let (_, semantic_after) = update_dev(dispatch, semantic, committed_first)
  inspect(semantic_after.active().messages.length(), content="1")
}

///|
test "assistant semantic events wait for their durable commit" {
  let dispatch = test_dispatch()
  let (_, thought) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ReasoningMessage(content="think"),
      session="desktop-test",
    ),
    running_model(),
  )
  let (_, answered) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.AssistantMessage(content="answer"),
      session="desktop-test",
    ),
    thought,
  )
  inspect(answered.active().messages.length(), content="0")
  let (_, committed) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=1,
      ts=None,
      item=@protocol.Assistant({
        content: "answer",
        tool_calls: None,
        reasoning_content: Some("think"),
        is_replay: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    answered,
  )
  // One durable item projects as one response, thought and answer together.
  inspect(committed.active().messages.length(), content="1")
  assert_true(
    committed.active().messages[0].kind
    is Assistant(reasoning=Some("think"), ..),
  )
  assert_eq(committed.active().messages[0].text(), Some("answer"))
  inspect(committed.active().watermark, content="1")
}

///|
test "a committed tool result visibly changes its existing call row" {
  let (_, called) = running_conversation().apply_commit(
    1,
    @protocol.Assistant({
      content: "",
      tool_calls: Some([
        { id: "c1", name: "read", arguments: "{\"path\":\"moon.mod\"}", },
      ]),
      reasoning_content: None,
      is_replay: None,
    }),
  )
  inspect(called.messages.length(), content="1")
  let (changed, completed) = called.apply_commit(
    2,
    @protocol.ToolResult({
      data: None,
      tool_call_id: "c1",
      tool_name: "read",
      content: Content([Text("module contents")]),
      is_error: false,
      brief: Some("read moon.mod"),
    }),
  )
  assert_true(changed)
  inspect(completed.messages.length(), content="1")
  guard completed.messages[0].kind is Assistant(calls=[call], ..) else {
    fail("expected the response to keep its one call")
  }
  assert_true(
    call.outcome
    is Done(
      content=Content([Text("module contents")]),
      brief=Some("read moon.mod"),
      ..
    ),
  )
}

///|
test "a delayed assistant commit never clears a newer live delta" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    turn: {
      ..running_conversation().turn,
      live: {
        response: Some("newer turn fragment"),
        reasoning: Some({
          content: "newer reasoning fragment",
          complete: false,
        }),
      },
    },
  })
  let (_, committed) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=1,
      ts=None,
      item=@protocol.Assistant({
        content: "older committed answer",
        tool_calls: None,
        reasoning_content: Some("older reasoning"),
        is_replay: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    model,
  )
  assert_eq(committed.active().turn.live.response, Some("newer turn fragment"))
  assert_eq(
    committed.active().turn.live.reasoning,
    Some({ content: "newer reasoning fragment", complete: false, }),
  )
}

///|
test "a delayed terminal commit never clears a newer live delta" {
  let dispatch = test_dispatch()
  let model = running_model().replace_conversation({
    ..running_conversation(),
    messages: [
      {
        kind: User(content=Content([Text("older prompt")])),
        ts: None,
        sequence: None,
      },
    ],
    watermark: 1,
    turn: {
      ..running_conversation().turn,
      live: {
        ..running_conversation().turn.live,
        response: Some("next turn fragment"),
      },
    },
  })
  let (_, committed) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=2,
      ts=None,
      item=@protocol.Terminal(@protocol.Finished("older answer")),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    model,
  )
  assert_eq(committed.active().turn.live.response, Some("next turn fragment"))
}

///|
test "commit-first assistant semantics do not append again" {
  let dispatch = test_dispatch()
  let streaming = running_model().replace_conversation({
    ..running_conversation(),
    turn: {
      ..running_conversation().turn,
      live: { ..running_conversation().turn.live, response: Some("answer"), },
    },
  })
  let (_, committed) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-test",
      sequence=1,
      ts=None,
      item=@protocol.Assistant({
        content: "answer",
        tool_calls: None,
        reasoning_content: Some("think"),
        is_replay: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    streaming,
  )
  let (_, thought) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.ReasoningMessage(content="think"),
      session="desktop-test",
    ),
    committed,
  )
  let (_, answered) = update_dev(
    dispatch,
    Engine(
      Some("r7"),
      @wire.AssistantMessage(content="answer"),
      session="desktop-test",
    ),
    thought,
  )
  inspect(answered.active().messages.length(), content="1")
  inspect(answered.active().watermark, content="1")
  assert_eq(answered.active().turn.live.response, None)
}

///|
test "a sequence-one commit materializes an unknown hidden conversation" {
  let dispatch = test_dispatch()
  let (_, next) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-elsewhere",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("hi")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    test_model(),
  )
  inspect(next.conversations.length(), content="2")
  inspect(next.active().messages.length(), content="0")
  guard next.find_conversation(@interop.ChannelId::Local, "desktop-elsewhere")
    is Some(hidden) else {
    fail("unknown commit did not materialize its session")
  }
  inspect(hidden.messages.length(), content="1")
  assert_eq(hidden.messages[0].text(), Some("hi"))
  inspect(hidden.watermark, content="1")
  inspect(next.dev().sessions_request_generation, content="1")
  let (_, repeated) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-elsewhere",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("hi")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    next,
  )
  inspect(repeated.dev().sessions_request_generation, content="1")
}

///|
test "a gapped commit for an unknown session materializes then reloads" {
  let dispatch = test_dispatch()
  let (_, next) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-gap",
      sequence=3,
      ts=None,
      item=@protocol.User({
        content: Content([Text("third")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    test_model(),
  )
  guard next.find_conversation(@interop.ChannelId::Local, "desktop-gap")
    is Some(hidden) else {
    fail("gapped commit did not materialize its session")
  }
  inspect(hidden.messages.length(), content="0")
  guard hidden.sync is Reloading(generation=1, buffered~, ..) else {
    fail("unknown gap did not start a snapshot recovery")
  }
  inspect(buffered.length(), content="1")
  inspect(buffered[0].sequence, content="3")
  inspect(next.active_session, content="desktop-test")
}

///|
test "a late commit cannot resurrect a locally known archived session" {
  let dispatch = test_dispatch()
  let model = test_model().with_dev(dev => {
    ..dev,
    archived: [
      {
        id: "desktop-archived",
        title: Some("archived"),
        workspace: @interop.ChannelId::Local.test_project(),
        workspace_name: "",
        updated_at_ms: None,
        model_settings: None,
        pull_requests: [],
      },
    ],
  })
  let (_, next) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-archived",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("stale")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    model,
  )
  assert_true(
    next.find_conversation(@interop.ChannelId::Local, "desktop-archived")
    is None,
  )
  inspect(next.conversations.length(), content="1")
}

///|
test "an archive tombstone blocks commits before the archived list refreshes" {
  let dispatch = test_dispatch()
  let model = test_model().with_archive_override(
    @interop.ChannelId::Local,
    {
      session: "desktop-tombstoned",
      workspace: @interop.ChannelId::Local.test_project(),
    },
    ArchiveStored,
  )
  let (_, next) = update_dev(
    dispatch,
    SessionCommitted(
      session="desktop-tombstoned",
      sequence=1,
      ts=None,
      item=@protocol.User({
        content: Content([Text("stale")]),
        submission_id: None,
      }),
      session_root=@interop.ChannelId::Local.test_store_root(),
    ),
    model,
  )
  assert_true(
    next.find_conversation(@interop.ChannelId::Local, "desktop-tombstoned")
    is None,
  )
  inspect(next.conversations.length(), content="1")
}

///|
test "remote access walks connect states and dedups clicks" {
  let dispatch = test_dispatch()
  let signed_out : RemoteAccess = {
    connected: false,
    managed_by_env: false,
    device_url: None,
  }
  let (_, seeded) = update(
    dispatch,
    RemoteStatusLoaded(signed_out),
    test_model(),
  )
  assert_true(
    seeded.remote_access is Some({ connected: false, device_url: None, .. }),
  )
  let (_, connecting) = update(dispatch, RemoteConnectClicked, seeded)
  assert_true(connecting.account_controls.connecting)
  // A second click while the browser round-trip is pending is a no-op.
  let (second_cmd, second) = update(dispatch, RemoteConnectClicked, connecting)
  assert_true(second.account_controls.connecting)
  ignore(second_cmd)
  let (_, failed) = update(
    dispatch,
    AccountLoaded(connecting.account_epoch, Err(Diagnostic("nope"))),
    connecting,
  )
  assert_false(failed.account_controls.connecting)
  assert_true(failed.account_controls.error is Some(Diagnostic("nope")))
  let signed_in : RemoteAccess = { ..signed_out, connected: true, }
  let (_, done) = update(dispatch, RemoteStatusLoaded(signed_in), connecting)
  assert_true(done.account_controls.connecting)
  assert_true(done.remote_access is Some({ connected: true, .. }))
  // A broadcast keeps the mirror fresh without touching the pending flag.
  let (_, broadcast) = update(
    dispatch,
    RemoteStatusLoaded(signed_out),
    connecting,
  )
  assert_true(broadcast.account_controls.connecting)
}

///|
test "auth status payloads decode by shape" {
  let status = RemoteAccess::from_status({
    connected: true,
    server_url: Some("https://relay.example"),
    managed_by_env: None,
    user: Some({ login: "octocat", avatar_url: "", }),
    device: Some({
      id: "d_abc",
      name: "My Mac",
      url: "https://relay.example/d/d_abc/",
    }),
  })
  assert_true(status.connected)
  assert_true(status.device_url is Some("https://relay.example/d/d_abc/"))
  let signed_out = RemoteAccess::from_status({
    connected: false,
    server_url: None,
    managed_by_env: None,
    user: None,
    device: None,
  })
  assert_false(signed_out.connected)
  assert_true(signed_out.device_url is None)
}

///|
/// Test-only: a desktop-shaped model (browser tabs exist only where the
/// native views do), after one settling dispatch so the per-conversation
/// sync passes have claimed their owners — as any real first message has
/// long done before a tab can open.
fn desktop_model() -> Model {
  let model = { ..test_model(), is_desktop: true, }
  let (_, model) = update(
    test_dispatch(),
    Terminal(@terminal.TabSelected(key="missing-tab")),
    model,
  )
  model
}

///|
test "terminal visibility changes in the root-owned terminal state" {
  let dispatch = test_dispatch()
  let model = test_model()
  assert_false(model.terminal.is_open())
  let (_, opened) = update(dispatch, Terminal(@terminal.ToggleTerminal), model)
  assert_true(opened.terminal.is_open())
  let (_, closed) = update(dispatch, Terminal(@terminal.ToggleTerminal), opened)
  assert_false(closed.terminal.is_open())
}

///|
test "launcher rows open Browser and all Explorer destinations" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  let (_, model) = update(dispatch, ToggleRightPanel, model)
  let (_, model) = update(dispatch, ToggleRightPanelMenu, model)
  assert_true(model.right_panel_menu_open)
  let (_, model) = update(dispatch, BrowserTabRequested, model)
  assert_false(model.right_panel_menu_open)
  assert_true(@dock.active_browser(model.dock_state()) == Some(1))
  let page = @preview.page(model.preview, 1).unwrap()
  assert_true(page.url is None)
  assert_false(page.loading)
  let (_, model) = update(dispatch, ExplorerRequested(ExplorerFiles), model)
  assert_true(model.dock_state().active == Some(@dock.DockTab::FilePicker))
  assert_true(model.file_panel.explorer_mode is ExplorerFiles)
  assert_true(
    model.dock_state().tabs ==
    [@dock.DockTab::Browser(id=1), @dock.DockTab::FilePicker],
  )
  let (_, model) = update(dispatch, ExplorerRequested(ExplorerChanges), model)
  assert_true(model.dock_state().active == Some(@dock.DockTab::FilePicker))
  assert_true(model.file_panel.explorer_mode is ExplorerChanges)
  assert_true(model.file_panel.changes is ChangeListLoading(_))
  // Files is an explicit destination even after Review selected Changes.
  let (_, model) = update(dispatch, ExplorerRequested(ExplorerFiles), model)
  assert_true(model.file_panel.explorer_mode is ExplorerFiles)
  let (_, model) = update(dispatch, ExplorerRequested(ExplorerSearch), model)
  assert_true(model.file_panel.explorer_mode is ExplorerSearch)
  assert_true(model.file_panel.tree_open)
}

///|
test "CloseDockTabs All keeps the empty launcher at the chosen panel size" {
  let dispatch = test_dispatch()
  let (_, browser) = update(dispatch, BrowserTabRequested, {
    ..desktop_model(),
    right_panel_open: true,
  })
  let (_, mixed) = update(dispatch, ExplorerRequested(ExplorerFiles), browser)
  let mixed = {
    ..mixed,
    right_panel_menu_open: true,
    right_panel_expanded: true,
  }
  assert_true(
    mixed.dock_state().tabs ==
    [@dock.DockTab::Browser(id=1), @dock.DockTab::FilePicker],
  )
  let (_, closed) = update(dispatch, CloseDockTabs(All), mixed)
  assert_true(closed.dock_state().tabs.is_empty())
  assert_true(closed.dock_state().active is None)
  assert_true(@preview.page(closed.preview, 1) is None)
  assert_true(closed.right_panel_open)
  assert_false(closed.right_panel_menu_open)
  assert_true(closed.right_panel_expanded)
  let (_, normal) = update(dispatch, CloseDockTabs(All), {
    ..mixed,
    right_panel_expanded: false,
  })
  assert_true(normal.right_panel_open)
  assert_false(normal.right_panel_expanded)
}

///|
test "relative tab close preserves survivors and tears down only selected pages" {
  let dispatch = test_dispatch()
  let (_, first) = update(dispatch, BrowserTabRequested, desktop_model())
  let (_, picker) = update(dispatch, ExplorerRequested(ExplorerFiles), first)
  let (_, second) = update(dispatch, BrowserTabRequested, picker)
  let mixed = { ..second, right_panel_expanded: true, }
  let (_, left) = update(dispatch, CloseDockTabs(ToLeft(FilePicker)), mixed)
  assert_true(
    left.dock_state().tabs ==
    [@dock.DockTab::FilePicker, @dock.DockTab::Browser(id=2)],
  )
  assert_true(left.dock_state().active == Some(@dock.DockTab::Browser(id=2)))
  assert_true(@preview.page(left.preview, 1) is None)
  assert_true(@preview.page(left.preview, 2) is Some(_))
  assert_true(left.right_panel_expanded)
  let (_, right) = update(dispatch, CloseDockTabs(ToRight(FilePicker)), mixed)
  assert_true(
    right.dock_state().tabs ==
    [@dock.DockTab::Browser(id=1), @dock.DockTab::FilePicker],
  )
  assert_true(right.dock_state().active == Some(@dock.DockTab::FilePicker))
  assert_true(@preview.page(right.preview, 1) is Some(_))
  assert_true(@preview.page(right.preview, 2) is None)
  let (_, others) = update(dispatch, CloseDockTabs(Others(FilePicker)), mixed)
  assert_true(others.dock_state().tabs == [@dock.DockTab::FilePicker])
  assert_true(others.dock_state().active == Some(@dock.DockTab::FilePicker))
  assert_true(@preview.page(others.preview, 1) is None)
  assert_true(@preview.page(others.preview, 2) is None)
  assert_true(others.right_panel_open)
  assert_true(others.right_panel_expanded)
}

///|
test "a tree pick fulfills the active picker in place" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  let (_, model) = update(dispatch, ToggleRightPanel, model)
  let (_, model) = update(dispatch, ExplorerRequested(ExplorerFiles), model)
  let (_, model) = update(
    dispatch,
    FileEditor(FileSelected(path=Relative("src/main.mbt"), name="main.mbt")),
    model,
  )
  let model = model.test_resolve_editor("src/main.mbt")
  assert_true(
    model.dock_state().tabs ==
    [@dock.DockTab::File(path=model.test_file("src/main.mbt"))],
  )
  assert_true(
    @dock.active_file(model.dock_state()) ==
    Some(model.test_file("src/main.mbt")),
  )
}

///|
test "a changed row opens the file tab in review mode" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  let (_, model) = update(dispatch, ToggleRightPanel, model)
  let (_, model) = update(dispatch, ExplorerRequested(ExplorerChanges), model)
  let path = @pathx.Relative("src/main.mbt")
  let (_, model) = update(
    dispatch,
    FileEditor(
      ChangedFileSelected({
        path,
        original_path: None,
        index_status: " ",
        worktree_status: "M",
        kind: ChangeModified,
      }),
    ),
    model,
  )
  assert_true(
    model.dock_state().tabs ==
    [@dock.DockTab::File(path=model.test_file(path.0))],
  )
  assert_true(
    @dock.active_file(model.dock_state()) == Some(model.test_file(path.0)),
  )
  assert_true(
    model.file_panel.docs.get(model.test_file(path.0))
    is Some(
      {
        state: TabLoading,
        review: Some({ generation: 1, baseline: ReviewLoading, .. }),
        ..
      },
    ),
  )
}

///|
test "file rows and location jumps cannot open while checkout placement is missing" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let model = desktop_model()
    .replace_conversation({
      ..test_conversation(),
      workspace: Worktree(project=workspace, name="wt"),
    })
    .with_dev(dev => {
      ..dev,
      projects: [workspace],
      worktrees: [
        {
          project: workspace,
          rows: [
            {
              name: "wt",
              sessions: ["desktop-test"],
              path: None,
              codex_thread: None,
              present: false,
            },
          ],
          generation: 1,
        },
      ],
    })
  let path = @pathx.Relative("src/main.mbt")
  let file = @resource.join_relative(workspace, path)
  let (_, ordinary) = update(
    dispatch,
    FileEditor(FileSelected(path~, name="main.mbt")),
    model,
  )
  assert_false(
    ordinary.dock_state().tabs.contains(@dock.DockTab::File(path=file)),
  )
  assert_false(ordinary.file_panel.docs.contains(file))
  let (_, review) = update(
    dispatch,
    FileEditor(
      ChangedFileSelected({
        path,
        original_path: None,
        index_status: " ",
        worktree_status: "M",
        kind: ChangeModified,
      }),
    ),
    model,
  )
  assert_false(
    review.dock_state().tabs.contains(@dock.DockTab::File(path=file)),
  )
  assert_false(review.file_panel.docs.contains(file))
  let (_, jumped) = update(
    dispatch,
    JumpToLocation(
      path="/proj/src/main.mbt",
      range=Some(@common.Range(1, 1, 1, 1)),
      annotation=None,
    ),
    model,
  )
  assert_false(
    jumped.dock_state().tabs.contains(@dock.DockTab::File(path=file)),
  )
  assert_false(jumped.file_panel.docs.contains(file))
  let (_, navigation) = update(
    dispatch,
    FileEditor(
      OpenNavigationLocation(
        owner=file_ctx(model).owner,
        path=file,
        cloud_epoch=None,
        range=@common.Range(1, 1, 1, 1),
      ),
    ),
    model,
  )
  assert_false(
    navigation.dock_state().tabs.contains(@dock.DockTab::File(path=file)),
  )
  assert_false(navigation.file_panel.docs.contains(file))
}

///|
test "language request failures toast once and remain conversation fenced" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  let owner = file_ctx(model).owner
  let msg = FileEditor(
    @fileeditor.LanguageRequestFailed(
      owner~,
      cloud_epoch=None,
      message=@fileeditor.DefinitionFailed(
        @interop.External("workspace index is unavailable"),
      ),
    ),
  )
  let (_, first) = update(dispatch, msg, model)
  let (_, same_input) = update(dispatch, msg, model)
  assert_true(first.notifications == same_input.notifications)
  assert_eq(first.notification_seq, same_input.notification_seq)
  assert_eq(first.notifications.length(), 1)
  assert_eq(
    first.notifications[0].message.text(English),
    "Go to definition failed: workspace index is unavailable",
  )
  let (_, repeated) = update(dispatch, msg, first)
  assert_eq(repeated.notifications.length(), 1)
  let (_, stale) = update(
    dispatch,
    FileEditor(
      @fileeditor.LanguageRequestFailed(
        owner=@interop.Host({ channel: Local, session: "another-conversation", }),
        cloud_epoch=None,
        message=@fileeditor.Diagnostic("late failure"),
      ),
    ),
    repeated,
  )
  assert_true(stale.notifications == repeated.notifications)
}

///|
test "file watcher failures toast once and retain lifecycle state" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  let owner = file_ctx(model).owner
  let root = @interop.ChannelId::Local.test_project()
  let generation = 7
  let panel = {
    ..model.file_panel,
    owner: Some(owner),
    placement: @fileeditor.PlacementLive(@interop.WorkspaceRoot(root~)),
    watching: Some({
      owner: owner.host().unwrap(),
      root,
      files: [],
      directories: [],
      recursive: true,
    }),
    watch_generation: generation,
  }
  let model = { ..model, file_panel: panel, }
  // A live index keeps the recursive watcher desired while the file pane is
  // closed, so the root update's ordinary sync pass preserves this failure.
  let file_emit = dispatch.map(next => FileEditor(next))
  let (_, loading) = @fileeditor.update(
    file_emit,
    @fileeditor.EnsureFileIndex,
    panel,
    file_ctx(model),
  )
  let (_, ready) = @fileeditor.update(
    file_emit,
    @fileeditor.FilesIndexed(
      owner~,
      epoch=loading.request_epoch,
      files=[],
      truncated=false,
    ),
    loading,
    file_ctx(model),
  )
  let model = { ..model, file_panel: ready, }
  let message : @fileeditor.Failure = Diagnostic(
    "File watching stopped: too many open files",
  )
  let failure = FileEditor(
    @fileeditor.FileWatchFailed(
      channel=owner.host().unwrap().channel,
      root~,
      generation="\{file_ctx(model).watch_namespace}:\{generation}",
      message~,
    ),
  )
  let (_, failed) = update(dispatch, failure, model)
  assert_true(failed.file_panel.watch_error == Some(message))
  assert_eq(failed.notifications.length(), 1)
  assert_eq(
    failed.notifications[0].message.text(English),
    message.text(English),
  )
  // The same current-generation notification neither mutates watcher state
  // again nor stacks another toast while the first one is still visible.
  let (_, repeated) = update(dispatch, failure, failed)
  assert_true(repeated.file_panel.watch_error == Some(message))
  assert_eq(repeated.notifications.length(), 1)
  // The file-editor package rejects a failure from another concrete watcher;
  // the root therefore has no accepted failure to announce.
  let (_, stale) = update(
    dispatch,
    FileEditor(
      @fileeditor.FileWatchFailed(
        channel=owner.host().unwrap().channel,
        root~,
        generation="\{file_ctx(model).watch_namespace}:\{generation - 1}",
        message=@fileeditor.Diagnostic("stale watcher failure"),
      ),
    ),
    repeated,
  )
  assert_true(stale.file_panel.watch_error == Some(message))
  assert_eq(stale.notifications.length(), 1)
}

///|
test "a tab the host asks for opens in its conversation's strip, on screen or not" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  // The root update keeps the dock on the active conversation, so the
  // conversation on screen is the model's to name.
  let on_screen = model.dock_owner().host().unwrap()
  let away : @interop.ConversationKey = { channel: Local, session: "s-away", }
  // The conversation on screen shows its agent's page the way a followed
  // link is shown.
  let (_, shown) = update(
    dispatch,
    BrowserOpenRequested(
      request="r-1",
      session=on_screen.session,
      url="https://example.com/",
    ),
    model,
  )
  assert_true(shown.right_panel_open)
  assert_true(@dock.active_browser(shown.dock_state()) == Some(1))
  assert_true(
    @preview.page(shown.preview, 1).unwrap().url == Some("https://example.com/"),
  )
  // Another conversation's agent leaves this screen as it is: its tab waits
  // in that conversation's strip and is the one shown when it returns.
  let (_, elsewhere) = update(
    dispatch,
    BrowserOpenRequested(
      request="r-2",
      session="s-away",
      url="https://example.org/",
    ),
    shown,
  )
  assert_true(elsewhere.dock_state().tabs == shown.dock_state().tabs)
  assert_true(@dock.active_browser(elsewhere.dock_state()) == Some(1))
  assert_true(
    @preview.page(elsewhere.preview, 2).unwrap().url ==
    Some("https://example.org/"),
  )
  let returned = elsewhere.dock_state_for(@interop.Host(away))
  assert_true(returned.tabs == [Browser(id=2)])
  assert_true(@dock.active_browser(returned) == Some(2))
  // And the first conversation's strip is intact when it comes back.
  let back = elsewhere.dock_state_for(@interop.Host(on_screen))
  assert_true(@dock.active_browser(back) == Some(1))
}

///|
test "user and agent tab creation share placement without sharing navigation priority" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  let owner = model.dock_owner().host().unwrap()
  let url = "https://example.com/shared"
  let agent_open = BrowserOpenRequested(
    request="r-shared",
    session=owner.session,
    url~,
  )
  let (_, agent) = update(dispatch, agent_open, model)
  let (_, user) = update(dispatch, ExternalLinkClicked(url), model)
  assert_true(agent.preview == user.preview)
  assert_true(agent.dock_state() == user.dock_state())
  assert_true(agent.browser_pane == user.browser_pane)
  assert_eq(agent.right_panel_open, user.right_panel_open)
  assert_eq(agent.right_panel_menu_open, user.right_panel_menu_open)
  assert_eq(
    agent.file_panel.file_link_generation,
    model.file_panel.file_link_generation,
  )
  assert_eq(
    user.file_panel.file_link_generation,
    model.file_panel.file_link_generation + 1,
  )
  // Re-evaluating each entry point must not allocate into the input model
  // or execute its native-view commands during update.
  for msg in [agent_open, ExternalLinkClicked(url), BrowserTabRequested] {
    let (_, first) = update(dispatch, msg, model)
    let (_, second) = update(dispatch, msg, model)
    assert_true(first.preview == second.preview)
    assert_true(first.dock_state() == second.dock_state())
    assert_true(first.browser_pane == second.browser_pane)
    assert_eq(first.right_panel_open, second.right_panel_open)
    assert_eq(first.right_panel_menu_open, second.right_panel_menu_open)
  }
  assert_true(model.preview.pages.is_empty())
  // User links reuse a matching tab; an explicit MCP open still creates one.
  let (_, reused) = update(dispatch, ExternalLinkClicked(url), user)
  let (_, added) = update(dispatch, agent_open, user)
  assert_eq(reused.dock_state().tabs.length(), 1)
  assert_eq(added.dock_state().tabs.length(), 2)
}

///|
test "the host's typed request for a tab needs no page id" {
  let asked : @protocol.BrowserEventPayload = OpenRequested(
    request="r-1",
    session="s-1",
    url="https://example.com/",
  )
  assert_true(
    browser_event_msg(asked)
    is Some(
      BrowserOpenRequested(
        request="r-1",
        session="s-1",
        url="https://example.com/",
      ),
    ),
  )
}

///|
test "web links open (and reuse) a dock browser tab; other schemes do not" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  let generation = model.file_panel.file_link_generation
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("http://127.0.0.1:5173/"),
    model,
  )
  assert_true(model.right_panel_open)
  assert_eq(model.file_panel.file_link_generation, generation + 1)
  assert_true(@dock.active_browser(model.dock_state()) == Some(1))
  assert_true(
    @preview.page(model.preview, 1).unwrap().url ==
    Some("http://127.0.0.1:5173/"),
  )
  // The terminal component forwards its semantic link action to this same
  // application policy; exercise the policy directly here.
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("https://terminal.example/docs"),
    model,
  )
  assert_eq(model.dock_state().tabs.length(), 2)
  assert_eq(model.file_panel.file_link_generation, generation + 2)
  assert_true(@dock.active_browser(model.dock_state()) == Some(2))
  assert_true(
    @preview.page(model.preview, 2).unwrap().url ==
    Some("https://terminal.example/docs"),
  )
  // The same URL re-activates the existing tab instead of duplicating, and
  // the reuse re-navigates so the view cannot keep showing a stale page.
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("http://127.0.0.1:5173/"),
    model,
  )
  assert_eq(model.dock_state().tabs.length(), 2)
  assert_eq(model.preview.pages.length(), 2)
  assert_true(@dock.active_browser(model.dock_state()) == Some(1))
  assert_true(
    @preview.page(model.preview, 1).unwrap().url ==
    Some("http://127.0.0.1:5173/"),
  )
  assert_true(@preview.page(model.preview, 1).unwrap().loading)
  assert_eq(model.file_panel.file_link_generation, generation + 3)
  // External sites are web pages too: they get their own tab.
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("https://github.com/moonbit"),
    model,
  )
  assert_eq(model.dock_state().tabs.length(), 3)
  assert_true(@dock.active_browser(model.dock_state()) == Some(3))
  assert_eq(model.file_panel.file_link_generation, generation + 4)
  // A non-web scheme keeps the system handler: no tab appears.
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("mailto:someone@example.com"),
    model,
  )
  assert_eq(model.dock_state().tabs.length(), 3)
  assert_eq(model.file_panel.file_link_generation, generation + 4)
  // So does a link clicked on another screen, where the dock is not on
  // screen to show a tab — Settings' device-page link wants the browser the
  // user is signed in to anyway.
  let (_, settings) = update(
    dispatch,
    ExternalLinkClicked("https://openseek.test/d/abc"),
    { ..model, management_dialog: Some(Settings(General)), },
  )
  assert_eq(settings.dock_state().tabs.length(), 3)
  assert_eq(settings.preview.pages.length(), 3)
  assert_eq(settings.file_panel.file_link_generation, generation + 4)
}

///|
test "Codex web links use the same dock browser route as OpenSeek" {
  let dispatch = test_dispatch()
  let codex = @codex.State::from_thread_snapshot({
    "thread": {
      "id": "codex-thread-1",
      "preview": "Open its pull request",
      "cwd": "/work/codex-project",
      "turns": [],
    },
  })
  // Exercise the same root transition as a sidebar click. It selects the
  // Codex screen and, before a later PR click can arrive, reconciles the live
  // dock strip from the OpenSeek conversation owner to this Codex task.
  let (_, model) = update(dispatch, CodexOpenThread("codex-thread-1"), {
    ..desktop_model(),
    codex,
  })
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("https://github.com/moonbit-community/pty/pull/18"),
    model,
  )
  assert_true(model.right_panel_open)
  assert_true(@dock.active_browser(model.dock_state()) == Some(1))
  assert_true(
    @preview.page(model.preview, 1).unwrap().url ==
    Some("https://github.com/moonbit-community/pty/pull/18"),
  )
}

///|
test "same-URL reuse scans this strip, not the global page map" {
  let dispatch = test_dispatch()
  let url = "http://127.0.0.1:5173/"
  // Another conversation's parked strip already holds this URL: its page
  // sits in the global map with no tab in this strip. It must not shadow
  // this strip's own tab.
  let (foreign, _) = @preview.open_page(@preview.State::empty(), url~)
  let model = { ..desktop_model(), preview: foreign, }
  let (_, model) = update(dispatch, ExternalLinkClicked(url), model)
  assert_eq(model.dock_state().tabs.length(), 1)
  assert_eq(model.preview.pages.length(), 2)
  // A repeat click re-activates this strip's tab instead of stacking a
  // duplicate per click.
  let (_, model) = update(dispatch, ExternalLinkClicked(url), model)
  assert_eq(model.dock_state().tabs.length(), 1)
  assert_eq(model.preview.pages.length(), 2)
}

///|
test "a remote console routes loopback links to the system browser too" {
  let dispatch = test_dispatch()
  // test_model is desktop-shaped except for the flag; without native views
  // the dock must not grow browser tabs.
  let model = test_model()
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("http://127.0.0.1:5173/"),
    model,
  )
  assert_true(model.dock_state().tabs.is_empty())
  assert_true(model.preview.pages.is_empty())
}

///|
test "re-clicking a chat link re-navigates the reused tab to the clicked URL" {
  // The reuse matched the page's optimistic URL mirror, which can have
  // drifted from what the native view shows — the clicked link must win over
  // whatever the tab currently displays, and the stale pane placement must
  // not survive a possibly rebuilt view (#1021).
  let dispatch = test_dispatch()
  let model = desktop_model()
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("http://127.0.0.1:5173/"),
    model,
  )
  let rect : @preview.Rect = { x: 480, y: 46, width: 640, height: 700, }
  let (_, model) = update(dispatch, BrowserPaneMeasured(rect~), model)
  assert_true(model.browser_pane.shown == Some(1))
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("https://github.com/moonbit"),
    model,
  )
  assert_true(@dock.active_browser(model.dock_state()) == Some(2))
  // Back to the first link: its tab re-activates AND re-navigates.
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("http://127.0.0.1:5173/"),
    model,
  )
  assert_eq(model.dock_state().tabs.length(), 2)
  assert_true(@dock.active_browser(model.dock_state()) == Some(1))
  let page = @preview.page(model.preview, 1).unwrap()
  assert_true(page.url == Some("http://127.0.0.1:5173/"))
  assert_eq(page.input, "http://127.0.0.1:5173/")
  assert_true(page.loading)
  assert_true(page.failure is None)
  // A rebuilt view arrives hidden at a placeholder size, so the placement
  // the old view had is dropped for the next sync to re-measure.
  assert_true(model.browser_pane.shown is None)
  assert_true(model.browser_pane.rect is None)
  // …and the re-measure places the view again.
  let (_, model) = update(dispatch, BrowserPaneMeasured(rect~), model)
  assert_true(model.browser_pane.shown == Some(1))
  assert_true(model.browser_pane.rect == Some(rect))
}

///|
test "submitting the address bar normalizes the draft and commits it" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  let (_, model) = update(dispatch, ToggleRightPanel, model)
  let (_, model) = update(dispatch, BrowserTabRequested, model)
  let (_, model) = update(
    dispatch,
    BrowserAddressEdited("localhost:5173"),
    model,
  )
  let generation = model.file_panel.file_link_generation
  let (_, model) = update(dispatch, BrowserNavigateSubmitted, model)
  let page = @preview.page(model.preview, 1).unwrap()
  assert_true(page.url == Some("http://localhost:5173"))
  assert_eq(page.input, "http://localhost:5173")
  assert_true(page.loading)
  assert_eq(model.file_panel.file_link_generation, generation + 1)
  // A non-navigable draft changes nothing — including a bare scheme, which
  // the host would reject after the URL had already been committed.
  let (_, edited) = update(dispatch, BrowserAddressEdited("two words"), model)
  let (_, unchanged) = update(dispatch, BrowserNavigateSubmitted, edited)
  assert_true(
    @preview.page(unchanged.preview, 1).unwrap().url ==
    Some("http://localhost:5173"),
  )
  assert_eq(
    unchanged.file_panel.file_link_generation,
    model.file_panel.file_link_generation,
  )
  let (_, edited) = update(dispatch, BrowserAddressEdited("http://"), unchanged)
  let (_, still) = update(dispatch, BrowserNavigateSubmitted, edited)
  assert_true(
    @preview.page(still.preview, 1).unwrap().url ==
    Some("http://localhost:5173"),
  )
  assert_eq(
    still.file_panel.file_link_generation,
    model.file_panel.file_link_generation,
  )
}

///|
test "navigating an already-placed tab re-places its view" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("http://127.0.0.1:5173/"),
    model,
  )
  let rect : @preview.Rect = { x: 480, y: 46, width: 640, height: 700, }
  let (_, model) = update(dispatch, BrowserPaneMeasured(rect~), model)
  assert_true(model.browser_pane.shown == Some(1))
  // The host may have rebuilt the view under `browser.navigate` (nothing
  // acknowledges the ops that placed the old one), and a rebuilt view is
  // hidden at a placeholder size. Keeping the placement would leave the tab
  // blank until an unrelated resize, so the submission drops it…
  let (_, edited) = update(
    dispatch,
    BrowserAddressEdited("https://github.com/moonbit"),
    model,
  )
  let (_, navigated) = update(dispatch, BrowserNavigateSubmitted, edited)
  assert_true(navigated.browser_pane.shown is None)
  assert_true(navigated.browser_pane.rect is None)
  // …and the re-measure it provokes places the view again.
  let (_, replaced) = update(dispatch, BrowserPaneMeasured(rect~), navigated)
  assert_true(replaced.browser_pane.shown == Some(1))
  assert_true(replaced.browser_pane.rect == Some(rect))
}

///|
test "Search reuses the picker and keeps a request when its Explorer tab leaves" {
  let dispatch = test_dispatch()
  let (_, opened) = update(
    dispatch,
    ExplorerRequested(ExplorerSearch),
    desktop_model(),
  )
  assert_true(opened.right_panel_open)
  assert_true(opened.dock_state().active is Some(@dock.DockTab::FilePicker))
  assert_true(opened.dock_state().tabs == [@dock.DockTab::FilePicker])
  assert_true(opened.file_panel.explorer_mode is ExplorerSearch)
  assert_true(opened.file_panel.tree_open)
  let (_, reopened_picker) = update(
    dispatch,
    ExplorerRequested(ExplorerSearch),
    opened,
  )
  assert_true(reopened_picker.dock_state().tabs == [@dock.DockTab::FilePicker])
  let (_, edited) = update(
    dispatch,
    FileEditor(Search(@grep_search.QueryChanged("moon"))),
    reopened_picker,
  )
  let (_, running) = update(
    dispatch,
    FileEditor(Search(@grep_search.Submit)),
    edited,
  )
  let (_, files) = update(
    dispatch,
    FileEditor(@fileeditor.ExplorerModeSelected(ExplorerFiles)),
    running,
  )
  let (_, reopened) = update(dispatch, ExplorerRequested(ExplorerSearch), files)
  assert_true(reopened.dock_state().tabs == [@dock.DockTab::FilePicker])
  assert_true(reopened.file_panel.explorer_mode is ExplorerSearch)
}

///|
test "a Search result fulfills the picker and keeps Search open beside the file" {
  let dispatch = test_dispatch()
  let (_, opened) = update(
    dispatch,
    ExplorerRequested(ExplorerSearch),
    desktop_model(),
  )
  let (_, edited) = update(
    dispatch,
    FileEditor(Search(@grep_search.QueryChanged("moon"))),
    opened,
  )
  let path = @pathx.Relative("src/main.mbt")
  let file = opened.test_file(path.0)
  let range = @common.Range(4, 2, 4, 6)
  let (_, selected) = update(
    dispatch,
    FileEditor(SearchMatchSelected(path=path.0, range~)),
    edited,
  )
  let selected = selected.test_resolve_editor(path.0)
  assert_true(selected.dock_state().tabs == [@dock.DockTab::File(path=file)])
  assert_true(@dock.active_file(selected.dock_state()) == Some(file))
  assert_true(selected.file_panel.explorer_mode is ExplorerSearch)
  assert_true(selected.file_panel.tree_open)
  assert_true(
    selected.file_panel.docs.get(file)
    is Some({ review: None, state: TabLoading, .. }),
  )

  // Opening Search again appends the one shared picker. Returning to an
  // existing picker tab after hiding the tree reopens it; picking the already
  // open file removes that picker and activates the existing file tab.
  let (_, picker) = update(
    dispatch,
    ExplorerRequested(ExplorerSearch),
    selected,
  )
  assert_true(
    picker.dock_state().tabs ==
    [@dock.DockTab::File(path=file), @dock.DockTab::FilePicker],
  )
  let (_, back_to_file) = update(
    dispatch,
    Dock(TabActivated(@dock.DockTab::File(path=file))),
    picker,
  )
  let (_, tree_closed) = update(
    dispatch,
    FileEditor(@fileeditor.ToggleTree),
    back_to_file,
  )
  assert_false(tree_closed.file_panel.tree_open)
  let (_, picker) = update(
    dispatch,
    Dock(TabActivated(@dock.DockTab::FilePicker)),
    tree_closed,
  )
  assert_true(picker.file_panel.tree_open)
  let (_, reused) = update(
    dispatch,
    FileEditor(SearchMatchSelected(path=path.0, range~)),
    picker,
  )
  let reused = reused.test_resolve_editor(path.0)
  assert_true(reused.dock_state().tabs == [@dock.DockTab::File(path=file)])
  assert_true(@dock.active_file(reused.dock_state()) == Some(file))
  assert_true(reused.file_panel.explorer_mode is ExplorerSearch)
  assert_true(reused.file_panel.tree_open)
}

///|
test "narrow Search drill-down hides and restores the retained Explorer" {
  let dispatch = test_dispatch()
  let (_, narrow) = update(
    dispatch,
    ViewportResized(width=390),
    desktop_model(),
  )
  let (_, opened) = update(dispatch, ExplorerRequested(ExplorerSearch), narrow)
  let (_, edited) = update(
    dispatch,
    FileEditor(Search(@grep_search.QueryChanged("needle"))),
    opened,
  )
  let path = @pathx.Relative("src/narrow.mbt")
  let range = @common.Range(1, 1, 1, 7)
  let (_, drilled) = update(
    dispatch,
    FileEditor(SearchMatchSelected(path=path.0, range~)),
    edited,
  )
  let drilled = drilled.test_resolve_editor(path.0)
  assert_true(drilled.file_panel.explorer_mode is ExplorerSearch)
  assert_false(drilled.file_panel.tree_open)
  let (_, restored) = update(
    dispatch,
    FileEditor(@fileeditor.ToggleTree),
    drilled,
  )
  assert_true(restored.file_panel.tree_open)
  assert_true(restored.file_panel.explorer_mode is ExplorerSearch)
}

///|
test "Search requests survive hidden Explorer Browser and panel states" {
  let dispatch = test_dispatch()
  let (_, opened) = update(
    dispatch,
    ExplorerRequested(ExplorerSearch),
    desktop_model(),
  )
  let path = @pathx.Relative("src/main.mbt")
  let range = @common.Range(2, 1, 2, 5)
  let (_, file) = update(
    dispatch,
    FileEditor(SearchMatchSelected(path=path.0, range~)),
    opened,
  )
  let file = file.test_resolve_editor(path.0)
  let (_, edited) = update(
    dispatch,
    FileEditor(Search(@grep_search.QueryChanged("moon"))),
    file,
  )
  let (_, running) = update(
    dispatch,
    FileEditor(Search(@grep_search.Submit)),
    edited,
  )

  let (_, tree_hidden) = update(
    dispatch,
    FileEditor(@fileeditor.ToggleTree),
    running,
  )
  let (_, browser) = update(dispatch, BrowserTabRequested, tree_hidden)
  let (_, panel_closed) = update(dispatch, ToggleRightPanel, browser)
  assert_false(panel_closed.right_panel_open)
}

///|
test "pane measurements place the active view and idempotently settle" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("http://127.0.0.1:5173/"),
    model,
  )
  let rect : @preview.Rect = { x: 480, y: 46, width: 640, height: 700, }
  let (_, model) = update(dispatch, BrowserPaneMeasured(rect~), model)
  assert_true(model.browser_pane.shown == Some(1))
  assert_true(model.browser_pane.rect == Some(rect))
  let (_, again) = update(dispatch, BrowserPaneMeasured(rect~), model)
  assert_true(again == model)
  // A zero-size measurement (the observer firing against a hidden pane)
  // never places the view.
  let zero : @preview.Rect = { x: 0, y: 0, width: 0, height: 0, }
  let (_, still) = update(dispatch, BrowserPaneMeasured(rect=zero), model)
  assert_true(still.browser_pane.rect == Some(rect))
}

///|
test "the launcher popup and final tab close both retire the shown view" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("http://127.0.0.1:5173/"),
    model,
  )
  let rect : @preview.Rect = { x: 480, y: 46, width: 640, height: 700, }
  let (_, model) = update(dispatch, BrowserPaneMeasured(rect~), model)
  assert_true(model.browser_pane.shown == Some(1))
  // The popup overlaps the pane, so the native view must hide under it.
  let (_, covered) = update(dispatch, ToggleRightPanelMenu, model)
  assert_true(covered.browser_pane.shown is None)
  // Closing the tab drops the page and the placement.
  let closing = { ..model, right_panel_expanded: true, }
  let (_, closed) = update(
    dispatch,
    Dock(TabClosed(@dock.DockTab::Browser(id=1))),
    closing,
  )
  let (_, closed_again) = update(
    dispatch,
    Dock(TabClosed(@dock.DockTab::Browser(id=1))),
    closing,
  )
  assert_true(closed_again == closed)
  assert_true(closed.browser_pane.shown is None)
  assert_true(@preview.page(closed.preview, 1) is None)
  assert_true(closed.dock_state().tabs.is_empty())
  assert_false(closed.right_panel_open)
  assert_false(closed.right_panel_menu_open)
  assert_false(closed.right_panel_expanded)
}

///|
test "closing a background Browser tab keeps the shown view placement" {
  let dispatch = test_dispatch()
  let (_, first) = update(
    dispatch,
    ExternalLinkClicked("http://127.0.0.1:5173/one"),
    desktop_model(),
  )
  let (_, second) = update(
    dispatch,
    ExternalLinkClicked("http://127.0.0.1:5173/two"),
    first,
  )
  let rect : @preview.Rect = { x: 480, y: 46, width: 640, height: 700, }
  let (_, shown) = update(dispatch, BrowserPaneMeasured(rect~), second)
  assert_true(shown.browser_pane.shown == Some(2))
  let (_, closed) = update(
    dispatch,
    Dock(TabClosed(@dock.DockTab::Browser(id=1))),
    shown,
  )
  assert_true(closed.browser_pane.shown == Some(2))
  assert_true(closed.browser_pane.rect == Some(rect))
  assert_true(@preview.page(closed.preview, 1) is None)
  assert_true(@preview.page(closed.preview, 2) is Some(_))
  assert_true(closed.right_panel_open)
}

///|
test "full-screen modals hide the native view and closing restores it" {
  let dispatch = test_dispatch()
  let model = desktop_model()
  let (_, model) = update(
    dispatch,
    ExternalLinkClicked("http://127.0.0.1:5173/"),
    model,
  )
  let rect : @preview.Rect = { x: 480, y: 46, width: 640, height: 700, }
  let (_, model) = update(dispatch, BrowserPaneMeasured(rect~), model)
  assert_true(model.browser_pane.shown == Some(1))
  // The workspace picker's modal covers the pane; native views z-order
  // above HTML, so the view must hide first.
  let (_, covered) = update(dispatch, PickProject(Local), model)
  assert_true(covered.project_picker is Some(_))
  assert_true(covered.browser_pane.shown is None)
  // Closing the modal re-measures; the next measurement re-places the view.
  let (_, closed) = update(
    dispatch,
    ProjectPicker(@project_picker.Msg::Close),
    covered,
  )
  let (_, restored) = update(dispatch, BrowserPaneMeasured(rect~), closed)
  assert_true(restored.browser_pane.shown == Some(1))
  // Setup API owns the whole screen too. The browser is a native view above
  // the HTML shell, so opening the modal must hide it; dismissing the modal
  // then re-measures and restores the active Browser tab.
  let (_, setup) = update(dispatch, OpenApiSetup, restored)
  assert_true(setup.api_setup_open)
  assert_true(setup.browser_pane.shown is None)
  let (_, setup_closed) = update(dispatch, DismissApiSetup, setup)
  assert_false(setup_closed.api_setup_open)
  let (_, setup_restored) = update(
    dispatch,
    BrowserPaneMeasured(rect~),
    setup_closed,
  )
  assert_true(setup_restored.browser_pane.shown == Some(1))
  // The composer's git popover opens upward over the pane's bottom-left
  // corner, so a native view left showing would paint straight over it. The
  // popover needs a branch to have a trigger at all, so give the
  // conversation one before opening it.
  let (_, on_branch) = update_dev(dispatch, branch_reply("feature/x"), restored)
  let (_, detailing) = update(dispatch, ToggleGitDetails, on_branch)
  assert_true(detailing.browser_pane.shown is None)
  // So do the other two surfaces `view.mbt` appends beside the picker: the
  // archive-discard confirmation and Quick Open.
  let (_, archiving) = update_dev(
    dispatch,
    ArchiveNeedsForce(session="desktop-test", refusal={
      worktree: "wt-1",
      dirty_paths: ["desktop/lepus"],
      dirty_path_count: 1,
    }),
    restored,
  )
  assert_true(archiving.archive_confirm is Some(_))
  assert_true(archiving.browser_pane.shown is None)
  let (_, searching) = update(
    dispatch,
    QuickOpenOpen(@quick_open.Symbols),
    restored,
  )
  assert_true(searching.quick_open.is_open())
  assert_true(searching.browser_pane.shown is None)
}

///|
/// Test-only: a page whose parent conversation owns one sub-run lane and whose
/// store also holds that sub-run's child transcript.
fn subrun_page(active~ : String, child_sync? : TranscriptSync) -> Model {
  let lane : @subrun.Lane = {
    id: "sr-1",
    kind: "explore",
    label: "where is X",
    steps: 0,
    activity: "",
    run: Some("r7"),
  }
  let base = running_conversation()
  let parent = { ..base, turn: { ..base.turn, subruns: [lane], }, }
  let child = {
    ..empty_conversation(
      @interop.ChannelId::Local,
      "desktop-test-sr-1",
      @interop.ChannelId::Local.test_project(),
    )
    // A child already read once. The positive watermark is what proves a
    // durable record exists, which is `can_reload_transcript`'s gate.
    ,
    watermark: 4,
    sync: child_sync.unwrap_or(Synced),
  }
  {
    ..test_model().replace_conversation(parent).replace_conversation(child),
    active_session: active,
  }
}

///|
fn subrun_child_of(model : Model) -> Conversation raise {
  guard model.find_conversation(@interop.ChannelId::Local, "desktop-test-sr-1")
    is Some(child) else {
    fail("expected the sub-run's child conversation")
  }
  child
}

///|
test "a sub-run's progress refreshes the child transcript on screen" {
  // No follower broadcasts a child's commits, so this probe push is the only
  // thing that can move a transcript the reader opened mid-run.
  let page = subrun_page(active="desktop-test-sr-1")
  let (_, next) = update_dev(
    test_dispatch(),
    SubrunProgressed(
      id="sr-1",
      session="desktop-test-sr-1",
      steps=3,
      activity="shell",
    ),
    page,
  )
  // A fresh generation was minted for the read. `Cmd` is opaque, so this is
  // what separates an issued load from a conversation parked in `Reloading`
  // with nothing on the way to settle it.
  let generation = page.transcript_request_generation + 1
  assert_eq(next.transcript_request_generation, generation)
  guard subrun_child_of(next).sync
    is Reloading(generation=minted, reload_after_current=false, ..) else {
    fail("expected the viewed child to start a background reload")
  }
  assert_eq(minted, generation)
  // The reply that generation fences is accepted and adopted, proving the read
  // this started is one the model can actually settle.
  let (_, settled) = update_dev(
    test_dispatch(),
    SessionRefreshed(
      session="desktop-test-sr-1",
      items=[
        {
          kind: Assistant(
            reasoning=Some("child thought"),
            prose=None,
            calls=[],
            replay=false,
            finished=false,
            end_sequence=None,
          ),
          ts: None,
          sequence: Some(5),
        },
      ],
      watermark=5,
      goal=None,
      goal_markers=[],
      prediction=None,
      generation~,
    ),
    next,
  )
  let child = subrun_child_of(settled)
  assert_true(child.sync is Synced)
  assert_eq(child.watermark, 5)
  assert_eq(child.messages.length(), 1)
  // The parent's lane still advances: the two readers are independent.
  guard next.find_conversation(@interop.ChannelId::Local, "desktop-test")
    is Some(parent) else {
    fail("expected the parent conversation to survive")
  }
  assert_eq(parent.turn.subruns[0].steps, 3)
  assert_eq(parent.turn.subruns[0].activity, "shell")
}

///|
test "a sub-run's progress leaves a child nobody is viewing alone" {
  // Reading the parent while its child works is the ordinary case; re-reading
  // a record no one is looking at is work with no reader.
  let (_, next) = update_dev(
    test_dispatch(),
    SubrunProgressed(
      id="sr-1",
      session="desktop-test-sr-1",
      steps=3,
      activity="shell",
    ),
    subrun_page(active="desktop-test"),
  )
  assert_true(subrun_child_of(next).sync is Synced)
  guard next.find_conversation(@interop.ChannelId::Local, "desktop-test")
    is Some(parent) else {
    fail("expected the parent conversation to survive")
  }
  assert_eq(parent.turn.subruns[0].steps, 3)
}

///|
test "progress during an in-flight read is coalesced, not dropped" {
  // `begin_transcript_reload` would answer this with `None` and lose the
  // signal. The probe publishes only when the child ADVANCED, so a dropped
  // signal can be the last one ever sent — the transcript would then sit one
  // step short with nothing left to correct it.
  let (_, next) = update_dev(
    test_dispatch(),
    SubrunProgressed(
      id="sr-1",
      session="desktop-test-sr-1",
      steps=3,
      activity="shell",
    ),
    subrun_page(
      active="desktop-test-sr-1",
      child_sync=Reloading(
        generation=1,
        attempt=1,
        buffered=[],
        reload_after_current=false,
      ),
    ),
  )
  guard subrun_child_of(next).sync
    is Reloading(generation=1, reload_after_current=true, ..) else {
    fail("expected the in-flight read to be followed by one fresh generation")
  }
}

///|
test "a lane whose parent is gone still refreshes the child on screen" {
  // The lane update must not be a precondition for the refresh: they answer
  // to different conversations.
  let page = subrun_page(active="desktop-test-sr-1")
  let orphaned = {
    ..page,
    conversations: page.conversations.filter(conv => {
      conv.session_id != "desktop-test"
    }),
  }
  let (_, next) = update_dev(
    test_dispatch(),
    SubrunProgressed(
      id="sr-1",
      session="desktop-test-sr-1",
      steps=3,
      activity="shell",
    ),
    orphaned,
  )
  guard subrun_child_of(next).sync is Reloading(..) else {
    fail("expected the viewed child to reload without its parent")
  }
}

///|
test "a sub-run's finish refreshes the child transcript one last time" {
  // The host cancels the progress probe at the finish bracket without a final
  // poll, and the probe sleeps before it reads — so the child's last writes,
  // its report among them, arrive here or nowhere.
  let page = subrun_page(active="desktop-test-sr-1")
  let (_, next) = update_dev(
    test_dispatch(),
    Engine(
      Some("r7"),
      @wire.SubrunFinished(
        id="sr-1",
        status="captured",
        steps=7,
        prompt_tokens=30,
        unaccounted=None,
        completion_tokens=0,
      ),
      session="desktop-test",
    ),
    page,
  )
  assert_eq(
    next.transcript_request_generation,
    page.transcript_request_generation + 1,
  )
  guard subrun_child_of(next).sync is Reloading(..) else {
    fail("expected the finish to catch the child transcript up")
  }
}

///|
/// A workflow's brackets record the run, and the sub-run brackets the host
/// synthesizes from its sidecar give the run its rows — the SAME bracket that
/// opens a child's lane. A sub-run outside the run's reserved block is an
/// ordinary child and touches no row.
test "a workflow's brackets and its children's brackets build the run's rows" {
  let conv = { ..test_conversation(), run: Open(run_id="r1", stage=Opened), }
  let (_, opened) = apply_engine_event(
    conv,
    WorkflowOpened(
      id="wf-5",
      journal="/store/run-wf-5/journal.jsonl",
      events="/store/run-wf-5/events.jsonl",
      first_child=5,
      child_count=32,
    ),
    Some("r1"),
  )
  inspect(opened.workflows.length(), content="1")
  let (_, child) = apply_engine_event(
    opened,
    SubrunOpened(id="sr-5", kind="explore", label="scout:x"),
    Some("r1"),
  )
  inspect(child.visible_subruns().length(), content="1")
  inspect(child.workflows[0].rows.length(), content="1")
  inspect(child.workflows[0].running(), content="1")
  let (_, other) = apply_engine_event(
    child,
    SubrunOpened(id="sr-2", kind="explore", label="elsewhere"),
    Some("r1"),
  )
  inspect(other.visible_subruns().length(), content="2")
  inspect(other.workflows[0].rows.length(), content="1")
  let (_, closed) = apply_engine_event(
    other,
    SubrunClosed(
      id="sr-5",
      status="captured",
      steps=12,
      tokens=3400,
      unaccounted=None,
    ),
    Some("r1"),
  )
  inspect(closed.workflows[0].running(), content="0")
  inspect(closed.workflows[0].rows[0].steps, content="12")
  // The lane is gone, as for any captured sub-run; the row stays.
  inspect(closed.visible_subruns().length(), content="1")
  let (_, done) = apply_engine_event(
    closed,
    WorkflowClosed(id="wf-5"),
    Some("r1"),
  )
  inspect(done.workflows[0].closed, content="true")
  inspect(done.workflows[0].rows.length(), content="1")
}

///|
/// A resolved call reaches the run through the parent session the entry
/// names. A conversation this page does not hold gets nothing: only a bracket
/// knows a run exists, and an entry is never a reason to invent one.
test "a workflow entry refines the parent conversation's run" {
  let base = running_conversation()
  let parent = {
    ..base,
    workflows: @workflow.opened(
      [],
      id="wf-5",
      session=base.session_id,
      first_child=5,
      child_count=32,
    ),
  }
  let model = test_model().replace_conversation(parent)
  let entry : @workflow.Entry = {
    workflow: "wf-5",
    session: base.session_id,
    child: "\{base.session_id}-sr-5",
    kind: "explore",
    label: "scout:x",
    phase: Some("survey"),
    status: "captured",
    steps: 12,
    prompt_tokens: 3000,
    completion_tokens: 400,
    cost_usd: Some(0.01),
    unaccounted: None,
    started_at: Some(1788535817640.0),
    finished_at: Some(1788535817648.0),
  }
  let (_, next) = update_dev(
    test_dispatch(),
    WorkflowEntryArrived(@interop.ChannelId::Local, entry),
    model,
  )
  guard next.find_conversation(@interop.ChannelId::Local, base.session_id)
    is Some(conv) else {
    fail("expected the parent conversation")
  }
  inspect(conv.workflows[0].rows.length(), content="1")
  inspect(conv.workflows[0].rows[0].ordinal, content="5")
  debug_inspect(conv.workflows[0].rows[0].phase, content="Some(\"survey\")")
  debug_inspect(conv.workflows[0].cost_usd(), content="Some(0.01)")
  let (_, same) = update_dev(
    test_dispatch(),
    WorkflowEntryArrived(@interop.ChannelId::Local, {
      ..entry,
      session: "elsewhere",
    }),
    next,
  )
  assert_true(
    same.find_conversation(@interop.ChannelId::Local, "elsewhere") is None,
  )
  guard same.find_conversation(@interop.ChannelId::Local, base.session_id)
    is Some(untouched) else {
    fail("expected the parent conversation")
  }
  inspect(untouched.workflows[0].rows.length(), content="1")
}

///|
test "file context inherits the conversation model and its reasoning family" {
  let model = {
    ..test_model(),
    default_model: Deepseek(V4Pro),
    openseek_reasoning: ThinkingMax,
    glm_reasoning: ThinkingOff,
  }
  let conv = test_conversation()
  for engine_model in [@deepseek.Model::Deepseek(V4Flash), Glm(G53)] {
    let ctx = file_ctx(model.replace_conversation({ ..conv, engine_model, }))
    assert_eq(ctx.model, engine_model.to_string())
    assert_eq(
      ctx.thinking,
      if engine_model is Glm(G53) {
        Some(@protocol.ThinkingOff)
      } else {
        Some(@protocol.ThinkingMax)
      },
    )
  }
}

///|
#derive(Eq)
priv struct PendingReviewContext {
  owner : @interop.ConversationIdentity
  navigation : Int32
  selection : @mention_context.ReviewChanges
}

///|
fn PendingReviewContext::is_current(
  self : PendingReviewContext,
  model : Model,
) -> Bool {
  let ctx = file_ctx(model)
  self.owner == ctx.owner &&
  self.navigation == model.file_panel.file_link_generation &&
  ctx
  .root()
  .map(root => if ctx.owner is @interop.Cloud(..) { "." } else { root.path }) ==
  Some(self.selection.source.workspace)
}

///|
fn open_review_context(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  selection : @mention_context.ReviewChanges,
) -> (@cmd.Cmd, Model) {
  let ctx = file_ctx(model)
  let owner = ctx.owner
  guard ctx
    .root()
    .map(root => if ctx.owner is @interop.Cloud(..) { "." } else { root.path }) ==
    Some(selection.source.workspace) else {
    return model.notify_notice(dispatch, ReviewSelectionUnavailable)
  }
  if model.file_panel.changes
    is @fileeditor.ChangeListReady(refreshing=false, ..) {
    return open_loaded_review_context(dispatch, model, selection)
  }
  // Opening Changes starts (or joins) its normal owner/generation-fenced
  // inventory load. Keep the target separately until the authoritative reply
  // arrives; the viewer's reveal state requires an already-open document.
  let (command, opened) = open_explorer(dispatch, model, ExplorerChanges)
  (
    command,
    {
      ..opened,
      pending_review_context: Some({
        owner,
        navigation: opened.file_panel.file_link_generation,
        selection,
      }),
    },
  )
}

///|
fn finish_review_context_load(
  dispatch : @cmd.Emit[Msg],
  msg : @fileeditor.Msg,
  before : @fileeditor.State,
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard model.pending_review_context is Some(pending) &&
    pending.is_current(model) else {
    return (@cmd.none, model)
  }
  let (owner, generation, error) = match msg {
    ChangesLoaded(owner~, generation~, ..) => (owner, generation, None)
    ChangesFailed(owner~, generation~, message~) =>
      (owner, generation, Some(message))
    _ => return (@cmd.none, model)
  }
  // A coalesced refresh is still loading. Stale/duplicate replies cannot
  // complete a newer jump, and an intermediate empty list is not deletion.
  guard before.owner == Some(owner) &&
    pending.owner == owner &&
    before.changes_generation == generation &&
    model.file_panel.changes_generation == generation &&
    before.changes
    is (ChangeListLoading(_) | ChangeListReady(refreshing=true, ..)) else {
    return (@cmd.none, model)
  }
  let model = { ..model, pending_review_context: None, }
  if error is Some(message) {
    return model.notify_notice(dispatch, ReviewLoadFailed(message))
  }
  open_loaded_review_context(dispatch, model, pending.selection)
}

///|
fn open_loaded_review_context(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  selection : @mention_context.ReviewChanges,
) -> (@cmd.Cmd, Model) {
  guard model.file_panel.changes
    is @fileeditor.ChangeListReady(files~, refreshing=false, ..) &&
    files.search_by(change => {
      change.path.0 == selection.source.file &&
      change.original_path.map(path => path.0) == selection.source.original_file
    })
    is Some(index) else {
    return model.notify_notice(dispatch, ReviewSelectionUnavailable)
  }
  let (command, opened) = update_msg(
    dispatch,
    FileEditor(@fileeditor.ChangedFileSelected(files[index])),
    model,
  )
  (
    command,
    {
      ..opened,
      right_panel_open: true,
      file_panel: opened.file_panel.with_review_context_reveal(selection),
    },
  )
}

///|
fn Model::test_resolve_editor(self : Model, path : String) -> Model {
  let owner = file_ctx(self).owner
  let (_, model) = update(
    test_dispatch(),
    OpenPathResolved(
      FileOpenContext::new(
        owner.host().unwrap(),
        self.file_panel.file_link_generation,
      ),
      Editor({ path, line: None, column: None, }),
    ),
    self,
  )
  model
}

///|
/// Cache live state even before session.list/agent.runs creates its conversation.
/// Older replies can still restore run metadata, but cannot revive a question
/// whose later generation already disappeared from the host's live snapshot.
fn Model::with_approval_snapshot(
  self : Model,
  channel : @interop.ChannelId,
  incoming : ApprovalMirror,
) -> Model {
  guard self.device_state(channel) is Some(dev) else { return self }
  let snapshot = match dev.approval_snapshot {
    Some(previous) if previous.generation > incoming.generation => previous
    _ => incoming
  }
  let model = self.replace_device({ ..dev, approval_snapshot: Some(snapshot), })
  {
    ..model,
    conversations: model.conversations.map(conv => {
      if conv.device != channel {
        return conv
      }
      let pending = snapshot.approvals
        .iter()
        .find_first(item => {
          item.session == conv.session_id &&
          (
            item.approval.run_id is None ||
            (
              conv.run is Open(run_id~, ..) &&
              item.approval.run_id == Some(run_id)
            )
          )
        })
        .map(item => {
          let answered_here = conv.pending_approval.map_or(false, previous => {
            previous.id == item.approval.id &&
            previous.run_id == item.approval.run_id &&
            previous.answered
          })
          {
            ..item.approval,
            answered: item.approval.answered || answered_here,
          }
        })
      { ..conv, pending_approval: pending, }
    }),
  }
}

///|
/// A subagent is a background job: its job changing is what brings an open
/// child transcript its last writes, since its probe reports only advances.
test "a parent's job change refreshes its child transcript on screen" {
  let page = subrun_page(active="desktop-test-sr-1")
  let (_, next) = update_dev(test_dispatch(), JobsChanged("desktop-test"), page)
  assert_true(subrun_child_of(next).sync is Reloading(..))
  // Another session's jobs leave it alone.
  let (_, other) = update_dev(
    test_dispatch(),
    JobsChanged("desktop-other"),
    page,
  )
  assert_true(subrun_child_of(other).sync is Synced)
}

///|
/// An archived parent's children are archived with it: its jobs panel opens a
/// child's transcript from the archive, not the live store.
test "a subagent of an archived conversation opens from the archive" {
  let workspace = @interop.ChannelId::Local.test_project()
  let model = test_model().with_dev(dev => {
    ..dev,
    archived: [
      archived_item("desktop-parent"),
      archived_item("desktop-parent-sr-1"),
    ],
  })
  let model = {
    ..model,
    selected_conversation: Some(
      HostSelection({
        channel: Local,
        session: "desktop-parent",
        workspace,
        record: ArchivedRecord,
      }),
    ),
    jobs: {
      ..model.jobs,
      owner: Some(
        Host(Local, {
          session: "desktop-parent",
          workspace: Some(workspace.to_string()),
          archived: true,
        }),
      ),
    },
  }
  let (_, next) = update(
    test_dispatch(),
    Jobs(OpenSession("desktop-parent-sr-1")),
    model,
  )
  guard next.host_selection()
    is Some({ session: "desktop-parent-sr-1", record: ArchivedRecord, .. }) else {
    fail("expected the child to open from the archive")
  }
}

///|
fn open_host_import(
  dispatch : @cmd.Emit[Msg],
  cmd : @cmd.Cmd,
  model : Model,
  target : @session_import.HostTarget,
  session_id : String,
) -> (@cmd.Cmd, Model) {
  guard model.device_state(target.channel) is Some(dev) &&
    dev.connection_generation == target.connection_generation &&
    model.route_device(target.channel) is Some(device) else {
    return (cmd, model)
  }
  let (focus, model) = focus_channel(dispatch, model, target.channel)
  let (sessions, model) = request_sessions_refresh(
    dispatch,
    target.channel,
    model,
  )
  let (visit, model) = navigation_visit(
    model,
    { device: Some(device), target: Session(session_id), },
    replace=false,
  )
  // The ordinary navigation resolver opens the session once its catalog
  // row arrives. Workspace and worktree notifications use their existing
  // handlers; the import reply carries no inventory snapshot.
  (
    @cmd.batch([cmd, focus, sessions, visit]),
    {
      ..model,
      navigation: { ..model.navigation, phase: Waiting, sessions: None, },
    },
  )
}

///|
test "Windows keeps a prepared restart retryable when Proton owns the quit" {
  let dispatch = test_dispatch()
  let starting = {
    ..test_model(),
    update_ux: RestartingForUpdate(version="0.2.0"),
  }
  for
    reply in [
      @protocol.ApplyUpdateReply::RestartRequested,
      RetryRestart(reason="busy"),
    ] {
    let (_, after) = update(dispatch, UpdateRestartReply(reply), starting)
    assert_true(after.update_ux is UpdateReady(version="0.2.0"))
    assert_eq(
      after.notifications.length(),
      if reply is RetryRestart(..) {
        1
      } else {
        0
      },
    )
    let (_, stale) = update(dispatch, UpdateRestartReply(reply), after)
    assert_eq(stale.notifications.length(), after.notifications.length())
  }
  let (_, reopened) = update(
    dispatch,
    UpdateCheckFinished(
      result=CheckInstallInterrupted(version="0.2.0"),
      explicit=false,
    ),
    test_model(),
  )
  assert_true(
    reopened.update_ux is UpdateAvailable(version="0.2.0", installable=true),
  )
  assert_eq(reopened.notifications.length(), 1)
}
