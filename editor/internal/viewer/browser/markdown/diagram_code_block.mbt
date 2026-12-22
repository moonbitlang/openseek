///|
/// Renders exact lowercase diagram fences (`d2`/`diago`, `uml`/`plantuml`) for
/// browser Markdown hosts. When the matching renderer is synchronously ready in
/// `@diagrams`, it returns wrapped SVG immediately; when only configured for
/// lazy loading, it returns an escaped-source fallback that
/// `MarkdownDomLifetime::render_diagrams` replaces once loaded. Returns `None`
/// for non-diagram fences, unconfigured kinds, or declined compilations so the
/// caller's `code_block_renderer` can fall through to syntax highlighting or
/// cmark's default code block.
pub fn render_diagram_code_block(
  code_block : @markdown_core.MarkdownCodeBlock,
  fallback? : String,
) -> String? {
  let (kind, diagram_language, fence_language) : (
    @diagrams.DiagramKind,
    String,
    String,
  ) = match code_block.language_id {
    Some("diago" | "d2" as language) => (Diago, "diago", language)
    Some("uml" | "plantuml" as language) => (Uml, "uml", language)
    _ => return None
  }
  if @diagrams.try_get(kind) is Some(renderer) {
    renderer
    .render(code_block.code)
    .map(svg => wrap_diagram_svg(diagram_language, svg, code_block))
  } else if @diagrams.is_configured(kind) {
    Some(
      wrap_diagram_fallback(
        diagram_language,
        fence_language,
        code_block,
        fallback?,
      ),
    )
  } else {
    None
  }
}

///|
fn wrap_diagram_svg(
  language_id : String,
  svg : String,
  code_block : @markdown_core.MarkdownCodeBlock,
) -> String {
  let source_attribute = match code_block.node_id {
    Some(_) =>
      @markdown_core.markdown_source_attributes(code_block.block_source_range)
    None => ""
  }
  (
    $|<div class="moonbit-viewer-markdown-diagram" data-diagram-language="\{language_id}"\{source_attribute}>
    $|\{svg}
    $|</div>
    $|
  )
}

///|
fn wrap_diagram_fallback(
  language_id : String,
  fence_language : String,
  code_block : @markdown_core.MarkdownCodeBlock,
  fallback? : String,
) -> String {
  let source_attribute = match code_block.node_id {
    Some(_) =>
      @markdown_core.markdown_source_attributes(code_block.block_source_range)
    None => ""
  }
  let inner = fallback.unwrap_or_else(() => {
    "<pre><code class=\"language-\{fence_language}\">\{@base_common.escape_html(code_block.code)}</code></pre>"
  })
  (
    $|<div class="moonbit-viewer-markdown-diagram" data-diagram-language="\{language_id}" data-diagram-state="fallback"\{source_attribute}>\{inner}</div>
    $|
  )
}
