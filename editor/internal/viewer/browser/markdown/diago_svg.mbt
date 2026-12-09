///|
pub fn render_diago_diagram_svg(source : String) -> String? {
  guard @rdom.document().get_document_element() is Some(root) else {
    return None
  }
  let css = @rdom.window().get_computed_style(root)
  fn font_stack(property : String, fallback : String) -> String {
    let stack = css.get_property_value(property).trim()
    if stack.is_empty() {
      fallback
    } else {
      stack.to_owned()
    }
  }
  Some(
    @diago_browser.compile_svg_from_css(
      source,
      sans=font_stack("--font-family-sans", "system-ui, sans-serif"),
      mono=font_stack("--font-family-mono", "monospace"),
    ),
  ) catch {
    _ => None
  }
}
