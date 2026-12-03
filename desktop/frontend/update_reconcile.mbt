///|
/// Whether a full-screen surface is drawn over the window. Every overlay
/// `view.mbt` appends after the shell (see its trailing `children.push`
/// block) belongs here: native views z-order above all HTML, so an overlay
/// this predicate forgets renders with the browser pane punched through it,
/// swallowing the clicks that land there.
fn covering_overlay(model : Model) -> Bool {
  (model.narrow && model.sidebar.drawer_open) ||
  model.management_dialog is Some(_) ||
  model.project_picker is Some(_) ||
  model.ssh_ui.editor_open ||
  model.ssh_ui.details is Some(_) ||
  model.cloud_subagents is Some(_) ||
  model.artifact_followup is Some(_) ||
  model.export_dialog.is_open() ||
  model.file_share_dialog.is_open() ||
  model.session_import_dialog.is_open() ||
  model.workspace_settings_dialog is Some(_) ||
  model.archive_confirm is Some(_) ||
  model.delete_confirm is Open(_) ||
  model.quick_open.is_open() ||
  model.api_setup.is_open() ||
  model.self_update.confirming_restart() ||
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
fn browser_geometry(model : Model, desired : Int32) -> @browser_chrome.Geometry {
  {
    desired,
    sidebar_open: model.sidebar_open(),
    narrow: model.narrow,
    terminal_open: model.terminal.is_open(),
    right_panel_expanded: model.right_panel_expanded,
    tree_layout: model.display.tree_layout.wire(),
  }
}

///|
/// Reconcile the native view with the pane after every message. Hiding is
/// immediate; showing waits for a fresh pane measurement (the measured
/// rectangle comes back as `Browser(PaneMeasured)`, which sends the bounds
/// and then the visibility flip).
fn sync_browser_view(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  browser_chrome : @browser_chrome.State,
  desired : Int32?,
) -> (@cmd.Cmd, @browser_chrome.State) {
  let geometry = desired.map(id => browser_geometry(model, id))
  browser_chrome.sync(dispatch.map(m => Browser(m)), geometry)
}

///|
fn Msg::navigates_conversation(self : Msg, model : Model) -> Bool {
  match self {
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
priv enum NativeDialogOp {
  Show(String)
  Close(String)
}

///|
/// Compute the ordered native `<dialog>` transitions between `previous` and
/// `model`. All outgoing dialogs close before any incoming dialog opens so
/// browsers restore focus before capturing a replacement dialog's return-focus
/// target; nested dialogs close before `management-dialog` and open after it so
/// the top layer keeps them above their parent.
fn native_dialog_ops(previous : Model, model : Model) -> Array[NativeDialogOp] {
  let dialogs : Array[(String, Bool, Bool)] = [
    (
      "management-dialog",
      previous.management_dialog is Some(_),
      model.management_dialog is Some(_),
    ),
    (
      "skill-detail-dialog",
      previous.skills_detail_dialog_open(),
      model.skills_detail_dialog_open(),
    ),
    (
      "remove-device-dialog",
      previous.console.device_removal is Confirming(_),
      model.console.device_removal is Confirming(_),
    ),
    (
      "delete-chat-dialog",
      previous.delete_confirm is Open(_),
      model.delete_confirm is Open(_),
    ),
    (
      "api-setup-dialog",
      previous.api_setup.is_open(),
      model.api_setup.is_open(),
    ),
    (
      CloudSubagentsDialog,
      previous.cloud_subagents is Some(_),
      model.cloud_subagents is Some(_),
    ),
    (
      "artifact-followup-dialog",
      previous.artifact_followup is Some(_),
      model.artifact_followup is Some(_),
    ),
    (
      "chat-worktree-archive-dialog",
      previous.archive_confirm is Some(_),
      model.archive_confirm is Some(_),
    ),
    (
      @self_update.RestartDialogId,
      previous.self_update.confirming_restart(),
      model.self_update.confirming_restart(),
    ),
  ]
  let ops : Array[NativeDialogOp] = []
  for dialog in dialogs.rev_iter() {
    let (id, was_open, is_open) = dialog
    if was_open && !is_open {
      ops.push(Close(id))
    }
  }
  for dialog in dialogs {
    let (id, was_open, is_open) = dialog
    if !was_open && is_open {
      ops.push(Show(id))
    }
  }
  ops
}

///|
/// Synchronize every root-owned native `<dialog>` element from the before/after
/// model diff so no handler can forget a `@dialog.show` or `@dialog.close`.
fn sync_native_dialogs(previous : Model, model : Model) -> @cmd.Cmd {
  let commands = native_dialog_ops(previous, model).map(op => {
    match op {
      Show(id) => @dialog.show(id)
      Close(id) => @dialog.close(id)
    }
  })
  @cmd.batch(commands)
}

///|
fn reconcile_cloud_history_view(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  let view : @protocol.CloudHistoryView = if model.minimal_transcript_effective() {
    Minimal
  } else {
    Detail
  }
  if model.cloud.history_view != view {
    let (cloud, refresh) = model.cloud.switch_history_view(
      view,
      model.cloud_identity().map(owner => owner.session()),
      model.chat_navigation_generation,
      model.account.map(account => account.token),
      dispatch.map(message => CloudAction(message)),
    )
    (refresh, { ..model, cloud, })
  } else {
    (@cmd.none, model)
  }
}

///|
/// Enforce navigation-visible dialog and approval invariants before navigation
/// observes the settled foreground surface.
fn reconcile_pre_navigation_invariants(
  model : Model,
  navigates~ : Bool,
) -> Model {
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
  let model = if navigates {
    { ..model, management_dialog: None, }
  } else {
    model
  }
  model.restore_message_approvals()
}

///|
/// Device availability and account/roster changes can alter the Skills input
/// without a picker action. Refresh that page when its target becomes usable,
/// or when its old target is no longer one of the account's libraries.
fn reconcile_skills_dialog(
  dispatch : @cmd.Emit[Msg],
  msg : Msg,
  previous : Model,
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard previous.management_dialog is Some(Skills) &&
    model.management_dialog is Some(Skills) &&
    !(msg is Skills(@skills.SelectLibrary(_))) else {
    return (@cmd.none, model)
  }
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
}

///|
/// Reconcile transient root-owned overlays, popovers, and context-bound UI
/// state after navigation has settled.
fn reconcile_transient_overlays(
  msg : Msg,
  previous : Model,
  model : Model,
) -> Model {
  let account_changed = previous.account.map(a => a.token) !=
    model.account.map(a => a.token)
  let model = if model.cloud_subagents is Some(page) &&
    (
      model.screen != Chat ||
      model.cloud_identity() != Some(page.owner) ||
      account_changed ||
      model.cloud.epoch != page.epoch
    ) {
    { ..model, cloud_subagents: None, }
  } else {
    model
  }
  let model = if account_changed ||
    (
      model.console.device_removal is Confirming(_) &&
      model.management_dialog is None
    ) {
    { ..model, console: { ..model.console, device_removal: Idle, }, }
  } else {
    model
  }
  let model = if model.artifact_followup is Some(followup) &&
    model.transcript_slot().map(slot => slot.key()) != Some(followup.slot) {
    { ..model, artifact_followup: None, }
  } else {
    model
  }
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
  let model = if model.select_menu is Some(ProjectMenu(..)) &&
    !model.can_choose_new_chat_project() {
    { ..model, select_menu: None, }
  } else {
    model
  }
  // On the narrow layout the sidebar is a full-screen drawer, so any
  // navigation that lands somewhere else — switching or creating a
  // conversation, opening Skills or Settings — closes it; centralizing the
  // rule here keeps every navigation handler drawer-agnostic. The Chat/Work
  // switch is the exception so the newly picked list stays visible.
  let model = if model.narrow &&
    model.sidebar.drawer_open &&
    !(msg is SidebarModeSelected(_)) &&
    (
      model.active_session != previous.active_session ||
      model.focused != previous.focused ||
      model.screen != previous.screen ||
      model.management_dialog != previous.management_dialog
    ) {
    model.with_drawer_closed()
  } else {
    model
  }
  // The composer's git popover belongs to the checkout that was on screen,
  // and is fenced on context switches or whenever no git chip remains visible.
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
  // The launcher menu belongs to one dock owner. Conversation changes are
  // already explicit root transitions, so close it here instead of observing a
  // rendered owner marker through the DOM.
  if model.right_panel_menu_open && model.dock_owner() != previous.dock_owner() {
    { ..model, right_panel_menu_open: false, }
  } else {
    model
  }
}

///|
/// Reconcile sidebar mode activation, persistence, and host session search.
fn reconcile_sidebar_and_search(
  previous : Model,
  model : Model,
) -> (@cmd.Cmd, Model) {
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
  (sidebar_mode_cmd, model)
}

///|
/// Fence Quick Open against conversation and checkout-root changes.
fn reconcile_quick_open(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  let (quick_open_cmd, quick_open) = match model.quick_open_input() {
    Some(input) =>
      model.quick_open.reconcile(dispatch.map(msg => QuickOpen(msg)), input)
    // No checkout on screen is no owner to fence against — the palette has
    // nothing left to search, so it closes here for the same reason it does
    // when its conversation is replaced.
    None => model.quick_open.close()
  }
  (quick_open_cmd, { ..model, quick_open, })
}

///|
/// Reconcile pending previews, right-panel visibility, GitHub/Cloud Git
/// scopes, the file panel, and dock strip focus/visibility.
fn reconcile_right_panel_and_github(
  dispatch : @cmd.Emit[Msg],
  msg : Msg,
  previous : Model,
  model : Model,
) -> (@cmd.Cmd, Model) {
  let preview_generation = model.file_panel.file_link_generation
  let (preview_open_cmd, model) = model.open_pending_preview(dispatch)
  let preview_file_opened = model.file_panel.file_link_generation !=
    preview_generation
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
  let feedback_cmd = if previous.editor_feedback_enabled() !=
    model.editor_feedback_enabled() {
    @fileeditor.sync_feedback_permission(file_ctx(model))
  } else {
    @cmd.none
  }
  let dock_focus_cmd = if msg is Dock(TabClosed(_)) {
    focus_dock_after_render()
  } else {
    @cmd.none
  }
  let dock_visibility_cmd = sync_dock_visibility(
    model.dock_state().active != previous.dock_state().active ||
    model.dock_state().tabs != previous.dock_state().tabs ||
    model.dock_owner() != previous.dock_owner() ||
    panel_visibility_changed ||
    preview_file_opened ||
    msg.opens_file_before_panel_reconciliation(model) ||
    msg is Dock(TabActivated(_)),
  )
  (
    @cmd.batch([
      preview_open_cmd, panel_visibility_cmd, panel_cmd, feedback_cmd, cloud_git_cmd,
      github_cmd, dock_focus_cmd, dock_visibility_cmd,
    ]),
    model,
  )
}

///|
/// Reconcile overview attachments, terminal state, and background jobs watch.
fn reconcile_overview_terminal_jobs(
  dispatch : @cmd.Emit[Msg],
  previous : Model,
  model : Model,
) -> (@cmd.Cmd, Model) {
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
  let initial_focus = match model.pending_job_focus {
    Some((target_session, gen, job_id)) if owner is Some(Host(_, scope)) &&
      scope.session == target_session &&
      !gen.is_empty() => Some((gen, job_id))
    _ => None
  }
  let reconcile_starts_list = model.jobs.owner != owner ||
    model.jobs.watch != watch
  let (jobs_cmd, jobs) = @jobs.reconcile(
    dispatch.map(msg => Jobs(msg)),
    model.jobs,
    owner,
    watch,
    focus?=initial_focus,
  )
  let (focus_cmd, jobs, pending_job_focus) = match model.pending_job_focus {
    Some((target_session, gen, job_id)) if owner is Some(Host(_, scope)) &&
      scope.session == target_session =>
      if !gen.is_empty() {
        if reconcile_starts_list && initial_focus == Some((gen, job_id)) {
          // `request_list` already carries `selected: Some((gen, job_id))` so
          // jobs beyond the newest 100 return via `reply.selected` and `Listed`
          // starts `request_read` once the row lands.
          (@cmd.none, jobs, None)
        } else {
          let (cmd, focused) = @jobs.update(
            locale=model.locale,
            dispatch.map(msg => Jobs(msg)),
            Select(gen, job_id),
            { ..jobs, history_expanded: true, },
          )
          (cmd, focused, None)
        }
      } else {
        match jobs.jobs.iter().find_first(view => view.job.id == job_id) {
          Some(view) => {
            let (cmd, focused) = @jobs.update(
              locale=model.locale,
              dispatch.map(msg => Jobs(msg)),
              Select(view.job.generation, view.job.id),
              { ..jobs, history_expanded: true, },
            )
            (cmd, focused, None)
          }
          None => (@cmd.none, jobs, Some((target_session, gen, job_id)))
        }
      }
    other => (@cmd.none, jobs, other)
  }
  (
    @cmd.batch([overview_cmd, terminal_cmd, jobs_cmd, focus_cmd]),
    { ..model, jobs, pending_job_focus, },
  )
}

///|
/// Reconcile browser preview file reloads, annotation overlays, and native
/// browser view bounds/visibility.
fn reconcile_browser_and_preview(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  let (preview, reloads) = model.preview.take_file_reloads()
  let model = { ..model, preview, }
  let preview_cmd = @cmd.batch(
    reloads.filter_map(id => {
      @preview.page(preview, id)
      .bind(page => page.url)
      .map(url => {
        @browser_chrome.reload_page(
          on_error=dispatch.map(message => {
            Preview(@preview.ReloadFailed(id~, url~, message~))
          }),
          id~,
        )
      })
    }),
  )
  let desired = desired_browser_view(model)
  let (annotation_cmd, browser_chrome) = if model.browser_chrome.annotation()
    is Idle {
    (@cmd.none, model.browser_chrome)
  } else {
    model.browser_chrome.reconcile_annotation(
      owner=model.dock_owner(),
      codex=model.screen is Codex,
      desired?,
    )
  }
  let (browser_cmd, browser_chrome) = sync_browser_view(
    dispatch, model, browser_chrome, desired,
  )
  let model = if physical_equal(browser_chrome, model.browser_chrome) {
    model
  } else {
    { ..model, browser_chrome, }
  }
  (@cmd.batch([browser_cmd, preview_cmd, annotation_cmd]), model)
}

///|
/// Post-`update_msg` reconciliation pipeline. Enforces root transient UI
/// invariants, synchronizes native `<dialog>` elements, and reconciles every
/// subsystem against the settled model.
fn reconcile_update(
  dispatch : @cmd.Emit[Msg],
  msg : Msg,
  previous : Model,
  model : Model,
  navigates~ : Bool,
) -> (@cmd.Cmd, Model) {
  let (history_view_cmd, model) = reconcile_cloud_history_view(dispatch, model)
  let model = reconcile_pre_navigation_invariants(model, navigates~)
  let (navigation_cmd, model) = reconcile_navigation(
    dispatch, msg, previous, model,
  )
  let (skills_cmd, model) = reconcile_skills_dialog(
    dispatch, msg, previous, model,
  )
  let (preferences_cmd, model) = sync_account_preferences(
    dispatch, previous, model,
  )
  let model = reconcile_transient_overlays(msg, previous, model)
  let dialogs_cmd = sync_native_dialogs(previous, model)
  let notification_badge_cmd = notification_badge_command(
    previous,
    model,
    msg is Init,
  )
  let (sidebar_cmd, model) = reconcile_sidebar_and_search(previous, model)
  let (quick_open_cmd, model) = reconcile_quick_open(dispatch, model)
  let (right_panel_cmd, model) = reconcile_right_panel_and_github(
    dispatch, msg, previous, model,
  )
  let (overview_terminal_jobs_cmd, model) = reconcile_overview_terminal_jobs(
    dispatch, previous, model,
  )
  let (browser_preview_cmd, model) = reconcile_browser_and_preview(
    dispatch, model,
  )
  (
    @cmd.batch([
      history_view_cmd, navigation_cmd, skills_cmd, dialogs_cmd, preferences_cmd,
      notification_badge_cmd, sidebar_cmd, quick_open_cmd, right_panel_cmd, overview_terminal_jobs_cmd,
      browser_preview_cmd,
    ]),
    model,
  )
}
