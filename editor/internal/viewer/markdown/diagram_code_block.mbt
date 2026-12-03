///|
/// Renders package-owned exact lowercase diagram fences before any caller
/// override. `d2`/`diago` use Diago, while `uml`/`plantuml` use the UML
/// renderer. Unknown, unlabelled, and failed diagram blocks keep the existing
/// fallback.
///
/// ```d2
/// direction: right
///
/// fence: fenced block
/// language: supported diagram fence?
/// compile: matching compiler to SVG
/// wrapper: diagram wrapper
/// fallback: ordinary code HTML
///
/// fence -> language
/// language -> compile: yes
/// language -> fallback: no
/// compile -> wrapper: success
/// compile -> fallback: failure
/// ```
fn render_diagram_code_block(
  code_block : MarkdownCodeBlock,
  render_uml_svg : ((String) -> String?)?,
) -> String? {
  match code_block.language_id {
    Some("diago") | Some("d2") =>
      render_diago_svg(code_block.code).map(svg => {
        wrap_diagram_svg("diago", svg, code_block)
      })
    Some("uml") | Some("plantuml") if render_uml_svg is Some(render) =>
      render(code_block.code).map(svg => {
        wrap_diagram_svg("uml", svg, code_block)
      })
    _ => None
  }
}

///|
/// Compile a D2/Diago body for Markdown documents or standalone consumers.
/// Failed compilation leaves the consumer responsible for its source fallback.
pub fn render_diago_svg(source : String) -> String? {
  let svg = @diago.compile(
    source,
    options=@diago.CompileOptions::new().with_output_mode(Svg),
  ) catch {
    _ => return None
  }
  Some(svg)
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
