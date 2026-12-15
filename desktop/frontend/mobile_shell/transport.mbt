///|
#external
priv type Host

///|
extern "js" fn get_host() -> @js.Nullable[Host] =
  #|() => {
  #|  if (window !== window.top || location.origin !== 'https://moonbit365.com') return null;
  #|  const offer = window.seekMoonMobileShellHost;
  #|  if (offer?.version !== 2 || !Array.isArray(offer.capabilities)) return null;
  #|  const ios = window.webkit?.messageHandlers?.consoleMobileShellV2;
  #|  const android = window.openseekAndroidMobileShellV2;
  #|  const target = ios?.postMessage ? ios : android;
  #|  if (typeof target?.postMessage !== 'function') return null;
  #|  return {capabilities: offer.capabilities.filter(v => typeof v === 'string'), href: location.href,
  #|    target, android: target !== ios};
  #|}

///|
extern "js" fn Host::capabilities(self : Host) -> FixedArray[String] =
  #|host => host.capabilities

///|
extern "js" fn Host::href(self : Host) -> String =
  #|host => host.href

///|
extern "js" fn Host::android(self : Host) -> Bool =
  #|host => host.android

///|
extern "js" fn Host::post(self : Host, body : @js.Value) -> Bool =
  #|(host, body) => { try { host.target.postMessage(body); return true; } catch { return false; } }

///|
/// WebKit accepts structured messages. Android's JavaScript interface accepts JSON text.
fn message_body(data : Json, android~ : Bool) -> @js.Value raise {
  if android {
    @js.Value::cast_from(data.stringify())
  } else {
    @js.Value::from_json(data)
  }
}

///|
fn Host::send(self : Host, data : Json) -> Bool {
  let body = message_body(data, android=self.android()) catch {
    _ => return false
  }
  self.post(body)
}

///|
extern "js" fn install(
  id : String,
  capabilities : FixedArray[String],
  dispatch : (String) -> Bool,
  retire : () -> Unit,
) -> () -> Unit =
  #|(id, capabilities, dispatch, retire) => {
  #|  document.documentElement.dataset.seekmoonMobileShell = capabilities.join(' ');
  #|  document.documentElement.dataset.seekmoonMobilePlatform =
  #|    window.webkit?.messageHandlers?.consoleMobileShellV2 ? 'ios' : 'android';
  #|  window.consoleMobileShellV2 = Object.freeze({documentId: id, capabilities: Object.freeze(capabilities),
  #|    dispatch(command) { try { return dispatch(JSON.stringify(command)); } catch { return false; } }});
  #|  window.addEventListener('pagehide', retire, {once:true});
  #|  return () => {
  #|    window.removeEventListener('pagehide', retire);
  #|    delete window.consoleMobileShellV2;
  #|    delete document.documentElement.dataset.seekmoonMobileShell;
  #|    delete document.documentElement.dataset.seekmoonMobilePlatform;
  #|    // Boot mounts the Web UI synchronously after negotiation. Only a failed
  #|    // hello may release the host's cover without a negotiated page state.
  #|    requestAnimationFrame(() => requestAnimationFrame(() => {
  #|      if (!window.consoleMobileShellV2 && document.getElementById('app')?.childElementCount) {
  #|        window.seekMoonMobileShellHost.webFallbackReady = true;
  #|      }
  #|    }));
  #|  };
  #|}

///|
pub fn start() -> Unit {
  guard session.val is None && get_host().to_option() is Some(host) else {
    return
  }
  let offered = host.capabilities()
  let drawer = [Account, CloudHistory, Sidebar, Workspaces, Presentation].all(domain => {
    offered.contains(domain.name())
  })
  let capabilities = domains.filter(domain => {
    guard offered.contains(domain.name()) else { return false }
    match domain {
      Sidebar | Workspaces => drawer
      Recovery => offered.contains("page") && offered.contains("presentation")
      HostedSurfaces =>
        offered.contains("transcript") && offered.contains("presentation")
      SkillsContent =>
        offered.contains("presentation") && offered.contains("skills")
      ComposerControls =>
        offered.contains("presentation") && offered.contains("composer")
      Composer
      | Questions
      | Notifications
      | ContextMenu
      | ChatHeader
      | Transcript
      | Skills
      | SettingsNavigation
      | Schedules
      | Transfers
      | ProjectPicker
      | ApiSetup => offered.contains("presentation")
      DeviceDialogs =>
        offered.contains("presentation") &&
        offered.contains("settingsNavigation") &&
        offered.contains("settingsDevices")
      SettingsGeneral
      | SettingsData
      | SettingsEngine
      | SettingsAppearance
      | SettingsDevices
      | SettingsMCP =>
        offered.contains("presentation") &&
        offered.contains("settingsNavigation")
      _ => true
    }
  })
  guard !capabilities.is_empty() else { return }
  let current = Session::new(@uuid.mint(), capabilities, value => {
    host.send(value)
  })
  session.val = Some(current)
  let uninstall = install(
    current.id,
    FixedArray::makei(capabilities.length(), i => capabilities[i].name()),
    raw => current.dispatch(raw),
    retire,
  )
  if !current.deliver(hello(current.id, host.href(), capabilities)) {
    uninstall()
    session.val = None
    return
  }
  // Unmounted optional components still have an initial snapshot.
  for domain in capabilities {
    match domain {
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
      | Transcript
      | Composer
      | ComposerControls
      | Questions
      | Notifications
      | ContextMenu
      | HostedSurfaces
      | ChatHeader => state(domain, Json::null())
      _ => ()
    }
  }
  if owns(HostedSurfaces) {
    start_hosted_surfaces()
  }
}
