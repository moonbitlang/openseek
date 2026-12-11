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
priv enum WorkspaceWire {
  V1
  V2(scope~ : String)
}

///|
fn NativeWorkspaceChat::encode(
  self : NativeWorkspaceChat,
  wire : WorkspaceWire,
) -> Json {
  let fields : Map[String, Json] = {
    "session": self.session,
    "title": self.title,
    "current": self.current,
  }
  match wire {
    V1 => fields["canOpen"] = Json::boolean(self.can_open)
    V2(..) =>
      fields["actions"] = if self.can_open { ["openConversation"] } else { [] }
  }
  Json::object(fields)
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
fn NativeWorkspaceProject::encode(
  self : NativeWorkspaceProject,
  wire : WorkspaceWire,
) -> Json {
  let fields : Map[String, Json] = {
    "id": ToJson::to_json(self.id),
    "title": self.title,
    "current": self.current,
    "chats": self.chats.map(chat => chat.encode(wire)),
  }
  match wire {
    V1 => {
      fields["canCreate"] = Json::boolean(self.can_create)
      fields["hasMore"] = Json::boolean(self.has_more)
    }
    V2(..) => {
      let actions : Array[String] = []
      if self.can_create {
        actions.push("newConversation")
      }
      if self.has_more {
        actions.push("showMore")
      }
      fields["actions"] = ToJson::to_json(actions)
    }
  }
  Json::object(fields)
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
    can_refresh~ : Bool,
    error~ : String?,
    in_workspace~ : Bool,
  )
}

///|
fn NativeWorkspacesSnapshot::encode(
  self : NativeWorkspacesSnapshot,
  wire : WorkspaceWire,
) -> Json {
  match self {
    Unavailable => Json::null()
    Catalog(
      account~,
      devices~,
      projects~,
      loading~,
      can_refresh~,
      error~,
      in_workspace~,
    ) => {
      let fields : Map[String, Json] = {
        "account": account,
        "devices": ToJson::to_json(devices),
        "projects": projects.map(project => project.encode(wire)),
        "loading": loading,
        "error": error.map_or(Json::null(), Json::string),
        "inWorkspace": in_workspace,
      }
      match wire {
        V1 => fields["canRefresh"] = Json::boolean(can_refresh)
        V2(scope~) => {
          fields["scope"] = Json::string(scope)
          fields["actions"] = if can_refresh { ["refreshDevices"] } else { [] }
        }
      }
      Json::object(fields)
    }
  }
}
