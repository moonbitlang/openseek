///|
/// Diago expects bare family names. Keep quoted names intact while walking
/// the host's CSS list, and check readiness for this diagram before measuring.
fn ready_font_families(
  stack : String,
  source : String,
  styles : ReadOnlyArray[String],
  fallback : Array[String],
) -> Array[String] {
  let font_set : @js.Value = @js.Value::cast_from(@rdom.document()).get_with_string(
    "fonts",
  )
  // Let CSSOM resolve CSS escapes and whitespace, and serialize quoted
  // names consistently before converting the list to Diago's bare names.
  let style = @rdom.document()
    .create_element("span")
    .to_html_element()
    .unwrap()
    .get_style()
  style.set_property("font-family", stack)
  let families : Array[String] = []
  for rest = style.get_property_value("font-family")[:]; !rest.is_empty(); {
    let (family, tail) = lexmatch rest {
      (re"^\"(?:\\.|[^\"\\])*\"" as token, after~) => (token, after)
      (re"^[^,]+" as token, after~) => (token, after)
      _ => break
    }
    if styles.every(style => {
        font_set.apply_with_string("check", ["\{style} 16px \{family}", source])
      }) {
      let name = match family {
        ['"', .. name, '"'] =>
          name
          .to_owned()
          .replace_all(old="\\\"", new="\"")
          .replace_all(old="\\\\", new="\\")
        _ => family.to_owned()
      }
      families.push(name)
    }
    guard tail.trim_start().strip_prefix(",") is Some(next) else { break }
    continue next.trim_start()
  }
  if families.is_empty() {
    fallback
  } else {
    families
  }
}

///|
pub fn render_diago_diagram_svg(source : String) -> String? {
  let document = @rdom.document()
  guard document.get_document_element() is Some(root) else { return None }
  let css = @rdom.window().get_computed_style(root)
  let sans = ready_font_families(
    css.get_property_value("--font-family-sans"),
    source,
    ["normal", "bold", "600", "italic"],
    ["system-ui", "sans-serif"],
  )
  let mono = ready_font_families(
    css.get_property_value("--font-family-mono"),
    source,
    ["normal", "bold", "italic"],
    ["monospace"],
  )
  try {
    let measurer = @diago_canvas.measurer_for_families(sans~, mono~)
    let svg = @diago_svg.compile_svg(source, measurer=Some(measurer), fonts=face => {
      match face {
        MonoRegular | MonoBold | MonoItalic => Some(CssFamily(mono))
        _ => Some(CssFamily(sans))
      }
    })
    Some(svg)
  } catch {
    _ => None
  }
}
