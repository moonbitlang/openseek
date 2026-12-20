///|
test "parse_view decodes structured openseek-file view blocks and Option B focus" {
  let block =
    #|path: artifact/proposal-v1.docx
    #|start: /docx/body/p[12]
    #|end: /docx/body/p[13]
    #|focus: 必须在 30 天内 .. 完成验收
    #|context: 2
    #|caption: 验收条款
  let parsed = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    block,
    closed=true,
  ).unwrap()
  assert_eq(parsed.file.path, "artifact/proposal-v1.docx")
  assert_eq(parsed.file.name, "proposal-v1.docx")
  assert_true(parsed.file.kind is Document)
  assert_false(parsed.file.artifact)
  assert_eq(
    parsed.file.artifact_location(),
    Some(SessionArtifact("proposal-v1.docx")),
  )
  assert_eq(parsed.start, Some("/docx/body/p[12]"))
  assert_eq(parsed.end, Some("/docx/body/p[13]"))
  assert_eq(
    parsed.focus,
    Some(Span(start="必须在 30 天内", end="完成验收")),
  )
  assert_eq(parsed.context, Some(2))
  assert_eq(parsed.caption, Some("验收条款"))
  assert_eq(parsed.location_label(), Some("p[12]–p[13]"))
  assert_eq(
    parsed.open_target(),
    "artifact/proposal-v1.docx#paragraph=%2Fdocx%2Fbody%2Fp%5B12%5D",
  )

  // Round-trip through JSON transport.
  let round_tripped = @workspace_file_ref.parse_view_json(
    parsed.to_json().stringify(),
  ).unwrap()
  assert_eq(round_tripped, parsed)
}

///|
test "parse_view supports exact focus, Excel/PPTX/PDF/code open targets, and context clamping" {
  let excel = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: docs/sales.xlsx\nstart: 季度汇总!C5\nend: C8\nfocus: 120万\ncontext: 9",
    closed=true,
  ).unwrap()
  assert_eq(excel.focus, Some(Exact("120万")))
  assert_eq(excel.context, Some(4))
  assert_eq(excel.location_label(), Some("季度汇总!C5:C8"))
  assert_eq(
    excel.open_target(),
    "docs/sales.xlsx#sheet=%E5%AD%A3%E5%BA%A6%E6%B1%87%E6%80%BB&range=C5:C8",
  )

  let pptx = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: artifact/deck-v1.pptx\nstart: slide[3]/shape[2]\nend: shape[4]",
    closed=true,
  ).unwrap()
  assert_eq(pptx.location_label(), Some("Slide 3 · shape[2]–shape[4]"))
  assert_eq(pptx.open_target(), "artifact/deck-v1.pptx#slide=3")

  let pdf = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: docs/report.pdf\nstart: page[2]/b[3]",
    closed=true,
  ).unwrap()
  assert_eq(pdf.location_label(), Some("p. 2 · b[3]"))
  assert_eq(pdf.open_target(), "docs/report.pdf#page=2")

  let code = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: src/main.mbt\nstart: L42-L50\nfocus: 0..<n",
    closed=true,
  ).unwrap()
  // Literal `..` without surrounding spaces stays Exact, not Span.
  assert_eq(code.focus, Some(Exact("0..<n")))
  assert_eq(code.open_target(), "src/main.mbt#L42")

  let heading = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: docs/review.docx\nstart: heading:01 阅读与引用",
    closed=true,
  ).unwrap()
  assert_eq(heading.location_label(), Some("01 阅读与引用"))
  assert_eq(
    heading.open_target(),
    "docs/review.docx#heading=01%20%E9%98%85%E8%AF%BB%E4%B8%8E%E5%BC%95%E7%94%A8",
  )
}

///|
test "parse_view rejects unclosed, unsafe, duplicate, or malformed view fences" {
  assert_true(
    @workspace_file_ref.parse_view(
      @workspace_file_ref.ViewFenceLanguage,
      "path: docs/a.md",
      closed=false,
    )
    is None,
  )
  for
    invalid in [
      "", "docs/a.md", "start: L10", "path: ../secret.md", "path: /etc/passwd", "path: file:///tmp/a.md",
      "path: docs/a.md\nend: L20", "path: docs/a.md\npath: docs/b.md", "path: docs/a.md\nunknown: 1",
      "path: docs/a.md\ncontext: -1", "path: docs/a.md\ncontext: abc",
    ] {
    assert_true(
      @workspace_file_ref.parse_view(
        @workspace_file_ref.ViewFenceLanguage,
        invalid,
        closed=true,
      )
      is None,
    )
  }
}

///|
test "markdown_parts projects openseek-file view as a non-artifact file card" {
  let parts = @workspace_file_ref.markdown_parts(
    "Lead\n\n```openseek-file view\npath: artifact/report-v1.docx\nstart: p[3]\n```\n\nTail",
  )
  assert_eq(parts.length(), 3)
  assert_true(
    parts[1]
    is File(
      { path: "artifact/report-v1.docx", artifact: false, kind: Document, .. },
    ),
  )
}
