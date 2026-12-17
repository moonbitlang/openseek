// The Antigravity-style outer composer tray header:
// - On an unsent New Session draft: three side-by-side upward-opening
//   cascading menus (Environment [This Computer / Cloud / SSH Host ▸],
//   Project [scoped projects / No Project / From GitHub ▸ / New Project…],
//   and Worktree / Branch [Local vs New worktree, or GitHub branch]).
// - Once a conversation has started (or when viewing a stored conversation):
//   locks in place into read-only context badges plus the interactive Git/PR
//   status chip.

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
  ScheduleCloseProjectGithub
  CloseProjectGithubIfSeq(Int32)
  KeepProjectGithubOpen
  ChooseHostProject(@interop.ChannelId, @common.Uri)
  ChooseCloudNoProject
  ChooseGithubRepo(@github_types.Repository)
  ImportCloudConversation
  NewProject(@interop.ChannelId)
  ToggleBranchMenu
  ChooseWorktreeMode(Bool)
  ChooseGithubBranch(String)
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
fn Model::current_draft_composer_owner(
  self : Model,
) -> @interop.ConversationIdentity? {
  if self.cloud_draft_identity() is Some(owner) {
    Some(owner)
  } else if self.composing_new_chat() &&
    self.active_conversation() is Some(conv) {
    Some(@interop.Host({ channel: conv.device, session: conv.session_id, }))
  } else {
    None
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
/// Whether the main area should display the standalone centered New Session
/// page instead of an active Conversation page.
fn Model::session_tray_editable(self : Model) -> Bool {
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
  guard model.cloud_account() is Some(_) else { return (@cmd.none, model) }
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
  github_resource? : (String, String)?,
) -> (@cmd.Cmd, Model) {
  let prev_owner = model.current_draft_composer_owner()
  let base = { ..model, select_menu: None, pending_draft_move_from: None, }
  if base.cloud_account() is Some(_) {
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
    let (create_cmd, created) = update_cloud(dispatch, @cloud.Create, routed)
    let (res_cmd, with_res) = match github_resource {
      Some(resource) =>
        update_cloud(dispatch, @cloud.SetDraftGithubResource(resource), created)
      None => (@cmd.none, created)
    }
    let moved = match with_res.cloud_draft_identity() {
      Some(cloud_owner) =>
        with_res.with_composer_draft_moved(prev_owner, cloud_owner)
      None => with_res
    }
    (@cmd.batch([route_cmd, create_cmd, res_cmd]), moved)
  } else if base.navigation.location is Some(location) &&
    !location.target.is_cloud() {
    enter_location(
      dispatch,
      {
        ..base,
        cloud_new_session_pending: true,
        sidebar_mode: @sidebar.ChatMode,
      },
      { device: None, target: Cloud, },
      replace=false,
    )
  } else {
    (
      @cmd.none,
      {
        ..base,
        cloud_new_session_pending: true,
        sidebar_mode: @sidebar.ChatMode,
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
  let prev_owner = model.current_draft_composer_owner()
  let base = {
    ..model,
    select_menu: None,
    sidebar_mode: @sidebar.WorkMode,
    cloud_new_session_pending: false,
    pending_draft_move_from: prev_owner,
  }
  // Browser console route leaving `/cloud` for a host device.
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
        Some(dev) => dev.target_project()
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
      // If an offline SSH host was chosen with zero cached projects, connect
      // first through `NewChatIn(channel, None)` so `ssh_open_target` starts it.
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
      (
        @cmd.none,
        model.toggle_select_menu(
          TrayEnvironmentMenu(ssh_open=ssh_default, hover_seq=0),
        ),
      )
    }
    SetEnvironmentSshOpen(ssh_open) =>
      if model.select_menu is Some(TrayEnvironmentMenu(hover_seq~, ..)) {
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
      let github_default = model.cloud_selected() &&
        model.cloud.draft_github_resource() is Some(_)
      let toggled = model.toggle_select_menu(
        TrayProjectMenu(query="", github_open=github_default, hover_seq=0),
      )
      if toggled.select_menu is Some(TrayProjectMenu(github_open=true, ..)) {
        ensure_github_picker_loaded(dispatch, toggled)
      } else {
        (@cmd.none, toggled)
      }
    }
    SetProjectQuery(query) =>
      if model.select_menu
        is Some(TrayProjectMenu(github_open~, hover_seq~, ..)) {
        (
          @cmd.none,
          {
            ..model,
            select_menu: Some(TrayProjectMenu(query~, github_open~, hover_seq~)),
          },
        )
      } else {
        (@cmd.none, model)
      }
    SetProjectGithubOpen(github_open) =>
      if model.select_menu is Some(TrayProjectMenu(query~, hover_seq~, ..)) {
        let next = {
          ..model,
          select_menu: Some(
            TrayProjectMenu(query~, github_open~, hover_seq=hover_seq + 1),
          ),
        }
        if github_open {
          ensure_github_picker_loaded(dispatch, next)
        } else {
          (@cmd.none, next)
        }
      } else {
        (@cmd.none, model)
      }
    ScheduleCloseProjectGithub =>
      if model.select_menu
        is Some(TrayProjectMenu(query~, github_open=true, hover_seq~)) {
        let next_seq = hover_seq + 1
        (
          @cmd.delay(
            dispatch(SessionTray(CloseProjectGithubIfSeq(next_seq))),
            160,
          ),
          {
            ..model,
            select_menu: Some(
              TrayProjectMenu(query~, github_open=true, hover_seq=next_seq),
            ),
          },
        )
      } else {
        (@cmd.none, model)
      }
    CloseProjectGithubIfSeq(seq) =>
      if model.select_menu
        is Some(TrayProjectMenu(query~, github_open=true, hover_seq~)) &&
        hover_seq == seq {
        (
          @cmd.none,
          {
            ..model,
            select_menu: Some(
              TrayProjectMenu(query~, github_open=false, hover_seq~),
            ),
          },
        )
      } else {
        (@cmd.none, model)
      }
    KeepProjectGithubOpen =>
      if model.select_menu
        is Some(TrayProjectMenu(query~, github_open~, hover_seq~)) {
        (
          @cmd.none,
          {
            ..model,
            select_menu: Some(
              TrayProjectMenu(query~, github_open~, hover_seq=hover_seq + 1),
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
        model.active_conversation().map(c => c.project()) == Some(workspace) {
        (@cmd.none, { ..model, select_menu: None, })
      } else {
        switch_draft_to_host_channel(
          dispatch,
          model,
          channel,
          explicit_workspace=workspace,
        )
      }
    ChooseCloudNoProject =>
      switch_draft_to_cloud(dispatch, model, github_resource=None)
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
        github_resource=Some((repo.full_name, repo.default_branch)),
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
            return seeded.load(Branches(repo_obj, 1), dispatch, toggled)
          }
        }
        (@cmd.none, toggled)
      } else if toggled.active_conversation() is Some(conv) &&
        conv.git_presentation() is None {
        probe_branch(
          dispatch,
          toggled,
          conv.device,
          conv.session_id,
          toggled.conversation_root(conv),
        )
      } else {
        (@cmd.none, toggled)
      }
    }
    ChooseWorktreeMode(wants_worktree) => {
      let closed = { ..model, select_menu: None, }
      guard closed.active_conversation() is Some(conv) &&
        closed.can_choose_launch_mode(conv) &&
        conv.checkout_location is Project(..) else {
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
        @cloud.SetDraftGithubResource(Some((repo, branch))),
        { ..closed, github_import: next_picker, },
      )
      (cmd, next)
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
fn render_tray_environment_popover(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  ssh_open : Bool,
) -> @html.Html {
  let locale = model.locale
  let emit = dispatch.map(m => SessionTray(m))
  let is_cloud = model.cloud_selected() || model.cloud_new_session_pending
  let primary_items : Array[@html.Html] = []

  // 1. This Computer (or connected relay devices on browser relay)
  if model.is_desktop || model.is_local_console() {
    let selected = !is_cloud && model.focused is Local
    primary_items.push(
      @html.button(
        type_="button",
        class=if selected {
          "session-tray-option selected"
        } else {
          "session-tray-option"
        },
        attrs=@html.Attrs::build().on_mouseenter(_ => {
          if ssh_open {
            emit(ScheduleCloseEnvironmentSsh)
          } else {
            @cmd.none
          }
        }),
        on_click=emit(ChooseLocalEnvironment),
        [
          @html.span(
            class="session-tray-option-icon",
            @icons.icon(@icons.icon_laptop),
          ),
          @html.div(class="session-tray-option-body", [
            @html.div(
              class="session-tray-option-title",
              @source_selector.local_label(locale),
            ),
            @html.div(
              class="session-tray-option-desc",
              tray_text(
                locale, "Runs on this machine", "在此电脑本地运行", "在此電腦本機執行",
                "このコンピュータで実行", "Se ejecuta en este equipo",
              ),
            ),
          ]),
          if selected {
            @html.span(
              class="session-tray-option-check",
              @icons.icon(@icons.icon_check),
            )
          } else {
            @html.nothing
          },
        ],
      ),
    )
  } else {
    for device in model.devices {
      if device.state is Some(dev) && dev.online {
        let selected = !is_cloud && model.focused == device.channel
        let host_id = match device.channel {
          Remote(id) => id
          Local => "host"
        }
        primary_items.push(
          @html.button(
            type_="button",
            class=if selected {
              "session-tray-option selected"
            } else {
              "session-tray-option"
            },
            on_click=if device.channel is Local {
              emit(ChooseLocalEnvironment)
            } else {
              emit(ChooseSshEnvironment(host_id))
            },
            [
              @html.span(
                class="session-tray-option-icon",
                @icons.icon(@icons.icon_laptop),
              ),
              @html.div(class="session-tray-option-body", [
                @html.div(class="session-tray-option-title", device.name),
                @html.div(
                  class="session-tray-option-desc",
                  device.hostname.unwrap_or(""),
                ),
              ]),
              if selected {
                @html.span(
                  class="session-tray-option-check",
                  @icons.icon(@icons.icon_check),
                )
              } else {
                @html.nothing
              },
            ],
          ),
        )
      }
    }
  }

  // 2. Cloud
  let cloud_desc = if model.account is Some(_) {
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
    @html.button(
      type_="button",
      class=if is_cloud {
        "session-tray-option selected"
      } else {
        "session-tray-option"
      },
      attrs=@html.Attrs::build().on_mouseenter(_ => {
        if ssh_open {
          emit(SetEnvironmentSshOpen(false))
        } else {
          @cmd.none
        }
      }),
      on_click=emit(ChooseCloudEnvironment),
      [
        @html.span(
          class="session-tray-option-icon",
          @icons.icon(@icons.icon_cloud),
        ),
        @html.div(class="session-tray-option-body", [
          @html.div(class="session-tray-option-title", "Cloud"),
          @html.div(class="session-tray-option-desc", cloud_desc),
        ]),
        if is_cloud {
          @html.span(
            class="session-tray-option-check",
            @icons.icon(@icons.icon_check),
          )
        } else {
          @html.nothing
        },
      ],
    ),
  )

  // 3. SSH Host ▸ (Desktop native SSH)
  if model.is_desktop {
    let ssh_active = !is_cloud && model.focused is Remote(_)
    let mut ssh_btn_class = "session-tray-option"
    if ssh_open {
      ssh_btn_class += " active-sub"
    }
    if ssh_active {
      ssh_btn_class += " selected"
    }
    primary_items.push(@html.div(class="session-tray-divider", @html.nothing))
    primary_items.push(
      @html.button(
        type_="button",
        class=ssh_btn_class,
        attrs=@html.Attrs::build().on_mouseenter(_ => {
          if !ssh_open {
            emit(SetEnvironmentSshOpen(true))
          } else {
            emit(KeepEnvironmentSshOpen)
          }
        }),
        on_click=emit(SetEnvironmentSshOpen(!ssh_open)),
        [
          @html.span(
            class="session-tray-option-icon",
            @icons.icon(@icons.icon_server),
          ),
          @html.div(class="session-tray-option-body", [
            @html.div(
              class="session-tray-option-title",
              tray_text(
                locale, "SSH Host", "SSH 远程主机", "SSH 遠端主機", "SSH ホスト",
                "Host SSH",
              ),
            ),
            @html.div(
              class="session-tray-option-desc",
              tray_text(
                locale, "Runs on a remote Linux machine", "在远程 SSH 主机上运行",
                "在遠端 SSH 主機上執行", "リモート SSH マシンで実行",
                "Se ejecuta en un servidor SSH remoto",
              ),
            ),
          ]),
          @html.span(
            class="session-tray-option-arrow",
            @icons.icon(@icons.icon_chevron_right),
          ),
        ],
      ),
    )
  }

  let panes : Array[@html.Html] = [
    @html.div(class="menu-surface session-tray-pane", primary_items),
  ]

  if model.is_desktop && ssh_open {
    let ssh_rows : Array[@html.Html] = [
      @html.div(
        class="session-tray-section-title",
        @settings.text(locale, SshHosts),
      ),
    ]
    if model.ssh_ui.hosts.is_empty() {
      ssh_rows.push(
        @html.div(class="session-tray-empty", ssh_text(locale, NoHosts)),
      )
    } else {
      for host in model.ssh_ui.hosts {
        let online = model.ssh_online(host.id)
        let progress = model.ssh_ui.connecting.get(host.id)
        let selected = !is_cloud && model.focused == Remote(host.id)
        let status_label = match progress {
          Some(phase) => phase.text(locale)
          None =>
            if online {
              ssh_text(locale, Connected)
            } else {
              ssh_text(locale, Disconnected)
            }
        }
        ssh_rows.push(
          @html.button(
            type_="button",
            class=if selected {
              "session-tray-option selected"
            } else {
              "session-tray-option"
            },
            on_click=emit(ChooseSshEnvironment(host.id)),
            [
              @html.span(
                class=if online {
                  "session-tray-status-dot online"
                } else {
                  "session-tray-status-dot offline"
                },
                "",
              ),
              @html.div(class="session-tray-option-body", [
                @html.div(
                  class="session-tray-option-title",
                  host.display_label(),
                ),
                @html.div(
                  class="session-tray-option-desc",
                  host.connection_label() + " · " + status_label,
                ),
              ]),
              if selected {
                @html.span(
                  class="session-tray-option-check",
                  @icons.icon(@icons.icon_check),
                )
              } else {
                @html.nothing
              },
            ],
          ),
        )
      }
    }
    ssh_rows.push(@html.div(class="session-tray-divider", @html.nothing))
    ssh_rows.push(
      @html.button(
        type_="button",
        class="session-tray-option compact action-link",
        on_click=emit(AddSshHost),
        [
          @html.span(
            class="session-tray-option-icon",
            @icons.icon(@icons.icon_add),
          ),
          @html.span(
            class="session-tray-option-title",
            ssh_text(locale, AddHost),
          ),
        ],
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
) -> @html.Html {
  let locale = model.locale
  let tray_emit = dispatch.map(m => SessionTray(m))
  let gh_emit = dispatch.map(m => GithubImport(m))
  let current_gh = if model.cloud_selected() || model.cloud_new_session_pending {
    model.cloud.draft_github_resource().map(pair => pair.0)
  } else {
    None
  }

  if model.cloud_account() is None {
    let signing_in = model.is_desktop && model.account_controls.login is Some(_)
    return @html.div(
      class="menu-surface session-tray-pane session-tray-subpane session-tray-github-pane",
      attrs=@html.Attrs::build().on_mouseenter(_ => {
        tray_emit(KeepProjectGithubOpen)
      }),
      [
        @html.div(
          class="session-tray-section-title",
          @sidebar_messages.text(locale, ImportGithub),
        ),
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
      ],
    )
  }

  guard model.github_import is Some(p) else {
    return @html.div(
      class="menu-surface session-tray-pane session-tray-subpane session-tray-github-pane",
      attrs=@html.Attrs::build().on_mouseenter(_ => {
        tray_emit(KeepProjectGithubOpen)
      }),
      [
        @html.div(
          class="session-tray-empty",
          github_text(
            locale, "Loading…", "正在加载…", "載入中…", "読み込み中…",
            "Cargando…",
          ),
        ),
      ],
    )
  }

  let busy = p.busy is Some(_)
  let refresh_label = @sidebar_messages.text(locale, Refresh)
  let refresh_btn = @rui.button(
    variant=Ghost,
    size=IconSm,
    disabled=busy || p.loading_repos,
    title=refresh_label,
    attrs=@html.Attrs::build().aria_label(refresh_label),
    on_click=gh_emit(Refresh),
    @icons.icon(@icons.icon_sync),
  )

  let rows : Array[@html.Html] = [
    @html.div(class="session-tray-subpane-header", [
      @html.span(
        class="session-tray-section-title",
        tray_text(
          locale, "GitHub Repositories", "GitHub 仓库", "GitHub 儲存庫", "GitHub リポジトリ",
          "Repositorios de GitHub",
        ),
      ),
      refresh_btn,
    ]),
  ]

  if p.connected {
    let owners : Array[(String, String)] = [
      (
        "",
        github_text(
          locale, "All owners", "全部所有者", "所有擁有者", "すべての所有者",
          "Todos los propietarios",
        ),
      ),
    ]
    if !p.login.is_empty() {
      owners.push((p.login, p.login))
    }
    let seen = Set([p.login])
    for r in p.repos {
      if !seen.contains(r.owner) {
        seen.insert(r.owner)
        owners.push((r.owner, r.owner))
      }
    }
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
    rows.push(
      @html.div(class="session-tray-filter-row", [
        @html.div(class="session-tray-owner-picker", [
          @html.span(
            class="session-tray-owner-label ellipsis-label",
            current_owner_display,
          ),
          @html.span(
            class="session-tray-pill-caret",
            @icons.icon(@icons.icon_chevron_down),
          ),
          @html.select(
            class="session-tray-owner-select",
            disabled=busy,
            on_change=gh_emit.map(owner => Owner(owner)),
            attrs=@html.Attrs::build().aria_label(owner_label),
            owners.map(o => {
              @html.option(value=o.0, selected=o.0 == p.owner, o.1)
            }),
          ),
        ]),
        @html.div(class="session-tray-search-box", [
          @html.span(
            class="session-tray-search-icon",
            @icons.icon(@icons.icon_search),
          ),
          @html.input(
            input_type=@html.InputType::Text,
            class="session-tray-search-input",
            placeholder=filter_placeholder,
            value=p.query,
            on_input=gh_emit.map(q => Search(q)),
            attrs=@html.Attrs::build()
              .aria_label(filter_placeholder)
              .disabled(busy),
          ),
        ]),
      ]),
    )
    let q = p.query.to_lower()
    let filtered = p.repos.filter(r => {
      (p.owner.is_empty() || p.owner == r.owner) &&
      (q.is_empty() || r.full_name.to_lower().contains(q))
    })
    let repo_buttons : Array[@html.Html] = []
    for r in filtered {
      let selected = current_gh == Some(r.full_name)
      repo_buttons.push(
        @html.button(
          type_="button",
          class=if selected {
            "session-tray-option compact selected"
          } else {
            "session-tray-option compact"
          },
          disabled=busy,
          on_click=tray_emit(ChooseGithubRepo(r)),
          [
            @html.span(
              class="session-tray-option-icon",
              @icons.icon(@icons.icon_github),
            ),
            @html.span(
              class="session-tray-option-title ellipsis-label",
              r.full_name,
            ),
            if selected {
              @html.span(
                class="session-tray-option-check",
                @icons.icon(@icons.icon_check),
              )
            } else {
              @html.nothing
            },
          ],
        ),
      )
    }
    if repo_buttons.is_empty() {
      repo_buttons.push(
        @html.div(
          class="session-tray-empty",
          if p.loading_repos {
            github_text(
              locale, "Loading…", "正在加载…", "載入中…", "読み込み中…",
              "Cargando…",
            )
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
    rows.push(
      @html.div(
        class="session-tray-empty",
        github_text(
          locale, "Loading…", "正在加载…", "載入中…", "読み込み中…",
          "Cargando…",
        ),
      ),
    )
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

  let has_auth_footer = (p.authorize is Some(_) && p.connected) ||
    p.sso is Some(_)
  if has_auth_footer {
    rows.push(@html.div(class="session-tray-divider", @html.nothing))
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

  @html.div(
    class="menu-surface session-tray-pane session-tray-subpane session-tray-github-pane",
    attrs=@html.Attrs::build().on_mouseenter(_ => {
      tray_emit(KeepProjectGithubOpen)
    }),
    rows,
  )
}

///|
fn render_tray_project_popover(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  query : String,
  github_open : Bool,
) -> @html.Html {
  let locale = model.locale
  let emit = dispatch.map(m => SessionTray(m))
  let is_cloud = model.cloud_selected() || model.cloud_new_session_pending
  let primary : Array[@html.Html] = []

  if is_cloud {
    let no_project_selected = model.cloud.draft_github_resource() is None
    primary.push(
      @html.button(
        type_="button",
        class=if no_project_selected {
          "session-tray-option selected"
        } else {
          "session-tray-option"
        },
        attrs=@html.Attrs::build().on_mouseenter(_ => {
          if github_open {
            emit(ScheduleCloseProjectGithub)
          } else {
            @cmd.none
          }
        }),
        on_click=emit(ChooseCloudNoProject),
        [
          @html.span(
            class="session-tray-option-icon",
            @icons.icon(@icons.icon_comment_discussion),
          ),
          @html.div(class="session-tray-option-body", [
            @html.div(
              class="session-tray-option-title",
              tray_text(
                locale, "No Project", "无特定项目", "無特定專案", "プロジェクトなし",
                "Sin proyecto",
              ),
            ),
            @html.div(
              class="session-tray-option-desc",
              tray_text(
                locale, "Clean Cloud sandbox environment", "纯净云端沙箱环境",
                "純淨雲端沙箱環境", "クリーンなクラウド環境",
                "Entorno limpio en la nube",
              ),
            ),
          ]),
          if no_project_selected {
            @html.span(
              class="session-tray-option-check",
              @icons.icon(@icons.icon_check),
            )
          } else {
            @html.nothing
          },
        ],
      ),
    )
    primary.push(@html.div(class="session-tray-divider", @html.nothing))
  } else {
    let channel = model.focused
    let projects = model.host_projects_for_channel(channel)
    let search_placeholder = tray_text(
      locale, "Search projects…", "搜索项目…", "搜尋專案…", "プロジェクトを検索…",
      "Buscar proyectos…",
    )
    primary.push(
      @html.div(class="session-tray-search-box", [
        @html.span(
          class="session-tray-search-icon",
          @icons.icon(@icons.icon_search),
        ),
        @html.input(
          input_type=@html.InputType::Text,
          class="session-tray-search-input",
          value=query,
          placeholder=search_placeholder,
          on_input=emit.map(q => SetProjectQuery(q)),
          attrs=@html.Attrs::build()
            .aria_label(search_placeholder)
            .autofocus(true),
        ),
      ]),
    )
    let q = query.trim().to_lower()
    let current_project = model.active_conversation().map(c => c.project())
    let project_rows : Array[@html.Html] = []
    for uri in projects {
      let label = @resource.label(uri)
      if q.is_empty() ||
        label.to_lower().contains(q) ||
        uri.path.to_lower().contains(q) {
        let selected = current_project == Some(uri)
        project_rows.push(
          @html.button(
            type_="button",
            class=if selected {
              "session-tray-option compact selected"
            } else {
              "session-tray-option compact"
            },
            title=uri.path,
            attrs=@html.Attrs::build().on_mouseenter(_ => {
              if github_open {
                emit(ScheduleCloseProjectGithub)
              } else {
                @cmd.none
              }
            }),
            on_click=emit(ChooseHostProject(channel, uri)),
            [
              @html.span(
                class="session-tray-option-icon",
                @icons.icon(@icons.icon_folder),
              ),
              @html.div(class="session-tray-option-body", [
                @html.div(
                  class="session-tray-option-title ellipsis-label",
                  label,
                ),
                @html.div(
                  class="session-tray-option-desc ellipsis-label",
                  uri.path,
                ),
              ]),
              if selected {
                @html.span(
                  class="session-tray-option-check",
                  @icons.icon(@icons.icon_check),
                )
              } else {
                @html.nothing
              },
            ],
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
    primary.push(@html.div(class="session-tray-divider", @html.nothing))
  }

  // From GitHub ▸ cascading submenu trigger
  let gh_active = is_cloud && model.cloud.draft_github_resource() is Some(_)
  let mut gh_btn_class = "session-tray-option"
  if github_open {
    gh_btn_class += " active-sub"
  }
  if gh_active {
    gh_btn_class += " selected"
  }
  primary.push(
    @html.button(
      type_="button",
      class=gh_btn_class,
      attrs=@html.Attrs::build().on_mouseenter(_ => {
        if !github_open {
          emit(SetProjectGithubOpen(true))
        } else {
          emit(KeepProjectGithubOpen)
        }
      }),
      on_click=emit(SetProjectGithubOpen(!github_open)),
      [
        @html.span(
          class="session-tray-option-icon",
          @icons.icon(@icons.icon_github),
        ),
        @html.div(class="session-tray-option-body", [
          @html.div(
            class="session-tray-option-title",
            tray_text(
              locale, "From GitHub", "从 GitHub 仓库导入", "從 GitHub 儲存庫匯入",
              "GitHub リポジトリから", "Desde GitHub",
            ),
          ),
          if !is_cloud {
            @html.div(
              class="session-tray-option-desc",
              tray_text(
                locale, "Switches to Cloud sandbox", "在云端沙箱检出运行",
                "在雲端沙箱檢出執行", "Cloud サンドボックスで実行",
                "Ejecutar en el entorno Cloud",
              ),
            )
          } else {
            @html.nothing
          },
        ]),
        @html.span(
          class="session-tray-option-arrow",
          @icons.icon(@icons.icon_chevron_right),
        ),
      ],
    ),
  )

  // Import conversation… (for Cloud environment)
  if is_cloud {
    primary.push(@html.div(class="session-tray-divider", @html.nothing))
    primary.push(
      @html.button(
        type_="button",
        class="session-tray-option compact action-link",
        disabled=model.cloud_account() is None,
        attrs=@html.Attrs::build().on_mouseenter(_ => {
          if github_open {
            emit(ScheduleCloseProjectGithub)
          } else {
            @cmd.none
          }
        }),
        on_click=emit(ImportCloudConversation),
        [
          @html.span(
            class="session-tray-option-icon",
            @icons.icon(@icons.icon_chat_import),
          ),
          @html.span(
            class="session-tray-option-title",
            @sidebar_messages.text(locale, ImportConversation),
          ),
        ],
      ),
    )
  }

  // + New Project… (for Host environments)
  if !is_cloud && model.work_available() {
    primary.push(
      @html.button(
        type_="button",
        class="session-tray-option compact action-link",
        attrs=@html.Attrs::build().on_mouseenter(_ => {
          if github_open {
            emit(ScheduleCloseProjectGithub)
          } else {
            @cmd.none
          }
        }),
        on_click=emit(NewProject(model.focused)),
        [
          @html.span(
            class="session-tray-option-icon",
            @icons.icon(@icons.icon_add),
          ),
          @html.span(
            class="session-tray-option-title",
            tray_text(
              locale, "New Project…", "新建 / 添加项目…", "新增專案…",
              "新しいプロジェクト…", "Nuevo proyecto…",
            ),
          ),
        ],
      ),
    )
  }

  let panes : Array[@html.Html] = [
    @html.div(class="menu-surface session-tray-pane", primary),
  ]
  if github_open {
    panes.push(render_tray_github_subpane(dispatch, model))
  }
  @html.div(class="session-tray-popover", panes)
}

///|
fn render_tray_branch_popover(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> @html.Html {
  let locale = model.locale
  let emit = dispatch.map(m => SessionTray(m))
  let is_cloud = model.cloud_selected() || model.cloud_new_session_pending

  if is_cloud {
    guard model.cloud.draft_github_resource()
      is Some((repo_name, active_branch)) else {
      return @html.nothing
    }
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
    ]
    let branch_btns : Array[@html.Html] = []
    for b in branches {
      let selected = b == active_branch
      branch_btns.push(
        @html.button(
          type_="button",
          class=if selected {
            "session-tray-option compact selected"
          } else {
            "session-tray-option compact"
          },
          on_click=emit(ChooseGithubBranch(b)),
          [
            @html.span(
              class="session-tray-option-icon",
              @icons.icon(@icons.icon_git_branch),
            ),
            @html.span(class="session-tray-option-title ellipsis-label", b),
            if selected {
              @html.span(
                class="session-tray-option-check",
                @icons.icon(@icons.icon_check),
              )
            } else {
              @html.nothing
            },
          ],
        ),
      )
    }
    rows.push(@html.div(class="session-tray-scroll-list", branch_btns))
    if has_more {
      rows.push(@html.div(class="session-tray-divider", @html.nothing))
      rows.push(
        @html.button(
          type_="button",
          class="session-tray-option action-link",
          disabled=busy,
          on_click=dispatch(GithubImport(MoreBranches)),
          [
            @html.span(
              class="session-tray-option-title",
              github_text(
                locale, "Load more branches", "加载更多分支", "載入更多分支",
                "ブランチをさらに読み込む", "Cargar más ramas",
              ),
            ),
          ],
        ),
      )
    }
    return @html.div(class="session-tray-popover", [
      @html.div(class="menu-surface session-tray-pane", rows),
    ])
  }

  guard model.active_conversation() is Some(conv) else { return @html.nothing }
  let is_worktree = conv.worktree_mode
  let branch_note = if conv.shows_git_chip() { conv.branch } else { None }
  let rows : Array[@html.Html] = [
    @html.div(
      class="session-tray-section-title",
      tray_text(
        locale, "Workspace Mode", "工作区模式", "工作區模式", "ワークスペースモード",
        "Modo de espacio de trabajo",
      ),
    ),
    @html.button(
      type_="button",
      class=if !is_worktree {
        "session-tray-option selected"
      } else {
        "session-tray-option"
      },
      on_click=emit(ChooseWorktreeMode(false)),
      [
        @html.span(
          class="session-tray-option-icon",
          @icons.icon(@icons.icon_folder),
        ),
        @html.div(class="session-tray-option-body", [
          @html.div(
            class="session-tray-option-title",
            tray_text(
              locale, "Local", "本地目录", "本地目錄", "ローカル", "Local",
            ),
          ),
          @html.div(
            class="session-tray-option-desc",
            tray_text(
              locale, "Modify the current checkout directly", "直接在当前目录中修改",
              "直接在目前目錄中修改", "現在のディレクトリで直接作業",
              "Modificar la copia actual directamente",
            ),
          ),
        ]),
        if !is_worktree {
          @html.span(
            class="session-tray-option-check",
            @icons.icon(@icons.icon_check),
          )
        } else {
          @html.nothing
        },
      ],
    ),
    @html.button(
      type_="button",
      class=if is_worktree {
        "session-tray-option selected"
      } else {
        "session-tray-option"
      },
      on_click=emit(ChooseWorktreeMode(true)),
      [
        @html.span(
          class="session-tray-option-icon",
          @icons.icon(@icons.icon_worktree),
        ),
        @html.div(class="session-tray-option-body", [
          @html.div(
            class="session-tray-option-title",
            tray_text(
              locale, "New worktree", "新建工作树", "新建工作樹", "新規ワークツリー",
              "Nuevo worktree",
            ),
          ),
          @html.div(
            class="session-tray-option-desc",
            tray_text(
              locale, "Isolated Git worktree for this session", "创建隔离的 Git Worktree",
              "建立隔離的 Git Worktree", "分離された Git ワークツリーを作成",
              "Crear un worktree de Git aislado",
            ),
          ),
        ]),
        if is_worktree {
          @html.span(
            class="session-tray-option-check",
            @icons.icon(@icons.icon_check),
          )
        } else {
          @html.nothing
        },
      ],
    ),
  ]
  if branch_note is Some(branch) {
    rows.push(@html.div(class="session-tray-divider", @html.nothing))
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

  // --- Menu 1: Environment ---
  let env_open = model.select_menu is Some(TrayEnvironmentMenu(..))
  let (env_icon, env_label, env_dot) : (() -> @html.Html, String, Bool?) = if is_cloud {
    (@icons.icon_cloud, "Cloud", None)
  } else {
    match model.focused {
      Local => (@icons.icon_laptop, @source_selector.local_label(locale), None)
      Remote(id) =>
        if model.is_desktop {
          (
            @icons.icon_server,
            model.host_device_display_name(Remote(id)),
            Some(model.ssh_online(id)),
          )
        } else {
          (@icons.icon_laptop, model.host_device_display_name(Remote(id)), None)
        }
    }
  }
  let env_aria = tray_text(
    locale,
    "Choose environment, current environment " + env_label,
    "选择环境，当前环境为 " + env_label,
    "選擇環境，當前環境為 " + env_label,
    "環境を選択、現在の環境：" + env_label,
    "Elegir entorno, entorno actual " + env_label,
  )
  let menu1_children : Array[@html.Html] = [
    @html.button(
      type_="button",
      id="session-tray-env-trigger",
      class=if env_open {
        "session-tray-pill open"
      } else {
        "session-tray-pill"
      },
      attrs=@html.Attrs::build()
        .aria_label(env_aria)
        .aria_expanded(env_open.to_string()),
      on_click=emit(ToggleEnvironmentMenu),
      [
        @html.span(class="session-tray-pill-icon", @icons.icon(env_icon)),
        @html.span(class="session-tray-pill-label ellipsis-label", env_label),
        match env_dot {
          Some(online) =>
            @html.span(
              class=if online {
                "session-tray-status-dot online"
              } else {
                "session-tray-status-dot offline"
              },
              "",
            )
          None => @html.nothing
        },
        @html.span(
          class="session-tray-pill-caret",
          @icons.icon(@icons.icon_chevron_down),
        ),
      ],
    ),
  ]
  if model.select_menu is Some(TrayEnvironmentMenu(ssh_open~, ..)) {
    menu1_children.push(
      render_tray_environment_popover(dispatch, model, ssh_open),
    )
  }

  // --- Menu 2: Project / From GitHub ---
  let proj_open = model.select_menu is Some(TrayProjectMenu(..))
  let (proj_icon, proj_label, proj_muted) : (() -> @html.Html, String, Bool) = if is_cloud {
    match model.cloud.draft_github_resource() {
      Some((repo, _)) => (@icons.icon_github, repo, false)
      None =>
        (
          @icons.icon_comment_discussion,
          tray_text(
            locale, "No Project", "无特定项目", "無特定專案", "プロジェクトなし",
            "Sin proyecto",
          ),
          true,
        )
    }
  } else {
    match model.active_conversation().map(c => c.project()) {
      Some(uri) => (@icons.icon_folder, @resource.label(uri), false)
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
  let mut menu2_btn_class = "session-tray-pill"
  if proj_muted {
    menu2_btn_class += " muted"
  }
  if proj_open {
    menu2_btn_class += " open"
  }
  let proj_aria = tray_text(
    locale,
    "Choose project, current project " + proj_label,
    "选择项目，当前项目为 " + proj_label,
    "選擇專案，當前專案為 " + proj_label,
    "プロジェクトを選択、現在のプロジェクト：" + proj_label,
    "Elegir proyecto, proyecto actual " + proj_label,
  )
  let menu2_children : Array[@html.Html] = [
    @html.button(
      type_="button",
      id="session-tray-project-trigger",
      class=menu2_btn_class,
      attrs=@html.Attrs::build()
        .aria_label(proj_aria)
        .aria_expanded(proj_open.to_string()),
      on_click=emit(ToggleProjectMenu),
      [
        @html.span(class="session-tray-pill-icon", @icons.icon(proj_icon)),
        @html.span(class="session-tray-pill-label ellipsis-label", proj_label),
        @html.span(
          class="session-tray-pill-caret",
          @icons.icon(@icons.icon_chevron_down),
        ),
      ],
    ),
  ]
  if model.select_menu is Some(TrayProjectMenu(query~, github_open~, ..)) {
    menu2_children.push(
      render_tray_project_popover(dispatch, model, query, github_open),
    )
  }

  let slots : Array[@html.Html] = [
    @html.div(class="session-tray-menu-slot", menu1_children),
    @html.div(class="session-tray-menu-slot", menu2_children),
  ]

  // --- Menu 3: Worktree / Branch ---
  let branch_open = model.select_menu is Some(TrayBranchMenu)
  if is_cloud {
    if model.cloud.draft_github_resource() is Some((_, branch)) {
      let branch_aria = tray_text(
        locale,
        "Choose branch, current branch " + branch,
        "选择分支，当前分支为 " + branch,
        "選擇分支，當前分支為 " + branch,
        "ブランチを選択、現在のブランチ：" + branch,
        "Elegir rama, rama actual " + branch,
      )
      let menu3_children : Array[@html.Html] = [
        @html.button(
          type_="button",
          id="session-tray-branch-trigger",
          class=if branch_open {
            "session-tray-pill open"
          } else {
            "session-tray-pill"
          },
          attrs=@html.Attrs::build()
            .aria_label(branch_aria)
            .aria_expanded(branch_open.to_string()),
          on_click=emit(ToggleBranchMenu),
          [
            @html.span(
              class="session-tray-pill-icon",
              @icons.icon(@icons.icon_git_branch),
            ),
            @html.span(class="session-tray-pill-label ellipsis-label", branch),
            @html.span(
              class="session-tray-pill-caret",
              @icons.icon(@icons.icon_chevron_down),
            ),
          ],
        ),
      ]
      if branch_open {
        menu3_children.push(render_tray_branch_popover(dispatch, model))
      }
      slots.push(@html.div(class="session-tray-menu-slot", menu3_children))
    }
  } else if model.active_conversation() is Some(conv) &&
    model.worktree_control(conv) is Some(wt) &&
    wt.enabled &&
    !(wt.choice is @composer.BoundWorktree(_)) {
    let mode_label = if wt.choice is @composer.FreshWorktree {
      tray_text(
        locale, "New worktree", "新建工作树", "新建工作樹", "新規ワークツリー",
        "Nuevo worktree",
      )
    } else {
      tray_text(
        locale, "Local", "本地目录", "本地目錄", "ローカル", "Local",
      )
    }
    let full_label = if conv.shows_git_chip() && conv.branch is Some(branch) {
      mode_label + " · " + branch
    } else {
      mode_label
    }
    let wt_icon = if wt.choice is @composer.FreshWorktree {
      @icons.icon_worktree
    } else if conv.shows_git_chip() && conv.branch is Some(_) {
      @icons.icon_git_branch
    } else {
      @icons.icon_folder
    }
    let wt_aria = tray_text(
      locale,
      "Choose worktree or branch, current " + full_label,
      "选择工作树或分支，当前为 " + full_label,
      "選擇工作樹或分支，當前為 " + full_label,
      "ワークツリーまたはブランチを選択、現在：" +
      full_label,
      "Elegir worktree o rama, actual " + full_label,
    )
    let menu3_children : Array[@html.Html] = [
      @html.button(
        type_="button",
        id="session-tray-branch-trigger",
        class=if branch_open {
          "session-tray-pill open"
        } else {
          "session-tray-pill"
        },
        attrs=@html.Attrs::build()
          .aria_label(wt_aria)
          .aria_expanded(branch_open.to_string()),
        on_click=emit(ToggleBranchMenu),
        [
          @html.span(class="session-tray-pill-icon", @icons.icon(wt_icon)),
          @html.span(class="session-tray-pill-label ellipsis-label", full_label),
          @html.span(
            class="session-tray-pill-caret",
            @icons.icon(@icons.icon_chevron_down),
          ),
        ],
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
