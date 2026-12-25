///|
/// Parsed, inert browser content. MoonBit owns all policy applied to this tree;
/// the browser owns only HTML parsing and fragment insertion.
#external
priv type MarkdownParsedContent

///|
#external
priv type MarkdownTargetRegistry

///|
#external
priv type MarkdownTargetToken

///|
// language = javascript
extern "js" fn new_markdown_target_registry() -> MarkdownTargetRegistry =
  #| () => {
  #|   const slot = Symbol.for(
  #|     "moonbitlang/editor/internal/viewer/browser/markdown/target-registry",
  #|   );
  #|   return globalThis[slot] || (globalThis[slot] = new WeakMap());
  #| }

///|
let markdown_target_registry : MarkdownTargetRegistry = new_markdown_target_registry()

///|
/// Installs one active lifetime per reusable target without writing ownership
/// state onto caller DOM.
// language = javascript
extern "js" fn install_markdown_target_lifetime(
  registry : MarkdownTargetRegistry,
  target : @rdom.Element,
  dispose : () -> Unit,
) -> MarkdownTargetToken =
  #| (registry, target, dispose) => {
  #|   const previous = registry.get(target);
  #|   if (previous) previous.dispose();
  #|   const token = { dispose };
  #|   registry.set(target, token);
  #|   return token;
  #| }

///|
// language = javascript
extern "js" fn clear_markdown_target_lifetime(
  registry : MarkdownTargetRegistry,
  target : @rdom.Element,
  token : MarkdownTargetToken,
) -> Unit =
  #| (registry, target, token) => {
  #|   if (registry.get(target) === token) registry.delete(target);
  #| }

///|
extern "js" fn markdown_target_lifetime_is_current(
  registry : MarkdownTargetRegistry,
  target : @rdom.Element,
  token : MarkdownTargetToken,
) -> Bool = "(registry, target, token) => registry.get(target) === token"

///|
/// `ownerDocument` is not exposed by the current Rabbita DOM bindings.
extern "js" fn markdown_owner_document(
  target : @rdom.Element,
) -> @rdom.Document = "(target) => target.ownerDocument || globalThis.document"

///|
/// Template content stays detached until MoonBit has removed or rewritten
/// every policy-sensitive node.
// language = javascript
extern "js" fn parse_markdown_content(
  document : @rdom.Document,
  html : String,
) -> MarkdownParsedContent =
  #| (document, html) => {
  #|   const template = document.createElement("template");
  #|   template.innerHTML = html;
  #|   return template.content || template;
  #| }

///|
extern "js" fn markdown_content_query_all(
  content : MarkdownParsedContent,
  selector : String,
) -> FixedArray[@rdom.Element] = "(content, selector) => Array.from(content.querySelectorAll(selector))"

///|
extern "js" fn replace_target_with_markdown_content(
  target : @rdom.Element,
  content : MarkdownParsedContent,
) -> Unit = "(target, content) => target.replaceChildren(content)"

///|
extern "js" fn markdown_attribute_names(
  element : @rdom.Element,
) -> FixedArray[String] = "(element) => Array.from(element.getAttributeNames())"

///|
extern "js" fn markdown_element_tag(element : @rdom.Element) -> String = "(element) => String(element.localName || element.tagName || '').toLowerCase()"

///|
extern "js" fn remove_markdown_element(element : @rdom.Element) -> Unit = "(element) => element.remove()"

///|
// language = javascript
extern "js" fn disable_markdown_input(element : @rdom.Element) -> Unit =
  #| (element) => {
  #|   element.disabled = true;
  #|   element.setAttribute("disabled", "");
  #| }

///|
extern "js" fn markdown_event_button(event : @rdom.Event) -> Int32 = "(event) => event.button === undefined ? -1 : Number(event.button)"

///|
extern "js" fn markdown_event_key(event : @rdom.Event) -> String = "(event) => String(event.key || '')"

///|
extern "js" fn markdown_event_delta_x(event : @rdom.Event) -> Double = "(event) => Number(event.deltaX || 0)"

///|
extern "js" fn markdown_event_delta_y(event : @rdom.Event) -> Double = "(event) => Number(event.deltaY || 0)"

///|
extern "js" fn markdown_event_shift_key(event : @rdom.Event) -> Bool = "(event) => event.shiftKey === true"

///|
extern "js" fn markdown_node_text_content(node : @rdom.Node) -> String = "(node) => String(node.textContent || '')"

///|
/// The focused fake DOM predates `Node.contains`; real browser targets take the
/// strict branch.
extern "js" fn markdown_target_contains_if_supported(
  target : @rdom.Element,
  child : @rdom.Element,
) -> Bool = "(target, child) => typeof target.contains !== 'function' || target.contains(child)"

///|
extern "js" fn is_js_function(value : @js.Value) -> Bool = "value => typeof value === 'function'"

///|
extern "js" fn document_id_is_available(
  document : @rdom.Document,
  id : String,
) -> Bool = "(doc, id) => typeof doc?.getElementById !== 'function' || !doc.getElementById(id)"

///|
/// Runs `task` after the current synchronous work and before the next paint.
extern "js" fn queue_markdown_microtask(task : () -> Unit) -> Unit = "(task) => queueMicrotask(task)"
