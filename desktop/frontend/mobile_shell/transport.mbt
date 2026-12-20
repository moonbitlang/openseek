///|
#external
priv type Host

///|
// language = javascript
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
// language = javascript
extern "js" fn Host::capabilities(self : Host) -> FixedArray[String] =
  #|host => host.capabilities

///|
// language = javascript
extern "js" fn Host::href(self : Host) -> String =
  #|host => host.href

///|
// language = javascript
extern "js" fn Host::android(self : Host) -> Bool =
  #|host => host.android

///|
// language = javascript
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
// language = javascript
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
  let capabilities = negotiate(offered)
  guard !capabilities.is_empty() else { return }
  let current = Session::new(
    @uuid.mint(),
    capabilities,
    value => host.send(value),
    composer_cloud_only=offered.contains("composerCloudOnly"),
  )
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
    if domain.initially_empty() {
      state(domain, Json::null())
    }
  }
  if owns(HostedSurfaces) {
    start_hosted_surfaces()
  }
}
