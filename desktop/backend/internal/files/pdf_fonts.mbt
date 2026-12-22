///|
let bundled_office_font_files : ReadOnlyArray[(String, String)] = [
  ("Carlito-Regular", "Carlito-Regular.ttf"),
  ("Carlito-Bold", "Carlito-Bold.ttf"),
  ("Carlito-Italic", "Carlito-Italic.ttf"),
  ("Carlito-BoldItalic", "Carlito-BoldItalic.ttf"),
  ("LiberationSans-Regular", "LiberationSans-Regular.ttf"),
  ("LiberationSans-Bold", "LiberationSans-Bold.ttf"),
  ("LiberationSans-Italic", "LiberationSans-Italic.ttf"),
  ("LiberationSans-BoldItalic", "LiberationSans-BoldItalic.ttf"),
  ("LiberationSerif-Regular", "LiberationSerif-Regular.ttf"),
  ("LiberationSerif-Bold", "LiberationSerif-Bold.ttf"),
  ("LiberationSerif-Italic", "LiberationSerif-Italic.ttf"),
  ("LiberationSerif-BoldItalic", "LiberationSerif-BoldItalic.ttf"),
  ("LiberationMono-Regular", "LiberationMono-Regular.ttf"),
  ("LiberationMono-Bold", "LiberationMono-Bold.ttf"),
  ("LiberationMono-Italic", "LiberationMono-Italic.ttf"),
  ("LiberationMono-BoldItalic", "LiberationMono-BoldItalic.ttf"),
]

///|
let host_system_font_candidates : ReadOnlyArray[(String, String, Int32)] = [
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
  // Linux Latin & CJK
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
  // Windows Latin & CJK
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
let cached_host_system_fonts : Ref[Array[@textedit.FallbackFontData]?] = Ref(
  None,
)

///|
async fn load_host_system_fonts() -> Array[@textedit.FallbackFontData] {
  if cached_host_system_fonts.val is Some(cached) {
    return cached
  }
  let loaded : Array[@textedit.FallbackFontData] = []
  let by_path : Map[String, Bytes] = Map([])
  let missing : Map[String, Bool] = Map([])
  for item in host_system_font_candidates {
    let (basefont_name, path, face_index) = item
    if missing.contains(path) {
      continue
    }
    let bytes = match by_path.get(path) {
      Some(cached_bytes) => cached_bytes
      None => {
        let exists = @fs.exists(path) catch { _ => false }
        if !exists {
          missing[path] = true
          continue
        }
        let read = @fs.read_binary(path) catch {
          _ => {
            missing[path] = true
            continue
          }
        }
        by_path[path] = read
        read
      }
    }
    loaded.push({ basefont_name, bytes, face_index, })
  }
  cached_host_system_fonts.val = Some(loaded)
  loaded
}

///|
let cached_pdf_fonts : Ref[(String?, Bool, Array[@textedit.FallbackFontData])?] = Ref(
  None,
)

///|
async fn load_bundled_and_system_fonts(
  bundled_fonts_dir : String?,
  include_system_fonts : Bool,
) -> Array[@textedit.FallbackFontData] {
  let fonts : Array[@textedit.FallbackFontData] = []
  if cached_pdf_fonts.val is Some((dir, system, cached)) &&
    dir == bundled_fonts_dir &&
    system == include_system_fonts {
    return cached
  }
  if include_system_fonts {
    for f in load_host_system_fonts() {
      fonts.push(f)
    }
  }
  if bundled_fonts_dir is Some(dir) {
    for item in bundled_office_font_files {
      let (basefont_name, file_name) = item
      let path = "\{dir}/\{file_name}"
      let exists = @fs.exists(path) catch { _ => false }
      if !exists {
        continue
      }
      let bytes = @fs.read_binary(path) catch { _ => continue }
      fonts.push({ basefont_name, bytes, face_index: 0, })
    }
  }
  cached_pdf_fonts.val = Some((bundled_fonts_dir, include_system_fonts, fonts))
  fonts
}
