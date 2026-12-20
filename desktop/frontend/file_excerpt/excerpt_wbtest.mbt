///|
fn make_zip(entries : Array[(String, String)]) -> Bytes {
  let archive = @zip.Archive()
  for entry in entries {
    let bytes = @utf8.encode(entry.1)
    archive.insert(entry.0, bytes[:])
  }
  @zip.write(archive) catch {
    err => abort("failed to build fixture zip: \{err}")
  }
}

///|
fn parse_view_fixture(source : String) -> @workspace_file_ref.FileExcerptRef {
  @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    source,
    closed=true,
  ).unwrap()
}

///|
test "Option B focus matches exact phrases, spans across whitespace, preserves rich runs, and elides long paragraphs" {
  // Exact phrase with collapsed whitespace and case-insensitive fallback.
  let text_ws = "The   acceptance   window is 30 days."
  let span = match_focus_span(text_ws, Exact("acceptance window"))
  assert_eq(span, Some((6, 25)))
  assert_eq(text_ws.exact_view(start=6, end=25), "acceptance   window")

  // Span `start .. end` in Chinese with rich bold run split cleanly.
  let runs : Array[InlineRun] = [
    InlineRun::plain("甲方"),
    { ..InlineRun::plain("必须在 30 天内"), bold: true, },
    InlineRun::plain("提交报告并完成验收。"),
  ]
  let (projected, matched, clipped) = apply_focus_to_runs(
    runs,
    Some(Span(start="必须在 30 天内", end="完成验收")),
  )
  assert_true(matched)
  assert_false(clipped)
  let highlighted_text = projected
    .iter()
    .filter(r => r.highlight)
    .map(r => r.text)
    .join("")
  assert_eq(highlighted_text, "必须在 30 天内提交报告并完成验收")
  assert_true(projected.iter().any(r => r.highlight && r.bold))

  // Long paragraph with emoji surrogates gets intra-paragraph `…` elision around focus.
  let long_text = "前导说明🌙".repeat(45) +
    "关键条款：必须在 30 天内完成验收。" +
    "后续补充✨".repeat(45)
  let (elided, elided_match, was_clipped) = apply_focus_to_text(
    long_text,
    Some(Span(start="必须在 30 天内", end="完成验收")),
    max_chars=260,
  )
  assert_true(elided_match)
  assert_true(was_clipped)
  let joined = flatten_runs_text(elided)
  assert_true(joined.has_prefix("… "))
  assert_true(joined.has_suffix(" …"))
  assert_true(joined.contains("必须在 30 天内完成验收"))

  // Missing focus gracefully returns `matched = false` without failing.
  let (_, miss_match, _) = apply_focus_to_text(
    "Short body paragraph.",
    Some(Exact("does not exist")),
  )
  assert_false(miss_match)
}

///|
test "DOCX extractor parses only word/document.xml AST with headings, context, Option B focus, and fallback" {
  let document_xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
    #|  <w:body>
    #|    <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>01 交付与验收</w:t></w:r></w:p>
    #|    <w:p><w:r><w:t>本条款规定项目交付后的验收流程。</w:t></w:r></w:p>
    #|    <w:p><w:r><w:rPr><w:b/></w:rPr><w:t>必须在 30 天内</w:t></w:r><w:r><w:t>向甲方提交报告并完成验收。</w:t></w:r></w:p>
    #|    <w:p><w:r><w:t>逾期未验收视为自动通过。</w:t></w:r></w:p>
    #|    <w:tbl>
    #|      <w:tr><w:tc><w:p><w:r><w:t>阶段</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>周期</w:t></w:r></w:p></w:tc></w:tr>
    #|      <w:tr><w:tc><w:p><w:r><w:t>终验</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>30 天</w:t></w:r></w:p></w:tc></w:tr>
    #|    </w:tbl>
    #|  </w:body>
    #|</w:document>
  let bytes = make_zip([
    ("word/document.xml", document_xml),
    ("word/media/huge_unused.bin", "UNUSED_MEDIA"),
  ])

  let excerpt = parse_view_fixture(
    "path: artifact/proposal-v1.docx\nstart: /docx/body/p[3]\nfocus: 必须在 30 天内 .. 完成验收\ncontext: 1",
  )
  let result = extract_docx(bytes, excerpt)
  guard result is Ok(Document(blocks~, focus_matched=true, ..)) else {
    fail("expected matched docx document excerpt")
  }
  // Context before (p[2]), target (p[3]), context after (p[4]).
  assert_eq(blocks.length(), 3)
  assert_true(blocks[0] is Paragraph(target=false, ..))
  assert_true(blocks[1] is Paragraph(target=true, has_focus=true, ..))
  assert_true(blocks[2] is Paragraph(target=false, ..))

  // Graceful fallback when `focus` misses: target block stays highlighted!
  let miss_excerpt = parse_view_fixture(
    "path: artifact/proposal-v1.docx\nstart: p[3]\nfocus: 不存在的短语\ncontext: 0",
  )
  guard extract_docx(bytes, miss_excerpt)
    is Ok(Document(blocks=miss_blocks, focus_matched=false, ..)) else {
    fail("expected graceful fallback on focus miss")
  }
  assert_eq(miss_blocks.length(), 1)
  assert_true(miss_blocks[0] is Paragraph(target=true, has_focus=false, ..))

  // Heading anchor resolves heading + following prose.
  let heading_excerpt = parse_view_fixture(
    "path: artifact/proposal-v1.docx\nstart: heading:01 交付与验收\ncontext: 0",
  )
  guard extract_docx(bytes, heading_excerpt)
    is Ok(Document(blocks=h_blocks, ..)) else {
    fail("expected heading match")
  }
  assert_true(h_blocks.length() >= 2)
  assert_true(h_blocks[0] is Heading(level=1, target=true, ..))

  // Table cell anchor highlights target table row/col.
  let table_excerpt = parse_view_fixture(
    "path: artifact/proposal-v1.docx\nstart: /docx/body/t[1]/r[2]/c[2]\ncontext: 0",
  )
  guard extract_docx(bytes, table_excerpt)
    is Ok(
      Document(
        blocks=[
          DocTable(target=true, target_row=Some(2), target_col=Some(2), ..),
        ],
        ..
      ),
    ) else {
    fail("expected table cell highlight")
  }
}

///|
test "XLSX extractor reads only target sheet, preserves row 1 header, and highlights range" {
  let workbook_xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
    #|  <sheets>
    #|    <sheet name="季度汇总" sheetId="1" r:id="rId1"/>
    #|    <sheet name="明细" sheetId="2" r:id="rId2"/>
    #|  </sheets>
    #|</workbook>
  let rels_xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    #|  <Relationship Id="rId1" Target="worksheets/sheet1.xml"/>
    #|  <Relationship Id="rId2" Target="worksheets/sheet2.xml"/>
    #|</Relationships>
  let shared_xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
    #|  <si><t>区域</t></si>
    #|  <si><t>营收</t></si>
    #|  <si><t>华东</t></si>
    #|  <si><t>华南</t></si>
    #|</sst>
  let sheet1_xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
    #|  <sheetData>
    #|    <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>
    #|    <row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>100</v></c></row>
    #|    <row r="5"><c r="A5" t="s"><v>3</v></c><c r="B5"><v>250</v></c></row>
    #|  </sheetData>
    #|</worksheet>
  // Intentionally omit sheet2.xml to prove we never touch other sheets!
  let bytes = make_zip([
    ("xl/workbook.xml", workbook_xml),
    ("xl/_rels/workbook.xml.rels", rels_xml),
    ("xl/sharedStrings.xml", shared_xml),
    ("xl/worksheets/sheet1.xml", sheet1_xml),
  ])
  let excerpt = parse_view_fixture(
    "path: docs/sales.xlsx\nstart: 季度汇总!B5\nfocus: 250\ncontext: 1",
  )
  guard extract_xlsx(bytes, excerpt)
    is Ok(Sheet(sheet_name=Some("季度汇总"), rows~, focus_matched=true, ..)) else {
    fail("expected excel excerpt")
  }
  // Header row 1 preserved with ellipsis before row 4..5 window!
  assert_eq(rows[0].row_number, 1)
  assert_true(rows[0].is_header)
  let row5 = rows.iter().find_first(r => r.row_number == 5).unwrap()
  assert_true(row5.cells.iter().any(c => c.col == 2 && c.target && c.has_focus))
}

///|
test "PPTX extractor reads only target slide in presentation order" {
  let pres_xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
    #|  <p:sldIdLst>
    #|    <p:sldId id="256" r:id="rId2"/>
    #|    <p:sldId id="257" r:id="rId1"/>
    #|  </p:sldIdLst>
    #|</p:presentation>
  let rels_xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    #|  <Relationship Id="rId1" Target="slides/slide1.xml"/>
    #|  <Relationship Id="rId2" Target="slides/slide2.xml"/>
    #|</Relationships>
  let slide1_xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
    #|  <p:cSld><p:spTree>
    #|    <p:sp>
    #|      <p:nvSpPr><p:cNvPr id="2" name="Title"/><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr>
    #|      <p:txBody><a:p><a:r><a:t>Q4 Architecture</a:t></a:r></a:p></p:txBody>
    #|    </p:sp>
    #|    <p:sp>
    #|      <p:nvSpPr><p:cNvPr id="3" name="Body"/><p:nvPr/></p:nvSpPr>
    #|      <p:txBody><a:p><a:r><a:rPr b="1"/><a:t>Zero full-doc layout</a:t></a:r></a:p></p:txBody>
    #|    </p:sp>
    #|  </p:spTree></p:cSld>
    #|</p:sld>
  // Slide 2 in visual order maps to slide1.xml; slide2.xml intentionally omitted!
  let bytes = make_zip([
    ("ppt/presentation.xml", pres_xml),
    ("ppt/_rels/presentation.xml.rels", rels_xml),
    ("ppt/slides/slide1.xml", slide1_xml),
  ])
  let excerpt = parse_view_fixture(
    "path: artifact/deck-v1.pptx\nstart: slide[2]/shape[2]\nfocus: Zero full-doc layout",
  )
  guard extract_pptx(bytes, excerpt)
    is Ok(
      Document(
        blocks~,
        resolved_location=Some("Slide 2/2 · shape[2]"),
        focus_matched=true,
        ..
      ),
    ) else {
    fail("expected slide 2 shape 2 excerpt")
  }
  assert_eq(blocks.length(), 2)
  assert_true(blocks[0] is Heading(target=false, ..))
  assert_true(blocks[1] is Paragraph(target=true, has_focus=true, ..))
}

///|
test "Markdown, Code, CSV, PDF blocks, and image MIME allowlist work cleanly" {
  let md = "# Intro\n\nFirst paragraph.\n\n## Architecture\n\nThe **AST engine** avoids full rendering.\n\nTrailing note.\n"
  let md_ref = parse_view_fixture(
    "path: docs/design.md\nstart: heading:Architecture\nfocus: AST engine .. full rendering\ncontext: 1",
  )
  guard extract_markdown(md, md_ref)
    is Ok(Document(blocks=md_blocks, focus_matched=true, ..)) else {
    fail("expected markdown AST excerpt")
  }
  assert_true(
    md_blocks.iter().any(b => b is Paragraph(target=true, has_focus=true, ..)),
  )

  let code = "line1\nline2\nlet answer = compute(42)\nline4\nline5\n"
  let code_ref = parse_view_fixture(
    "path: src/app.mbt\nstart: L3\nfocus: compute(42)\ncontext: 1",
  )
  guard extract_code(code, code_ref) is Ok(Code(lines~, focus_matched=true, ..)) else {
    fail("expected code excerpt")
  }
  assert_eq(lines.length(), 3)
  assert_eq(lines[1].number, 3)
  assert_true(lines[1].target && lines[1].has_focus)

  let csv = "Name,Revenue,Growth\nNorth,120,12%\nSouth,240,18%\nWest,95,4%\n"
  let csv_ref = parse_view_fixture(
    "path: data/q4.csv\nstart: L3\nfocus: 240\ncontext: 0",
  )
  guard extract_csv(csv, csv_ref)
    is Ok(Sheet(rows=csv_rows, focus_matched=true, ..)) else {
    fail("expected csv excerpt")
  }
  // Row 1 header preserved even with context: 0.
  assert_eq(csv_rows[0].row_number, 1)
  assert_eq(csv_rows[1].row_number, 3)

  let pdf_ref = parse_view_fixture(
    "path: docs/paper.pdf\nstart: page[2]/b[2]\nfocus: 99.4% .. latency\ncontext: 1",
  )
  guard extract_pdf_blocks(pdf_ref, 2, 12, [
      "Header context block.", "Benchmark achieved 99.4% accuracy at 12ms latency.",
      "Closing context block.",
    ])
    is Ok(
      Document(
        blocks=pdf_blocks,
        resolved_location=Some("p. 2/12 · b[2]"),
        focus_matched=true,
        ..
      ),
    ) else {
    fail("expected pdf block excerpt")
  }
  assert_eq(pdf_blocks.length(), 3)
  assert_true(pdf_blocks[1] is Paragraph(target=true, has_focus=true, ..))

  // Image allowlist accepts PNG and rejects SVG/HTML binary payloads.
  let png_ref = parse_view_fixture("path: artifact/plot.png")
  assert_true(
    extract_excerpt_sync(
      BinaryPayload(data_base64="iVBORw0KGgo=", media_type="image/png"),
      png_ref,
    )
    is Ok(Some(Image(..))),
  )
  assert_true(
    extract_excerpt_sync(
      BinaryPayload(data_base64="PHN2Zz48L3N2Zz4=", media_type="image/svg+xml"),
      png_ref,
    )
    is Err(_),
  )
}
