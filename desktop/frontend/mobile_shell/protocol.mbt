///|
#derive(Eq, Hash)
pub(all) enum Domain {
  Page
  Recovery
  Account
  CloudHistory
  Sidebar
  Workspaces
  Presentation
  Skills
  SkillsContent
  Schedules
  Transfers
  ApiSetup
  DeviceDialogs
  ProjectPicker
  SettingsNavigation
  SettingsGeneral
  SettingsData
  SettingsEngine
  SettingsAppearance
  SettingsDevices
  SettingsMCP
  ChatHeader
  Transcript
  Appearance
  Composer
  ComposerControls
  ComposerPickers
  Questions
  Notifications
  NativePush
  ContextMenu
  HostedSurfaces
  ExportSave
  ChatBanner
  Overview
  WorkspacePanel
  DocumentToolbar
  InlineSurfaces
  TranscriptOnly
}

///|
priv enum Feature {
  Document
  Navigation
  Conversation
  Editor
  Overlay
  Preferences
  Tool
  RecoveryPanel
  Effects
}

///|
priv struct Capability {
  domain : Domain
  wire : String
  feature : Feature
  requires : Array[Domain]
}

///|
fn capability(
  domain : Domain,
  wire : String,
  feature : Feature,
  requires : Array[Domain],
) -> Capability {
  { domain, wire, feature, requires, }
}

///|
/// The offer is a set, but V2 replies in this stable order. Requirements
/// refer to the original offer (including both halves of the drawer).
let registry : Array[Capability] = [
  capability(Page, "page", Document, []),
  capability(Recovery, "recovery", RecoveryPanel, [Presentation, Page]),
  capability(Account, "account", Document, []),
  capability(CloudHistory, "cloudHistory", Navigation, []),
  capability(Sidebar, "sidebar", Navigation, [
    Account,
    CloudHistory,
    Workspaces,
    Presentation,
  ]),
  capability(Workspaces, "workspaces", Navigation, [
    Account,
    CloudHistory,
    Sidebar,
    Presentation,
  ]),
  capability(Presentation, "presentation", Document, []),
  capability(Skills, "skills", Tool, [Presentation]),
  capability(SkillsContent, "skillsContent", Tool, [Presentation, Skills]),
  capability(Schedules, "schedules", Tool, [Presentation]),
  capability(Transfers, "transfers", Tool, [Presentation]),
  capability(ApiSetup, "apiSetup", Tool, [Presentation]),
  capability(DeviceDialogs, "deviceDialogs", Preferences, [
    Presentation,
    SettingsNavigation,
    SettingsDevices,
  ]),
  capability(ProjectPicker, "projectPicker", Tool, [Presentation]),
  capability(SettingsNavigation, "settingsNavigation", Preferences, [
    Presentation,
  ]),
  capability(SettingsGeneral, "settingsGeneral", Preferences, [
    Presentation,
    SettingsNavigation,
  ]),
  capability(SettingsData, "settingsData", Preferences, [
    Presentation,
    SettingsNavigation,
  ]),
  capability(SettingsEngine, "settingsEngine", Preferences, [
    Presentation,
    SettingsNavigation,
  ]),
  capability(SettingsAppearance, "settingsAppearance", Preferences, [
    Presentation,
    SettingsNavigation,
  ]),
  capability(SettingsDevices, "settingsDevices", Preferences, [
    Presentation,
    SettingsNavigation,
  ]),
  capability(SettingsMCP, "settingsMCP", Preferences, [
    Presentation,
    SettingsNavigation,
  ]),
  capability(ChatHeader, "chatHeader", Conversation, [Presentation]),
  capability(Transcript, "transcript", Conversation, [Presentation]),
  capability(Appearance, "appearance", Document, []),
  capability(Composer, "composer", Editor, [Presentation]),
  capability(ComposerControls, "composerControls", Editor, [
    Presentation,
    Composer,
  ]),
  capability(ComposerPickers, "composerPickers", Effects, [
    Presentation,
    Composer,
    ComposerControls,
  ]),
  capability(Questions, "questions", Overlay, [Presentation]),
  capability(Notifications, "notifications", Overlay, [Presentation]),
  capability(NativePush, "nativePush", Document, [Account, Page]),
  capability(ContextMenu, "contextMenu", Overlay, [Presentation]),
  capability(HostedSurfaces, "hostedSurfaces", Effects, [
    Presentation,
    Transcript,
  ]),
  capability(ExportSave, "exportSave", Effects, [Presentation, Transfers]),
  capability(ChatBanner, "chatBanner", Conversation, [Presentation]),
  capability(Overview, "overview", Tool, [Presentation]),
  capability(WorkspacePanel, "workspacePanel", Tool, [Presentation]),
  capability(DocumentToolbar, "documentToolbar", Conversation, [Presentation]),
  capability(InlineSurfaces, "inlineSurfaces", Overlay, [Presentation]),
  capability(TranscriptOnly, "transcriptOnly", Effects, [
    Page,
    Recovery,
    Account,
    CloudHistory,
    Sidebar,
    Workspaces,
    Presentation,
    Skills,
    SkillsContent,
    Schedules,
    Transfers,
    ApiSetup,
    DeviceDialogs,
    ProjectPicker,
    SettingsNavigation,
    SettingsGeneral,
    SettingsData,
    SettingsEngine,
    SettingsAppearance,
    SettingsDevices,
    SettingsMCP,
    ChatHeader,
    Transcript,
    Appearance,
    Composer,
    ComposerControls,
    Questions,
    Notifications,
    ContextMenu,
    ChatBanner,
    Overview,
    WorkspacePanel,
    InlineSurfaces,
  ]),
]

///|
let domains : Array[Domain] = registry.map(spec => spec.domain)

///|
let capabilities_by_domain : Map[Domain, Capability] = Map::from_array(
  registry.map(spec => (spec.domain, spec)),
)

///|
fn Domain::name(self : Domain) -> String {
  capabilities_by_domain[self].wire
}

///|
fn Domain::initially_empty(self : Domain) -> Bool {
  if self is ComposerPickers {
    return false
  }
  match capabilities_by_domain[self].feature {
    Document | Navigation => false
    _ => true
  }
}

///|
fn Domain::presentation_scoped(self : Domain) -> Bool {
  match capabilities_by_domain[self].feature {
    Conversation | Overlay | Preferences | Tool | RecoveryPanel => true
    Document | Navigation | Editor | Effects => false
  }
}

///|
fn negotiate(offered : FixedArray[String]) -> Array[Domain] {
  registry.filter_map(spec => {
    if offered.contains(spec.wire) &&
      spec.requires.all(d => offered.contains(d.name())) {
      Some(spec.domain)
    } else {
      None
    }
  })
}

///|
priv struct Command {
  document_id : String
  request_id : String
  domain : Domain
  action : String
  data : Json
}

///|
impl FromJson for Command with fn from_json(value, path) {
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
    !action.is_blank() &&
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
