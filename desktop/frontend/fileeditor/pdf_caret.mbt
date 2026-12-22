///|
priv struct PdfRect {
  left : Double
  top : Double
  width : Double
  height : Double
}

///|
// Coordinates in CSS pixels. PDF.js accounts for the page rotation and crop.
priv struct PdfProjection {
  viewport : PdfViewport
  sx : Double
  sy : Double
}

///|
fn PdfProjection::rect(
  self : PdfProjection,
  l : Double,
  b : Double,
  r : Double,
  t : Double,
) -> PdfRect {
  let a = self.viewport.point(l, b)
  let z = self.viewport.point(r, t)
  {
    left: a[0].min(z[0]) * self.sx,
    top: a[1].min(z[1]) * self.sy,
    width: (a[0] - z[0]).abs() * self.sx,
    height: (a[1] - z[1]).abs() * self.sy,
  }
}

///|
fn PdfProjection::bounds(
  self : PdfProjection,
  line : @protocol.PdfEditableLine,
) -> PdfRect {
  self.rect(
    line.trimmed_min_x,
    line.trimmed_min_y,
    line.trimmed_max_x,
    line.trimmed_max_y,
  )
}

///|
priv struct PdfCaret {
  offset : Int32
  row : Int32
  span : Int32
  x : Double
  rect : PdfRect
}

///|
fn PdfProjection::carets(
  self : PdfProjection,
  block : @protocol.PdfEditableLine,
  text : String,
) -> Array[PdfCaret] {
  let offsets = pdf_caret_offsets(text, block.spans)
  let stops = []
  for i, span in block.spans {
    for (offset, x) in offsets[i] {
      let rect = self.rect(x, span.min_y, x, span.max_y)
      stops.push(PdfCaret::{ offset, row: span.line_index, span: i, x, rect, })
    }
  }
  stops
}

///|
fn PdfRect::distance_squared(self : PdfRect, x : Double, y : Double) -> Double {
  let dx = (self.left - x).max(0).max(x - self.left - self.width)
  let dy = (self.top - y).max(0).max(y - self.top - self.height)
  dx * dx + dy * dy
}

///|
fn nearest_pdf_caret(
  stops : Array[PdfCaret],
  score : (PdfCaret) -> Double,
) -> PdfCaret? {
  let mut best = None
  for stop in stops {
    let d = score(stop)
    if best is Some((_, prev)) && prev <= d {
      continue
    }
    best = Some((stop, d))
  }
  best.map(pair => pair.0)
}

///|
// Both ends of a soft wrap can represent the same textarea offset.
fn pdf_caret_at(
  stops : Array[PdfCaret],
  offset : Int32,
  row : Int32?,
) -> PdfCaret? {
  nearest_pdf_caret(stops, s => {
    let penalty = if row == Some(s.row) { 0 } else { 1 }
    ((s.offset - offset).abs() * 2 + penalty).to_double()
  })
}

///|
fn PdfCaret::navigate(
  self : PdfCaret,
  stops : Array[PdfCaret],
  key : String,
) -> PdfCaret? {
  let row = match key {
    "ArrowUp" => self.row - 1
    "ArrowDown" => self.row + 1
    "Home" | "End" => self.row
    _ => return None
  }
  let targets = stops.filter(s => s.row == row)
  match key {
    "Home" => targets.get(0)
    "End" => targets.last()
    _ => nearest_pdf_caret(targets, s => (s.x - self.x).abs())
  }
}

///|
// Consecutive stops in different spans can straddle a gap or a line break.
fn pdf_selection_rects(
  stops : Array[PdfCaret],
  start : Int32,
  end : Int32,
) -> Array[PdfRect] {
  let rects = []
  for i in 1..<stops.length() {
    let a = stops[i - 1]
    let b = stops[i]
    if a.span != b.span || a.offset >= end || b.offset <= start {
      continue
    }
    let u = a.rect
    let v = b.rect
    rects.push(PdfRect::{
      left: u.left.min(v.left),
      top: u.top.min(v.top),
      width: u.width + (u.left - v.left).abs(),
      height: u.height + (u.top - v.top).abs(),
    })
  }
  rects
}
