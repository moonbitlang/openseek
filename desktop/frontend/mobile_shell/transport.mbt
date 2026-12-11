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
extern "js" fn Host::send(self : Host, raw : String) -> Unit =
  #|(host, raw) => host.send(raw)

///|
extern "js" fn install(
  id : String,
  capabilities : FixedArray[String],
  dispatch : (String) -> Bool,
  retire : () -> Unit,
) -> Unit =
  #|(id, capabilities, dispatch, retire) => {
  #|  document.documentElement.dataset.seekmoonMobileShell = capabilities.join(' ');
  #|  window.consoleMobileShellV2 = Object.freeze({documentId: id, capabilities: Object.freeze(capabilities),
  #|    dispatch(command) { try { return dispatch(JSON.stringify(command)); } catch { return false; } }});
  #|  window.addEventListener('pagehide', retire, {once:true});
  #|}

///|
pub fn start() -> Unit {
  guard session.val is None && get_host().to_option() is Some(host) else {
    return
  }
  let offered = host.capabilities()
  let capabilities = domains.filter(domain => offered.contains(domain.name()))
  guard !capabilities.is_empty() else { return }
  let current = Session::new(@uuid.mint(), capabilities, value => {
    host.send(value.stringify())
  })
  session.val = Some(current)
  install(
    current.id,
    FixedArray::makei(capabilities.length(), i => capabilities[i].name()),
    raw => current.dispatch(raw),
    retire,
  )
  (current.send)(hello(current.id, host.href(), capabilities))
}
