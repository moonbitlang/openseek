///|
#derive(Eq, Hash)
pub(all) enum Domain {
  Page
  Account
  CloudHistory
  Sidebar
  Workspaces
  Presentation
  Skills
  SettingsNavigation
  SettingsDevices
  SettingsMCP
  ChatHeader
  Transcript
  Appearance
  Composer
  HostedSurfaces
}

///|
fn Domain::name(self : Domain) -> String {
  match self {
    Page => "page"
    Account => "account"
    CloudHistory => "cloudHistory"
    Sidebar => "sidebar"
    Workspaces => "workspaces"
    Presentation => "presentation"
    Skills => "skills"
    SettingsNavigation => "settingsNavigation"
    SettingsDevices => "settingsDevices"
    SettingsMCP => "settingsMCP"
    ChatHeader => "chatHeader"
    Transcript => "transcript"
    Appearance => "appearance"
    Composer => "composer"
    HostedSurfaces => "hostedSurfaces"
  }
}

///|
let domains : Array[Domain] = [
  Page,
  Account,
  CloudHistory,
  Sidebar,
  Workspaces,
  Presentation,
  Skills,
  SettingsNavigation,
  SettingsDevices,
  SettingsMCP,
  ChatHeader,
  Transcript,
  Appearance,
  Composer,
  HostedSurfaces,
]

///|
pub struct Command {
  document_id : String
  request_id : String
  domain : Domain
  action : String
  data : Json
}

///|
pub impl FromJson for Command with fn from_json(value, path) {
  guard value
    is {
      "version": version,
      "type": String("command"),
      "documentId": String(document_id),
      "requestId": String(request_id),
      "domain": String(name),
      "action": String(action),
      "data": Object(_) as data,
      ..
    } &&
    version == Json::number(2) &&
    !document_id.is_empty() &&
    !request_id.is_empty() &&
    !action.is_empty() &&
    domains.iter().find_first(domain => domain.name() == name) is Some(domain) else {
    raise @json.JsonDecodeError((path, "expected a mobile shell v2 command"))
  }
  { document_id, request_id, domain, action, data, }
}

///|
pub(all) enum Outcome {
  Completed
  Rejected
  Failed(String)
}

///|
fn hello(
  document_id : String,
  href : String,
  capabilities : Array[Domain],
) -> Json {
  {
    "version": 2,
    "documentId": document_id,
    "type": "hello",
    "capabilities": capabilities.map(domain => domain.name()),
    "href": href,
  }
}

///|
fn message(
  document_id : String,
  kind : String,
  domain : Domain,
  data : Json,
) -> Json {
  {
    "version": 2,
    "documentId": document_id,
    "type": kind,
    "domain": domain.name(),
    "data": data,
  }
}

///|
fn Command::result(self : Command, outcome : Outcome?) -> Json {
  let status = match outcome {
    None => "accepted"
    Some(Completed) => "completed"
    Some(Rejected) => "rejected"
    Some(Failed(_)) => "failed"
  }
  let fields : Map[String, Json] = {
    "version": 2,
    "documentId": self.document_id,
    "type": "result",
    "domain": self.domain.name(),
    "requestId": self.request_id,
    "status": status,
  }
  if outcome is Some(Failed(reason)) {
    fields["reason"] = Json::string(reason)
  }
  Json::object(fields)
}
