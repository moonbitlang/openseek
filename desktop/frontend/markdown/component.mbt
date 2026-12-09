///|
pub(all) struct MarkdownInput {
  source : String
  locale : @i18n.Locale
  class : String
  defer_artifacts : Bool
  artifact_view : ((@workspace_file_ref.WorkspaceFileRef) -> @html.Html)?
}

///|
pub impl Eq for MarkdownInput with fn equal(left, right) {
  left.source == right.source &&
  left.locale == right.locale &&
  left.class == right.class &&
  left.defer_artifacts == right.defer_artifacts &&
  physical_equal(left.artifact_view, right.artifact_view)
}

///|
priv struct LinkMenuCollector {
  prefix : String
  registry : Map[String, String]
  seen : Map[String, String]
  next_id : Ref[Int32]
  entries : Array[(String, @action_menu.ContextTarget)]
  path : Array[String]
  mut slot : Int32
  mut collecting_source_title : Bool
  mut source_title : @action_menu.ContextTarget?
  mut source_destination : (String, String)?
}

///|
fn LinkMenuCollector::new(
  prefix : String,
  registry : Map[String, String],
  next_id : Ref[Int32],
) -> LinkMenuCollector {
  {
    prefix,
    registry,
    seen: Map([]),
    next_id,
    entries: [],
    path: [],
    slot: 0,
    collecting_source_title: false,
    source_title: None,
    source_destination: None,
  }
}

///|
fn[T] LinkMenuCollector::in_scope(
  self : LinkMenuCollector,
  segment : String,
  body : () -> T,
) -> T {
  self.path.push(segment)
  let saved_slot = self.slot
  self.slot = 0
  let result = body()
  ignore(self.path.pop())
  self.slot = saved_slot
  result
}

///|
fn LinkMenuCollector::resolve_file_target(
  self : LinkMenuCollector,
  path : String,
) -> @action_menu.ContextTarget {
  let resolved = match self.source_destination {
    Some((source, destination)) if source == path => destination
    _ => path
  }
  FileLink(resolved, workspace_file=Some(FileReference(resolved).path()))
}

///|
fn LinkMenuCollector::take_source_title(
  self : LinkMenuCollector,
  target : @action_menu.ContextTarget,
) -> Bool {
  if self.collecting_source_title && !(target is NoTarget) {
    self.collecting_source_title = false
    self.source_title = Some(target)
    true
  } else {
    false
  }
}

///|
fn context_target_key(target : @action_menu.ContextTarget) -> String {
  match target {
    NoTarget => ""
    WebLink(url) => "w:" + url
    EmailLink(url~, ..) => "e:" + url
    FileLink(path, ..) => "f:" + path
  }
}

///|
fn LinkMenuCollector::wrap_link(
  self : LinkMenuCollector,
  target : @action_menu.ContextTarget,
  content : @html.Html,
  inline~ : Bool = true,
) -> @html.Html {
  guard !(target is NoTarget) else { return content }
  self.slot += 1
  let kind = if inline { "i" } else { "c" }
  let path = self.path.join("/")
  let base_key = "\{path}/\{kind}\{self.slot}:\{context_target_key(target)}"
  let mut stable_key = base_key
  let mut dup = 1
  while self.seen.contains(stable_key) {
    stable_key = "\{base_key}#\{dup}"
    dup += 1
  }
  let id = match self.registry.get(stable_key) {
    Some(existing) => existing
    None => {
      let id = "\{self.prefix}-\{self.next_id.val}"
      self.next_id.val += 1
      id
    }
  }
  self.seen[stable_key] = id
  self.entries.push((id, target))
  @action_menu.link_trigger(id, content, inline~)
}

///|
fn LinkMenuCollector::finish(self : LinkMenuCollector) -> Unit {
  self.registry.clear()
  for key, id in self.seen {
    self.registry[key] = id
  }
}

///|
priv struct RenderedMarkdown {
  class : String
  children : Map[String, @html.Html]
  entries : Array[(String, @action_menu.ContextTarget)]
}

///|
impl Eq for RenderedMarkdown with fn equal(left, right) {
  physical_equal(left, right)
}

///|
fn block_tag(block : @cmark.Block) -> String {
  match block {
    Paragraph(_) => "p"
    Heading(_) => "h"
    BlockQuote(_) => "q"
    List(_) => "l"
    ExtTable(_) => "t"
    CodeBlock(_) => "c"
    ExtMathBlock(_) => "m"
    HtmlBlock(_) => "r"
    ThematicBreak(_) => "hr"
    _ => "b"
  }
}

///|
fn flatten_blocks(block : @cmark.Block, out : Array[@cmark.Block]) -> Unit {
  match block {
    Blocks(node) =>
      for child in node.v {
        flatten_blocks(child, out)
      }
    BlankLine(_) | LinkRefDefinition(_) | ExtFootnoteDefinition(_) => ()
    _ => out.push(block)
  }
}

///|
fn render_markdown_with_menus(
  input : MarkdownInput,
  open_file : (String) -> @cmd.Cmd,
  id : String,
  registry : Map[String, String],
  next_id : Ref[Int32],
) -> RenderedMarkdown {
  let menus = LinkMenuCollector::new(id, registry, next_id)
  let children : Map[String, @html.Html] = Map([])
  @js.Error_::wrap(() => {
    let doc = @cmark.Doc::from_string(
      input.source,
      strict=false,
      cjk_friendly=true,
      math_delimiters=Both,
    )
    let render = MarkdownRender::{
      locale: input.locale,
      defs: doc.defs,
      open_file: Some(open_file),
      artifact_view: input.artifact_view,
      defer_artifacts: input.defer_artifacts,
      render_math: math_node,
      citations: [],
      footnotes: Footnotes::new(prefix=id + "-note"),
      in_sources: false,
      user_preview: false,
      link_menus: Some(menus),
    }
    let blocks = []
    flatten_blocks(doc.block, blocks)
    for index, block in blocks {
      let nodes = menus.in_scope("b\{index}:\{block_tag(block)}", () => {
        render.block_nodes(block)
      })
      match nodes {
        [] => ()
        [single] => children[index.to_string()] = single
        _ => children[index.to_string()] = @html.fragment(nodes)
      }
    }
    if !render.citations.is_empty() {
      children["sources"] = render.sources_node()
    }
    if !render.footnotes.notes.is_empty() {
      children["footnotes"] = render.footnotes_node()
    }
    menus.finish()
    @js.Value::cast_from(RenderedMarkdown::{
      class: input.class,
      children,
      entries: menus.entries,
    })
  }) catch {
    _ => {
      menus.finish()
      let fallback : Map[String, @html.Html] = Map([])
      fallback["fallback"] = @html.pre(class="markdown-fallback", input.source)
      { class: input.class, children: fallback, entries: [], }
    }
  }
}

///|
/// Render Markdown with static per-link DOM triggers and a flat set of RUI
/// context menu popups reconciled by stable `(path, target)` menu IDs.
pub fn markdown_component(
  input : @rabbita.Val[MarkdownInput],
  id : String,
  open_file~ : (String) -> @cmd.Cmd,
  context : @rabbita.Val[@action_menu.ContextInput],
  actions : @action_menu.ContextActions,
) -> @rabbita.Val[@html.Html] {
  let registry : Map[String, String] = Map([])
  let next_id : Ref[Int32] = Ref(0)
  let locale = input.map(input => input.locale)
  let rendered = input.map(value => {
    render_markdown_with_menus(value, open_file, id, registry, next_id)
  })
  let menus = rendered
    .map(doc => @vector.from_array(doc.entries))
    .assoc_by(
      (menu_id, entry) => {
        // Each `menu_id` is unique to one `(path, target)`, so its target is fixed.
        entry.switch_by(
          pair => {
            @action_menu.link_popup(menu_id, locale, context, pair.1, actions)
          },
          by=pair => pair.0,
        )
      },
      by=entry => entry.0,
    )
  rendered.map2(menus, (doc, menus) => {
    let body = @html.div(class=doc.class, doc.children)
    if menus.is_empty() {
      body
    } else {
      @html.fragment([body, ..menus.to_array()])
    }
  })
}
