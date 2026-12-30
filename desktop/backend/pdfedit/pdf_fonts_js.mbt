///|
extern "js" fn load_face(name : String) -> @js_async.Promise[Bytes] =
  #| async name => {
  #|   const response = await fetch("fonts/" + name + ".ttf");
  #|   if (!response.ok) throw new Error("Cannot load PDF font");
  #|   return new Uint8Array(await response.arrayBuffer());
  #| }

///|
// Worker assets are relative to its versioned script URL. Fetch a face only
// when the source PDF does not already supply the requested glyph.
let faces : Map[String, Bytes] = Map([])

///|
async fn PdfFontConfig::find(
  _self : PdfFontConfig,
  style : @textedit.PdfFontStyleProfile,
  cp : Int32,
) -> Result[@textedit.FallbackFontData?, String] {
  let family = if style.is_monospace {
    "LiberationMono"
  } else if style.is_serif {
    "LiberationSerif"
  } else if style.basefont.contains("Calibri") {
    "Carlito"
  } else {
    "LiberationSans"
  }
  let variant = match (style.is_bold, style.is_italic) {
    (true, true) => "BoldItalic"
    (true, false) => "Bold"
    (false, true) => "Italic"
    _ => "Regular"
  }
  let latin = family + "-" + variant
  let cjk = "NotoSansSC-Regular"
  let names = if cp >= 0x2E80 && cp <= 0xFFFF {
    [cjk, latin]
  } else {
    [latin, cjk]
  }
  let mut failed = None
  for name in names {
    let bytes = match faces.get(name) {
      Some(data) => data
      None => {
        let data = load_face(name).wait() catch {
          _ => {
            failed = Some(name)
            continue
          }
        }
        faces[name] = data
        data
      }
    }
    if @pdf.pdf_sfnt_has_glyph(bytes, cp, face_index=0) {
      return Ok(Some({ basefont_name: name, bytes, face_index: 0, }))
    }
  }
  match failed {
    Some(name) =>
      Err(
        "Could not download PDF font \{name}. Check your connection and try again.",
      )
    None => Ok(None)
  }
}
