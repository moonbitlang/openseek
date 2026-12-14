///|
/// The component consumes the project inputs before web filtering, disclosure
/// and layout. Device IDs come from the signed-in account's roster.
#derive(Eq)
priv struct NativeWorkspacesInput {
  account : String?
  account_epoch : Int32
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
    for device in self.devices {
      guard device.channel is Remote(_) else { continue }
      // A held channel can reconnect after the last roster response.
      let online = device.is_online() || device.bridge() is Some(Connected)
      devices.push(device.workspace_device(self.locale, online~))
      if online && !(device.bridge() is Some(HostIncompatible)) {
        available.insert(device.channel.uri_authority())
      }
    }
  }
  {
    account,
    account_epoch: self.account_epoch,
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
    let visible = @project.preview_visibility(limit, project.conversations)
    let chats : Array[NativeWorkspaceChat] = []
    let mut more = false
    for i, row in project.conversations {
      if visible(i) {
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
    can_refresh=!self.busy && !self.loading,
    error=self.error,
    in_workspace=self.in_workspace,
  )
}

///|
extern "js" fn native_workspaces_listen(
  create : (String, String, String) -> Bool,
  open_chat : (String, String, String, String) -> Bool,
  more : (String, String, String) -> Bool,
  refresh : (String, (Bool) -> Unit) -> Unit,
  cancel_refresh : () -> Unit,
) -> () -> Unit =
  #|(create, openChat, more, refresh, cancelRefresh) => {
  #|  let pending;
  #|  function valid(id) {
  #|    return typeof id?.account === "string" && typeof id.channel === "string" && typeof id.root === "string";
  #|  }
  #|  window.consoleWorkspacesV1 = {
  #|    newConversation: id => valid(id) && create(id.account, id.channel, id.root),
  #|    openConversation: (id, session) => valid(id) && typeof session === "string" && openChat(id.account, id.channel, id.root, session),
  #|    showMore: id => valid(id) && more(id.account, id.channel, id.root),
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
          let wire : WorkspaceWire = if @mobile_shell.owns(Workspaces) {
            V2(scope=current.account_epoch.to_string())
          } else {
            V1
          }
          publish(state.encode(wire))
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
                    @interop.ChannelId::from_uri_authority(channel)
                    is Some(owner) &&
                    model.device_state(owner) is Some(dev) &&
                    model.native_workspaces_input(
                      model.work_project_inputs(dev),
                    ).projects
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
      fn refresh(account : String, resolve : (Bool) -> Unit) -> Unit {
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
        }
      }
      let close = if @mobile_shell.owns(Workspaces) {
        @mobile_shell.workspaces.bind((cmd, done) => {
          guard cmd.scope == current.account_epoch.to_string() else {
            return false
          }
          match cmd.action {
            RefreshDevices(account~) => {
              guard current.account == Some(account) &&
                !current.busy &&
                !current.loading &&
                pending is None else {
                return false
              }
              refresh(account, ok => {
                done(if ok { Completed } else { Failed("refreshDevices") })
              })
              true
            }
            Project(target, action) => perform(target, action, done)
          }
        })
      } else {
        native_workspaces_listen(
          (account, channel, root) => {
            perform({ account, channel, root, }, NewConversation, _ => ())
          },
          (account, channel, root, session) => {
            perform({ account, channel, root, }, OpenConversation(session~), _ => {
              ()
            })
          },
          (account, channel, root) => {
            perform({ account, channel, root, }, ShowMore, _ => ())
          },
          refresh,
          () => finish(false),
        )
      }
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
