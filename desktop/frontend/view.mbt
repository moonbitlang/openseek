///|
fn can_stop(conv : Conversation) -> Bool {
  conv.run is Open(..)
}

///|
fn token_label(locale~ : @i18n.Locale = English, tokens : Int32) -> String {
  dynamic_text(locale, DTokens(@labels.compact_count(tokens).to_string()))
}

///|
/// Build one full-width settings select from the shared custom control. Menu
/// identity and open state stay in the root model, while the component owns
/// the DOM, keyboard behavior, and focus restoration used everywhere.
fn SelectMenu::setting_control(
  self : SelectMenu,
  dispatch : @cmd.Emit[Msg],
  menu : SelectMenu?,
  id~ : String,
  options~ : Array[@select.ViewOption],
  selected~ : String,
  aria_label~ : String,
  change~ : @cmd.Emit[String],
  disabled~ : Bool = false,
) -> @html.Html {
  @select.Control(
    id~,
    groups=[{ label: aria_label, options, }],
    selected~,
    disabled~,
    open=menu == Some(self),
    toggle=dispatch(ToggleSelectMenu(self)),
    dismiss=dispatch(CloseSelectMenu),
    change~,
    title=aria_label,
    aria_label~,
    presentation=Setting,
  ).render()
}

///|
/// Temporary label shared by the sidebar and header before the host lists
/// this conversation. Listed records always use the host's resolved title.
fn unlisted_conversation_label(
  locale~ : @i18n.Locale = English,
  conv : Conversation,
) -> String {
  // Titles follow the committed user transcript.
  for item in conv.messages {
    if item.kind is User(content=prompt) {
      // A prompt sent with chips titles by what was typed (or, chips alone,
      // by their labels) — never by the raw `<user_mentions>` envelope.
      let title = user_display_text(prompt.text()).trim().to_owned()
      if !title.is_empty() {
        return title
      }
    }
  }
  // The first submit makes the conversation a sidebar item immediately,
  // before the durable User event can make the round trip from the engine.
  // Use the exact recoverable submission during that interval so the new row
  // never flashes a generic product name.
  if conv.pending_prompt is Some(pending) {
    let title = user_display_text(
        @composer.Draft::{
          images: [],
          task: pending.draft,
          mentions: pending.mentions,
        }.prompt(),
      )
      .trim()
      .to_owned()
    if !title.is_empty() {
      return title
    }
  }
  let task = conv.task.trim().to_owned()
  if task.is_empty() {
    // The live draft text is component-local, so the root knows only that it
    // exists. Keep the row's pre-submit label truthful without mirroring the
    // text on every key; the durable User item supplies the real title.
    if conv.composer_draft_present {
      shell_text(locale, NewChatLabel)
    } else {
      "MoonBit 365"
    }
  } else {
    task
  }
}

///|
/// One sidebar row's component input. A conversation with a turn in flight
/// gets a pulsing dot, so background work stays visible while another
/// conversation is on screen. A durable, idle row also carries a
/// hover-revealed archive button.
fn session_component_input(
  model : Model,
  channel : @interop.ChannelId,
  session_id : String,
  label : String,
  archivable~ : Bool = false,
  nested~ : Bool = false,
  worktree? : String,
  root? : String,
) -> @conversation.Input {
  let active = model.screen is Chat &&
    channel == model.focused &&
    session_id == model.active_session
  let conv = model.find_conversation(channel, session_id)
  let running = conv is Some(conv) && conv.is_running()
  let unseen_outcome = match conv {
    Some(conv) if conv.unseen_finish =>
      Some(
        match conv.run {
          NoRun(ended=Some(RunFinished(Completed))) => @conversation.Completed
          NoRun(ended=Some(RunFinished(RunFailed) | RunFailed | RunErrored)) =>
            @conversation.Failed
          NoRun(ended=Some(RunFinished(Aborted))) => @conversation.Stopped
          _ => @conversation.Ended
        },
      )
    _ => None
  }
  let run_mark = @conversation.RunMark::for_task(
    running~,
    needs_input=conv is Some(conv) &&
      conv.pending_approval is Some({ answered: false, .. }),
    unseen_outcome~,
  )
  // The row's own tooltip carries the worktree name, joined from the
  // registry (or the local binding while the first turn is still on its way
  // to the store).
  let title = if worktree is Some(name) {
    dynamic_text(
      model.locale,
      DWorktreeArchiveHint(session_id.to_string(), name.to_string()),
    )
  } else {
    session_id
  }
  model.decorate_conversation_input({
    // The store placement rides in `root`: session ids may repeat across
    // project stores, and without it two same-id rows would collide on one
    // key in the sidebar's keyed container.
    id: @conversation.Id(
      source=@conversation.OpenSeekLive,
      channel=channel.uri_authority(),
      conversation=session_id,
      root?,
    ),
    title,
    label,
    nested,
    active,
    loading: false,
    load_failed: false,
    running,
    openable: true,
    rename: None,
    // Keep the capability in the row input while a run is active: Proton
    // presents Archive disabled, while the browser fallback hides it.
    run_mark,
    pull_request: model.sidebar_pull_request_badge(channel, session_id),
    trailing: if archivable {
      [
        @conversation.Archive(title=shell_text(model.locale, ArchiveHint)),
        @conversation.Delete(title=shell_text(model.locale, DeletePermanently)),
      ]
    } else {
      []
    },
  })
}

///|
/// A sidebar entry's display label: its engine-reported title, or the session
/// id when the durable record has no user-authored title yet.
fn session_item_label(item : @transcript.SessionListItem) -> String {
  if item.title is Some(title) && !title.is_blank() {
    title
  } else {
    item.id
  }
}

///|
/// One group's conversation inputs: the app-run-only (unlisted) conversations
/// newest first, then the store's durable sessions in list order — the same
/// ordering the flat sidebar always had, applied per group. A fresh chat on
/// screen is represented by its active project instead of a redundant "New
/// chat" child row. An off-screen unsent draft still gets a row so it remains
/// recoverable, and a submitted conversation appears immediately while its
/// first turn is starting.
fn Model::push_group_component_inputs(
  self : Model,
  rows : Array[(RowStamp, @conversation.Input)],
  dev : DeviceState,
  workspace : @common.Uri,
  listed~ : (String) -> Bool,
  archived~ : (String) -> Bool,
) -> Unit {
  let composing = self.composing_new_chat()
  // Every row in this group shares the group's store placement; it becomes
  // the `root` half of each conversation's component id.
  let root = workspace.path
  let items : Array[@transcript.SessionListItem] = []
  let local_worktrees : Map[String, String?] = Map([])
  for conv in self.conversations.rev_iter() {
    if conv.device != dev.channel ||
      conv.project() != workspace ||
      listed(conv.session_id) ||
      archived(conv.session_id) ||
      @transcript.subrun_parent(conv.session_id) is Some(_) {
      continue
    }
    let worth_keeping = conv.worth_keeping()
    let on_screen = self.screen is Chat &&
      conv.device == self.focused &&
      conv.session_id == self.active_session
    // The new-chat page belongs to the highlighted project until it becomes
    // real work. Do not manufacture a selected child row merely because its
    // client-local session id already exists.
    if composing && on_screen {
      continue
    }
    if !worth_keeping {
      continue
    }
    // A fresh worktree conversation knows its binding locally; once the
    // first turn is durable the registry mapping takes over.
    let worktree = if conv.worktree_name() is Some(name) {
      Some(name)
    } else {
      worktree_name_for(dev, workspace, conv.session_id)
    }
    local_worktrees[conv.session_id] = worktree
    items.push({
      id: conv.session_id,
      title: Some(unlisted_conversation_label(locale=self.locale, conv)),
      workspace,
      workspace_name: workspace.path,
      updated_at_ms: None,
      model_settings: None,
      pull_requests: [],
    })
  }
  // Sub-run transcripts are omitted from the left sidebar; they remain
  // accessible from their parent transcript and workflow views.
  for item in dev.sessions {
    if item.workspace == workspace &&
      !archived(item.id) &&
      @transcript.subrun_parent(item.id) is None {
      items.push(item)
    }
  }
  for
    item in self.unlisted_search_hit_items(
      dev,
      workspace,
      listed~,
      archived~,
      existing=items,
    ) {
    if @transcript.subrun_parent(item.id) is None {
      items.push(item)
    }
  }
  for item in items {
    let stamp = if local_worktrees.contains(item.id) {
      ComposingNow
    } else {
      match item.updated_at_ms {
        Some(ms) => ActiveAt(ms)
        None => Unstamped
      }
    }
    rows.push(
      (
        stamp,
        session_component_input(
          self,
          dev.channel,
          item.id,
          session_item_label(item),
          archivable=!local_worktrees.contains(item.id),
          nested=true,
          worktree?=match local_worktrees.get(item.id) {
            Some(worktree) => worktree
            None => worktree_name_for(dev, workspace, item.id)
          },
          root~,
        ),
      ),
    )
  }
}

///|
/// The shared order across engines: composing rows have no durable stamp
/// yet and lead, while records with unreadable timestamps stay at the tail.
#derive(Eq)
priv enum RowStamp {
  ComposingNow
  ActiveAt(Double)
  Unstamped
}

///|
fn RowStamp::rank(self : RowStamp) -> Int32 {
  match self {
    ComposingNow => 0
    ActiveAt(_) => 1
    Unstamped => 2
  }
}

///|
/// Equal ranks and equal stamps keep assembly order across projects and sources.
fn[T] ordered_by_recency(rows : Array[(RowStamp, T)]) -> Array[T] {
  let keyed = rows.mapi((index, row) => (index, row.0, row.1))
  keyed.sort_by((a, b) => {
    let (a_index, a_stamp, _) = a
    let (b_index, b_stamp, _) = b
    if a_stamp.rank() != b_stamp.rank() {
      a_stamp.rank().compare(b_stamp.rank())
    } else if a_stamp is ActiveAt(a_ms) &&
      b_stamp is ActiveAt(b_ms) &&
      a_ms != b_ms {
      b_ms.compare(a_ms)
    } else {
      a_index.compare(b_index)
    }
  })
  keyed.map(row => row.2)
}

///|
priv struct WorkSidebarProject {
  workspace : @common.Uri
  row : @project.Input
  conversations : Array[(RowStamp, @conversation.Input)]
}

///|
fn WorkSidebarProject::project_input(
  self : WorkSidebarProject,
) -> @project.Input {
  { ..self.row, conversations: ordered_by_recency(self.conversations), }
}

///|
fn Model::work_sidebar_chat_activation(
  self : Model,
  dev : DeviceState,
) -> String? {
  if !self.cloud_selected() &&
    self.screen is Chat &&
    dev.channel == self.focused {
    Some(self.active_session)
  } else {
    None
  }
}

///|
fn Model::can_start_work_chat(self : Model, dev : DeviceState) -> Bool {
  dev.bridge is Connected ||
  (
    self.is_desktop &&
    self.ssh_ui.hosts.any(host => dev.channel == Remote(host.id))
  )
}

///|
fn Model::work_sidebar_projects(
  self : Model,
  dev : DeviceState,
) -> Array[WorkSidebarProject] {
  let channel = dev.channel.uri_authority()
  let listed_ids = Set::from_iter(dev.sessions.iter().map(item => item.id))
  let listed = (id : String) => listed_ids.contains(id)
  // An archived record has moved out of the live store, so the live list
  // normally cannot contain it; the filter covers the moment between the
  // archive reply and the list refetch that follows it.
  let archived_ids = Set::from_iter(dev.archived.iter().map(item => item.id))
  let archived = (id : String) => archived_ids.contains(id)
  let chat_activation = self.work_sidebar_chat_activation(dev)
  let projects : Array[WorkSidebarProject] = []
  for ws in dev.workspaces {
    if dev.is_chat_workspace(ws.uri) {
      continue
    }
    let stamped : Array[(RowStamp, @conversation.Input)] = []
    self.push_group_component_inputs(stamped, dev, ws.uri, listed~, archived~)
    let activation = if dev.active_project == Some(ws.uri) &&
      chat_activation is Some(_) {
      chat_activation
    } else {
      None
    }
    let host_name = if dev.channel == Local {
      None
    } else {
      self.device(dev.channel).map(host => host.name)
    }
    projects.push({
      workspace: ws.uri,
      conversations: stamped,
      row: {
        id: @project.Id(source="openseek.projects", channel~, root=ws.uri.path),
        title: match host_name {
          None => ws.uri.path
          Some(name) => name + " · " + ws.uri.path
        },
        label: @resource.label(ws.uri),
        host: if dev.channel == Local {
          None
        } else {
          Some({
            name: host_name.unwrap_or("Remote"),
            online: dev.bridge is Connected,
            details: @interop.is_native_ssh(dev.channel),
          })
        },
        activation,
        can_start: self.can_start_work_chat(dev),
        managed: true,
        conversations: [],
      },
    })
  }
  projects
}

///|
fn Model::work_project_inputs(
  self : Model,
  dev : DeviceState,
) -> Array[@project.Input] {
  self.work_sidebar_projects(dev).map(WorkSidebarProject::project_input)
}

///|
/// The loaded conversation's contribution to a project row, including the
/// draft that labels a chat before it appears in the device's session list.
fn Conversation::same_workspace_row(
  self : Conversation,
  previous : Conversation,
) -> Bool {
  physical_equal(self, previous) ||
  (
    self.session_id == previous.session_id &&
    self.device == previous.device &&
    self.checkout_location == previous.checkout_location &&
    self.record == previous.record &&
    self.run == previous.run &&
    self.unseen_finish == previous.unseen_finish &&
    physical_equal(self.pending_approval, previous.pending_approval) &&
    self.has_begun() == previous.has_begun() &&
    self.worth_keeping() == previous.worth_keeping() &&
    physical_equal(self.messages, previous.messages) &&
    self.task == previous.task &&
    self.composer_draft_present == previous.composer_draft_present &&
    physical_equal(self.pending_prompt, previous.pending_prompt)
  )
}

///|
/// Project rows use the device catalog, selection, search and row decorations.
/// Streaming text lives in the loaded conversation's turn or in Cloud state.
/// Published device lists and search results use copy-on-write.
fn Model::same_workspace_overview(self : Model, previous : Model) -> Bool {
  if physical_equal(self, previous) {
    return true
  }
  guard self.locale == previous.locale &&
    physical_equal(self.devices, previous.devices) &&
    self.is_desktop == previous.is_desktop &&
    physical_equal(self.ssh_ui.hosts, previous.ssh_ui.hosts) &&
    self.sidebar_mode == previous.sidebar_mode &&
    physical_equal(self.session_search_hosts, previous.session_search_hosts) &&
    self.screen == previous.screen &&
    self.focused == previous.focused &&
    self.active_session == previous.active_session &&
    self.selected_conversation == previous.selected_conversation &&
    self.cloud_selected() == previous.cloud_selected() &&
    physical_equal(
      self.conversation_load_failure,
      previous.conversation_load_failure,
    ) &&
    physical_equal(self.conversation_rename, previous.conversation_rename) &&
    physical_equal(self.changes, previous.changes) else {
    return false
  }
  if physical_equal(self.conversations, previous.conversations) {
    return true
  }
  guard self.conversations.length() == previous.conversations.length() else {
    return false
  }
  for i, conversation in self.conversations {
    if !conversation.same_workspace_row(previous.conversations[i]) {
      return false
    }
  }
  true
}

///|
fn Model::work_overview_entries(
  self : Model,
  dev : DeviceState,
) -> Array[@section.Entry] {
  self.work_project_inputs(dev).map(project => @section.Project(project))
}

///|
fn Model::work_focus_entries(self : Model) -> Array[@section.Entry] {
  let mut current : @project.Input? = None
  let recent : Array[(RowStamp, @conversation.Input)] = []
  for device in self.devices {
    guard device.state is Some(dev) else { continue }
    for project in self.work_sidebar_projects(dev) {
      let is_current = dev.channel == self.focused &&
        dev.active_project == Some(project.workspace)
      if is_current {
        current = Some(project.project_input())
      }
      for (stamp, row) in project.conversations {
        recent.push((stamp, { ..row, nested: false, }))
      }
    }
  }
  let current = match current {
    Some(project) => @section.Project(project)
    None =>
      @section.ConversationGroup({
        id: "openseek.current-workspace",
        label: @sidebar_messages.text(self.locale, CurrentWorkspace),
        action: Some({
          title: @sidebar_messages.text(self.locale, NewConversation),
          disabled: !self
          .focused_device()
          .map_or(false, dev => self.can_start_work_chat(dev)),
          intent: NewWorkConversation,
        }),
        conversations: [],
      })
  }
  [
    current,
    @section.ConversationGroup({
      id: "openseek.recent-conversations",
      label: @settings.text(self.locale, RecentConversations),
      action: None,
      conversations: ordered_by_recency(recent),
    }),
  ]
}

///|
fn Model::work_sidebar_sections(
  self : Model,
  overview? : Array[@project.Input],
) -> Array[@section.Input] {
  // Older mobile shells need every project mounted to read its controls.
  let project_focus = (!self.native_sidebar || overview is Some(_)) &&
    self.display.work_sidebar_layout is RecentConversations
  if !self.has_active_devices() && !project_focus {
    return []
  }
  // A relay can browse projects from several devices, but can only add to
  // the device the page is working on.
  let picker_owner = if self.is_relay_console() {
    self.focused_device()
  } else {
    self.devices.get(0).bind(device => device.state)
  }
  [
    @section.Input::{
      id: "openseek.projects",
      action: picker_owner.map(dev => {
        title: @sidebar_messages.text(self.locale, New),
        disabled: false,
        intent: PickProject(dev.channel),
      }),
      secondary_actions: [],
      project_row_scope: if project_focus {
        Some("openseek.current-workspace")
      } else {
        None
      },
      entries: if project_focus {
        self.work_focus_entries()
      } else if overview is Some(projects) {
        projects.map(project => @section.Project(project))
      } else {
        let entries : Array[@section.Entry] = []
        for device in self.devices {
          if device.state is Some(dev) {
            entries.append(self.work_overview_entries(dev))
          }
        }
        entries
      },
    },
  ]
}

///|
/// The list holding the conversation on screen, with that conversation's
/// identity; `None` on a page that shows no conversation. Cloud conversations
/// belong to Chats; registered project conversations belong to Work. Cloud
/// home and a Cloud draft claim no list, even while the host keeps its
/// project's conversation behind them.
fn Model::sidebar_activation(self : Model) -> (@sidebar.Mode, String)? {
  if self.cloud_selected() {
    return self.cloud_identity().map(owner => (ChatMode, owner.session()))
  }
  guard self.focused_device() is Some(dev) else { return None }
  guard dev.active_project is Some(project) else { return None }
  if dev.is_chat_workspace(project) {
    return None
  }
  Some((WorkMode, self.active_session))
}

///|
/// The sole root-to-sidebar projection. This method is data-only and is
/// mapped into `Val[Input]` once in `boot`; the sidebar package owns all DOM
/// composition and child state after that boundary. Work lists projects or
/// conversations from every held device. In the browser, `?device=` still
/// bounds which device this page is working on.
fn Model::sidebar_component_input(
  self : Model,
  overview? : Array[@project.Input],
) -> @sidebar.Input {
  let notices : Array[String] = []
  if self.cloud.notice is Some(notice) {
    notices.push(notice.text(self.locale))
  }
  if self.focused_device() is Some({ chat_root: Some(Err(message)), .. }) {
    notices.push(dynamic_text(self.locale, DStorageUnavailable(message)))
  }
  if !self.has_active_devices() && self.console.page_device is Some(_) {
    match self.console.roster_sync {
      RosterLoading | RosterRefreshing =>
        notices.push(shell_text(self.locale, LoadingDevice))
      RosterFailed(message) => notices.push(message.text(self.locale))
      RosterReady =>
        if self.devices.is_empty() {
          notices.push(shell_text(self.locale, NoDevices))
        } else {
          notices.push(shell_text(self.locale, NoOnlineDevice))
        }
    }
  }
  let work_sections = self.work_sidebar_sections(overview?)
  @sidebar.Input::{
    search: self.session_search,
    search_state: self.sidebar_search_state(),
    notices,
    locale: self.locale,
    mode: self.sidebar_mode,
    work_available: self.work_available(),
    tools: self.sidebar_tools(),
    chat_sections: self.chat_sidebar_sections(),
    work_sections,
    update_label: self.self_update.sidebar_label(locale=self.locale),
    update_enabled: self.self_update.sidebar_enabled(),
    settings_active: self.settings_dialog_open(),
    downloads: self.show_app_downloads(),
    account: self.sidebar_account(),
    account_action: if self.sidebar_account() is Some(_) {
      OpenSettings
    } else if self.is_desktop && self.account_controls.login is Some(_) {
      CancelSignIn(disabled=self.account_controls.login is Some(Cancelling(..)))
    } else {
      SignIn(disabled=self.account_controls.connecting)
    },
  }.filtered()
}

///|
/// The one-line display form of a submitted prompt (steer bubbles, sidebar
/// titles): a submission that carried chips is shown as its typed text plus
/// `$name`/`#name` markers rather than the raw `<user_mentions>` envelope the
/// engine receives. A `!` command's `<user_shell_command>` envelope shows as
/// its `$ command` line.
fn user_display_text(text : String) -> String {
  if @message_context.parse(text) is Some(Message(text~, ..)) {
    return text
  }
  if @command_context.parse(text) is Some(shell) {
    return "$ \{shell.command}"
  }
  guard @mention_context.parse(text) is Some(parsed) else { return text }
  parsed.display_text()
}

///|
/// A submitted message as a draft the composer can hold again (editing a
/// queued message, restoring a refused one). A `!` command's result has no
/// shorter editable form: its one-line label would drop the output, so it
/// stays the whole envelope.
fn editable_text(text : String) -> String {
  if @command_context.parse(text) is Some(_) ||
    @message_context.parse(text) is Some(_) {
    text
  } else {
    user_display_text(text)
  }
}

///|
/// The archived conversation's only bottom action. Keeping it separate from
/// the live composer means there is no textarea, model selector, goal editor,
/// Send, or Stop control for an archived durable record.
fn archived_read_only_view(
  locale~ : @i18n.Locale = English,
  restore : @cmd.Cmd,
  disabled~ : Bool = false,
) -> @html.Html {
  @html.div(class="composer archived-read-only", [
    @html.div(class="archived-read-only-bar", [
      @html.span(
        class="archived-read-only-text",
        shell_text(locale, ArchivedReadOnly),
      ),
      @html.button(
        class="archived-read-only-restore",
        type_="button",
        title=shell_text(locale, RestoreBeforeContinue),
        disabled~,
        on_click=restore,
        shell_text(locale, RestoreLabel),
      ),
    ]),
  ])
}

///|
fn settings_sign_in_controls(
  dispatch : @cmd.Emit[Msg],
  model : AccountControls,
  desktop : Bool,
  locale : @i18n.Locale,
) -> Array[@html.Html] {
  let controls : Array[@html.Html] = if model.connecting {
    [
      @html.span(
        class="conversation-load-spinner",
        attrs=@html.Attrs::build().aria_hidden("true"),
        "",
      ),
      @html.span(
        class="form-row-description",
        attrs=@html.Attrs::build().role("status"),
        if model.login is Some(Cancelling(..)) {
          shell_text(locale, StatusCancelling)
        } else {
          @settings.text(locale, WaitingBrowser)
        },
      ),
    ]
  } else {
    [
      @rui.button(
        variant=Default,
        on_click=dispatch(RemoteConnectClicked),
        @settings.text(locale, SignIn),
      ),
    ]
  }
  if desktop && model.login is Some(_) {
    controls.push(
      @rui.button(
        variant=Secondary,
        disabled=model.login is Some(Cancelling(..)),
        on_click=dispatch(RemoteCancelClicked),
        @settings.text(locale, Cancel),
      ),
    )
  }
  controls
}

///|
fn settings_account_banner(
  dispatch : @cmd.Emit[Msg],
  model : AccountControls,
  account : @protocol.AccountUser?,
  desktop : Bool,
  busy : Bool,
  locale : @i18n.Locale,
) -> @html.Html {
  let (title, description) = match account {
    Some(user) => (user.login, @settings.text(locale, SignedIn))
    None =>
      (
        @settings.text(locale, AccountTitle),
        @settings.text(locale, AccountDescription),
      )
  }
  let controls = if account is Some(_) {
    [
      @rui.button(
        variant=Secondary,
        disabled=model.connecting || busy,
        on_click=dispatch(RemoteDisconnectClicked),
        @settings.text(locale, SignOut),
      ),
    ]
  } else {
    settings_sign_in_controls(dispatch, model, desktop, locale)
  }
  if account is Some(_) && desktop && model.login is Some(_) {
    controls.push(
      @rui.button(
        variant=Secondary,
        disabled=model.login is Some(Cancelling(..)),
        on_click=dispatch(RemoteCancelClicked),
        @settings.text(locale, Cancel),
      ),
    )
  }
  @html.section(
    class="settings-profile",
    attrs=@html.Attrs::build().aria_label(@settings.text(locale, AccountTitle)),
    [
      @html.div(class="settings-profile-main", [
        if account is Some(user) && !user.avatar_url.is_empty() {
          @html.img(
            src=user.avatar_url,
            alt="",
            class="console-avatar settings-profile-avatar",
          )
        } else {
          @html.div(class="settings-profile-placeholder", [
            @icons.icon(@icons.icon_account),
          ])
        },
        @html.div(class="settings-profile-copy", [
          @html.h2(title),
          @html.div(class="form-row-description", description),
        ]),
        @html.div(class="settings-profile-actions", controls),
      ]),
      if model.error is Some(failure) {
        @html.div(
          class="form-row-description danger",
          attrs=@html.Attrs::build().role("alert"),
          failure.text(locale),
        )
      } else {
        @html.nothing
      },
    ],
  )
}

///|
fn settings_privacy_row(
  dispatch : @cmd.Emit[Msg],
  model : AccountControls,
  busy : Bool,
  locale : @i18n.Locale,
) -> @html.Html {
  let preferences = model.preferences
  let controls : Array[@html.Html] = []
  if preferences.value is Some(enabled) {
    controls.push(
      @ui.switch_control(
        enabled~,
        label=@settings.text(locale, HelpImproveSeekMoon),
        disabled=preferences.pending || model.connecting || busy,
        on_click=dispatch(AccountPreferencesChanged(!enabled)),
      ),
    )
  } else if preferences.pending {
    controls.push(@html.span(@settings.text(locale, LoadingSettings)))
  }
  if preferences.error is Some(error) {
    controls.push(
      @html.span(
        attrs=@html.Attrs::build().role("alert"),
        @settings.text(
          locale,
          if preferences.value is Some(_) {
            PreferencesSaveFailed(error.text(locale))
          } else {
            PreferencesReadFailed(error.text(locale))
          },
        ),
      ),
    )
  }
  @ui.form_row(
    @settings.text(locale, HelpImproveSeekMoon),
    controls,
    desc=@settings.text(locale, ContentImprovementDescription),
  )
}

///|
/// This browser's Web Push switch. Only browsers with push support expose it;
/// the window never probes, so it never shows.
fn settings_notifications_row(
  dispatch : @cmd.Emit[Msg],
  locale : @i18n.Locale,
  push : @web_push.State,
) -> @html.Html? {
  let switch = (enabled : Bool, msg : @web_push.Msg?) => {
    @ui.switch_control(
      enabled~,
      label=@settings.text(locale, PushNotifications),
      disabled=msg is None,
      on_click=match msg {
        Some(msg) => dispatch(WebPush(msg))
        None => @cmd.none
      },
    )
  }
  let test_button = (disabled : Bool) => {
    @rui.button(
      variant=Secondary,
      disabled~,
      on_click=dispatch(WebPush(SendTest)),
      @settings.text(locale, SendTestNotification),
    )
  }
  // The switch keeps the first slot so the test button never takes its node.
  let (controls, desc, error) : (Array[@html.Html], @settings.Message, String?) = match
    push {
    Checking | Unavailable | Unsupported => return None
    // Off and disabled where only the browser can change it, so the row
    // reads like its neighbours.
    Blocked => ([switch(false, None)], PushNotificationsBlocked, None)
    Off(error~, ..) =>
      ([switch(false, Some(TurnOn))], PushNotificationsDescription, error)
    Working(on~, ..) =>
      (
        if on {
          [switch(true, None), test_button(true)]
        } else {
          [switch(false, None)]
        },
        PushNotificationsDescription,
        None,
      )
    On(error~, tested~, ..) =>
      (
        [switch(true, Some(TurnOff)), test_button(false)],
        if tested {
          TestNotificationSent
        } else {
          PushNotificationsDescription
        },
        error,
      )
  }
  if error is Some(error) {
    controls.push(@html.span(attrs=@html.Attrs::build().role("alert"), error))
  }
  Some(
    @ui.form_row(
      @settings.text(locale, PushNotifications),
      controls,
      desc=@settings.text(locale, desc),
    ),
  )
}

///|
fn remote_access_settings(
  dispatch : @cmd.Emit[Msg],
  locale : @i18n.Locale,
  console_url : String?,
  remote_access : RemoteAccess?,
  remote_access_error : String?,
  signed_in : Bool,
  account : AccountControls,
) -> @html.Html {
  let rows : Array[@html.Html] = []
  // The development console uses loopback, independently of relay sign-in.
  if console_url is Some(url) {
    rows.push(
      @ui.form_row(
        @settings.text(locale, LocalConsole),
        [
          @ui.button_link(
            variant=Secondary,
            class="setting-link",
            href=url,
            target=Blank,
            rel="noopener noreferrer",
            [icon(icon_link_external), @html.span(@settings.text(locale, Open))],
          ),
        ],
        desc=@settings.text(locale, LocalConsoleDescription),
      ),
    )
  }
  {
    let enabled = remote_access
      .map(status => status.device_url is Some(_) || status.managed_by_env)
      .unwrap_or(false)
    let managed = remote_access
      .map(status => status.managed_by_env)
      .unwrap_or(false)
    let online = remote_access.map(status => status.connected).unwrap_or(false)
    if !signed_in && !managed {
      let account_error = account.error.map(failure => failure.text(locale))
      rows.push(
        @ui.form_row(
          @settings.text(locale, Account),
          settings_sign_in_controls(dispatch, account, true, locale),
          desc=account_error.unwrap_or(
            @settings.text(locale, RemoteAccessSignInRequired),
          ),
          desc_invalid=account_error is Some(_),
        ),
      )
    }
    rows.push(
      @ui.form_row(
        @settings.text(locale, RemoteControl),
        if managed {
          []
        } else {
          [
            @ui.switch_control(
              enabled~,
              label=@settings.text(locale, RemoteControl),
              disabled=!signed_in || managed || account.connecting,
              on_click=dispatch(RemoteAccessSet(!enabled)),
            ),
          ]
        },
        desc=if remote_access_error is Some(message) {
          message
        } else if managed {
          @settings.text(locale, EnvironmentRelay)
        } else if online {
          @settings.text(locale, OnlineRelay)
        } else if enabled {
          @settings.text(locale, ConnectingRelay)
        } else {
          @settings.text(locale, Off)
        },
        desc_invalid=remote_access_error is Some(_),
      ),
    )
    if remote_access is Some({ device_url: Some(url), .. }) {
      rows.push(
        @ui.form_row(@settings.text(locale, DevicePage), [
          @ui.button_link(
            variant=Secondary,
            class="setting-link",
            href=url,
            target=Blank,
            rel="noopener noreferrer",
            @settings.text(locale, Open),
          ),
        ]),
      )
    }
  }
  @ui.form_section(@settings.text(locale, RemoteAccess), rows)
}

///|
fn provider_hint(model : ApiSettingsInput, provider : ApiProvider) -> String {
  match provider {
    Deepseek => @settings.text(model.locale, DeepseekHint)
    MoonBit365 => @settings.text(model.locale, MoonBit365Hint)
    OpenAIOAuth => @settings.text(model.locale, OpenAIOAuthHint)
    Glm => @settings.text(model.locale, GlmHint)
    OpenRouter => @settings.text(model.locale, OpenRouterHint)
    Custom => @settings.text(model.locale, CustomHint)
  }
}

///|
/// The bring-your-own-key guide shown at the top of the API group while the
/// configured endpoint is not usable. SeekMoon ships no hosted API: every
/// request goes straight from this machine to the user's own model
/// provider, so a key (official) or an endpoint URL (custom) must be
/// configured first. The steps follow the selected provider.
fn byok_setup_guide(
  dispatch : @cmd.Emit[Msg],
  model : ApiSettingsInput,
) -> @html.Html {
  let provider = model.provider
  // Account setup belongs in the user's system browser, even while this
  // guide is displayed over Chat. Bypass Rabbita's dock URL routing.
  let provider_link = (url, label) => {
    @ui.button_link(
      variant=Secondary,
      class="setting-link",
      href=url,
      target=Blank,
      rel="noopener noreferrer",
      escape=true,
      attrs=@html.Attrs::build().on_click(event => {
        if model.is_desktop {
          event.prevent_default()
          open_external_link(dispatch, url)
        } else {
          @cmd.none
        }
      }),
      [icon(icon_link_external), @html.span(label)],
    )
  }
  let step : (Int32, String) -> @html.Html = (index, text) => {
    @html.div(class="setup-guide-step", [
      @html.span(class="setup-guide-index", index.to_string()),
      @html.span(class="setup-guide-text", text),
    ])
  }
  let steps : Array[@html.Html] = match provider {
    Deepseek =>
      [
        step(1, @settings.text(model.locale, DeepseekStepOne)),
        step(2, @settings.text(model.locale, CreateKey)),
        step(3, @settings.text(model.locale, DeepseekPasteKey)),
      ]
    MoonBit365 =>
      [
        step(1, @settings.text(model.locale, MoonBit365StepOne)),
        step(2, @settings.text(model.locale, MoonBit365StepTwo)),
      ]
    OpenAIOAuth => []
    Glm =>
      [
        step(1, @settings.text(model.locale, GlmStepOne)),
        step(2, @settings.text(model.locale, CreateKey)),
        step(3, @settings.text(model.locale, GlmPasteKey)),
      ]
    OpenRouter =>
      [
        step(1, @settings.text(model.locale, OpenRouterStepOne)),
        step(2, @settings.text(model.locale, OpenRouterPasteKey)),
      ]
    Custom =>
      [
        step(1, @settings.text(model.locale, StartEndpoint)),
        step(2, @settings.text(model.locale, EnterEndpoint)),
        step(3, @settings.text(model.locale, OptionalEndpointKey)),
      ]
  }
  @html.div(
    class="setup-guide",
    attrs=@html.Attrs::build().hidden(model.ready || steps.is_empty()),
    [
      if provider is (MoonBit365 | OpenAIOAuth) {
        @html.nothing
      } else {
        @html.p(@settings.text(model.locale, OwnProviderDescription))
      },
      @html.div(class="setup-guide-steps", steps),
      ..if provider is Deepseek {
        [
          provider_link(
            "https://platform.deepseek.com/api_keys",
            @settings.text(model.locale, DeepseekKeysLink),
          ),
        ]
      },
      ..if provider is Glm {
        [
          provider_link(
            "https://z.ai/manage-apikey/apikey-list",
            @settings.text(model.locale, GlmKeysLink),
          ),
        ]
      },
    ],
  )
}

///|
/// The API configuration rows shared by the Settings page and the API-setup
/// modal: the BYOK guide while the endpoint is unusable, the provider
/// selector, and the endpoint URL / API key fields that complete the setup.
/// The modal is this same section lifted out of the page, so setup happens
/// in place instead of a navigation.
fn api_settings_rows(
  dispatch : @cmd.Emit[Msg],
  model : ApiSettingsInput,
  id_prefix~ : String,
  secondary_variant~ : @rui.ButtonVariant = Secondary,
) -> Array[@html.Html] {
  if @interop.is_native_ssh(model.focused) {
    return [
      @ui.form_row(
        @settings.text(model.locale, LocalApiFallback),
        [
          @rui.button(
            variant=secondary_variant,
            on_click=dispatch(OpenLocalApiSettings),
            @settings.text(model.locale, OpenLocalApiSettings),
          ),
        ],
        desc=@settings.text(model.locale, LocalApiFallbackDescription),
      ),
    ]
  }
  let settings_loaded = model.loaded
  let rows : Array[@html.Html] = [
    // Keep row positions stable so conditional hiding never reuses the URL
    // input as the password input.
    @ui.form_row(
      @settings.text(model.locale, ApiEndpoint),
      [
        ApiProviderMenu.setting_control(
          dispatch,
          model.select_menu,
          id=id_prefix + "-provider-select",
          options=[
            @select.ViewOption(
              value="deepseek",
              label=@settings.text(model.locale, DeepseekOfficial),
            ),
            @select.ViewOption(value="moonbit365", label="MoonBit 365"),
            @select.ViewOption(value="openai_oauth", label="OpenAI (ChatGPT)"),
            @select.ViewOption(
              value="glm",
              label=@settings.text(model.locale, GlmOfficial),
            ),
            @select.ViewOption(value="openrouter", label="OpenRouter"),
            @select.ViewOption(
              value="custom",
              label=@settings.text(model.locale, CustomUrl),
            ),
          ],
          selected=model.provider.wire(),
          aria_label=@settings.text(model.locale, ApiEndpoint),
          change=dispatch.map(value => ProviderChanged(value)),
          disabled=!settings_loaded,
        ),
      ],
      desc=provider_hint(model, model.provider),
    ),
    byok_setup_guide(dispatch, model),
  ]
  rows.push(
    @ui.form_row(
      @settings.text(model.locale, EndpointUrl),
      [
        @rui.input(
          class="setting-input",
          input_type=@html.InputType::Text,
          value=model.custom_url,
          placeholder="https://host/v1",
          on_change=dispatch.map(value => CustomApiUrlChanged(value)),
          attrs=@html.Attrs::build()
            .aria_label(@settings.text(model.locale, EndpointUrl))
            .on_keydown(event => {
              if event.key() == "Enter" && !event.is_composing() {
                event.prevent_default()
                if event.target().to_html_input_element() is Some(input) {
                  input.blur()
                }
              }
              @cmd.none
            })
            .data_set("focus-owner", "")
            .disabled(!settings_loaded),
        ),
      ],
      desc=@settings.text(model.locale, EndpointUrlDescription),
      stack=true,
      hidden=!(model.provider is Custom),
    ),
  )
  // The key lives on the host and is never echoed back — the page only
  // knows one is saved; saving a new one overwrites it.
  {
    let key_label : @settings.Message? = match model.provider {
      Deepseek => Some(DeepseekApiKey)
      Glm => Some(GlmApiKey)
      OpenRouter => Some(OpenRouterApiKey)
      Custom => Some(CustomApiKey)
      MoonBit365 | OpenAIOAuth => None
    }
    rows.push(
      if key_label is Some(label) {
        @ui.form_row(
          @settings.text(model.locale, label),
          [
            @rui.input(
              class="setting-input",
              input_type=@html.InputType::Password,
              value=model.setup_api_key,
              placeholder=if model.key_saved {
                @settings.text(model.locale, SavedKey)
              } else {
                "sk-..."
              },
              on_input=dispatch.map(value => SetupApiKeyChanged(value)),
              attrs=@html.Attrs::build()
                .aria_label(@settings.text(model.locale, ApiKey))
                .data_set("focus-owner", "")
                .disabled(!settings_loaded),
            ),
            api_key_actions(
              dispatch,
              model,
              settings_loaded~,
              secondary_variant~,
            ),
          ],
          desc=@settings.text(model.locale, KeyStorageDescription),
          stack=true,
        )
      } else if model.provider is OpenAIOAuth {
        openai_oauth_account_row(
          dispatch,
          model,
          settings_loaded~,
          secondary_variant~,
        )
      } else {
        @ui.form_row(
          @settings.text(model.locale, Account),
          [
            @html.span(
              class="form-row-description",
              if model.key_saved {
                @settings.text(model.locale, MoonBit365AccountSignedIn)
              } else {
                @settings.text(model.locale, MoonBit365AccountSignIn)
              },
            ),
            @html.div(class="api-key-actions", [
              connection_probe_status_line(model),
              @html.div(
                class="api-key-buttons",
                if model.key_saved {
                  [connection_test_button(dispatch, model, secondary_variant~)]
                } else {
                  [
                    @rui.button(
                      variant=Default,
                      disabled=model.remote_connecting,
                      on_click=dispatch(RemoteConnectClicked),
                      @settings.text(model.locale, SignIn),
                    ),
                  ]
                },
              ),
            ]),
          ],
          desc=@settings.text(model.locale, MoonBit365AccountDescription),
          stack=true,
        )
      },
    )
    rows.push(api_balance_row(dispatch, model, secondary_variant~))
  }
  // The custom models this endpoint serves close the section: one row each,
  // with the editor in place of the entry it changes.
  if model.provider is Custom {
    rows.append(custom_model_rows(dispatch, model, secondary_variant~))
  }
  rows
}

///|
fn openai_oauth_account_row(
  dispatch : @cmd.Emit[Msg],
  model : ApiSettingsInput,
  settings_loaded~ : Bool,
  secondary_variant~ : @rui.ButtonVariant,
) -> @html.Html {
  let oauth = model.openai_oauth
  let signed_in = if oauth.loaded { oauth.signed_in } else { model.key_saved }
  let controls : Array[@html.Html] = []
  if oauth.login_in_progress {
    controls.push(
      @html.span(
        class="form-row-description",
        @settings.text(model.locale, FinishSignIn),
      ),
    )
    let action_buttons : Array[@html.Html] = []
    if oauth.authorize_url is Some(url) {
      action_buttons.push(
        @ui.button_link(
          variant=Secondary,
          class="setting-link",
          href=url,
          target=Blank,
          rel="noopener noreferrer",
          escape=true,
          attrs=@html.Attrs::build().on_click(event => {
            if model.is_desktop {
              event.prevent_default()
              open_external_link(dispatch, url)
            } else {
              @cmd.none
            }
          }),
          [
            icon(icon_link_external),
            @html.span(@settings.text(model.locale, Open)),
          ],
        ),
      )
    }
    action_buttons.push(
      @rui.button(
        variant=secondary_variant,
        on_click=dispatch(OpenAIOAuthCancelSignIn),
        @settings.text(model.locale, CancelSignIn),
      ),
    )
    controls.push(@html.div(class="api-key-buttons", action_buttons))
    controls.push(
      @rui.input(
        class="setting-input",
        input_type=@html.InputType::Text,
        value=model.openai_oauth_callback_input,
        placeholder=@settings.text(model.locale, OpenAIOAuthCallbackPlaceholder),
        on_input=dispatch.map(value => OpenAIOAuthCallbackInputChanged(value)),
        attrs=@html.Attrs::build()
          .aria_label(
            @settings.text(model.locale, OpenAIOAuthCallbackPlaceholder),
          )
          .data_set("openai-oauth-callback", "")
          .data_set("focus-owner", "")
          .on_keydown(event => {
            if event.key() == "Enter" && !event.is_composing() {
              event.prevent_default()
              dispatch(OpenAIOAuthSubmitCallback)
            } else {
              @cmd.none
            }
          })
          .disabled(oauth.busy),
      ),
    )
    controls.push(
      @html.div(class="api-key-buttons", [
        @rui.button(
          variant=Default,
          disabled=oauth.busy || model.openai_oauth_callback_input.is_blank(),
          on_click=dispatch(OpenAIOAuthSubmitCallback),
          attrs=@html.Attrs::build().data_set(
            "openai-oauth-action", "submit-callback",
          ),
          @settings.text(model.locale, OpenAIOAuthSubmitCallback),
        ),
      ]),
    )
  } else if signed_in {
    let identity = match (oauth.email, oauth.plan_type, oauth.account_id) {
      (Some(email), Some(plan), _) => "\{email} (\{plan})"
      (Some(email), None, _) => email
      (None, Some(plan), Some(account_id)) => "\{account_id} (\{plan})"
      (None, None, Some(account_id)) => account_id
      _ => @settings.text(model.locale, SignedIn)
    }
    controls.push(
      @html.span(
        class="form-row-description",
        attrs=@html.Attrs::build().data_set("openai-oauth-identity", ""),
        identity,
      ),
    )
    let models_missing = oauth.loaded && oauth.models.is_empty()
    if models_missing && oauth.models_error is None {
      controls.push(
        @html.span(
          class="form-row-description",
          @settings.text(model.locale, OpenAIOAuthNoModels),
        ),
      )
    }
    let buttons : Array[@html.Html] = []
    if models_missing ||
      oauth.models_error is Some(_) ||
      oauth.status_unavailable() {
      buttons.push(
        @rui.button(
          variant=secondary_variant,
          disabled=!settings_loaded || oauth.busy,
          on_click=dispatch(OpenAIOAuthRefreshModels),
          attrs=@html.Attrs::build().data_set(
            "openai-oauth-action", "retry-models",
          ),
          @settings.text(model.locale, OpenAIOAuthRetryModels),
        ),
      )
    }
    buttons.push(
      connection_test_button(
        dispatch,
        model,
        secondary_variant~,
        disabled=oauth.busy,
      ),
    )
    buttons.push(
      @rui.button(
        variant=secondary_variant,
        disabled=!settings_loaded || oauth.busy,
        on_click=dispatch(OpenAIOAuthSignOut),
        attrs=@html.Attrs::build().data_set("openai-oauth-action", "sign-out"),
        @settings.text(model.locale, SignOut),
      ),
    )
    controls.push(
      @html.div(class="api-key-actions", [
        connection_probe_status_line(model),
        @html.div(class="api-key-buttons", buttons),
      ]),
    )
  } else {
    controls.push(
      @html.span(
        class="form-row-description",
        @settings.text(model.locale, OpenAIOAuthSignedOut),
      ),
    )
    controls.push(
      @html.div(class="api-key-buttons", [
        @rui.button(
          variant=Default,
          disabled=!settings_loaded || oauth.busy,
          on_click=dispatch(OpenAIOAuthStartSignIn),
          attrs=@html.Attrs::build().data_set("openai-oauth-action", "sign-in"),
          @settings.text(model.locale, SignInChatGPT),
        ),
      ]),
    )
  }
  if oauth.last_error is Some(err) && !err.is_blank() {
    controls.push(@html.span(class="form-row-description danger", err))
  }
  if oauth.models_error is Some(err) &&
    !err.is_blank() &&
    oauth.last_error != Some(err) {
    controls.push(@html.span(class="form-row-description danger", err))
  }
  @ui.form_row(
    @settings.text(model.locale, Account),
    controls,
    desc=@settings.text(model.locale, OpenAIOAuthAccountDescription),
    stack=true,
  )
}

///|
fn engine_preferences_section(
  dispatch : @cmd.Emit[Msg],
  locale : @i18n.Locale,
  host : HostSettingsMirror?,
  default_prompt : @prompt.Model,
  max_steps : String,
  menu : SelectMenu?,
) -> @html.Html {
  let settings = host.bind(h => h.current)
  let settings_loaded = settings is Some(_)
  // All providers use the composer's model selector; API setup only chooses
  // the endpoint and credentials.
  let engine_rows : Array[@html.Html] = [
    ..if host is Some({ error: Some(error), .. }) {
      [
        @ui.form_row(
          @settings.text(locale, LoadingSettings),
          [
            @html.span(error),
            @html.button(
              type_="button",
              on_click=dispatch(RetryHostSettings),
              shell_text(locale, RetryLabel),
            ),
          ],
          stack=true,
        ),
      ]
    },
    ..default_prompt.view(
      locale,
      dispatch.map(msg => Prompt(msg)),
      ready=settings_loaded,
      saving=host is Some(h) && h.saves > 0,
      open=menu is Some(PromptMenu),
      toggle=dispatch(ToggleSelectMenu(PromptMenu)),
      dismiss=dispatch(CloseSelectMenu),
    ),
    @ui.form_row(
      @settings.text(locale, MaxSteps),
      [
        @rui.input(
          class="setting-input",
          input_type=@html.InputType::Number,
          value=max_steps,
          placeholder="1000",
          on_input=dispatch.map(value => MaxStepsChanged(value)),
          attrs=@html.Attrs::build()
            .aria_label(@settings.text(locale, MaxSteps))
            .data_set("focus-owner", ""),
        ),
      ],
      desc=@settings.text(locale, MaxStepsDescription),
    ),
    settings_followup_row(
      dispatch,
      locale,
      settings.map_or(FollowupSteer, s => s.endpoint.followup_behavior),
      disabled=!settings_loaded,
    ),
  ]
  @ui.form_section(@settings.text(locale, AgentBehavior), engine_rows)
}

///|
/// A host owns this preference once its settings load; device-less Cloud keeps
/// it in the browser.
fn settings_followup_row(
  dispatch : @cmd.Emit[Msg],
  locale : @i18n.Locale,
  behavior : FollowupBehavior,
  disabled~ : Bool = false,
) -> @html.Html {
  @ui.form_row(
    @settings.text(locale, Followup),
    [
      settings_segmented(
        dispatch,
        locale,
        Followup,
        [
          (behavior is FollowupSteer, Steer, FollowupBehaviorChanged("steer")),
          (behavior is FollowupQueue, Queue, FollowupBehaviorChanged("queue")),
        ],
        disabled~,
      ),
    ],
    desc=@settings.text(locale, FollowupDescription),
  )
}

///|
fn settings_segmented(
  dispatch : @cmd.Emit[Msg],
  locale : @i18n.Locale,
  label : @settings.Message,
  options : Array[(Bool, @settings.Message, Msg)],
  disabled~ : Bool = false,
) -> @html.Html {
  @ui.segmented_control(
    class="settings-segmented",
    attrs=@html.Attrs::build()
      .role("group")
      .aria_label(@settings.text(locale, label)),
    options.map(option => {
      let (active, label, message) = option
      @ui.segmented_option(
        active~,
        disabled~,
        on_click=dispatch(message),
        attrs=@html.Attrs::build().aria_pressed(active.to_string()),
        @settings.text(locale, label),
      )
    }),
  )
}

///|
fn settings_language_rows(
  dispatch : @cmd.Emit[Msg],
  language : @i18n.Preference,
  locale : @i18n.Locale,
  menu : SelectMenu?,
  cloud_followup : FollowupBehavior?,
) -> @html.Html {
  let rows : Array[@html.Html] = [
    @ui.form_row(
      @settings.text(locale, Language),
      [
        LanguageMenu.setting_control(
          dispatch,
          menu,
          id="language-select",
          options=[
            @select.ViewOption(
              value="system",
              label=@settings.text(locale, System),
            ),
            @select.ViewOption(value="en", label="English"),
            @select.ViewOption(value="zh-Hans", label="简体中文"),
            @select.ViewOption(value="zh-Hant", label="繁體中文"),
            @select.ViewOption(value="ja", label="日本語"),
            @select.ViewOption(value="es", label="Español"),
          ],
          selected=language.wire(),
          aria_label=@settings.text(locale, Language),
          change=@cmd.Emit(value => {
            dispatch(LanguageChanged(value, browser_languages()))
          }),
        ),
      ],
      desc=@settings.text(locale, LanguageDescription),
    ),
    // Without a host the Engine section is absent, so the Cloud preference is
    // offered here.
    ..cloud_followup.map_or([], behavior => {
      [settings_followup_row(dispatch, locale, behavior)]
    }),
  ]
  @html.fragment(rows)
}

///|
fn settings_appearance_groups(
  dispatch : @cmd.Emit[Msg],
  model : DisplayPreferences,
  locale : @i18n.Locale,
  menu : SelectMenu?,
  show_sidebar_layout~ : Bool,
) -> @html.Html {
  let theme = @ui.form_section(@settings.text(locale, ThemeTypography), [
    @ui.form_row(
      @settings.text(locale, Theme),
      [
        settings_segmented(dispatch, locale, Theme, [
          (model.theme is System, System, ThemeChanged("system")),
          (model.theme is Light, Light, ThemeChanged("light")),
          (model.theme is Dark, Dark, ThemeChanged("dark")),
        ]),
      ],
      desc=@settings.text(locale, ThemeDescription),
    ),
    @ui.form_row(
      @settings.text(locale, FontSize),
      [
        FontSizeMenu.setting_control(
          dispatch,
          menu,
          id="font-size-select",
          options=[
            for size in AppFontSizeMinPixels..<=AppFontSizeMaxPixels => {
              @select.ViewOption(value=size.to_string(), label="\{size}px")
            }
          ],
          selected=model.app_font_size
            .unwrap_or_else(AppFontSize::current)
            .wire(),
          aria_label=@settings.text(locale, FontSize),
          change=dispatch.map(value => FontSizeChanged(value)),
        ),
      ],
      desc=@settings.text(locale, FontSizeDescription),
    ),
  ])
  let workspace = @ui.form_section(
    @settings.text(locale, WorkspaceLayout),
    [
      ..if show_sidebar_layout {
        [
          @ui.form_row(
            @settings.text(locale, SidebarLayout),
            [
              settings_segmented(dispatch, locale, SidebarLayout, [
                (
                  model.work_sidebar_layout is BrowseByProject,
                  ProjectOverview,
                  WorkSidebarLayoutChanged(
                    WorkSidebarLayout::BrowseByProject.wire(),
                  ),
                ),
                (
                  model.work_sidebar_layout is RecentConversations,
                  ProjectFocus,
                  WorkSidebarLayoutChanged(
                    WorkSidebarLayout::RecentConversations.wire(),
                  ),
                ),
              ]),
            ],
            desc=@settings.text(locale, SidebarLayoutDescription),
          ),
        ]
      },
      @ui.form_row(
        @settings.text(locale, FileTreeLayout),
        [
          settings_segmented(dispatch, locale, FileTreeLayout, [
            (
              model.tree_layout is RightSidebar,
              RightSidebar,
              TreeLayoutChanged("right-sidebar"),
            ),
            (
              model.tree_layout is BottomPanel,
              BottomPanel,
              TreeLayoutChanged("bottom-panel"),
            ),
          ]),
        ],
        desc=@settings.text(locale, FileTreeDescription),
      ),
      @ui.form_row(
        @settings.text(locale, TranscriptView),
        [
          settings_segmented(dispatch, locale, TranscriptView, [
            (
              model.minimal_transcript,
              MinimalView,
              MinimalTranscriptChanged(true),
            ),
            (
              !model.minimal_transcript,
              DetailView,
              MinimalTranscriptChanged(false),
            ),
          ]),
        ],
        desc=@settings.text(locale, TranscriptViewDescription),
      ),
    ],
  )
  @html.fragment([theme, workspace])
}

///|
fn settings_notifications_rows(
  dispatch : @cmd.Emit[Msg],
  corner : NotificationCorner,
  locale : @i18n.Locale,
  menu : SelectMenu?,
  push : @web_push.State?,
) -> @html.Html {
  let rows = [
    @ui.form_row(
      @settings.text(locale, NotificationCorner),
      [
        NotificationCornerMenu.setting_control(
          dispatch,
          menu,
          id="notification-corner-select",
          options=[
            @select.ViewOption(
              value="bottom-right",
              label=@settings.text(locale, BottomRight),
            ),
            @select.ViewOption(
              value="bottom-left",
              label=@settings.text(locale, BottomLeft),
            ),
            @select.ViewOption(
              value="top-right",
              label=@settings.text(locale, TopRight),
            ),
            @select.ViewOption(
              value="top-left",
              label=@settings.text(locale, TopLeft),
            ),
          ],
          selected=corner.wire(),
          aria_label=@settings.text(locale, NotificationCorner),
          change=dispatch.map(value => NotificationCornerChanged(value)),
        ),
      ],
      desc=@settings.text(locale, NotificationDescription),
    ),
  ]
  if push is Some(push) &&
    settings_notifications_row(dispatch, locale, push) is Some(row) {
    rows.push(row)
  }
  @html.fragment(rows)
}

///|
fn settings_updates_group(
  dispatch : @cmd.Emit[Msg],
  locale : @i18n.Locale,
  app_version : String,
  self_update : @self_update.State,
  fps_overlay_enabled : Bool,
) -> @html.Html {
  @ui.form_section(@settings.text(locale, UpdatesDiagnostics), [
    @ui.form_row(
      @settings.text(locale, AppUpdates),
      self_update.settings_controls(dispatch.map(m => SelfUpdate(m)), locale~),
      desc=@settings.text(
        locale,
        AppEngineVersions(app_version, @version.VERSION),
      ),
    ),
    @ui.form_row(
      @settings.text(locale, FpsOverlay),
      [
        @ui.switch_control(
          enabled=fps_overlay_enabled,
          label=@settings.text(locale, FpsOverlay),
          on_click=dispatch(FpsOverlayChanged(!fps_overlay_enabled)),
        ),
      ],
      desc=@settings.text(locale, FpsDescription),
    ),
  ])
}

///|
fn run_indicator(
  status : Status,
  running : Bool,
  locale~ : @i18n.Locale,
) -> @html.Html {
  let label = status.label(locale~)
  if running {
    @html.div(class="run-status accent", [
      @html.span(class="run-dot accent pulse", ""),
      @html.span(class="run-text", label),
    ])
  } else {
    @html.div(class="run-status", [
      @html.span(class="run-dot \{status.kind().css()}", ""),
      @html.span(class="run-text", label),
    ])
  }
}

///|
/// What `conv` runs in the background, for the overview's card; `None` while
/// nothing runs. The jobs listing counts only while it is `conv`'s own.
fn Model::overview_background(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  conv : Conversation,
) -> @conversation_overview.Background? {
  let own_jobs = self.jobs.owner is Some(Host(channel, scope)) &&
    channel == conv.device &&
    scope.session == conv.session_id
  let tasks = @conversation_overview.BackgroundTasks::from_listing(
    jobs=if own_jobs { self.jobs.jobs } else { [] },
    more_jobs=own_jobs && self.jobs.next_offset is Some(_),
    workflows=conv.workflows,
  )
  // Each panel's link hides the side panel when it is the one on screen, as
  // the titlebar's panel toggles do.
  let active = if self.file_panel_visible() {
    self.dock_state().active
  } else {
    None
  }
  fn link(shown : Bool, request : Msg) -> @conversation_overview.PanelLink {
    { shown, toggle: dispatch(if shown { ToggleRightPanel } else { request }), }
  }
  tasks.map(tasks => {
    tasks,
    now_ms: @interop.now_ms(),
    jobs: link(active is Some(Jobs), JobsRequested),
    workflows: link(active is Some(Workflows), WorkflowsRequested),
  })
}

///|
/// The overview beside `conv`: which pull requests and branches it works
/// on, and what it runs in the background.
fn overview_view(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  conv : Conversation,
) -> @html.Html {
  let key : @interop.ConversationKey = {
    channel: conv.device,
    session: conv.session_id,
  }
  let checkout = conv.overview_checkout()
  @conversation_overview.view(
    locale=model.locale,
    model.overview,
    changes=@session_changes.summary(
      locale=model.locale,
      Host(key),
      checkout,
      model.changes,
    ).map(summary => {
      summary,
      rows: () => {
        @session_changes.rows(
          locale=model.locale,
          Host(key),
          checkout,
          model.changes,
          dispatch.map(msg => Changes(msg)),
        )
      },
    }),
    background?=model.overview_background(dispatch, conv),
    dispatch.map(msg => Overview(msg)),
  )
}

///|
/// The workspace line appears once the host has reported it via `started`;
/// before the conversation's first run only the session id is known.
fn session_tooltip(model : Model, conv : Conversation) -> String {
  if model.conversation_root(conv) is Some(cwd) {
    dynamic_text(
      model.locale,
      DSessionWorkspace(conv.session_id.to_string(), cwd.path.to_string()),
    )
  } else {
    dynamic_text(model.locale, DSession(conv.session_id.to_string()))
  }
}

///|
/// The narrow layout always renders the minimal transcript. The Settings
/// preference is preserved for the wide layout.
fn Model::minimal_transcript_effective(self : Model) -> Bool {
  self.narrow || self.display.minimal_transcript
}

///|
/// The conversation identity and live run state precede the header controls.
fn conversation_header(model : Model, conv : Conversation) -> Array[@html.Html] {
  let workspace = conv.project()
  let items = model.conversation_heading(
    conv.device,
    model.selected_conversation_title(),
    session_tooltip(model, conv),
    Some(workspace),
  )
  items.push(
    run_indicator(
      model.display_status(),
      conv.is_running(),
      locale=model.locale,
    ),
  )
  if conv.turn.usage_tokens > 0 {
    items.push(
      @html.span(
        class="pill",
        token_label(locale=model.locale, conv.turn.usage_tokens),
      ),
    )
  }
  items
}

///|
/// The conversation column while no conversation is on screen. A chat happens
/// inside a project, so this is what the app shows before it knows of one:
/// while the host's registry is still in flight, and when no project is
/// attached at all. Attaching one is the only way out, so it is the only
/// action offered — the sidebar's own shell_text(model.locale, AddProject) opens the same picker.
fn onboarding_view(dispatch : @cmd.Emit[Msg], model : Model) -> @html.Html {
  let card : Array[@html.Html] = [
    @html.h2(shell_text(model.locale, OpenProject)),
  ]
  match (model.bridge_state(), model.focused_device()) {
    (Connected, Some(dev)) if dev.workspaces.is_empty() => {
      card.push(@html.p(shell_text(model.locale, ProjectOnboarding)))
      card.push(
        @rui.button(
          variant=Default,
          on_click=dispatch(PickProject(dev.channel)),
          shell_text(model.locale, AddProject),
        ),
      )
    }
    // A connected device with projects is between conversations: the session
    // rotation that opens one is a message away.
    (Connected, Some(_)) =>
      card.push(@html.p(shell_text(model.locale, OpeningChat)))
    // Until the bridge answers, this page knows nothing about the host's
    // projects. Offering to add one here would be a guess that the very next
    // message contradicts.
    _ =>
      if model.focused is Remote(id) &&
        model.ssh_ui.hosts.any(host => host.id == id) {
        card.push(@html.p(ssh_connection_status(model, id)))
        if model.ssh_ui.host_errors.get(id) is Some(error) {
          card.push(
            @html.pre(
              class="ssh-error",
              attrs=@html.Attrs::build().role("alert"),
              error,
            ),
          )
        }
      } else {
        card.push(@html.p(shell_text(model.locale, ConnectingDevice)))
      }
  }
  @html.section(class="onboarding", [
    @html.div(class="onboarding-card gate-card", card),
  ])
}

///|
/// The console's full-screen gate. A missing `?device=` stops before sign-in;
/// authentication gets its own progress/retry states, and a signed-in page
/// stays here until the device it works on is available. A host built
/// for another protocol revision stays here until the page is reloaded.
/// `account_error` is the Cloud account's failure: on the relay that account
/// is the page's sign-in, so the gate shows it where a page-access failure
/// would go.
fn console_gate_view(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  console : ConsoleState,
  account_error~ : String?,
  selected_device? : Device,
  host_incompatible~ : Bool = false,
  mobile_page~ : Bool,
) -> (@html.Html, ConsolePage) {
  let card : Array[@html.Html] = []
  let mut page = ConsolePage::Ready
  let error = if console.access_error is Some(_) {
    console.access_error.map(failure => failure.text(locale))
  } else {
    account_error
  }
  if console.page_device is Some(_) &&
    console.auth is AuthSignedIn(..) &&
    host_incompatible {
    card.push(@html.h2(shell_text(locale, DeviceUnavailable)))
    card.push(@html.p(shell_text(locale, HostIncompatibleNotice)))
  } else if console.page_device is Some(_) {
    match console.auth {
      AuthChecking => {
        if error is None {
          page = Checking
        }
        card.push(@html.p(error.unwrap_or(shell_text(locale, CheckingSignIn))))
        if error is Some(_) {
          card.push(
            @rui.button(
              variant=Default,
              on_click=dispatch(Console(RefreshClicked)),
              shell_text(locale, TryAgain),
            ),
          )
        }
      }
      AuthSignedOut => {
        page = SignIn
        card.push(@html.h2(shell_text(locale, SignInLabel)))
        card.push(@html.p(shell_text(locale, BrowserAccess)))
        card.push(
          // The relay's sign-in is a page load, not an application route.
          @html.a(
            class="portal-button-link",
            href=console.login_url(),
            escape=true,
            shell_text(locale, SignInLabel),
          ),
        )
      }
      AuthSignedIn(..) =>
        match console.roster_sync {
          RosterLoading | RosterRefreshing => {
            if error is None {
              page = Checking
            }
            card.push(@html.p(shell_text(locale, CheckingDevice)))
          }
          RosterFailed(message) => {
            card.push(@html.h2(shell_text(locale, CannotLoadDevice)))
            card.push(@html.p(message.text(locale)))
            card.push(
              @rui.button(
                variant=Default,
                on_click=dispatch(Console(RefreshClicked)),
                shell_text(locale, TryAgain),
              ),
            )
          }
          RosterReady => {
            if selected_device is Some(device) {
              if device.is_online() {
                if error is None {
                  page = Checking
                }
                card.push(
                  @html.h2(dynamic_text(locale, DConnecting(device.name))),
                )
                card.push(@html.p(shell_text(locale, WaitingConnection)))
              } else {
                card.push(@html.h2("\{device.name} is offline"))
                card.push(@html.p(shell_text(locale, BringOnline)))
              }
            } else {
              card.push(@html.h2(shell_text(locale, DeviceUnavailable)))
              card.push(@html.p(shell_text(locale, DeviceNotInAccount)))
            }
            card.push(
              @rui.button(
                variant=Default,
                on_click=dispatch(Console(RefreshClicked)),
                shell_text(locale, RefreshLabel),
              ),
            )
          }
        }
    }
  } else {
    card.push(@html.h2(shell_text(locale, DeviceLinkRequired)))
    card.push(@html.p(shell_text(locale, DeviceLinkDescription)))
  }
  // Every signed-in gate hides the sidebar's account controls. Keep the
  // account escape hatch here once, independent of why device access is gated.
  if console.auth is AuthSignedIn(..) {
    card.push(
      @rui.button(
        variant=Outline,
        attrs=@html.Attrs::build().data_set("console-action", "sign-out"),
        disabled=console.busy,
        on_click=dispatch(Console(SignOutClicked)),
        if console.busy {
          shell_text(locale, SigningOut)
        } else {
          shell_text(locale, SignOutLabel)
        },
      ),
    )
    if mobile_page && console.page_device is Some(_) {
      card.push(
        @html.a(
          class="portal-button-link",
          href="/cloud",
          escape=true,
          shell_text(locale, BackToCloudChats),
        ),
      )
    }
    if error is Some(message) {
      card.push(@html.p(message))
    }
  }
  let portal = @html.section(
    class="portal",
    attrs=@html.Attrs::build().aria_busy((page is Checking).to_string()),
    [
      @html.div(class="portal-inner", [
        @html.header(class="portal-header", [@html.h1("MoonBit 365")]),
        @html.div(class="portal-card gate-card", card),
      ]),
    ],
  )
  (portal, page)
}

///|
/// Native chrome geometry is owned by the window subscription, independently
/// of the application view's sidebar state.
fn app_shell_class(sidebar_open : Bool) -> String {
  let classes : Array[String] = ["app"]
  if !sidebar_open {
    classes.push("sidebar-collapsed")
  }
  classes.join(" ")
}

///|
/// Whether the root layout should expose its persistent terminal row. Page
/// navigation never closes terminal state or PTYs, but non-conversation pages
/// have no active workspace surface to place the panel under.
fn Model::terminal_panel_visible(self : Model) -> Bool {
  self.terminal.is_open() &&
  (
    !self.cloud_selected() ||
    self.cloud_identity() is Some(_) ||
    self.cloud_draft_identity() is Some(_)
  )
}

///|
/// A selected row is loaded only when the active transcript has the same
/// durable identity, including live-vs-archived placement and workspace.
fn Model::selected_conversation_loaded(self : Model) -> Bool {
  guard self.conversation_selection() is Some(selected) else { return true }
  guard self.active_conversation() is Some(active) else { return false }
  let record = if active.is_archived_read_only() {
    ArchivedRecord
  } else {
    LiveRecord
  }
  selected.channel == active.device &&
  selected.session == active.session_id &&
  selected.workspace == active.project() &&
  selected.record == record
}

///|
fn conversation_loading_view(locale~ : @i18n.Locale = English) -> @html.Html {
  @html.div(
    class="conversation-load-state",
    attrs=@html.Attrs::build().aria_busy("true"),
    shell_text(locale, LoadingConversation),
  )
}

///|
fn conversation_load_failed_view(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  message : String,
  retry~ : Bool = true,
) -> @html.Html {
  @html.div(
    class="conversation-load-state failed",
    [
      @html.strong(shell_text(locale, CannotLoadConversation)),
      @html.span(class="conversation-load-state-message", message),
      ..if retry {
        [
          @rui.button(
            variant=Outline,
            on_click=dispatch(RetrySelectedConversation),
            shell_text(locale, RetryLabel),
          ),
        ]
      } else {
        []
      },
    ],
  )
}

///|
fn Device::workspace_device(
  self : Device,
  locale : @i18n.Locale,
  online~ : Bool,
) -> NativeWorkspaceDevice {
  {
    id: self.channel.uri_authority(),
    name: self.name,
    hostname: self.hostname,
    online,
    project_notice: if online {
      workspace_project_notice(locale, self.state)
    } else {
      None
    },
  }
}

///|
fn Model::workspace_roster_error(self : Model) -> String? {
  match self.console.roster_sync {
    RosterFailed(failure) => Some(failure.text(self.locale))
    _ => None
  }
}

///|
fn workspace_project_notice(
  locale : @i18n.Locale,
  device : DeviceState?,
) -> NativeWorkspaceNotice? {
  match device {
    Some({ bridge: HostIncompatible, .. }) =>
      Some(Incompatible(@settings.text(locale, DeviceIncompatible)))
    Some({ bridge: Connected, project_catalog: Some(Ok(_)), .. }) => None
    Some({ bridge: BridgeLost(message), .. })
    | Some({ bridge: Connected, project_catalog: Some(Err(message)), .. }) =>
      Some(Failed(message))
    Some({ bridge: Connected, .. }) =>
      Some(Loading(@settings.text(locale, LoadingDevices)))
    _ => Some(Loading(ssh_text(locale, Connecting)))
  }
}

///|
fn view(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  terminal_html : @html.Html,
  transcript_html : @html.Html,
  right_panel_html : @html.Html,
  composer_html : @html.Html,
  sidebar_html : @html.Html,
  shell_overlays : (@html.Html, @html.Html, @html.Html),
  workspace_settings_html : @html.Html,
  legacy_workspace_dom~ : Bool = false,
  native_sidebar_toggle~ : Bool = false,
  native_chat_header~ : Bool = false,
  native_page? : NativePageLifecycle,
  native_editor~ : Bool = false,
) -> @html.Html {
  let (quick_open_html, selection_actions_html, project_source_html) = shell_overlays
  // Until the relay session and its device exist, the console frame —
  // sidebar, composer, overlays — stays unbuilt and inert Local cannot
  // receive UI work.
  let host_gated = model.is_console_gated() && !model.cloud_selected()
  let file_panel_visible = model.file_panel_visible()
  let terminal_panel_visible = model.terminal_panel_visible()
  let column = model.chat_column()
  let hosted_header = @mobile_shell.owns(ChatHeader) &&
    column is (Transcript(..) | CloudTranscript(..))
  let header = if hosted_header {
    []
  } else if host_gated || model.cloud_selected() {
    [
      @html.h1(
        class="topbar-title",
        if host_gated {
          "MoonBit 365"
        } else {
          model.cloud_title()
        },
      ),
      if model.cloud_selected() && model.cloud_display_status() is Some(status) {
        run_indicator(
          status,
          status is (Starting | Running | Step(_)),
          locale=model.locale,
        )
      } else {
        @html.nothing
      },
    ]
  } else {
    match column {
      Transcript(conversation=conv, ..) => conversation_header(model, conv)
      _ => {
        let title = model.selected_conversation_title()
        let selected = model.conversation_selection()
        model.conversation_heading(
          selected.map_or(model.focused, selected => selected.channel),
          title,
          title,
          selected.map(selected => selected.workspace),
        )
      }
    }
  }
  if !hosted_header && @interop.is_native_ssh(model.focused) {
    header.insert(0, ssh_context(dispatch, model))
  }
  if !hosted_header {
    for action in model.chat_header_actions(column) {
      header.push(action.button(model.locale, dispatch))
    }
  }
  let (content, page) = if host_gated {
    let (gate, page) = console_gate_view(
      locale=model.locale,
      dispatch,
      model.console,
      account_error=model.account_controls.error.map(failure => {
        failure.text(model.locale)
      }),
      selected_device?=model.console.page_device.bind(id => {
        model.device_by_id(id)
      }),
      host_incompatible=model.host_incompatible(),
      mobile_page=native_page is Some(_),
    )
    ([gate], page)
  } else {
    match column {
      CloudTranscript(..) => {
        let content = [
          transcript_html,
          if model.cloud_identity() is Some(@interop.Cloud(account~, session~)) &&
            model.cloud.conversations.get(session) is Some(conversation) &&
            conversation.control
            is Some({ status: Running, active_task_id: Some(task), .. }) {
            conversation.questions.view(
              session,
              model.locale,
              true,
              dispatch.map(msg => CloudQuestions(account~, session~, task~, msg)),
            )
          } else {
            @html.nothing
          },
          if model.cloud_archived() &&
            model.cloud_identity() is Some(@interop.Cloud(account~, session~)) {
            archived_read_only_view(
              locale=model.locale,
              dispatch(
                CloudAction(
                  @cloud.Edit(account~, session~, edit=Archive(false)),
                ),
              ),
              disabled=model.cloud.metadata_saves.contains(session),
            )
          } else {
            composer_html
          },
          cloud_icp_filing_view(model),
          if model.overview_open &&
            model.cloud_identity() is Some(owner) &&
            model.file_panel.owner == Some(owner) {
            let workspace = model.file_panel.overview_changes(model.locale)
            let attached = @session_changes.summary(
              locale=model.locale,
              owner,
              None,
              model.changes,
            )
            @conversation_overview.view(
              locale=model.locale,
              model.overview,
              changes=match attached {
                None => workspace
                Some(summary) =>
                  Some({
                    summary: match workspace {
                      Some(w) if !w.summary.is_empty() =>
                        w.summary + " · " + summary
                      _ => summary
                    },
                    rows: () => {
                      workspace.map_or([], w => (w.rows)()) +
                      @session_changes.rows(
                        locale=model.locale,
                        owner,
                        None,
                        model.changes,
                        dispatch.map(msg => Changes(msg)),
                      )
                    },
                  })
              },
              dispatch.map(msg => Overview(msg)),
            )
          } else {
            @html.nothing
          },
        ]
        (content, Chat)
      }
      CloudHome => {
        let (home, page) = cloud_home_view(dispatch, model)
        ([home], page)
      }
      LoadFailed(message~, retry~) =>
        (
          [
            conversation_load_failed_view(
              locale=model.locale,
              dispatch,
              message,
              retry~,
            ),
          ],
          ChatError,
        )
      Loading => ([conversation_loading_view(locale=model.locale)], Loading)
      Onboarding => ([onboarding_view(dispatch, model)], Ready)
      Transcript(conversation=conv, ..) => {
        let content = [
          transcript_html,
          if model.device_state(conv.device) is Some(device) &&
            !conv.is_archived_read_only() {
            device.questions.view(
              conv.session_id,
              model.locale,
              device.bridge is Connected,
              dispatch.map(msg => {
                UserQuestions(
                  channel=conv.device,
                  connection_generation=device.connection_generation,
                  msg,
                )
              }),
            )
          } else {
            @html.div(class="user-question-region", @html.nothing)
          },
          if conv.is_archived_read_only() {
            archived_read_only_view(
              locale=model.locale,
              dispatch(UnarchiveSession(conv.device, conv.session_id)),
            )
          } else if model.scheduled_session_read_only(conv) {
            @html.div(class="composer archived-read-only", [
              @html.div(class="archived-read-only-bar", [
                @html.span(
                  class="archived-read-only-text",
                  shell_text(model.locale, ScheduleReadOnly),
                ),
                @html.button(
                  class="archived-read-only-restore",
                  on_click=dispatch(OpenSchedules),
                  shell_text(model.locale, ViewTask),
                ),
              ]),
            ])
          } else {
            composer_html
          },
          if model.overview_open {
            overview_view(dispatch, model, conv)
          } else {
            @html.nothing
          },
        ]
        (content, Chat)
      }
    }
  }
  // The app is `sidebar | content`; `content` itself splits into the
  // conversation (left) and the editor (right) as two independent parts, so
  // either side can be swapped out later. Files open over an OpenSeek
  // conversation with a real workspace; on the other pages the editor column
  // (and its viewer host) stays rendered so the attached viewer is never torn
  // down.
  let mut content_class = if file_panel_visible {
    "content panel-open"
  } else {
    "content"
  }
  if file_panel_visible && model.right_panel_expanded {
    content_class += " panel-expanded"
  }
  if terminal_panel_visible {
    content_class += " terminal-open"
    if model.terminal.is_maximized() {
      content_class += " terminal-maximized"
    }
  }
  let (content, page) = if (!host_gated || model.navigation.phase is Invalid) &&
    navigation_notice(dispatch, model) is Some((notice, page)) {
    ([notice], page)
  } else {
    (content, page)
  }
  let (chat, page_layout) = native_page.map_or((false, None), lifecycle => {
    lifecycle.present(
      page,
      chat_visible=!file_panel_visible &&
        !(terminal_panel_visible && model.terminal.is_maximized()),
      editor=native_editor &&
        page is Chat &&
        model.native_editor_presentation() is Editing(..),
    )
  })
  let page_content = if hosted_header {
    content
  } else {
    [@html.div(class="topbar", header), ..content]
  }
  let sidebar_toggle_label = if model.sidebar_open() {
    @sidebar_messages.text(model.locale, HideSidebar)
  } else {
    @sidebar_messages.text(model.locale, ShowSidebar)
  }
  let sidebar_attrs = @html.Attrs::build().aria_label(sidebar_toggle_label)
  let sidebar_attrs = if native_sidebar_toggle {
    sidebar_attrs.id("native-sidebar-toggle")
  } else {
    sidebar_attrs
  }
  let sidebar_attrs = if legacy_workspace_dom {
    // A paired computer can have zero projects. Give the native browser the
    // same device list and identity that own the WebView's project actions.
    let roster : Json = {
      "devices": model.devices.map(device => {
        device.workspace_device(model.locale, online=device.is_online())
      }),
      "loading": model.console.roster_sync.loading(),
      "error": model.workspace_roster_error().map_or(Json::null(), Json::string),
    }
    sidebar_attrs.data_set("remote-roster", roster.stringify())
  } else {
    sidebar_attrs
  }
  let children : Array[@html.Html] = [
    // Keep reading order aligned with the control's top-left position,
    // outside all animated content tracks.
    if @mobile_shell.owns(Sidebar) {
      @html.nothing
    } else {
      @html.button(
        class="sidebar-toggle",
        title=sidebar_toggle_label,
        on_click=dispatch(ToggleSidebar),
        attrs=sidebar_attrs,
        icon(icon_layout_sidebar_left),
      )
    },
    sidebar_html,
    @html.div(
      class=content_class,
      attrs={
        let hosted_tool = (
            @mobile_shell.owns(Skills) && model.skills_dialog_open
          ) ||
          (
            @mobile_shell.owns(SettingsNavigation) &&
            model.settings_navigation_page() is Some(_)
          )
        let attrs = @html.Attrs::build().inert(hosted_tool)
        if native_chat_header {
          let attrs = attrs.data_set("native-chat-header", "")
          if chat && native_sidebar_toggle {
            attrs.data_set("native-chat-layout", "")
          } else {
            attrs
          }
        } else {
          attrs
        }
      },
      [
        if hosted_header && !file_panel_visible {
          @html.nothing
        } else {
          model.chat_panel_toggle().button(model.locale, dispatch)
        },
        if hosted_header {
          @html.main_(class="mobile-chat-content", page_content)
        } else {
          @html.main_(page_content)
        },
        right_panel_html,
        terminal_html,
      ],
    ),
    remove_device_dialog(dispatch, model),
    delete_modal(
      locale=model.locale,
      dispatch,
      model.delete_confirm,
      model.cloud,
    ),
    workspace_settings_html,
    github_import_dialog(dispatch, model),
    model.session_import_dialog.view(
      model.locale,
      dispatch.map(msg => SessionImport(msg)),
    ),
    model.export_dialog.view(
      locale=model.locale,
      dispatch.map(msg => ExportDialog(msg)),
      allow_share=!model.is_domestic_web(),
    ),
    model.file_share_dialog.view(
      locale=model.locale,
      dispatch.map(msg => FileShareDialog(msg)),
      allow_share=!model.is_domestic_web(),
    ),
    model.downloads.dialog(
      model.locale,
      include_android=!model.is_domestic_web(),
    ),
    model.downloads.add_device_dialog(model.locale),
    ssh_modal(dispatch, model),
    @project_picker.view(
      locale=model.locale,
      dispatch.map(msg => ProjectPicker(msg)),
      model.project_picker,
      location?=if model.is_desktop && model.project_picker is Some(_) {
        Some(ssh_locations(dispatch, model, project_source_html))
      } else {
        None
      },
    ),
    artifact_followup_dialog(dispatch, model),
    model.self_update.confirm_restart_modal(
      dispatch.map(m => SelfUpdate(m)),
      locale=model.locale,
    ),
    @composer.worktree_archive_dialog(
      locale=model.locale,
      id="chat-worktree-archive-dialog",
      model.archive_confirm.map(confirm => @composer.WorktreeArchiveDialog::{
        refusal: confirm.refusal,
        conversation_noun: "chat",
        cancel: dispatch(CancelArchiveDiscard),
        confirm: dispatch(ConfirmArchiveDiscard),
      }),
    ),
    @github.checkout_dialog(
      locale=model.locale,
      model.github,
      dispatch.map(msg => Github(msg)),
    ),
    quick_open_html,
    selection_actions_html,
  ]
  // On the narrow layout the sidebar's stable backdrop fades with the drawer;
  // keeping it mounted lets the closing transition finish before it becomes
  // inert. Appended after the stable shell children so toggling never re-keys
  // them.
  if model.narrow {
    children.push(
      @html.div(
        class=if model.sidebar.drawer_open {
          "sidebar-backdrop open"
        } else {
          "sidebar-backdrop"
        },
        on_click=dispatch(ToggleSidebar),
        @html.nothing,
      ),
    )
  }
  // The toast stack floats over everything (position: fixed), so appending
  // it last never shifts the layout; skipping it entirely while empty keeps
  // the corner clickable.
  if !model.notifications.is_empty() || model.github.checkout is Some(_) {
    children.push(notifications_view(dispatch, model))
  }
  // On the desktop a lost connection covers everything: with no event
  // stream and every API call failing, the app behind it can do nothing,
  // so an honest dead-end beats a half-broken UI. The console keeps its last
  // rendered device readable while its topbar and composer show reconnecting.
  if !model.cloud_selected() &&
    model.is_desktop &&
    model.focused == Local &&
    model.bridge_state() is BridgeLost(message) {
    children.push(bridge_lost_overlay(locale=model.locale, message))
  }
  if legacy_workspace_dom && model.console.auth is AuthSignedIn(..) {
    // The native pull gesture invokes the same command as Settings. Its
    // completion follows the roster generation even for an unchanged reply.
    children.push(
      @html.button(
        id="ios-refresh-devices",
        hidden=true,
        type_="button",
        value=model.console.roster_request_generation.to_string(),
        disabled=model.console.busy || model.console.roster_sync.loading(),
        attrs=@html.Attrs::build().data_set("native-refresh-devices", ""),
        on_click=dispatch(Console(RefreshClicked)),
        @sidebar_messages.text(model.locale, Refresh),
      ),
    )
  }
  @html.div(
    class=app_shell_class(model.sidebar_open()),
    attrs?=page_layout.map(layout => {
      @html.Attrs::build().data_set("native-page", layout)
    }),
    children,
  )
}

///|
/// The full-screen card shown when the bridge is lost: a plain explanation
/// and what to do; the only action here is the instruction itself.
fn bridge_lost_overlay(
  locale~ : @i18n.Locale = English,
  message : String,
) -> @html.Html {
  @html.div(class="bridge-lost-backdrop", [
    @html.div(class="bridge-lost-card", [
      @html.div(
        class="bridge-lost-title",
        shell_text(locale, DisconnectedLabel),
      ),
      @html.div(class="bridge-lost-body", message),
    ]),
  ])
}

///|
/// The modal that owns the one truly blocking state a fresh install can be
/// in: SeekMoon is bring-your-own-key and no usable endpoint is configured.
/// It is the API settings section lifted out of the page — provider, URL,
/// and key are configured right here — so it opens over the chat, never
/// over the Settings form (which already shows the same section), and
/// disappears the moment a usable endpoint arrives. shell_text(model.locale, NotNow) dismisses for
/// the session; the composer's BYOK notice keeps the reminder — and the way
/// back here — visible.
fn api_setup_modal(
  dispatch : @cmd.Emit[Msg],
  input : ApiSettingsInput?,
) -> @html.Html {
  @rui.dialog(
    id="api-setup-dialog",
    class="setup-modal dialog-size-medium",
    show_close=false,
    on_close=_ => dispatch(DismissApiSetup),
    attrs=@html.Attrs::build().aria_labelledby("api-setup-title"),
    input
    .map(model => {
      let title = match model.provider {
        Deepseek => shell_text(model.locale, SetupDeepSeek)
        MoonBit365 => shell_text(model.locale, SetupMoonBit365)
        OpenAIOAuth => shell_text(model.locale, SetupOpenAIOAuth)
        Glm => shell_text(model.locale, SetupGlm)
        OpenRouter => shell_text(model.locale, SetupOpenRouter)
        Custom => shell_text(model.locale, SetupEndpoint)
      }
      [
        @rui.dialog_header(@rui.dialog_title(id="api-setup-title", title)),
        @html.div(
          class="setup-modal-form",
          api_settings_rows(
            dispatch,
            model,
            id_prefix="setup-api",
            secondary_variant=Outline,
          ),
        ),
        @rui.dialog_footer([
          @rui.button(
            variant=Outline,
            on_click=@dialog.close("api-setup-dialog"),
            shell_text(model.locale, NotNow),
          ),
        ]),
      ]
    })
    .unwrap_or([]),
  )
}

///|
/// The floating toast stack, fixed to the configured window corner. Each
/// toast dismisses on click; its timer handles the rest.
fn notifications_view(dispatch : @cmd.Emit[Msg], model : Model) -> @html.Html {
  let toasts : Array[@html.Html] = [
    @github.checkout_notification(
      locale=model.locale,
      model.github,
      dispatch.map(msg => Github(msg)),
    ),
  ]
  for toast in model.notifications {
    toasts.push(
      @html.div(
        class="notification",
        title=shell_text(model.locale, DismissLabel),
        on_click=dispatch(DismissNotification(toast.id)),
        toast.message.text(model.locale),
      ),
    )
  }
  @html.div(
    class="notifications corner-\{model.display.notification_corner.wire()}",
    toasts,
  )
}

///|
#warnings("-alert_unstable")
test "project component receives the complete conversation list" {
  let project = @interop.ChannelId::Local.test_resource("/work/alpha")
  let sessions : Array[@transcript.SessionListItem] = []
  for number in 1..<=6 {
    sessions.push({
      id: "chat-\{number}",
      title: Some("Project chat \{number}"),
      workspace: project,
      workspace_name: "alpha",
      updated_at_ms: None,
      model_settings: None,
      pull_requests: [],
    })
  }
  let model = test_model().with_dev(dev => {
    ..dev.with_workspaces([project]),
    sessions,
  })
  for entry in model.work_overview_entries(model.dev()) {
    if entry is @section.Project(row) && row.id.root() == project.path {
      assert_eq(row.conversations.length(), 6)
      assert_eq(row.conversations[4].label, "Project chat 5")
      assert_eq(row.conversations[5].label, "Project chat 6")
      return
    }
  }
  fail("missing project input")
}

///|
test "search finds a conversation once in project focus" {
  let workspace = @interop.ChannelId::Local.test_project()
  let model = test_model()
    .with_dev(dev => { ..dev, active_project: Some(workspace), })
    .with_listed(["desktop-test"])
  let focus = {
    ..model,
    display: { ..model.display, work_sidebar_layout: RecentConversations, },
  }
  let (_, searching) = update(
    test_dispatch(),
    SessionSearch(Changed("desktop-test")),
    focus,
  )
  let ids = searching.sidebar_component_input().search_results()
  assert_eq(ids.map(id => id.conversation()), ["desktop-test"])
}

///|
/// Durable identities are store-qualified, so one session id may hold a
/// record in two project stores at once. Both rows must survive the sidebar's
/// keyed container — colliding keys would silently drop one.
test "same-id records in two project stores keep distinct row keys" {
  let alpha = @interop.ChannelId::Local.test_resource("/alpha")
  let beta = @interop.ChannelId::Local.test_resource("/beta")
  let model = test_model().with_dev(dev => {
    ..dev.with_workspaces([alpha, beta]),
    sessions: [
      {
        id: "desktop-shared",
        title: Some("alpha copy"),
        workspace: alpha,
        workspace_name: "alpha",
        updated_at_ms: None,
        model_settings: None,
        pull_requests: [],
      },
      {
        id: "desktop-shared",
        title: Some("beta copy"),
        workspace: beta,
        workspace_name: "beta",
        updated_at_ms: None,
        model_settings: None,
        pull_requests: [],
      },
    ],
  })
  let keys : Array[String] = []
  for entry in model.work_overview_entries(model.dev()) {
    for conversation in entry.conversations() {
      if conversation.id.conversation() == "desktop-shared" {
        keys.push(conversation.id.key())
      }
    }
  }
  assert_eq(keys.length(), 2)
  assert_true(keys[0] != keys[1])
}

///|
test "the token pill reads the same count as the composer's running row" {
  // Both render `usage_tokens`, and both can be on screen at once, so the
  // compaction has one owner (`@labels`) rather than a copy per view.
  inspect(token_label(12345), content="12.3k tokens")
}

///|
fn Model::cloud_list_placeholder(self : Model) -> @section.Placeholder? {
  guard self.cloud.list_status is (@cloud.Retrying | @cloud.Failed) else {
    return None
  }
  let loading = self.cloud.list_status is @cloud.Retrying
  let label = shell_text(
    self.locale,
    if loading {
      LoadingConversations
    } else {
      CannotLoadConversations
    },
  )
  Some({
    id: "cloud-list-status",
    label,
    class_name: "",
    nested: false,
    action: Some({
      title: shell_text(self.locale, RetryLabel),
      disabled: loading,
      intent: RefreshCloudConversations,
    }),
  })
}

///|
fn Model::can_create_cloud_conversation(self : Model) -> Bool {
  self.cloud_account() is Some(_) && !self.cloud.creating_session()
}

///|
fn Model::chat_sidebar_sections(self : Model) -> Array[@section.Input] {
  let entries : Array[@section.Entry] = []
  if self.account is None {
    let can_cancel = self.is_desktop && self.account_controls.login is Some(_)
    entries.push(
      @section.Placeholder({
        id: "cloud-sign-in",
        label: match self.account_controls.login {
          Some(Cancelling(..)) => shell_text(self.locale, StatusCancelling)
          Some(Waiting) => @settings.text(self.locale, WaitingBrowser)
          None => @sidebar_messages.text(self.locale, CloudSignInHint)
        },
        class_name: "cloud-sign-in",
        nested: false,
        action: Some({
          title: @settings.text(
            self.locale,
            if can_cancel {
              Cancel
            } else {
              SignIn
            },
          ),
          intent: if can_cancel {
            CancelCloudSignIn
          } else {
            CloudSignIn
          },
          disabled: if can_cancel {
            self.account_controls.login is Some(Cancelling(..))
          } else {
            self.account_controls.connecting
          },
        }),
      }),
    )
  } else if self.cloud_list_placeholder() is Some(row) {
    entries.push(@section.Placeholder(row))
  }
  for row in ordered_by_recency(self.cloud_chat_rows()) {
    entries.push(@section.Conversation(row))
  }
  // Archived Cloud chats live on Settings' archived page.
  let chats : @section.Input = {
    id: "cloud.chats",
    project_row_scope: None,
    action: Some({
      title: @sidebar_messages.text(self.locale, New),
      disabled: !self.can_create_cloud_conversation(),
      intent: NewCloudConversation,
    }),
    secondary_actions: [
      GithubRepository(disabled=self.cloud_account() is None),
      ImportConversation(disabled=self.cloud_account() is None),
    ],
    entries,
  }
  [chats]
}

///|
fn cloud_home_view(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@html.Html, ConsolePage) {
  let locale = model.locale
  let children : Array[@html.Html] = [
    @html.div(class="empty-badge", [@icons.icon(@icons.icon_logo)]),
    @html.h2(
      class="empty-title",
      @sidebar_messages.text(locale, CloudSignInHint),
    ),
  ]
  let page = if model.account_controls.error is Some(failure) {
    children.push(@html.p(class="empty-detail", failure.text(locale)))
    children.push(
      @rui.button(
        variant=Default,
        on_click=dispatch(AccountRetryClicked),
        shell_text(locale, TryAgain),
      ),
    )
    ConsolePage::Ready
  } else if !model.account_checked {
    children.push(
      @html.p(class="empty-detail", shell_text(locale, CheckingSignIn)),
    )
    Checking
  } else {
    children.push(
      @rui.button(
        variant=Default,
        attrs=@html.Attrs::build().data_set("console-action", "sign-in"),
        on_click=dispatch(RemoteConnectClicked),
        shell_text(locale, SignInLabel),
      ),
    )
    SignIn
  }
  // A first visit lands here with the phone sidebar closed, before any
  // account exists, so the downloads are listed beside sign-in too.
  if model.show_app_downloads() {
    children.push(
      @html.section(
        class="cloud-home-downloads",
        attrs=@html.Attrs::build().aria_label(
          @sidebar_messages.text(locale, DownloadApps),
        ),
        model.downloads.list(locale, include_android=!model.is_domestic_web()),
      ),
    )
  }
  let home = @html.section(
    class="cloud-home management-page",
    attrs=@html.Attrs::build().aria_busy((page is Checking).to_string()),
    [@html.div(class="empty", children), cloud_icp_filing_view(model)],
  )
  (home, page)
}

///|
fn Model::sidebar_tools(self : Model) -> Array[@sidebar.Tool] {
  let tools = [@sidebar.SettingsTool]
  if !self.is_domestic_web() && (self.has_host() || self.account is Some(_)) {
    tools.push(SkillsTool)
  }
  if self.has_host() {
    tools.push(SchedulesTool)
  }
  tools
}

///|
fn cloud_icp_filing_view(model : Model) -> @html.Html {
  guard model.cloud_icp_filing_visible() else { return @html.nothing }
  @html.div(class="cloud-icp-filing", [
    @html.div(class="cloud-icp-filing-inner", [
      @html.a(
        href="https://beian.miit.gov.cn/",
        target=Blank,
        rel="noopener noreferrer",
        escape=true,
        "粤ICP备2026176002号",
      ),
      @html.span(
        class="cloud-icp-filing-sep",
        attrs=@html.Attrs::build().aria_hidden("true"),
        "·",
      ),
      @html.a(
        href="mailto:support@moonbitlang.com",
        escape=true,
        "support@moonbitlang.com",
      ),
    ]),
  ])
}

///|
fn Model::sidebar_account(self : Model) -> @sidebar.Account? {
  // Local host access is not a Cloud account. The Local Console displays
  // its independent Cloud account, while a relay browser owns its own sign-in.
  let account_identity = if self.is_desktop || self.is_local_console() {
    self.account.map(account => (account.user.login, account.user.avatar_url))
  } else {
    match self.console.auth {
      AuthSignedIn(login~, avatar~) if !self.is_desktop => Some((login, avatar))
      _ => None
    }
  }
  account_identity.map(identity => { login: identity.0, avatar: identity.1, })
}
