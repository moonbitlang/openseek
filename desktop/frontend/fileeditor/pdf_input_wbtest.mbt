///|
fn pdf_input_span(text : String, x : Double) -> @protocol.PdfEditableSpan {
  {
    line_index: 0,
    text,
    carets: [
      for i in 0..<=text.length() => (i, x + i.to_double() * 10)
    ],
    min_y: 10,
    max_y: 20,
    baseline_x: x,
    baseline_y: 12,
    font_family: "Helvetica",
    font_size_user: 10,
    font_weight: 400,
    is_italic: false,
    fill: Some([0.0]),
  }
}

///|
test "PDF input keeps original style indices through a selection edit and undo" {
  let line = pdf_test_line(1, "a", "ab中文d", 0, 10, 50, 20, 12)
  let input = PdfInput::new({
    ..line,
    spans: [
      pdf_input_span("ab", 0),
      pdf_input_span("中文", 20),
      pdf_input_span("d", 40),
    ],
  })
  input.update("a🚀d", 3)
  let first = input.edit("/x.pdf", "v1")
  assert_eq(first.segments, ["a🚀", "", "d"])
  input.update("a🚁d", 3)
  assert_eq(input.segments[0], "a🚁")
  assert_eq(first.segments[0], "a🚀")
  input.update(line.text, 5)
  assert_eq(input.segments, ["ab", "中文", "d"])
  input.update("ab中1文d", 4)
  assert_eq(input.segments[1], "中1文")
}

///|
test "partial undo restores the style of a deleted run at a boundary" {
  let line = pdf_test_line(1, "a", "ab", 0, 10, 20, 20, 12)
  let input = PdfInput::new({
    ..line,
    spans: [
      pdf_input_span("a", 0),
      { ..pdf_input_span("b", 10), font_weight: 700, },
    ],
  })
  input.update("abc", 3)
  let styled = input.segments
  input.update("ac", 1)
  input.update("abc", 2, history=true)
  assert_eq(input.segments, styled)
  input.update("ac", 1, history=true)
  assert_eq(input.segments, ["a", "c"])
}

///|
test "PDF carets keep UTF-16 offsets across surrogate pairs and soft wrap spaces" {
  let emoji = { ..pdf_input_span("🚀", 0), carets: [(0, 0.0), (2, 20.0)], }
  let second = pdf_input_span("只", 0)
  let stops = pdf_caret_offsets("🚀 只", [emoji, second])
  assert_eq(stops[0], [(0, 0.0), (2, 20.0)])
  assert_eq(stops[1], [(3, 0.0), (4, 10.0)])
  assert_eq(
    pdf_caret_offsets("只", [pdf_input_span(" 只", 0)])[0].map(s => s.0),
    [0, 0, 1],
  )
}

///|
test "PDF region skips unchanged glyphs across merged spans and covers removed text" {
  let line = pdf_test_line(1, "a", "ab", 0, 10, 20, 20, 12)
  let old = {
    ..line,
    spans: [pdf_input_span("a", 0), pdf_input_span("b", 10)],
  }
  let expanded = { ..line, text: "abc", spans: [pdf_input_span("abc", 0)], }
  let (l, _, r, _) = pdf_preview_region(old, Some(expanded), 0.001)
  assert_true(l > 10 && l <= 20 && r >= 30)
  assert_eq(
    pdf_preview_region(expanded, Some(old), 0.001),
    pdf_preview_region(old, Some(expanded), 0.001),
  )
  let (x, _, u, _) = pdf_preview_region(old, None, 0.001)
  assert_true(x <= 0 && u >= 20)
}

///|
test "only join preview fragments that account for the complete draft" {
  let line = pdf_test_line(1, "a", "ab", 0, 10, 20, 20, 12)
  let first = { ..line, spans: [pdf_input_span("ab", 0)], }
  let last = {
    ..line,
    text: "只",
    trimmed_min_y: 0.0,
    baseline_y: 2.0,
    spans: [{ ..pdf_input_span("只", 0), baseline_y: 2.0, }],
  }
  let joined = pdf_preview_block(first, [first, last], "ab 只").unwrap()
  assert_eq(joined.spans.map(s => s.line_index), [0, 1])
  assert_eq(joined.trimmed_min_y, 0.0)
  assert_eq(pdf_preview_block(first, [first, last], "abc"), Some(first))
  assert_true(pdf_preview_block(first, [first, last], "") is None)
}

///|
test "PDF clicks, keyboard navigation and selection respect a shared wrap offset" {
  fn caret(offset : Int32, row : Int32, x : Double) -> PdfCaret {
    {
      offset,
      row,
      span: row,
      x,
      rect: { left: x, top: row.to_double() * 20, width: 0, height: 14, },
    }
  }
  let stops = [
    caret(0, 0, 0),
    caret(1, 0, 15),
    caret(2, 0, 30),
    caret(2, 1, 0),
    caret(3, 1, 12),
  ]
  let clicked = nearest_pdf_caret(stops, s => s.rect.distance_squared(1, 25)).unwrap()
  assert_eq(clicked.offset, 2)
  let focus = pdf_caret_at(stops, 2, Some(clicked.row)).unwrap()
  assert_eq(focus.row, 1)
  assert_eq(focus.navigate(stops, "End").unwrap().offset, 3)
  assert_eq(focus.navigate(stops, "Home").unwrap().offset, 2)
  assert_eq(stops[1].navigate(stops, "ArrowDown").unwrap().offset, 3)
  assert_eq(stops[4].navigate(stops, "ArrowUp").unwrap().offset, 1)
  assert_true(stops[0].navigate(stops, "ArrowUp") is None)
  let rects = pdf_selection_rects(stops, 1, 3)
  assert_eq(rects.map(r => r.width), [15.0, 12.0])
  assert_eq(rects.map(r => r.top), [0.0, 20.0])
}

///|
test "PDF device crop rounds outwards and clips the overhang at page edges" {
  let region : PdfRect = { left: 2.25, top: 0.5, width: 11.5, height: 14.1, }
  let crop = region.snap(14, 20)
  assert_eq(
    (crop.left, crop.top, crop.width, crop.height),
    (1.0, 0.0, 13.0, 16.0),
  )
}
