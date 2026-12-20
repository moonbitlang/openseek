///|
test "parse_view accepts Option B docx excerpt with anchor and open_target" {
  let body =
    #|path: artifact/proposal-v1.docx
    #|start: /docx/body/p[12]
    #|end: /docx/body/p[13]
    #|focus: 必须在 30 天内 .. 完成验收
    #|context: 2
    #|caption: 验收条款
  guard @workspace_file_ref.parse_view("openseek-file view", body, closed=true)
    is Some(parsed) else {
    fail("expected valid view")
  }
  assert_eq(parsed.file.path, "artifact/proposal-v1.docx")
  assert_eq(parsed.file.artifact_path(), Some("proposal-v1.docx"))
  assert_false(parsed.file.artifact)
  assert_true(parsed.file.kind is Document)
  assert_eq(
    parsed.focus,
    Some(Span(start="必须在 30 天内", end="完成验收")),
  )
  assert_eq(parsed.context, Some(2))
  assert_eq(parsed.anchor(), Some(DocxParagraph(start=12, end=13)))
  assert_eq(
    parsed.open_target(),
    "artifact/proposal-v1.docx#paragraph=%2Fdocx%2Fbody%2Fp%5B12%5D",
  )
  assert_eq(parsed.location_label(), Some("p[12]–p[13]"))
  assert_true(!parsed.cache_key().is_empty())
}

///|
test "parse_view builds anchors and open_targets for xlsx, pptx, pdf, md, and code" {
  guard @workspace_file_ref.parse_view(
      "openseek-file view",
      "path: reports/q1.xlsx\nstart: 'Q1 Sales'!B5:D8",
      closed=true,
    )
    is Some(xlsx) else {
    fail("xlsx")
  }
  assert_eq(
    xlsx.anchor(),
    Some(
      SheetRange(
        sheet=Some("Q1 Sales"),
        r1=5,
        c1=2,
        r2=8,
        c2=4,
        range_ref="B5:D8",
      ),
    ),
  )
  assert_eq(
    xlsx.open_target(),
    "reports/q1.xlsx#sheet=Q1%20Sales&range=B5%3AD8",
  )

  guard @workspace_file_ref.parse_view(
      "openseek-file view",
      "path: deck.pptx\nstart: slide[3]/shape[2]",
      closed=true,
    )
    is Some(pptx) else {
    fail("pptx")
  }
  assert_eq(
    pptx.anchor(),
    Some(Slide(slide=3, shape_start=Some(2), shape_end=None)),
  )
  assert_eq(pptx.open_target(), "deck.pptx#slide=3")
  assert_eq(pptx.location_label(), Some("Slide 3 · shape[2]"))

  guard @workspace_file_ref.parse_view(
      "openseek-file view",
      "path: spec.pdf\nstart: page[4]/b[2]\nend: b[3]",
      closed=true,
    )
    is Some(pdf) else {
    fail("pdf")
  }
  assert_eq(
    pdf.anchor(),
    Some(PdfPage(page=4, block_start=Some(2), block_end=Some(3))),
  )
  assert_eq(pdf.open_target(), "spec.pdf#page=4")

  guard @workspace_file_ref.parse_view(
      "openseek-file view",
      "path: src/main.mbt\nstart: L10-L18",
      closed=true,
    )
    is Some(code) else {
    fail("code")
  }
  assert_eq(code.anchor(), Some(Lines(start=10, end=18)))
  assert_eq(code.open_target(), "src/main.mbt#L10-L18")
  assert_eq(code.location_label(), Some("L10–L18"))
}

///|
test "parse_view rejects unclosed, unknown keys, traversal, and clamps context" {
  assert_eq(
    @workspace_file_ref.parse_view(
      "openseek-file view",
      "path: a.docx",
      closed=false,
    ),
    None,
  )
  assert_eq(
    @workspace_file_ref.parse_view(
      "openseek-file view",
      "path: ../secret.txt",
      closed=true,
    ),
    None,
  )
  assert_eq(
    @workspace_file_ref.parse_view(
      "openseek-file view",
      "path: a.md\nbogus: 1",
      closed=true,
    ),
    None,
  )
  guard @workspace_file_ref.parse_view(
      "openseek-file view",
      "path: a.md\ncontext: 99",
      closed=true,
    )
    is Some(clamped) else {
    fail("clamped")
  }
  assert_eq(clamped.context, Some(@workspace_file_ref.MaxExcerptContext))
}

///|
test "markdown_parts degrades closed view fence to regular file card" {
  let md =
    #|Intro
    #|
    #|```openseek-file view
    #|path: artifact/report.docx
    #|start: p[2]
    #|```
  let parts = @workspace_file_ref.markdown_parts(md)
  assert_eq(parts.length(), 2)
  assert_true(parts[1] is File(f) && f.path == "artifact/report.docx")
}
