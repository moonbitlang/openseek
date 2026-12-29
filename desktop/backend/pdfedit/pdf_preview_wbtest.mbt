///|
async test "preview joins only fragments accounting for the entire input" {
  let doc = @pdf.pdf_read_document_from_bytes(
    @fs.read_binary("../e2e/fixtures/office/two-pages.pdf"),
  )
  guard pdf_blocks(doc) is Ok([first, second, ..]) else { fail("fixture") }
  let parts = [first, second]
  let joined = first.line.text + " " + second.line.text
  guard pdf_preview(b"", first, parts, joined)
    is PdfTextPreview(block=Some(block), ..) else {
    fail("joined preview")
  }
  assert_eq(block.spans.map(s => s.line_index), [0, 1])
  assert_eq(block.bounds.1, second.line.bounds.1)
  assert_eq(pdf_preview_parts(first, parts, joined + "x").length(), 1)
  assert_true(pdf_preview_parts(first, parts, "").is_empty())
}

///|
async test "preview skips unchanged glyphs across merged runs and covers deleted ink" {
  let doc = @pdf.pdf_read_document_from_bytes(
    @fs.read_binary("../e2e/fixtures/office/two-pages.pdf"),
  )
  guard pdf_blocks(doc) is Ok([full, ..]) else { fail("fixture") }
  let s = full.line.spans[0]
  let raw = full.raw.spans[0]
  // The draft merges two original runs, then appends the last character.
  let stop = s.carets.length() - 2
  let x = s.carets[stop].1
  let runs = [
    for (i, j) in [(0, 1), (1, stop)] => {
      let offset = s.carets[i].0
      let text = s.text[offset:s.carets[j].0].to_owned()
      let carets = [ for (k, pos) in s.carets[i:j + 1] => (k - offset, pos) ]
      { ..s, text, carets, }
    }
  ]
  let prefix = {
    ..full,
    line: { ..full.line, spans: runs, },
    raw: { ..full.raw, spans: runs.map(run => { ..raw, text: run.text, }), },
  }
  let rect = pdf_preview_region(prefix, [full])
  assert_true(
    rect.0 > full.line.bounds.0 && rect.0 <= x && rect.2 >= full.line.bounds.2,
  )
  assert_eq(pdf_preview_region(full, [prefix]), rect)
  let deleted = pdf_preview_region(full, [])
  assert_true(
    deleted.0 <= full.line.bounds.0 && deleted.2 >= full.line.bounds.2,
  )
}
