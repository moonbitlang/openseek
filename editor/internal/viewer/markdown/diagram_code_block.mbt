///|
/// Renders package-owned exact lowercase diagram fences before any caller
/// override. `d2`/`diago` use `render_diago_svg`, while `uml`/`plantuml` use
/// `render_uml_svg`. When `defer_diagrams` is true and no synchronous renderer
/// was supplied, the fence is wrapped as an escaped-source fallback so a
/// browser host can compile it after loading its diagram module.
fn render_diagram_code_block(
  code_block : MarkdownCodeBlock,
  render_diago_svg : ((String) -> String?)?,
  render_uml_svg : ((String) -> String?)?,
  defer_diagrams~ : Bool,
) -> String? {
  match code_block.language_id {
    Some("diago" | "d2" as language) =>
      match render_diago_svg {
        Some(render) =>
          render(code_block.code).map(svg => {
            wrap_diagram_svg("diago", svg, code_block)
          })
        None if defer_diagrams =>
          Some(wrap_diagram_fallback("diago", language, code_block))
        None => None
      }
    Some("uml" | "plantuml" as language) =>
      match render_uml_svg {
        Some(render) =>
          render(code_block.code).map(svg => {
            wrap_diagram_svg("uml", svg, code_block)
          })
        None if defer_diagrams =>
          Some(wrap_diagram_fallback("uml", language, code_block))
        None => None
      }
    _ => None
  }
}

///|
fn wrap_diagram_svg(
  language_id : String,
  svg : String,
  code_block : MarkdownCodeBlock,
) -> String {
  let source_attribute = match code_block.node_id {
    Some(_) => markdown_source_attributes(code_block.block_source_range)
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
  code_block : MarkdownCodeBlock,
) -> String {
  let source_attribute = match code_block.node_id {
    Some(_) => markdown_source_attributes(code_block.block_source_range)
    None => ""
  }
  (
    $|<div class="moonbit-viewer-markdown-diagram" data-diagram-language="\{language_id}" data-diagram-state="fallback"\{source_attribute}><pre><code class="language-\{fence_language}">\{@common.escape_html(code_block.code)}</code></pre></div>
    $|
  )
}
