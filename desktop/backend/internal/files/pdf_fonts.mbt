///|
let macos_pdf_fonts : ReadOnlyArray[(String, String, Int32)] = [
  // macOS CJK Sans & Serif
  ("HiraginoSansGB-W3", "/System/Library/Fonts/Hiragino Sans GB.ttc", 0),
  ("HiraginoSansGB-W6", "/System/Library/Fonts/Hiragino Sans GB.ttc", 2),
  ("STHeitiSC-Medium", "/System/Library/Fonts/STHeiti Medium.ttc", 1),
  ("STHeitiSC-Light", "/System/Library/Fonts/STHeiti Light.ttc", 1),
  ("STSongti-SC-Regular", "/System/Library/Fonts/Supplemental/Songti.ttc", 6),
  ("STSongti-SC-Bold", "/System/Library/Fonts/Supplemental/Songti.ttc", 1),
  ("STSongti-SC-Light", "/System/Library/Fonts/Supplemental/Songti.ttc", 3),
  // macOS Latin Sans (`HelveticaNeue` precedes classic `Helvetica` for clean
  // modern Latin/digit companion typography across Light/Regular/Medium/Bold)
  ("HelveticaNeue", "/System/Library/Fonts/HelveticaNeue.ttc", 0),
  ("HelveticaNeue-Medium", "/System/Library/Fonts/HelveticaNeue.ttc", 10),
  ("HelveticaNeue-Bold", "/System/Library/Fonts/HelveticaNeue.ttc", 1),
  ("HelveticaNeue-Light", "/System/Library/Fonts/HelveticaNeue.ttc", 7),
  ("HelveticaNeue-Italic", "/System/Library/Fonts/HelveticaNeue.ttc", 2),
  ("HelveticaNeue-BoldItalic", "/System/Library/Fonts/HelveticaNeue.ttc", 3),
  ("Helvetica", "/System/Library/Fonts/Helvetica.ttc", 0),
  ("Helvetica-Bold", "/System/Library/Fonts/Helvetica.ttc", 1),
  ("Helvetica-Oblique", "/System/Library/Fonts/Helvetica.ttc", 2),
  ("Helvetica-BoldOblique", "/System/Library/Fonts/Helvetica.ttc", 3),
  ("ArialMT", "/System/Library/Fonts/Supplemental/Arial.ttf", 0),
  ("Arial-BoldMT", "/System/Library/Fonts/Supplemental/Arial Bold.ttf", 0),
  ("Arial-ItalicMT", "/System/Library/Fonts/Supplemental/Arial Italic.ttf", 0),
  (
    "Arial-BoldItalicMT", "/System/Library/Fonts/Supplemental/Arial Bold Italic.ttf",
    0,
  ),
  // macOS Latin Serif
  ("Times-Roman", "/System/Library/Fonts/Times.ttc", 0),
  ("Times-Bold", "/System/Library/Fonts/Times.ttc", 1),
  ("Times-Italic", "/System/Library/Fonts/Times.ttc", 2),
  ("Times-BoldItalic", "/System/Library/Fonts/Times.ttc", 3),
  (
    "TimesNewRomanPSMT", "/System/Library/Fonts/Supplemental/Times New Roman.ttf",
    0,
  ),
  (
    "TimesNewRomanPS-BoldMT", "/System/Library/Fonts/Supplemental/Times New Roman Bold.ttf",
    0,
  ),
  (
    "TimesNewRomanPS-ItalicMT", "/System/Library/Fonts/Supplemental/Times New Roman Italic.ttf",
    0,
  ),
  (
    "TimesNewRomanPS-BoldItalicMT", "/System/Library/Fonts/Supplemental/Times New Roman Bold Italic.ttf",
    0,
  ),
  ("Georgia", "/System/Library/Fonts/Supplemental/Georgia.ttf", 0),
  ("Georgia-Bold", "/System/Library/Fonts/Supplemental/Georgia Bold.ttf", 0),
  ("Georgia-Italic", "/System/Library/Fonts/Supplemental/Georgia Italic.ttf", 0),
  (
    "Georgia-BoldItalic", "/System/Library/Fonts/Supplemental/Georgia Bold Italic.ttf",
    0,
  ),
  // macOS Monospace (`Menlo` precedes `Courier` so generic monospace prefers Menlo)
  ("Menlo-Regular", "/System/Library/Fonts/Menlo.ttc", 0),
  ("Menlo-Bold", "/System/Library/Fonts/Menlo.ttc", 1),
  ("Menlo-Italic", "/System/Library/Fonts/Menlo.ttc", 2),
  ("Menlo-BoldItalic", "/System/Library/Fonts/Menlo.ttc", 3),
  ("CourierNewPSMT", "/System/Library/Fonts/Supplemental/Courier New.ttf", 0),
  (
    "CourierNewPS-BoldMT", "/System/Library/Fonts/Supplemental/Courier New Bold.ttf",
    0,
  ),
  (
    "CourierNewPS-ItalicMT", "/System/Library/Fonts/Supplemental/Courier New Italic.ttf",
    0,
  ),
  (
    "CourierNewPS-BoldItalicMT", "/System/Library/Fonts/Supplemental/Courier New Bold Italic.ttf",
    0,
  ),
  ("Courier", "/System/Library/Fonts/Courier.ttc", 0),
  ("Courier-Bold", "/System/Library/Fonts/Courier.ttc", 1),
  ("Courier-Oblique", "/System/Library/Fonts/Courier.ttc", 2),
  ("Courier-BoldOblique", "/System/Library/Fonts/Courier.ttc", 3),
  ("ArialUnicodeMS", "/System/Library/Fonts/Supplemental/Arial Unicode.ttf", 0),
]

///|
let linux_pdf_fonts : ReadOnlyArray[(String, String, Int32)] = [
  (
    "LiberationSans", "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
    0,
  ),
  (
    "LiberationSans-Bold", "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
    0,
  ),
  (
    "LiberationSans-Italic", "/usr/share/fonts/truetype/liberation/LiberationSans-Italic.ttf",
    0,
  ),
  (
    "LiberationSans-BoldItalic", "/usr/share/fonts/truetype/liberation/LiberationSans-BoldItalic.ttf",
    0,
  ),
  (
    "LiberationSerif", "/usr/share/fonts/truetype/liberation/LiberationSerif-Regular.ttf",
    0,
  ),
  (
    "LiberationSerif-Bold", "/usr/share/fonts/truetype/liberation/LiberationSerif-Bold.ttf",
    0,
  ),
  (
    "LiberationSerif-Italic", "/usr/share/fonts/truetype/liberation/LiberationSerif-Italic.ttf",
    0,
  ),
  (
    "LiberationSerif-BoldItalic", "/usr/share/fonts/truetype/liberation/LiberationSerif-BoldItalic.ttf",
    0,
  ),
  (
    "LiberationMono", "/usr/share/fonts/truetype/liberation/LiberationMono-Regular.ttf",
    0,
  ),
  (
    "LiberationMono-Bold", "/usr/share/fonts/truetype/liberation/LiberationMono-Bold.ttf",
    0,
  ),
  (
    "LiberationMono-Italic", "/usr/share/fonts/truetype/liberation/LiberationMono-Italic.ttf",
    0,
  ),
  (
    "LiberationMono-BoldItalic", "/usr/share/fonts/truetype/liberation/LiberationMono-BoldItalic.ttf",
    0,
  ),
  ("DejaVuSans", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 0),
  ("DejaVuSans-Bold", "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 0),
  ("DejaVuSerif", "/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf", 0),
  (
    "DejaVuSerif-Bold", "/usr/share/fonts/truetype/dejavu/DejaVuSerif-Bold.ttf",
    0,
  ),
  ("DejaVuSansMono", "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf", 0),
  (
    "DejaVuSansMono-Bold", "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf",
    0,
  ),
  (
    "NotoSansCJKsc-Regular", "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
    2,
  ),
  (
    "NotoSansCJKsc-Bold", "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc",
    2,
  ),
  (
    "NotoSerifCJKsc-Regular", "/usr/share/fonts/opentype/noto/NotoSerifCJK-Regular.ttc",
    2,
  ),
  (
    "NotoSerifCJKsc-Bold", "/usr/share/fonts/opentype/noto/NotoSerifCJK-Bold.ttc",
    2,
  ),
]

///|
let windows_pdf_fonts : ReadOnlyArray[(String, String, Int32)] = [
  ("ArialMT", "C:/Windows/Fonts/arial.ttf", 0),
  ("Arial-BoldMT", "C:/Windows/Fonts/arialbd.ttf", 0),
  ("Arial-ItalicMT", "C:/Windows/Fonts/ariali.ttf", 0),
  ("Arial-BoldItalicMT", "C:/Windows/Fonts/arialbi.ttf", 0),
  ("Calibri", "C:/Windows/Fonts/calibri.ttf", 0),
  ("Calibri-Bold", "C:/Windows/Fonts/calibrib.ttf", 0),
  ("Calibri-Italic", "C:/Windows/Fonts/calibrii.ttf", 0),
  ("Calibri-BoldItalic", "C:/Windows/Fonts/calibriz.ttf", 0),
  ("TimesNewRomanPSMT", "C:/Windows/Fonts/times.ttf", 0),
  ("TimesNewRomanPS-BoldMT", "C:/Windows/Fonts/timesbd.ttf", 0),
  ("TimesNewRomanPS-ItalicMT", "C:/Windows/Fonts/timesi.ttf", 0),
  ("TimesNewRomanPS-BoldItalicMT", "C:/Windows/Fonts/timesbi.ttf", 0),
  ("Georgia", "C:/Windows/Fonts/georgia.ttf", 0),
  ("Georgia-Bold", "C:/Windows/Fonts/georgiab.ttf", 0),
  ("Georgia-Italic", "C:/Windows/Fonts/georgiai.ttf", 0),
  ("Georgia-BoldItalic", "C:/Windows/Fonts/georgiaz.ttf", 0),
  ("Consolas", "C:/Windows/Fonts/consola.ttf", 0),
  ("Consolas-Bold", "C:/Windows/Fonts/consolab.ttf", 0),
  ("Consolas-Italic", "C:/Windows/Fonts/consolai.ttf", 0),
  ("Consolas-BoldItalic", "C:/Windows/Fonts/consolaz.ttf", 0),
  ("CourierNewPSMT", "C:/Windows/Fonts/cour.ttf", 0),
  ("CourierNewPS-BoldMT", "C:/Windows/Fonts/courbd.ttf", 0),
  ("CourierNewPS-ItalicMT", "C:/Windows/Fonts/couri.ttf", 0),
  ("CourierNewPS-BoldItalicMT", "C:/Windows/Fonts/courbi.ttf", 0),
  ("MicrosoftYaHei", "C:/Windows/Fonts/msyh.ttc", 0),
  ("MicrosoftYaHei-Bold", "C:/Windows/Fonts/msyhbd.ttc", 0),
  ("DengXian", "C:/Windows/Fonts/Deng.ttf", 0),
  ("DengXian-Bold", "C:/Windows/Fonts/Dengb.ttf", 0),
  ("SimSun", "C:/Windows/Fonts/simsun.ttc", 0),
  ("SimHei", "C:/Windows/Fonts/simhei.ttf", 0),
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
    let bytes = match pdf_font_files.get(path) {
      Some(bytes) => bytes
      None => {
        let bytes = match loaded.get(path) {
          Some(bytes) => bytes
          None => @fs.read_binary(path) catch { _ => continue }
        }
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
async fn find_pdf_font(
  profile : @textedit.PdfFontStyleProfile,
  codepoint : Int32,
  bundled : String?,
  system : Bool,
) -> @textedit.FallbackFontData? {
  let exact = []
  let other : Map[String, Array[(String, String, Int32)]] = Map([])
  if system {
    let candidates = match @async.platform {
      MacOS => macos_pdf_fonts
      Windows => windows_pdf_fonts
      _ => linux_pdf_fonts
    }
    for candidate in candidates {
      let name = candidate.0
      let family = name[:name.find("-").unwrap_or(name.length())].to_owned()
      if profile.basefont == name || profile.basefont.has_suffix("+" + name) {
        exact.push(candidate)
      } else if other.get(family) is Some(group) {
        group.push(candidate)
      } else {
        other[family] = [candidate]
      }
    }
    if resolve_pdf_fonts(exact, profile, codepoint) is Some(font) {
      return Some(font)
    }
  }
  // The packaged directory is populated from OfficeFontFiles at build time.
  if bundled is Some(dir) {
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
