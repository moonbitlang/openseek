///|
fn pdf_compact_text(s : String) -> String {
  String::from_iter(s.iter().filter(c => !c.is_whitespace()))
}

///|
// Reflow can split one draft into separate inspected blocks. Only join
// consecutive fragments that together account for the entire input.
fn pdf_preview_block(
  original : @protocol.PdfEditableLine,
  lines : Array[@protocol.PdfEditableLine],
  text : String,
) -> @protocol.PdfEditableLine? {
  if text.is_blank() {
    return None
  }
  let mut best = None
  for i, line in lines {
    if line.spans.is_empty() {
      continue
    }
    let dx = line.baseline_x - original.baseline_x
    let dy = line.baseline_y - original.baseline_y
    let distance = dx * dx + dy * dy
    if best is Some((_, prev)) && distance >= prev {
      continue
    }
    best = Some((i, distance))
  }
  guard best is Some((start, _)) else { return None }
  let first = lines[start]
  let target = pdf_compact_text(text)
  let mut content = pdf_compact_text(first.text)
  if content == target {
    return Some(first)
  }
  let spans = first.spans.copy()
  let mut block = first
  for part in lines[start + 1:] {
    if part.spans.is_empty() {
      continue
    }
    content += pdf_compact_text(part.text)
    if !target.has_prefix(content) {
      break
    }
    for span in part.spans {
      let prev = spans[spans.length() - 1]
      let row = if (span.baseline_y - prev.baseline_y).abs() > 0.01 {
        prev.line_index + 1
      } else {
        prev.line_index
      }
      spans.push({ ..span, line_index: row, })
    }
    block = {
      ..block,
      spans,
      trimmed_min_x: block.trimmed_min_x.min(part.trimmed_min_x),
      trimmed_min_y: block.trimmed_min_y.min(part.trimmed_min_y),
      trimmed_max_x: block.trimmed_max_x.max(part.trimmed_max_x),
      trimmed_max_y: block.trimmed_max_y.max(part.trimmed_max_y),
    }
    if content == target {
      return Some(block)
    }
  }
  Some(first)
}

///|
priv struct PdfGlyphInterval {
  span : @protocol.PdfEditableSpan
  text : StringView
  x : Double
  end : Double
}

///|
// Compare glyphs rather than runs. Adjacent runs can merge on serialization.
fn pdf_intervals(line : @protocol.PdfEditableLine) -> Array[PdfGlyphInterval] {
  let result = []
  for span in line.spans {
    for i in 1..<span.carets.length() {
      let (a, x) = span.carets[i - 1]
      let (b, end) = span.carets[i]
      if a >= 0 && a <= b && b <= span.text.length() {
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
  epsilon : Double,
) -> Bool {
  let a = self.span
  let b = other.span
  self.text == other.text &&
  (self.x - other.x).abs() < epsilon &&
  (self.end - other.end).abs() < epsilon &&
  (a.baseline_y - b.baseline_y).abs() < epsilon &&
  a.font_family == b.font_family &&
  a.font_size_user == b.font_size_user &&
  a.font_weight == b.font_weight &&
  a.is_italic == b.is_italic &&
  a.text_color == b.text_color
}

///|
// Union the old and new ink in PDF user space, including deleted glyphs.
// The viewport adapter snaps the result to device pixels.
fn pdf_preview_region(
  original : @protocol.PdfEditableLine,
  draft : @protocol.PdfEditableLine?,
  epsilon : Double,
) -> (Double, Double, Double, Double) {
  let old = pdf_intervals(original)
  let next = draft.map(pdf_intervals).unwrap_or([])
  let mut start = 0
  let mut a = old.length()
  let mut b = next.length()
  while start < a && start < b && old[start].matches(next[start], epsilon) {
    start += 1
  }
  while a > start && b > start && old[a - 1].matches(next[b - 1], epsilon) {
    a -= 1
    b -= 1
  }
  let mut region = None
  for changed in [old[start:a], next[start:b]] {
    for glyph in changed {
      let pad = glyph.span.font_size_user * 0.25
      let x = glyph.x.min(glyph.end) - pad
      let y = glyph.span.min_y - pad
      let u = glyph.x.max(glyph.end) + pad
      let v = glyph.span.max_y + pad
      region = match region {
        None => Some((x, y, u, v))
        Some((l, t, r, d)) => Some((x.min(l), y.min(t), u.max(r), v.max(d)))
      }
    }
  }
  region.unwrap_or(
    (original.min_x, original.min_y, original.max_x, original.max_y),
  )
}
