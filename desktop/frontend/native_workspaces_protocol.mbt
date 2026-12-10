///|
#derive(Eq)
priv enum NativeWorkspaceNotice {
  Incompatible(String)
  Loading(String)
  Failed(String)
}

///|
impl ToJson for NativeWorkspaceNotice with fn to_json(self) {
  let (kind, text) = match self {
    Incompatible(text) => ("incompatible", text)
    Loading(text) => ("loading", text)
    Failed(text) => ("failed", text)
  }
  { "kind": kind, "text": text }
}

///|
#derive(Eq)
priv struct NativeWorkspaceDevice {
  id : String
  name : String
  hostname : String?
  online : Bool
  project_notice : NativeWorkspaceNotice?
}

///|
impl ToJson for NativeWorkspaceDevice with fn to_json(self) {
  {
    "id": self.id,
    "name": self.name,
    "hostname": self.hostname.map_or(Json::null(), Json::string),
    "online": self.online,
    "projectNotice": self.project_notice.map_or(Json::null(), ToJson::to_json),
  }
}

///|
#derive(Eq)
priv struct NativeWorkspaceProjectID {
  account : String
  channel : String
  root : String
}

///|
impl ToJson for NativeWorkspaceProjectID with fn to_json(self) {
  { "account": self.account, "channel": self.channel, "root": self.root }
}

///|
#derive(Eq)
priv struct NativeWorkspaceChat {
  session : String
  title : String
  current : Bool
  can_open : Bool
}

///|
impl ToJson for NativeWorkspaceChat with fn to_json(self) {
  {
    "session": self.session,
    "title": self.title,
    "current": self.current,
    "canOpen": self.can_open,
  }
}

///|
#derive(Eq)
priv struct NativeWorkspaceProject {
  id : NativeWorkspaceProjectID
  title : String
  current : Bool
  can_create : Bool
  chats : Array[NativeWorkspaceChat]
  has_more : Bool
}

///|
impl ToJson for NativeWorkspaceProject with fn to_json(self) {
  {
    "id": ToJson::to_json(self.id),
    "title": self.title,
    "current": self.current,
    "canCreate": self.can_create,
    "chats": ToJson::to_json(self.chats),
    "hasMore": self.has_more,
  }
}

///|
/// V1 publishes null until there is a signed-in account. An account with no
/// devices still receives its own catalog so it can request a refresh.
#derive(Eq)
priv enum NativeWorkspacesSnapshot {
  Unavailable
  Catalog(
    account~ : String,
    devices~ : Array[NativeWorkspaceDevice],
    projects~ : Array[NativeWorkspaceProject],
    loading~ : Bool,
    error~ : String?,
    in_workspace~ : Bool,
  )
}

///|
impl ToJson for NativeWorkspacesSnapshot with fn to_json(self) {
  match self {
    Unavailable => Json::null()
    Catalog(account~, devices~, projects~, loading~, error~, in_workspace~) =>
      {
        "account": account,
        "devices": ToJson::to_json(devices),
        "projects": ToJson::to_json(projects),
        "loading": loading,
        "error": error.map_or(Json::null(), Json::string),
        "inWorkspace": in_workspace,
      }
  }
}
