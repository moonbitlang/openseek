///|
/// Installs a small standards-shaped DOM used by the JS package tests. The
/// parser only implements the safe cmark output surface exercised here; DOM
/// policy remains product code in `install_markdown_dom`.
extern "js" fn install_markdown_test_dom() -> Unit =
  #| () => {
  #|   // rabbita reads DOM collections through `item(index)`, so the fake ones
  #|   // are arrays carrying that method rather than bare arrays.
  #|   const collection = (items) => Object.assign(items, {
  #|     item: (index) => items[index] ?? null,
  #|   });
  #|   const voidTags = new Set(["AREA", "BASE", "BR", "COL", "EMBED", "HR", "IMG", "INPUT", "LINK", "META", "PARAM", "SOURCE", "TRACK", "WBR"]);
  #|   const decode = (value) => value
  #|     .replaceAll("&quot;", "\"")
  #|     .replaceAll("&#39;", "'")
  #|     .replaceAll("&lt;", "<")
  #|     .replaceAll("&gt;", ">")
  #|     .replaceAll("&amp;", "&");
  #|
  #|   class FakeTree extends EventTarget {
  #|     constructor(ownerDocument, nodeType, nodeName) {
  #|       super();
  #|       this.ownerDocument = ownerDocument;
  #|       this.nodeType = nodeType;
  #|       this.nodeName = nodeName;
  #|       this.parentNode = null;
  #|       this.childNodes = [];
  #|       this.__listeners = new Map();
  #|     }
  #|     addEventListener(type, listener, options) {
  #|       let values = this.__listeners.get(type);
  #|       if (!values) {
  #|         values = new Set();
  #|         this.__listeners.set(type, values);
  #|       }
  #|       values.add(listener);
  #|       super.addEventListener(type, listener, options);
  #|     }
  #|     removeEventListener(type, listener, options) {
  #|       this.__listeners.get(type)?.delete(listener);
  #|       super.removeEventListener(type, listener, options);
  #|     }
  #|     listenerCount(type) { return this.__listeners.get(type)?.size ?? 0; }
  #|     appendChild(child) {
  #|       if (child.nodeType === 11) {
  #|         for (const nested of Array.from(child.childNodes)) this.appendChild(nested);
  #|         child.childNodes = [];
  #|         return child;
  #|       }
  #|       child.parentNode?.removeChild(child);
  #|       this.childNodes.push(child);
  #|       child.parentNode = this;
  #|       return child;
  #|     }
  #|     removeChild(child) {
  #|       const index = this.childNodes.indexOf(child);
  #|       if (index >= 0) this.childNodes.splice(index, 1);
  #|       child.parentNode = null;
  #|       return child;
  #|     }
  #|     replaceChildren(...children) {
  #|       for (const child of this.childNodes) child.parentNode = null;
  #|       this.childNodes = [];
  #|       for (const child of children) this.appendChild(child);
  #|     }
  #|     querySelectorAll(selector) {
  #|       const wanted = selector.split(",").map((part) => part.trim().toUpperCase());
  #|       const matches = (element, part) => {
  #|         const [tag, ancestor] = part.split(/\s+/).reverse();
  #|         if (tag !== "*" && tag !== element.tagName) return false;
  #|         if (!ancestor) return true;
  #|         let node = element.parentNode;
  #|         while (node && node.tagName !== ancestor) node = node.parentNode;
  #|         return Boolean(node);
  #|       };
  #|       const result = [];
  #|       const visit = (node) => {
  #|         for (const child of node.childNodes) {
  #|           if (child.nodeType === 1 && wanted.some((part) => matches(child, part))) result.push(child);
  #|           visit(child);
  #|         }
  #|       };
  #|       visit(this);
  #|       return collection(result);
  #|     }
  #|     get textContent() { return this.childNodes.map((child) => child.textContent).join(""); }
  #|   }
  #|
  #|   class FakeText extends FakeTree {
  #|     constructor(ownerDocument, value) {
  #|       super(ownerDocument, 3, "#text");
  #|       this.value = decode(value);
  #|     }
  #|     get textContent() { return this.value; }
  #|   }
  #|
  #|   const parseInto = (root, html, ownerDocument) => {
  #|     root.replaceChildren();
  #|     const stack = [root];
  #|     const tokens = html.match(/<!--[\s\S]*?-->|<\/?[A-Za-z][^>]*>|[^<]+/g) || [];
  #|     for (const token of tokens) {
  #|       if (token.startsWith("<!--")) continue;
  #|       if (!token.startsWith("<")) {
  #|         stack.at(-1).appendChild(new FakeText(ownerDocument, token));
  #|         continue;
  #|       }
  #|       if (token.startsWith("</")) {
  #|         if (stack.length > 1) stack.pop();
  #|         continue;
  #|       }
  #|       const open = token.match(/^<([A-Za-z][A-Za-z0-9-]*)([\s\S]*?)\/?\s*>$/);
  #|       if (!open) continue;
  #|       const element = ownerDocument.createElement(open[1]);
  #|       const attributes = open[2];
  #|       const attributePattern = /([^\s=/>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g;
  #|       let match;
  #|       while ((match = attributePattern.exec(attributes))) {
  #|         element.setAttribute(match[1], decode(match[2] ?? match[3] ?? match[4] ?? ""));
  #|       }
  #|       stack.at(-1).appendChild(element);
  #|       if (!voidTags.has(element.tagName) && !token.endsWith("/>")) stack.push(element);
  #|     }
  #|   };
  #|
  #|   class FakeFragment extends FakeTree {
  #|     constructor(ownerDocument) { super(ownerDocument, 11, "#document-fragment"); }
  #|   }
  #|
  #|   class FakeElement extends FakeTree {
  #|     constructor(ownerDocument, tag) {
  #|       super(ownerDocument, 1, tag.toUpperCase());
  #|       this.tagName = tag.toUpperCase();
  #|       this.attributes = new Map();
  #|       this.disabled = false;
  #|       if (this.tagName === "TEMPLATE") this.content = new FakeFragment(ownerDocument);
  #|     }
  #|     setAttribute(name, value) { this.attributes.set(name.toLowerCase(), String(value)); }
  #|     getAttribute(name) { return this.attributes.get(name.toLowerCase()) ?? null; }
  #|     getAttributeNames() { return Array.from(this.attributes.keys()); }
  #|     removeAttribute(name) { this.attributes.delete(name.toLowerCase()); }
  #|     remove() { this.parentNode?.removeChild(this); }
  #|     set innerHTML(value) { parseInto(this.tagName === "TEMPLATE" ? this.content : this, value, this.ownerDocument); }
  #|     get children() { return collection(this.childNodes.filter((child) => child.nodeType === 1)); }
  #|   }
  #|
  #|   class FakeDocument extends FakeTree {
  #|     constructor() {
  #|       super(null, 9, "#document");
  #|       this.ownerDocument = this;
  #|     }
  #|     createElement(tag) { return new FakeElement(this, tag); }
  #|     getElementById(id) {
  #|       return this.querySelectorAll("*").find(
  #|         (element) => element.getAttribute("id") === id,
  #|       ) || null;
  #|     }
  #|   }
  #|
  #|   globalThis.document = new FakeDocument();
  #|   globalThis.Element = FakeElement;
  #| }

///|
extern "js" fn markdown_test_target() -> @rdom.Element = "() => document.createElement('div')"

///|
extern "js" fn markdown_test_count(
  target : @rdom.Element,
  tag : String,
) -> Int32 = "(target, tag) => target.querySelectorAll(tag).length"

///|
extern "js" fn markdown_test_find_text(
  target : @rdom.Element,
  tag : String,
  text : String,
) -> @rdom.Element =
  #| (target, tag, text) => target.querySelectorAll(tag).find((element) => element.textContent === text)

///|
extern "js" fn markdown_test_at(
  target : @rdom.Element,
  tag : String,
  index : Int32,
) -> @rdom.Element = "(target, tag, index) => target.querySelectorAll(tag)[index]"

///|
extern "js" fn markdown_test_attribute(
  element : @rdom.Element,
  name : String,
) -> String = "(element, name) => element.getAttribute(name) ?? ''"

///|
extern "js" fn markdown_test_text_content(element : @rdom.Element) -> String = "(element) => element.textContent"

///|
extern "js" fn markdown_test_listener_count(
  element : @rdom.Element,
  event_type : String,
) -> Int32 = "(element, type) => element.listenerCount(type)"

///|
extern "js" fn markdown_test_set_class(
  element : @rdom.Element,
  value : String,
) -> Unit = "(element, value) => element.setAttribute('class', value)"

///|
extern "js" fn markdown_test_same_element(
  left : @rdom.Element,
  right : @rdom.Element,
) -> Bool = "(left, right) => left === right"

///|
extern "js" fn markdown_test_dispatch_mouse(
  element : @rdom.Element,
  event_type : String,
  button : Int32,
) -> Bool =
  #| (element, type, button) => {
  #|   const event = new Event(type, { cancelable: true });
  #|   Object.defineProperty(event, "button", { value: button });
  #|   element.dispatchEvent(event);
  #|   return event.defaultPrevented;
  #| }

///|
extern "js" fn markdown_test_dispatch_key(
  element : @rdom.Element,
  key : String,
) -> Bool =
  #| (element, key) => {
  #|   const event = new Event("keydown", { cancelable: true });
  #|   Object.defineProperty(event, "key", { value: key });
  #|   element.dispatchEvent(event);
  #|   return event.defaultPrevented;
  #| }

///|
extern "js" fn markdown_test_dispatch_load(element : @rdom.Element) -> Unit = "(element) => element.dispatchEvent(new Event('load'))"

///|
extern "js" fn markdown_test_dispatch_vertical_wheel(
  element : @rdom.Element,
  delta_y : Int32,
  scroll_top : Int32,
  client_height : Int32,
  scroll_height : Int32,
) -> Int32 =
  #| (element, deltaY, scrollTop, clientHeight, scrollHeight) => {
  #|   for (const [name, value] of Object.entries({
  #|     scrollLeft: 0,
  #|     clientWidth: 100,
  #|     scrollWidth: 100,
  #|     scrollTop,
  #|     clientHeight,
  #|     scrollHeight,
  #|   })) {
  #|     Object.defineProperty(element, name, { configurable: true, value });
  #|   }
  #|   const event = new Event("wheel", { bubbles: true, cancelable: true });
  #|   Object.defineProperties(event, {
  #|     deltaX: { value: 0 },
  #|     deltaY: { value: deltaY },
  #|     shiftKey: { value: false },
  #|   });
  #|   element.dispatchEvent(event);
  #|   return (event.cancelBubble ? 1 : 0) | (event.defaultPrevented ? 2 : 0);
  #| }

///|
fn markdown_test_render_code_block(
  code_block : @markdown_core.MarkdownCodeBlock,
  active_language_id : String?,
) -> String? {
  let fallback = @markdown_core.render_tokenized_code_block(
    code_block, active_language_id,
  )
  match code_block.language_id {
    Some("mermaid") =>
      Some(
        (
          $|<div class="moonbit-viewer-markdown-diagram" data-diagram-language="mermaid" data-mermaid-state="fallback">
          $|\{fallback}
          $|</div>
          $|
        ),
      )
    _ => Some(fallback)
  }
}

///|
extern "js" fn markdown_test_count_mermaid_wrappers(
  target : @rdom.Element,
) -> Int32 =
  #| target => target.querySelectorAll("div").filter((element) => {
  #|   const classes = (element.getAttribute("class") || "").split(/\s+/);
  #|   return classes.includes("moonbit-viewer-markdown-diagram") &&
  #|     element.getAttribute("data-diagram-language") === "mermaid";
  #| }).length

///|
extern "js" fn markdown_test_mermaid_wrapper_at(
  target : @rdom.Element,
  index : Int32,
) -> @rdom.Element =
  #| (target, index) => target.querySelectorAll("div").filter((element) => {
  #|   const classes = (element.getAttribute("class") || "").split(/\s+/);
  #|   return classes.includes("moonbit-viewer-markdown-diagram") &&
  #|     element.getAttribute("data-diagram-language") === "mermaid";
  #| })[index]

///|
extern "js" fn markdown_test_count_tokenized_fallbacks(
  target : @rdom.Element,
) -> Int32 =
  #| target => target.querySelectorAll("div").filter((element) => {
  #|   const classes = (element.getAttribute("class") || "").split(/\s+/);
  #|   return classes.includes("monaco-tokenized-source");
  #| }).length

///|
test "safe DOM and native-link URI policy resolve only allowed schemes" {
  install_markdown_test_dom()
  let target = markdown_test_target()
  let options = MarkdownRenderOptions(
    base_uri=try! @base_common.Uri::parse(
      "https://docs.example.test/base/index.html",
    ),
  )
  ignore(
    render_markdown(
      (
        #|<a href="https://raw.example">raw</a>
        #|
        #|[absolute](https://example.test/a) [relative](guide) [mail](mailto:dev@example.test) [file](file:///tmp/a) [command](command:test) [javascript](javascript:alert(1)) [data](data:text/plain,x)
      ),
      options~,
      target~,
    ),
  )
  // Raw HTML is omitted by the pure safe renderer; only Markdown anchors exist.
  assert_eq(markdown_test_count(target, "a"), 7)
  let absolute = markdown_test_find_text(target, "a", "absolute")
  assert_eq(markdown_test_attribute(absolute, "href"), "https://example.test/a")
  assert_eq(markdown_test_attribute(absolute, "target"), "_blank")
  assert_eq(markdown_test_attribute(absolute, "rel"), "noopener noreferrer")
  let relative = markdown_test_find_text(target, "a", "relative")
  assert_eq(
    markdown_test_attribute(relative, "href"),
    "https://docs.example.test/base/guide",
  )
  let mail = markdown_test_find_text(target, "a", "mail")
  assert_eq(markdown_test_attribute(mail, "href"), "mailto:dev@example.test")
  for text in ["file", "command", "javascript", "data"] {
    let inert = markdown_test_find_text(target, "a", text)
    assert_eq(markdown_test_attribute(inert, "href"), "")
    assert_eq(markdown_test_attribute(inert, "target"), "")
  }
}

///|
test "action links use only the handler for mouse and keyboard activation" {
  install_markdown_test_dom()
  let target = markdown_test_target()
  let activations : Array[String] = []
  let rendered = render_markdown(
    "[run](./run)",
    options=MarkdownRenderOptions(
      base_uri=try! @base_common.Uri::parse("https://example.test/docs/page"),
      action_handler=uri => activations.push(uri),
    ),
    target~,
  )
  let anchor = markdown_test_at(target, "a", 0)
  assert_eq(markdown_test_attribute(anchor, "href"), "")
  assert_eq(markdown_test_attribute(anchor, "role"), "link")
  assert_eq(markdown_test_attribute(anchor, "tabindex"), "0")
  assert_true(markdown_test_dispatch_mouse(anchor, "click", 0))
  assert_true(markdown_test_dispatch_mouse(anchor, "auxclick", 1))
  assert_true(markdown_test_dispatch_key(anchor, "Enter"))
  assert_true(markdown_test_dispatch_key(anchor, " "))
  assert_true(markdown_test_dispatch_key(anchor, "Space"))
  assert_eq(activations.length(), 5)
  for uri in activations {
    assert_eq(uri, "https://example.test/docs/run")
  }
  rendered.dispose.dispose()
  rendered.dispose.dispose()
  assert_eq(markdown_test_listener_count(anchor, "click"), 0)
  assert_false(markdown_test_dispatch_mouse(anchor, "click", 0))
  assert_eq(activations.length(), 5)
}

///|
test "target reuse replaces children and releases every prior listener" {
  install_markdown_test_dom()
  let target = markdown_test_target()
  let activations : Array[String] = []
  let options = MarkdownRenderOptions(action_handler=uri => {
    activations.push(uri)
  })
  let first = render_markdown(
    "[first](https://example.test/first)",
    options~,
    target~,
  )
  let first_anchor = markdown_test_at(target, "a", 0)
  assert_eq(markdown_test_listener_count(first_anchor, "click"), 1)
  assert_eq(markdown_test_listener_count(first_anchor, "auxclick"), 1)
  assert_eq(markdown_test_listener_count(first_anchor, "keydown"), 1)

  let second = render_markdown(
    "[second](https://example.test/second)",
    options~,
    target~,
  )
  assert_true(markdown_test_same_element(first.element, second.element))
  assert_eq(markdown_test_count(target, "a"), 1)
  let second_anchor = markdown_test_at(target, "a", 0)
  assert_eq(markdown_test_listener_count(first_anchor, "click"), 0)
  assert_false(markdown_test_dispatch_mouse(first_anchor, "click", 0))
  first.dispose.dispose()
  // Disposing the superseded result cannot tear down the current lifetime.
  assert_eq(markdown_test_listener_count(second_anchor, "click"), 1)
  assert_true(markdown_test_dispatch_mouse(second_anchor, "click", 0))
  assert_eq(activations, ["https://example.test/second"])

  let third = render_markdown(
    "[third](https://example.test/third)",
    options~,
    target~,
  )
  let third_anchor = markdown_test_at(target, "a", 0)
  assert_eq(markdown_test_listener_count(second_anchor, "click"), 0)
  assert_eq(markdown_test_listener_count(third_anchor, "click"), 1)
  second.dispose.dispose()
  assert_eq(markdown_test_listener_count(third_anchor, "click"), 1)
  third.dispose.dispose()
  third.dispose.dispose()
  assert_eq(markdown_test_listener_count(third_anchor, "click"), 0)
}

///|
test "diagram wheel ownership follows the dynamic viewport marker and listener lifetime" {
  install_markdown_test_dom()
  let target = markdown_test_target()
  let rendered = render_markdown(
    (
      #|```graph
      #|source
      #|```
    ),
    options=MarkdownRenderOptions(code_block_renderer=fn(_block, _language) {
      Some(
        "<div class=\"moonbit-viewer-markdown-diagram\" data-diagram-language=\"diago\"><svg></svg></div>",
      )
    }),
    target~,
  )
  let diagram = markdown_test_at(target, "div", 0)
  assert_eq(markdown_test_listener_count(diagram, "wheel"), 1)
  // Downward motion inside the available range stays with the diagram and is
  // not preventDefault-ed, so the browser retains its native scrolling.
  assert_eq(markdown_test_dispatch_vertical_wheel(diagram, 120, 0, 100, 300), 1)
  assert_eq(
    markdown_test_dispatch_vertical_wheel(diagram, -120, 100, 100, 300),
    1,
  )
  // At either boundary the event is handed back to the owning surface.
  assert_eq(
    markdown_test_dispatch_vertical_wheel(diagram, -120, 0, 100, 300),
    0,
  )
  assert_eq(
    markdown_test_dispatch_vertical_wheel(diagram, 120, 200, 100, 300),
    0,
  )
  // The Markdown-comment controller mounts after this generic listener.
  // Event-time marker reads hand every ordinary wheel delta back to the
  // interactive component/editor without changing other Markdown consumers.
  markdown_test_set_class(
    diagram, "moonbit-viewer-markdown-diagram moonbit-viewer-markdown-diagram-viewport",
  )
  assert_eq(markdown_test_dispatch_vertical_wheel(diagram, 120, 0, 100, 300), 0)
  markdown_test_set_class(diagram, "moonbit-viewer-markdown-diagram")
  assert_eq(markdown_test_dispatch_vertical_wheel(diagram, 120, 0, 100, 300), 1)
  rendered.dispose.dispose()
  assert_eq(markdown_test_listener_count(diagram, "wheel"), 0)
  assert_eq(markdown_test_dispatch_vertical_wheel(diagram, 120, 0, 100, 300), 0)
}

///|
test "remote images are opt-in and load callbacks become inert after dispose" {
  install_markdown_test_dom()
  let target = markdown_test_target()
  ignore(
    render_markdown(
      "![denied](image.png)",
      options=MarkdownRenderOptions(
        base_uri=try! @base_common.Uri::parse("https://img.example.test/docs/"),
      ),
      target~,
    ),
  )
  assert_eq(markdown_test_count(target, "img"), 0)

  let size_changes = Ref(0)
  let allowed = render_markdown(
    "![allowed](image.png)",
    options=MarkdownRenderOptions(
      base_uri=try! @base_common.Uri::parse("https://img.example.test/docs/"),
      on_size_changed=() => size_changes.val += 1,
      allow_remote_images=true,
    ),
    target~,
  )
  assert_eq(markdown_test_count(target, "img"), 1)
  let image = markdown_test_at(target, "img", 0)
  assert_eq(
    markdown_test_attribute(image, "src"),
    "https://img.example.test/docs/image.png",
  )
  assert_eq(markdown_test_listener_count(image, "load"), 1)
  markdown_test_dispatch_load(image)
  assert_eq(size_changes.val, 1)
  allowed.dispose.dispose()
  assert_eq(markdown_test_listener_count(image, "load"), 0)
  markdown_test_dispatch_load(image)
  assert_eq(size_changes.val, 1)
}

///|
test "postprocess removes non-checkbox inputs and disables task checkboxes" {
  install_markdown_test_dom()
  let target = markdown_test_target()
  ignore(
    render_markdown(
      (
        #|```
        #|ignored
        #|```
      ),
      options=MarkdownRenderOptions(code_block_renderer=fn(_block, _language) {
        Some("<input type=\"text\"><input type=\"checkbox\">")
      }),
      target~,
    ),
  )
  assert_eq(markdown_test_count(target, "input"), 1)
  let checkbox = markdown_test_at(target, "input", 0)
  assert_eq(markdown_test_attribute(checkbox, "type"), "checkbox")
  // Boolean disabled attributes serialize as the empty string in the fake DOM.
  assert_eq(markdown_test_attribute(checkbox, "disabled"), "")
}

///|
/// Mermaid renderer stub: records every request and answers with a tiny SVG,
/// or rejects while `accept` is false. `loads` counts module loads, which wait
/// one timer tick and fail while `load_fails` is set.
priv struct MermaidStub {
  renders : Array[(String, MermaidTheme, String)]
  mut loads : Int32
  mut load_fails : Bool
  mut accept : Bool
}

///|
priv suberror MermaidStubLoadFailed

///|
fn MermaidStub::install() -> MermaidStub {
  let stub : MermaidStub = {
    renders: [],
    loads: 0,
    load_fails: false,
    accept: true,
  }
  @diagrams.register_mermaid(
    LazyModule(() => {
      stub.loads += 1
      markdown_test_defer_tick().wait()
      if stub.load_fails {
        raise MermaidStubLoadFailed
      }
      MermaidRenderer((source, theme, id) => {
        stub.renders.push((source, theme, id))
        if stub.accept {
          Some("<svg id=\"\{id}\"><text>\{stub.renders.length()}</text></svg>")
        } else {
          None
        }
      })
    }),
  )
  stub
}

///|
fn markdown_test_mermaid_options(
  theme? : MermaidTheme,
  on_size_changed? : () -> Unit,
) -> MarkdownRenderOptions {
  MarkdownRenderOptions(
    code_block_renderer=markdown_test_render_code_block,
    mermaid_theme?=theme,
    on_size_changed?,
  )
}

///|
/// Long enough for a stub load plus the render that follows it.
async fn markdown_test_settle_mermaid() -> Unit {
  for _ in 0..<3 {
    markdown_test_defer_tick().wait()
  }
}

///|
const MermaidTestSource : String =
  #|```mermaid
  #|graph TD
  #|  A --> B
  #|```

///|
async fn test_mermaid_is_exact_lowercase_and_opt_in() -> Unit {
  install_markdown_test_dom()
  let stub = MermaidStub::install()
  defer @diagrams.unregister_mermaid()
  let source = "<script>alert('escaped')</script>&"
  let markdown =
    $|```mermaid
    $|\{source}
    $|```
    $|
    $|```Mermaid
    $|case-sensitive
    $|```
    $|
    $|```mermaid-extra
    $|other
    $|```
  let target = markdown_test_target()
  let rendered = render_markdown(
    markdown,
    options=markdown_test_mermaid_options(),
    target~,
  )
  assert_eq(markdown_test_count_mermaid_wrappers(target), 1)
  assert_eq(markdown_test_count_tokenized_fallbacks(target), 3)
  assert_eq(markdown_test_count(target, "script"), 0)
  assert_true(
    markdown_test_text_content(markdown_test_mermaid_wrapper_at(target, 0)).contains(
      source,
    ),
  )
  // A renderer created without the option stays opted out even if a caller
  // later asks its generic lifetime to rerender.
  rendered.rerender_mermaid(Dark)
  markdown_test_settle_mermaid()
  assert_eq(stub.loads, 0)
  assert_eq(markdown_test_count(target, "svg"), 0)
  rendered.dispose.dispose()

  let enabled_target = markdown_test_target()
  let enabled = render_markdown(
    markdown,
    options=markdown_test_mermaid_options(theme=Light),
    target=enabled_target,
  )
  assert_eq(markdown_test_count_tokenized_fallbacks(enabled_target), 3)
  assert_eq(markdown_test_count(enabled_target, "script"), 0)
  markdown_test_settle_mermaid()
  assert_eq(stub.loads, 1)
  assert_eq(stub.renders.map(render => render.0), ["\{source}\n"])
  assert_eq(markdown_test_count(enabled_target, "svg"), 1)
  enabled.dispose.dispose()
}

///|
async fn test_mermaid_diagrams_share_one_load() -> Unit {
  install_markdown_test_dom()
  let stub = MermaidStub::install()
  defer @diagrams.unregister_mermaid()
  let target = markdown_test_target()
  let size_changes = Ref(0)
  let rendered = render_markdown(
    "\{MermaidTestSource}\n\n\{MermaidTestSource}",
    options=markdown_test_mermaid_options(theme=Light, on_size_changed=() => {
      size_changes.val += 1
    }),
    target~,
  )
  // Safe source remains visible while the renderer loads.
  assert_eq(markdown_test_count_tokenized_fallbacks(target), 2)
  assert_eq(size_changes.val, 0)
  markdown_test_settle_mermaid()
  assert_eq(stub.loads, 1)
  assert_eq(markdown_test_count(target, "svg"), 2)
  assert_eq(size_changes.val, 1)
  assert_true(
    stub.renders
    is [("graph TD\n  A --> B\n", Light, first), (_, Light, second)] &&
    first != second &&
    first.has_prefix("moonbit-markdown-mermaid-"),
  )
  rendered.dispose.dispose()
}

///|
// language = javascript
extern "js" fn markdown_test_append_to_document(id : String) -> Unit =
  #| (id) => {
  #|   const element = document.createElement("div");
  #|   element.setAttribute("id", id);
  #|   document.appendChild(element);
  #| }

///|
test "Mermaid ids skip ids the document already uses" {
  install_markdown_test_dom()
  let document = @rdom.document()
  let ids : MermaidIds = { nonce: "taken", last: 0, }
  let first = ids.next(document)
  markdown_test_append_to_document("moonbit-markdown-mermaid-taken-2")
  assert_eq(first, "moonbit-markdown-mermaid-taken-1")
  assert_eq(ids.next(document), "moonbit-markdown-mermaid-taken-3")
}

///|
async fn test_mermaid_failures_keep_what_is_shown() -> Unit {
  install_markdown_test_dom()
  let stub = MermaidStub::install()
  defer @diagrams.unregister_mermaid()
  let target = markdown_test_target()
  let size_changes = Ref(0)
  stub.load_fails = true
  let rendered = render_markdown(
    MermaidTestSource,
    options=markdown_test_mermaid_options(theme=Light, on_size_changed=() => {
      size_changes.val += 1
    }),
    target~,
  )
  markdown_test_settle_mermaid()
  assert_eq(stub.loads, 1)
  assert_eq(markdown_test_count(target, "svg"), 0)
  assert_eq(markdown_test_count_tokenized_fallbacks(target), 1)

  // A failed load is not cached. A rejected diagram keeps its source.
  stub.load_fails = false
  stub.accept = false
  rendered.rerender_mermaid(Light)
  markdown_test_settle_mermaid()
  assert_eq(stub.loads, 2)
  assert_eq(stub.renders.length(), 1)
  assert_eq(markdown_test_count_tokenized_fallbacks(target), 1)
  assert_eq(size_changes.val, 0)

  stub.accept = true
  rendered.rerender_mermaid(Dark)
  markdown_test_settle_mermaid()
  assert_eq(stub.loads, 2)
  assert_true(stub.renders.last() is Some((_, Dark, _)))
  assert_eq(markdown_test_text_content(markdown_test_at(target, "svg", 0)), "2")
  assert_eq(size_changes.val, 1)

  // A rejected redraw keeps the last successful SVG.
  stub.accept = false
  rendered.rerender_mermaid(Light)
  markdown_test_settle_mermaid()
  assert_eq(stub.renders.length(), 3)
  assert_eq(markdown_test_text_content(markdown_test_at(target, "svg", 0)), "2")
  assert_eq(size_changes.val, 1)
  rendered.dispose.dispose()
}

///|
async fn test_mermaid_rejects_late_results() -> Unit {
  install_markdown_test_dom()
  let stub = MermaidStub::install()
  defer @diagrams.unregister_mermaid()
  let target = markdown_test_target()
  let stale_changes = Ref(0)
  let options = markdown_test_mermaid_options(theme=Light, on_size_changed=() => {
    stale_changes.val += 1
  })
  // The load is pending while the target is reused, so only the second
  // lifetime may draw, and its older theme request never does.
  let first = render_markdown(MermaidTestSource, options~, target~)
  let size_changes = Ref(0)
  let second = render_markdown(
    MermaidTestSource,
    options=markdown_test_mermaid_options(theme=Light, on_size_changed=() => {
      size_changes.val += 1
    }),
    target~,
  )
  second.rerender_mermaid(Dark)
  markdown_test_settle_mermaid()
  assert_eq(stub.loads, 1)
  assert_true(stub.renders is [(_, Dark, _)])
  assert_eq(stale_changes.val, 0)
  assert_eq(size_changes.val, 1)
  first.dispose.dispose()
  assert_eq(markdown_test_count(target, "svg"), 1)

  let third = render_markdown(MermaidTestSource, options~, target~)
  third.dispose.dispose()
  third.dispose.dispose()
  third.rerender_mermaid(Dark)
  markdown_test_settle_mermaid()
  assert_eq(stub.renders.length(), 1)
  assert_eq(stale_changes.val, 0)
  assert_eq(markdown_test_count(target, "svg"), 0)
  assert_eq(markdown_test_count_tokenized_fallbacks(target), 1)
}

///|
async fn test_mermaid_svg_policy() -> Unit {
  install_markdown_test_dom()
  let target = markdown_test_target()
  @diagrams.register_mermaid(
    @diagrams.LazyModule::ready(
      MermaidRenderer((_, _, _) => {
        Some(
          (
            #|<svg><style>#id{fill:red}</style><script>x</script>
            #|<a xlink:href="https://example.test/ok">link</a>
            #|<a xlink:href="javascript:alert(1)">bad</a>
            #|<use xlink:href="#marker"></use><use href="https://example.test/x.svg#a"></use>
            #|<foreignObject><style>body{display:none}</style><div onclick="alert(1)">label</div>
            #|<img src="x" onerror="alert(1)"></foreignObject></svg>
          ),
        )
      }),
    ),
  )
  defer @diagrams.unregister_mermaid()
  let rendered = render_markdown(
    MermaidTestSource,
    options=markdown_test_mermaid_options(theme=Light),
    target~,
  )
  defer rendered.dispose.dispose()
  markdown_test_settle_mermaid()
  assert_eq(markdown_test_count(target, "script"), 0)
  assert_eq(markdown_test_count(target, "img"), 0)
  assert_eq(markdown_test_count(target, "style"), 1)
  let label = markdown_test_find_text(target, "div", "label")
  assert_eq(markdown_test_attribute(label, "onclick"), "")
  let link = markdown_test_find_text(target, "a", "link")
  assert_eq(markdown_test_attribute(link, "href"), "https://example.test/ok")
  assert_eq(markdown_test_attribute(link, "rel"), "noopener noreferrer")
  let bad = markdown_test_find_text(target, "a", "bad")
  assert_eq(markdown_test_attribute(bad, "href"), "")
  assert_eq(markdown_test_attribute(bad, "xlink:href"), "")
  assert_eq(
    markdown_test_attribute(markdown_test_at(target, "use", 0), "xlink:href"),
    "#marker",
  )
  assert_eq(
    markdown_test_attribute(markdown_test_at(target, "use", 1), "href"),
    "",
  )
}

///|
/// One test, because async tests in a package interleave and these share the
/// host-wide Mermaid registration.
async test "Mermaid rendering lifecycle" {
  test_mermaid_is_exact_lowercase_and_opt_in()
  test_mermaid_diagrams_share_one_load()
  test_mermaid_failures_keep_what_is_shown()
  test_mermaid_rejects_late_results()
  test_mermaid_svg_policy()
}

///|
test "Diago and UML fences render through the installed renderer and link policy" {
  install_markdown_test_dom()
  let requests : Array[(String, String)] = []
  @diagrams.register(
    Diago,
    Renderer(source => {
      requests.push(("diago", source))
      Some(
        "<svg><a href=\"javascript:alert(1)\"><text>diagram</text></a></svg>",
      )
    }),
  )
  @diagrams.register(
    Uml,
    Renderer(source => {
      requests.push(("uml", source))
      None
    }),
  )
  defer @diagrams.unregister(Diago)
  defer @diagrams.unregister(Uml)
  let target = markdown_test_target()
  ignore(
    render_markdown(
      "```d2\na -> b\n```\n\n```uml\n@startuml\n@@@\n@enduml\n```",
      options=MarkdownRenderOptions(code_block_renderer=(block, _) => {
        render_diagram_code_block(block)
      }),
      target~,
    ),
  )
  debug_inspect(
    requests,
    content=(
      #|[("diago", "a -> b\n"), ("uml", "@startuml\n@@@\n@enduml\n")]
    ),
  )
  assert_eq(markdown_test_count(target, "svg"), 1)
  let link = markdown_test_at(target, "a", 0)
  assert_eq(markdown_test_attribute(link, "href"), "")
  // A declined compile falls back to an ordinary code block.
  assert_eq(markdown_test_count(target, "code"), 1)
}

///|
// language = javascript
extern "js" fn markdown_test_defer_tick() -> @js.Promise[Unit] =
  #| () => new Promise((resolve) => setTimeout(resolve, 0))

///|
test "diagram fences preempt caller overrides while unsupported or differently cased fences fall through" {
  install_markdown_test_dom()
  @diagrams.register(Diago, Renderer(_ => Some("<svg><text>d</text></svg>")))
  @diagrams.register(Uml, Renderer(_ => Some("<svg><text>u</text></svg>")))
  defer @diagrams.unregister(Diago)
  defer @diagrams.unregister(Uml)

  for
    pair in [
      ("diago extra", "diago"),
      ("d2", "diago"),
      ("uml", "uml"),
      ("plantuml", "uml"),
    ] {
    let (fence, expected_lang) = pair
    let target = markdown_test_target()
    let override_called = Ref(false)
    let rendered = render_markdown(
      "```\{fence}\na -> b\n```",
      options=MarkdownRenderOptions(code_block_renderer=fn(block, _) {
        if render_diagram_code_block(block) is Some(html) {
          return Some(html)
        }
        override_called.val = true
        Some("<pre data-fallback=\"caller\">fallback</pre>")
      }),
      target~,
    )
    defer rendered.dispose.dispose()
    assert_false(override_called.val)
    assert_eq(markdown_test_count(target, "svg"), 1)
    let wrapper = markdown_test_at(target, "div", 0)
    assert_eq(
      markdown_test_attribute(wrapper, "data-diagram-language"),
      expected_lang,
    )
    assert_true(rendered.has_code_block)
  }

  for
    source in [
      "```graph\na -> b\n```", "```PlantUML\nAlice -> Bob\n```", "```Diago\na -> b\n```",
      "```\na -> b\n```", "    a -> b",
    ] {
    let target = markdown_test_target()
    let rendered = render_markdown(
      source,
      options=MarkdownRenderOptions(language_id="diago", code_block_renderer=(
        block,
        lang,
      ) => {
        if render_diagram_code_block(block) is Some(html) {
          Some(html)
        } else {
          Some(@markdown_core.render_tokenized_code_block(block, lang))
        }
      }),
      target~,
    )
    defer rendered.dispose.dispose()
    assert_eq(markdown_test_count(target, "svg"), 0)
    let wrapper = markdown_test_at(target, "div", 0)
    assert_eq(markdown_test_attribute(wrapper, "data-diagram-language"), "")
    assert_true(rendered.has_code_block)
  }
}

///|
test "diagram wrappers own their source root while caller overrides keep source wrapping" {
  install_markdown_test_dom()
  @diagrams.register(Diago, Renderer(_ => Some("<svg/>")))
  @diagrams.register(Uml, Renderer(_ => Some("<svg/>")))
  defer @diagrams.unregister(Diago)
  defer @diagrams.unregister(Uml)

  for pair in [("d2", "a -> b"), ("uml", "Alice -> Bob")] {
    let (language, code) = pair
    let target = markdown_test_target()
    let rendered = render_markdown(
      "```\{language}\n\{code}\n```",
      options=MarkdownRenderOptions(
        source_mapping=true,
        code_block_renderer_owns_source_root=true,
        code_block_renderer=(block, _) => render_diagram_code_block(block),
      ),
      target~,
    )
    defer rendered.dispose.dispose()
    guard rendered.projection.block_anchors is [anchor] else {
      fail("expected one diagram block")
    }
    let wrapper = markdown_test_at(target, "div", 0)
    assert_eq(
      markdown_test_attribute(wrapper, "class"),
      "moonbit-viewer-markdown-diagram",
    )
    assert_eq(
      markdown_test_attribute(
        wrapper,
        @markdown_core.MarkdownSourceStartAttribute,
      ),
      anchor.source_range.start.to_string(),
    )
    assert_eq(
      markdown_test_attribute(
        wrapper,
        @markdown_core.MarkdownSourceEndAttribute,
      ),
      anchor.source_range.end_exclusive.to_string(),
    )
    assert_eq(
      markdown_test_attribute(
        wrapper,
        @markdown_core.MarkdownSourceOwnerAttribute,
      ),
      "true",
    )
  }

  let custom_target = markdown_test_target()
  let custom = render_markdown(
    "```custom\ncode\n```",
    options=MarkdownRenderOptions(source_mapping=true, code_block_renderer=(
      _,
      _,
    ) => Some("<pre>custom</pre>")),
    target=custom_target,
  )
  defer custom.dispose.dispose()
  guard custom.projection.block_anchors is [anchor] else {
    fail("expected one custom code block")
  }
  let wrapper = markdown_test_at(custom_target, "div", 0)
  assert_eq(
    markdown_test_attribute(wrapper, "class"),
    "moonbit-viewer-markdown-source-block",
  )
  assert_eq(
    markdown_test_attribute(
      wrapper,
      @markdown_core.MarkdownSourceStartAttribute,
    ),
    anchor.source_range.start.to_string(),
  )
}

///|
async test "lazy diagram configuration defers only the configured kind and swaps in SVG when loaded" {
  install_markdown_test_dom()
  let lazy_diago = @diagrams.LazyModule(() => {
    markdown_test_defer_tick().wait()
    @diagrams.Renderer(_ => Some("<svg><text>lazy</text></svg>"))
  })
  @diagrams.register_lazy(Diago, lazy_diago)
  defer @diagrams.unregister(Diago)

  let target = markdown_test_target()
  let override_languages : Array[String] = []
  let size_changes = Ref(0)
  let rendered = render_markdown(
    (
      #|```d2
      #|a -> <b/>
      #|```
      #|
      #|```plantuml
      #|Alice -> Bob
      #|```
    ),
    options=MarkdownRenderOptions(
      code_block_renderer=fn(block, _) {
        if render_diagram_code_block(block) is Some(html) {
          return Some(html)
        }
        override_languages.push(block.language_id.unwrap_or(""))
        Some("<pre data-fallback=\"caller\">fallback</pre>")
      },
      on_size_changed=() => size_changes.val += 1,
    ),
    target~,
  )
  defer rendered.dispose.dispose()

  assert_eq(override_languages, ["plantuml"])
  let diagram = markdown_test_at(target, "div", 0)
  assert_eq(markdown_test_attribute(diagram, "data-diagram-language"), "diago")
  assert_eq(markdown_test_attribute(diagram, "data-diagram-state"), "fallback")
  assert_eq(markdown_test_count(target, "svg"), 0)

  markdown_test_defer_tick().wait()
  markdown_test_defer_tick().wait()
  assert_eq(markdown_test_attribute(diagram, "data-diagram-state"), "rendered")
  assert_eq(markdown_test_count(target, "svg"), 1)
  assert_eq(markdown_test_text_content(diagram), "lazy")
  assert_eq(size_changes.val, 1)
}
