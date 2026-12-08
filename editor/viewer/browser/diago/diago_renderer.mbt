///|
/// Browser D2 renderer with host-supplied font families in preference order.
struct DiagoRenderer {
  sans_web_fonts : ReadOnlyArray[String]
  monospace_fonts : ReadOnlyArray[String]
}

///|
pub fn DiagoRenderer::DiagoRenderer(
  sans_web_fonts~ : ReadOnlyArray[String] = [],
  monospace_fonts~ : ReadOnlyArray[String] = [],
) -> DiagoRenderer {
  { sans_web_fonts, monospace_fonts, }
}

///|
fn DiagoRenderer::ready_sans_fonts(
  self : DiagoRenderer,
  source : String,
) -> Array[String] {
  let font_set : @js.Value = @js.Value::cast_from(@rdom.document()).get_with_string(
    "fonts",
  )
  let css : @js.Value = @js.globalThis.get_with_string("CSS")
  let families : Array[String] = []
  for name in self.sans_web_fonts {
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
pub fn DiagoRenderer::render(self : DiagoRenderer, source : String) -> String? {
  let sans = self.ready_sans_fonts(source)
  let mono = [..self.monospace_fonts, "monospace"]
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
