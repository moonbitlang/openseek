///|
test "parse_view parses Option B fields, clamps context, and rejects invalid fences" {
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
  assert_eq(parsed.caption, Some("验收条款"))
  assert_true(!parsed.cache_key().is_empty())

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
test "markdown_parts preserves closed view fence as Excerpt with clean location_summary" {
  let md =
    // language = markdown
    #|Intro
    #|
    #|```openseek-file view
    #|path: artifact/report.docx
    #|start: p[2]
    #|caption: 评审结论
    #|```
  let parts = @workspace_file_ref.markdown_parts(md)
  assert_eq(parts.length(), 2)
  guard parts[1] is Excerpt(excerpt) else { fail("expected Excerpt part") }
  assert_eq(excerpt.file.path, "artifact/report.docx")
  assert_eq(excerpt.start, Some("p[2]"))
  assert_eq(excerpt.caption, Some("评审结论"))
  // Raw DOCX paragraph index is not leaked in static cards.
  assert_eq(excerpt.location_summary(), None)
}

///|
test "FileExcerptRef::location_summary formats clean user-facing labels" {
  let check = (body : String, expected : String?) => {
    guard @workspace_file_ref.parse_view(
        "openseek-file view",
        body,
        closed=true,
      )
      is Some(excerpt) else {
      fail("parse_view failed for \{body}")
    }
    assert_eq(excerpt.location_summary(), expected)
  }
  check(
    "path: artifact/sales.xlsx\nstart: 季度汇总!a4:d8",
    Some("季度汇总 A4:D8"),
  )
  check(
    "path: artifact/sales.xlsx\nstart: 'Q1''s Data'!$B$5:$D$8",
    Some("Q1's Data B5:D8"),
  )
  check(
    "path: artifact/sales.xlsx\nstart: 'Bob''s & Joe''s'!$b$5\nend: $d$8",
    Some("Bob's & Joe's B5:D8"),
  )
  check("path: artifact/sales.xlsx\nstart: B5:A2", None)
  // Reject interior whitespace, empty sheet prefix, and malformed unquoted `!` prefixes.
  check("path: artifact/sales.xlsx\nstart: A 5", None)
  check("path: artifact/sales.xlsx\nstart: A 05", None)
  check("path: artifact/sales.xlsx\nstart: !A1:B2", None)
  check("path: artifact/sales.xlsx\nstart: ''!A1:B2", None)
  check("path: artifact/sales.xlsx\nstart: 'Bad'Name'!A1:B2", None)
  check(
    "path: artifact/sales.xlsx\nstart: '📊 Q1''s'!$A$1:$B$2",
    Some("📊 Q1's A1:B2"),
  )
  check("path: artifact/sales.xlsx\nstart: Sheet1!A4:Sheet1!D8", None)
  check("path: data/metrics.csv\nstart: !A1:B2", None)
  check("path: data/metrics.csv\nstart: $A$2:$C$5", Some("A2:C5"))
  check(
    "path: docs/deck.pptx\nstart: slide[2]/shape[1]\nend: shape[3]",
    Some("Slide 2"),
  )
  check("path: docs/deck.pptx\nstart: SLIDE:2", Some("Slide 2"))
  check("path: docs/deck.pptx\nstart: SLIDE=2", Some("Slide 2"))
  check("path: docs/report.pdf\nstart: page[3]/b[2]", Some("Page 3"))
  check("path: docs/report.pdf\nstart: PAGE:3", Some("Page 3"))
  check("path: docs/report.pdf\nstart: PAGE=3", Some("Page 3"))
  check("path: docs/report.pdf\nstart: P3", Some("Page 3"))
  check(
    "path: docs/spec.md\nstart: HEADING: Architecture",
    Some("Architecture"),
  )
  check("path: docs/spec.md\nstart: HEADING: 📊", Some("📊"))
  check("path: src/budget.mbt\nstart: 📊", None)
  check(
    "path: docs/plan.docx\nstart: /DOCX/BODY/HEADING: Summary",
    Some("Summary"),
  )
  check("path: src/budget.mbt\nstart: L4\nend: L6", Some("L4–L6"))
  check("path: data/metrics.csv\nstart: A2:C5", Some("A2:C5"))
  check("path: artifact/chart.png\nstart: L1\ncaption: 趋势图", None)
}

///|
test "FileExcerptRef::parse_anchor covers structural variants cleanly" {
  let parse = (body : String) => {
    @workspace_file_ref.parse_view("openseek-file view", body, closed=true)
    .unwrap()
    .parse_anchor()
  }
  assert_eq(
    parse("path: docs/plan.docx\nstart: /docx/body/p[2]\nend: p[4]"),
    Some(DocxParagraph(start=2, end=4)),
  )
  assert_eq(
    parse("path: docs/plan.docx\nstart: /docx/body/t[1]/r[2]/c[3]"),
    Some(DocxTable(table=1, row=Some(2), col=Some(3))),
  )
  assert_eq(
    parse("path: docs/spec.md\nstart: b[2]\nend: b[5]"),
    Some(BlockRange(start=2, end=5)),
  )
  assert_eq(
    parse("path: docs/deck.pptx\nstart: slide[2]/shape[1]\nend: shape[3]"),
    Some(Slide(slide=2, shape_start=Some(1), shape_end=Some(3))),
  )
  assert_eq(
    parse("path: docs/report.pdf\nstart: page[3]/b[2]\nend: b[4]"),
    Some(PdfPage(page=3, block_start=Some(2), block_end=Some(4))),
  )
  // Overflow, out-of-bounds Excel grid, non-positive/inverted ranges, cross-page/slide end, and blank quoted sheets reject cleanly.
  assert_eq(parse("path: src/budget.mbt\nstart: L999999999999"), None)
  assert_eq(parse("path: docs/deck.pptx\nstart: slide[999999999999]"), None)
  assert_eq(parse("path: docs/report.pdf\nstart: page[999999999999]"), None)
  assert_eq(parse("path: src/budget.mbt\nstart: L0"), None)
  assert_eq(parse("path: src/budget.mbt\nstart: L6-L4"), None)
  assert_eq(parse("path: src/budget.mbt\nstart: L6\nend: L4"), None)
  assert_eq(
    parse(
      "path: docs/deck.pptx\nstart: slide[1]/shape[1]\nend: slide[2]/shape[2]",
    ),
    None,
  )
  assert_eq(
    parse("path: docs/report.pdf\nstart: page[1]/b[1]\nend: page[2]/b[2]"),
    None,
  )
  assert_eq(parse("path: artifact/sales.xlsx\nstart: '   '!A1:B2"), None)
  assert_eq(
    parse("path: artifact/sales.xlsx\nstart: XFD1048576"),
    Some(
      SheetRange(
        sheet=None,
        r1=1048576,
        c1=16384,
        r2=1048576,
        c2=16384,
        range_ref="XFD1048576",
      ),
    ),
  )
  assert_eq(parse("path: artifact/sales.xlsx\nstart: XFE1"), None)
  assert_eq(parse("path: artifact/sales.xlsx\nstart: A1048577"), None)
  assert_eq(parse("path: artifact/sales.xlsx\nstart: AAAA1"), None)
  assert_true(
    @workspace_file_ref.parse_view(
      "openseek-file view",
      "path: src/budget.mbt\nstart: L1\ncontext: 999999999999",
      closed=true,
    )
    is None,
  )
}
