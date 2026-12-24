///|
fn pdf_compact_text(s : String) -> String {
  String::from_iter(s.iter().filter(c => !c.is_whitespace()))
}

///|
// Reflow can split a draft. Only join consecutive fragments that together
// account for the complete input, never an unrelated neighboring paragraph.
fn pdf_preview_parts(
  original : PdfBlock,
  lines : Array[PdfBlock],
  text : String,
) -> Array[PdfBlock] {
  if text.is_blank() {
    return []
  }
  if lines is [only] && !only.line.spans.is_empty() {
    return lines
  }
  let mut best = None
  let base = original.raw.baseline_origin
  for i, b in lines {
    if b.line.spans.is_empty() {
      continue
    }
    let dx = b.raw.baseline_origin.x - base.x
    let dy = b.raw.baseline_origin.y - base.y
    let distance = dx * dx + dy * dy
    if best is Some((_, prev)) && distance >= prev {
      continue
    }
    best = Some((i, distance))
  }
  guard best is Some((start, _)) else { return [] }
  let target = pdf_compact_text(text)
  let parts = []
  let mut content = ""
  for part in lines[start:] {
    if part.line.spans.is_empty() {
      continue
    }
    content += pdf_compact_text(part.line.text)
    if !target.has_prefix(content) {
      break
    }
    parts.push(part)
    if content == target {
      return parts
    }
  }
  [lines[start]]
}

///|
fn pdf_preview(
  bytes : Bytes,
  original : PdfBlock,
  lines : Array[PdfBlock],
  text : String,
) -> @protocol.EditPdfTextReply {
  let parts = pdf_preview_parts(original, lines, text)
  let block = if parts is [only] {
    Some({
      ..only.line,
      page: original.line.page,
      block_id: original.line.block_id,
    })
  } else if parts is [first, ..] {
    let spans = first.line.spans.copy()
    let mut bounds = first.line.bounds
    let mut last = first.raw.spans.last().unwrap()
    for part in parts[1:] {
      bounds = pdf_union(bounds, part.line.bounds)
      let start = part.raw.spans[0].baseline_origin.y
      let new_row = (start - last.baseline_origin.y).abs() > 0.01
      let offset = spans.last().unwrap().line_index +
        (if new_row { 1 } else { 0 })
      for span in part.line.spans {
        spans.push({ ..span, line_index: offset + span.line_index, })
      }
      last = part.raw.spans.last().unwrap()
    }
    Some({
      ..original.line,
      text: parts.map(p => p.line.text).join(""),
      spans,
      bounds,
    })
  } else {
    None
  }
  PdfTextPreview(
    data_base64=@base64.encode(bytes),
    block~,
    dirty_rect=pdf_preview_region(original, parts),
  )
}

///|
fn pdf_union(
  a : (Double, Double, Double, Double),
  b : (Double, Double, Double, Double),
) -> (Double, Double, Double, Double) {
  (a.0.min(b.0), a.1.min(b.1), a.2.max(b.2), a.3.max(b.3))
}

///|
priv struct PdfGlyphInterval {
  span : @textedit.EditableTextSpan
  text : StringView
  x : Double
  end : Double
}

///|
// Compare glyphs rather than runs. Adjacent runs can merge on serialization.
fn pdf_intervals(blocks : Array[PdfBlock]) -> Array[PdfGlyphInterval] {
  let result = []
  for block in blocks {
    for j, span in block.raw.spans {
      let carets = block.line.spans[j].carets
      for i in 1..<carets.length() {
        let (a, x) = carets[i - 1]
        let (b, end) = carets[i]
        result.push(PdfGlyphInterval::{ span, text: span.text[a:b], x, end, })
      }
    }
  }
  result
}

///|
fn PdfGlyphInterval::matches(
  self : PdfGlyphInterval,
  other : PdfGlyphInterval,
) -> Bool {
  // Ignore floating-point noise in PDF user space before viewport scaling.
  let epsilon = 0.000001
  let a = self.span
  let b = other.span
  self.text == other.text &&
  (self.x - other.x).abs() < epsilon &&
  (self.end - other.end).abs() < epsilon &&
  (a.baseline_origin.y - b.baseline_origin.y).abs() < epsilon &&
  a.font_profile == b.font_profile &&
  a.font_size_user == b.font_size_user &&
  a.font_weight == b.font_weight &&
  a.fill_colour == b.fill_colour
}

///|
// Union the old and new ink, including deleted glyphs. The viewport adapter
// snaps this rectangle to device pixels.
fn pdf_preview_region(
  original : PdfBlock,
  draft : Array[PdfBlock],
) -> (Double, Double, Double, Double) {
  let old = pdf_intervals([original])
  let next = pdf_intervals(draft)
  let mut start = 0
  let mut a = old.length()
  let mut b = next.length()
  while start < a && start < b && old[start].matches(next[start]) {
    start += 1
  }
  while a > start && b > start && old[a - 1].matches(next[b - 1]) {
    a -= 1
    b -= 1
  }
  let mut region = None
  for changed in [old[start:a], next[start:b]] {
    for glyph in changed {
      let pad = glyph.span.font_size_user * 0.25
      let x = glyph.x.min(glyph.end) - pad
      let y = glyph.span.bbox.min_y - pad
      let u = glyph.x.max(glyph.end) + pad
      let v = glyph.span.bbox.max_y + pad
      let rect = (x, y, u, v)
      region = Some(region.map_or(rect, r => pdf_union(r, rect)))
    }
  }
  region.unwrap_or(original.line.bounds)
}

///|
pub fn Source::find_updated(
  self : Source,
  original : PdfBlock,
  new_text : String,
) -> PdfBlock? {
  guard self.lines is Some(updated_lines) else { return None }
  let target_compact = pdf_compact_text(new_text)
  let mut best : (PdfBlock, Double)? = None
  let base = original.raw.baseline_origin
  for b in updated_lines {
    if b.line.page != original.line.page {
      continue
    }
    if pdf_compact_text(b.line.text) != target_compact {
      continue
    }
    let dx = b.raw.baseline_origin.x - base.x
    let dy = b.raw.baseline_origin.y - base.y
    let dist = dx * dx + dy * dy
    if best is Some((_, prev)) && dist >= prev {
      continue
    }
    best = Some((b, dist))
  }
  best.map(pair => pair.0)
}
