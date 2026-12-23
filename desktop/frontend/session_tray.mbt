// Three side-by-side upward-opening cascading menus inside `.composer` on an
// unsent New Session draft (`Environment ▾` | `Project ▾` | `Worktree · Branch ▾`).
// Active/historical conversations mount `@html.nothing` in this slot.

///|
priv enum SessionTrayMsg {
  ToggleEnvironmentMenu
  SetEnvironmentSshOpen(Bool)
  ScheduleCloseEnvironmentSsh
  CloseEnvironmentSshIfSeq(Int32)
  KeepEnvironmentSshOpen
  ChooseLocalEnvironment
  ChooseCloudEnvironment
  ChooseSshEnvironment(String)
  AddSshHost
  ToggleProjectMenu
  SetProjectQuery(String)
  SetProjectGithubOpen(Bool)
  ToggleGithubOwnerMenu
  ChooseGithubOwner(String)
  ScheduleCloseProjectGithub
  CloseProjectGithubIfSeq(Int32)
  KeepProjectGithubOpen
  ChooseHostProject(@interop.ChannelId, @common.Uri)
  ChooseNoProject
  ChooseGithubRepo(@github_types.Repository)
  ImportCloudConversation
  NewProject(@interop.ChannelId)
  ToggleBranchMenu
  ChooseWorktreeMode(Bool)
  ChooseGithubBranch(String)
  CloseInnerSubmenu
}

///|
fn tray_text(
  locale : @i18n.Locale,
  en : String,
  zh : String,
  tw : String,
  ja : String,
  es : String,
) -> String {
  match locale {
    English => en
    SimplifiedChinese => zh
    TraditionalChinese => tw
    Japanese => ja
    Spanish => es
  }
}

///|
fn Model::with_composer_draft_moved(
  self : Model,
  from : @interop.ConversationIdentity?,
  to : @interop.ConversationIdentity,
) -> Model {
  guard from is Some(source) && source != to else { return self }
  let changes = self.composer_entry_changes.copy()
  changes.push(@composer.Retire(to))
  changes.push(@composer.Move(from=source, to~))
  { ..self, composer_entry_changes: changes, }
}

///|
// language = javascript
extern "js" fn position_session_tray_surfaces() -> Unit =
  #|() => {
  #|  if (typeof window === "undefined" || typeof document === "undefined") return;
  #|  const state = window.__openseekSessionTrayAutoUpdate || (window.__openseekSessionTrayAutoUpdate = {
  #|    ro: null,
  #|    observed: [],
  #|    rafId: 0,
  #|    boundGlobal: false,
  #|  });
  #|  const disconnectObserver = () => {
  #|    if (state.ro) state.ro.disconnect();
  #|    state.observed = [];
  #|  };
  #|  const run = () => {
  #|    state.rafId = 0;
  #|    const popover = document.querySelector(".session-tray-popover");
  #|    if (!popover || !popover.isConnected) {
  #|      disconnectObserver();
  #|      return;
  #|    }
  #|    const slot = popover.closest(".session-tray-menu-slot");
  #|    const bar = popover.closest(".session-tray-bar");
  #|    const appMain = popover.closest("main");
  #|    const primary = popover.querySelector(":scope > .session-tray-pane:not(.session-tray-subpane)");
  #|    if (!slot || !primary) {
  #|      disconnectObserver();
  #|      return;
  #|    }
  #|    const root = document.documentElement;
  #|    const vw = (root && root.clientWidth) || window.innerWidth || 0;
  #|    const vh = (root && root.clientHeight) || window.innerHeight || 0;
  #|    if (vw <= 0 || vh <= 0) return;
  #|    const pad = 12;
  #|    const topSafe = 44;
  #|    const slotRect = slot.getBoundingClientRect();
  #|    const availableAbove = Math.max(150, Math.floor(slotRect.top - topSafe - 8));
  #|    primary.style.maxHeight = `${Math.min(432, availableAbove)}px`;
  #|    const primaryWidth = primary.offsetWidth || primary.getBoundingClientRect().width;
  #|    const maxPrimaryLeft = Math.max(pad, vw - pad - primaryWidth);
  #|    const targetPrimaryLeft = Math.min(Math.max(slotRect.left, pad), maxPrimaryLeft);
  #|    popover.style.left = `${Math.round(targetPrimaryLeft - slotRect.left)}px`;
  #|    popover.style.right = "auto";
  #|    const subpane = popover.querySelector(":scope > .session-tray-subpane");
  #|    if (typeof ResizeObserver === "function") {
  #|      if (!state.ro) {
  #|        state.ro = new ResizeObserver(() => {
  #|          if (!state.rafId) state.rafId = window.requestAnimationFrame(run);
  #|        });
  #|      }
  #|      const nextTargets = [primary, subpane, bar, appMain, root].filter(Boolean);
  #|      const changed =
  #|        nextTargets.length !== state.observed.length ||
  #|        nextTargets.some((el, i) => el !== state.observed[i]);
  #|      if (changed) {
  #|        state.ro.disconnect();
  #|        for (const el of nextTargets) state.ro.observe(el);
  #|        state.observed = nextTargets;
  #|      }
  #|    }
  #|    if (!subpane) return;
  #|    const maxSubAvailHeight = Math.max(150, Math.floor(vh - topSafe - pad));
  #|    subpane.style.maxHeight = `${Math.min(432, maxSubAvailHeight)}px`;
  #|    const popoverRect = popover.getBoundingClientRect();
  #|    const primaryRect = primary.getBoundingClientRect();
  #|    const activeRow = primary.querySelector(".session-tray-option.active-sub");
  #|    const anchorRect = activeRow ? activeRow.getBoundingClientRect() : primaryRect;
  #|    const subWidth = subpane.offsetWidth || subpane.getBoundingClientRect().width;
  #|    const subHeight = subpane.offsetHeight || subpane.getBoundingClientRect().height;
  #|    const idealLeft = primaryRect.right + 4;
  #|    const maxSubLeft = Math.max(pad, vw - pad - subWidth);
  #|    const targetSubLeft = Math.min(Math.max(idealLeft, pad), maxSubLeft);
  #|    const overlapping = targetSubLeft < primaryRect.right - 1;
  #|    subpane.toggleAttribute("data-overlapping", overlapping);
  #|    const bottomLimit = Math.min(vh - pad, Math.max(topSafe + subHeight, primaryRect.bottom + 28));
  #|    let idealTop = anchorRect.top - 6;
  #|    if (overlapping && anchorRect.bottom + subHeight <= bottomLimit + 12) {
  #|      idealTop = anchorRect.bottom - 2;
  #|    }
  #|    const maxSubTop = Math.max(topSafe, bottomLimit - subHeight);
  #|    const targetSubTop = Math.min(Math.max(idealTop, topSafe), maxSubTop);
  #|    subpane.style.left = `${Math.round(targetSubLeft - popoverRect.left)}px`;
  #|    subpane.style.top = `${Math.round(targetSubTop - popoverRect.top)}px`;
  #|    subpane.style.bottom = "auto";
  #|    const ownerMenu = subpane.querySelector(".session-tray-owner-menu");
  #|    const ownerBtn = subpane.querySelector(".session-tray-owner-picker");
  #|    if (ownerMenu && ownerBtn) {
  #|      const btnRect = ownerBtn.getBoundingClientRect();
  #|      const availOwner = Math.max(96, Math.floor(vh - btnRect.bottom - 16));
  #|      ownerMenu.style.maxHeight = `${Math.min(208, availOwner)}px`;
  #|    }
  #|  };
  #|  if (!state.boundGlobal) {
  #|    state.boundGlobal = true;
  #|    const schedule = () => {
  #|      if (!document.querySelector(".session-tray-popover")) {
  #|        disconnectObserver();
  #|        return;
  #|      }
  #|      if (!state.rafId) state.rafId = window.requestAnimationFrame(run);
  #|    };
  #|    window.addEventListener("resize", schedule, { passive: true });
  #|    window.addEventListener("scroll", schedule, { capture: true, passive: true });
  #|    if (window.visualViewport) {
  #|      window.visualViewport.addEventListener("resize", schedule, { passive: true });
  #|      window.visualViewport.addEventListener("scroll", schedule, { passive: true });
  #|    }
  #|  }
  #|  window.__openseekPositionSessionTray = run;
  #|  run();
  #|}

///|
fn position_session_tray_cmd() -> @cmd.Cmd {
  @cmd.custom_cmd(kind=AfterRender, _ => position_session_tray_surfaces())
}

///|
// language = javascript
extern "js" fn scroll_selected_tray_options() -> Unit =
  #|() => {
  #|  if (typeof requestAnimationFrame !== "function") return;
  #|  requestAnimationFrame(() => {
  #|    for (const el of document.querySelectorAll(".session-tray-scroll-list .session-tray-option.selected")) {
  #|      const list = el.closest(".session-tray-scroll-list");
  #|      if (!list) continue;
  #|      const listRect = list.getBoundingClientRect();
  #|      const elRect = el.getBoundingClientRect();
  #|      if (elRect.top < listRect.top + 4) {
  #|        list.scrollTop -= listRect.top + 4 - elRect.top;
  #|      } else if (elRect.bottom > listRect.bottom - 4) {
  #|        list.scrollTop += elRect.bottom - (listRect.bottom - 4);
  #|      }
  #|    }
  #|  });
  #|}

///|
fn sync_session_tray_overlay_cmd() -> @cmd.Cmd {
  @cmd.batch([
    position_session_tray_cmd(),
    @cmd.custom_cmd(_ => scroll_selected_tray_options()),
  ])
}

///|
/// Native iOS and Android shells own their own drawer and composer surfaces, so
/// the Web New Session 3-menu tray stays disabled inside native mobile shells.
fn native_mobile_shell() -> Bool {
  @mobile_shell.owns(Sidebar) || @mobile_shell.owns(Composer)
}

///|
/// Whether the composer should display the New Session 3-menu launcher row.
fn Model::session_tray_editable(self : Model) -> Bool {
  if native_mobile_shell() {
    return false
  }
  if self.cloud_draft_identity() is Some(_) {
    return !self.cloud.creating_session()
  }
  if self.cloud_new_session_pending {
    return true
  }
  if self.cloud_selected() {
    // On desktop (with a local host), unsigned-in Cloud stays on the New
    // Session page; standalone web without a host keeps the public Cloud gate.
    return self.cloud_identity() is None && self.has_host()
  }
  if self.conversation_load_failure is Some(_) ||
    !self.selected_conversation_loaded() {
    return false
  }
  if self.composing_new_chat() {
    return true
  }
  self.bridge_state() is Connected &&
  self.active_conversation() is None &&
  self.selected_conversation is None
}

///|
/// Ensure `model.github_import` has an initialized `GithubPicker` and starts
/// fetching repositories when signed in to Cloud.
fn ensure_github_picker_loaded(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard !model.is_domestic_web() && model.cloud_account() is Some(_) else {
    return (@cmd.none, model)
  }
  match model.github_import {
    None => {
      let picker = GithubPicker::fresh()
      let (cmd, next) = picker.load(Repositories(1), dispatch, model)
      (
        @cmd.batch([cmd, dispatch(CloudConnectors(model.cloud.epoch, Refresh))]),
        next,
      )
    }
    Some(p) =>
      if !p.connected && !p.loading_repos && p.busy is None {
        let (cmd, next) = p.load(Repositories(1), dispatch, model)
        (
          @cmd.batch([
            cmd,
            dispatch(CloudConnectors(model.cloud.epoch, Refresh)),
          ]),
          next,
        )
      } else {
        (@cmd.none, model)
      }
  }
}

///|
fn switch_draft_to_cloud(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  destination? : @cloud.Destination,
) -> (@cmd.Cmd, Model) {
  let base = { ..model, select_menu: None, }
  if base.can_create_cloud_conversation() {
    let base = { ..base, cloud_new_session_pending: false, }
    let (route_cmd, routed) = if base.navigation.location is Some(location) &&
      !location.target.is_cloud() {
      enter_location(
        dispatch,
        base,
        { device: None, target: Cloud, },
        replace=false,
      )
    } else {
      (@cmd.none, base)
    }
    let action = match destination {
      Some(Independent) if routed.is_guest => @cloud.Create
      Some(target) => @cloud.SetDestination(target)
      None => @cloud.Create
    }
    let (command, next) = update_cloud(dispatch, action, routed)
    (@cmd.batch([route_cmd, command]), next)
  } else if base.navigation.location is Some(location) &&
    !location.target.is_cloud() {
    enter_location(
      dispatch,
      { ..base, cloud_new_session_pending: true, },
      { device: None, target: Cloud, },
      replace=false,
    )
  } else {
    (
      @cmd.none,
      {
        ..base,
        cloud_new_session_pending: true,
        selected_conversation: None,
        loading_conversation: None,
        screen: Chat,
        api_setup: base.api_setup.close(),
      },
    )
  }
}

///|
fn switch_draft_to_host_channel(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  channel : @interop.ChannelId,
  explicit_workspace? : @common.Uri,
) -> (@cmd.Cmd, Model) {
  let base = { ..model, select_menu: None, cloud_new_session_pending: false, }
  let (route_cmd, base) = if base.navigation.location is Some(location) &&
    location.target.is_cloud() {
    let device_param = match channel {
      Local => Some("host")
      Remote(id) => Some(id)
    }
    enter_location(
      dispatch,
      { ..base, selected_conversation: None, },
      { device: device_param, target: ChatNew, },
      replace=false,
    )
  } else {
    (@cmd.none, base)
  }
  let target_workspace = match explicit_workspace {
    Some(ws) => Some(ws)
    None =>
      match base.device_state(channel) {
        Some(dev) => dev.target_store()
        None =>
          if channel is Remote(host_id) {
            base.ssh_ui.hosts
            .iter()
            .find_first(h => h.id == host_id)
            .bind(h => h.projects.map(parse_ssh_projects).unwrap_or([]).get(0))
          } else {
            None
          }
      }
  }
  match target_workspace {
    Some(ws) => {
      let (chat_cmd, next) = update(
        dispatch,
        NewChatIn(channel, Some(ws)),
        base,
      )
      (@cmd.batch([route_cmd, chat_cmd]), next)
    }
    None => {
      if channel is Remote(host_id) &&
        base.is_desktop &&
        base.ssh_ui.hosts.any(h => h.id == host_id) &&
        !base.ssh_online(host_id) {
        let (chat_cmd, next) = update(dispatch, NewChatIn(channel, None), base)
        return (@cmd.batch([route_cmd, chat_cmd]), next)
      }
      let (focus_cmd, focused) = focus_channel(dispatch, base, channel)
      let next = {
        ..focused.request_new_navigation(),
        selected_conversation: None,
        loading_conversation: None,
        screen: Chat,
      }
      (@cmd.batch([route_cmd, focus_cmd]), next)
    }
  }
}

///|
fn start_independent_chat(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  if model.cloud_selected() || !model.work_available() {
    return switch_draft_to_cloud(dispatch, model, destination=Independent)
  }
  guard model.focused_device() is Some(dev) &&
    dev.conversation_workspace is Some(store) else {
    return (@cmd.none, model)
  }
  switch_draft_to_host_channel(
    dispatch,
    model,
    dev.channel,
    explicit_workspace=store,
  )
}

///|
fn update_session_tray(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  msg : SessionTrayMsg,
) -> (@cmd.Cmd, Model) {
  guard model.session_tray_editable() else {
    return (@cmd.none, { ..model, select_menu: None, })
  }
  match msg {
    ToggleEnvironmentMenu => {
      let ssh_default = !model.cloud_selected() && model.focused is Remote(_)
      let toggled = model.toggle_select_menu(
        TrayEnvironmentMenu(ssh_open=ssh_default, hover_seq=0),
      )
      (
        if toggled.select_menu is Some(TrayEnvironmentMenu(..)) {
          position_session_tray_cmd()
        } else {
          @cmd.none
        },
        toggled,
      )
    }
    SetEnvironmentSshOpen(ssh_open) =>
      if model.select_menu is Some(TrayEnvironmentMenu(hover_seq~, ..)) {
        (
          position_session_tray_cmd(),
          {
            ..model,
            select_menu: Some(
              TrayEnvironmentMenu(ssh_open~, hover_seq=hover_seq + 1),
            ),
          },
        )
      } else {
        (@cmd.none, model)
      }
    ScheduleCloseEnvironmentSsh =>
      if model.select_menu
        is Some(TrayEnvironmentMenu(ssh_open=true, hover_seq~)) {
        let next_seq = hover_seq + 1
        (
          @cmd.delay(
            dispatch(SessionTray(CloseEnvironmentSshIfSeq(next_seq))),
            150,
          ),
          {
            ..model,
            select_menu: Some(
              TrayEnvironmentMenu(ssh_open=true, hover_seq=next_seq),
            ),
          },
        )
      } else {
        (@cmd.none, model)
      }
    CloseEnvironmentSshIfSeq(seq) =>
      if model.select_menu
        is Some(TrayEnvironmentMenu(ssh_open=true, hover_seq~)) &&
        hover_seq == seq {
        (
          @cmd.none,
          {
            ..model,
            select_menu: Some(TrayEnvironmentMenu(ssh_open=false, hover_seq~)),
          },
        )
      } else {
        (@cmd.none, model)
      }
    KeepEnvironmentSshOpen =>
      if model.select_menu is Some(TrayEnvironmentMenu(ssh_open~, hover_seq~)) {
        (
          @cmd.none,
          {
            ..model,
            select_menu: Some(
              TrayEnvironmentMenu(ssh_open~, hover_seq=hover_seq + 1),
            ),
          },
        )
      } else {
        (@cmd.none, model)
      }
    ChooseLocalEnvironment =>
      if !model.cloud_selected() &&
        !model.cloud_new_session_pending &&
        model.focused is Local {
        (@cmd.none, { ..model, select_menu: None, })
      } else {
        switch_draft_to_host_channel(dispatch, model, Local)
      }
    ChooseCloudEnvironment =>
      if model.cloud_draft_identity() is Some(_) ||
        model.cloud_new_session_pending {
        (@cmd.none, { ..model, select_menu: None, })
      } else {
        switch_draft_to_cloud(dispatch, model)
      }
    ChooseSshEnvironment(host_id) => {
      let target : @interop.ChannelId = Remote(host_id)
      if !model.cloud_selected() &&
        !model.cloud_new_session_pending &&
        model.focused == target {
        (@cmd.none, { ..model, select_menu: None, })
      } else {
        switch_draft_to_host_channel(dispatch, model, target)
      }
    }
    AddSshHost => update(dispatch, Ssh(Open), { ..model, select_menu: None, })
    ToggleProjectMenu => {
      let github_default = !model.is_domestic_web() &&
        model.cloud_selected() &&
        model.cloud.draft_github_resource() is Some(_)
      let toggled = model.toggle_select_menu(
        TrayProjectMenu(
          query="",
          github_open=github_default,
          owner_open=false,
          hover_seq=0,
        ),
      )
      if toggled.select_menu is Some(TrayProjectMenu(github_open~, ..)) {
        let (load_cmd, next) = if github_open {
          ensure_github_picker_loaded(dispatch, toggled)
        } else {
          (@cmd.none, toggled)
        }
        (@cmd.batch([load_cmd, sync_session_tray_overlay_cmd()]), next)
      } else {
        (@cmd.none, toggled)
      }
    }
    SetProjectQuery(query) =>
      if model.select_menu
        is Some(TrayProjectMenu(github_open~, owner_open~, hover_seq~, ..)) {
        (
          position_session_tray_cmd(),
          {
            ..model,
            select_menu: Some(
              TrayProjectMenu(query~, github_open~, owner_open~, hover_seq~),
            ),
          },
        )
      } else {
        (@cmd.none, model)
      }
    SetProjectGithubOpen(github_open) => {
      let github_open = github_open && !model.is_domestic_web()
      if model.select_menu is Some(TrayProjectMenu(query~, hover_seq~, ..)) {
        let next = {
          ..model,
          select_menu: Some(
            TrayProjectMenu(
              query~,
              github_open~,
              owner_open=false,
              hover_seq=hover_seq + 1,
            ),
          ),
        }
        if github_open {
          let (load_cmd, loaded) = ensure_github_picker_loaded(dispatch, next)
          (@cmd.batch([load_cmd, sync_session_tray_overlay_cmd()]), loaded)
        } else {
          (position_session_tray_cmd(), next)
        }
      } else {
        (@cmd.none, model)
      }
    }
    ToggleGithubOwnerMenu =>
      if model.select_menu
        is Some(TrayProjectMenu(query~, github_open~, owner_open~, hover_seq~)) {
        (
          @cmd.none,
          {
            ..model,
            select_menu: Some(
              TrayProjectMenu(
                query~,
                github_open~,
                owner_open=!owner_open,
                hover_seq~,
              ),
            ),
          },
        )
      } else {
        (@cmd.none, model)
      }
    ChooseGithubOwner(owner) =>
      if model.select_menu
        is Some(TrayProjectMenu(query~, github_open~, hover_seq~, ..)) {
        let next = {
          ..model,
          select_menu: Some(
            TrayProjectMenu(query~, github_open~, owner_open=false, hover_seq~),
          ),
        }
        update(dispatch, GithubImport(Owner(owner)), next)
      } else {
        (@cmd.none, model)
      }
    ScheduleCloseProjectGithub =>
      if model.select_menu
        is Some(TrayProjectMenu(query~, github_open=true, hover_seq~, ..)) {
        let next_seq = hover_seq + 1
        (
          @cmd.delay(
            dispatch(SessionTray(CloseProjectGithubIfSeq(next_seq))),
            160,
          ),
          {
            ..model,
            select_menu: Some(
              TrayProjectMenu(
                query~,
                github_open=true,
                owner_open=false,
                hover_seq=next_seq,
              ),
            ),
          },
        )
      } else {
        (@cmd.none, model)
      }
    CloseProjectGithubIfSeq(seq) =>
      if model.select_menu
        is Some(TrayProjectMenu(query~, github_open=true, hover_seq~, ..)) &&
        hover_seq == seq {
        (
          @cmd.none,
          {
            ..model,
            select_menu: Some(
              TrayProjectMenu(
                query~,
                github_open=false,
                owner_open=false,
                hover_seq~,
              ),
            ),
          },
        )
      } else {
        (@cmd.none, model)
      }
    KeepProjectGithubOpen =>
      if model.select_menu
        is Some(TrayProjectMenu(query~, github_open~, owner_open~, hover_seq~)) {
        (
          @cmd.none,
          {
            ..model,
            select_menu: Some(
              TrayProjectMenu(
                query~,
                github_open~,
                owner_open~,
                hover_seq=hover_seq + 1,
              ),
            ),
          },
        )
      } else {
        (@cmd.none, model)
      }
    ChooseHostProject(channel, workspace) =>
      if !model.cloud_selected() &&
        !model.cloud_new_session_pending &&
        model.focused == channel &&
        model.active_conversation().bind(c => c.project()) == Some(workspace) {
        (@cmd.none, { ..model, select_menu: None, })
      } else {
        switch_draft_to_host_channel(
          dispatch,
          model,
          channel,
          explicit_workspace=workspace,
        )
      }
    ChooseNoProject => start_independent_chat(dispatch, model)
    ChooseGithubRepo(repo) => {
      let picker = model.github_import.unwrap_or_else(GithubPicker::fresh)
      let updated_picker = {
        ..picker,
        selected: Some(repo),
        branch: repo.default_branch,
        branches: [repo.default_branch],
        next_branch_page: None,
      }
      let (branch_cmd, with_picker) = updated_picker.load(
        Branches(repo, 1),
        dispatch,
        model,
      )
      let (cloud_cmd, switched) = switch_draft_to_cloud(
        dispatch,
        with_picker,
        destination=ImportGithub(repo.full_name, repo.default_branch),
      )
      (@cmd.batch([branch_cmd, cloud_cmd]), switched)
    }
    ImportCloudConversation =>
      update(dispatch, OpenCloudImport, { ..model, select_menu: None, })
    NewProject(channel) =>
      if model.is_desktop && channel is Remote(id) && !model.ssh_online(id) {
        update(dispatch, Ssh(Select(channel)), { ..model, select_menu: None, })
      } else {
        update(dispatch, PickProject(channel), { ..model, select_menu: None, })
      }
    ToggleBranchMenu => {
      let toggled = model.toggle_select_menu(TrayBranchMenu)
      guard toggled.select_menu is Some(TrayBranchMenu) else {
        return (@cmd.none, toggled)
      }
      let scroll_cmd = sync_session_tray_overlay_cmd()
      if toggled.cloud_selected() {
        if toggled.cloud.draft_github_resource() is Some((repo_name, branch)) {
          let needs_load = match toggled.github_import {
            Some(p) =>
              !(p.selected is Some(r) && r.full_name == repo_name) ||
              (p.branches.length() <= 1 && p.busy is None)
            None => true
          }
          if needs_load {
            let picker = toggled.github_import.unwrap_or_else(
              GithubPicker::fresh,
            )
            let repo_obj : @github_types.Repository = match
              picker.repos.iter().find_first(r => r.full_name == repo_name) {
              Some(r) => r
              None => {
                let owner = match repo_name.split_once("/") {
                  Some((o, _)) => o.to_owned()
                  None => ""
                }
                {
                  full_name: repo_name,
                  owner,
                  owner_type: "User",
                  default_branch: branch,
                }
              }
            }
            let seeded = {
              ..picker,
              selected: Some(repo_obj),
              branch,
              branches: if picker.branches.contains(branch) {
                picker.branches
              } else {
                [branch]
              },
            }
            let (load_cmd, loaded) = seeded.load(
              Branches(repo_obj, 1),
              dispatch,
              toggled,
            )
            return (@cmd.batch([load_cmd, scroll_cmd]), loaded)
          }
        }
        (scroll_cmd, toggled)
      } else if toggled.active_conversation() is Some(conv) &&
        conv.git_presentation() is None {
        let (probe_cmd, probed) = probe_branch(
          dispatch,
          toggled,
          conv.device,
          conv.session_id,
          toggled.conversation_root(conv),
        )
        (@cmd.batch([probe_cmd, scroll_cmd]), probed)
      } else {
        (scroll_cmd, toggled)
      }
    }
    ChooseWorktreeMode(wants_worktree) => {
      let closed = { ..model, select_menu: None, }
      if closed.cloud_draft_identity() is Some(_) {
        return update_cloud(
          dispatch,
          @cloud.ChooseWorktree(wants_worktree),
          closed,
        )
      }
      guard closed.active_conversation() is Some(conv) &&
        closed.can_choose_launch_mode(conv) &&
        conv.checkout.location is Project(_) else {
        return (@cmd.none, closed)
      }
      if conv.worktree_mode == wants_worktree {
        (@cmd.none, closed)
      } else {
        (
          @cmd.none,
          closed.replace_conversation({ ..conv, worktree_mode: wants_worktree, }),
        )
      }
    }
    ChooseGithubBranch(branch) => {
      let closed = { ..model, select_menu: None, }
      guard closed.cloud.draft_github_resource() is Some((repo, _)) else {
        return (@cmd.none, closed)
      }
      let next_picker = closed.github_import.map(p => { ..p, branch, })
      let (cmd, next) = update_cloud(
        dispatch,
        @cloud.SetDestination(ImportGithub(repo, branch)),
        { ..closed, github_import: next_picker, },
      )
      (cmd, next)
    }
    CloseInnerSubmenu =>
      match model.select_menu {
        Some(TrayProjectMenu(query~, github_open~, owner_open=true, hover_seq~)) =>
          (
            position_session_tray_cmd(),
            {
              ..model,
              select_menu: Some(
                TrayProjectMenu(
                  query~,
                  github_open~,
                  owner_open=false,
                  hover_seq~,
                ),
              ),
            },
          )
        Some(TrayProjectMenu(query~, github_open=true, hover_seq~, ..)) =>
          (
            position_session_tray_cmd(),
            {
              ..model,
              select_menu: Some(
                TrayProjectMenu(
                  query~,
                  github_open=false,
                  owner_open=false,
                  hover_seq=hover_seq + 1,
                ),
              ),
            },
          )
        Some(TrayEnvironmentMenu(ssh_open=true, hover_seq~)) =>
          (
            position_session_tray_cmd(),
            {
              ..model,
              select_menu: Some(
                TrayEnvironmentMenu(ssh_open=false, hover_seq=hover_seq + 1),
              ),
            },
          )
        _ => (@cmd.none, { ..model, select_menu: None, })
      }
  }
}

///|
fn Model::host_device_display_name(
  self : Model,
  channel : @interop.ChannelId,
) -> String {
  match channel {
    Local => @source_selector.local_label(self.locale)
    Remote(id) =>
      if self.is_desktop {
        self.ssh_ui.hosts
        .iter()
        .find_first(h => h.id == id)
        .map_or(id, h => "SSH: " + h.display_label())
      } else {
        self.device(channel).map_or(id, d => d.name)
      }
  }
}

///|
fn Model::host_projects_for_channel(
  self : Model,
  channel : @interop.ChannelId,
) -> Array[@common.Uri] {
  if self.device_state(channel) is Some(dev) {
    let list = [
      for ws in dev.workspaces if !dev.is_chat_workspace(ws.uri) => ws.uri
    ]
    if !list.is_empty() {
      return list
    }
  }
  if channel is Remote(id) && self.is_desktop {
    return self.ssh_ui.hosts
      .iter()
      .find_first(h => h.id == id)
      .bind(h => h.projects.map(parse_ssh_projects))
      .unwrap_or([])
  }
  []
}

///|
fn tray_icon(glyph : () -> @html.Html) -> @html.Html {
  @html.span(class="session-tray-option-icon", @icons.icon(glyph))
}

///|
fn tray_dot(online : Bool) -> @html.Html {
  @html.span(
    class=if online {
      "session-tray-status-dot online"
    } else {
      "session-tray-status-dot offline"
    },
    "",
  )
}

///|
fn tray_divider() -> @html.Html {
  @html.div(class="session-tray-divider", @html.nothing)
}

///|
fn tray_pill(
  id~ : String,
  label~ : String,
  aria_label~ : String,
  icon~ : () -> @html.Html,
  open~ : Bool,
  muted~ : Bool = false,
  status_dot~ : Bool? = None,
  on_click~ : @cmd.Cmd,
) -> @html.Html {
  let mut cls = "ghost-control session-tray-pill"
  if muted {
    cls += " muted"
  }
  if open {
    cls += " open"
  }
  @html.button(
    type_="button",
    id~,
    class=cls,
    attrs=@html.Attrs::build()
      .aria_label(aria_label)
      .aria_expanded(open.to_string()),
    on_click~,
    [
      @html.span(class="session-tray-pill-icon", @icons.icon(icon)),
      @html.span(class="session-tray-pill-label ellipsis-label", label),
      match status_dot {
        Some(online) => tray_dot(online)
        None => @html.nothing
      },
      @html.span(
        class="session-tray-pill-caret",
        @icons.icon(@icons.icon_chevron_down),
      ),
    ],
  )
}

///|
fn tray_option(
  id? : String,
  title~ : String,
  desc~ : String = "",
  has_desc~ : Bool = !desc.is_empty(),
  leading~ : @html.Html = @html.nothing,
  selected~ : Bool = false,
  active_sub~ : Bool = false,
  arrow~ : Bool = false,
  compact~ : Bool = false,
  action_link~ : Bool = false,
  ellipsis~ : Bool = false,
  disabled~ : Bool = false,
  tooltip? : String,
  on_enter? : () -> @cmd.Cmd,
  on_click~ : @cmd.Cmd,
) -> @html.Html {
  let mut cls = "session-tray-option"
  if compact {
    cls += " compact"
  }
  if action_link {
    cls += " action-link"
  }
  if active_sub {
    cls += " active-sub"
  }
  if selected {
    cls += " selected"
  }
  let attrs = match on_enter {
    Some(handler) => @html.Attrs::build().on_mouseenter(_ => handler())
    None => @html.Attrs::build()
  }
  let title_cls = if ellipsis {
    "session-tray-option-title ellipsis-label"
  } else {
    "session-tray-option-title"
  }
  let desc_cls = if ellipsis {
    "session-tray-option-desc ellipsis-label"
  } else {
    "session-tray-option-desc"
  }
  let body = if has_desc {
    @html.div(class="session-tray-option-body", [
      @html.div(class=title_cls, title),
      @html.div(class=desc_cls, desc),
    ])
  } else {
    @html.span(class="session-tray-option-title ellipsis-label", title)
  }
  let trailing = if arrow {
    @html.span(
      class="session-tray-option-arrow",
      @icons.icon(@icons.icon_chevron_right),
    )
  } else if selected {
    @html.span(
      class="session-tray-option-check",
      @icons.icon(@icons.icon_check),
    )
  } else {
    @html.nothing
  }
  @html.button(
    id?,
    type_="button",
    class=cls,
    disabled~,
    title?=tooltip,
    attrs~,
    on_click~,
    [leading, body, trailing],
  )
}

///|
fn tray_subpane_back_button(
  locale : @i18n.Locale,
  emit : @cmd.Emit[SessionTrayMsg],
) -> @html.Html {
  let back_label = tray_text(
    locale, "Back", "返回", "返回", "戻る", "Volver",
  )
  @html.button(
    type_="button",
    class="session-tray-subpane-back",
    title=back_label,
    attrs=@html.Attrs::build().aria_label(back_label),
    on_click=emit(CloseInnerSubmenu),
    @icons.icon(@icons.icon_arrow_left),
  )
}

///|
fn tray_search_box(
  value~ : String,
  placeholder~ : String,
  autofocus~ : Bool = false,
  disabled~ : Bool = false,
  on_enter? : () -> @cmd.Cmd,
  on_input~ : @cmd.Emit[String],
) -> @html.Html {
  let box_attrs = match on_enter {
    Some(handler) => @html.Attrs::build().on_mouseenter(_ => handler())
    None => @html.Attrs::build()
  }
  let input_attrs = @html.Attrs::build()
    .aria_label(placeholder)
    .autofocus(autofocus)
    .disabled(disabled)
  let input_attrs = match on_enter {
    Some(handler) => input_attrs.on_focus(_ => handler())
    None => input_attrs
  }
  @html.div(class="session-tray-search-box", attrs=box_attrs, [
    @html.span(
      class="session-tray-search-icon",
      @icons.icon(@icons.icon_search),
    ),
    @html.input(
      input_type=@html.InputType::Text,
      class="session-tray-search-input",
      value~,
      placeholder~,
      on_input~,
      attrs=input_attrs,
    ),
  ])
}

///|
fn render_tray_environment_popover(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  ssh_open : Bool,
) -> @html.Html {
  let locale = model.locale
  let emit = dispatch.map(m => SessionTray(m))
  let is_cloud = model.cloud_selected() || model.cloud_new_session_pending
  let close_ssh_on_hover = () => {
    if ssh_open {
      emit(ScheduleCloseEnvironmentSsh)
    } else {
      @cmd.none
    }
  }
  let primary_items : Array[@html.Html] = []

  if model.is_desktop || model.is_local_console() {
    primary_items.push(
      tray_option(
        title=@source_selector.local_label(locale),
        desc=tray_text(
          locale, "Runs on this machine", "在此电脑本地运行", "在此電腦本機執行",
          "このコンピュータで実行", "Se ejecuta en este equipo",
        ),
        leading=tray_icon(@icons.icon_laptop),
        selected=!is_cloud && model.focused is Local,
        on_enter=close_ssh_on_hover,
        on_click=emit(ChooseLocalEnvironment),
      ),
    )
  } else {
    for device in model.devices {
      if device.state is Some(dev) && dev.online {
        let host_id = match device.channel {
          Remote(id) => id
          Local => "host"
        }
        primary_items.push(
          tray_option(
            title=device.name,
            desc=device.hostname.unwrap_or(""),
            has_desc=true,
            leading=tray_icon(@icons.icon_laptop),
            selected=!is_cloud && model.focused == device.channel,
            on_click=if device.channel is Local {
              emit(ChooseLocalEnvironment)
            } else {
              emit(ChooseSshEnvironment(host_id))
            },
          ),
        )
      }
    }
  }

  let cloud_desc = if model.account is Some(_) ||
    model.cloud_draft_identity() is Some(_) {
    tray_text(
      locale, "Runs in a cloud environment", "在云端隔离沙箱运行", "在雲端隔離沙箱執行",
      "クラウド環境で実行", "Se ejecuta en un entorno en la nube",
    )
  } else {
    tray_text(
      locale, "Sign in to run in Cloud", "登录后在云端沙箱运行", "登入後在雲端沙箱執行",
      "ログインしてクラウドで実行", "Inicia sesión para ejecutar en la nube",
    )
  }
  primary_items.push(
    tray_option(
      title="Cloud",
      desc=cloud_desc,
      leading=tray_icon(@icons.icon_cloud),
      selected=is_cloud,
      on_enter=close_ssh_on_hover,
      on_click=emit(ChooseCloudEnvironment),
    ),
  )

  if model.is_desktop {
    primary_items.push(tray_divider())
    primary_items.push(
      tray_option(
        title=tray_text(
          locale, "SSH Host", "SSH 远程主机", "SSH 遠端主機", "SSH ホスト",
          "Host SSH",
        ),
        desc=tray_text(
          locale, "Runs on a remote Linux machine", "在远程 SSH 主机上运行",
          "在遠端 SSH 主機上執行", "リモート SSH マシンで実行",
          "Se ejecuta en un servidor SSH remoto",
        ),
        leading=tray_icon(@icons.icon_vm),
        selected=!is_cloud && model.focused is Remote(_),
        active_sub=ssh_open,
        arrow=true,
        on_enter=() => {
          if !ssh_open {
            emit(SetEnvironmentSshOpen(true))
          } else {
            emit(KeepEnvironmentSshOpen)
          }
        },
        on_click=emit(SetEnvironmentSshOpen(!ssh_open)),
      ),
    )
  }

  let panes : Array[@html.Html] = [
    @html.div(class="menu-surface session-tray-pane", primary_items),
  ]

  if model.is_desktop && ssh_open {
    let ssh_rows : Array[@html.Html] = [
      @html.div(class="session-tray-subpane-header", [
        @html.div(class="session-tray-subpane-title-group", [
          tray_subpane_back_button(locale, emit),
          @html.span(
            class="session-tray-section-title",
            @settings.text(locale, SshHosts),
          ),
        ]),
      ]),
    ]
    if model.ssh_ui.hosts.is_empty() {
      ssh_rows.push(
        @html.div(class="session-tray-empty", ssh_text(locale, NoHosts)),
      )
    } else {
      for host in model.ssh_ui.hosts {
        let online = model.ssh_online(host.id)
        let status_label = match model.ssh_ui.connecting.get(host.id) {
          Some(phase) => phase.text(locale)
          None =>
            ssh_text(locale, if online { Connected } else { Disconnected })
        }
        ssh_rows.push(
          tray_option(
            title=host.display_label(),
            desc=host.connection_label() + " · " + status_label,
            leading=tray_dot(online),
            selected=!is_cloud && model.focused == Remote(host.id),
            on_click=emit(ChooseSshEnvironment(host.id)),
          ),
        )
      }
    }
    ssh_rows.push(tray_divider())
    ssh_rows.push(
      tray_option(
        title=ssh_text(locale, AddHost),
        leading=tray_icon(@icons.icon_add),
        compact=true,
        action_link=true,
        on_click=emit(AddSshHost),
      ),
    )
    panes.push(
      @html.div(
        class="menu-surface session-tray-pane session-tray-subpane",
        attrs=@html.Attrs::build().on_mouseenter(_ => {
          emit(KeepEnvironmentSshOpen)
        }),
        ssh_rows,
      ),
    )
  }

  @html.div(class="session-tray-popover", panes)
}

///|
fn render_tray_github_subpane(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  owner_open : Bool,
) -> @html.Html {
  let locale = model.locale
  let tray_emit = dispatch.map(m => SessionTray(m))
  let gh_emit = dispatch.map(m => GithubImport(m))
  let keep_open = @html.Attrs::build().on_mouseenter(_ => {
    tray_emit(KeepProjectGithubOpen)
  })
  let pane_cls = "menu-surface session-tray-pane session-tray-subpane session-tray-github-pane"
  let current_gh = if model.cloud_selected() || model.cloud_new_session_pending {
    model.cloud.draft_github_resource().map(pair => pair.0)
  } else {
    None
  }

  if model.cloud_account() is None {
    let signing_in = model.is_desktop && model.account_controls.login is Some(_)
    return @html.div(class=pane_cls, attrs=keep_open, [
      @html.div(class="session-tray-subpane-header", [
        @html.div(class="session-tray-subpane-title-group", [
          tray_subpane_back_button(locale, tray_emit),
          @html.span(
            class="session-tray-section-title",
            @sidebar_messages.text(locale, ImportGithub),
          ),
        ]),
      ]),
      @html.div(
        class="session-tray-empty",
        tray_text(
          locale, "Sign in to MoonBit Cloud to browse and run GitHub repositories.",
          "登录 MoonBit 云端账号后即可选择并运行 GitHub 仓库。",
          "登入 MoonBit 雲端帳號後即可選擇並執行 GitHub 儲存庫。",
          "MoonBit Cloud にログインすると GitHub リポジトリを選択して実行できます。",
          "Inicia sesión en MoonBit Cloud para elegir y ejecutar repositorios de GitHub.",
        ),
      ),
      @html.div(class="session-tray-subpane-actions", [
        @rui.button(
          variant=Default,
          disabled=model.account_controls.connecting,
          on_click=dispatch(
            if signing_in {
              RemoteCancelClicked
            } else {
              RemoteConnectClicked
            },
          ),
          @settings.text(locale, if signing_in { Cancel } else { SignIn }),
        ),
      ]),
    ])
  }

  let loading_msg = github_text(
    locale, "Loading…", "正在加载…", "載入中…", "読み込み中…",
    "Cargando…",
  )
  guard model.github_import is Some(p) else {
    return @html.div(class=pane_cls, attrs=keep_open, [
      @html.div(class="session-tray-empty", loading_msg),
    ])
  }

  let busy = p.busy is Some(_)
  let refresh_label = @sidebar_messages.text(locale, Refresh)
  let rows : Array[@html.Html] = [
    @html.div(class="session-tray-subpane-header", [
      @html.div(class="session-tray-subpane-title-group", [
        tray_subpane_back_button(locale, tray_emit),
        @html.span(
          class="session-tray-section-title",
          tray_text(
            locale, "GitHub Repositories", "GitHub 仓库", "GitHub 儲存庫", "GitHub リポジトリ",
            "Repositorios de GitHub",
          ),
        ),
      ]),
      @rui.button(
        variant=Ghost,
        size=IconSm,
        disabled=busy || p.loading_repos,
        title=refresh_label,
        attrs=@html.Attrs::build().aria_label(refresh_label),
        on_click=gh_emit(Refresh),
        @icons.icon(@icons.icon_sync),
      ),
    ]),
  ]

  if p.connected {
    let owners = p.owners(locale)
    let filter_placeholder = github_text(
      locale, "Filter repositories…", "筛选仓库…", "篩選儲存庫…",
      "リポジトリを絞り込む…", "Filtrar repositorios…",
    )
    let owner_label = github_text(
      locale, "Owner", "所有者", "擁有者", "所有者", "Propietario",
    )
    let current_owner_display = owners
      .iter()
      .find_first(o => o.0 == p.owner)
      .map_or(p.owner, o => o.1)
    let owner_children : Array[@html.Html] = [
      @html.button(
        type_="button",
        class=if owner_open {
          "session-tray-owner-picker open"
        } else {
          "session-tray-owner-picker"
        },
        disabled=busy,
        attrs=@html.Attrs::build()
          .aria_label(owner_label)
          .aria_expanded(owner_open.to_string()),
        on_click=tray_emit(ToggleGithubOwnerMenu),
        [
          @html.span(
            class="session-tray-owner-label ellipsis-label",
            current_owner_display,
          ),
          @html.span(
            class="session-tray-pill-caret",
            @icons.icon(@icons.icon_chevron_down),
          ),
        ],
      ),
    ]
    if owner_open && !busy {
      owner_children.push(
        @html.div(
          class="menu-surface session-tray-owner-menu",
          owners.map(o => {
            tray_option(
              title=o.1,
              selected=o.0 == p.owner,
              compact=true,
              ellipsis=true,
              on_click=tray_emit(ChooseGithubOwner(o.0)),
            )
          }),
        ),
      )
    }
    rows.push(
      @html.div(class="session-tray-filter-row", [
        @html.div(class="session-tray-owner-dropdown", owner_children),
        tray_search_box(
          value=p.query,
          placeholder=filter_placeholder,
          disabled=busy,
          on_input=gh_emit.map(q => Search(q)),
        ),
      ]),
    )
    let repo_buttons = p
      .visible_repos()
      .map(r => {
        tray_option(
          title=r.full_name,
          leading=tray_icon(@icons.icon_github),
          selected=current_gh == Some(r.full_name),
          compact=true,
          disabled=busy,
          on_click=tray_emit(ChooseGithubRepo(r)),
        )
      })
    if repo_buttons.is_empty() {
      repo_buttons.push(
        @html.div(
          class="session-tray-empty",
          if p.loading_repos {
            loading_msg
          } else {
            github_text(
              locale, "No repositories found", "未找到仓库", "找不到儲存庫",
              "リポジトリが見つかりません", "No se encontraron repositorios",
            )
          },
        ),
      )
    }
    rows.push(@html.div(class="session-tray-scroll-list", repo_buttons))
  } else if p.authorize is Some(_) {
    rows.push(
      @html.div(
        class="session-tray-connector-box",
        @connectors.view(
          dispatch.map(msg => CloudConnectors(model.cloud.epoch, msg)),
          model.cloud_connectors,
          locale,
          cloud=true,
          disconnected="github",
        ),
      ),
    )
  } else if p.loading_repos {
    rows.push(@html.div(class="session-tray-empty", loading_msg))
  }

  fn external_auth_link(url : String, label : String) -> @html.Html {
    @html.a(
      class="github-detail-link",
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
      label,
    )
  }

  if (p.authorize is Some(_) && p.connected) || p.sso is Some(_) {
    rows.push(tray_divider())
  }
  if p.authorize is Some(url) && p.connected {
    rows.push(
      @html.div(class="session-tray-footer-note", [
        external_auth_link(
          url,
          github_text(
            locale, "Manage organization access on GitHub", "在 GitHub 管理组织授权",
            "在 GitHub 管理組織授權", "GitHub で組織のアクセスを管理",
            "Gestionar acceso de organizaciones en GitHub",
          ),
        ),
      ]),
    )
  }
  if p.sso is Some(url) {
    rows.push(
      @html.div(class="session-tray-footer-note", [
        external_auth_link(
          url,
          github_text(
            locale, "Authorize SSO", "授权单点登录", "授權單一登入",
            "SSO を承認", "Autorizar SSO",
          ),
        ),
      ]),
    )
  }
  if p.error is Some(error) {
    rows.push(
      @html.div(
        class="session-tray-error",
        attrs=@html.Attrs::build().role("alert"),
        error,
      ),
    )
  }

  @html.div(class=pane_cls, attrs=keep_open, rows)
}

///|
fn no_project_label(locale : @i18n.Locale) -> String {
  tray_text(
    locale, "No Project", "无特定项目", "無特定專案", "プロジェクトなし",
    "Sin proyecto",
  )
}

///|
fn render_tray_project_popover(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  query : String,
  github_open : Bool,
  owner_open : Bool,
) -> @html.Html {
  let locale = model.locale
  let emit = dispatch.map(m => SessionTray(m))
  let is_cloud = model.cloud_selected() || model.cloud_new_session_pending
  let close_gh_on_hover = () => {
    if github_open {
      emit(ScheduleCloseProjectGithub)
    } else {
      @cmd.none
    }
  }
  let allow_github = !model.is_domestic_web()
  let primary : Array[@html.Html] = []

  if !is_cloud || !model.cloud.projects.is_empty() {
    primary.push(
      tray_search_box(
        value=query,
        placeholder=tray_text(
          locale, "Search projects…", "搜索项目…", "搜尋專案…", "プロジェクトを検索…",
          "Buscar proyectos…",
        ),
        autofocus=true,
        on_input=emit.map(q => SetProjectQuery(q)),
      ),
    )
  }
  let q = query.trim().to_lower()
  if is_cloud {
    let destination = model.cloud.draft_destination()
    primary.push(
      tray_option(
        id="session-tray-no-project",
        title=no_project_label(locale),
        leading=tray_icon(@icons.icon_comment_discussion),
        selected=destination is Independent,
        on_enter=close_gh_on_hover,
        on_click=emit(ChooseNoProject),
      ),
    )
    primary.push(tray_divider())
    if model.cloud.user_id is Some(account) && !model.cloud.projects.is_empty() {
      let rows = [
        for project in model.cloud.projects if q.is_empty() ||
        project.name.to_lower().contains(q) => {
          tray_option(
            id="session-tray-cloud-project-" + project.id.0,
            title=project.name,
            leading=tray_icon(@icons.icon_cloud),
            selected=destination == ExistingProject(project.id),
            compact=true,
            ellipsis=true,
            tooltip=project.name,
            on_enter=close_gh_on_hover,
            on_click=dispatch(NewCloudProjectChat(account, project.id.0)),
          )
        }
      ]
      primary.push(@html.div(class="session-tray-scroll-list", rows))
      primary.push(tray_divider())
    }
    primary.push(
      tray_option(
        id="session-tray-new-cloud-project",
        title=@sidebar_messages.text(locale, NewProject) + "…",
        leading=tray_icon(@icons.icon_add),
        compact=true,
        action_link=true,
        disabled=model.cloud_account() is None ||
          model.cloud.project_request is Some(_) ||
          !model.can_create_cloud_conversation(),
        on_enter=close_gh_on_hover,
        on_click=dispatch(EditCloudProjectName(None)),
      ),
    )
    if allow_github {
      primary.push(
        tray_option(
          id="session-tray-import-github",
          title=tray_text(
            locale, "From GitHub", "从 GitHub 仓库导入", "從 GitHub 儲存庫匯入",
            "GitHub リポジトリから", "Desde GitHub",
          ),
          leading=tray_icon(@icons.icon_github),
          selected=model.cloud.draft_github_resource() is Some(_),
          active_sub=github_open,
          arrow=true,
          on_enter=() => {
            if !github_open {
              emit(SetProjectGithubOpen(true))
            } else {
              emit(KeepProjectGithubOpen)
            }
          },
          on_click=emit(SetProjectGithubOpen(!github_open)),
        ),
      )
    }
    primary.push(tray_divider())
    primary.push(
      tray_option(
        title=@sidebar_messages.text(locale, ImportConversation),
        leading=tray_icon(@icons.icon_chat_import),
        compact=true,
        action_link=true,
        disabled=model.cloud_account() is None,
        on_enter=close_gh_on_hover,
        on_click=emit(ImportCloudConversation),
      ),
    )
  } else {
    let channel = model.focused
    let current = model.active_conversation()
    let current_project = current.bind(c => c.project())
    if model.focused_device() is Some({ conversation_workspace: Some(_), .. }) &&
      (q.is_empty() || no_project_label(locale).to_lower().contains(q)) {
      primary.push(
        tray_option(
          id="session-tray-no-project",
          title=no_project_label(locale),
          leading=tray_icon(@icons.icon_comment_discussion),
          selected=current
            is Some({ checkout: { location: Standalone, .. }, .. }),
          on_click=emit(ChooseNoProject),
        ),
      )
      primary.push(tray_divider())
    }
    let project_rows : Array[@html.Html] = []
    for uri in model.host_projects_for_channel(channel) {
      let label = @resource.label(uri)
      if q.is_empty() ||
        label.to_lower().contains(q) ||
        uri.path.to_lower().contains(q) {
        project_rows.push(
          tray_option(
            title=label,
            desc=uri.path,
            leading=tray_icon(@icons.icon_folder),
            selected=current_project == Some(uri),
            compact=true,
            ellipsis=true,
            tooltip=uri.path,
            on_click=emit(ChooseHostProject(channel, uri)),
          ),
        )
      }
    }
    if project_rows.is_empty() {
      project_rows.push(
        @html.div(
          class="session-tray-empty",
          tray_text(
            locale, "No projects found", "未找到项目", "未找到專案", "プロジェクトが見つかりません",
            "No se encontraron proyectos",
          ),
        ),
      )
    }
    primary.push(@html.div(class="session-tray-scroll-list", project_rows))
    if model.work_available() {
      primary.push(tray_divider())
      primary.push(
        tray_option(
          title=tray_text(
            locale, "New Project…", "新建 / 添加项目…", "新增專案…",
            "新しいプロジェクト…", "Nuevo proyecto…",
          ),
          leading=tray_icon(@icons.icon_add),
          compact=true,
          action_link=true,
          on_click=emit(NewProject(model.focused)),
        ),
      )
    }
  }

  let panes : Array[@html.Html] = [
    @html.div(
      class="menu-surface session-tray-pane session-tray-projects",
      primary,
    ),
  ]
  if is_cloud && allow_github && github_open {
    panes.push(render_tray_github_subpane(dispatch, model, owner_open))
  }
  @html.div(class="session-tray-popover", panes)
}

///|
fn Model::tray_checkout(self : Model) -> (Bool, String?)? {
  if self.cloud_selected() || self.cloud_new_session_pending {
    guard self.cloud_draft_identity() is Some(_) &&
      !self.cloud.creating_session() else {
      return None
    }
    return self.cloud.draft_worktree_mode().map(fresh => (fresh, None))
  }
  guard self.active_conversation() is Some(conv) &&
    conv.branch != Some("") &&
    self.worktree_control(conv) is Some(wt) &&
    wt.enabled &&
    wt.choice.draft_mode(Available) is Some(fresh) else {
    return None
  }
  Some((fresh, if conv.shows_git_chip() { conv.branch } else { None }))
}

///|
fn Model::blocked_worktree_label(self : Model) -> String? {
  guard self.cloud_draft_identity() is Some(_) &&
    self.cloud.creation is Some(draft) &&
    !draft.worktree.can_launch(draft.availability) else {
    return None
  }
  Some(
    match draft.availability {
      Checking(_) | Unknown =>
        tray_text(
          self.locale,
          "Checking…",
          "检查中…",
          "檢查中…",
          "確認中…",
          "Comprobando…",
        )
      Failed =>
        tray_text(
          self.locale,
          "Check failed",
          "检查失败",
          "檢查失敗",
          "確認に失敗",
          "Error al comprobar",
        )
      Unavailable =>
        tray_text(
          self.locale,
          "Unavailable",
          "不可用",
          "無法使用",
          "利用不可",
          "No disponible",
        )
      Available => return None
    },
  )
}

///|
fn checkout_label(
  locale : @i18n.Locale,
  cloud~ : Bool,
  fresh~ : Bool,
) -> String {
  if fresh {
    tray_text(
      locale, "New worktree", "新建工作树", "新建工作樹", "新規ワークツリー",
      "Nuevo worktree",
    )
  } else if cloud {
    tray_text(
      locale, "Project root", "项目主目录", "專案主目錄", "プロジェクトルート",
      "Directorio principal del proyecto",
    )
  } else {
    tray_text(
      locale, "Local", "本地目录", "本地目錄", "ローカル", "Local",
    )
  }
}

///|
fn render_tray_branch_popover(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> @html.Html {
  let locale = model.locale
  let emit = dispatch.map(m => SessionTray(m))
  let is_cloud = model.cloud_selected() || model.cloud_new_session_pending

  if is_cloud &&
    model.cloud.draft_github_resource() is Some((repo_name, active_branch)) {
    let branches = match model.github_import {
      Some(p) if p.selected is Some(r) &&
        r.full_name == repo_name &&
        !p.branches.is_empty() => p.branches
      _ => [active_branch]
    }
    let has_more = match model.github_import {
      Some(p) if p.selected is Some(r) && r.full_name == repo_name =>
        p.next_branch_page is Some(_)
      _ => false
    }
    let busy = model.github_import.map_or(false, p => p.busy is Some(_))
    let rows : Array[@html.Html] = [
      @html.div(
        class="session-tray-section-title",
        github_text(
          locale, "Branch", "分支", "分支", "ブランチ", "Rama",
        ),
      ),
      @html.div(
        class="session-tray-scroll-list",
        branches.map(b => {
          tray_option(
            title=b,
            leading=tray_icon(@icons.icon_git_branch),
            selected=b == active_branch,
            compact=true,
            on_click=emit(ChooseGithubBranch(b)),
          )
        }),
      ),
    ]
    if has_more {
      rows.push(tray_divider())
      rows.push(
        tray_option(
          title=github_text(
            locale, "Load more branches", "加载更多分支", "載入更多分支",
            "ブランチをさらに読み込む", "Cargar más ramas",
          ),
          compact=true,
          action_link=true,
          disabled=busy,
          on_click=dispatch(GithubImport(MoreBranches)),
        ),
      )
    }
    return @html.div(class="session-tray-popover", [
      @html.div(class="menu-surface session-tray-pane", rows),
    ])
  }

  guard model.tray_checkout() is Some((is_worktree, branch)) else {
    return @html.nothing
  }
  let rows : Array[@html.Html] = [
    @html.div(
      class="session-tray-section-title",
      tray_text(
        locale, "Workspace Mode", "工作区模式", "工作區模式", "ワークスペースモード",
        "Modo de espacio de trabajo",
      ),
    ),
    tray_option(
      id="session-tray-project-root",
      title=checkout_label(locale, cloud=is_cloud, fresh=false),
      desc=tray_text(
        locale, "Modify the current checkout directly", "直接在当前目录中修改",
        "直接在目前目錄中修改", "現在のディレクトリで直接作業",
        "Modificar la copia actual directamente",
      ),
      leading=tray_icon(@icons.icon_folder),
      selected=!is_worktree,
      on_click=emit(ChooseWorktreeMode(false)),
    ),
    tray_option(
      id="session-tray-new-worktree",
      title=checkout_label(locale, cloud=is_cloud, fresh=true),
      desc=tray_text(
        locale, "Isolated Git worktree for this session", "创建隔离的 Git Worktree",
        "建立隔離的 Git Worktree", "分離された Git ワークツリーを作成",
        "Crear un worktree de Git aislado",
      ),
      leading=tray_icon(@icons.icon_worktree),
      selected=is_worktree,
      disabled=model.blocked_worktree_label() is Some(_),
      on_click=emit(ChooseWorktreeMode(true)),
    ),
  ]
  if is_cloud &&
    model.cloud.user_id is Some(account) &&
    model.cloud.creation is Some(draft) &&
    draft.destination is ExistingProject(project) &&
    draft.availability is (Failed | Unavailable) {
    rows.push(
      tray_option(
        id="session-tray-recheck-worktree",
        title=shell_text(locale, RetryLabel),
        on_click=dispatch(NewCloudProjectChat(account, project.0)),
      ),
    )
  }
  if branch is Some(branch) {
    rows.push(tray_divider())
    rows.push(
      @html.div(class="session-tray-footer-note", [
        @icons.icon(@icons.icon_git_branch),
        @html.span(branch),
      ]),
    )
  }
  @html.div(class="session-tray-popover", [
    @html.div(class="menu-surface session-tray-pane", rows),
  ])
}

///|
fn render_editable_session_tray(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> @html.Html {
  let locale = model.locale
  let emit = dispatch.map(m => SessionTray(m))
  let is_cloud = model.cloud_selected() || model.cloud_new_session_pending

  // Menu 1: Environment
  let env_open = model.select_menu is Some(TrayEnvironmentMenu(..))
  let (env_icon, env_label, env_dot) : (() -> @html.Html, String, Bool?) = if is_cloud {
    (@icons.icon_cloud, "Cloud", None)
  } else {
    match model.focused {
      Local => (@icons.icon_laptop, @source_selector.local_label(locale), None)
      Remote(id) =>
        if model.is_desktop {
          (
            @icons.icon_vm,
            model.host_device_display_name(Remote(id)),
            Some(model.ssh_online(id)),
          )
        } else {
          (@icons.icon_laptop, model.host_device_display_name(Remote(id)), None)
        }
    }
  }
  let menu1_children : Array[@html.Html] = [
    tray_pill(
      id="session-tray-env-trigger",
      label=env_label,
      aria_label=tray_text(
        locale,
        "Choose environment, current environment " + env_label,
        "选择环境，当前环境为 " + env_label,
        "選擇環境，當前環境為 " + env_label,
        "環境を選択、現在の環境：" + env_label,
        "Elegir entorno, entorno actual " + env_label,
      ),
      icon=env_icon,
      open=env_open,
      status_dot=env_dot,
      on_click=emit(ToggleEnvironmentMenu),
    ),
  ]
  if model.select_menu is Some(TrayEnvironmentMenu(ssh_open~, ..)) {
    menu1_children.push(
      render_tray_environment_popover(dispatch, model, ssh_open),
    )
  }

  // Menu 2: Project / From GitHub
  let proj_open = model.select_menu is Some(TrayProjectMenu(..))
  let (proj_icon, proj_label, proj_muted) : (() -> @html.Html, String, Bool) = if is_cloud {
    match model.cloud.draft_destination() {
      ImportGithub(repo, _) => (@icons.icon_github, repo, false)
      ExistingProject(id) =>
        (
          @icons.icon_cloud,
          model.cloud
          .project_name(id)
          .unwrap_or(@sidebar_messages.text(locale, Projects)),
          false,
        )
      Independent =>
        (@icons.icon_comment_discussion, no_project_label(locale), true)
    }
  } else {
    match model.active_conversation() {
      Some(conv) =>
        match conv.project() {
          None =>
            (@icons.icon_comment_discussion, no_project_label(locale), true)
          Some(uri) => (@icons.icon_folder, @resource.label(uri), false)
        }
      None =>
        (
          @icons.icon_folder,
          tray_text(
            locale, "Select Project", "选择项目", "選擇專案", "プロジェクトを選択",
            "Seleccionar proyecto",
          ),
          true,
        )
    }
  }
  let menu2_children : Array[@html.Html] = [
    tray_pill(
      id="session-tray-project-trigger",
      label=proj_label,
      aria_label=tray_text(
        locale,
        "Choose project, current project " + proj_label,
        "选择项目，当前项目为 " + proj_label,
        "選擇專案，當前專案為 " + proj_label,
        "プロジェクトを選択、現在のプロジェクト：" +
        proj_label,
        "Elegir proyecto, proyecto actual " + proj_label,
      ),
      icon=proj_icon,
      open=proj_open,
      muted=proj_muted,
      on_click=emit(ToggleProjectMenu),
    ),
  ]
  if model.select_menu
    is Some(TrayProjectMenu(query~, github_open~, owner_open~, ..)) {
    menu2_children.push(
      render_tray_project_popover(
        dispatch, model, query, github_open, owner_open,
      ),
    )
  }

  let slots : Array[@html.Html] = [
    @html.div(class="session-tray-menu-slot", menu1_children),
    @html.div(class="session-tray-menu-slot", menu2_children),
  ]

  // Menu 3: Worktree / Branch
  let branch_open = model.select_menu is Some(TrayBranchMenu)
  if is_cloud && model.cloud.draft_github_resource() is Some((_, branch)) {
    let menu3_children : Array[@html.Html] = [
      tray_pill(
        id="session-tray-branch-trigger",
        label=branch,
        aria_label=tray_text(
          locale,
          "Choose branch, current branch " + branch,
          "选择分支，当前分支为 " + branch,
          "選擇分支，當前分支為 " + branch,
          "ブランチを選択、現在のブランチ：" + branch,
          "Elegir rama, rama actual " + branch,
        ),
        icon=@icons.icon_git_branch,
        open=branch_open,
        on_click=emit(ToggleBranchMenu),
      ),
    ]
    if branch_open {
      menu3_children.push(render_tray_branch_popover(dispatch, model))
    }
    slots.push(@html.div(class="session-tray-menu-slot", menu3_children))
  } else if model.tray_checkout() is Some((fresh, branch)) {
    let mode_label = checkout_label(locale, cloud=is_cloud, fresh~)
    let full_label = if model.blocked_worktree_label() is Some(status) {
      mode_label + " · " + status
    } else if branch is Some(branch) {
      mode_label + " · " + branch
    } else {
      mode_label
    }
    let wt_icon = if fresh {
      @icons.icon_worktree
    } else if branch is Some(_) {
      @icons.icon_git_branch
    } else {
      @icons.icon_folder
    }
    let menu3_children : Array[@html.Html] = [
      tray_pill(
        id="session-tray-branch-trigger",
        label=full_label,
        aria_label=tray_text(
          locale,
          "Choose worktree or branch, current " + full_label,
          "选择工作树或分支，当前为 " + full_label,
          "選擇工作樹或分支，當前為 " + full_label,
          "ワークツリーまたはブランチを選択、現在：" +
          full_label,
          "Elegir worktree o rama, actual " + full_label,
        ),
        icon=wt_icon,
        open=branch_open,
        on_click=emit(ToggleBranchMenu),
      ),
    ]
    if branch_open {
      menu3_children.push(render_tray_branch_popover(dispatch, model))
    }
    slots.push(@html.div(class="session-tray-menu-slot", menu3_children))
  }

  @html.div(class="session-tray-bar", slots)
}

///|
/// Default non-selectable toolbar controls shown while configuring a new Cloud
/// draft on the New Session page (disappearing once the Cloud conversation starts).
fn Model::cloud_draft_default_status(
  self : Model,
) -> Array[@composer.StatusComponent] {
  let (approval_mode, variant, thinking) = match self.cloud.creation {
    Some(creation) =>
      (
        @protocol.OpenSeekApproval::parse(creation.approval).unwrap_or(
          @protocol.ApprovalReview,
        ),
        creation.model,
        creation.thinking,
      )
    None =>
      (@protocol.ApprovalReview, @deepseek.V4Flash, @protocol.ThinkingHigh)
  }
  let engine_model = @deepseek.Model::Deepseek(variant)
  let model_wire = ModelChoice::OpenSeekModel(engine_model).wire()
  let model_label = engine_model.label()
  let model_select : @composer.ModelSelect = {
    id: "openseek-model-picker",
    groups: [
      {
        label: "DeepSeek",
        options: [{ value: model_wire, label: model_label, }],
      },
    ],
    selected: model_wire,
    disabled: true,
    open: false,
    title: (match self.locale {
      SimplifiedChinese => "模型："
      TraditionalChinese => "模型："
      Japanese => "モデル："
      English => "Model: "
      Spanish => "Modelo: "
    }) +
    model_label,
  }
  let reasoning_select = openseek_reasoning_control(
    engine_model,
    thinking,
    locale=self.locale,
    open=false,
    disabled=true,
  )
  [
    @composer.ModelStatus(model_select),
    @composer.ReasoningStatus(reasoning_select),
    @composer.ApprovalStatus({
      mode: approval_mode,
      open: false,
      enabled: false,
    }),
  ]
}
