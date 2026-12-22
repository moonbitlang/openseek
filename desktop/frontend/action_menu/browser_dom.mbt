// Missing Rabbita DOM bindings only. Menu policy and listener lifetimes live
// in MoonBit; these bindings do not own application state.

///|
#external
priv type BrowserSelection

///|
#external
priv type BrowserRange

///|
// language = javascript
extern "js" fn browser_selection() -> @js.Nullable[BrowserSelection] =
  #| () => document.getSelection()

///|
// language = javascript
extern "js" fn BrowserSelection::collapsed(self : BrowserSelection) -> Bool =
  #| selection => selection.isCollapsed

///|
// language = javascript
extern "js" fn BrowserSelection::count(self : BrowserSelection) -> Int32 =
  #| selection => selection.rangeCount

///|
// language = javascript
extern "js" fn BrowserSelection::text(self : BrowserSelection) -> String =
  #| selection => selection.toString()

///|
// language = javascript
extern "js" fn BrowserSelection::range(
  self : BrowserSelection,
  index : Int32,
) -> BrowserRange =
  #| (selection, index) => selection.getRangeAt(index)

///|
// language = javascript
extern "js" fn BrowserRange::bounds(self : BrowserRange) -> @dom.DOMRect =
  #| range => range.getBoundingClientRect()

///|
/// The element that contains the whole range.
// language = javascript
extern "js" fn BrowserRange::container(
  self : BrowserRange,
) -> @js.Nullable[@dom.Element] =
  #| range => {
  #|   const node = range.commonAncestorContainer
  #|   return node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement
  #| }

///|
/// Paint the current selection's range as the named CSS custom highlight, so
/// it stays visible after the native selection moves elsewhere.
// language = javascript
extern "js" fn pin_selection_highlight(name : String) -> Unit =
  #| name => {
  #|   const selection = document.getSelection()
  #|   if (!globalThis.Highlight || !selection || selection.rangeCount === 0) {
  #|     return
  #|   }
  #|   CSS.highlights.set(name, new Highlight(selection.getRangeAt(0).cloneRange()))
  #| }

///|
// language = javascript
extern "js" fn clear_selection_highlight(name : String) -> Unit =
  #| name => {
  #|   if (globalThis.Highlight) CSS.highlights.delete(name)
  #| }

///|
// language = javascript
extern "js" fn viewport_width() -> Double =
  #| () => window.innerWidth

///|
// language = javascript
extern "js" fn viewport_height() -> Double =
  #| () => window.innerHeight

///|
// language = javascript
extern "js" fn anchor_href(anchor : @dom.Element) -> String =
  #| anchor => anchor.href

///|
// language = javascript
extern "js" fn anchor_protocol(anchor : @dom.Element) -> String =
  #| anchor => anchor.protocol

///|
/// WebKit does not send contextmenu for every touch hold. Feed a stationary
/// press through the existing region handler. Let scroll, selection and taps
/// pass through unless that handler consumed the gesture.
// language = javascript
extern "js" fn install_context_press() -> () -> Unit =
  #| () => {
  #|   let timer, start, handled = false;
  #|   const reset = () => { clearTimeout(timer); start = null; handled = false; };
  #|   const begin = event => {
  #|     reset();
  #|     if (event.touches.length !== 1 || event.defaultPrevented) return;
  #|     const el = event.target.closest?.('[data-context-file], a[href]:not([download])');
  #|     const region = el?.closest('[data-content-context]');
  #|     if (!region || (!el.hasAttribute('data-context-file') && region.dataset.contentContext !== 'transcript')) return;
  #|     start = event.touches[0];
  #|     timer = setTimeout(() => {
  #|       if (!el.isConnected || !el.contains(document.elementFromPoint(start.clientX, start.clientY))) return;
  #|       handled = !el.dispatchEvent(new MouseEvent('contextmenu', {
  #|         bubbles: true, cancelable: true, clientX: start.clientX, clientY: start.clientY
  #|       }));
  #|     }, 500);
  #|   };
  #|   const move = event => {
  #|     const point = event.touches[0];
  #|     if (start && Math.hypot(point.clientX - start.clientX, point.clientY - start.clientY) > 10) reset();
  #|   };
  #|   const end = event => { if (handled && event.cancelable) event.preventDefault(); reset(); };
  #|   const listeners = {touchstart: begin, touchmove: move, touchcancel: reset, touchend: end, contextmenu: reset};
  #|   for (const [name, fn] of Object.entries(listeners)) {
  #|     document.addEventListener(name, fn, {capture:true, passive:name !== 'touchend'});
  #|   }
  #|   return () => {
  #|     reset();
  #|     for (const [name, fn] of Object.entries(listeners)) document.removeEventListener(name, fn, true);
  #|   };
  #| }
