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
  can_import_github : Bool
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
  let can_import = self.cloud_account() is Some(_)
  Some({
    account_id,
    account_epoch: self.account_epoch,
    identity,
    locale: self.locale,
    tools: self.sidebar_tools(),
    can_create: self.can_create_cloud_conversation(),
    can_import,
    can_import_github: can_import && self.native_sidebar && !self.is_android_app,
    notice: status.map(row => row.label),
    can_retry: status is Some({ action: Some({ disabled: false, .. }), .. }),
  })
}

///|
// language = javascript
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
    items.push(Section("newCloud", New, NewCloudConversation))
  }
  if self.can_import {
    items.push(
      Section("importCloud", ImportConversation, ImportCloudConversation),
    )
  }
  if self.can_import_github {
    items.push(Section("importGithub", ImportGithub, ImportGithubRepository))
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
impl ToJson for NativeSidebarCatalog with fn to_json(self) {
  let identity : NativeSidebarIdentity = {
    login: self.identity.login,
    avatar: native_sidebar_avatar(self.identity.avatar).to_option(),
  }
  {
    "account": self.account_id,
    "scope": self.account_epoch.to_string(),
    "identity": ToJson::to_json(identity),
    "notice": self.notice.map_or(Json::null(), Json::string),
    "actions": self.actions().map(action => action.row(self.locale)),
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
priv suberror NativeSidebar {
  NativeSidebar(NativeSidebarCatalog?)
}

///|
fn native_sidebar_subscription(
  model : Model,
  emit : @cmd.Emit[Msg],
) -> @sub.Sub {
  @crash_page.until_crash(
    "native-sidebar",
    NativeSidebar(model.native_sidebar_catalog()),
    (payload, scheduler) => {
      guard payload is NativeSidebar(initial) else { return None }
      let mut current = initial
      let close = @mobile_shell.sidebar.bind((cmd, finish) => {
        let { account, id, scope, repository, } = cmd
        guard current is Some(catalog) &&
          catalog.account_id == account &&
          scope == catalog.account_epoch.to_string() else {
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
        if id == "newCloud" && repository is Some(repo) {
          guard catalog.can_create else { return false }
          scheduler.add(scoped(NewCloudRepoChat(repo)))
          return true
        }
        let actions = SidebarDispatcher::{ emit: scoped, }.actions()
        let actions = {
          ..actions,
          open_settings: scoped(OpenSettingsOverview),
        }
        guard catalog.command(id, actions) is Some(command) else {
          return false
        }
        scheduler.add(command)
        true
      })
      fn publish() {
        @mobile_shell.state(
          Sidebar,
          current.map_or(Json::null(), ToJson::to_json),
        )
      }
      publish()
      Some({
        unload: _ => {
          current = None
          close()
          publish()
        },
        update_tagger: payload => {
          if payload is NativeSidebar(next) && next != current {
            current = next
            publish()
          }
        },
      })
    },
  )
}
