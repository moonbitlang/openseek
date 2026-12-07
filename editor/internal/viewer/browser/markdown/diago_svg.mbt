///|
/// Both hosts define comma-separated font stacks with plain CSS family names.
/// Keep only ready faces so a subsequent web-font load cannot move the text
/// outside the bounds measured for this synchronous diagram.
extern "js" fn diago_font_families(
  source : String,
  mono : Bool,
) -> FixedArray[String] =
  #| (source, mono) => {
  #|   const style = getComputedStyle(document.documentElement);
  #|   const stack = mono
  #|     ? style.getPropertyValue("--font-family-mono") || style.getPropertyValue("--editor-font-family") || "monospace"
  #|     : style.getPropertyValue("--font-family-sans") || style.getPropertyValue("--ui-font-family") || "system-ui, sans-serif";
  #|   return stack.split(",").map(name => name.trim())
  #|     .filter(name => ["", "bold ", "600 ", "italic "].every(role =>
  #|       document.fonts.check(role + "16px " + name, source)))
  #|     .map(name => name.replace(/^(['"])(.*)\1$/, "$2"));
  #| }

///|
pub fn render_diago_diagram_svg(source : String) -> String? {
  let sans = [..diago_font_families(source, false)]
  let mono = [..diago_font_families(source, true)]
  fn families(face : @diago_fonts.Face) -> Array[String] {
    match face {
      MonoRegular | MonoBold | MonoItalic => mono
      _ => sans
    }
  }
  let measurer = @diago_canvas.measurer(fn(face, size) {
    let style = match face {
      SansBold | MonoBold => "bold "
      SansSemibold => "600 "
      SansItalic | MonoItalic => "italic "
      _ => ""
    }
    "\{style}\{size}px \{families(face).join(", ")}"
  })
  let diagram = @diago.compile_diagram(
    source,
    options=@diago.CompileOptions::new().with_measurer(Some(measurer)),
  ) catch {
    _ => return None
  }
  if diagram.shapes.is_empty() {
    return Some("")
  }
  // The core renderer takes resolved options separately from the diagram.
  let c = diagram.config.unwrap_or(@diago_diagram.Config::new())
  let theme = @diago_svg.SvgConfig::with_theme(c.theme_id.unwrap_or(0))
  let padding = c.pad.unwrap_or(theme.padding)
  // Identical sources can be mounted before and after web fonts finish loading.
  let salt = "\{c.salt.unwrap_or("")}|\{sans.join(",")}|\{mono.join(",")}"
  let config = theme
    .with_padding(padding)
    .with_render_options(
      c.dark_theme_id,
      c.theme_overrides,
      c.dark_theme_overrides,
      c.center.unwrap_or(false),
      c.sketch.unwrap_or(false),
      c.scale,
      c.no_xml_tag.unwrap_or(false),
      Some(salt),
      c.omit_version.unwrap_or(false),
    )
  let svg = @diago_svg.render(
    diagram.with_render_hash_config(
      config.theme_id,
      config.dark_theme_id,
      config.sketch,
    ),
    config.with_measurer(Some(measurer)),
    fonts=face => Some(CssFamily(families(face))),
  ) catch {
    _ => return None
  }
  Some(svg)
}
