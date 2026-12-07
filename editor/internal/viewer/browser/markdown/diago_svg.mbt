///|
let diago_web_fonts : Ref[ReadOnlyArray[String]] = Ref([])

///|
let diago_mono_fonts : Ref[ReadOnlyArray[String]] = Ref([])

///|
/// The host supplies bare family names in preference order. System families
/// remain available when a web font has not loaded for this diagram's text.
pub fn set_diago_fonts(
  sans_web_fonts~ : ReadOnlyArray[String],
  monospace_fonts~ : ReadOnlyArray[String],
) -> Unit {
  diago_web_fonts.val = sans_web_fonts
  diago_mono_fonts.val = monospace_fonts
}

///|
fn css_family_name(family : String) -> String {
  let css : @js.Value = @js.globalThis.get_with_string("CSS")
  css.apply_with_string("escape", [family])
}

///|
fn ready_diago_sans_fonts(source : String) -> Array[String] {
  let font_set : @js.Value = @js.Value::cast_from(@rdom.document()).get_with_string(
    "fonts",
  )
  let families : Array[String] = []
  for name in diago_web_fonts.val {
    let family = css_family_name(name)
    if ["normal", "bold", "600", "italic"].every(style => {
        font_set.apply_with_string("check", ["\{style} 16px \{family}", source])
      }) {
      families.push(name)
    }
  }
  [..families, "system-ui", "sans-serif"]
}

///|
pub fn render_diago_diagram_svg(source : String) -> String? {
  let sans = ready_diago_sans_fonts(source)
  let mono = [..diago_mono_fonts.val, "monospace"]
  let sans_css = sans.map(css_family_name).join(", ")
  let mono_css = mono.map(css_family_name).join(", ")
  let measurer = @diago_canvas.measurer(fn(face, size) {
    match face {
      SansRegular => "\{size}px \{sans_css}"
      SansBold => "bold \{size}px \{sans_css}"
      SansSemibold => "600 \{size}px \{sans_css}"
      SansItalic => "italic \{size}px \{sans_css}"
      MonoRegular => "\{size}px \{mono_css}"
      MonoBold => "bold \{size}px \{mono_css}"
      MonoItalic => "italic \{size}px \{mono_css}"
    }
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
    fonts=face => {
      match face {
        MonoRegular | MonoBold | MonoItalic => Some(CssFamily(mono))
        _ => Some(CssFamily(sans))
      }
    },
  ) catch {
    _ => return None
  }
  Some(svg)
}
