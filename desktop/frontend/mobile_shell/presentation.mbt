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
      | SettingsNavigation
      | SettingsDevices
      | SettingsMCP
      | ChatHeader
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
extern "js" fn has_web_overlay() -> Bool =
  #|() => document.querySelector('dialog[open], [popover]:popover-open') !== null

///|
/// Web-owned dialogs and popovers are the browser's top layer. Listen to their
/// standard lifecycle, and to removal while covered (removal fires no close).
pub extern "js" fn observe_web_overlay(changed : (Bool) -> Unit) -> () -> Unit =
  #|changed => {
  #|  let covered = false;
  #|  const removed = new MutationObserver(sync);
  #|  function sync() {
  #|    const next = !!document.querySelector('dialog[open], [popover]:popover-open');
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
extern "js" fn cover_composer(covered : Bool) -> Unit =
  #|covered => globalThis.consoleComposerV1?.setCovered?.(covered)

///|
fn Foreground::visible(self : Foreground, domain : Domain) -> Bool {
  match domain {
    Skills => self.kind == "skills"
    SettingsNavigation | SettingsDevices | SettingsMCP =>
      self.kind == "settings"
    Transcript => self.kind == "none" && self.transcript_visible
    Composer | ChatHeader | Sidebar | CloudHistory | Workspaces =>
      self.kind == "none"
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
  // The registered form lives in the Web top layer. Its commands validate the
  // active modal and its own token, even when conversation controls are covered.
  domain == HostedSurfaces ||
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
    let snapshot : Map[String, Json] = {
      "kind": kind,
      "presentationId": id,
      "accountScope": account_epoch.to_string(),
    }
    if page is Some(value) {
      snapshot["page"] = Json::string(value)
    }
    state(Presentation, Json::object(snapshot))
    if !owns(Composer) {
      cover_composer(kind != "none")
    }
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

///|
pub fn bind_controls(
  domain : Domain,
  perform : (String, String, (Outcome) -> Unit) -> Bool,
  on_visibility? : (Bool) -> Unit,
) -> () -> Unit {
  bind(
    domain,
    (command, finish) => {
      command.data is { "token": String(token), .. } &&
      perform(token, command.action, finish)
    },
    on_visibility?,
  )
}
