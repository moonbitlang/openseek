///|
/// Account-scoped shortcuts for the native drawer. Cloud history and remote
/// workspaces publish their own lists independently.
#derive(Eq)
priv struct NativeSidebarCatalog {
  account_id : String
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
    !(self.cloud_selected() && self.chat_column() is CloudHome) else {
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
    identity,
    locale: self.locale,
    tools: self.sidebar_tools(),
    can_create: self.can_create_cloud_conversation(),
    can_import: !self.is_domestic_site && self.cloud_account() is Some(_),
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
    "identity": ToJson::to_json(identity),
    "canCreate": self.can_create,
    "canImport": self.can_import,
    "notice": self.notice.map_or(Json::null(), Json::string),
    "canRetry": self.can_retry,
    "tools": self.tools.map(tool => {
      let entry : NativeSidebarTool = {
        id: tool.id(),
        title: tool.title(self.locale),
      }
      entry
    }),
  }
}

///|
priv enum NativeSidebarEvent {
  State(NativeSidebarCatalog?)
  Open(String)
}

///|
impl ToJson for NativeSidebarEvent with fn to_json(self) {
  match self {
    State(catalog) =>
      {
        "event": "state",
        "data": catalog.map_or(Json::null(), ToJson::to_json),
      }
    Open(account) => { "event": "open", "account": account }
  }
}

///|
fn NativeSidebarCatalog::command(
  self : NativeSidebarCatalog,
  id : String,
  actions : @sidebar.Actions,
) -> @cmd.Cmd? {
  match id {
    "newCloud" if self.can_create =>
      Some((actions.section.run)(NewCloudConversation))
    "importCloud" if self.can_import =>
      Some((actions.section.run)(ImportCloudConversation))
    "retry" if self.can_retry =>
      Some((actions.section.run)(RefreshCloudConversations))
    _ => {
      for tool in self.tools {
        if tool.id() == id {
          return Some(tool.command(actions))
        }
      }
      None
    }
  }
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
      let actions = SidebarDispatcher::{ emit, }.actions()
      let actions = { ..actions, open_settings: emit(OpenSettingsOverview), }
      let mut current = initial
      let close = native_sidebar_listen((account, id) => {
        guard current is Some(catalog) &&
          catalog.account_id == account &&
          catalog.command(id, actions) is Some(command) else {
          return false
        }
        if id == "skills" || id == "importCloud" {
          focus_native_sidebar_toggle()
        }
        scheduler.add(command)
        true
      })
      publish(ToJson::to_json(NativeSidebarEvent::State(initial)).stringify())
      Some({
        unload: _ => {
          current = None
          close()
          publish(ToJson::to_json(NativeSidebarEvent::State(None)).stringify())
        },
        update_tagger: payload => {
          if payload is NativeSidebar(next) && next != current {
            current = next
            publish(
              ToJson::to_json(NativeSidebarEvent::State(next)).stringify(),
            )
          }
        },
      })
    },
  )
}
