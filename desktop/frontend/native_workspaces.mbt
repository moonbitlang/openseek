///|
/// The mobile wire format puts all device groups under "projects".
/// Only this adapter groups independent conversations by host.
#derive(Eq)
priv struct NativeWorkspaceGroup {
  id : @project.Id
  label : String
  current : Bool
  can_start : Bool
  conversations : Array[@conversation.Input]
}

///|
#derive(Eq)
priv struct NativeWorkspacesInput {
  account : String?
  account_epoch : Int32
  devices : Array[NativeWorkspaceDevice]
  projects : Array[NativeWorkspaceGroup]
  loading : Bool
  error : String?
  busy : Bool
  generation : Int32
  in_workspace : Bool
}

///|
fn Model::native_workspaces_input(
  self : Model,
  overview : SidebarHostOverview,
) -> NativeWorkspacesInput {
  let account = if self.console.auth is AuthSignedIn(..) {
    self.account.map(account => account.user.user_id)
  } else {
    None
  }
  let devices : Array[NativeWorkspaceDevice] = []
  let projects : Array[NativeWorkspaceGroup] = []
  if account is Some(_) {
    for device in self.devices {
      guard device.channel is Remote(_) else { continue }
      // A held channel can reconnect after the last roster response.
      let online = device.is_online() || device.bridge() is Some(Connected)
      devices.push(device.workspace_device(self.locale, online~))
      guard online && !(device.bridge() is Some(HostIncompatible)) else {
        continue
      }
      let channel = device.channel.uri_authority()
      for row in overview.groups {
        if row.id.channel == channel {
          projects.push({
            id: row.id,
            label: row.label,
            current: row.activation is Some(_),
            can_start: row.can_start,
            conversations: row.conversations,
          })
        }
      }
      guard device.state is Some(dev) &&
        dev.conversation_workspace is Some(store) else {
        continue
      }
      let loose = overview.independent.filter(pair => {
        pair.1.id.channel == channel
      })
      if loose.is_empty() {
        continue
      }
      projects.push({
        id: @project.Id(source="openseek.projects", channel~, root=store.path),
        label: @sidebar_messages.text(self.locale, NoProjectChats),
        current: self.work_sidebar_chat_activation(dev) is Some(_) &&
        dev.active_store == Some(store),
        can_start: self.can_start_work_chat(dev),
        conversations: ordered_conversations(loose),
      })
    }
  }
  {
    account,
    account_epoch: self.account_epoch,
    devices,
    projects,
    loading: self.console.roster_sync.loading(),
    error: self.workspace_roster_error(),
    busy: self.console.busy,
    generation: self.console.roster_request_generation,
    in_workspace: !self.cloud_selected(),
  }
}

///|
fn NativeWorkspacesInput::snapshot(
  self : NativeWorkspacesInput,
  limits : Map[@project.Id, Int32],
) -> NativeWorkspacesSnapshot {
  guard self.account is Some(account) else { return Unavailable }
  let projects : Array[NativeWorkspaceProject] = []
  for project in self.projects {
    let limit = limits.get(project.id).unwrap_or(@project.PreviewLimit)
    let visible = @project.preview_visibility(limit, project.conversations)
    let chats : Array[NativeWorkspaceChat] = []
    let mut more = false
    for i, row in project.conversations {
      if visible(i) {
        chats.push({
          session: row.id.conversation,
          title: row.label,
          worktree: row.worktree,
          current: row.active,
          can_open: row.openable,
        })
      } else {
        more = true
      }
    }
    projects.push({
      id: { account, channel: project.id.channel, root: project.id.root, },
      title: project.label,
      current: project.current,
      can_create: project.can_start,
      chats,
      has_more: more,
    })
  }
  Catalog(
    account~,
    devices=self.devices,
    projects~,
    loading=self.loading,
    can_refresh=!self.busy && !self.loading,
    error=self.error,
    in_workspace=self.in_workspace,
  )
}

///|
priv suberror NativeWorkspacesBinding {
  NativeWorkspacesBinding(NativeWorkspacesInput)
}

///|
fn native_workspaces_subscription(
  model : Model,
  overview : SidebarHostOverview,
  emit : @cmd.Emit[Msg],
  publish : (Json) -> Unit,
) -> @sub.Sub {
  @crash_page.until_crash(
    "native-workspaces",
    NativeWorkspacesBinding(model.native_workspaces_input(overview)),
    (payload, scheduler) => {
      guard payload is NativeWorkspacesBinding(initial) else { return None }
      let mut current = initial
      let limits : Map[@project.Id, Int32] = Map([])
      let mut last : (Int32, NativeWorkspacesSnapshot)? = None
      fn present() {
        let state = current.snapshot(limits)
        if last != Some((current.account_epoch, state)) {
          last = Some((current.account_epoch, state))
          publish(state.encode(scope=current.account_epoch.to_string()))
        }
      }
      // Wait for the actual roster request even if its reply contains identical devices.
      let mut pending : (Int32, (Bool) -> Unit)? = None
      fn finish(result : Bool) {
        if pending is Some((_, resolve)) {
          pending = None
          resolve(result)
        }
      }
      fn perform(
        target : @mobile_shell.WorkspaceProjectId,
        action : @mobile_shell.ProjectAction,
        done : (@mobile_shell.Outcome) -> Unit,
      ) -> Bool {
        let { account, channel, root, } = target
        guard current.account == Some(account) &&
          current.projects
          .iter()
          .find_first(p => p.id.channel == channel && p.id.root == root)
          is Some(project) else {
          return false
        }
        let limit = limits.get(project.id).unwrap_or(@project.PreviewLimit)
        let epoch = current.account_epoch
        let dispatcher : SidebarDispatcher = {
          emit: @cmd.Emit(msg => {
            emit(
              MobileAction(
                model => {
                  guard @mobile_shell.allows(Workspaces) &&
                    model.account_epoch == epoch &&
                    model.console.auth is AuthSignedIn(..) &&
                    model.account is Some(identity) &&
                    identity.user.user_id == account &&
                    model.native_workspaces_input(model.sidebar_host_overview()).projects
                    .iter()
                    .find_first(row => row.id == project.id)
                    is Some(live) else {
                    return false
                  }
                  match action {
                    NewConversation => live.can_start
                    OpenConversation(session~) =>
                      live.conversations.any(row => {
                        row.id.conversation == session && row.openable
                      })
                    ShowMore => false
                  }
                },
                msg,
                done,
              ),
            )
          }),
        }
        match action {
          NewConversation => {
            guard project.can_start else { return false }
            scheduler.add(dispatcher.project_new(project.id))
          }
          OpenConversation(session~) => {
            let visible = @project.preview_visibility(
              limit,
              project.conversations,
            )
            for i, row in project.conversations {
              if row.id.conversation == session && row.openable && visible(i) {
                scheduler.add(dispatcher.conversation_open(row.id))
                return true
              }
            }
            return false
          }
          ShowMore => {
            let next = @project.next_preview_limit(limit, project.conversations)
            guard next > limit else { return false }
            limits[project.id] = next
            present()
            done(Completed)
          }
        }
        true
      }
      let close = @mobile_shell.workspaces.bind((cmd, done) => {
        guard cmd.scope == current.account_epoch.to_string() else {
          return false
        }
        match cmd.action {
          Project(target, action) => perform(target, action, done)
          RefreshDevices(account~) => {
            guard current.account == Some(account) &&
              !current.busy &&
              !current.loading &&
              pending is None else {
              return false
            }
            pending = Some(
              (
                current.generation + 1,
                ok => {
                  done(if ok { Completed } else { Failed("refreshDevices") })
                },
              ),
            )
            let epoch = current.account_epoch
            scheduler.add(
              emit(
                MobileAction(
                  model => {
                    @mobile_shell.allows(Workspaces) &&
                    model.console.auth is AuthSignedIn(..) &&
                    model.account_epoch == epoch &&
                    model.account is Some(owner) &&
                    owner.user.user_id == account &&
                    !model.console.busy
                  },
                  Console(RefreshClicked),
                  result => if !(result is Completed) { finish(false) },
                ),
              ),
            )
            true
          }
        }
      })
      present()
      Some({
        unload: _ => {
          current = { ..current, account: None, }
          finish(false)
          close()
          publish(Json::null())
        },
        update_tagger: payload => {
          guard payload is NativeWorkspacesBinding(next) && next != current else {
            return
          }
          if current.account != next.account ||
            current.account_epoch != next.account_epoch {
            limits.clear()
            finish(false)
          } else {
            limits.retain((id, _) => next.projects.any(p => p.id == id))
            if pending is Some((generation, _)) &&
              !next.loading &&
              next.generation >= generation {
              finish(next.error is None)
            }
          }
          current = next
          present()
        },
      })
    },
  )
}
