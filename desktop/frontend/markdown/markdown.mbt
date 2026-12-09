///|
/// Render a markdown string to a list of block-level Rabbita nodes.
///
/// The parse is guarded: cmark can panic on some inputs (observed: "Index
/// out of bounds" in `Parser::add_open_blocks` on streaming-truncated text).
/// A panic escaping `view` would kill Rabbita's render loop — and since
/// every delta re-renders the same accumulated text, the transcript would
/// freeze on the last good frame forever. MoonBit panics on the js target
/// surface as JS exceptions, so `@js.Error_::wrap` is the one place a cmark
/// crash can be contained; the fallback shows the raw text instead.
///
/// `open_file`, when supplied, turns explicit local-path links and positioned
/// file references in prose into clickable elements whose click runs the
/// returned command (the frontend opens the file or reveals the directory).
/// Absent (tests, plain rendering), explicit links remain ordinary anchors.
/// Inline code stays inert.
pub fn markdown_nodes(
  locale~ : @i18n.Locale = English,
  source : String,
  open_file? : (String) -> @cmd.Cmd,
  artifact_view? : (@workspace_file_ref.WorkspaceFileRef) -> @html.Html,
  defer_artifacts~ : Bool = false,
  render_math~ : (String, Bool) -> @html.Html = math_node,
) -> Array[@html.Html] {
  render_markdown(
    locale,
    source,
    open_file?,
    artifact_view?,
    defer_artifacts~,
    render_math~,
  )
}

///|
/// Preview a user message without requesting images or interpreting code
/// fences as diagrams or workspace references. Only web and mail links open.
pub fn user_markdown_nodes(
  locale~ : @i18n.Locale = English,
  source : String,
) -> Array[@html.Html] {
  render_markdown(locale, source, user_preview=true)
}

///|
fn render_markdown(
  locale : @i18n.Locale,
  source : String,
  open_file? : (String) -> @cmd.Cmd,
  artifact_view? : (@workspace_file_ref.WorkspaceFileRef) -> @html.Html,
  defer_artifacts~ : Bool = false,
  render_math~ : (String, Bool) -> @html.Html = math_node,
  user_preview~ : Bool = false,
) -> Array[@html.Html] {
  @js.Error_::wrap(() => {
    let doc = @cmark.Doc::from_string(
      source,
      strict=false,
      cjk_friendly=true,
      math_delimiters=Both,
    )
    let render = MarkdownRender::{
      locale,
      defs: doc.defs,
      open_file,
      artifact_view,
      defer_artifacts,
      render_math,
      citations: [],
      footnotes: Footnotes::new(),
      in_sources: false,
      user_preview,
      link_menus: None,
    }
    let nodes = render.block_nodes(doc.block)
    if !render.citations.is_empty() {
      nodes.push(render.sources_node())
    }
    if !render.footnotes.notes.is_empty() {
      nodes.push(render.footnotes_node())
    }
    @js.Value::cast_from(nodes)
  }) catch {
    _ => [@html.pre(class="markdown-fallback", source)]
  }
}

///|
priv struct MarkdownRender {
  locale : @i18n.Locale
  // Link-reference and footnote definitions collected by the parser, used to
  // resolve `[text][label]` style references to their destinations.
  defs : Map[String, @cmark.LabelDef]
  // How to make a file path clickable; `None` renders paths inertly.
  open_file : ((String) -> @cmd.Cmd)?
  artifact_view : ((@workspace_file_ref.WorkspaceFileRef) -> @html.Html)?
  defer_artifacts : Bool
  render_math : (String, Bool) -> @html.Html
  // Per-render state: repeated references share one entry, and message-local
  // source actions never depend on document-global fragment IDs.
  citations : Array[Citation]
  footnotes : Footnotes
  in_sources : Bool
  user_preview : Bool
  link_menus : LinkMenuCollector?
}

///|
fn MarkdownRender::block_nodes(
  self : MarkdownRender,
  block : @cmark.Block,
) -> Array[@html.Html] {
  let out : Array[@html.Html] = []
  self.push_block(out, block)
  out
}

///|
fn MarkdownRender::push_block(
  self : MarkdownRender,
  out : Array[@html.Html],
  block : @cmark.Block,
) -> Unit {
  match block {
    BlankLine(_) | LinkRefDefinition(_) | ExtFootnoteDefinition(_) => ()
    Blocks(node) =>
      for child in node.v.iter() {
        self.push_block(out, child)
      }
    Paragraph(node) => out.push(@html.p(self.inline_nodes(node.v.inline)))
    Heading(node) => out.push(self.heading(node.v))
    BlockQuote(node) => {
      let body = match self.link_menus {
        Some(menus) => menus.in_scope("q", () => self.block_nodes(node.v.block))
        None => self.block_nodes(node.v.block)
      }
      out.push(@html.blockquote(body))
    }
    ExtMathBlock(node) =>
      out.push((self.render_math)(lines_text(node.v.code), true))
    CodeBlock(node) =>
      out.push(
        code_block(
          locale=self.locale,
          node.v,
          self.open_file,
          artifact_view?=self.artifact_view,
          defer_artifacts=self.defer_artifacts,
          user_preview=self.user_preview,
        ),
      )
    HtmlBlock(node) =>
      out.push(@html.pre(class="raw-html", lines_text(node.v.0)))
    List(node) => out.push(self.list(node.v))
    ThematicBreak(_) => out.push(@html.hr())
    ExtTable(node) => out.push(self.table(node.v))
  }
}

///|
fn MarkdownRender::heading(
  self : MarkdownRender,
  heading : @cmark.BlockHeading,
) -> @html.Html {
  let children = self.inline_nodes(heading.inline)
  let id = heading.id.map(id => {
    match id {
      Auto(id) | Id(id) => id
    }
  })
  match heading.level {
    1 => @html.h1(id?, children)
    2 => @html.h2(id?, children)
    3 => @html.h3(id?, children)
    4 => @html.h4(id?, children)
    5 => @html.h5(id?, children)
    _ => @html.h6(id?, children)
  }
}

///|
fn lines_text(lines : @cmark.Seq[@cmark.Node[String]]) -> String {
  lines.iter().map(line => line.v).join("\n")
}

///|
fn code_block(
  locale~ : @i18n.Locale = English,
  block : @cmark.CodeBlock,
  open_file : ((String) -> @cmd.Cmd)?,
  artifact_view? : (@workspace_file_ref.WorkspaceFileRef) -> @html.Html,
  defer_artifacts~ : Bool = false,
  user_preview~ : Bool = false,
) -> @html.Html {
  let source = lines_text(block.code)
  let language = code_block_language(block)
  let closed = code_block_is_closed(block)
  let info = block.info_string
    .map(info => info.v.trim().to_owned())
    .unwrap_or(language)
  if !user_preview && language == @workspace_file_ref.FenceLanguage {
    if defer_artifacts && info == @workspace_file_ref.ArtifactFenceLanguage {
      return @html.nothing
    }
    match @workspace_file_ref.parse(info, source, closed~) {
      Some(reference) => {
        if reference.artifact {
          if defer_artifacts {
            return @html.nothing
          }
          if artifact_view is Some(render) {
            return render(reference)
          }
        }
        return workspace_file_card(locale, reference, open_file)
      }
      None => ()
    }
  }
  let language_label = code_block_language_label(block)
  let toolbar : Array[@html.Html] = []
  if !language_label.is_empty() {
    toolbar.push(@html.span(class="chat-code-language", language_label))
  }
  if !user_preview && is_diagram_language(language) {
    toolbar.push(
      @html.div(class="chat-diagram-controls-slot", ([] : Array[@html.Html])),
    )
  }
  toolbar.push(code_copy_button(locale~, source))
  @html.div(
    class="chat-code-block",
    attrs=match block.info_string {
      Some(info) => @html.Attrs::build().data_set("code-info", info.v)
      None => @html.Attrs::build()
    },
    [
      @html.div(class="chat-code-toolbar", toolbar),
      code_block_body(block, source, language, render_diagrams=!user_preview),
    ],
  )
}

///|
#warnings("-alert_xss_vulnerable")
fn code_block_body(
  block : @cmark.CodeBlock,
  source : String,
  language : String,
  render_diagrams~ : Bool,
) -> @html.Html {
  // Unlabelled fences and indented code use MoonBit by default, including
  // code inside completed reasoning. Explicit language labels still win.
  // `language` is computed once by `code_block`, so the file-reference branch
  // and ordinary code rendering cannot disagree about the info string.
  // cmark also parses unfinished fences as code blocks. Only compile closed
  // diagrams, so each growing prefix stays source, including saved messages
  // whose author never supplied a closing fence.
  let diagram = is_diagram_language(language)
  if diagram &&
    (!render_diagrams || block.layout is Fenced({ closing_fence: None, .. })) {
    return @html.pre(@html.code(class="language-\{language}", source))
  }
  if language == "mermaid" || language == "d2" || language == "diago" {
    // Rabbita owns only this container and its source attribute. The transcript
    // subscription owns its children, including the escaped loading fallback,
    // so asynchronous SVG replacement cannot invalidate Rabbita child nodes.
    return @html.div(
      class=if language == "mermaid" { "chat-mermaid" } else { "chat-diago" },
      attrs=@html.Attrs::build()
        .data_set("transcript-diagram", language)
        .data_set("transcript-diagram-source", source)
        .inner_html(
          "<pre><code class=\"language-\{language}\">\{@common.escape_html(source)}</code></pre>",
        ),
      ([] : Array[@html.Html]),
    )
  }
  if language == "uml" || language == "plantuml" {
    match @editor_viewer.render_uml_diagram_svg(source) {
      Some(svg) =>
        return @html.div(
          class="chat-markdown-diagram moonbit-viewer-markdown-diagram",
          attrs=@html.Attrs::build()
            .data_set("diagram-language", "uml")
            .inner_html(svg),
          ([] : Array[@html.Html]),
        )
      None => ()
    }
  }
  // MoonBit fences in model prose get the same syntax colors as an `mbtx`
  // argument card or a composer approval body: the shared code helper runs the
  // production lexer over the whole fence (so multiline strings and comments
  // survive) and emits the editor's `mtk<n>` token spans. The `moonbit-source`
  // class scopes the `--vscode-token-*` palette — dark and light — to this
  // block; the aliases mirror the editor markdown pipeline's `mbt`/`mbtx` →
  // `moonbit` mapping. Other languages keep their plain escaped rendering.
  if is_moonbit_fence(language) {
    return @html.pre(class="moonbit-source", [
      @syntax_html.moonbit_source_code(source),
    ])
  }
  let code_class = if language.is_empty() { "" } else { "language-" + language }
  @html.pre([@html.code(class=code_class, source)])
}

///|
fn is_diagram_language(language : String) -> Bool {
  language == "mermaid" ||
  language == "d2" ||
  language == "diago" ||
  language == "uml" ||
  language == "plantuml"
}

///|
fn code_block_language_label(block : @cmark.CodeBlock) -> String {
  match block.info_string {
    Some(info) =>
      match @cmark.CodeBlock::language_of_info_string(info.v) {
        Some((language, _)) => language
        None => ""
      }
    None => ""
  }
}

///|
fn code_block_language(block : @cmark.CodeBlock) -> String {
  match block.info_string {
    Some(info) =>
      match @cmark.CodeBlock::language_of_info_string(info.v) {
        Some((language, _)) => language
        None => "mbt"
      }
    None => "mbt"
  }
}

///|
fn code_block_is_closed(block : @cmark.CodeBlock) -> Bool {
  block.layout is Fenced({ closing_fence: Some(_), .. })
}

///|
/// Render a file reference using the same compact card as workspace outputs.
pub fn workspace_file_card(
  locale : @i18n.Locale,
  reference : @workspace_file_ref.WorkspaceFileRef,
  open_file : ((String) -> @cmd.Cmd)?,
) -> @html.Html {
  let kind_class = workspace_file_kind_class(reference.kind)
  let kind_label = workspace_file_kind_label(locale, reference.kind)
  let label = if reference.artifact { reference.name } else { reference.path }
  let title = match locale {
    SimplifiedChinese => "打开 \{label}"
    TraditionalChinese => "開啟 \{label}"
    Japanese => "\{label} を開く"
    English => "Open \{label}"
    Spanish => "Abrir \{label}"
  }
  let attrs = @html.Attrs::build()
    .aria_label(title)
    .data_set("workspace-file-reference", reference.path)
    .data_set("context-file", reference.path)
    .data_set("context-workspace-file", reference.path)
  let children = [
    @html.span(
      class="workspace-file-glyph \{kind_class}",
      attrs=@html.Attrs::build().aria_hidden("true"),
      [@icons.codicon(@workspace_file_ref.file_icon_path(reference.kind))],
    ),
    @html.span(class="workspace-file-copy", [
      @html.span(class="workspace-file-name", reference.name),
      @html.span(class="workspace-file-kind", kind_label),
    ]),
  ]
  match open_file {
    Some(open) =>
      @html.button(
        class="workspace-file-card \{kind_class}",
        type_="button",
        title~,
        attrs~,
        on_click=open(reference.path),
        children,
      )
    None =>
      @html.div(class="workspace-file-card \{kind_class}", attrs~, children)
  }
}

///|
fn workspace_file_kind_class(kind : @workspace_file_ref.FileKind) -> String {
  match kind {
    Spreadsheet => "spreadsheet"
    Document => "document"
    Presentation => "presentation"
    Image => "image"
    Pdf => "pdf"
    Archive => "archive"
    Code => "code"
    Text => "text"
    Generic => "generic"
  }
}

///|
fn workspace_file_kind_label(
  locale : @i18n.Locale,
  kind : @workspace_file_ref.FileKind,
) -> String {
  match (locale, kind) {
    (SimplifiedChinese, Spreadsheet) => "电子表格"
    (SimplifiedChinese, Document) => "文档"
    (SimplifiedChinese, Presentation) => "演示文稿"
    (SimplifiedChinese, Image) => "图片"
    (SimplifiedChinese, Pdf) => "PDF 文档"
    (SimplifiedChinese, Archive) => "压缩包"
    (SimplifiedChinese, Code) => "代码文件"
    (SimplifiedChinese, Text) => "文本文件"
    (SimplifiedChinese, Generic) => "文件"
    (TraditionalChinese, Spreadsheet) => "電子表格"
    (TraditionalChinese, Document) => "文件"
    (TraditionalChinese, Presentation) => "簡報"
    (TraditionalChinese, Image) => "圖片"
    (TraditionalChinese, Pdf) => "PDF 文件"
    (TraditionalChinese, Archive) => "壓縮檔"
    (TraditionalChinese, Code) => "程式碼檔案"
    (TraditionalChinese, Text) => "文字檔案"
    (TraditionalChinese, Generic) => "檔案"
    (Japanese, Spreadsheet) => "スプレッドシート"
    (Japanese, Document) => "ドキュメント"
    (Japanese, Presentation) => "プレゼンテーション"
    (Japanese, Image) => "画像"
    (Japanese, Pdf) => "PDF ドキュメント"
    (Japanese, Archive) => "アーカイブ"
    (Japanese, Code) => "コードファイル"
    (Japanese, Text) => "テキストファイル"
    (Japanese, Generic) => "ファイル"
    (Spanish, Spreadsheet) => "Hoja de cálculo"
    (Spanish, Document) => "Documento"
    (Spanish, Presentation) => "Presentación"
    (Spanish, Image) => "Imagen"
    (Spanish, Pdf) => "Documento PDF"
    (Spanish, Archive) => "Archivo comprimido"
    (Spanish, Code) => "Archivo de código"
    (Spanish, Text) => "Archivo de texto"
    (Spanish, Generic) => "Archivo"
    (English, Spreadsheet) => "Spreadsheet"
    (English, Document) => "Document"
    (English, Presentation) => "Presentation"
    (English, Image) => "Image"
    (English, Pdf) => "PDF document"
    (English, Archive) => "Archive"
    (English, Code) => "Code file"
    (English, Text) => "Text file"
    (English, Generic) => "File"
  }
}

///|
/// Which fence languages `code_block` routes through the shared MoonBit
/// tokenizer: `moonbit` itself plus the aliases the editor markdown pipeline
/// accepts (`mbt`, `mbtx`). One pure predicate so the dispatch decision is
/// unit-testable and its condition text lives in exactly one place.
fn is_moonbit_fence(language : String) -> Bool {
  language == "moonbit" || language == "mbt" || language == "mbtx"
}

///|
fn MarkdownRender::list(
  self : MarkdownRender,
  list : @cmark.BlockList,
) -> @html.Html {
  let items : Array[@html.Html] = []
  let mut index = 0
  for item_node in list.items.iter() {
    let item = item_node.v
    let content = match self.link_menus {
      Some(menus) =>
        menus.in_scope("li\{index}", () => {
          self.list_item_nodes(item.block, tight=list.tight)
        })
      None => self.list_item_nodes(item.block, tight=list.tight)
    }
    index += 1
    let children = match item.ext_task_marker {
      None => content
      Some(marker) => {
        let status = @cmark.ListTaskStatus::from_marker(marker.v)
        let children = [
          @html.input(
            input_type=Checkbox,
            class="task-marker",
            checked=status is (Checked | Other(_)),
            attrs=@html.Attrs::build()
              .disabled(true)
              .data_set("task-marker", marker.v.to_string()),
          ),
          @html.text(" "),
        ]
        if status is Cancelled {
          children.push(@html.del(content))
        } else {
          children.append(content)
        }
        children
      }
    }
    items.push(@html.li(children))
  }
  let class = if list.tight { "tight" } else { "" }
  match list.ty {
    Ordered(start, _) =>
      @html.ol(
        class~,
        start~,
        style=["--list-digits: \{ordered_list_digits(start, items.length())}"],
        items,
      )
    Unordered(_) => @html.ul(class~, items)
  }
}

///|
/// Widest decimal marker length in an ordered list so CSS can size its
/// `padding-inline-start` gutter without clipping multi-digit outside markers
/// under `content-visibility: auto`.
fn ordered_list_digits(start : Int32, count : Int32) -> Int32 {
  let end = if count > 0 { start + count - 1 } else { start }
  let start_len = start.to_string().length()
  let end_len = end.to_string().length()
  if end_len > start_len {
    end_len
  } else {
    start_len
  }
}

///|
fn MarkdownRender::list_item_nodes(
  self : MarkdownRender,
  block : @cmark.Block,
  tight~ : Bool,
) -> Array[@html.Html] {
  match (block, tight) {
    (Paragraph(node), true) => self.inline_nodes(node.v.inline)
    (Blocks(node), true) => {
      let children : Array[@html.Html] = []
      for block in node.v {
        children.append(self.list_item_nodes(block, tight~))
      }
      children
    }
    _ => self.block_nodes(block)
  }
}

///|
fn MarkdownRender::table(
  self : MarkdownRender,
  table : @cmark.Table,
) -> @html.Html {
  let rows = table.rows.to_array()
  let groups : Array[@html.Html] = []
  let mut group : Array[@html.Html] = []
  let mut header_group = false
  let mut alignment : Array[@cmark.Node[@cmark.TableSep]] = []
  for index, (row, _) in rows {
    match row.v {
      Sep(separators) => alignment = separators.to_array()
      Header(cells) | Data(cells) => {
        let header = row.v is Header(_)
        // A separator follows its header but governs that header as well as
        // subsequent data rows. Later separators may start a new alignment.
        if header &&
          rows.get(index + 1) is Some(({ v: Sep(separators), .. }, _)) {
          alignment = separators.to_array()
        }
        if header != header_group && !group.is_empty() {
          groups.push(
            if header_group {
              @html.thead(group)
            } else {
              @html.tbody(group)
            },
          )
          group = []
        }
        header_group = header
        let cell_nodes : Array[@html.Html] = []
        let cells = cells.to_array()
        for column in 0..<table.col_count {
          let children = match cells.get(column) {
            Some((inline, _)) =>
              match self.link_menus {
                Some(menus) =>
                  menus.in_scope("t\{index}:\{column}", () => {
                    self.inline_nodes(inline)
                  })
                None => self.inline_nodes(inline)
              }
            None => []
          }
          let align = match alignment.get(column) {
            Some({ v: TableSep((Some(Left), _)), .. }) => Some("left")
            Some({ v: TableSep((Some(Center), _)), .. }) => Some("center")
            Some({ v: TableSep((Some(Right), _)), .. }) => Some("right")
            _ => None
          }
          let attrs = match align {
            Some(align) => @html.Attrs::build().style("text-align", align)
            None => @html.Attrs::build()
          }
          cell_nodes.push(
            if header {
              @html.th(class?=align, scope=Col, attrs~, children)
            } else {
              @html.td(class?=align, attrs~, children)
            },
          )
        }
        group.push(@html.tr(cell_nodes))
      }
    }
  }
  if !group.is_empty() {
    groups.push(
      if header_group {
        @html.thead(group)
      } else {
        @html.tbody(group)
      },
    )
  }
  @html.div(
    class="chat-table-scroll",
    attrs=@html.Attrs::build().role("region"),
    [@html.table(groups)],
  )
}

///|
fn MarkdownRender::inline_nodes(
  self : MarkdownRender,
  inline : @cmark.Inline,
  linkify_urls~ : Bool = true,
) -> Array[@html.Html] {
  let out : Array[@html.Html] = []
  self.push_inline(out, inline, linkify_urls~)
  out
}

///|
fn MarkdownRender::push_inline(
  self : MarkdownRender,
  out : Array[@html.Html],
  inline : @cmark.Inline,
  linkify_urls~ : Bool,
) -> Unit {
  if self.link_menus is Some(menus) {
    menus.slot += 1
  }
  match inline {
    Text(node) =>
      if linkify_urls {
        for child in self.prose_nodes(node.v) {
          out.push(child)
        }
      } else {
        out.push(@html.text(node.v))
      }
    Inlines(node) =>
      for child in node.v.iter() {
        self.push_inline(out, child, linkify_urls~)
      }
    Break(node) =>
      match node.v.ty {
        Hard => out.push(@html.br())
        Soft => out.push(@html.text(" "))
      }
    // Inline code stays plain code even when it names a file. Positioned file
    // references are recognized only in prose or an explicit link below.
    CodeSpan(node) => out.push(@html.code(class="inline-code", node.v.code()))
    Emphasis(node) =>
      out.push(@html.em(self.inline_nodes(node.v.inline, linkify_urls~)))
    StrongEmphasis(node) =>
      out.push(@html.strong(self.inline_nodes(node.v.inline, linkify_urls~)))
    ExtStrikethrough(node) =>
      out.push(@html.del(self.inline_nodes(node.v.0, linkify_urls~)))
    ExtMathSpan({ v, .. }) => out.push((self.render_math)(v.tex(), v.display))
    Autolink(node) => out.push(self.render_autolink_html(node.v))
    Link(node) => {
      if self.citation(node.v) is Some(citation) {
        let html = self.citation_node(citation, node.v)
        out.push(
          match self.link_menus {
            Some(menus) =>
              menus.wrap_link(self.citation_menu_target(citation), html)
            None => html
          },
        )
        return
      }
      if self.footnote_reference(node.v) is Some(note) {
        out.push(note)
        return
      }
      // The label is already inside an anchor. Leaving bare-URL detection on
      // here would turn `[https://label](https://target)` into nested anchors.
      let children = self.inline_nodes(node.v.text, linkify_urls=false)
      out.push(self.render_link_html(node.v, children))
    }
    // Images keep their alt text visible; the picture itself is only loaded
    // from destinations that pass the same safety filter as links.
    Image(node) => {
      let alt = plain_text(node.v.text)
      let title = self.link_title(node.v)
      if self.user_preview {
        out.push(@html.span(title?, alt))
        return
      }
      if self.local_image_destination(node.v) is Some(path) {
        // Local paths must not resolve against the page's `proton://app/`
        // origin. Leave `src` empty and let the transcript's viewport observer
        // read bounded bytes from the owning host only when this node is seen.
        out.push(
          @html.img(
            class="transcript-image pending",
            alt~,
            title=title.unwrap_or(path),
            loading="lazy",
            decoding="async",
            attrs=@html.Attrs::build().data_set("transcript-image", path),
          ),
        )
      } else {
        match self.link_destination(node.v) {
          Some(url) =>
            out.push(@html.img(src=url, alt~, title?, loading="lazy"))
          None => out.push(@html.span(title?, alt))
        }
      }
    }
    RawHtml(node) => out.push(@html.text(tights_text(node.v.0)))
  }
}

///|
/// Bare HTTP(S) URLs in conversation prose. CommonMark only autolinks URLs
/// written inside angle brackets, while conversational text commonly emits
/// them directly. The match stops at whitespace/markup delimiters; prose
/// punctuation is separated below before the anchor is built.
let bare_web_url_pattern : Regex = re"(?i:https?)://[^[:space:]<>]+"

///|
/// Bare prose candidates that carry an unambiguous editor position. Ordinary
/// path-shaped words stay text to avoid reviving the old noisy linkification.
let bare_interactive_pattern : Regex = re"(?i:https?)://[^[:space:]<>]+|[[:alnum:]_~./@+:\-\\]+\.[[:alnum:]_+\-]{1,8}(?::[[:digit:]]+(?::[[:digit:]]+)?|#L[[:digit:]]+)"

///|
/// Remove prose punctuation from the end of a URL-shaped token. Balanced
/// closing delimiters remain part of the URL (`.../wiki/Foo_(bar)`), while an
/// unmatched delimiter supplied by the surrounding sentence does not.
fn trim_bare_url(candidate : String) -> (String, String) {
  let mut url = candidate
  for ;; {
    let old_length = url.length()
    url = url.trim_end(chars=".,;:!?\"'").to_owned()
    url = trim_unmatched_closer(url, '(', ')', ")")
    url = trim_unmatched_closer(url, '[', ']', "]")
    url = trim_unmatched_closer(url, '{', '}', "}")
    if url.length() == old_length {
      break
    }
  }
  let suffix = candidate.exact_view(start=url.length()).to_owned()
  (url, suffix)
}

///|
/// Drop one trailing closer when the URL contains more of it than its opener.
fn trim_unmatched_closer(
  url : String,
  opener : Char,
  closer : Char,
  suffix : String,
) -> String {
  guard url.has_suffix(suffix) else { return url }
  let (opens, closes) = for ch in url; opens = 0, closes = 0 {
    if ch == opener {
      continue opens + 1, closes
    } else if ch == closer {
      continue opens, closes + 1
    } else {
      continue opens, closes
    }
  } nobreak {
    (opens, closes)
  }
  if closes > opens {
    url.exact_view(end=url.length() - 1).to_owned()
  } else {
    url
  }
}

///|
/// Whether a matched token has a non-empty web authority. This excludes a
/// bare `https://`, which is useful text while streaming but not a destination
/// the browser can navigate to.
fn has_web_authority(url : String) -> Bool {
  let scheme_length = if url.length() >= 8 &&
    url.clamped_view(end=8).equal_ignore_ascii_case("https://") {
    8
  } else {
    7
  }
  let rest = url.exact_view(start=scheme_length)
  for index, ch in rest {
    if ch == '/' || ch == '?' || ch == '#' {
      return index > 0
    }
  }
  !rest.is_empty()
}

///|
/// Render plain conversation prose with bare HTTP(S) URLs as safe external
/// anchors. Callers decide which spans are prose: Markdown code spans and the
/// user's backtick-delimited snippets deliberately bypass this helper.
pub fn linkified_text_nodes(source : String) -> Array[@html.Html] {
  let out : Array[@html.Html] = []
  let mut rest = source.clamped_view()
  while bare_web_url_pattern.execute(rest) is Some(matched) {
    if !matched.before().is_empty() {
      out.push(@html.text(matched.before().to_owned()))
    }
    let (url, suffix) = trim_bare_url(matched.content().to_owned())
    if has_web_authority(url) {
      out.push(link_node(url, [@html.text(url)]))
    } else {
      out.push(@html.text(url))
    }
    if !suffix.is_empty() {
      out.push(@html.text(suffix))
    }
    rest = matched.after()
  }
  if !rest.is_empty() {
    out.push(@html.text(rest.to_owned()))
  }
  out
}

///|
fn MarkdownRender::render_autolink_html(
  self : MarkdownRender,
  autolink : @cmark.InlineAutolink,
) -> @html.Html {
  let url = autolink.link.v
  // Email autolinks resolve to a safe `mailto:`; a URI autolink like
  // <javascript:alert(1)> must pass the same unsafe-scheme filter as
  // regular links and images, otherwise it renders as inert text.
  let href = if autolink.is_email {
    Some("mailto:" + url)
  } else {
    self.safe_destination(url)
  }
  let target = href.map_or(@action_menu.NoTarget, @action_menu.link_target)
  let source_title = self.link_menus.map_or(false, menus => {
    menus.take_source_title(target)
  })
  let html = match href {
    Some(href) => link_node(href, source_title~, [@html.text(url)])
    None => @html.text(url)
  }
  match self.link_menus {
    Some(menus) if !source_title => menus.wrap_link(target, html)
    _ => html
  }
}

///|
fn MarkdownRender::render_link_html(
  self : MarkdownRender,
  link : @cmark.InlineLink,
  children : Array[@html.Html],
) -> @html.Html {
  let title = self.link_title(link)
  // The destination is authoritative Markdown data; the label is only
  // presentation and may deliberately describe another location.
  // `file://` is deliberately handled as an app action before cmark's
  // unsafe-scheme filter. It never becomes a browser anchor.
  let (target, file_path, web_url) = if self.open_file is Some(_) &&
    self.file_destination(link) is Some(path) {
    let target = match self.link_menus {
      Some(menus) => menus.resolve_file_target(path)
      None => FileLink(path, workspace_file=Some(FileReference(path).path()))
    }
    (target, Some(path), None)
  } else {
    match self.link_destination(link) {
      Some(url) => (@action_menu.link_target(url), None, Some(url))
      None => (@action_menu.NoTarget, None, None)
    }
  }
  let source_title = self.link_menus.map_or(false, menus => {
    menus.take_source_title(target)
  })
  let html = match (self.open_file, file_path, web_url) {
    (Some(open), Some(path), _) =>
      file_link_node(
        locale=self.locale,
        open,
        path,
        title?,
        source_title~,
        children,
      )
    (_, _, Some(url)) => link_node(url, title?, source_title~, children)
    _ => @html.span(title?, children)
  }
  match self.link_menus {
    Some(menus) if !source_title => menus.wrap_link(target, html)
    _ => html
  }
}

///|
fn render_prose_part_html(
  locale : @i18n.Locale,
  text : String,
  target : @action_menu.ContextTarget,
  open : (String) -> @cmd.Cmd,
  source_title~ : Bool = false,
) -> @html.Html {
  let label = [@html.text(text)]
  match target {
    WebLink(url) => link_node(url, source_title~, label)
    FileLink(path, ..) =>
      file_link_node(locale~, open, path, source_title~, label)
    _ => @html.text(text)
  }
}

///|
/// Render ordinary transcript prose. URL behavior stays identical to the
/// public URL-only renderer, while a configured file opener additionally
/// turns location-bearing path tokens into file buttons.
fn MarkdownRender::prose_nodes(
  self : MarkdownRender,
  source : String,
) -> Array[@html.Html] {
  guard self.open_file is Some(open) else {
    return linkified_text_nodes(source)
  }
  prose_parts(source).map(part => {
    let (text, raw_target) = part
    let target = match (self.link_menus, raw_target) {
      (Some(menus), FileLink(path, ..)) => menus.resolve_file_target(path)
      (_, target) => target
    }
    let source_title = self.link_menus.map_or(false, menus => {
      menus.take_source_title(target)
    })
    let html = render_prose_part_html(
      self.locale,
      text,
      raw_target,
      open,
      source_title~,
    )
    match self.link_menus {
      Some(menus) if !source_title => menus.wrap_link(target, html)
      _ => html
    }
  })
}

///|
fn prose_parts(source : String) -> Array[(String, @action_menu.ContextTarget)] {
  let out : Array[(String, @action_menu.ContextTarget)] = []
  let mut rest = source.clamped_view()
  while bare_interactive_pattern.execute(rest) is Some(matched) {
    let before = matched.before()
    if !before.is_empty() {
      out.push((before.to_owned(), NoTarget))
    }
    let candidate = matched.content().to_owned()
    if candidate.clamped_view() =~ re"(?i:^https?://)" {
      let (url, suffix) = trim_bare_url(candidate)
      // Keep the URL-only renderer's contract here: prose may only create an
      // HTTP(S) anchor when the destination has a non-empty authority. In
      // particular, a file-shaped custom scheme must stay inert text.
      if has_web_authority(url) {
        out.push((url, WebLink(url)))
      } else {
        out.push((url, NoTarget))
      }
      if !suffix.is_empty() {
        out.push((suffix, NoTarget))
      }
    } else if is_file_path(candidate) &&
      // The regex cannot use look-around, so validate both sides here. A
      // match after `%` may be the middle of `build%20/src/a.mbt:12`, while
      // whitespace and prose delimiters establish a fresh token.
      (before.is_empty() || before =~ re"[[:space:]<>,;!?\"'(){}\[\]]$") &&
      // A sentence-ending dot is a boundary; `.bak` continues the same token.
      (
        matched.after().is_empty() ||
        matched.after() =~ re"^[[:space:]<>,;!?\"'(){}\[\]]" ||
        matched.after() =~ re"^\.(?:$|[[:space:]<>,;!?\"'(){}\[\]])"
      ) {
      out.push(
        (
          candidate,
          FileLink(
            candidate,
            workspace_file=Some(FileReference(candidate).path()),
          ),
        ),
      )
    } else {
      out.push((candidate, NoTarget))
    }
    rest = matched.after()
  }
  if !rest.is_empty() {
    out.push((rest.to_owned(), NoTarget))
  }
  out
}

///|
/// The resolved, safe destination of a link or image. `None` for unresolved
/// references and for destinations cmark flags as unsafe (`javascript:` and
/// friends); the caller then renders the text without linking it.
fn MarkdownRender::link_destination(
  self : MarkdownRender,
  link : @cmark.InlineLink,
) -> String? {
  guard self.raw_link_destination(link) is Some(destination) else {
    return None
  }
  self.safe_destination(destination)
}

///|
fn MarkdownRender::safe_destination(
  self : MarkdownRender,
  destination : String,
) -> String? {
  if destination.has_prefix("artifact:") ||
    @cmark.InlineLink::is_unsafe(destination) ||
    (self.user_preview && !(destination =~ re"(?i:^(?:https?://|mailto:))")) {
    None
  } else {
    Some(destination)
  }
}

///|
/// Resolve an inline or reference-style Markdown link without deciding how
/// its scheme may be used. Callers must either apply cmark's unsafe-scheme
/// filter or convert a local `file://` URI into an app-owned filesystem path.
fn MarkdownRender::raw_link_destination(
  self : MarkdownRender,
  link : @cmark.InlineLink,
) -> String? {
  match link.reference_definition(self.defs) {
    Some(LinkDef(node)) => Some(node.v.dest.map(dest => dest.v).unwrap_or(""))
    _ => None
  }
}

///|
fn MarkdownRender::link_title(
  self : MarkdownRender,
  link : @cmark.InlineLink,
) -> String? {
  match link.reference_definition(self.defs) {
    Some(LinkDef(node)) =>
      node.v.title.map(title => title.iter().map(line => line.node.v).join("\n"))
    _ => None
  }
}

///|
/// A Markdown destination that the app may open as a local path. Ordinary
/// path destinations retain the existing cmark safety check. A `file://` URI
/// is accepted only for this machine, with no query, and is converted to a
/// decoded filesystem path before it reaches the host.
fn MarkdownRender::file_destination(
  self : MarkdownRender,
  link : @cmark.InlineLink,
) -> String? {
  guard self.raw_link_destination(link) is Some(destination) else {
    return None
  }
  if FileReference(destination).local_file_uri_path() is Some(path) {
    return Some(path)
  }
  if !@cmark.InlineLink::is_unsafe(destination) &&
    is_local_path(destination) &&
    @office_location.parse(destination) is Some(reference) &&
    destination.rev_split_once("#") is Some((_, fragment)) {
    // Decode the filesystem path once, preserving encoded fragment components
    // for the location parser (a sheet name can itself contain '&' or '%').
    return Some(
      @uri.decode_component(reference.path) + "#" + fragment.to_owned(),
    )
  }
  if !@cmark.InlineLink::is_unsafe(destination) && is_local_path(destination) {
    // Decode URI destinations once here; prose and host paths stay literal.
    Some(@uri.decode_component(destination))
  } else {
    None
  }
}

///|
/// A local raster image destination. Explicit `file://` URIs use the same
/// local-host rules as file links. Plain URI-reference paths are percent
/// decoded and may be absolute or relative (including `..`); their extension
/// is only a rendering hint because the host later verifies the byte signature.
fn MarkdownRender::local_image_destination(
  self : MarkdownRender,
  link : @cmark.InlineLink,
) -> String? {
  guard self.raw_link_destination(link) is Some(destination) else {
    return None
  }
  if FileReference(destination).local_file_uri_path() is Some(path) {
    return if LocalImagePath(path).has_raster_extension() {
      Some(path)
    } else {
      None
    }
  }
  if @cmark.InlineLink::is_unsafe(destination) ||
    destination.contains("://") ||
    destination.has_prefix("//") ||
    destination.contains_any(chars="?#") {
    return None
  }
  // `Uri::parse` requires a scheme in strict mode and promotes a missing one
  // to `file:` otherwise. A private scheme lets it percent-decode the path
  // without changing whether that path was absolute or relative.
  let uri = @common.Uri::parse("openseek-local:" + destination, strict=true) catch {
    _ => return None
  }
  guard uri.scheme == "openseek-local" &&
    uri.authority.is_empty() &&
    uri.query.is_empty() &&
    uri.fragment.is_empty() else {
    return None
  }
  if LocalImagePath(uri.path).has_raster_extension() {
    Some(uri.path)
  } else {
    None
  }
}

///|
/// A model-authored path that is a candidate for host-backed image loading.
priv struct LocalImagePath(String)

///|
fn LocalImagePath::has_raster_extension(self : LocalImagePath) -> Bool {
  guard !self.0.is_blank() &&
    !self.0.contains_any(chars="\t\r\n") &&
    !self.0.has_suffix("/") else {
    return false
  }
  let base = match self.0.rev_split_once("/") {
    Some((_, base)) => base.to_owned()
    None => self.0
  }
  guard file_extension(base) is Some(ext) else { return false }
  ext.equal_ignore_ascii_case("png") ||
  ext.equal_ignore_ascii_case("jpg") ||
  ext.equal_ignore_ascii_case("jpeg") ||
  ext.equal_ignore_ascii_case("gif") ||
  ext.equal_ignore_ascii_case("webp")
}

///|
fn link_node(
  href : String,
  title? : String,
  source_title~ : Bool = false,
  children : Array[@html.Html],
) -> @html.Html {
  let attrs = if source_title {
    Some(@html.Attrs::build().data_set("citation-source-title", ""))
  } else {
    None
  }
  @html.a(
    href~,
    title?,
    target=Blank,
    rel="noopener noreferrer",
    attrs?,
    children,
  )
}

///|
/// A clickable file reference: a button styled inline whose click runs the
/// command the frontend built for `path`. A button (not an anchor) because
/// only buttons carry an `on_click` in this html layer, and opening is an app
/// action rather than navigation.
fn file_link_node(
  locale~ : @i18n.Locale = English,
  open : (String) -> @cmd.Cmd,
  path : String,
  title? : String,
  source_title~ : Bool = false,
  children : Array[@html.Html],
) -> @html.Html {
  let attrs = @html.Attrs::build()
    .data_set("context-file", path)
    .data_set("context-workspace-file", FileReference(path).path())
  if source_title {
    ignore(attrs.data_set("citation-source-title", ""))
  }
  @html.button(
    class="file-link",
    type_="button",
    title=title.unwrap_or_else(() => {
      match locale {
        SimplifiedChinese => "打开 \{path}"
        TraditionalChinese => "開啟 \{path}"
        Japanese => "\{path} を開く"
        English => "Open \{path}"
        Spanish => "Abrir \{path}"
      }
    }),
    attrs~,
    on_click=open(path),
    children,
  )
}

///|
/// One file reference as it appears in a link label or destination.
priv struct FileReference(String)

///|
/// Convert a local `file://` URI into the path understood by `host.open_path`.
/// Empty authority and `localhost` both identify this machine; other hosts are
/// not silently treated as local paths. A fragment is retained only when it is
/// the supported positive `#Lline` editor position.
fn FileReference::local_file_uri_path(self : FileReference) -> String? {
  guard self.0.clamped_view() =~ re"(?i:^file://)" else { return None }
  let uri = @common.Uri::parse(self.0) catch { _ => return None }
  guard uri.scheme.equal_ignore_ascii_case("file") &&
    (
      uri.authority.is_empty() ||
      uri.authority.equal_ignore_ascii_case("localhost")
    ) &&
    uri.query.is_empty() else {
    return None
  }
  let fragment = match self.0.rev_split_once("#") {
    Some((_, fragment)) => fragment.to_owned()
    None => ""
  }
  let position = if fragment.is_empty() {
    ""
  } else if fragment.clamped_view() =~ re"^L[1-9][[:digit:]]*$" {
    "#" + fragment
  } else if @office_location.parse(uri.path + "#" + fragment) is Some(_) {
    "#" + fragment
  } else {
    return None
  }
  // `Uri::fs_path` preserves a non-empty authority as a UNC host. Normalize
  // the conventional `localhost` spelling to the same local URI as an empty
  // authority before asking for the platform-specific filesystem path.
  let local_uri = if uri.authority.is_empty() {
    uri
  } else {
    @common.Uri::from(scheme="file", path=uri.path) catch {
      _ => return None
    }
  }
  let path = local_uri.fs_path()
  guard !path.is_empty() &&
    !path.contains_any(chars="\t\r\n") &&
    !path.has_suffix("/") else {
    return None
  }
  let base = match path.rev_split_once("/") {
    Some((_, base)) => base.to_owned()
    None => path
  }
  // Spaces are valid here because URI parsing has already decoded `%20`.
  // Unlike bare prose, an explicit `file://` destination is already clearly
  // path-shaped, so only the same plausible-extension check is needed.
  guard file_extension(base) is Some(_) else { return None }
  Some(path + position)
}

///|
/// The path before a supported editor position, when one is present.
fn FileReference::position_path(self : FileReference) -> String? {
  if self.0.clamped_view() =~ (
      re":[[:digit:]]+(?::[[:digit:]]+)?$",
      before=path,
    ) {
    return Some(path.to_owned())
  }
  if self.0.clamped_view() =~ (re"#L[[:digit:]]+$", before=path) {
    return Some(path.to_owned())
  }
  None
}

///|
/// The suffix-free path, or the whole reference when it has no position.
fn FileReference::path(self : FileReference) -> String {
  if @office_location.parse(self.0) is Some(reference) {
    return reference.path
  }
  self.position_path().unwrap_or(self.0)
}

///|
/// Explicit Markdown destinations that unambiguously name a local path. A
/// slash-bearing target may be a file or directory; the host decides from the
/// filesystem when clicked. Bare destinations stay conservative and retain
/// the known-file-extension rule so prose-like links do not become actions.
fn is_local_path(text : String) -> Bool {
  let s = text.trim().to_owned()
  guard !s.is_empty() && !s.contains_any(chars="\t\r\n") else { return false }
  guard !s.contains("://") &&
    !s.has_prefix("#") &&
    !s.has_prefix("mailto:") &&
    !s.contains("?") else {
    return false
  }
  let path = FileReference(s).path()
  guard !path.contains("#") else { return false }
  // Colons are either a Windows drive prefix or position syntax already
  // removed above. Rejecting other colon forms keeps custom schemes inert.
  if path.contains(":") && !is_windows_drive_path(path) {
    return false
  }
  path.contains("/") || path.contains("\\") || is_file_path(s)
}

///|
fn is_windows_drive_path(path : String) -> Bool {
  guard path.length() >= 3 && path[1] == ':' else { return false }
  let drive = path[0]
  let letter = (drive >= 'A' && drive <= 'Z') || (drive >= 'a' && drive <= 'z')
  letter && (path[2] == '/' || path[2] == '\\')
}

///|
/// Whether a string looks like a file path worth making clickable: a single
/// whitespace-free token, not a URL, whose final component ends in a known
/// source-file extension. Both `src/main.mbt` and a bare `main.mbt` qualify.
/// Pure shape only — the host decides at open time whether the file exists, so
/// a false positive just fails to open rather than misleading the eye much.
fn is_file_path(text : String) -> Bool {
  let s = text.trim().to_owned()
  guard !s.is_empty() else { return false }
  guard !s.contains_any(chars=" \t\r\n") else { return false }
  // URLs (`https://…`, `mailto:…`) and bare fragments are not local files.
  guard !s.contains("://") && !s.has_prefix("#") && !s.has_prefix("mailto:") else {
    return false
  }
  // A trailing separator marks a directory, not a file.
  guard !s.has_suffix("/") else { return false }
  // Location suffixes are shape metadata, not part of the extension. Keep the
  // original `s` for the click: the host must first check whether that literal
  // positioned filename exists before interpreting the suffix.
  let path = FileReference(s).path()
  let base = match path.rev_split_once("/") {
    Some((_, base)) => base.to_owned()
    None => path
  }
  guard file_extension(base) is Some(ext) else { return false }
  // A `/` makes "this is a path" unambiguous, so any real extension counts
  // (`.pptx`, `.pdf`, …). A bare token needs a recognized type to avoid
  // lighting up prose like `self.value` or `obj.method`.
  path.contains("/") || is_known_extension(ext)
}

///|
/// The extension of `name` — the suffix after its last dot, with a non-empty
/// stem (so dotfiles like `.gitignore` do not count) and a plausible length.
/// `None` when there is no such suffix.
fn file_extension(name : String) -> String? {
  guard name.rev_split_once(".") is Some((stem, ext)) else { return None }
  guard !stem.is_empty() else { return None }
  let ext = ext.to_owned()
  guard ext.length() >= 1 && ext.length() <= 8 else { return None }
  Some(ext)
}

///|
/// Whether `ext` is a recognized source, config, document, or media file type.
/// Only consulted for bare filenames (no directory component); slash-bearing
/// paths accept any extension.
fn is_known_extension(ext : String) -> Bool {
  match ext {
    "mbt"
    | "mbti"
    | "c"
    | "h"
    | "cpp"
    | "cc"
    | "hpp"
    | "js"
    | "mjs"
    | "cjs"
    | "ts"
    | "tsx"
    | "jsx"
    | "json"
    | "md"
    | "markdown"
    | "typ"
    | "toml"
    | "yaml"
    | "yml"
    | "lock"
    | "mod"
    | "pkg"
    | "rs"
    | "py"
    | "go"
    | "sh"
    | "css"
    | "scss"
    | "html"
    | "htm"
    | "txt"
    | "sql"
    | "wasm"
    | "xml"
    | "ini"
    | "cfg"
    | "conf"
    | "java"
    | "kt"
    | "rb"
    | "php"
    | "swift"
    | "cs"
    | "lua"
    | "pdf"
    | "png"
    | "jpg"
    | "jpeg"
    | "gif"
    | "svg"
    | "webp"
    | "csv"
    | "tsv"
    | "xlsx"
    | "xls"
    | "docx"
    | "doc"
    | "pptx"
    | "ppt"
    | "zip" => true
    _ => false
  }
}

///|
fn plain_text(inline : @cmark.Inline) -> String {
  inline
  .to_plain_text(break_on_soft=false)
  .iter()
  .map(line => line.iter().join(""))
  .join("\n")
}

///|
fn tights_text(tights : @cmark.Seq[@cmark.Tight]) -> String {
  tights.iter().map(tight => tight.to_string()).join("\n")
}

// Regression test for the streaming freeze: cmark can panic on some
// streaming-truncated inputs (observed: "Index out of bounds" in
// Parser::add_open_blocks while this answer streamed in). markdown_nodes
// must contain the panic and fall back to plain text, because view re-parses
// the accumulated text on every delta — one escaping panic freezes the
// transcript permanently.
