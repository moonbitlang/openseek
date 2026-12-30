///|
/// Only command-bearing domains have endpoints. Decode after checking the
/// envelope so an invalid payload gets a rejection for the original request.
pub struct Endpoint[A] {
  domain : Domain
  priv decode : (String, Json) -> A?
}

///|
#derive(Eq)
pub(all) struct CloudChatId {
  account : String
  session : String
}

///|
pub impl ToJson for CloudChatId with fn to_json(self) {
  { "account": self.account, "session": self.session }
}

///|
#derive(Eq)
pub(all) struct WorkspaceProjectId {
  account : String
  channel : String
  root : String
}

///|
pub impl ToJson for WorkspaceProjectId with fn to_json(self) {
  { "account": self.account, "channel": self.channel, "root": self.root }
}

///|
pub(all) enum HistoryAction {
  Open
  Pin(Bool)
  Rename(String)
  Archive(Bool)
  Delete
}

///|
pub struct HistoryCommand {
  account : String
  session : String
  action : HistoryAction
}

///|
pub let cloud_history : Endpoint[HistoryCommand] = {
  domain: CloudHistory,
  decode: (action, data) => {
    guard data is { "account": String(account), "session": String(session), .. } &&
      !account.is_blank() &&
      !session.is_blank() else {
      return None
    }
    let action : HistoryAction = match action {
      "open" => Open
      "pin" => Pin(true)
      "unpin" => Pin(false)
      "rename" if data is { "title": String(title), .. } && !title.is_blank() =>
        Rename(title.trim().to_owned())
      "archive" => Archive(true)
      "undo" => Archive(false)
      "delete" => Delete
      _ => return None
    }
    Some({ account, session, action, })
  },
}

///|
pub struct SidebarCommand {
  account : String
  scope : String
  id : String
}

///|
pub let sidebar : Endpoint[SidebarCommand] = {
  domain: Sidebar,
  decode: (id, data) => {
    guard data is { "account": String(account), "scope": String(scope), .. } &&
      !account.is_blank() &&
      !scope.is_blank() else {
      return None
    }
    if data is { "repository": _, .. } {
      return None
    }
    Some({ account, scope, id, })
  },
}

///|
pub(all) enum ProjectAction {
  NewConversation
  OpenConversation(session~ : String)
  ShowMore
}

///|
pub(all) enum WorkspaceAction {
  RefreshDevices(account~ : String)
  Project(WorkspaceProjectId, ProjectAction)
}

///|
pub struct WorkspaceCommand {
  scope : String
  action : WorkspaceAction
}

///|
pub let workspaces : Endpoint[WorkspaceCommand] = {
  domain: Workspaces,
  decode: (name, data) => {
    guard data is { "account": String(account), "scope": String(scope), .. } &&
      !account.is_blank() &&
      !scope.is_blank() else {
      return None
    }
    if name == "refreshDevices" {
      return Some({ scope, action: RefreshDevices(account~), })
    }
    guard data is { "channel": String(channel), "root": String(root), .. } &&
      !channel.is_blank() &&
      !root.is_empty() else {
      return None
    }
    let action : ProjectAction = match name {
      "newConversation" => NewConversation
      "showMore" => ShowMore
      "openConversation" if data is { "session": String(session), .. } &&
        !session.is_blank() => OpenConversation(session~)
      _ => return None
    }
    Some({ scope, action: Project({ account, channel, root, }, action), })
  },
}

///|
/// Control IDs come from the live menu or form. Only its owner can resolve
/// them to an enabled action for the given token.
pub(all) struct Control {
  token : String
  id : String
  value : String?
}

///|
fn controls(domain : Domain, editable~ : Bool = false) -> Endpoint[Control] {
  {
    domain,
    decode: (id, data) => {
      guard data is { "token": String(token), .. } && !token.is_blank() else {
        return None
      }
      let value = match data {
        { "value": String(text), .. } if editable => Some(text)
        { "value": _, .. } if editable => return None
        _ => None
      }
      Some({ token, id, value, })
    },
  }
}

///|
pub let skills : Endpoint[Control] = controls(Skills)

///|
pub let recovery : Endpoint[Control] = controls(Recovery)

///|
pub let skills_content : Endpoint[Control] = controls(
  SkillsContent,
  editable=true,
)

///|
pub let schedules : Endpoint[Control] = controls(Schedules, editable=true)

///|
pub let transfers : Endpoint[Control] = controls(Transfers, editable=true)

///|
#derive(Eq, Debug)
pub(all) enum ExportSaveOutcome {
  Saved(display_name~ : String?)
  Cancelled
  Failed(reason~ : String)
}

///|
#derive(Eq, Debug)
pub(all) struct ExportSaveCommand {
  request_id : String
  outcome : ExportSaveOutcome
}

///|
pub let export_save : Endpoint[ExportSaveCommand] = {
  domain: ExportSave,
  decode: (action, data) => {
    guard action == "saveResult" &&
      data is { "requestId": String(request_id), "status": String(status), .. } &&
      !request_id.is_blank() else {
      return None
    }
    let outcome : ExportSaveOutcome = match status {
      "saved" => {
        let display_name = match data {
          { "displayName": String(name), .. } if !name.is_blank() => Some(name)
          { "displayName": Null, .. } => None
          { "displayName": _, .. } => return None
          _ => None
        }
        Saved(display_name~)
      }
      "cancelled" => Cancelled
      "failed" if data is { "reason": String(reason), .. } && !reason.is_blank() =>
        Failed(reason~)
      _ => return None
    }
    Some({ request_id, outcome, })
  },
}

///|
pub let api_setup : Endpoint[Control] = controls(ApiSetup, editable=true)

///|
pub let device_dialogs : Endpoint[Control] = controls(DeviceDialogs)

///|
pub let project_picker : Endpoint[Control] = controls(
  ProjectPicker,
  editable=true,
)

///|
pub let settings_general : Endpoint[Control] = controls(
  SettingsGeneral,
  editable=true,
)

///|
pub let settings_engine : Endpoint[Control] = controls(
  SettingsEngine,
  editable=true,
)

///|
pub let settings_data : Endpoint[Control] = controls(
  SettingsData,
  editable=true,
)

///|
pub let settings_navigation : Endpoint[Control] = controls(SettingsNavigation)

///|
pub let settings_appearance : Endpoint[Control] = controls(SettingsAppearance)

///|
pub let settings_devices : Endpoint[Control] = controls(SettingsDevices)

///|
pub let settings_mcp : Endpoint[Control] = controls(SettingsMCP)

///|
pub let questions : Endpoint[Control] = controls(Questions, editable=true)

///|
pub let notifications : Endpoint[Control] = controls(Notifications)

///|
#derive(Eq)
pub(all) enum PushDevice {
  Off
  Registering
  Blocked
  Failed
  Ready(environment~ : String, token~ : String)
}

///|
pub(all) enum PushAction {
  Device(PushDevice)
  Open(String)
}

///|
pub struct PushCommand {
  account : String
  scope : String
  action : PushAction
}

///|
pub let native_push : Endpoint[PushCommand] = {
  domain: NativePush,
  decode: (name, data) => {
    guard data is { "account": String(account), "scope": String(scope), .. } &&
      !account.is_blank() &&
      !scope.is_blank() else {
      return None
    }
    let action : PushAction = match (name, data) {
      ("open", { "path": String(path), .. }) => Open(path)
      ("device", { "status": "off", .. }) => Device(Off)
      ("device", { "status": "registering", .. }) => Device(Registering)
      ("device", { "status": "blocked", .. }) => Device(Blocked)
      ("device", { "status": "failed", .. }) => Device(Failed)
      (
        "device",
        {
          "status": "ready",
          "environment": String(environment),
          "deviceToken": String(token),
          ..
        },
      ) if environment is ("sandbox" | "production") && !token.is_empty() =>
        Device(Ready(environment~, token~))
      _ => return None
    }
    Some({ account, scope, action, })
  },
}

///|
pub let context_menu : Endpoint[Control] = controls(ContextMenu)

///|
pub let chat_header : Endpoint[Control] = controls(ChatHeader)

///|
pub let chat_banner : Endpoint[Control] = controls(ChatBanner)

///|
pub let overview : Endpoint[Control] = controls(Overview)

///|
pub let workspace_panel : Endpoint[Control] = controls(
  WorkspacePanel,
  editable=true,
)

///|
pub let document_toolbar : Endpoint[Control] = controls(
  DocumentToolbar,
  editable=true,
)

///|
pub(all) enum InlineSurfaceCommand {
  Quote(String)
  Control(Control)
}

///|
pub let inline_surfaces : Endpoint[InlineSurfaceCommand] = {
  let endpoint = controls(InlineSurfaces, editable=true)
  {
    domain: InlineSurfaces,
    decode: (id, data) => {
      if id == "quote" {
        guard data is { "text": String(text), .. } && !text.is_blank() else {
          return None
        }
        Some(Quote(text))
      } else {
        (endpoint.decode)(id, data).map(control => Control(control))
      }
    },
  }
}

///|
pub let transcript : Endpoint[String] = {
  domain: Transcript,
  decode: (action, data) => {
    guard action == "jumpToLatest" &&
      data is { "token": String(token), .. } &&
      !token.is_blank() else {
      return None
    }
    Some(token)
  },
}
