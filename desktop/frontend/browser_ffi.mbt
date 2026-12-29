// Browser bindings not yet exposed by Rabbita. Keep foreign definitions
// together, separate from application state and interaction policy.

///|
/// Browser preferences are read at startup and when a language is selected.
// language = javascript
extern "js" fn browser_language_values() -> FixedArray[String] =
  #|() => typeof navigator === 'undefined' ? [] : Array.from(navigator.languages || [navigator.language]).filter(x => typeof x === 'string')

///|
// language = javascript
extern "js" fn titlebar_overlay_classes(
  root : @dom.Element,
  visible : Bool,
  custom : Bool,
) -> Unit =
  #| (root, visible, custom) => {
  #|   root.classList.toggle('native-titlebar-overlay', visible);
  #|   root.classList.toggle('native-titlebar-custom', visible && custom);
  #| }

///|
// A synchronous bridge throw must become a rejected promise as well.
extern "js" fn read_titlebar_area(bridge : @js.Value) -> @js.Promise[@js.Value] = "async bridge => await bridge.getTitlebarArea()"

///|
extern "js" fn subscribe_titlebar_changes(
  bridge : @js.Value,
  refresh : () -> Unit,
) -> () -> Unit = "(bridge, refresh) => bridge.events.on('openseek.window.chrome_changed', refresh)"

///|
// language = javascript
extern "js" fn subscribe_titlebar_dialogs(
  change : (Int32) -> Unit,
) -> () -> Unit =
  #| change => {
  #|   const selector = 'dialog:is([data-slot="dialog"], [data-slot="modal-content"])';
  #|   const modals = () => Array.from(document.querySelectorAll(selector + ':modal'));
  #|   let active = [];
  #|   // Removing an open dialog (or its parent) drops its backdrop without a
  #|   // closing beforetoggle. Only watch while there is a backdrop to lose.
  #|   const removals = new MutationObserver(() => {
  #|     if (active.some(dialog => !dialog.isConnected)) publish(modals());
  #|   });
  #|   function publish(next) {
  #|     if (!active.length && next.length) removals.observe(document, { childList: true, subtree: true });
  #|     if (!next.length) removals.disconnect();
  #|     active = next;
  #|     change(next.length);
  #|   }
  #|   const beforeToggle = event => {
  #|     if (!event.target.matches(selector)) return;
  #|     // SeekMoon opens these dialogs with showModal. Count the *next*
  #|     // set: beforetoggle runs before the target's :modal state changes.
  #|     const next = modals().filter(dialog => dialog !== event.target);
  #|     if (event.newState === 'open') next.push(event.target);
  #|     publish(next);
  #|   };
  #|   document.addEventListener('beforetoggle', beforeToggle, true);
  #|   publish(modals());
  #|   return () => {
  #|     removals.disconnect();
  #|     document.removeEventListener('beforetoggle', beforeToggle, true);
  #|   };
  #| }

///|
// Composite RUI's 50% black backdrop over a #rrggbb titlebar palette token.
// language = javascript
extern "js" fn titlebar_dialog_color(color : String, depth : Int32) -> String =
  #| (color, depth) => color.replace(/[\da-f]{2}/gi, hex => {
  #|   let channel = parseInt(hex, 16);
  #|   for (let i = 0; i < depth; i++) channel = Math.round(channel * 127 / 255);
  #|   return channel.toString(16).padStart(2, '0');
  #| })

///|
extern "js" fn titlebar_error(message : String) -> Unit = "message => console.error(message)"

///|
// language = javascript
extern "js" fn window_titlebar_overlay_visible() -> Bool =
  #| () => document.documentElement.classList.contains("native-titlebar-overlay")

///|
extern "js" fn has_dom_document() -> Bool =
  #|() => typeof document === 'object'

///|
extern "js" fn focus_element_by_id(id : String, select : Bool) -> Unit =
  #|(id, select) => {
  #|  if (typeof document !== 'object') return;
  #|  const el = document.getElementById(id);
  #|  if (!el) return;
  #|  el.focus({ preventScroll: true });
  #|  if (select && typeof el.select === 'function') el.select();
  #|}

///|
extern "js" fn blur_active_element_by_id(id : String) -> Unit =
  #|id => {
  #|  if (typeof document !== 'object') return;
  #|  const el = document.getElementById(id);
  #|  if (el && document.activeElement === el && typeof el.blur === 'function') el.blur();
  #|}

///|
extern "js" fn dom_selection_seed_in(container_id : String) -> String =
  #|id => {
  #|  if (typeof window !== 'object' || typeof document !== 'object') return '';
  #|  const root = document.getElementById(id);
  #|  const sel = window.getSelection?.();
  #|  if (!root || !sel || sel.isCollapsed || !sel.anchorNode || !sel.focusNode) return '';
  #|  if (!root.contains(sel.anchorNode) || !root.contains(sel.focusNode)) return '';
  #|  const text = sel.toString();
  #|  return !text || text.length > 200 || text.includes('\n') || text.includes('\r') ? '' : text;
  #|}

///|
extern "js" fn has_page_find_ime_key_code(event : @dom.KeyboardEvent) -> Bool =
  #|event => event.keyCode === 229

///|
extern "js" fn input_value_by_id(id : String) -> String =
  #|id => {
  #|  if (typeof document !== 'object') return '';
  #|  const el = document.getElementById(id);
  #|  return el && typeof el.value === 'string' ? el.value : '';
  #|}

///|
extern "js" fn capture_input_selection_by_id(id : String) -> @js.Value =
  #|id => {
  #|  if (typeof document !== 'object') return null;
  #|  const el = document.getElementById(id);
  #|  if (!el) return null;
  #|  return {
  #|    focused: document.activeElement === el,
  #|    value: el.value,
  #|    start: el.selectionStart,
  #|    end: el.selectionEnd,
  #|    dir: el.selectionDirection || 'none',
  #|  };
  #|}

///|
extern "js" fn restore_input_selection_by_id(
  id : String,
  snapshot : @js.Value,
) -> Unit =
  #|(id, snap) => {
  #|  if (typeof document !== 'object' || !snap || !snap.focused) return;
  #|  const el = document.getElementById(id);
  #|  if (!el) return;
  #|  const start = el.value === snap.value ? snap.start : el.selectionStart;
  #|  const end = el.value === snap.value ? snap.end : el.selectionEnd;
  #|  const dir = el.value === snap.value ? snap.dir : (el.selectionDirection || 'none');
  #|  el.focus({ preventScroll: true });
  #|  if (typeof start === 'number' && typeof end === 'number' && typeof el.setSelectionRange === 'function') {
  #|    try { el.setSelectionRange(start, end, dir); } catch (_) {}
  #|  }
  #|}

///|
extern "js" fn subscribe_found_in_page(
  bridge : @js.Value,
  on_event : (@js.Value) -> Unit,
) -> () -> Unit = "(bridge, onEvent) => bridge.events.on('openseek.app.found_in_page', onEvent)"
