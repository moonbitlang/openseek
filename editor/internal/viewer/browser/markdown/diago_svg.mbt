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
fn ready_diago_sans_fonts(source : String) -> Array[String] {
  let font_set : @js.Value = @js.Value::cast_from(@rdom.document()).get_with_string(
    "fonts",
  )
  let css : @js.Value = @js.globalThis.get_with_string("CSS")
  let families : Array[String] = []
  for name in diago_web_fonts.val {
    let family : String = css.apply_with_string("escape", [name])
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
