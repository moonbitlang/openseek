///|
/// Account-scoped shortcuts for the native drawer. Cloud history and remote
/// workspaces publish their own lists independently.
#derive(Eq)
priv struct NativeSidebarCatalog {
  account_id : String
  account_epoch : Int32
  identity : @sidebar.Account
  locale : @i18n.Locale
  tools : Array[@sidebar.Tool]
  can_create : Bool
  can_import : Bool
  notice : String?
  can_retry : Bool
}

///|
fn Model::native_sidebar_account(self : Model) -> String? {
  guard self.console.auth is AuthSignedIn(..) &&
    (
      @mobile_shell.owns(Sidebar) ||
      !(self.cloud_selected() && self.chat_column() is Access(Cloud(_)))
    ) else {
    return None
  }
  self.account.map(account => account.user.user_id)
}

///|
fn Model::native_sidebar_opener(self : Model) -> String? {
  if self.sidebar_open() {
    None
  } else {
    self.native_sidebar_account()
  }
}

///|
fn Model::native_sidebar_catalog(self : Model) -> NativeSidebarCatalog? {
  guard self.native_sidebar_account() is Some(account_id) &&
    self.sidebar_account() is Some(identity) else {
    return None
  }
  let status = self.cloud_list_placeholder()
  Some({
    account_id,
    account_epoch: self.account_epoch,
    identity,
    locale: self.locale,
    tools: self.sidebar_tools(),
    can_create: self.can_create_cloud_conversation(),
    can_import: self.cloud_account() is Some(_),
    notice: status.map(row => row.label),
    can_retry: status is Some({ action: Some({ disabled: false, .. }), .. }),
  })
}

///|
extern "js" fn native_sidebar_avatar(src : String) -> @js.Nullable[String] =
  #|src => {
  #|  if (!src) return null;
  #|  try {
  #|    const url = new URL(src, location.href);
  #|    return url.protocol === "https:" && !url.username && !url.password ? url.href : null;
  #|  } catch { return null; }
  #|}

///|
priv struct NativeSidebarIdentity {
  login : String
  avatar : String?
}

///|
impl ToJson for NativeSidebarIdentity with fn to_json(self) {
  {
    "login": self.login,
    "avatar": self.avatar.map_or(Json::null(), Json::string),
  }
}

///|
priv struct NativeSidebarTool {
  id : String
  title : String
}

///|
priv enum DrawerAction {
  Section(String, @sidebar_messages.Message, @section.Intent)
  Tool(@sidebar.Tool)
}

///|
fn DrawerAction::row(
  self : DrawerAction,
  locale : @i18n.Locale,
) -> NativeSidebarTool {
  match self {
    Section(id, label, _) =>
      { id, title: @sidebar_messages.text(locale, label), }
    Tool(tool) => { id: tool.id(), title: tool.title(locale), }
  }
}

///|
fn NativeSidebarCatalog::actions(
  self : NativeSidebarCatalog,
) -> Array[DrawerAction] {
  let items : Array[DrawerAction] = []
  if self.can_create {
    items.push(Section("newCloud", NewConversation, NewCloudConversation))
  }
  if self.can_import {
    items.push(Section("importGithub", ImportGithub, ImportGithubRepository))
    items.push(
      Section("importCloud", ImportConversation, ImportCloudConversation),
    )
  }
  if self.can_retry {
    items.push(Section("retry", Refresh, RefreshCloudConversations))
  }
  for tool in self.tools {
    items.push(Tool(tool))
  }
  items
}

///|
impl ToJson for NativeSidebarTool with fn to_json(self) {
  { "id": self.id, "title": self.title }
}

///|
fn NativeSidebarCatalog::encode(
  self : NativeSidebarCatalog,
  negotiated~ : Bool,
) -> Json {
  let identity : NativeSidebarIdentity = {
    login: self.identity.login,
    avatar: native_sidebar_avatar(self.identity.avatar).to_option(),
  }
  let fields : Map[String, Json] = {
    "account": self.account_id,
    "identity": ToJson::to_json(identity),
    "notice": self.notice.map_or(Json::null(), Json::string),
  }
  if negotiated {
    fields["scope"] = Json::string(self.account_epoch.to_string())
    fields["actions"] = ToJson::to_json(
      self.actions().map(action => action.row(self.locale)),
    )
  } else {
    fields["canCreate"] = Json::boolean(self.can_create)
    fields["canImport"] = Json::boolean(self.can_import)
    fields["canRetry"] = Json::boolean(self.can_retry)
    fields["tools"] = ToJson::to_json(
      self.tools.map(tool => {
        let entry : NativeSidebarTool = {
          id: tool.id(),
          title: tool.title(self.locale),
        }
        entry
      }),
    )
  }
  Json::object(fields)
}

///|
priv enum NativeSidebarEvent {
  State(NativeSidebarCatalog?)
  Open(String, Int32)
}

///|
fn NativeSidebarEvent::send(
  self : NativeSidebarEvent,
  publish : (String) -> Unit,
) -> Unit {
  if @mobile_shell.owns(Sidebar) {
    match self {
      State(catalog) =>
        @mobile_shell.state(
          Sidebar,
          catalog.map_or(Json::null(), catalog => {
            catalog.encode(negotiated=true)
          }),
        )
      Open(account, epoch) =>
        @mobile_shell.event(Sidebar, {
          "event": "open",
          "account": account,
          "scope": epoch.to_string(),
        })
    }
  } else {
    publish(ToJson::to_json(self).stringify())
  }
}

///|
impl ToJson for NativeSidebarEvent with fn to_json(self) {
  match self {
    State(catalog) =>
      {
        "event": "state",
        "data": catalog.map_or(Json::null(), catalog => {
          catalog.encode(negotiated=false)
        }),
      }
    Open(account, _) => { "event": "open", "account": account }
  }
}

///|
fn NativeSidebarCatalog::command(
  self : NativeSidebarCatalog,
  id : String,
  actions : @sidebar.Actions,
) -> @cmd.Cmd? {
  self
  .actions()
  .iter()
  .find_first(action => action.row(self.locale).id == id)
  .map(action => {
    match action {
      Section(_, _, intent) => (actions.section.run)(intent)
      Tool(tool) => tool.command(actions)
    }
  })
}

///|
extern "js" fn native_sidebar_listen(
  perform : (String, String) -> Bool,
) -> () -> Unit =
  #|perform => {
  #|  window.consoleSidebarV1 = {perform};
  #|  return () => { delete window.consoleSidebarV1; };
  #|}

///|
/// A modal restores focus to its opener. Keep that focus with the drawer
/// trigger so closing Skills or Import does not summon the editor keyboard.
extern "js" fn focus_native_sidebar_toggle() -> Unit =
  #|() => document.getElementById("native-sidebar-toggle")?.focus({preventScroll: true})

///|
priv suberror NativeSidebar {
  NativeSidebar(NativeSidebarCatalog?)
}

///|
fn native_sidebar_subscription(
  model : Model,
  emit : @cmd.Emit[Msg],
  publish : (String) -> Unit,
) -> @sub.Sub {
  @crash_page.until_crash(
    "native-sidebar",
    NativeSidebar(model.native_sidebar_catalog()),
    (payload, scheduler) => {
      guard payload is NativeSidebar(initial) else { return None }
      let mut current = initial
      fn perform(
        account : String,
        id : String,
        finish : (@mobile_shell.Outcome) -> Unit,
      ) -> Bool {
        guard current is Some(catalog) && catalog.account_id == account else {
          return false
        }
        let scoped = @cmd.Emit(msg => {
          emit(
            MobileAction(
              model => {
                @mobile_shell.allows(Sidebar) &&
                model.native_sidebar_catalog() is Some(next) &&
                next.account_id == account &&
                next.account_epoch == catalog.account_epoch &&
                next.actions().any(action => action.row(next.locale).id == id)
              },
              msg,
              finish,
            ),
          )
        })
        let actions = SidebarDispatcher::{ emit: scoped, }.actions()
        let actions = {
          ..actions,
          open_settings: scoped(OpenSettingsOverview),
        }
        guard catalog.command(id, actions) is Some(command) else {
          return false
        }
        if !@mobile_shell.owns(Sidebar) &&
          (id == "skills" || id == "importCloud") {
          focus_native_sidebar_toggle()
        }
        scheduler.add(command)
        true
      }
      let close = if @mobile_shell.owns(Sidebar) {
        @mobile_shell.bind(Sidebar, (cmd, finish) => {
          cmd.data is { "account": String(account), "scope": String(scope), .. } &&
          current is Some(catalog) &&
          scope == catalog.account_epoch.to_string() &&
          perform(account, cmd.action, finish)
        })
      } else {
        native_sidebar_listen((account, id) => perform(account, id, _ => ()))
      }
      NativeSidebarEvent::State(initial).send(publish)
      Some({
        unload: _ => {
          current = None
          close()
          NativeSidebarEvent::State(None).send(publish)
        },
        update_tagger: payload => {
          if payload is NativeSidebar(next) && next != current {
            current = next
            NativeSidebarEvent::State(next).send(publish)
          }
        },
      })
    },
  )
}
