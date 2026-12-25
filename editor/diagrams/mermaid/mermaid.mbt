///|
/// Draws Mermaid `source` as SVG in Mermaid's `theme`, or returns JavaScript
/// `null` for source it rejects. The SVG's styles are scoped under `#id`, so
/// callers pass an id no other element in the document has.
///
/// `secure` keeps a diagram's own frontmatter and directives from changing the
/// security level or the host's theme.
#export_name("render_mermaid")
pub fn render_mermaid(
  source : String,
  theme : String,
  id : String,
) -> @nullable_string.NullableString {
  let config : Json = {
    "securityLevel": "strict",
    "theme": theme,
    "secure": [
      "secure", "securityLevel", "startOnLoad", "maxTextSize", "suppressErrorRendering",
      "maxEdges", "theme", "darkMode", "themeVariables", "themeCSS",
    ],
  }
  let svg = Some(@mermaid_mbt.render(source, id~, config~)) catch { _ => None }
  @nullable_string.from_option(svg)
}
