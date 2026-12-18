///|
/// MoonBit-owned browser lifetime for one rendered Markdown target.
priv struct MarkdownDomLifetime {
  target : @rdom.Element
  owner_document : @rdom.Document
  listeners : Array[@base_common.Disposable]
  mermaid_diagrams : Array[MermaidDiagram]
  mermaid_module_loader : MermaidModuleLoader
  options : MarkdownRenderOptions
  mut target_token : MarkdownTargetToken?
  mut active : Bool
}

///|
/// Installs one renderer-owned lifetime into a caller-owned target. All HTML
/// policy runs in an inert parsed fragment; only the policy-processed result
/// reaches the live DOM. Reusing the target first disposes its previous
/// lifetime.
///
/// ```d2
/// direction: right
///
/// html: converted HTML
/// parse: inert parse
/// policy: sanitizing policy pass
/// target: caller target
/// mermaid: Mermaid queue
///
/// html -> parse
/// parse -> policy
/// policy -> target: replace once
/// target -> mermaid: enqueue wrappers
/// mermaid -> target: fresh SVG commit
/// ```
fn install_markdown_dom(
  target : @rdom.Element,
  html : String,
  options : MarkdownRenderOptions,
  mermaid_module_loader : MermaidModuleLoader,
) -> MarkdownDomLifetime {
  let owner_document = markdown_owner_document(target)
  let lifetime : MarkdownDomLifetime = {
    target,
    owner_document,
    listeners: [],
    mermaid_diagrams: [],
    mermaid_module_loader,
    options,
    target_token: None,
    active: true,
  }
  let token = install_markdown_target_lifetime(
    markdown_target_registry,
    target,
    () => lifetime.dispose(),
  )
  lifetime.target_token = Some(token)
  let content = lifetime.sanitized_content(html)
  let pending_diagrams = lifetime.postprocess_diagrams(content)
  replace_target_with_markdown_content(target, content)
  lifetime.render_diagrams(pending_diagrams)
  if options.mermaid_theme is Some(theme) {
    lifetime.rerender_mermaid(mermaid_theme_name(theme))
  }
  lifetime
}

///|
/// Parses `html` into an inert fragment and applies the input, image and link
/// policy every fragment passes before it reaches the live DOM.
fn MarkdownDomLifetime::sanitized_content(
  self : MarkdownDomLifetime,
  html : String,
) -> MarkdownParsedContent {
  let content = parse_markdown_content(self.owner_document, html)
  postprocess_markdown_inputs(content)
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
fn postprocess_markdown_inputs(content : MarkdownParsedContent) -> Unit {
  for input in markdown_content_query_all(content, "input") {
    if markdown_attribute_or_empty(input, "type").to_lower() != "checkbox" {
      remove_markdown_element(input)
    } else {
      disable_markdown_input(input)
    }
  }
}

///|
fn MarkdownDomLifetime::postprocess_images(
  self : MarkdownDomLifetime,
  content : MarkdownParsedContent,
  base_uri : @base_common.Uri?,
  allow_remote_images : Bool,
) -> Unit {
  let base_url : String? = base_uri.map(uri => uri.to_string())
  for image in markdown_content_query_all(content, "img") {
    let resolved = if allow_remote_images {
      resolve_allowed_markdown_uri(
        markdown_attribute_or_empty(image, "src"),
        base_url,
        ImageUri,
      )
    } else {
      ""
    }
    if resolved == "" {
      remove_markdown_element(image)
      continue
    }
    image.set_attribute("src", resolved)
    if self.options.on_size_changed is Some(on_size_changed) {
      self.listen(image, "load", _event => if self.active { on_size_changed() })
    }
  }
}

///|
fn MarkdownDomLifetime::postprocess_anchors(
  self : MarkdownDomLifetime,
  content : MarkdownParsedContent,
  base_uri : @base_common.Uri?,
  action_handler : ((String) -> Unit)?,
) -> Unit {
  let base_url : String? = base_uri.map(uri => uri.to_string())
  for anchor in markdown_content_query_all(content, "a") {
    let resolved = resolve_allowed_markdown_uri(
      markdown_attribute_or_empty(anchor, "href"),
      base_url,
      LinkUri,
    )
    if resolved == "" {
      make_markdown_anchor_inert(anchor)
      continue
    }
    match action_handler {
      None => {
        anchor.set_attribute("href", resolved)
        anchor.set_attribute("target", "_blank")
        anchor.set_attribute("rel", "noopener noreferrer")
      }
      Some(handler) => {
        anchor.remove_attribute("href")
        anchor.remove_attribute("target")
        anchor.remove_attribute("rel")
        anchor.set_attribute("role", "link")
        anchor.set_attribute("tabindex", "0")
        self.listen(anchor, "click", event => {
          event.prevent_default()
          let button = markdown_event_button(event)
          if self.active && (button == -1 || button == 0) {
            handler(resolved)
          }
        })
        self.listen(anchor, "auxclick", event => {
          event.prevent_default()
          if self.active && markdown_event_button(event) == 1 {
            handler(resolved)
          }
        })
        self.listen(anchor, "keydown", event => {
          let key = markdown_event_key(event)
          if key == "Enter" || key == " " || key == "Space" || key == "Spacebar" {
            event.prevent_default()
            if self.active {
              handler(resolved)
            }
          }
        })
      }
    }
  }
}

///|
fn MarkdownDomLifetime::postprocess_diagrams(
  self : MarkdownDomLifetime,
  content : MarkdownParsedContent,
) -> Array[(@rdom.Element, @diagrams.DiagramKind)] {
  let pending : Array[(@rdom.Element, @diagrams.DiagramKind)] = []
  for diagram in markdown_content_query_all(content, "div") {
    if !markdown_element_has_class(diagram, "moonbit-viewer-markdown-diagram") {
      continue
    }
    let language = markdown_attribute_or_empty(diagram, "data-diagram-language")
    if self.options.mermaid_theme is Some(_) && language == "mermaid" {
      self.mermaid_diagrams.push({
        wrapper: diagram,
        source: markdown_diagram_source(diagram),
        epoch: 0,
      })
    }
    if markdown_attribute_or_empty(diagram, "data-diagram-state") == "fallback" {
      match language {
        "diago" if @diagrams.is_configured(Diago) =>
          pending.push((diagram, Diago))
        "uml" if @diagrams.is_configured(Uml) => pending.push((diagram, Uml))
        _ => ()
      }
    }
    self.listen(diagram, "wheel", event => {
      if !self.active ||
        markdown_element_has_class(
          diagram, "moonbit-viewer-markdown-diagram-viewport",
        ) {
        return
      }
      let raw_delta_y = markdown_event_delta_y(event)
      let shift_key = markdown_event_shift_key(event)
      let raw_delta_x = markdown_event_delta_x(event)
      let delta_x = if raw_delta_x != 0.0 {
        raw_delta_x
      } else if shift_key {
        raw_delta_y
      } else {
        0.0
      }
      let delta_y = if shift_key { 0.0 } else { raw_delta_y }
      let consumes_x = markdown_can_scroll(
        delta_x,
        diagram.get_scroll_left(),
        diagram.get_client_width(),
        diagram.get_scroll_width(),
      )
      let consumes_y = markdown_can_scroll(
        delta_y,
        diagram.get_scroll_top(),
        diagram.get_client_height(),
        diagram.get_scroll_height(),
      )
      // Preserve native inner scrolling. At both boundaries, leave the event
      // available to the owning hover, widget, or editor surface.
      if consumes_x || consumes_y {
        event.stop_propagation()
      }
    })
  }
  pending
}

///|
/// Replaces deferred Diago/UML fallbacks with compiled SVGs grouped by kind so
/// each kind loads at most once per render, slow or failed kinds do not block
/// siblings, and `on_size_changed` fires once per rendered batch.
fn MarkdownDomLifetime::render_diagrams(
  self : MarkdownDomLifetime,
  pending : Array[(@rdom.Element, @diagrams.DiagramKind)],
) -> Unit {
  guard !pending.is_empty() else { return }
  let by_kind : Map[@diagrams.DiagramKind, Array[@rdom.Element]] = Map([])
  for entry in pending {
    let (wrapper, kind) = entry
    match by_kind.get(kind) {
      Some(wrappers) => wrappers.push(wrapper)
      None => by_kind[kind] = [wrapper]
    }
  }
  for kind, wrappers in by_kind {
    @js.Promise::from_async(() => {
      guard self.is_current() else { return }
      guard (@diagrams.load(kind) catch { _ => None }) is Some(renderer) else {
        return
      }
      guard self.is_current() else { return }
      let mut rendered_any = false
      for wrapper in wrappers {
        guard self.is_current() else { return }
        guard markdown_target_contains_if_supported(self.target, wrapper) else {
          continue
        }
        let source = markdown_diagram_source(wrapper)
        guard renderer.render(source) is Some(svg) else { continue }
        replace_target_with_markdown_content(
          wrapper,
          self.sanitized_content(svg),
        )
        wrapper.set_attribute("data-diagram-state", "rendered")
        rendered_any = true
      }
      if rendered_any &&
        self.is_current() &&
        self.options.on_size_changed is Some(on_size_changed) {
        on_size_changed()
      }
    })
    |> ignore
  }
}

///|
fn MarkdownDomLifetime::listen(
  self : MarkdownDomLifetime,
  target : @rdom.Element,
  event_type : String,
  listener : @rdom.Listener,
) -> Unit {
  target.add_event_listener(event_type, listener)
  self.listeners.push(
    @base_common.Disposable::from(() => {
      target.remove_event_listener(event_type, listener)
    }),
  )
}

///|
fn MarkdownDomLifetime::dispose(self : MarkdownDomLifetime) -> Unit {
  if !self.active {
    return
  }
  self.active = false
  for diagram in self.mermaid_diagrams {
    diagram.epoch += 1
  }
  while self.listeners.pop() is Some(listener) {
    listener.dispose()
  }
  if self.target_token is Some(token) {
    clear_markdown_target_lifetime(markdown_target_registry, self.target, token)
  }
  self.target_token = None
}

///|
fn MarkdownDomLifetime::is_current(self : MarkdownDomLifetime) -> Bool {
  guard self.active else { return false }
  guard self.target_token is Some(token) else { return false }
  markdown_target_lifetime_is_current(
    markdown_target_registry,
    self.target,
    token,
  )
}

///|
fn MarkdownDomLifetime::rerender_mermaid(
  self : MarkdownDomLifetime,
  theme : String,
) -> Unit {
  if !self.active || self.options.mermaid_theme is None {
    return
  }
  for diagram in self.mermaid_diagrams {
    diagram.epoch += 1
    mermaid_runtime.enqueue({
      lifetime: self,
      diagram,
      epoch: diagram.epoch,
      theme,
      loader: self.mermaid_module_loader,
    })
  }
}

///|
fn make_markdown_anchor_inert(anchor : @rdom.Element) -> Unit {
  anchor.remove_attribute("href")
  anchor.remove_attribute("target")
  anchor.remove_attribute("rel")
  anchor.remove_attribute("role")
  anchor.remove_attribute("tabindex")
}

///|
fn markdown_can_scroll(
  delta : Double,
  position : Double,
  client_size : Double,
  scroll_size : Double,
) -> Bool {
  if delta < 0.0 {
    position > 0.0
  } else if delta > 0.0 {
    position + client_size < scroll_size - 1.0
  } else {
    false
  }
}

///|
#derive(Eq)
priv enum MarkdownUriKind {
  ImageUri
  LinkUri
}

///|
fn resolve_allowed_markdown_uri(
  raw : String,
  base : String?,
  kind : MarkdownUriKind,
) -> String {
  guard !raw.is_empty() else { return "" }
  guard @base_browser.resolve_url(raw, base?) is Ok((href, protocol)) else {
    return ""
  }
  if protocol == "http:" ||
    protocol == "https:" ||
    (kind == LinkUri && protocol == "mailto:") {
    href
  } else {
    ""
  }
}

///|
fn markdown_attribute_or_empty(
  element : @rdom.Element,
  name : String,
) -> String {
  element.get_attribute(name).unwrap_or("")
}

///|
fn markdown_element_has_class(
  element : @rdom.Element,
  class_name : String,
) -> Bool {
  let normalized = markdown_attribute_or_empty(element, "class")
    .replace_all(old="\t", new=" ")
    .replace_all(old="\n", new=" ")
    .replace_all(old="\r", new=" ")
    .replace_all(old="\f", new=" ")
  normalized.split(" ").any(token => token == class_name)
}

///|
fn markdown_diagram_source(wrapper : @rdom.Element) -> String {
  let root = for candidate in wrapper.query_selector_all("div") {
    if markdown_element_has_class(candidate, "monaco-tokenized-source") {
      break candidate
    }
  } nobreak {
    wrapper
  }
  let output = StringBuilder()
  markdown_write_text_with_line_breaks(root.as_node(), output)
  output.to_string()
}

///|
fn markdown_write_text_with_line_breaks(
  node : @rdom.Node,
  output : StringBuilder,
) -> Unit {
  if node.get_node_type() == 3 {
    output.write_string(markdown_node_text_content(node))
    return
  }
  if node.get_node_type() == 1 && node.get_node_name() == "BR" {
    output.write_char('\n')
    return
  }
  for index in 0..<node.get_child_count() {
    markdown_write_text_with_line_breaks(node.get_child(index), output)
  }
}
