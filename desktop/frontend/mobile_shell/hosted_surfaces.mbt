///|
/// Register the owning component's dialog before `showModal()` opens it so
/// UIKit can capture the unobscured backdrop. The browser still owns focus and
/// dismissal.
pub fn prepare_transfer_dialog(dialog : @dom.HTMLDialogElement) -> Unit {
  if !owns(Transfers) && hosted_layout.val is Some(layout) {
    layout.open(dialog)
  }
}

///|
priv suberror HostedTransferSub {
  HostedTransferSub
}

///|
/// Schedule a hosted-surface layout refresh when an open transfer modal
/// unmounts, even if it unmounts without firing a native `close` event.
pub fn hosted_transfer_subscription(key : String) -> @sub.Sub {
  @sub.custom_sub(key, Local, HostedTransferSub, (payload, _) => {
    guard payload is HostedTransferSub else { return None }
    Some({
      unload: _ => if hosted_layout.val is Some(layout) { layout.schedule() },
      update_tagger: _ => (),
    })
  })
}

///|
#external
priv type HostedLayout

///|
let hosted_layout : Ref[HostedLayout?] = Ref(None)

///|
// language = javascript
extern "js" fn HostedLayout::open(
  self : HostedLayout,
  dialog : @dom.HTMLDialogElement,
) -> Unit =
  #|(layout, dialog) => layout.open(dialog)

///|
// language = javascript
extern "js" fn HostedLayout::schedule(self : HostedLayout) -> Unit =
  #|layout => layout.schedule()

///|
// language = javascript
extern "js" fn HostedLayout::stop(self : HostedLayout) -> Unit =
  #|layout => layout.stop()

///|
// language = javascript
extern "js" fn HostedLayout::prepared(
  self : HostedLayout,
  token : String,
  available : Bool,
) -> Bool =
  #|(layout, token, available) => layout.prepared(token, available)

///|
// language = javascript
extern "js" fn HostedLayout::keyboard(
  self : HostedLayout,
  token : String,
  moving : Bool,
  visible : Bool,
) -> Bool =
  #|(layout, token, moving, visible) => layout.keyboard(token, moving, visible)

///|
priv enum SurfaceAction {
  Prepared(token~ : String, available~ : Bool)
  Keyboard(token~ : String, moving~ : Bool, visible~ : Bool)
}

///|
let hosted_surfaces : Endpoint[SurfaceAction] = {
  domain: HostedSurfaces,
  decode: (action, data) => {
    guard data is { "token": String(token), .. } && !token.is_blank() else {
      return None
    }
    match (action, data) {
      ("prepared", { "available": available, .. }) =>
        Some(Prepared(token~, available=@json.from_json(available))) catch {
          _ => None
        }
      ("keyboard", { "moving": moving, "visible": visible, .. }) =>
        Some(
          Keyboard(
            token~,
            moving=@json.from_json(moving),
            visible=@json.from_json(visible),
          ),
        ) catch {
          _ => None
        }
      _ => None
    }
  },
}

///|
fn bounds_data(rect : @dom.DOMRect) -> Json {
  {
    "x": rect.get_x(),
    "y": rect.get_y(),
    "width": rect.get_width(),
    "height": rect.get_height(),
  }
}

///|
fn start_hosted_surfaces() -> Unit {
  let layout = install_hosted_layout(
    (theme, file, token, rect) => {
      let transfer : Json = if token.to_option() is Some(token) &&
        rect.to_option() is Some(rect) {
        { "token": token, "rect": bounds_data(rect) }
      } else {
        Json::null()
      }
      state(HostedSurfaces, {
        "theme": theme,
        "file": file.to_option().map_or(Json::null(), bounds_data),
        "transfer": transfer,
      })
    },
    token => {
      event(HostedSurfaces, {
        "event": "backdrop",
        "token": token.to_option().map_or(Json::null(), Json::string),
      })
      |> ignore
    },
    conversation_exposed,
  )
  hosted_layout.val = Some(layout)
  ignore(
    hosted_surfaces.bind(
      (action, finish) => {
        let handled = match action {
          Prepared(token~, available~) => layout.prepared(token, available)
          Keyboard(token~, moving~, visible~) =>
            layout.keyboard(token, moving, visible)
        }
        guard handled else { return false }
        finish(Completed)
        true
      },
      on_visibility=_ => layout.schedule(),
    ),
  )
}

///|
fn stop_hosted_surfaces() -> Unit {
  if hosted_layout.val is Some(layout) {
    layout.stop()
    hosted_layout.val = None
  }
}

///|
// language = javascript
extern "js" fn install_hosted_layout(
  publish : (
    String,
    @js.Nullable[@dom.DOMRect],
    @js.Nullable[String],
    @js.Nullable[@dom.DOMRect],
  ) -> Unit,
  capture : (@js.Nullable[String]) -> Unit,
  exposed : () -> Bool,
) -> HostedLayout =
  #|(publish, capture, exposed) => {
  #|  const root = document.documentElement;
  #|  const contrast = matchMedia('(prefers-contrast: more)');
  #|  const reduced = matchMedia('(prefers-reduced-transparency: reduce)');
  #|  const listeners = new AbortController();
  #|  const options = {capture:true, signal:listeners.signal};
  #|  const resize = new ResizeObserver(schedule);
  #|  const appearance = new MutationObserver(schedule);
  #|  appearance.observe(root, {attributes:true, attributeFilter:['data-ios-opaque', 'data-theme']});
  #|  let toolbar, opening, frame = 0, stopped = false;
  #|  let panes = new Set();
  #|  let moving = false, keyboardVisible = false;
  #|  const theme = () => root.dataset.theme || (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light');
  #|  const fits = () => !window.visualViewport || (Math.abs(visualViewport.width - root.clientWidth) < 1 &&
  #|    !visualViewport.offsetLeft && !visualViewport.offsetTop);
  #|  const translucent = () => fits() && !root.hasAttribute('data-ios-opaque') && !contrast.matches && !reduced.matches;
  #|  function schedule() {
  #|    if (!frame && !stopped) frame = requestAnimationFrame(() => { frame = 0; update(); });
  #|  }
  #|  function bounds(node) {
  #|    if (!node?.isConnected || getComputedStyle(node).visibility !== 'visible') return null;
  #|    const rect = node.getBoundingClientRect();
  #|    const {x, y, width, height} = rect;
  #|    return width > 0 && height > 0 && x < innerWidth && y < innerHeight && x + width > 0 && y + height > 0
  #|      ? rect : null;
  #|  }
  #|  function mask(next, rect) {
  #|    for (const pane of panes) if (!next.has(pane)) {
  #|      pane.removeAttribute('data-ios-transfer-pane');
  #|      pane.style.removeProperty('--ios-transfer-in-pane');
  #|    }
  #|    for (const pane of next) {
  #|      const r = pane.getBoundingClientRect();
  #|      pane.style.setProperty('--ios-transfer-in-pane', (rect.x-r.x) + 'px ' + (rect.y-r.y) + 'px');
  #|      pane.toggleAttribute('data-ios-transfer-pane', true);
  #|    }
  #|    panes = next;
  #|  }
  #|  function clearForm() {
  #|    if (opening) {
  #|      resize.unobserve(opening.node);
  #|      opening.node.removeAttribute('data-seekmoon-transfer');
  #|      capture(null);
  #|    }
  #|    opening = null;
  #|    moving = keyboardVisible = false;
  #|    delete root.dataset.iosTransferGlass;
  #|    mask(new Set());
  #|  }
  #|  function open(node) {
  #|    if (node.open) return;
  #|    clearForm();
  #|    if (stopped || !translucent() || document.querySelector('dialog:modal, [popover]:popover-open')) return;
  #|    opening = {node, token:crypto.randomUUID(), width:innerWidth, theme:theme()};
  #|    node.setAttribute('data-seekmoon-transfer', '');
  #|    resize.observe(node);
  #|    capture(opening.token);
  #|    schedule();
  #|  }
  #|  function update() {
  #|    if (opening && !opening.node.matches(':modal')) clearForm();
  #|    const layers = document.querySelectorAll('dialog:modal, [popover]:popover-open');
  #|    const node = opening?.node;
  #|    const usable = translucent();
  #|    const rect = usable && node && layers.length === 1 && layers[0] === node &&
  #|      opening.width === innerWidth && opening.theme === theme() && !moving &&
  #|      (!node.contains(document.activeElement) || !document.activeElement.matches(':read-write') || keyboardVisible)
  #|      ? bounds(node) : null;
  #|    const next = new Set();
  #|    if (rect) {
  #|      root.dataset.iosTransferGlass ||= 'pending';
  #|      root.style.setProperty('--ios-transfer-size', rect.width + 'px ' + rect.height + 'px');
  #|      root.style.setProperty('--ios-transfer-position', rect.x + 'px ' + rect.y + 'px');
  #|      for (const pane of node.parentElement.children) {
  #|        if (pane instanceof HTMLElement && pane !== node && !(pane instanceof HTMLDialogElement)) next.add(pane);
  #|      }
  #|    } else { delete root.dataset.iosTransferGlass; }
  #|    mask(next, rect);
  #|    const file = usable && !layers.length && toolbar?.hasAttribute('active') && exposed() ? bounds(toolbar) : null;
  #|    root.toggleAttribute('data-ios-file-glass', !!file);
  #|    if (file) root.style.setProperty('--ios-file-bar-height', file.height + 'px');
  #|    const transfer = root.dataset.iosTransferGlass !== 'web' ? rect : null;
  #|    publish(theme(), file, transfer ? opening.token : null, transfer);
  #|  }
  #|  customElements.define('seekmoon-file-toolbar', class extends HTMLElement {
  #|    static get observedAttributes() { return ['active']; }
  #|    connectedCallback() { if (!stopped) { toolbar = this; resize.observe(this); schedule(); } }
  #|    disconnectedCallback() { if (toolbar === this) { resize.unobserve(this); toolbar = null; schedule(); } }
  #|    attributeChangedCallback() { schedule(); }
  #|  });
  #|  function scheduleActive() {
  #|    if (opening || toolbar?.hasAttribute('active')) schedule();
  #|  }
  #|  for (const event of ['focusin','focusout','toggle','close','transitionend','transitioncancel','scroll'])
  #|    document.addEventListener(event, scheduleActive, options);
  #|  for (const [target, event] of [[window,'resize'],[window.visualViewport,'resize'],[window.visualViewport,'scroll'],
  #|      [contrast,'change'],[reduced,'change']]) target?.addEventListener(event, schedule, options);
  #|  schedule();
  #|  function active(token) {
  #|    return opening && token === opening.token && opening.node.matches(':modal');
  #|  }
  #|  return {open, schedule, prepared(token, available) {
  #|    if (!active(token) || root.dataset.iosTransferGlass !== 'pending') return false;
  #|    root.dataset.iosTransferGlass = available ? 'shown' : 'web';
  #|    schedule();
  #|    return true;
  #|  }, keyboard(token, isMoving, visible) {
  #|    if (!active(token)) return false;
  #|    moving = isMoving; keyboardVisible = visible;
  #|    schedule();
  #|    return true;
  #|  }, stop() {
  #|    stopped = true;
  #|    cancelAnimationFrame(frame);
  #|    listeners.abort();
  #|    resize.disconnect(); appearance.disconnect();
  #|    clearForm();
  #|    root.removeAttribute('data-ios-file-glass');
  #|  }};
  #|}
