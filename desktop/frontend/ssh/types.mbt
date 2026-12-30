///|
#derive(Eq)
enum ConnectionPhase {
  Connecting
  Authenticating
  AuthenticationRequired
  Downloading
  Installing
}

///|
pub fn ConnectionPhase::text(
  self : ConnectionPhase,
  locale : @i18n.Locale,
) -> String {
  copy(
    locale,
    match self {
      Connecting => Connecting
      Authenticating => Authenticating
      AuthenticationRequired => AuthenticationRequired
      Downloading => Downloading
      Installing => Installing
    },
  )
}

///|
/// Declarative connection demand supplied by the navigation layer when an
/// offline SSH host must connect. Each distinct `id` represents a fresh user
/// demand; SSH deduplicates in-flight attempts on the same `host` and never
/// inspects navigation destinations.
#derive(Eq)
pub(all) struct ConnectionRequest {
  id : Int32
  host : String
}

///|
/// Per-host status projection read by cross-pane surfaces (such as the
/// session tray's SSH host submenu).
#derive(Eq)
pub struct HostStatus {
  host : @protocol.SshProfile
  phase : ConnectionPhase?
  online : Bool
}

///|
/// Typed upward SSH domain events emitted to the application layer.
/// Internal modal drafts, rename edits, remove confirmations, authentication
/// retries, and connection attempts remain private inside this package.
pub(all) enum Event {
  ModalOpenChanged(Bool)
  ProfileRegistered(@protocol.SshProfile)
  HostRemoved(String)
  BridgeReady(String)
  BridgeUnavailable(host~ : String, message~ : String, cancelled~ : Bool)
  ConnectFailed(String)
  HostMismatched(String)
  Notification(
    channel~ : @interop.ChannelId,
    notification~ : @protocol.Notification,
  )
  PickProjectRequested(String)
  PickProjectCancelled
}

///|
#derive(Eq)
priv enum Intent {
  AddProject
  DetailsConnect
  WorkspaceConnect
  Background
}

///|
#derive(Eq)
priv struct Authentication {
  request : @protocol.SshAuthRequest
  epoch : Int32
  submitting : Bool
}

///|
#derive(Eq)
priv enum ModalTarget {
  Add
  Details(String)
}

///|
#derive(Eq)
priv enum SubView {
  Default
  Renaming(String)
  ConfirmRemove(String)
}

///|
/// Private SSH subsystem state owned by `@ssh.create`. Holds host profiles,
/// connection lifecycle, authentication, and ephemeral modal UI state.
/// Navigation destinations (`SshPendingOpen`) are owned by the navigation layer.
#derive(Eq)
priv struct Model {
  next_attempt : Int32
  attempts : Map[String, Int32]
  intents : Map[String, Intent]
  authentication : Map[String, Authentication]
  last_auth : Map[String, Int32]
  hosts : Array[@protocol.SshProfile]
  removed_hosts : Array[String]
  load_error : String?
  connecting : Map[String, ConnectionPhase]
  host_errors : Map[String, String]
  return_details : String?
  adding_host : String?
  modal_for_pick : Bool
  modal : ModalTarget?
  subview : SubView
  command : String
  display_name : String
  busy : Bool
  op_gen : Int32
  modal_error : String?
  revealed_for : (String, Int32)?
}

///|
priv enum Msg {
  Load
  Loaded(Result[@protocol.SshProfiles, String])
  OpenAdd
  OpenDetails(String)
  Close
  Connect(String)
  Disconnect(String)
  SelectHost(String)
  Failed(String, Int32, String)
  SubmitAuth
  AuthFailed(String, Int32, Int32, String)
  BridgeEvent(@protocol.SshEvent)
  CommandChanged(String)
  NameChanged(String)
  StartRename
  Save
  SaveFinished(Int32, Bool, Result[@protocol.SshProfile, String])
  StartRemove(String)
  CancelRemove
  ConfirmRemove(String)
  RemoveFinished(Int32, String, Result[Unit, String])
  ToggleReveal
}

///|
/// Opaque application-level handle returned by `@ssh.create`:
/// reads return narrow `@rabbita.Val[...]` projections and writes return
/// `@cmd.Cmd` directly. Mount `@ssh.overlay(ssh~, ...)` unconditionally once at
/// the application root so declarative profile-load and connect drivers stay
/// active alongside the modal.
struct Ssh {
  model : @rabbita.Val[Model]
  online_hosts : @rabbita.Val[Map[String, Bool]]
  emit : @cmd.Emit[Msg]
  effects : @rabbita.Val[Unit]
}

///|
fn Model::initial() -> Model {
  {
    next_attempt: 0,
    attempts: Map([]),
    intents: Map([]),
    authentication: Map([]),
    last_auth: Map([]),
    hosts: [],
    removed_hosts: [],
    load_error: None,
    connecting: Map([]),
    host_errors: Map([]),
    return_details: None,
    adding_host: None,
    modal_for_pick: false,
    modal: None,
    subview: Default,
    command: "",
    display_name: "",
    busy: false,
    op_gen: 0,
    modal_error: None,
    revealed_for: None,
  }
}

///|
fn Model::modal_open(self : Model) -> Bool {
  self.modal is Some(_)
}

///|
fn Model::editor_open(self : Model) -> Bool {
  self.modal is Some(Add)
}

///|
fn Model::details_host(self : Model) -> String? {
  match self.modal {
    Some(Details(id)) => Some(id)
    _ => None
  }
}

///|
fn Model::visible_host(self : Model) -> String? {
  match self.modal {
    Some(Add) => self.adding_host
    Some(Details(id)) =>
      match self.subview {
        Renaming(_) => None
        Default | ConfirmRemove(_) => Some(id)
      }
    None => None
  }
}

///|
fn Model::has_host(self : Model, id : String) -> Bool {
  self.hosts.any(host => host.id == id)
}

///|
fn Model::find_host(self : Model, id : String) -> @protocol.SshProfile? {
  self.hosts.iter().find_first(host => host.id == id)
}

///|
fn Model::active_auth_key(self : Model) -> (String, Int32)? {
  match self.visible_host() {
    Some(id) =>
      self.authentication.get(id).map(auth => (id, auth.request.request_id))
    None => None
  }
}

///|
fn Model::draft_profile(
  self : Model,
  editing_id : String?,
) -> @protocol.SshProfile {
  {
    id: editing_id.unwrap_or(""),
    command: self.command,
    projects: None,
    display_name: if self.display_name.is_blank() {
      None
    } else {
      Some(self.display_name.trim().to_owned())
    },
  }
}

///|
fn Model::with_modal_reset(self : Model, modal : ModalTarget?) -> Model {
  {
    ..self,
    modal,
    subview: Default,
    adding_host: None,
    modal_for_pick: false,
    command: "",
    display_name: "",
    busy: false,
    op_gen: self.op_gen + 1,
    modal_error: None,
    revealed_for: None,
  }
}

///|
fn Model::register_profile(
  self : Model,
  profile : @protocol.SshProfile,
) -> Model {
  guard !self.removed_hosts.contains(profile.id) else { return self }
  let hosts = if self.hosts.any(p => p.id == profile.id) {
    self.hosts.map(p => if p.id == profile.id { profile } else { p })
  } else {
    self.hosts + [profile]
  }
  { ..self, hosts, }
}

///|
fn Model::forget(self : Model, id : String) -> Model {
  let attempts = self.attempts.copy()
  attempts.remove(id)
  let intents = self.intents.copy()
  intents.remove(id)
  let authentication = self.authentication.copy()
  authentication.remove(id)
  let last_auth = self.last_auth.copy()
  last_auth.remove(id)
  let connecting = self.connecting.copy()
  connecting.remove(id)
  let host_errors = self.host_errors.copy()
  host_errors.remove(id)
  let base = {
    ..self,
    hosts: self.hosts.filter(host => host.id != id),
    attempts,
    intents,
    authentication,
    last_auth,
    connecting,
    host_errors,
    removed_hosts: self.removed_hosts + [id],
    return_details: self.return_details.filter(host => host != id),
    adding_host: self.adding_host.filter(host => host != id),
  }
  match self.modal {
    Some(Details(open_id)) if open_id == id => base.with_modal_reset(None)
    _ => base
  }
}

///|
fn format_connection_status(
  locale : @i18n.Locale,
  online : Bool,
  phase : ConnectionPhase?,
  has_error : Bool,
) -> String {
  match phase {
    Some(phase) => phase.text(locale)
    None =>
      copy(
        locale,
        if online {
          Connected
        } else if has_error {
          ConnectionFailed
        } else {
          Disconnected
        },
      )
  }
}
