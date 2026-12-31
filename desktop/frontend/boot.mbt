///|
fn focused_device_value(
  state : @rabbita.Val[Model],
) -> @rabbita.Val[DeviceState?] {
  state
  .map(model => model.devices)
  .map2(state.map(model => model.focused), (devices, channel) => {
    devices
    .iter()
    .find_first(device => device.channel == channel)
    .bind(device => device.state)
  })
}

// The app's entry: the frontend package is the executable, moon emits it as
// `frontend.js`, and one bundle with one document serves both the proton
// window and the console page openseek-api hosts. The proton window carries
// the `__MoonBit__` bridge; Android adds an app token to its User-Agent, and
// the Local Console marks its document. `main` reads these before rendering.

///|
priv suberror ViewportSubscription {
  ViewportSubscription((Int32) -> @cmd.Cmd?)
}

///|
fn viewport_subscription(model : Model, emit : @cmd.Emit[Msg]) -> @sub.Sub {
  let resize = ViewportSubscription(width => {
    if (width <= NarrowBreakpoint) != model.narrow ||
      model.viewer_needs_resize() ||
      desired_browser_view(model) is Some(_) {
      Some(emit(ViewportResized(width~)))
    } else {
      None
    }
  })
  @sub.custom_sub("viewport-resize", Local, resize, (payload, scheduler) => {
    guard payload is ViewportSubscription(on_resize) else { return None }
    let mut on_resize = on_resize
    let window = @dom.window()
    // Even scheduling @cmd.none requests a render frame. Keep height-only
    // changes (e.g. an animating IME) out of Rabbita unless a pane needs them.
    let listener : @dom.Listener = _ => {
      let width = window.inner_width().to_int()
      if width > 0 &&
        window.inner_height() > 0 &&
        !document_hidden() &&
        on_resize(width) is Some(cmd) {
        scheduler.add(cmd)
      }
    }
    window.as_event_target().add_event_listener("resize", listener)
    Some({
      unload: _ => {
        window.as_event_target().remove_event_listener("resize", listener)
      },
      update_tagger: payload => {
        if payload is ViewportSubscription(next) {
          on_resize = next
        }
      },
    })
  })
}

///|
priv suberror AppShortcutSubscription {
  AppShortcutSubscription(
    @cmd.Emit[Msg],
    files~ : Bool,
    symbols~ : Bool,
    terminal~ : Bool,
    on_find~ : () -> (Bool, @cmd.Cmd?),
  )
}

///|
fn app_shortcut_sub_loader(
  payload : Error,
  scheduler : &Scheduler,
) -> @sub.RunningSub? {
  match payload {
    AppShortcutSubscription(emit, files~, symbols~, terminal~, on_find~) => {
      let mut emit = emit
      let mut files = files
      let mut symbols = symbols
      let mut on_find = on_find
      let target = @dom.document().as_event_target()
      let is_apple = @interop.browser_is_apple()
      let pointer_listener : @dom.Listener = event => {
        record_reading_pane_pointer_target(event.target())
      }
      let listener : @dom.Listener = event => {
        guard event.to_keyboard_event() is Some(keyboard) &&
          app_shortcut_message(keyboard, is_apple) is Some(message) else {
          return
        }
        if message is FindRequested {
          guard !find_shortcut_blocked_by_focus() &&
            @dom.document()
            .query_selector("#workspace-settings-dialog[open]")
            .to_option()
            is None else {
            return
          }
          let (intercept, cmd) = on_find()
          if intercept {
            event.prevent_default()
            event.stop_propagation()
          }
          if cmd is Some(cmd) {
            scheduler.add(cmd)
          }
          return
        }
        if (message is ToggleTerminal && !terminal) ||
          (
            message is (QuickOpenOpen(_) | ToggleKeyboardShortcuts) &&
            @mobile_shell.owns(TranscriptOnly)
          ) {
          return
        }
        if (message is QuickOpenOpen(@quick_open.Files) && !files) ||
          (message is QuickOpenOpen(@quick_open.Symbols) && !symbols) {
          return
        }
        // Keep Cmd/Ctrl+/ available for toggling line comments inside Monaco,
        // and Ctrl+/ available for readline undo inside xterm on non-Apple
        // platforms; Cmd/Ctrl+? still opens the shortcuts cheat sheet anywhere.
        if message is ToggleKeyboardShortcuts &&
          keyboard.key() == "/" &&
          @dom.document()
          .get_active_element()
          .map_or(false, element => {
            element.closest(".monaco-editor") is Some(_) ||
            (!is_apple && element.closest(".terminal-panel") is Some(_))
          }) {
          return
        }
        // In a real browser these chords overlap print/new-tab, new-window,
        // bookmark, and page zoom commands. The app deliberately replaces them in both
        // shells; capture also reaches past Monaco/xterm before either can
        // consume the event.
        event.prevent_default()
        event.stop_propagation()
        // This dialog owns interaction while open.
        guard @dom.document()
          .query_selector("#workspace-settings-dialog[open]")
          .to_option()
          is None else {
          return
        }
        scheduler.add(emit(message))
      }
      target.add_event_listener_with_options(
        "pointerdown",
        pointer_listener,
        capture=true,
        passive=true,
      )
      target.add_event_listener_with_options("keydown", listener, capture=true)
      Some({
        unload: _ => {
          target.remove_event_listener_with_options(
            "pointerdown",
            pointer_listener,
            capture=true,
          )
          target.remove_event_listener_with_options(
            "keydown",
            listener,
            capture=true,
          )
        },
        update_tagger: payload => {
          guard payload
            is AppShortcutSubscription(
              next,
              files=new_files,
              symbols=new_symbols,
              on_find=new_on_find,
              ..
            ) else {
            return
          }
          emit = next
          files = new_files
          symbols = new_symbols
          on_find = new_on_find
        },
      })
    }
    _ => None
  }
}

///|
/// Subscribe to application command chords in both the native webview and
/// browser console. Apple platforms use Cmd; other platforms use Ctrl. P/T
/// open Quick Open, N starts a chat, O adds a project, B toggles the left
/// sidebar, Shift+B toggles the right panel, and Shift+F opens Search.
/// Period opens Settings and Slash/Question toggles Keyboard Shortcuts.
/// Plus/equal and minus adjust the app font size, including held-key repeats.
/// Quick Open chords the palette cannot answer keep their browser meaning.
fn app_shortcut_subscription(emit : @cmd.Emit[Msg], model : Model) -> @sub.Sub {
  let target = model.quick_open_target()
  @sub.custom_sub(
    "app-shortcut-capture",
    Global,
    AppShortcutSubscription(
      emit,
      files=target is Some(_),
      symbols=target is Some(input) && input.supports(@quick_open.Symbols),
      terminal=model.supports_terminal(),
      on_find=() => model.shortcut_find_decision(emit),
    ),
    app_shortcut_sub_loader,
  )
}

///|
fn Model::context_menu_input(self : Model) -> @action_menu.ContextInput {
  let platform = if !self.is_desktop {
    @action_menu.Web
  } else if @interop.browser_is_apple() {
    @action_menu.MacOS
  } else if @common.platform_is_win32() {
    @action_menu.Windows
  } else {
    @action_menu.Linux
  }
  // The client platform names the file manager, so only a checkout on this
  // same Desktop may expose reveal. `Open` remains available for remote hosts
  // through the existing host-addressed file-link route.
  let reveal_files = self.is_desktop &&
    self.active_checkout() is Some(active) &&
    active.owner.channel is Local &&
    active.placement is Some(placement) &&
    placement.checkout_root() is Some(_)
  let open_web_links_in_app = self.is_desktop
  let ctx = file_ctx(self)
  {
    platform,
    scope: ctx.owner.key() + ":chat",
    open_web_links_in_app,
    reveal_files,
    preview_files: ctx.can_preview_html(desktop=self.is_desktop),
    share_files: !self.is_domestic_web() && ctx.root() is Some(_),
    download_files: ctx.owner is @interop.Cloud(..) && ctx.root() is Some(_),
    downloading: self.file_panel.download is Some(_),
  }
}

///|
/// The composer sitting under the transcript on screen.
#derive(Eq)
priv enum QuoteScreen {
  ChatQuote
}

///|
/// The composer a reply quoting the transcript on screen is addressed to.
#derive(Eq)
priv enum QuoteTarget {
  ChatComposer(@composer.Identity)
}

///|
/// Which composer, if any, is shown with a transcript right now. A read-only
/// conversation shows its transcript without one.
fn Model::quote_screen(self : Model) -> QuoteScreen? {
  guard self.cloud_selected() || !self.is_console_gated() else { return None }
  match self.chat_column() {
    CloudTranscript(..) if !self.cloud_archived() && !self.scheduled_cloud_run() =>
      Some(ChatQuote)
    Transcript(conversation=conv, ..) if !conv.is_archived_read_only() &&
      !self.scheduled_session_read_only(conv) => Some(ChatQuote)
    _ => None
  }
}

///|
fn Model::artifact_quote_target(self : Model, slot : String) -> QuoteTarget? {
  guard self.transcript_slot().map(active => active.key()) == Some(slot) else {
    return None
  }
  match self.quote_screen() {
    Some(ChatQuote) =>
      self
      .composer_input()
      .quote_target()
      .map(identity => ChatComposer(identity))
    None => None
  }
}

///|
/// Map the platform's command chords to the same
/// messages used by their corresponding UI buttons.
fn app_shortcut_message(keyboard : @dom.KeyboardEvent, is_apple : Bool) -> Msg? {
  if keyboard.code() == "Backquote" &&
    keyboard.ctrl_key() &&
    !keyboard.meta_key() &&
    !keyboard.alt_key() &&
    !keyboard.shift_key() &&
    !keyboard.is_composing() &&
    !keyboard.repeat() {
    return Some(ToggleTerminal)
  }
  let command = if is_apple {
    keyboard.meta_key() && !keyboard.ctrl_key()
  } else {
    keyboard.ctrl_key() && !keyboard.meta_key()
  }
  guard command && !keyboard.alt_key() && !keyboard.is_composing() else {
    return None
  }
  match keyboard.key() {
    "+" | "=" => return Some(FontSizeAdjusted(1))
    "-" if !keyboard.shift_key() => return Some(FontSizeAdjusted(-1))
    "." if !keyboard.repeat() => return Some(OpenSetup)
    "/" | "?" if !keyboard.repeat() => return Some(ToggleKeyboardShortcuts)
    _ => ()
  }
  guard !keyboard.repeat() else { return None }
  match (keyboard.code(), keyboard.shift_key()) {
    ("KeyP", false) => Some(QuickOpenOpen(@quick_open.Files))
    ("KeyT", false) => Some(QuickOpenOpen(@quick_open.Symbols))
    ("KeyN", false) => Some(NewChatRequested)
    ("KeyO", false) => Some(AddProjectRequested)
    ("KeyB", false) => Some(ToggleSidebar)
    ("KeyB", true) => Some(ToggleRightPanel)
    ("KeyJ", false) if is_apple => Some(ToggleTerminal)
    ("KeyF", false) => Some(FindRequested)
    ("KeyF", true) => Some(ExplorerRequested(ExplorerSearch))
    _ => None
  }
}

///|
/// Root message translation for the data-only sidebar component tree. Stable
/// component ids contain every value needed to build a domain message, so no
/// child component captures or stores the application model.
priv struct SidebarDispatcher {
  emit : @cmd.Emit[Msg]
}

///|
fn SidebarDispatcher::emit(self : SidebarDispatcher, message : Msg) -> @cmd.Cmd {
  (self.emit)(message)
}

///|
/// A component id this dispatcher has no route for is a wiring defect — a
/// source string and its dispatch arm out of sync. Surface it as an error
/// toast rather than swallowing the click.
fn SidebarDispatcher::unroutable(
  self : SidebarDispatcher,
  action : String,
  detail : String,
) -> @cmd.Cmd {
  self.emit(HostActionFailed("Sidebar \{action} has no route for \{detail}"))
}

///|
fn SidebarDispatcher::conversation_open(
  self : SidebarDispatcher,
  id : @conversation.Id,
) -> @cmd.Cmd {
  self.emit(conversation_open_message(id))
}

///|
fn conversation_open_message(id : @conversation.Id) -> Msg {
  if id.source() is (@conversation.CloudLive | @conversation.CloudArchived) {
    return OpenCloudConversation(
      account=id.channel(),
      session=id.conversation(),
    )
  }
  guard @interop.ChannelId::from_uri_authority(id.channel()) is Some(channel) else {
    return HostActionFailed(
      "Sidebar open has no route for channel \{id.channel()}",
    )
  }
  match id.source() {
    @conversation.OpenSeekLive | @conversation.OpenSeekArchived => {
      // The row carries the store its record lives in; without one the click
      // would name a session id in no particular store.
      guard id.root() is Some(root) &&
        @resource.of_path(channel, root) is Some(workspace) else {
        return HostActionFailed(
          "Sidebar open has no route for row with no store",
        )
      }
      if id.source() is @conversation.OpenSeekArchived {
        OpenArchivedSession(channel, session=id.conversation(), workspace~)
      } else {
        OpenSessionIn(channel, id.conversation(), workspace)
      }
    }
    source =>
      HostActionFailed("Sidebar open has no route for source \{Repr(source)}")
  }
}

///|
fn SidebarDispatcher::conversation_archive(
  self : SidebarDispatcher,
  id : @conversation.Id,
) -> @cmd.Cmd {
  if id.source() is @conversation.CloudLive {
    return self.emit(
      CloudAction(
        @cloud.Edit(
          account=id.channel(),
          session=id.conversation(),
          edit=Archive(true),
        ),
      ),
    )
  }
  guard @interop.ChannelId::from_uri_authority(id.channel()) is Some(channel) else {
    return self.unroutable("archive", "channel \{id.channel()}")
  }
  match id.source() {
    @conversation.OpenSeekLive =>
      self.emit(ArchiveSession(channel, id.conversation()))
    source => self.unroutable("archive", "\{Repr(source)}@\{id.channel()}")
  }
}

///|
fn SidebarDispatcher::conversation_restore(
  self : SidebarDispatcher,
  id : @conversation.Id,
) -> @cmd.Cmd {
  self.emit(conversation_restore_message(id))
}

///|
fn conversation_restore_message(id : @conversation.Id) -> Msg {
  if id.source() is @conversation.CloudArchived {
    return CloudAction(
      @cloud.Edit(
        account=id.channel(),
        session=id.conversation(),
        edit=Archive(false),
      ),
    )
  }
  guard @interop.ChannelId::from_uri_authority(id.channel()) is Some(channel) else {
    return HostActionFailed(
      "Sidebar restore has no route for channel \{id.channel()}",
    )
  }
  match id.source() {
    @conversation.OpenSeekArchived =>
      UnarchiveSession(channel, id.conversation())
    source =>
      HostActionFailed(
        "Sidebar restore has no route for \{Repr(source)}@\{id.channel()}",
      )
  }
}

///|
fn SidebarDispatcher::conversation_delete(
  self : SidebarDispatcher,
  id : @conversation.Id,
) -> @cmd.Cmd {
  self.emit(conversation_delete_message(id))
}

///|
fn conversation_delete_message(id : @conversation.Id) -> Msg {
  if id.source() is (@conversation.CloudLive | @conversation.CloudArchived) {
    return DeleteCloudSession(account=id.channel(), session=id.conversation())
  }
  let record = match id.source() {
    @conversation.OpenSeekLive => Some(LiveRecord)
    @conversation.OpenSeekArchived => Some(ArchivedRecord)
    _ => None
  }
  // The row carries the store its record lives in; a delete that could not
  // name one would address every same-id record at once.
  guard @interop.ChannelId::from_uri_authority(id.channel()) is Some(channel) &&
    record is Some(record) &&
    id.root() is Some(root) &&
    @resource.of_path(channel, root) is Some(workspace) else {
    return HostActionFailed(
      "Sidebar delete has no route for \{Repr(id.source())}@\{id.channel()}",
    )
  }
  DeleteSession(channel, { session: id.conversation(), workspace, }, record)
}

///|
fn SidebarDispatcher::project_new(
  self : SidebarDispatcher,
  id : @project.Id,
) -> @cmd.Cmd {
  match id.source() {
    "openseek.projects" => {
      guard @interop.ChannelId::from_uri_authority(id.channel())
        is Some(channel) else {
        return self.unroutable("new chat", "channel \{id.channel()}")
      }
      // A click racing the project's detach loses its registry entry; that is
      // a dead row on its way out, not a wiring defect.
      guard @resource.of_path(channel, id.root()) is Some(project) else {
        return @cmd.none
      }
      self.emit(NewChatIn(channel, Some(project)))
    }
    "cloud.projects" => self.emit(NewCloudProjectChat(id.channel(), id.root()))
    source => self.unroutable("new chat", "\{source}@\{id.channel()}")
  }
}

///|
fn SidebarDispatcher::project_import(
  self : SidebarDispatcher,
  id : @project.Id,
) -> @cmd.Cmd {
  guard @interop.ChannelId::from_uri_authority(id.channel()) is Some(channel) else {
    return self.unroutable("import", "channel \{id.channel()}")
  }
  guard @resource.of_path(channel, id.root()) is Some(project) else {
    return @cmd.none
  }
  self.emit(OpenSessionImport(channel, project))
}

///|
fn SidebarDispatcher::project_settings(
  self : SidebarDispatcher,
  id : @project.Id,
) -> @cmd.Cmd {
  guard @interop.ChannelId::from_uri_authority(id.channel()) is Some(channel) else {
    return self.unroutable("settings", "channel \{id.channel()}")
  }
  guard @resource.of_path(channel, id.root()) is Some(project) else {
    return @cmd.none
  }
  self.emit(OpenWorkspaceSettings(channel, project))
}

///|
fn SidebarDispatcher::project_detach(
  self : SidebarDispatcher,
  id : @project.Id,
) -> @cmd.Cmd {
  guard @interop.ChannelId::from_uri_authority(id.channel()) is Some(channel) else {
    return self.unroutable("detach", "channel \{id.channel()}")
  }
  guard @resource.of_path(channel, id.root()) is Some(project) else {
    return @cmd.none
  }
  self.emit(RemoveProject(channel, project))
}

///|
fn SidebarDispatcher::project_reorder(
  self : SidebarDispatcher,
  dragged : @project.Id,
  target : @project.Id,
  placement : @project.DropPlacement,
) -> @cmd.Cmd {
  guard dragged.channel() == target.channel() else { return @cmd.none }
  guard @interop.ChannelId::from_uri_authority(dragged.channel())
    is Some(channel) else {
    return self.unroutable("reorder", "channel \{dragged.channel()}")
  }
  guard @resource.of_path(channel, dragged.root()) is Some(dragged_uri) &&
    @resource.of_path(channel, target.root()) is Some(target_uri) else {
    return @cmd.none
  }
  self.emit(ReorderProject(channel, dragged_uri, target_uri, placement))
}

///|
fn SidebarDispatcher::section_action(
  self : SidebarDispatcher,
  intent : @section.Intent,
) -> @cmd.Cmd {
  self.emit(
    match intent {
      UnifiedNewConversation => NewChatRequested
      NewWorkConversation => NewChat
      NewCloudConversation => CloudAction(@cloud.Create)
      ImportGithubRepository => GithubImport(Show)
      ImportCloudConversation => OpenCloudImport
      RefreshCloudConversations => CloudAction(@cloud.Refresh)
    },
  )
}

///|
fn SidebarDispatcher::actions(
  self : SidebarDispatcher,
  on_ssh_details~ : (String) -> @cmd.Cmd = _ => @cmd.none,
) -> @sidebar.Actions {
  let conversation : @conversation.Actions = {
    open: id => self.conversation_open(id),
    pin: (id, pinned) => self.emit(ConversationPinToggled(id.key(), pinned)),
    archive: id => self.conversation_archive(id),
    restore: id => self.conversation_restore(id),
    delete: id => self.conversation_delete(id),
    rename: (id, label, scope) => {
      self.emit(ConversationRenameRequested(id~, label~, scope~))
    },
    rename_edit: (id, edit) => self.emit(ConversationRenameEdited(id~, edit~)),
  }
  let project : @project.Actions = {
    new_conversation: id => self.project_new(id),
    rename_cloud: id => self.emit(EditCloudProjectName(Some(id))),
    delete_cloud: id => self.emit(RequestCloudProjectDelete(id)),
    import_conversation: id => self.project_import(id),
    open_settings: id => self.project_settings(id),
    detach: id => self.project_detach(id),
    host_details: id => {
      match @interop.ChannelId::from_uri_authority(id.channel()) {
        Some(Remote(host)) => on_ssh_details(host)
        _ => @cmd.none
      }
    },
    reorder: (dragged, target, placement) => {
      self.project_reorder(dragged, target, placement)
    },
    set_folded: (id, folded) => self.emit(ProjectFoldToggled(id.key(), folded)),
    conversation,
  }
  let section : @section.Actions = {
    run: intent => self.section_action(intent),
    project,
    conversation,
  }
  {
    update: self.emit(SelfUpdate(ActionClicked)),
    search: @cmd.Emit(msg => self.emit(SessionSearch(msg))),
    open_schedules: self.emit(OpenSchedules),
    open_skills: self.emit(OpenSkills),
    open_settings: self.emit(OpenSetup),
    open_account: self.emit(OpenSettingsAt(General)),
    sign_in: self.emit(RemoteConnectClicked),
    cancel_sign_in: self.emit(RemoteCancelClicked),
    open_downloads: self.emit(OpenDownloads),
    section,
  }
}

///|
/// Wrap a `Val[Html]` in a monotonically versioned `@html.memo_by` thunk so
/// Rabbita's VDOM diff skips unchanged component subtrees in O(1) when an
/// ancestor view re-renders.
fn memo_html(
  next_version : Ref[Int32],
  view : @rabbita.Val[@html.Html],
) -> @rabbita.Val[@html.Html] {
  view.view(html => {
    next_version.val += 1
    let version = next_version.val
    @html.memo_by(html, html => html, by=_ => version)
  })
}

///|
#warnings("-alert_unstable")
fn main {
  @mobile_shell.start()
  if @mobile_shell.owns(Appearance) {
    Theme::System.publish_appearance(host_prefers_dark(false))
  }
  // Every host serves the frontend's resources under /assets/, optionally
  // prefixed by Cloud Web's same-origin release base.
  @editor_viewer.set_mermaid_module_url(
    @interop.resolve_asset_url("/assets/mermaid/mermaid.esm.min.mjs"),
  )
  @diagrams.use_module(@interop.resolve_asset_url("/assets/diagrams.wasm"))
  // Proton installs the bridge synchronously when the page's JS context is
  // created, so this is a one-time read of the page's environment, not a
  // wait for something that may still arrive.
  let desktop = @interop.openseek_api() is Some(_)
  // This nonsecret marker comes from the loopback server on every document
  // route, including /cloud after a reload that no longer carries ?device=.
  let local_console = @dom.document()
    .query_selector("meta[name='seekmoon-local-console']")
    .to_option()
    is Some(_)
  // The shell sets its app token before loading any page, so this works for
  // both bundled and downloaded frontends, including after a reload.
  let navigator = @js.Value::cast_from(@dom.window().navigator())
  let user_agent = @interop.js_prop(navigator, "userAgent")
    .bind(value => (@js.Cast::into(value) : String?))
    .unwrap_or("")
  let android = user_agent.contains(" SeekMoonAndroid/")
  fn mobile_publisher(domain : @mobile_shell.Domain) -> ((Json) -> Unit)? {
    if @mobile_shell.owns(domain) {
      Some(data => @mobile_shell.state(domain, data))
    } else {
      None
    }
  }
  let native_page = mobile_publisher(Page).map(NativePageLifecycle::new)
  let native_workspaces = mobile_publisher(Workspaces)
  let native_skills = mobile_publisher(Skills)
  let native_header = mobile_publisher(ChatHeader)
  let native_jump = mobile_publisher(Transcript)
  let native_settings_navigation = @mobile_shell.owns(SettingsNavigation)
  let pending_panel_action : Ref[String?] = Ref(None)
  let native_composer = @mobile_shell.owns(Composer)
  let native_sidebar = @mobile_shell.owns(Sidebar)
  // The input device is independent of window width: a narrow desktop
  // window still supports accepting a prediction with Tab.
  let mobile = !desktop &&
    (android || user_agent.contains("Mobi") || user_agent.contains("Android"))
  @crash_page.install(on_show=() => {
    if native_page is Some(page) {
      page.show_crash()
    }
    @mobile_shell.retire()
  })
  let app = @rabbita.new(() => {
    // The native catalog and the web sidebar consume the same unfiltered project rows.
    let mut last_overview : (Model, SidebarHostOverview)? = None
    fn workspace_overview(model : Model) -> SidebarHostOverview {
      if last_overview is Some((previous, entries)) &&
        model.same_workspace_overview(previous) {
        last_overview = Some((model, entries))
        return entries
      }
      let projects = model.sidebar_host_overview()
      last_overview = Some((model, projects))
      projects
    }
    // The root routes editor events; the composer created below owns its draft.
    let login_draft = Ref(if desktop { None } else { feedback_login_draft() })
    let composer_reply : Ref[@cmd.Emit[@composer.QuoteReply]] = Ref(
      @cmd.Emit(_ => @cmd.none),
    )
    let composer_result : Ref[@cmd.Emit[@composer.CommandResult]] = Ref(
      @cmd.Emit(_ => @cmd.none),
    )
    let terminal_ctrl = @terminal.Controller()
    let quick_open_ctrl = @quick_open.Controller()
    let workspace = @mobile_shell.owns(WorkspacePanel)
    let inline = @mobile_shell.owns(InlineSurfaces)
    let (state, emit, inline_emit) = create_shell_state(
      // Init flows through `update` like any other message, as
      // `with_init(dispatch(Init))` did before the 0.13 migration.
      init=emit => {
        (
          initial_model(
            desktop~,
            local_console~,
            android~,
            mobile~,
            native_sidebar~,
            is_apple=@interop.browser_is_apple(),
          ),
          emit(Init),
        )
      },
      update=(model, msg, emit) => {
        // A native action can already be queued when recovery retires its owner.
        guard !@crash_page.is_showing() else { return (model, @cmd.none) }
        let (cmd, next) = match msg {
          ToggleSidebar if native_sidebar &&
            model.native_sidebar_opener() is Some(account) =>
            (
              @cmd.custom_cmd(_ => {
                @mobile_shell.event(Sidebar, {
                  "event": "open",
                  "account": account,
                  "scope": model.account_epoch.to_string(),
                })
                |> ignore
              }),
              model,
            )
          ComposerReply(reply) => ((composer_reply.val)(reply), model)
          TerminalCommand(command) =>
            (
              terminal_ctrl.dispatch(command, on_command_not_started=(
                shell,
                message,
              ) => emit(TerminalCommandNotStarted(shell~, message~))),
              model,
            )
          QuickOpenSync => (quick_open_ctrl.sync(), model)
          ComposerCommandResult(result) => {
            let result = match result {
              @composer.Ready(input, id, text) =>
                model
                .command_result_input(input.identity.owner)
                .map(input => @composer.Ready(input, id, text))
              @composer.Restore(input, text) =>
                model
                .command_result_input(input.identity.owner)
                .map(input => @composer.Restore(input, text))
              other => Some(other)
            }
            (
              result.map_or(@cmd.none, result => (composer_result.val)(result)),
              model,
            )
          }
          TranscriptArtifactContextRequested(slot~, snapshot) =>
            match model.artifact_quote_target(slot) {
              Some(target) => {
                let ChatComposer(identity) = target
                (
                  (composer_reply.val)({
                    identity,
                    content: @composer.Annotation({
                      ref_: @mention_context.InteractiveAnswer(snapshot),
                      range: None,
                    }),
                    images: [],
                    send: false,
                    accepted: @cmd.none,
                    declined: @cmd.none,
                  }),
                  model,
                )
              }
              None => (@cmd.none, model)
            }
          TranscriptPromptSelected(slot~, prompt~) =>
            match model.artifact_quote_target(slot) {
              Some(ChatComposer(identity)) =>
                (
                  (composer_reply.val)({
                    identity,
                    content: @composer.PromptTemplate(prompt),
                    images: [],
                    send: false,
                    accepted: @cmd.none,
                    declined: @cmd.none,
                  }),
                  model,
                )
              None => (@cmd.none, model)
            }
          PromptCardSelected(prompt) =>
            match model.composer_input().quote_target() {
              Some(identity) if model.quote_screen() is Some(ChatQuote) =>
                (
                  (composer_reply.val)({
                    identity,
                    content: @composer.PromptTemplate(prompt),
                    images: [],
                    send: false,
                    accepted: @cmd.none,
                    declined: @cmd.none,
                  }),
                  model,
                )
              _ => (@cmd.none, model)
            }
          _ => update(emit, msg, model)
        }
        if login_draft.val is Some((owner, draft, held)) && next.screen is Chat {
          let input = next.composer_input()
          if input.identity.owner.key() == owner {
            login_draft.val = None
            return (
              next,
              @cmd.batch([
                cmd,
                emit(
                  ComposerCommandResult(
                    @composer.RestoreFeedback(input, draft, held),
                  ),
                ),
              ]),
            )
          }
        }
        (next, cmd)
      },
      subscriptions=(model, emit) => {
        let subs : Array[@sub.Sub] = [
          viewport_subscription(model, emit),
          @sub.on_visibility_change(
            @cmd.Emit(hidden => {
              if !hidden {
                @mobile_shell.retry_states()
              }
              let polling = if model.is_desktop {
                @cmd.none
              } else {
                emit(PageVisibilityChanged(hidden~, at_ms=@interop.now_ms()))
              }
              if !hidden && @interop.viewport_width() is Some(width) {
                @cmd.batch([polling, emit(ViewportResized(width~))])
              } else {
                polling
              }
            }),
          ),
          // Application command chords use one capture subscription because they
          // must beat embedded editors, xterm, and browser defaults.
          app_shortcut_subscription(emit, model),
          language_subscription(emit),
          // Host event sources follow the device roster. Removing a device
          // therefore unloads its WebSocket immediately; advancing its retry
          // identity replaces only that device's connection.
          model.bridge_subscriptions(emit),
          model.session_search_subscriptions(emit),
          cloud_mcp_subscriptions(model, emit),
          @cloud.subscriptions(
            model.cloud,
            if model.screen is Chat {
              model.cloud_identity().map(owner => owner.session())
            } else {
              None
            },
            model.account.map(account => account.token),
            emit.map(message => CloudAction(message)),
          ),
        ]
        subs.append(back_layers(model, emit))
        // Click-away dismissal, one listener per menu and only while that menu
        // is open: a document-wide listener should not outlive what it serves.
        if model.git_details_open {
          subs.push(
            @dismiss.on_outside_click(
              "composer-git-dismiss",
              trigger=".composer-git-button",
              emit.map((_ : Unit) => CloseGitDetails),
            ),
          )
        }
        match model.select_menu {
          Some(TrayEnvironmentMenu(..) | TrayProjectMenu(..) | TrayBranchMenu) =>
            subs.push(
              @dismiss.on_outside_click(
                "session-tray-menu-dismiss",
                trigger=".session-tray-menu-slot",
                emit.map((_ : Unit) => CloseSelectMenu),
              ),
            )
          Some(_) =>
            subs.push(
              @dismiss.on_outside_click(
                "custom-select-dismiss",
                trigger=".custom-select-button",
                emit.map((_ : Unit) => CloseSelectMenu),
              ),
            )
          None => ()
        }
        if model.right_panel_menu_open {
          subs.push(
            @dismiss.on_outside_click(
              "right-panel-menu-dismiss",
              trigger=".tab-add",
              emit.map((_ : Unit) => CloseRightPanelMenu),
            ),
          )
        }
        if model.is_desktop {
          if model.fps_overlay_enabled {
            subs.push(fps_overlay_subscription())
          }
          subs.push(
            window_focus_subscription(
              emit.map(event => {
                WindowFocusChanged(event.focused, at_ms=event.at_ms)
              }),
            ),
          )
          subs.push(
            window_titlebar_subscription(
              model.display.theme.is_dark(model.system_dark),
              model.display.app_font_size,
              emit.map((_ : Unit) => Window(ToggleMaximized)),
            ),
          )
        }
        subs.push(
          rendered_external_link_subscription(
            include_viewer=model.is_desktop,
            emit.map(url => ExternalLinkClicked(url)),
          ),
        )
        if !model.is_desktop && model.navigation_initial is Some(path) {
          subs.push(
            @navigation_browser.listen(
              path,
              emit.map(snapshot => Navigation(Browser(snapshot))),
              opened=emit.map(path => NotificationLinkOpened(path)),
            ),
          )
        }
        subs.push(
          @sub.on_url_request(emit.map(request => Navigation(Link(request)))),
        )
        if model.file_panel.highlighted is Some(directory) {
          subs.push(
            @dismiss.on_outside_click(
              "breadcrumb-picker-dismiss",
              // Directory crumbs toggle the picker, and the picker itself
              // supports nested folder navigation. Every other click closes
              // it without consuming the action under the pointer.
              trigger=".crumb-directory, .breadcrumb-picker",
              emit.map((_ : Unit) => FileEditor(HighlightCleared(directory))),
            ),
          )
        }
        // The changed-file inventory has no push channel for index-only
        // operations, so it keeps a low-rate fallback refresh. Its lifetime is
        // declared from the panel's own state instead of being chained from
        // each reply, which is what stops a hidden explorer or a switched
        // conversation from leaving an orphaned timer behind.
        subs.push(
          @fileeditor.subscriptions(
            model.file_panel,
            file_ctx(model),
            emit.map(msg => FileEditor(msg)),
            viewer_visible=!workspace || model.file_panel_visible(),
          ),
        )
        if @mobile_shell.owns(Presentation) && !inline {
          subs.push(model.mobile_presentation_subscription())
        }
        if @mobile_shell.owns(ChatBanner) {
          subs.push(
            model.surface_subscription(
              emit,
              "native-chat-banner",
              @mobile_shell.chat_banner,
              Model::native_chat_banner,
            ),
          )
        }
        if @mobile_shell.owns(Overview) && model.overview_open {
          subs.push(
            model.surface_subscription(
              emit,
              "native-overview",
              @mobile_shell.overview,
              Model::native_overview,
            ),
          )
        }
        if @mobile_shell.owns(DocumentToolbar) && model.file_panel_visible() {
          subs.push(
            model.surface_subscription(
              emit,
              "native-document-toolbar",
              @mobile_shell.document_toolbar,
              Model::native_document_toolbar,
            ),
          )
        }
        if workspace && model.file_panel_visible() {
          subs.push(
            model.surface_subscription(
              emit,
              "native-workspace-panel",
              @mobile_shell.workspace_panel,
              Model::native_workspace_panel,
            ),
          )
        }
        if @mobile_shell.owns(CloudHistory) || @mobile_shell.owns(Account) {
          subs.push(native_cloud_history_subscription(model, emit))
        }
        if @mobile_shell.owns(NativePush) {
          subs.push(native_push_subscription(model, emit))
        }
        if native_sidebar {
          subs.push(native_sidebar_subscription(model, emit))
        }
        if native_header is Some(publish) &&
          model.native_chat_header() is Some(header) {
          subs.push(header.subscription(emit, publish))
        }
        if @mobile_shell.owns(Questions) &&
          model.conversation_question(model.chat_column()) is Some(page) {
          subs.push(NativePanel::Question(page).subscription(emit, Ref(None)))
        }
        if @mobile_shell.owns(Notifications) &&
          model.native_notifications() is Some(page) {
          subs.push(NativePanel::Toasts(page).subscription(emit, Ref(None)))
        }
        if model.native_tool_page() is Some(page) {
          subs.push(
            NativePanel::Tool(page).subscription(emit, pending_panel_action),
          )
        }
        if native_settings_navigation &&
          model.native_settings_navigation() is Some(page) {
          if model.native_settings_form() is Some(form) {
            subs.push(form.subscription(emit, pending_panel_action))
          }
          subs.push(
            NativePanel::Navigation(page).subscription(
              emit, pending_panel_action,
            ),
          )
        }
        if native_skills is Some(publish) &&
          model.native_skills_toolbar() is Some(page) {
          subs.push(
            page.subscription(
              (owner, id, finish) => {
                let presentation = @mobile_shell.presentation_id()
                emit(
                  MobileAction(
                    model => {
                      presentation == @mobile_shell.presentation_id() &&
                      @mobile_shell.allows(Skills) &&
                      model.native_skills_toolbar() is Some(page) &&
                      page.same_presentation(owner) &&
                      page.action(id) is Some(_)
                    },
                    InvokeSkillsToolbar(owner, id),
                    finish,
                  ),
                )
              },
              publish,
            ),
          )
        }
        if native_workspaces is Some(publish) {
          subs.push(
            native_workspaces_subscription(
              model,
              workspace_overview(model),
              emit,
              publish,
            ),
          )
        }
        if model.wants_schedule_updates() {
          subs.push(@sub.every(2000, emit(SchedulePage(Poll))))
        }
        subs.push(@jobs.subscriptions(model.jobs, emit.map(msg => Jobs(msg))))
        @sub.batch(subs)
      },
    )
    let next_memo_version : Ref[Int32] = Ref(0)
    let memo = (view : @rabbita.Val[@html.Html]) => {
      memo_html(next_memo_version, view)
    }
    let right_panel_html = memo(
      @right_panel.component(
        state.map(model => model.locale),
        state.map(model => model.right_panel_input()),
        native_tabs=workspace,
        {
          dock: emit.map(msg => Dock(msg)),
          file_editor: emit.map(msg => FileEditor(msg)),
          browser_tab: emit(BrowserTabRequested),
          search: emit(ExplorerRequested(ExplorerSearch)),
          files: emit(ExplorerRequested(ExplorerFiles)),
          review: emit(ExplorerRequested(ExplorerChanges)),
          workflows: emit(WorkflowsRequested),
          jobs: emit(JobsRequested),
          github: emit(GithubRequested),
          github_events: emit.map(msg => Github(msg)),
          open_link: url => emit(ExternalLinkClicked(url)),
          job_events: emit.map(msg => Jobs(msg)),
          open_child: (owner, child) => {
            match owner {
              Cloud(..) => emit(OpenCloudTranscriptChild(owner, child))
              Host(_) => emit(OpenSessionHere(child))
            }
          },
          browser_annotation: emit.map(msg => Browser(Annotation(msg))),
          browser_input: emit.map(value => Browser(AddressEdited(value))),
          browser_submit: emit(Browser(NavigateSubmitted)),
          browser_back: emit(Browser(Back)),
          browser_forward: emit(Browser(Forward)),
          browser_reload: emit(Browser(Reload)),
          browser_open_external: emit(Browser(OpenExternal)),
          reveal_file: path => emit(RevealFile(path)),
          share_file: path => emit(ShareFile(path)),
          preview_file: path => emit(PreviewFile(path)),
          toggle_menu: emit(ToggleRightPanelMenu),
          toggle_expanded: emit(ToggleRightPanelExpanded),
          close_tabs: emit.map(selection => CloseDockTabs(selection)),
          tab_menu_changed: emit.map(open => DockTabMenuChanged(open)),
          close_menu: emit(CloseRightPanelMenu),
        },
      ),
    )
    let transcript_actions = (source : TranscriptSlot) => {
      let slot = source.key()
      (
        {
          open: emit.map(path => TranscriptLinkOpened(slot~, path~)),
          jump: emit.map(target => TranscriptLocationOpened(slot~, target)),
          open_session: emit.map(child => {
            match source {
              HostTranscript(channel~, ..) => OpenSession(channel, child)
              CloudTranscriptSlot(owner) =>
                OpenCloudTranscriptChild(owner, child)
            }
          }),
          fork: emit.map(through => ForkRequested(slot~, through~)),
          edit_user: emit.map(request => {
            let (sequence, draft) = request
            UserMessageEditRequested(slot~, sequence~, draft~)
          }),
          select_prompt: emit.map(prompt => {
            TranscriptPromptSelected(slot~, prompt~)
          }),
          show_review_changes: inline_emit.map(changes => {
            ShowReview(slot, changes)
          }),
          open_review_changes: emit.map(selection => {
            TranscriptReviewChangesOpened(slot~, selection~)
          }),
          artifact_context: emit.map(action => {
            match action {
              AttachState(snapshot) =>
                TranscriptArtifactContextRequested(slot~, snapshot)
              RequestFollowup(prompt~, title~, snapshot~) =>
                ArtifactFollowupRequested(slot~, prompt~, title~, snapshot~)
            }
          }),
          cloud_unauthorized: emit.map(access => CloudArtifactExpired(access)),
          // Bound to the slot at construction: by the time the report
          // arrives the model already shows the next conversation.
          departed: emit.map(scroll => TranscriptLeft(slot~, scroll~)),
          load_older: emit(TranscriptLoadOlder(slot)),
        } : @transcript_component.Actions)
    }
    // One transcript component per conversation on screen. Switching
    // conversations or leaving the Chat/Codex page disposes the component
    // with its scroll and overview state; returning creates a fresh one, so
    // the component never has to detect a switch from its own DOM.
    let transcript_html = memo(
      state
      .map(model => model.transcript_slot())
      .switch_by(
        slot => {
          match slot {
            None => @rabbita.Val::constant(@html.nothing)
            Some(slot) => {
              let input = state.map(model => model.transcript_input())
              @transcript_component.component(
                input,
                transcript_actions(slot),
                native_jump?,
              )
            }
          }
        },
        by=slot => {
          match slot {
            None => ""
            Some(slot) => slot.key()
          }
        },
      ),
    )
    let composer_input = state.map(model => {
      let input = model.composer_input()
      { ..input, prediction: if mobile { None } else { input.prediction }, }
    })
    let locale = state.map(model => model.locale)
    let focused = state.map(model => model.focused)
    let ssh = @ssh.create(
      desktop~,
      locale~,
      focused~,
      online_hosts=state.map(Model::ssh_online_hosts),
      local_ready_gen=state.map(Model::local_ready_generation),
      connection_request=state.map(Model::ssh_connection_request),
      on_event=event => {
        match event {
          Notification(channel~, notification~) =>
            bridge_notification(emit, channel, notification)
          other => emit(SshEvent(other))
        }
      },
    )
    let session_tray_html = state
      .map(model => model.session_tray_editable())
      .switch_by(
        editable => {
          if editable {
            state.view2(ssh.host_statuses(), (model, ssh_hosts) => {
              render_editable_session_tray(
                emit,
                model,
                ssh_hosts~,
                on_add_ssh=ssh.open_add(),
                on_select_ssh=id => ssh.select_host(id),
              )
            })
          } else {
            @rabbita.Val::constant(@html.nothing)
          }
        },
        by=editable => editable.to_string(),
      )
    let (composer_html, composer_quote, command_result) = @composer.component(
      state.map(model => model.locale),
      composer_input,
      emit.map(action => ComposerAction(action)),
      native_editor?=if native_composer {
        Some(state.map(model => model.native_editor_presentation()))
      } else {
        None
      },
      header=session_tray_html,
    )
    let composer_html = memo(composer_html)
    composer_reply.val = composer_quote
    composer_result.val = command_result
    let context_menu = memo(
      @action_menu.context_component(
        state.map(model => model.locale),
        state.map(model => model.context_menu_input()),
        {
          open_link: url => emit(ExternalLinkClicked(url)),
          open_external_link: url => open_external_link(emit, url),
          open_file: path => emit(OpenFile(path)),
          open_workspace_file: uri => emit(OpenWorkspaceFile(uri)),
          reveal_file: path => emit(RevealFile(path)),
          share_file: path => emit(ShareFile(path)),
          download_file: path => emit(DownloadFile(path)),
          preview_file: path => emit(PreviewFile(path)),
        },
      ),
    )
    // The floating reply for selected text is a shell overlay like the
    // context menu; they share one slot. It is bound to the composer under
    // the transcript on screen, so a reply opened over one conversation can
    // never be delivered to another.
    let quote_target = state
      .map(model => model.quote_screen())
      .map2(composer_input, (screen, chat) => {
        match screen {
          Some(ChatQuote) =>
            chat.quote_target().map(identity => ChatComposer(identity))
          None => None
        }
      })
    // Mount the PDF feedback with the same direct composer delivery as text
    // replies. The component owns the live draft, including unsent typing.
    let pdf_feedback_input = state
      .map(model => {
        (
          model.file_panel.pending_region_feedback(file_ctx(model)),
          model.file_panel.pdf_capture_batch,
        )
      })
      .map2(quote_target, (capture, target) => (capture.0, capture.1, target))
    let pdf_feedback = pdf_feedback_input.switch_by(
      slot => {
        guard slot is (Some(_), _, Some(_)) else {
          return @rabbita.Val::constant(@html.nothing)
        }
        let (mounted, _) = @rabbita.create_state_with_input(
          input=pdf_feedback_input,
          init=(_ : @cmd.Emit[(String, Bool)], _) => ((), @cmd.none),
          // Read the current target when handling a submit. Archive events can
          // change its identity while this screenshot and input stay mounted.
          update=(_, slot, reply, _) => {
            guard slot is (Some(draft), _, Some(target)) else {
              return ((), @cmd.none)
            }
            let preview = draft.preview
            let (comment, send) = reply
            let ChatComposer(identity) = target
            (
              (),
              composer_quote({
                identity,
                content: @composer.OfficeSelection(
                  preview.materialized_selection(comment),
                ),
                send,
                images: [{ name: preview.image_name(), url: preview.url(), }],
                accepted: emit(FileEditor(preview.dismissed())),
                declined: emit(FileEditor(preview.declined())),
              }),
            )
          },
          subscriptions=(_, slot, reply_emit) => {
            guard slot is (Some(draft), batch, Some(_)) else {
              return @sub.none
            }
            @fileeditor.region_feedback_subscription(
              emit.map(msg => FileEditor(msg)),
              draft,
              batch~,
              (comment, send) => reply_emit((comment, send)),
            )
          },
        )
        mounted.map(_ => @html.nothing)
      },
      by=slot => {
        match slot {
          (Some({ preview: p, .. }), _, Some(_)) => p.key()
          _ => "closed"
        }
      },
    )
    // Cloud selections use the same Office feedback surface and the existing
    // direct composer delivery, so pending typing keeps its single owner.
    let cloud_office_feedback_input = state
      .map(model => {
        (
          if model.screen is Chat && model.dock_owner() is @interop.Cloud(..) {
            model.file_panel.pending_office_selection(file_ctx(model))
          } else {
            None
          },
          model.file_panel.office_selection_comment.unwrap_or(""),
        )
      })
      .map2(quote_target, (selection, target) => {
        (selection.0, selection.1, target)
      })
    let cloud_office_feedback = cloud_office_feedback_input.switch_by(
      slot => {
        guard slot is (Some(_), _, Some(_)) else {
          return @rabbita.Val::constant(@html.nothing)
        }
        let (mounted, _) = @rabbita.create_state_with_input(
          input=cloud_office_feedback_input,
          init=(_ : @cmd.Emit[(String, Bool)], _) => ((), @cmd.none),
          update=(_, slot, reply, _) => {
            guard slot is (Some(preview), _, Some(target)) else {
              return ((), @cmd.none)
            }
            let ChatComposer(identity) = target
            let (comment, send) = reply
            guard preview.owner == identity.owner &&
              preview.materialized_selection(comment) is Some(materialized) else {
              return ((), @cmd.none)
            }
            (
              (),
              composer_quote({
                identity,
                content: @composer.OfficeSelection(materialized),
                images: [],
                send,
                accepted: emit(
                  FileEditor(@fileeditor.OfficeSelectionDismissed(preview)),
                ),
                declined: @cmd.none,
              }),
            )
          },
          subscriptions=(_, slot, reply_emit) => {
            guard slot is (Some(preview), comment, Some(_)) else {
              return @sub.none
            }
            @fileeditor.office_feedback_subscription(
              emit.map(message => FileEditor(message)),
              preview,
              comment,
              (text, send) => reply_emit((text, send)),
            )
          },
        )
        mounted.map(_ => @html.nothing)
      },
      by=slot => {
        match slot {
          (Some(preview), _, Some(_)) =>
            "\{preview.owner.key()}:\{preview.epoch}:\{preview.materialized}"
          _ => "closed"
        }
      },
    )
    let file_feedback = pdf_feedback.map2(cloud_office_feedback, (_, _) => {
      @html.nothing
    })
    if @mobile_shell.owns(TranscriptOnly) {
      return state.view6(
        transcript_html,
        right_panel_html,
        composer_html,
        context_menu,
        file_feedback,
        (model, transcript, files, composer, menu, feedback) => {
          @rui.theme(
            style=["display:contents"],
            @html.fragment([
              model.mobile_content_view(transcript, files, native_page),
              composer,
              menu,
              feedback,
            ]),
          )
        },
      )
    }
    let terminal_html = memo(
      if mobile || native_mobile_shell() {
        @rabbita.Val::constant(@html.nothing)
      } else {
        terminal_panel_view(controller=terminal_ctrl, locale, state, ssh, emit)
      },
    )
    let sidebar_html = memo(
      if native_sidebar {
        @rabbita.Val::constant(@html.nothing)
      } else {
        let sidebar_input = state
          .map(model => SidebarInputDeps(model))
          .map(deps => {
            deps.0.sidebar_component_input(overview=workspace_overview(deps.0))
          })
        @sidebar.component(
          sidebar_input,
          SidebarDispatcher::{ emit, }.actions(on_ssh_details=id => {
            ssh.open_details(id)
          }),
          auto_hide_scrollbar=desktop && @common.platform_is_win32(),
        )
      },
    )
    let quick_open_html = memo(
      @quick_open.component(
        controller=quick_open_ctrl,
        request=state.map(model => {
          model.quick_open.map(session => session.request)
        }),
        scope=state.map(Model::quick_open_scope),
        open_files=state.map(Model::live_editor_files),
        active_file=state.map(Model::active_workspace_file),
        locale=state.map(model => model.locale),
        on_accept=(seq, root, target) => {
          emit(QuickOpenAccepted(seq~, root~, target~))
        },
        on_dismiss=seq => emit(QuickOpenDismissed(seq~)),
        on_open_sub=close => {
          @dismiss.on_back("quick-open-back", level=TopLayer, _ => close)
        },
      ),
    )
    let page_find_html = memo(
      page_find_component(
        state.map(model => model.page_find),
        state.map(model => model.locale),
        emit(ClosePageFind),
      ),
    )
    let selection_actions_html = memo(
      file_feedback.map2(
        @action_menu.selection_component(
          state.map(model => model.locale),
          quote_target,
          reply => {
            let ChatComposer(identity) = reply.target
            composer_quote({
              identity,
              content: @composer.Text(
                quote=Some(reply.quote),
                comment=reply.comment,
              ),
              images: [],
              send: reply.send,
              accepted: reply.accepted,
              declined: reply.declined,
            })
          },
        ),
        (_, selection_actions) => selection_actions,
      ),
    )
    let workspace_settings_input = state.map(model => {
      model.workspace_settings_input()
    })
    let workspace_settings_html = memo(
      @workspace_settings.component(
        state.map(model => model.locale),
        workspace_settings_input,
        {
          dismiss: emit(CloseWorkspaceSettings),
          choose_default_mode: (channel, workspace, value) => {
            emit(WorkspaceDefaultModeChosen(channel, workspace, value))
          },
          choose_submodules: (channel, workspace, value) => {
            emit(WorkspaceSubmodulesChosen(channel, workspace, value))
          },
          choose_submodule_timeout: (channel, workspace, value) => {
            emit(WorkspaceSubmoduleTimeoutChosen(channel, workspace, value))
          },
        },
      ),
    )
    let ssh_overlay = memo(
      @ssh.overlay(ssh~, locale~, on_open_sub=close => {
        @dismiss.on_back("ssh-modal-back", level=TopLayer, _ => close)
      }),
    )
    let ssh_context_html = memo(@ssh.context_bar(ssh~, locale~, focused~))
    let ssh_onboarding_html = memo(
      @ssh.onboarding_status(
        ssh~,
        locale~,
        focused~,
        fallback=locale.map(l => shell_text(l, ConnectingDevice)),
      ),
    )
    let shell_overlays = quick_open_html.map4(
      selection_actions_html,
      ssh_context_html,
      ssh_onboarding_html,
      (quick_open, selection_actions, ssh_context, ssh_onboarding) => {
        (quick_open, selection_actions, ssh_context, ssh_onboarding)
      },
    )
    let shell = memo(
      state.view8(
        terminal_html,
        transcript_html,
        right_panel_html,
        composer_html,
        sidebar_html,
        shell_overlays,
        workspace_settings_html,
        (
          model,
          terminal_html,
          transcript_html,
          right_panel_html,
          composer_html,
          sidebar_html,
          shell_overlays,
          workspace_settings_html,
        ) => {
          view(
            emit,
            model,
            terminal_html,
            transcript_html,
            right_panel_html,
            composer_html,
            sidebar_html,
            shell_overlays,
            workspace_settings_html,
            native_page?,
            native_editor=native_composer,
          )
        },
      ),
    )
    let device = focused_device_value(state)
    let api = api_settings_value(state, device)
    let settings = memo(
      settings_dialog_view(state, device, api, locale, ssh, emit),
    )
    let skills = skills_dialog_views(
      state,
      locale,
      emit,
      native_toolbar=if native_skills is Some(_) {
        state.map(Model::native_toolbar_uncovered)
      } else {
        @rabbita.Val::constant(false)
      },
    )
    let skills = @rabbita.Val::map2(
      memo(skills.map(pair => pair.0)),
      memo(skills.map(pair => pair.1)),
      (list, detail) => (list, detail),
    )
    let schedules = memo(schedules_dialog_view(state, locale, emit))
    let shortcuts = memo(
      @keyboard_shortcuts.component(
        open=state.map(model => model.keyboard_shortcuts_open),
        locale~,
        is_apple=@interop.browser_is_apple(),
        is_desktop=desktop,
        on_close=emit(CloseKeyboardShortcuts),
        on_open_sub=close => {
          @dismiss.on_back("keyboard-shortcuts-back", level=TopLayer, _ => close)
        },
      ),
    )
    let api_setup = memo(
      state
      .map(model => model.api_setup.is_open() && !@mobile_shell.owns(ApiSetup))
      .switch_by(
        open => {
          if open {
            let provider_select = api_provider_select(
              api,
              emit,
              id="setup-api-provider-select",
            )
            api.view2(provider_select, (input, provider_select) => {
              api_setup_modal(emit, Some(input), provider_select)
            })
          } else {
            @rabbita.Val::constant(api_setup_modal(emit, None, @html.nothing))
          }
        },
        by=open => open.to_string(),
      ),
    )
    let project_picker_html = memo(
      @project_picker.component(
        locale~,
        emit=emit.map(msg => ProjectPicker(msg)),
        state=state.map(model => model.project_picker),
        on_open_sub=close => {
          @dismiss.on_back("project-picker-back", level=TopLayer, _ => close)
        },
      ),
    )
    let cloud_project_editor_html = memo(
      cloud_project_editor_modal(state, locale, emit),
    )
    let subagents = memo(
      if inline {
        @rabbita.Val::constant(@html.nothing)
      } else {
        cloud_subagents_modal(state, locale, emit)
      },
    )
    let delete_confirm_html = memo(delete_confirm_modal(state, locale, emit))
    let archive_confirm_html = memo(
      @composer.worktree_archive_dialog(
        locale~,
        id="chat-worktree-archive-dialog",
        prompt=state.map(model => {
          model.archive_confirm.map(confirm => @composer.WorktreeArchiveDialog::{
            refusal: confirm.refusal,
            conversation_noun: "chat",
          })
        }),
        on_cancel=emit(CancelArchiveDiscard),
        on_confirm=emit(ConfirmArchiveDiscard),
        on_open_sub=close => {
          @dismiss.on_back("worktree-archive-back", level=TopLayer, _ => close)
        },
      ),
    )
    let artifact_followup_html = memo(
      if inline {
        @rabbita.Val::constant(@html.nothing)
      } else {
        artifact_followup_modal(state, locale, emit)
      },
    )
    let restart_confirm_html = memo(
      @self_update.confirm_restart_modal(
        state=state.map(model => model.self_update),
        locale~,
        dispatch=emit.map(m => SelfUpdate(m)),
        on_open_sub=close => {
          @dismiss.on_back("update-restart-back", level=TopLayer, _ => close)
        },
      ),
    )
    let github_checkout_html = memo(
      if workspace {
        @rabbita.Val::constant(@html.nothing)
      } else {
        @github.checkout_dialog(
          locale~,
          state=state.map(model => model.github),
          emit=emit.map(msg => Github(msg)),
          on_open_sub=close => {
            @dismiss.on_back("github-checkout-back", level=TopLayer, _ => close)
          },
        )
      },
    )
    let confirm_modals = delete_confirm_html.view5(
      archive_confirm_html,
      artifact_followup_html,
      restart_confirm_html,
      github_checkout_html,
      (
        delete_confirm,
        archive_confirm,
        artifact_followup,
        restart_confirm,
        github_checkout,
      ) => {
        @html.fragment([
          delete_confirm, archive_confirm, artifact_followup, restart_confirm, github_checkout,
        ])
      },
    )
    let overlays_tail = shortcuts.view5(
      page_find_html,
      project_picker_html,
      cloud_project_editor_html,
      confirm_modals,
      (
        shortcuts,
        page_find,
        project_picker,
        cloud_project_editor,
        confirm_modals,
      ) => {
        @html.fragment([
          shortcuts, page_find, project_picker, cloud_project_editor, confirm_modals,
        ])
      },
    )
    shell.view9(
      context_menu,
      subagents,
      settings,
      skills,
      schedules,
      api_setup,
      overlays_tail,
      ssh_overlay,
      (
        shell,
        menu,
        subagents,
        settings,
        skills,
        schedules,
        api_setup,
        overlays_tail,
        ssh_overlay,
      ) => {
        let (skills, detail) = skills
        @rui.theme(
          style=["display:contents"],
          @html.fragment([
            shell, menu, subagents, settings, skills, detail, schedules, api_setup,
            overlays_tail, ssh_overlay,
          ]),
        )
      },
    )
  })
  app.mount("app")
  for id in ["boot-splash", "boot-splash-style"] {
    if @dom.document().get_element_by_id(id).to_option() is Some(node) {
      let _ : @js.Value = @js.Value::cast_from(node).apply_with_string(
        "remove",
        ([] : FixedArray[@js.Value]),
      )
    }
  }
}
