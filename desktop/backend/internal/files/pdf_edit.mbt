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
// Keep only the most recently edited document. A draft belongs to this
// exact source and is never used as the base for the next keystroke.
priv struct PdfEditSource {
  target : String
  sig : String
  digest : String
  doc : @pdf.PdfDocument
  lines : Array[@protocol.PdfEditableLine]?
  mut draft : PdfDraft?
  mut layout : PdfLayoutPage?
}

///|
priv enum PdfInput {
  Cached(PdfEditSource)
  Disk(Bytes)
}

///|
priv struct PdfDraft {
  payload : @protocol.EditPdfTextPayload
  bundled_fonts_dir : String?
  allow_system_fonts : Bool
  doc : @pdf.PdfDocument
}

///|
let pdf_edit_source : Ref[PdfEditSource?] = Ref(None)

///|
fn remember_pdf_source(
  target : String,
  sig : String,
  digest : String,
  doc : @pdf.PdfDocument,
  lines : Array[@protocol.PdfEditableLine]?,
) -> PdfEditSource {
  record_pdf_sig_sha256_digest(target, sig, digest)
  let source : PdfEditSource = {
    target,
    sig,
    digest,
    doc,
    lines,
    draft: None,
    layout: None,
  }
  pdf_edit_source.val = Some(source)
  source
}

///|
let pdf_sig_sha256_order : Array[String] = []

///|
let pdf_sig_sha256_table : Map[String, String] = Map([])

///|
fn pdf_sha256_hex(bytes : Bytes) -> String {
  @crypto.bytes_to_hex_string(@crypto.sha256(bytes)).to_lower()
}

///|
fn record_pdf_sig_sha256_digest(
  canonical_target : String,
  sig : String,
  digest : String,
) -> Unit {
  if canonical_target.is_empty() || sig.is_empty() {
    return
  }
  let key = "\{canonical_target}\n\{sig}"
  if !pdf_sig_sha256_table.contains(key) {
    if pdf_sig_sha256_order.length() >= 128 {
      let evicted = pdf_sig_sha256_order.remove(0)
      pdf_sig_sha256_table.remove(evicted)
    }
    pdf_sig_sha256_order.push(key)
  }
  pdf_sig_sha256_table[key] = digest
}

///|
fn record_pdf_sig_sha256(
  canonical_target : String,
  sig : String,
  bytes : Bytes,
) -> Unit {
  record_pdf_sig_sha256_digest(canonical_target, sig, pdf_sha256_hex(bytes))
}

///|
fn lookup_pdf_sig_sha256(canonical_target : String, sig : String) -> String? {
  pdf_sig_sha256_table.get("\{canonical_target}\n\{sig}")
}

///|
/// Check whether two `mtime_s:mtime_ns:ctime_s:ctime_ns:size` stamps have
/// identical nanosecond `mtime` and byte `size` (only `ctime` metadata changed).
fn same_pdf_mtime_and_size(sig_a : String, sig_b : String) -> Bool {
  let parts_a = [ for part in sig_a.split(":") => part ]
  let parts_b = [ for part in sig_b.split(":") => part ]
  parts_a.length() == 5 &&
  parts_b.length() == 5 &&
  parts_a[0] == parts_b[0] &&
  parts_a[1] == parts_b[1] &&
  parts_a[4] == parts_b[4]
}

///|
fn pdf_hex_codepoint(cp : Int32) -> String {
  let digits : ReadOnlyArray[Char] = [
    '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'A', 'B', 'C', 'D', 'E', 'F',
  ]
  if cp <= 0 {
    return "0000"
  }
  let rev : Array[Char] = []
  let mut v = cp
  while v > 0 {
    rev.push(digits[v & 0xF])
    v = v >> 4
  }
  while rev.length() < 4 {
    rev.push('0')
  }
  let buf = StringBuilder()
  let mut idx = rev.length() - 1
  while idx >= 0 {
    buf.write_char(rev[idx])
    idx -= 1
  }
  buf.to_string()
}

///|
fn pdf_editability_reason(status : @textedit.EditabilityStatus) -> String {
  match status {
    Editable => "editable"
    ReadOnlyType3Font => "Type 3 bitmap/procedural font"
    ReadOnlyVerticalOrDegenerateMatrix => "vertical or non-standard text matrix"
    ReadOnlyUnmappedEncoding => "font lacks a Unicode character mapping"
  }
}

///|
fn pdf_textedit_error_message(err : @textedit.PdfTextEditError) -> String {
  match err {
    Pdf(e) => @pdfcore.pdf_error_summary(e)
    PageOutOfRange(p) => "Page \{p} is out of range."
    InvalidCharRange(start~, end~, length~) =>
      "Character range \{start}..\{end} is out of bounds (length \{length})."
    OverlappingEditsOnLine(page~, line_id~) =>
      "Overlapping edits on page \{page} (\{line_id})."
    TargetNotFound(page~, expected~) =>
      "Target text '\{expected}' was not found on page \{page}."
    AmbiguousTarget(page~, candidates~) =>
      "Ambiguous text target on page \{page} (\{candidates} matches)."
    TextMismatch(expected~, actual~) =>
      "Text changed before saving (expected '\{expected}', found '\{actual}')."
    NotEditable(status) =>
      "This text line cannot be edited in place (\{pdf_editability_reason(status)})."
    FallbackGlyphMissing(codepoint~, basefont~) =>
      "Missing glyph U+\{pdf_hex_codepoint(codepoint)} for font '\{basefont}'."
  }
}

///|
fn clamp_unit_colour_byte(v : Double) -> Int32 {
  if v.is_nan() || v <= 0.0 {
    0
  } else if v >= 1.0 {
    255
  } else {
    (v * 255.0).round().to_int().clamp(min=0, max=255)
  }
}

///|
fn write_hex_colour_byte(buf : StringBuilder, byte : Int32) -> Unit {
  let digits : ReadOnlyArray[Char] = [
    '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'a', 'b', 'c', 'd', 'e', 'f',
  ]
  let b = byte.clamp(min=0, max=255)
  buf.write_char(digits[(b >> 4) & 0xF])
  buf.write_char(digits[b & 0xF])
}

///|
fn pdf_rgb_to_css_hex(r : Int32, g : Int32, b : Int32) -> String {
  let buf = StringBuilder()
  buf.write_char('#')
  write_hex_colour_byte(buf, r)
  write_hex_colour_byte(buf, g)
  write_hex_colour_byte(buf, b)
  buf.to_string()
}

///|
fn pdf_colour_to_css_hex(colour : @pdfcolour.PdfContentColour?) -> String {
  match colour {
    // Non-solid fills have no single CSS colour.
    None => ""
    Some(PdfContentGrey(grey)) => {
      let v = clamp_unit_colour_byte(grey)
      pdf_rgb_to_css_hex(v, v, v)
    }
    Some(PdfContentRGB(r, g, b)) =>
      pdf_rgb_to_css_hex(
        clamp_unit_colour_byte(r),
        clamp_unit_colour_byte(g),
        clamp_unit_colour_byte(b),
      )
    Some(PdfContentCMYK(c, m, y, k)) => {
      let cc = if c.is_nan() { 0.0 } else { c.clamp(min=0.0, max=1.0) }
      let cm = if m.is_nan() { 0.0 } else { m.clamp(min=0.0, max=1.0) }
      let cy = if y.is_nan() { 0.0 } else { y.clamp(min=0.0, max=1.0) }
      let ck = if k.is_nan() { 0.0 } else { k.clamp(min=0.0, max=1.0) }
      let inv_k = 1.0 - ck
      pdf_rgb_to_css_hex(
        clamp_unit_colour_byte((1.0 - cc) * inv_k),
        clamp_unit_colour_byte((1.0 - cm) * inv_k),
        clamp_unit_colour_byte((1.0 - cy) * inv_k),
      )
    }
  }
}

///|
fn finite_rect_ok(b : @pdfgeom.PdfRectangle) -> Bool {
  !b.min_x.is_nan() &&
  !b.min_y.is_nan() &&
  !b.max_x.is_nan() &&
  !b.max_y.is_nan() &&
  !b.min_x.is_inf() &&
  !b.min_y.is_inf() &&
  !b.max_x.is_inf() &&
  !b.max_y.is_inf() &&
  b.min_x <= b.max_x &&
  b.min_y <= b.max_y
}

///|
/// The text editor groups glyphs into spans. Recover the original insertion
/// points from the page operators before sending those spans to the viewer.
priv struct PdfGlyph {
  text : String
  x : Double
  y : Double
}

///|
fn pdf_span_carets(
  span : @textedit.EditableTextSpan,
  glyphs : Array[PdfGlyph],
) -> Array[(Int32, Double)] {
  let box = span.bbox
  let stops : Array[(Int32, Double)] = [(0, box.min_x)]
  let mut low = 0
  let mut high = glyphs.length()
  while low < high {
    let mid = (low + high) / 2
    if glyphs[mid].x < box.min_x - 0.01 {
      low = mid + 1
    } else {
      high = mid
    }
  }
  let mut offset = 0
  for i in low..<glyphs.length() {
    let g = glyphs[i]
    if g.x >= box.max_x || offset >= span.text.length() {
      break
    }
    if g.y < box.min_y || g.y > box.max_y {
      continue
    }
    // A TJ adjustment may be represented as a space with no glyph.
    let mut start = offset
    if span.text[start:].has_prefix(" ") && g.text != " " {
      start += 1
    }
    if span.text[start:].has_prefix(g.text) {
      if start > 0 {
        stops.push((start, g.x))
      }
      offset = start + g.text.length()
    }
  }
  stops.push((span.text.length(), box.max_x))
  stops
}

///|
fn extract_protocol_pdf_lines(
  doc : @pdf.PdfDocument,
  reuse? : (Int32, Array[@protocol.PdfEditableLine]),
) -> Result[Array[@protocol.PdfEditableLine], String] {
  let out : Array[@protocol.PdfEditableLine] = []
  let pages = doc.pages_of_pagetree() catch {
    err => return Err(@pdfcore.pdf_error_summary(err))
  }
  for index, pdf_page in pages {
    let page = index + 1
    // pdflite rewrites the edited page with new streams and resources.
    // Retain the page order and skip indexing every untouched page.
    if reuse is Some((changed, _)) && page != changed {
      continue
    }
    let page_lines = @textedit.inspect_page_text_lines(doc, page) catch {
      err => return Err(pdf_textedit_error_message(err))
    }
    let line_by_id : Map[String, @textedit.EditableTextLine] = Map([])
    for l in page_lines {
      line_by_id[l.line_id] = l
    }
    let page_blocks = @textedit.inspect_page_text_blocks(doc, page) catch {
      err => return Err(pdf_textedit_error_message(err))
    }
    if page_blocks.is_empty() {
      continue
    }
    let entries = doc.content_entries_of_page(pdf_page) catch {
      err => return Err(@pdfcore.pdf_error_summary(err))
    }
    let glyphs : Array[PdfGlyph] = []
    for entry in entries {
      if entry.object is PdfContentGlyphObject(_, _, text) && !text.is_empty() {
        let b = entry.bounding_box
        glyphs.push({ text, x: b.x0, y: (b.y0 + b.y1) / 2, })
      }
    }
    glyphs.sort_by((a, b) => a.x.compare(b.x))
    for block in page_blocks {
      let b = block.bbox
      if block.block_id.is_empty() || !finite_rect_ok(b) {
        continue
      }
      let tb = if finite_rect_ok(block.trimmed_bbox) {
        block.trimmed_bbox
      } else {
        b
      }
      let base = block.baseline_origin
      let baseline_x = if base.x.is_nan() || base.x.is_inf() {
        b.min_x
      } else {
        base.x
      }
      let baseline_y = if base.y.is_nan() || base.y.is_inf() {
        b.min_y + (b.max_y - b.min_y) * 0.2
      } else {
        base.y
      }
      let expected_line_texts : Array[String] = [
        for lid in block.line_ids => {
          match line_by_id.get(lid) {
            Some(l) => l.text
            None => ""
          }
        }
      ]
      let proto_spans : Array[@protocol.PdfEditableSpan] = []
      let mut dom_span : @textedit.EditableTextSpan? = None
      let mut dom_chars = -1
      for sp in block.spans {
        if sp.font_size_user <= 0.0 ||
          sp.font_size_user.is_nan() ||
          sp.font_size_user.is_inf() ||
          !finite_rect_ok(sp.bbox) {
          continue
        }
        let sbase = sp.baseline_origin
        let sbx = if sbase.x.is_nan() || sbase.x.is_inf() {
          sp.bbox.min_x
        } else {
          sbase.x
        }
        let sby = if sbase.y.is_nan() || sbase.y.is_inf() {
          sp.bbox.min_y + (sp.bbox.max_y - sp.bbox.min_y) * 0.2
        } else {
          sbase.y
        }
        let sprof = sp.font_profile
        proto_spans.push({
          carets: pdf_span_carets(sp, glyphs),
          span_index: sp.span_index,
          line_index: sp.line_index,
          text: sp.text,
          min_x: sp.bbox.min_x,
          min_y: sp.bbox.min_y,
          max_x: sp.bbox.max_x,
          max_y: sp.bbox.max_y,
          baseline_x: sbx,
          baseline_y: sby,
          font_size_user: sp.font_size_user,
          font_weight: sp.font_weight,
          font_family: sprof.basefont,
          is_serif: sprof.is_serif,
          is_monospace: sprof.is_monospace,
          is_bold: sprof.is_bold,
          is_italic: sprof.is_italic,
          text_color: pdf_colour_to_css_hex(sp.fill_colour),
        })
        let trimmed_len = sp.text.trim().length()
        let effective_score = if !sprof.is_monospace {
          trimmed_len + 1000
        } else {
          trimmed_len
        }
        if effective_score > dom_chars {
          dom_chars = effective_score
          dom_span = Some(sp)
        }
      }
      let fallback_first_line = line_by_id.get(block.block_id)
      let (
        dom_fs,
        dom_weight,
        dom_family,
        dom_serif,
        dom_mono,
        dom_bold,
        dom_italic,
        dom_color,
      ) = match dom_span {
        Some(sp) => {
          let p = sp.font_profile
          (
            sp.font_size_user,
            sp.font_weight,
            p.basefont,
            p.is_serif,
            p.is_monospace,
            p.is_bold,
            p.is_italic,
            pdf_colour_to_css_hex(sp.fill_colour),
          )
        }
        None =>
          match fallback_first_line {
            Some(l) => {
              let p = l.font_profile
              (
                l.font_size_user,
                p.font_weight(),
                p.basefont,
                p.is_serif,
                p.is_monospace,
                p.is_bold,
                p.is_italic,
                pdf_colour_to_css_hex(l.fill_colour),
              )
            }
            None => continue
          }
      }
      if dom_fs <= 0.0 || dom_fs.is_nan() || dom_fs.is_inf() {
        continue
      }
      out.push({
        page,
        line_id: block.block_id,
        line_ids: block.line_ids,
        expected_line_texts,
        min_x: b.min_x,
        min_y: b.min_y,
        max_x: b.max_x,
        max_y: b.max_y,
        trimmed_min_x: tb.min_x,
        trimmed_min_y: tb.min_y,
        trimmed_max_x: tb.max_x,
        trimmed_max_y: tb.max_y,
        baseline_x,
        baseline_y,
        text: block.text,
        font_size_user: dom_fs,
        font_weight: dom_weight,
        font_family: dom_family,
        is_serif: dom_serif,
        is_monospace: dom_mono,
        is_bold: dom_bold,
        is_italic: dom_italic,
        text_color: dom_color,
        spans: proto_spans,
        is_multiline_paragraph: block.is_multiline_paragraph,
        wrap_width_user: block.wrap_width_user,
        line_leading_user: block.line_leading_user,
        first_line_indent_user: block.first_line_indent_user,
        editable: block.status is Editable && !proto_spans.is_empty(),
      })
    }
  }
  if reuse is Some((changed, original)) {
    let lines = [ for l in original if l.page < changed => l ]
    lines.append(out)
    for l in original {
      if l.page > changed {
        lines.push(l)
      }
    }
    return Ok(lines)
  }
  Ok(out)
}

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

///|
/// Inspect all text lines in Page User Space for an open PDF file.
pub async fn inspect_pdf_text(
  payload : @protocol.InspectPdfTextPayload,
) -> @protocol.InspectPdfTextReply {
  let file = @pathx.Absolute::parse_resource_path(payload.path)
  let target = @fs.realpath(file.to_string()) catch { _ => file.to_string() }
  let source = @fs.open(target, mode=ReadOnly) catch {
    err => return PdfTextInspectFailed(message="\{err}")
  }
  defer source.close()
  guard source.kind() is Regular else {
    return PdfTextInspectFailed(message="Target path is not a regular file.")
  }
  if source.size() > MaxOfficeFileBytes.to_int64() {
    return PdfTextInspectFailed(message="PDF exceeds maximum preview size.")
  }
  let bytes = source.read_all()
  let sig = file_stamp(source.mtime(), source.ctime(), source.size())
  let doc = @pdf.pdf_read_document_from_bytes(bytes) catch {
    err => {
      let summary = @pdfcore.pdf_error_summary(err)
      if summary.has_prefix("Encryption") {
        return PdfTextEncrypted
      }
      return PdfTextInspectFailed(message=summary)
    }
  }
  if doc.is_encrypted() {
    return PdfTextEncrypted
  }
  match extract_protocol_pdf_lines(doc) {
    Ok(lines) => {
      ignore(
        remember_pdf_source(
          target,
          sig,
          pdf_sha256_hex(bytes),
          doc,
          Some(lines),
        ),
      )
      PdfTextLines(sig~, lines~)
    }
    Err(message) => PdfTextInspectFailed(message~)
  }
}

///|
async fn apply_pdf_edit(
  doc : @pdf.PdfDocument,
  payload : @protocol.EditPdfTextPayload,
  bundled_fonts_dir : String?,
  extra_fonts : ArrayView[@textedit.FallbackFontData],
  allow_system_fonts : Bool,
) -> Result[@pdf.PdfDocument, String] {
  let apply_with_resolver = (
    target_doc : @pdf.PdfDocument,
    resolver : @textedit.FontResolver,
  ) => {
    if !payload.segments.is_empty() {
      let effective_ids = if payload.line_ids.is_empty() {
        [payload.line_id]
      } else {
        payload.line_ids
      }
      let effective_expected = if payload.expected_line_texts.is_empty() {
        [payload.expected_text]
      } else {
        payload.expected_line_texts
      }
      let rich_req = @textedit.PdfRichBlockEdit::{
        page: payload.page,
        line_ids: effective_ids,
        expected_line_texts: effective_expected,
        segments: [
          for seg in payload.segments => {
            { span_index: seg.span_index, text: seg.text, }
          }
        ],
        wrap_width_user: payload.wrap_width_user,
        line_leading_user: payload.line_leading_user,
      }
      @textedit.apply_rich_block_edits(target_doc, [rich_req], fonts=resolver)
    } else {
      let edit_req = @textedit.PdfTextEdit::{
        page: payload.page,
        target: ByLineId(line_id=payload.line_id, char_range=None),
        expected_text: payload.expected_text,
        replacement_text: payload.replacement_text,
        style_override: None,
        shift_trailing_in_line: true,
      }
      @textedit.apply_text_edits(target_doc, [edit_req], fonts=resolver)
    }
  }
  let (edited, _) = try
    apply_with_resolver(
      doc.copy(),
      @textedit.FontResolver::from_fonts(extra_fonts),
    )
  catch {
    FallbackGlyphMissing(..) as missing_err => {
      if !allow_system_fonts && bundled_fonts_dir is None {
        return Err(pdf_textedit_error_message(missing_err))
      }
      let combined : Array[@textedit.FallbackFontData] = []
      for f in extra_fonts {
        combined.push(f)
      }
      for
        f in load_bundled_and_system_fonts(
          bundled_fonts_dir, allow_system_fonts,
        ) {
        combined.push(f)
      }
      try
        apply_with_resolver(
          doc.copy(),
          @textedit.FontResolver::from_fonts(combined),
        )
      catch {
        err => return Err(pdf_textedit_error_message(err))
      } noraise {
        ok => ok
      }
    }
    err => return Err(pdf_textedit_error_message(err))
  } noraise {
    ok => ok
  }
  Ok(edited)
}

///|
// Resolve the original target once. Subsequent revisions use the same
// paragraph template, independently of the last draft's line breaks.
async fn preview_pdf_layout(
  source : PdfEditSource,
  payload : @protocol.EditPdfTextPayload,
  expected_pages : Int32,
  bundled_fonts_dir : String?,
  extra_fonts : ArrayView[@textedit.FallbackFontData],
  allow_system_fonts : Bool,
) -> @protocol.EditPdfTextReply? {
  guard (source.preview_layout(payload, expected_pages) catch { _ => None })
    is Some(layout) else {
    return None
  }
  let page_edit = {
    ..payload,
    page: 1,
    line_id: layout.line_ids[0],
    line_ids: layout.line_ids,
  }
  guard apply_pdf_edit(
      layout.doc,
      page_edit,
      bundled_fonts_dir,
      extra_fonts,
      allow_system_fonts,
    )
    is Ok(edited) else {
    return None
  }
  guard extract_protocol_pdf_lines(edited) is Ok(lines) else { return None }
  guard (layout.restore_paint(edited) catch { _ => false }) else { return None }
  let bytes = @pdf.pdf_write_document(edited) catch { _ => return None }
  if bytes.length() > MaxOfficeFileBytes {
    return Some(
      PdfTextRefused(message="Edited PDF exceeds maximum supported size."),
    )
  }
  if expected_pages == 1 && layout.paint is None && extra_fonts.is_empty() {
    source.draft = Some({
      payload,
      bundled_fonts_dir,
      allow_system_fonts,
      doc: edited,
    })
  }
  Some(PdfTextPreview(data_base64=@base64.encode(bytes), lines~))
}

///|
/// Preview uses the same edits and fonts as save, but returns a one-page
/// document before the write path and never advances the on-disk signature.
pub async fn edit_pdf_text(
  request : @protocol.PdfWriteRequest,
  preview~ : Bool = false,
  bundled_fonts_dir? : String,
  extra_fonts~ : ArrayView[@textedit.FallbackFontData] = [],
  allow_system_fonts~ : Bool = true,
) -> @protocol.EditPdfTextReply {
  let (path, expected_sig) = match request {
    ReplaceText(edit) => (edit.path, edit.expected_sig)
    RestoreSnapshot(path~, expected_sig~, ..) => (path, expected_sig)
  }
  let file = @pathx.Absolute::parse_resource_path(path)
  let target = @fs.realpath(file.to_string()) catch {
    err => return PdfTextRefused(message="\{err}")
  }
  let (data, current_sig) = {
    let source = @fs.open(target, mode=ReadOnly) catch {
      err => return PdfTextRefused(message="\{err}")
    }
    defer source.close()
    guard source.kind() is Regular else {
      return PdfTextRefused(message="Target path is not a regular file.")
    }
    if source.size() > MaxOfficeFileBytes.to_int64() {
      return PdfTextRefused(message="PDF exceeds maximum supported size.")
    }
    let sig = file_stamp(source.mtime(), source.ctime(), source.size())
    // Preview only needs a fresh stamp. Writes always verify the disk bytes.
    let data = if preview &&
      pdf_edit_source.val is Some(cached) &&
      cached.target == target &&
      cached.sig == sig {
      Cached(cached)
    } else {
      Disk(source.read_all())
    }
    (data, sig)
  }
  let disk_sha256 = match data {
    Cached(cached) => cached.digest
    Disk(bytes) => pdf_sha256_hex(bytes)
  }
  let expected = lookup_pdf_sig_sha256(target, expected_sig)
  let content_matches = match expected {
    Some(digest) => digest == disk_sha256
    None =>
      current_sig == expected_sig ||
      same_pdf_mtime_and_size(current_sig, expected_sig)
  }
  if !content_matches {
    return PdfTextConflict(current_sig=Some(current_sig))
  }
  let source = match data {
    Cached(cached) => cached
    Disk(_) if pdf_edit_source.val is Some(cached) &&
      cached.target == target &&
      cached.digest == disk_sha256 => {
      record_pdf_sig_sha256_digest(target, current_sig, disk_sha256)
      let refreshed = { ..cached, sig: current_sig, }
      pdf_edit_source.val = Some(refreshed)
      refreshed
    }
    Disk(bytes) => {
      let doc = @pdf.pdf_read_document_from_bytes(bytes) catch {
        err => return PdfTextRefused(message=@pdfcore.pdf_error_summary(err))
      }
      if doc.is_encrypted() {
        return PdfTextRefused(
          message="Encrypted PDFs cannot be edited in place.",
        )
      }
      remember_pdf_source(target, current_sig, disk_sha256, doc, None)
    }
  }
  let doc = source.doc
  let expected_pages = doc.endpage() catch {
    err => return PdfTextRefused(message=@pdfcore.pdf_error_summary(err))
  }
  let out_bytes = match request {
    RestoreSnapshot(data_base64=restore_b64, ..) => {
      if preview {
        return PdfTextRefused(message="History restores cannot be previewed.")
      }
      let restored = @base64.decode(restore_b64) catch {
        _ => return PdfTextRefused(message="Malformed PDF history snapshot.")
      }
      restored
    }
    ReplaceText(payload) => {
      if payload.page < 1 || payload.page > expected_pages {
        return PdfTextRefused(message="Page \{payload.page} is out of range.")
      }
      if preview &&
        preview_pdf_layout(
          source, payload, expected_pages, bundled_fonts_dir, extra_fonts, allow_system_fonts,
        )
        is Some(reply) {
        return reply
      }
      let updated_doc = if extra_fonts.is_empty() &&
        source.draft is Some(draft) &&
        draft.payload == payload &&
        draft.bundled_fonts_dir == bundled_fonts_dir &&
        draft.allow_system_fonts == allow_system_fonts {
        draft.doc
      } else {
        let edited = match
          apply_pdf_edit(
            doc, payload, bundled_fonts_dir, extra_fonts, allow_system_fonts,
          ) {
          Ok(edited) => edited
          Err(message) => return PdfTextRefused(message~)
        }
        if preview && extra_fonts.is_empty() {
          source.draft = Some({
            payload,
            bundled_fonts_dir,
            allow_system_fonts,
            doc: edited,
          })
        }
        edited
      }
      let output = if preview && expected_pages > 1 {
        updated_doc.pdf_of_pages([payload.page]) catch {
          err => return PdfTextRefused(message=@pdfcore.pdf_error_summary(err))
        }
      } else {
        updated_doc
      }
      let written = @pdf.pdf_write_document(output) catch {
        err => return PdfTextRefused(message=@pdfcore.pdf_error_summary(err))
      }
      written
    }
  }
  if out_bytes.length() > MaxOfficeFileBytes {
    return PdfTextRefused(message="Edited PDF exceeds maximum supported size.")
  }
  let reparsed = @pdf.pdf_read_document_from_bytes(out_bytes) catch {
    err => return PdfTextRefused(message=@pdfcore.pdf_error_summary(err))
  }
  if reparsed.is_encrypted() {
    return PdfTextRefused(message="Encrypted PDFs cannot be edited in place.")
  }
  let reparsed_pages = reparsed.endpage() catch {
    err => return PdfTextRefused(message=@pdfcore.pdf_error_summary(err))
  }
  guard reparsed_pages == (if preview { 1 } else { expected_pages }) else {
    return PdfTextRefused(message="Edited PDF page count verification failed.")
  }
  let reuse = if !preview && request is ReplaceText(payload) {
    source.lines.map(lines => (payload.page, lines))
  } else {
    None
  }
  let updated_lines = match extract_protocol_pdf_lines(reparsed, reuse?) {
    Ok(lines) => lines
    Err(message) => return PdfTextRefused(message~)
  }
  if preview {
    return PdfTextPreview(
      data_base64=@base64.encode(out_bytes),
      lines=updated_lines,
    )
  }
  let mut conflict : @protocol.EditPdfTextReply? = None
  @atomic_file.write_atomic(
    target,
    temp_file => temp_file.write(out_bytes),
    replace=true,
    before_commit=() => {
      match file_signature(target) {
        Present(latest) if latest == current_sig => ()
        Present(latest) => {
          let latest_bytes = @fs.read_binary(target) catch {
            err => raise InvalidRequest("\{err}")
          }
          if pdf_sha256_hex(latest_bytes) != disk_sha256 {
            conflict = Some(PdfTextConflict(current_sig=Some(latest)))
            raise InvalidRequest("concurrent modification")
          }
        }
        Missing => {
          conflict = Some(PdfTextConflict(current_sig=None))
          raise InvalidRequest("target file was deleted before save")
        }
        Failed(msg) => raise InvalidRequest(msg)
      }
    },
  ) catch {
    InvalidRequest(_) if conflict is Some(reply) => return reply
    err => return PdfTextRefused(message="\{err}")
  }
  let saved = @fs.open(target, mode=ReadOnly) catch {
    err => return PdfTextRefused(message="\{err}")
  }
  defer saved.close()
  let new_sig = file_stamp(saved.mtime(), saved.ctime(), saved.size())
  ignore(
    remember_pdf_source(
      target,
      new_sig,
      pdf_sha256_hex(out_bytes),
      reparsed,
      Some(updated_lines),
    ),
  )
  PdfTextSaved(
    data_base64=@base64.encode(out_bytes),
    sig=new_sig,
    lines=updated_lines,
  )
}
