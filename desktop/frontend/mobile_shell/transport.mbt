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
  #|  const send = ios?.postMessage ? raw => ios.postMessage(JSON.parse(raw)) :
  #|    android?.postMessage ? raw => android.postMessage(raw) : null;
  #|  return send && {capabilities: offer.capabilities.filter(v => typeof v === 'string'), href: location.href, send};
  #|}

///|
extern "js" fn Host::capabilities(self : Host) -> FixedArray[String] =
  #|host => host.capabilities

///|
extern "js" fn Host::href(self : Host) -> String =
  #|host => host.href

///|
extern "js" fn Host::send(self : Host, raw : String) -> Bool =
  #|(host, raw) => { try { host.send(raw); return true; } catch { return false; } }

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
  #|  };
  #|}

///|
pub fn start() -> Unit {
  guard session.val is None && get_host().to_option() is Some(host) else {
    return
  }
  let offered = host.capabilities()
  let drawer = ["account", "cloudHistory", "sidebar", "workspaces"].all(name => {
    offered.contains(name)
  })
  let capabilities = domains.filter(domain => {
    guard offered.contains(domain.name()) else { return false }
    match domain {
      Sidebar | Workspaces => drawer
      HostedSurfaces =>
        offered.contains("transcript") && offered.contains("presentation")
      Composer | ChatHeader | Transcript | Skills | SettingsNavigation =>
        offered.contains("presentation")
      SettingsDevices | SettingsMCP =>
        offered.contains("presentation") &&
        offered.contains("settingsNavigation")
      _ => true
    }
  })
  guard !capabilities.is_empty() else { return }
  let current = Session::new(@uuid.mint(), capabilities, value => {
    ignore(host.send(value.stringify()))
  })
  session.val = Some(current)
  let uninstall = install(
    current.id,
    FixedArray::makei(capabilities.length(), i => capabilities[i].name()),
    raw => current.dispatch(raw),
    retire,
  )
  if !host.send(hello(current.id, host.href(), capabilities).stringify()) {
    uninstall()
    session.val = None
    return
  }
  // Unmounted optional components still have an initial snapshot.
  for domain in capabilities {
    match domain {
      Skills
      | SettingsNavigation
      | SettingsDevices
      | SettingsMCP
      | Transcript
      | Composer
      | HostedSurfaces
      | ChatHeader => state(domain, Json::null())
      _ => ()
    }
  }
  if owns(HostedSurfaces) {
    start_hosted_surfaces()
  }
}
