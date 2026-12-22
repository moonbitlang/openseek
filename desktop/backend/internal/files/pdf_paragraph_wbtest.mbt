///|
async test "paragraph isolation rejects unknown IDs and ranges that do not identify text" {
  let doc = @pdf.pdf_read_document_from_bytes(
    @fs.read_binary("../e2e/fixtures/office/two-pages.pdf"),
  )
  let page = doc.pdf_of_pages([1])
  guard extract_protocol_pdf_lines(page) is Ok([line, ..]) else {
    fail("missing text")
  }
  assert_true(pdf_isolate_paragraph(page, line) is Some(_))
  for
    id in [
      "new-format", "p1:s1:o3-3:l0", "p1:s0:o0-3:l0", "p1:s0:o3-2:l0", "p1:s0:o3-999999:l0",
    ] {
    assert_true(
      pdf_isolate_paragraph(page, {
        ..line,
        source: [{ ..line.source[0], id, }],
      })
      is None,
    )
  }
  assert_true(
    pdf_isolate_paragraph(page, { ..line, text: "unrelated", }) is None,
  )
}
