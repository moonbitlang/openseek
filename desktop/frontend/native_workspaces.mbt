///|
/// The component consumes the project inputs before web filtering, disclosure
/// and layout. Device IDs come from the signed-in account's roster.
#derive(Eq)
priv struct NativeWorkspacesInput {
  account : String?
  devices : Array[NativeWorkspaceDevice]
  projects : Array[@project.Input]
  loading : Bool
  error : String?
  busy : Bool
  generation : Int32
  in_workspace : Bool
}

///|
fn Model::native_workspaces_input(
  self : Model,
  overview : Array[@project.Input],
) -> NativeWorkspacesInput {
  let account = if self.console.auth is AuthSignedIn(..) {
    self.account.map(account => account.user.user_id)
  } else {
    None
  }
  let devices : Array[NativeWorkspaceDevice] = []
  let available : Set[String] = Set([])
  if account is Some(_) {
    for device in self.console.roster {
      let channel = @interop.ChannelId::of_device(device.id)
      guard channel is Remote(_) else { continue }
      let state = self.device_state(channel)
      // A held channel can reconnect after the last roster response.
      let online = device.online || state is Some({ bridge: Connected, .. })
      devices.push(device.workspace_device(self.locale, state, online~))
      if online && !(state is Some({ bridge: HostIncompatible, .. })) {
        available.insert(channel.uri_authority())
      }
    }
  }
  {
    account,
    devices,
    projects: overview.filter(project => available.contains(project.id.channel)),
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
    let chats : Array[NativeWorkspaceChat] = []
    let mut more = false
    for i, row in project.conversations {
      if i < limit || @project.stays_visible(row) {
        chats.push({
          session: row.id.conversation,
          title: row.label,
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
      current: project.activation is Some(_),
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
    error=self.error,
    in_workspace=self.in_workspace,
  )
}

///|
extern "js" fn native_workspaces_listen(
  perform : (String, String, String, String, String) -> Bool,
  refresh : (String, (Bool) -> Unit) -> Unit,
  cancel_refresh : () -> Unit,
) -> () -> Unit =
  #|(perform, refresh, cancelRefresh) => {
  #|  let pending;
  #|  function projectAction(action, id, session = "") {
  #|    return typeof id?.account === "string" && typeof id.channel === "string" &&
  #|      typeof id.root === "string" && perform(action, id.account, id.channel, id.root, session);
  #|  }
  #|  window.consoleWorkspacesV1 = {
  #|    newConversation: id => projectAction("newConversation", id),
  #|    openConversation: (id, session) => typeof session === "string" && projectAction("openConversation", id, session),
  #|    showMore: id => projectAction("showMore", id),
  #|    refreshDevices(account) {
  #|      if (typeof account !== "string") return Promise.resolve(false);
  #|      if (pending) return pending.account === account ? pending.promise : Promise.resolve(false);
  #|      let resolve;
  #|      const promise = new Promise(done => { resolve = done; });
  #|      pending = {account, promise};
  #|      refresh(account, result => { pending = undefined; resolve(result); });
  #|      return promise;
  #|    },
  #|  };
  #|  window.addEventListener("pagehide", cancelRefresh);
  #|  return () => { window.removeEventListener("pagehide", cancelRefresh); delete window.consoleWorkspacesV1; };
  #|}

///|
priv suberror NativeWorkspacesBinding {
  NativeWorkspacesBinding(NativeWorkspacesInput)
}

///|
fn native_workspaces_subscription(
  model : Model,
  overview : Array[@project.Input],
  emit : @cmd.Emit[Msg],
  publish : (String) -> Unit,
) -> @sub.Sub {
  @crash_page.until_crash(
    "native-workspaces",
    NativeWorkspacesBinding(model.native_workspaces_input(overview)),
    (payload, scheduler) => {
      guard payload is NativeWorkspacesBinding(initial) else { return None }
      let mut current = initial
      let limits : Map[@project.Id, Int32] = Map([])
      let mut last : NativeWorkspacesSnapshot? = None
      fn present() {
        let state = current.snapshot(limits)
        if last != Some(state) {
          last = Some(state)
          publish(ToJson::to_json(state).stringify())
        }
      }
      let dispatcher : SidebarDispatcher = { emit, }
      // Wait for the actual roster request even if its reply contains identical devices.
      let mut pending : (Int32, (Bool) -> Unit)? = None
      fn finish(result : Bool) {
        if pending is Some((_, resolve)) {
          pending = None
          resolve(result)
        }
      }
      let close = native_workspaces_listen(
        (action, account, channel, root, session) => {
          guard current.account == Some(account) &&
            current.projects
            .iter()
            .find_first(p => p.id.channel == channel && p.id.root == root)
            is Some(project) else {
            return false
          }
          let limit = limits.get(project.id).unwrap_or(@project.PreviewLimit)
          match action {
            "newConversation" if project.can_start =>
              scheduler.add(dispatcher.project_new(project.id))
            "openConversation" => {
              for i, row in project.conversations {
                if row.id.conversation == session &&
                  row.openable &&
                  (i < limit || @project.stays_visible(row)) {
                  scheduler.add(dispatcher.conversation_open(row.id))
                  return true
                }
              }
              return false
            }
            "showMore" => {
              let next = @project.next_preview_limit(
                limit,
                project.conversations,
              )
              guard next > limit &&
                project.conversations[limit:]
                .iter()
                .any(row => !@project.stays_visible(row)) else {
                return false
              }
              limits[project.id] = next
              present()
            }
            _ => return false
          }
          true
        },
        (account, resolve) => {
          guard current.account == Some(account) &&
            !current.busy &&
            pending is None else {
            return resolve(false)
          }
          let generation = if current.loading {
            current.generation
          } else {
            current.generation + 1
          }
          pending = Some((generation, resolve))
          if !current.loading {
            scheduler.add(emit(Console(RefreshClicked)))
          }
        },
        () => finish(false),
      )
      present()
      Some({
        unload: _ => {
          current = { ..current, account: None, }
          finish(false)
          close()
          publish("null")
        },
        update_tagger: payload => {
          guard payload is NativeWorkspacesBinding(next) && next != current else {
            return
          }
          if current.account != next.account {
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
