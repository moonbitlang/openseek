///|
let macos_pdf_fonts : ReadOnlyArray[(String, String, Int32)] = [
  ("HiraginoSansGB-W3", "Hiragino Sans GB.ttc", 0),
  ("HiraginoSansGB-W6", "Hiragino Sans GB.ttc", 2),
  ("STHeitiSC-Medium", "STHeiti Medium.ttc", 1),
  ("STHeitiSC-Light", "STHeiti Light.ttc", 1),
  ("STSongti-SC-Regular", "Supplemental/Songti.ttc", 6),
  ("STSongti-SC-Bold", "Supplemental/Songti.ttc", 1),
  ("STSongti-SC-Light", "Supplemental/Songti.ttc", 3),
  ("HelveticaNeue", "HelveticaNeue.ttc", 0),
  ("HelveticaNeue-Medium", "HelveticaNeue.ttc", 10),
  ("HelveticaNeue-Bold", "HelveticaNeue.ttc", 1),
  ("HelveticaNeue-Light", "HelveticaNeue.ttc", 7),
  ("HelveticaNeue-Italic", "HelveticaNeue.ttc", 2),
  ("HelveticaNeue-BoldItalic", "HelveticaNeue.ttc", 3),
  ("Helvetica", "Helvetica.ttc", 0),
  ("Helvetica-Bold", "Helvetica.ttc", 1),
  ("Helvetica-Oblique", "Helvetica.ttc", 2),
  ("Helvetica-BoldOblique", "Helvetica.ttc", 3),
  ("ArialMT", "Supplemental/Arial.ttf", 0),
  ("Arial-BoldMT", "Supplemental/Arial Bold.ttf", 0),
  ("Arial-ItalicMT", "Supplemental/Arial Italic.ttf", 0),
  ("Arial-BoldItalicMT", "Supplemental/Arial Bold Italic.ttf", 0),
  ("Times-Roman", "Times.ttc", 0),
  ("Times-Bold", "Times.ttc", 1),
  ("Times-Italic", "Times.ttc", 2),
  ("Times-BoldItalic", "Times.ttc", 3),
  ("TimesNewRomanPSMT", "Supplemental/Times New Roman.ttf", 0),
  ("TimesNewRomanPS-BoldMT", "Supplemental/Times New Roman Bold.ttf", 0),
  ("TimesNewRomanPS-ItalicMT", "Supplemental/Times New Roman Italic.ttf", 0),
  (
    "TimesNewRomanPS-BoldItalicMT", "Supplemental/Times New Roman Bold Italic.ttf",
    0,
  ),
  ("Georgia", "Supplemental/Georgia.ttf", 0),
  ("Georgia-Bold", "Supplemental/Georgia Bold.ttf", 0),
  ("Georgia-Italic", "Supplemental/Georgia Italic.ttf", 0),
  ("Georgia-BoldItalic", "Supplemental/Georgia Bold Italic.ttf", 0),
  ("Menlo-Regular", "Menlo.ttc", 0),
  ("Menlo-Bold", "Menlo.ttc", 1),
  ("Menlo-Italic", "Menlo.ttc", 2),
  ("Menlo-BoldItalic", "Menlo.ttc", 3),
  ("CourierNewPSMT", "Supplemental/Courier New.ttf", 0),
  ("CourierNewPS-BoldMT", "Supplemental/Courier New Bold.ttf", 0),
  ("CourierNewPS-ItalicMT", "Supplemental/Courier New Italic.ttf", 0),
  ("CourierNewPS-BoldItalicMT", "Supplemental/Courier New Bold Italic.ttf", 0),
  ("Courier", "Courier.ttc", 0),
  ("Courier-Bold", "Courier.ttc", 1),
  ("Courier-Oblique", "Courier.ttc", 2),
  ("Courier-BoldOblique", "Courier.ttc", 3),
  ("ArialUnicodeMS", "Supplemental/Arial Unicode.ttf", 0),
]

///|
let linux_pdf_fonts : ReadOnlyArray[(String, String, Int32)] = [
  ("LiberationSans", "truetype/liberation/LiberationSans-Regular.ttf", 0),
  ("LiberationSans-Bold", "truetype/liberation/LiberationSans-Bold.ttf", 0),
  ("LiberationSans-Italic", "truetype/liberation/LiberationSans-Italic.ttf", 0),
  (
    "LiberationSans-BoldItalic", "truetype/liberation/LiberationSans-BoldItalic.ttf",
    0,
  ),
  ("LiberationSerif", "truetype/liberation/LiberationSerif-Regular.ttf", 0),
  ("LiberationSerif-Bold", "truetype/liberation/LiberationSerif-Bold.ttf", 0),
  (
    "LiberationSerif-Italic", "truetype/liberation/LiberationSerif-Italic.ttf", 0,
  ),
  (
    "LiberationSerif-BoldItalic", "truetype/liberation/LiberationSerif-BoldItalic.ttf",
    0,
  ),
  ("LiberationMono", "truetype/liberation/LiberationMono-Regular.ttf", 0),
  ("LiberationMono-Bold", "truetype/liberation/LiberationMono-Bold.ttf", 0),
  ("LiberationMono-Italic", "truetype/liberation/LiberationMono-Italic.ttf", 0),
  (
    "LiberationMono-BoldItalic", "truetype/liberation/LiberationMono-BoldItalic.ttf",
    0,
  ),
  ("DejaVuSans", "truetype/dejavu/DejaVuSans.ttf", 0),
  ("DejaVuSans-Bold", "truetype/dejavu/DejaVuSans-Bold.ttf", 0),
  ("DejaVuSerif", "truetype/dejavu/DejaVuSerif.ttf", 0),
  ("DejaVuSerif-Bold", "truetype/dejavu/DejaVuSerif-Bold.ttf", 0),
  ("DejaVuSansMono", "truetype/dejavu/DejaVuSansMono.ttf", 0),
  ("DejaVuSansMono-Bold", "truetype/dejavu/DejaVuSansMono-Bold.ttf", 0),
  ("NotoSansCJKsc-Regular", "opentype/noto/NotoSansCJK-Regular.ttc", 2),
  ("NotoSansCJKsc-Bold", "opentype/noto/NotoSansCJK-Bold.ttc", 2),
  ("NotoSerifCJKsc-Regular", "opentype/noto/NotoSerifCJK-Regular.ttc", 2),
  ("NotoSerifCJKsc-Bold", "opentype/noto/NotoSerifCJK-Bold.ttc", 2),
]

///|
let windows_pdf_fonts : ReadOnlyArray[(String, String, Int32)] = [
  ("ArialMT", "arial.ttf", 0),
  ("Arial-BoldMT", "arialbd.ttf", 0),
  ("Arial-ItalicMT", "ariali.ttf", 0),
  ("Arial-BoldItalicMT", "arialbi.ttf", 0),
  ("Calibri", "calibri.ttf", 0),
  ("Calibri-Bold", "calibrib.ttf", 0),
  ("Calibri-Italic", "calibrii.ttf", 0),
  ("Calibri-BoldItalic", "calibriz.ttf", 0),
  ("TimesNewRomanPSMT", "times.ttf", 0),
  ("TimesNewRomanPS-BoldMT", "timesbd.ttf", 0),
  ("TimesNewRomanPS-ItalicMT", "timesi.ttf", 0),
  ("TimesNewRomanPS-BoldItalicMT", "timesbi.ttf", 0),
  ("Georgia", "georgia.ttf", 0),
  ("Georgia-Bold", "georgiab.ttf", 0),
  ("Georgia-Italic", "georgiai.ttf", 0),
  ("Georgia-BoldItalic", "georgiaz.ttf", 0),
  ("Consolas", "consola.ttf", 0),
  ("Consolas-Bold", "consolab.ttf", 0),
  ("Consolas-Italic", "consolai.ttf", 0),
  ("Consolas-BoldItalic", "consolaz.ttf", 0),
  ("CourierNewPSMT", "cour.ttf", 0),
  ("CourierNewPS-BoldMT", "courbd.ttf", 0),
  ("CourierNewPS-ItalicMT", "couri.ttf", 0),
  ("CourierNewPS-BoldItalicMT", "courbi.ttf", 0),
  ("MicrosoftYaHei", "msyh.ttc", 0),
  ("MicrosoftYaHei-Bold", "msyhbd.ttc", 0),
  ("DengXian", "Deng.ttf", 0),
  ("DengXian-Bold", "Dengb.ttf", 0),
  ("SimSun", "simsun.ttc", 0),
  ("SimHei", "simhei.ttf", 0),
]

///|
// A collection can contain several faces. Read its bytes just once and let
// pdflite choose the face that matches the source style and covers the glyph.
let pdf_font_files : Map[String, Bytes] = Map([])

///|
async fn resolve_pdf_fonts(
  candidates : ArrayView[(String, String, Int32)],
  profile : @textedit.PdfFontStyleProfile,
  codepoint : Int32,
  packaged~ : Bool = false,
) -> @textedit.FallbackFontData? {
  let faces : Array[@textedit.FallbackFontData] = []
  let loaded : Map[String, Bytes] = Map([])
  for (basefont_name, path, face_index) in candidates {
    let bytes = match (pdf_font_files.get(path), loaded.get(path)) {
      (Some(bytes), _) | (_, Some(bytes)) => bytes
      _ => {
        let bytes = @fs.read_binary(path) catch { _ => continue }
        loaded[path] = bytes
        bytes
      }
    }
    faces.push({ basefont_name, bytes, face_index, })
  }
  let font = @textedit.FontResolver::from_fonts(faces).resolve(
    profile, codepoint,
  )
  // Keep small packaged faces warm. A missing glyph must not pin every
  // system font probed on its way to a refusal.
  if font is Some(_) || packaged {
    for path, bytes in loaded {
      pdf_font_files[path] = bytes
    }
  }
  font
}

///|
#derive(Eq)
priv struct PdfFontConfig {
  bundled_fonts_dir : String?
  allow_system_fonts : Bool
}

///|
async fn PdfFontConfig::find(
  self : PdfFontConfig,
  profile : @textedit.PdfFontStyleProfile,
  codepoint : Int32,
) -> @textedit.FallbackFontData? {
  let exact = []
  let other : Map[String, Array[(String, String, Int32)]] = Map([])
  if self.allow_system_fonts {
    let (dir, candidates) = match @async.platform {
      MacOS => ("/System/Library/Fonts", macos_pdf_fonts)
      Windows => ("C:/Windows/Fonts", windows_pdf_fonts)
      _ => ("/usr/share/fonts", linux_pdf_fonts)
    }
    for (name, file, index) in candidates {
      let candidate = (name, "\{dir}/\{file}", index)
      if profile.basefont == name || profile.basefont.has_suffix("+" + name) {
        exact.push(candidate)
      } else {
        let family = name[:name.find("-").unwrap_or(name.length())].to_owned()
        other.get_or_init(family, () => []).push(candidate)
      }
    }
    if resolve_pdf_fonts(exact, profile, codepoint) is Some(font) {
      return Some(font)
    }
  }
  // The packaged directory is populated from OfficeFontFiles at build time.
  if self.bundled_fonts_dir is Some(dir) {
    let files = @fs.readdir(dir, sort=true) catch { _ => [] }
    let packaged = [
      for file in files if file.has_suffix(".ttf") => {
        (file[:file.length() - 4].to_owned(), "\{dir}/\{file}", 0)
      }
    ]
    if resolve_pdf_fonts(packaged, profile, codepoint, packaged=true)
      is Some(font) {
      return Some(font)
    }
  }
  for _, group in other {
    if resolve_pdf_fonts(group, profile, codepoint) is Some(font) {
      return Some(font)
    }
  }
  None
}
