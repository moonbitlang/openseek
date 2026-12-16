///|
priv struct Foreground {
  kind : String
  page : String?
  id : String
  account_epoch : Int32
  transcript_visible : Bool
}

///|
let foreground : Ref[Foreground?] = Ref(None)

///|
pub fn presentation_id() -> String? {
  foreground.val.map(layer => layer.id)
}

///|
fn presentation_data(domain : Domain, data : Json) -> Json {
  match (domain, data, foreground.val) {
    (
      Skills
      | Recovery
      | SkillsContent
      | Schedules
      | Transfers
      | ApiSetup
      | DeviceDialogs
      | ProjectPicker
      | SettingsGeneral
      | SettingsData
      | SettingsEngine
      | SettingsNavigation
      | SettingsAppearance
      | SettingsDevices
      | SettingsMCP
      | ChatHeader
      | Questions
      | Notifications
      | ContextMenu
      | Transcript,
      Object(fields),
      Some(layer),
    ) => {
      let scoped = fields.copy()
      scoped["presentationId"] = Json::string(layer.id)
      Json::object(scoped)
    }
    _ => data
  }
}

///|
/// A hosted tool's own popovers share its toolbar. A dialog, even inside
/// that tool, covers the toolbar and must retire its native commands.
extern "js" fn has_web_overlay() -> Bool =
  #|() => document.querySelector('dialog[open], [popover]:popover-open:not(.mobile-hosted-tool *)') !== null

///|
pub fn observe_web_overlay(changed : (Bool) -> Unit) -> () -> Unit {
  observe_overlay(has_web_overlay, changed)
}

///|
extern "js" fn observe_overlay(
  is_covered : () -> Bool,
  changed : (Bool) -> Unit,
) -> () -> Unit =
  #|(isCovered, changed) => {
  #|  let covered = false;
  #|  const removed = new MutationObserver(sync);
  #|  function sync() {
  #|    const next = isCovered();
  #|    if (covered === next) return;
  #|    covered = next;
  #|    if (next) removed.observe(document, {subtree:true, childList:true});
  #|    else removed.disconnect();
  #|    changed(next);
  #|  }
  #|  const attributes = new MutationObserver(sync);
  #|  attributes.observe(document, {subtree:true, attributes:true, attributeFilter:['open']});
  #|  document.addEventListener('toggle', sync, true);
  #|  sync();
  #|  return () => { removed.disconnect(); attributes.disconnect(); document.removeEventListener('toggle', sync, true); };
  #|}

///|
fn Foreground::visible(self : Foreground, domain : Domain) -> Bool {
  match domain {
    Skills | SkillsContent => self.kind == "skills"
    Schedules => self.kind == "schedules"
    Transfers => self.kind == "transfers"
    ApiSetup => self.kind == "apiSetup"
    DeviceDialogs => self.kind == "deviceDialogs"
    ProjectPicker => self.kind == "projectPicker"
    SettingsNavigation
    | SettingsGeneral
    | SettingsData
    | SettingsEngine
    | SettingsAppearance
    | SettingsDevices
    | SettingsMCP => self.kind == "settings"
    Transcript | Questions => self.kind == "none" && self.transcript_visible
    Recovery
    | Composer
    | ContextMenu
    | ComposerControls
    | ChatHeader
    | Sidebar
    | CloudHistory
    | Workspaces => self.kind == "none"
    _ => true
  }
}

///|
/// The Web editor may still have keyboard focus until the next DOM commit.
pub fn conversation_exposed() -> Bool {
  !owns(Presentation) ||
  (foreground.val is Some({ kind: "none", .. }) && !has_web_overlay())
}

///|
pub fn allows(domain : Domain) -> Bool {
  if session.val is Some({ retired: true, .. }) {
    return false
  }
  // Registered forms validate their own modal and token. Toast dismissal
  // and checkout details also remain available over dialogs.
  domain == HostedSurfaces ||
  domain == Notifications ||
  !owns(domain) ||
  !owns(Presentation) ||
  (foreground.val is Some(layer) && layer.visible(domain) && !has_web_overlay())
}

///|
pub fn present(
  kind : String,
  page : String?,
  account_epoch : Int32,
  transcript_visible~ : Bool,
) -> Unit {
  let previous = foreground.val
  let (id, new_presentation) = match previous {
    Some(layer) if layer.kind == kind &&
      layer.page == page &&
      layer.account_epoch == account_epoch => (layer.id, false)
    _ => (@uuid.mint(), true)
  }
  let layer : Foreground = {
    kind,
    page,
    id,
    account_epoch,
    transcript_visible,
  }
  foreground.val = Some(layer)
  if new_presentation {
    if session.val is Some(current) {
      let pending = current.undelivered
      let account_changed = previous is Some(old) &&
        old.account_epoch != account_epoch
      if pending.get(Composer) is Some(Object(_) as editor) {
        // Moving between covering pages won't trigger another visibility callback.
        // Keep the hide, but never carry an old account's draft into the new one.
        if layer.visible(Composer) || !(editor is { "covered": True, .. }) {
          pending.remove(Composer)
        } else if account_changed {
          pending[Composer] = Json::null()
        }
      }
      pending.retain((domain, data) => {
        if data is { "presentationId": _, .. } ||
          (domain == ComposerControls && data is Object(_)) {
          return false
        }
        if account_changed {
          return !(domain is (Account | CloudHistory | Sidebar | Workspaces))
        }
        true
      })
    }
    let snapshot : Map[String, Json] = {
      "kind": kind,
      "presentationId": id,
      "accountScope": account_epoch.to_string(),
    }
    if page is Some(value) {
      snapshot["page"] = Json::string(value)
    }
    state(Presentation, Json::object(snapshot))
  }
  guard session.val is Some(current) && !current.retired else { return }
  for surface, binding in current.bindings {
    guard binding.on_visibility is Some(changed) else { continue }
    let exposed = layer.visible(surface)
    let was_exposed = previous is Some(old) && old.visible(surface)
    if exposed != was_exposed || (new_presentation && exposed) {
      changed(exposed)
    }
  }
}
