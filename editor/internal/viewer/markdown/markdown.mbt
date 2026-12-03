///|
/// A cmark-independent fenced or indented code block passed to a synchronous
/// renderer override. `language_id` is the first fenced-info token exactly as
/// parsed by cmark; an unlabelled or indented block has no language id.
#derive(Eq, Debug)
pub struct MarkdownCodeBlock {
  block_index : Int32
  /// Present only for a parse rendered with source mapping enabled.
  node_id : Int32?
  priv code : String
  language_id : String?
  priv full_info_string : String?
  priv info_remainder : String?
  block_source_range : @common.OffsetRange
  code_lines : Array[MarkdownCodeLine]
}

///|
/// Builds a code-block projection value without exposing mutable record fields
/// across package boundaries.
pub fn MarkdownCodeBlock::MarkdownCodeBlock(
  block_index : Int32,
  code : String,
  language_id : String?,
  full_info_string : String?,
  info_remainder : String?,
  block_source_range : @common.OffsetRange,
  code_lines : Array[MarkdownCodeLine],
  node_id? : Int32,
) -> MarkdownCodeBlock {
  {
    block_index,
    node_id,
    code,
    language_id,
    full_info_string,
    info_remainder,
    block_source_range,
    code_lines,
  }
}

///|
/// Safe HTML and the render fact browser consumers need for layout/class
/// decisions.
#derive(Eq, Debug)
pub struct MarkdownRenderFact {
  html : String
  has_code_block : Bool
  projection : MarkdownDocumentProjection
}

///|
/// Converts Markdown with cmark's safe HTML renderer. A code-block override is
/// synchronous and receives both the MoonBit-owned block value and the active
/// language id supplied by the caller. Conversion failures never expose raw
/// input as HTML: they produce one escaped plaintext paragraph.
/// `render_math` receives delimiter-free TeX and its display mode. Without it,
/// formulas remain escaped source. `source_mapping` writes original-snapshot
/// source ranges on block elements.
/// Parse-local IDs stay inside parsing and renderer dispatch. A custom renderer
/// may set `code_block_renderer_owns_source_root=true` only when it writes the
/// block's source attributes onto its own root; other HTML receives a wrapper.
pub fn render_markdown(
  markdown : String,
  language_id? : String,
  source_mapping~ : Bool = false,
  code_block_renderer_owns_source_root~ : Bool = false,
  code_block_renderer? : (MarkdownCodeBlock, String?) -> String,
  render_math? : (String, Bool) -> String,
  render_uml_svg? : (String) -> String?,
) -> MarkdownRenderFact {
  let saw_code_block = Ref(false)
  let parser_input = markdown_cmark_input(markdown)
  let doc = @cmark.Doc::from_string(
    parser_input,
    strict=false,
    math_delimiters=Both,
    layout=true,
    locs=true,
  )
  let (projection, code_blocks_by_id) = markdown_document_projection(
    doc,
    source_mapping~,
  )
  let node_attributes : @cmark_html.NodeAttributesFn? = if source_mapping {
    Some(fn(meta, _) {
      match markdown_offset_range(meta.loc) {
        Some(range) => markdown_source_attribute_pairs(range)
        None => []
      }
    })
  } else {
    None
  }
  let renderer = @cmark_html.renderer(safe=true, node_attributes?)
  let overrides = @cmark_renderer.Renderer::new(
    inline=(ctx, inline) => {
      guard inline is ExtMathSpan({ v, .. }) && render_math is Some(render) else {
        return false
      }
      ctx.string(render(v.tex(), v.display))
      true
    },
    block=(ctx, block) => {
      match block {
        CodeBlock(node) => {
          saw_code_block.val = true
          guard code_blocks_by_id.get(node.meta.id) is Some(code_block) else {
            return false
          }
          if render_diagram_code_block(code_block, render_uml_svg) is Some(html) {
            ctx.string(html)
            true
          } else if code_block_renderer is Some(render) {
            let html = render(code_block, language_id)
            let source_range = {
              guard !source_mapping || code_block_renderer_owns_source_root else {
                Some(code_block.block_source_range)
              }
              None
            }
            markdown_write_source_block(ctx, source_range, () => {
              ctx.string(html)
            })
            true
          } else {
            false
          }
        }
        ExtMathBlock(node) => {
          let source_range = {
            guard source_mapping else { None }
            markdown_offset_range(node.meta.loc)
          }
          markdown_write_source_block(ctx, source_range, () => {
            if render_math is Some(render) {
              let tex = node.v.code.iter().map(line => line.v).join("\n")
              ctx.string(render(tex, true))
            } else {
              let _ = (renderer.block)(ctx, block)
            }
          })
          true
        }
        _ => false
      }
    },
  )
  markdown_conversion_result(markdown, saw_code_block, projection, () => {
    renderer.compose(overrides).doc_to_string(doc)
  })
}

///|
/// cmark 0.4.4's inline cleaner advances two code units for an isolated low
/// surrogate and can slice through an invalid boundary. Replace only isolated
/// surrogate units with one U+FFFD before parsing. The transformation is
/// length-preserving, leaves valid pairs untouched, and therefore keeps every
/// cmark location in the original snapshot's UTF-16 coordinate space.
fn markdown_cmark_input(markdown : String) -> String {
  let mut i = 0
  let mut needs_cleaning = false
  while i < markdown.length() {
    let unit = markdown[i].to_int()
    if @common.is_high_surrogate(unit) {
      if i + 1 < markdown.length() &&
        @common.is_low_surrogate(markdown[i + 1].to_int()) {
        i += 2
      } else {
        needs_cleaning = true
        break
      }
    } else if @common.is_low_surrogate(unit) {
      needs_cleaning = true
      break
    } else {
      i += 1
    }
  }
  guard needs_cleaning else { return markdown }
  let cleaned = StringBuilder(capacity=markdown.length())
  i = 0
  while i < markdown.length() {
    let unit = markdown[i].to_int()
    if @common.is_high_surrogate(unit) &&
      i + 1 < markdown.length() &&
      @common.is_low_surrogate(markdown[i + 1].to_int()) {
      cleaned.write_char(Int32::unsafe_to_char(unit))
      cleaned.write_char(Int32::unsafe_to_char(markdown[i + 1].to_int()))
      i += 2
    } else if @common.is_high_surrogate(unit) || @common.is_low_surrogate(unit) {
      cleaned.write_char(Int32::unsafe_to_char(0xFFFD))
      i += 1
    } else {
      cleaned.write_char(Int32::unsafe_to_char(unit))
      i += 1
    }
  }
  cleaned.to_string()
}

///|
fn markdown_code_block_text(block : @cmark.CodeBlock) -> String {
  let lines : Array[String] = [ for line in block.code => line.v ]
  if lines.length() == 0 {
    ""
  } else {
    "\{lines.join("\n")}\n"
  }
}

///|
/// Kept as a narrow conversion seam so the otherwise exceptional fallback is
/// directly reproducible in the multi-target focused suite.
fn markdown_conversion_result(
  markdown : String,
  saw_code_block : Ref[Bool],
  projection : MarkdownDocumentProjection,
  convert : () -> String raise,
) -> MarkdownRenderFact {
  let html = convert() catch {
    _ =>
      return {
        html: "<p>\{@common.escape_html(markdown)}</p>\n",
        has_code_block: false,
        projection: empty_markdown_document_projection(),
      }
  }
  { html, has_code_block: saw_code_block.val, projection, }
}

///|
pub extend MarkdownCodeBlock with Debug::{to_repr}

///|
pub extend MarkdownCodeBlock with Eq::{equal, not_equal}

///|
pub extend MarkdownRenderFact with Debug::{to_repr}

///|
pub extend MarkdownRenderFact with Eq::{equal, not_equal}
