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
  try {
    let diagram = @diago.compile_diagram(
      source,
      options=@diago.CompileOptions::new().with_measurer(Some(measurer)),
    )
    // Identical sources can be mounted before and after web fonts finish loading.
    let source_salt = diagram.config.bind(c => c.salt).unwrap_or("")
    let config = @diago_pipeline.resolve_svg_config(
      diagram.config,
      salt=Some("\{source_salt}|\{sans.join(",")}|\{mono.join(",")}"),
      measurer=Some(measurer),
    )
    Some(
      @diago_pipeline.render_svg(diagram, config, fonts=face => {
        match face {
          MonoRegular | MonoBold | MonoItalic => Some(CssFamily(mono))
          _ => Some(CssFamily(sans))
        }
      }),
    )
  } catch {
    _ => None
  }
}
