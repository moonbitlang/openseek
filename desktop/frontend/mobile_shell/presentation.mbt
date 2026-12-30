///|
priv struct Foreground {
  kind : String
  page : String?
  id : String
  account_epoch : Int32
  transcript_visible : Bool
  workspace_overlay : Bool
}

///|
let foreground : Ref[Foreground?] = Ref(None)

///|
pub fn presentation_id() -> String? {
  foreground.val.map(layer => layer.id)
}

///|
fn presentation_data(domain : Domain, data : Json) -> Json {
  guard domain.presentation_scoped() &&
    data is Object(fields) &&
    foreground.val is Some(layer) else {
    return data
  }
  let scoped = fields.copy()
  scoped["presentationId"] = Json::string(layer.id)
  Json::object(scoped)
}

///|
/// A hosted tool's own popovers share its toolbar. A dialog, even inside
/// that tool, covers the toolbar and must retire its native commands.
// language = javascript
extern "js" fn has_web_overlay() -> Bool =
  #|() => document.querySelector('dialog[open], [popover]:popover-open:not(.mobile-hosted-tool *)') !== null

///|
pub fn observe_web_overlay(changed : (Bool) -> Unit) -> () -> Unit {
  observe_overlay(has_web_overlay, changed)
}

///|
// language = javascript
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
pub fn is_file_workspace(kind : String, page : String?) -> Bool {
  kind == "workspacePanel" &&
  page is Some("files" | "search" | "changes" | "file" | "diff")
}

///|
fn Foreground::visible(self : Foreground, domain : Domain) -> Bool {
  match domain {
    Skills | SkillsContent => self.kind == "skills"
    Schedules => self.kind == "schedules"
    Overview => self.kind == "overview"
    WorkspacePanel => self.kind == "workspacePanel"
    DocumentToolbar =>
      self.kind == "none" ||
      (
        self.kind == "workspacePanel" &&
        self.page is Some("file" | "diff") &&
        !self.workspace_overlay
      )
    InlineSurfaces => self.kind == "none" || self.kind == "inlineSurfaces"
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
    ContextMenu =>
      self.kind == "none" || is_file_workspace(self.kind, self.page)
    Recovery
    | Composer
    | ComposerControls
    | ComposerPickers
    | ChatHeader
    | ChatBanner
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
  // Save results belong to a request, not the overlay visible on return
  // from the picker. Toast dismissal and checkout also work over dialogs.
  domain == ExportSave ||
  domain == HostedSurfaces ||
  domain == Notifications ||
  domain == NativePush ||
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
  workspace_overlay~ : Bool = false,
) -> Unit {
  let previous = foreground.val
  let (id, new_presentation) = match previous {
    Some(layer) if layer.kind == kind &&
      layer.page == page &&
      layer.workspace_overlay == workspace_overlay &&
      layer.account_epoch == account_epoch => (layer.id, false)
    _ => (@uuid.mint(), true)
  }
  let layer : Foreground = {
    kind,
    page,
    id,
    account_epoch,
    transcript_visible,
    workspace_overlay,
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
    if workspace_overlay {
      snapshot["webOverlay"] = Json::boolean(true)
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
