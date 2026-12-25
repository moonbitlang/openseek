///|
/// A Mermaid fence in rendered Markdown: its wrapper, which shows the source
/// fallback until an SVG replaces it, and the source itself.
priv struct MermaidDiagram {
  wrapper : @rdom.Element
  source : String
}

///|
/// Mermaid scopes each diagram's styles under `#id`, so every SVG in a
/// document needs an id no other element has. The nonce keeps ids distinct
/// across renderer copies in one page; the counter, within this one.
priv struct MermaidIds {
  nonce : String
  mut last : Int32
}

///|
let mermaid_ids : MermaidIds = { nonce: new_mermaid_id_nonce(), last: 0, }

///|
fn MermaidIds::next(
  self : MermaidIds,
  owner_document : @rdom.Document,
) -> String {
  while true {
    self.last += 1
    let id = "moonbit-markdown-mermaid-\{self.nonce}-\{self.last.to_string()}"
    if document_id_is_available(owner_document, id) {
      return id
    }
  }
  abort("unreachable")
}

///|
/// Elements that run code, load documents, take input, or animate attributes;
/// a Mermaid SVG needs none of them.
const MermaidForbiddenElements : String = "script, iframe, frame, frameset, object, embed, applet, base, link, meta, form, input, button, textarea, select, animate, animateMotion, animateTransform, set, discard, handler, listener"

///|
/// Attributes that name a resource. In a Mermaid SVG only same-document
/// references (`#id`) may stay; `img` sources and `a` targets go through the
/// Markdown image and link policies instead.
fn is_mermaid_url_attribute(name : String) -> Bool {
  name
  is ("href"
  | "xlink:href"
  | "src"
  | "srcset"
  | "srcdoc"
  | "action"
  | "formaction"
  | "background"
  | "poster"
  | "data")
}

///|
/// Parses a Mermaid SVG inert and applies the policy that makes it safe to
/// insert. Its labels can carry HTML from the diagram's author, and
/// mermaid.mbt does not run mermaid.js's DOMPurify pass, so
/// `<img onerror=...>` in a label would otherwise execute: this drops active
/// elements and every event handler, keeps only `#` references, and applies
/// the remote-image and link policies to `img` and `a`.
fn MarkdownDomLifetime::sanitized_mermaid_svg(
  self : MarkdownDomLifetime,
  svg : String,
) -> MarkdownParsedContent {
  let content = parse_markdown_content(self.owner_document, svg)
  for element in markdown_content_query_all(content, MermaidForbiddenElements) {
    remove_markdown_element(element)
  }
  // The SVG's own stylesheet is scoped under its id; one inside an HTML label
  // is the author's and would restyle the page.
  for style in markdown_content_query_all(content, "foreignObject style") {
    remove_markdown_element(style)
  }
  for element in markdown_content_query_all(content, "*") {
    let tag = markdown_element_tag(element)
    // Mermaid writes node links as `xlink:href`; the link policy reads `href`.
    if tag == "a" &&
      element.get_attribute("href") is None &&
      element.get_attribute("xlink:href") is Some(target) {
      element.set_attribute("href", target)
    }
    for name in markdown_attribute_names(element) {
      let lower = name.to_lower()
      if lower.has_prefix("on") ||
        (
          is_mermaid_url_attribute(lower) &&
          !(tag == "img" && lower == "src") &&
          !(tag == "a" && lower == "href") &&
          !markdown_attribute_or_empty(element, name).trim().has_prefix("#")
        ) {
        element.remove_attribute(name)
      }
    }
  }
  self.postprocess_images(
    content,
    self.options.base_uri,
    self.options.allow_remote_images,
  )
  self.postprocess_anchors(
    content,
    self.options.base_uri,
    self.options.action_handler,
  )
  content
}

///|
/// Requests every Mermaid wrapper of this lifetime in `theme`. Drawing starts
/// after the caller returns, even once the renderer is loaded, so the size
/// callback never runs inside `render_markdown`. Only the newest request of a
/// live lifetime commits.
fn MarkdownDomLifetime::rerender_mermaid(
  self : MarkdownDomLifetime,
  theme : @diagrams.MermaidTheme,
) -> Unit {
  guard self.active && !self.mermaid_diagrams.is_empty() else { return }
  self.mermaid_epoch += 1
  let epoch = self.mermaid_epoch
  queue_markdown_microtask(() => {
    @js.Promise::from_async(() => self.draw_mermaid(theme, epoch)) |> ignore
  })
}

///|
fn MarkdownDomLifetime::is_current_mermaid_request(
  self : MarkdownDomLifetime,
  epoch : Int32,
) -> Bool {
  self.is_current() && self.mermaid_epoch == epoch
}

///|
/// Loads the renderer on first use and replaces each fallback or previous SVG.
/// A diagram Mermaid rejects, or a renderer that fails to load, leaves what is
/// shown; a later request retries. The size callback runs once if anything
/// changed.
async fn MarkdownDomLifetime::draw_mermaid(
  self : MarkdownDomLifetime,
  theme : @diagrams.MermaidTheme,
  epoch : Int32,
) -> Unit {
  guard self.is_current_mermaid_request(epoch) else { return }
  guard (@diagrams.load_mermaid() catch { _ => None }) is Some(renderer) else {
    return
  }
  let mut rendered_any = false
  for diagram in self.mermaid_diagrams {
    guard self.is_current_mermaid_request(epoch) else { return }
    guard markdown_target_contains_if_supported(self.target, diagram.wrapper) else {
      continue
    }
    let id = mermaid_ids.next(self.owner_document)
    guard renderer.render(diagram.source, theme~, id~) is Some(svg) else {
      continue
    }
    replace_target_with_markdown_content(
      diagram.wrapper,
      self.sanitized_mermaid_svg(svg),
    )
    diagram.wrapper.set_attribute("data-mermaid-state", "rendered")
    rendered_any = true
  }
  if rendered_any && self.options.on_size_changed is Some(on_size_changed) {
    on_size_changed()
  }
}
