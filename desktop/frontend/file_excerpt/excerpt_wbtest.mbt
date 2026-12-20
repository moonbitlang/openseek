///|
fn make_zip(entries : Array[(String, String)]) -> Bytes {
  let archive = @zip.Archive()
  for entry in entries {
    archive.insert(entry.0, @utf8.encode(entry.1)[:])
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
test "open_target matches office_location & opener contracts, and format_location localizes cleanly" {
  // DOCX paragraph & heading deep links parse cleanly via @office_location.parse
  let docx_p = parse_view_fixture(
    "path: artifact/proposal.docx\nstart: /docx/body/p[12]",
  )
  let docx_p_url = open_target(docx_p)
  assert_eq(
    docx_p_url, "artifact/proposal.docx#paragraph=%2Fdocx%2Fbody%2Fp%5B12%5D",
  )
  assert_true(
    @office_location.parse(docx_p_url) is Some({ target: WordParagraph(_), .. }),
  )
  assert_eq(initial_location(docx_p), None)

  let docx_h = parse_view_fixture(
    "path: artifact/proposal.docx\nstart: heading:01 Overview",
  )
  assert_true(
    @office_location.parse(open_target(docx_h))
    is Some({ target: WordHeading(_), .. }),
  )

  // DOCX table anchor returns bare path (office-viewer has no table selectors)
  let docx_t = parse_view_fixture(
    "path: artifact/proposal.docx\nstart: /docx/body/t[1]/r[2]/c[3]",
  )
  assert_eq(open_target(docx_t), "artifact/proposal.docx")

  // XLSX absolute $ cell refs & multi-apostrophe sheet names normalize cleanly
  let xlsx = parse_view_fixture(
    "path: reports/q1.xlsx\nstart: 'Bob''s & Joe''s'!$B$5:$D$8",
  )
  let xlsx_url = open_target(xlsx)
  assert_true(
    @office_location.parse(xlsx_url)
    is Some({ target: ExcelRange(sheet="Bob's & Joe's", range="B5:D8"), .. }),
  )
  assert_eq(
    format_location(@i18n.SimplifiedChinese, initial_location(xlsx).unwrap()),
    "Bob's & Joe's!B5:D8",
  )

  // Resolved canonical sheet name overrides case-mismatched / sheetless XLSX refs
  let xlsx_sheetless = parse_view_fixture("path: reports/q1.xlsx\nstart: b5:d8")
  let resolved_url = open_target(
    xlsx_sheetless,
    resolved_location=SheetLocation(sheet=Some("Q1 Sales"), range="B5:D8"),
  )
  assert_true(
    @office_location.parse(resolved_url)
    is Some({ target: ExcelRange(sheet="Q1 Sales", range="B5:D8"), .. }),
  )

  // Multi-line code / Markdown deep-link emits single-line #L{start} for openers
  let code_range = parse_view_fixture("path: src/budget.mbt\nstart: L4-L6")
  assert_eq(open_target(code_range), "src/budget.mbt#L4")

  let pptx = parse_view_fixture("path: deck.pptx\nstart: slide[2]/shape[3]")
  assert_eq(open_target(pptx), "deck.pptx#slide=2")
  assert_true(
    @office_location.parse(open_target(pptx))
    is Some({ target: PowerPointSlide(2), .. }),
  )
  assert_eq(
    format_location(
      @i18n.SimplifiedChinese,
      SlideLocation(page=2, total=Some(5)),
    ),
    "第 2/5 页",
  )
  assert_eq(
    format_location(@i18n.English, SlideLocation(page=2, total=Some(5))),
    "Slide 2/5",
  )

  let pdf = parse_view_fixture("path: docs/spec.pdf\nstart: page[2]/b[1]")
  assert_eq(open_target(pdf), "docs/spec.pdf#page=2")
  assert_true(
    @office_location.parse(open_target(pdf)) is Some({ target: PdfPage(2), .. }),
  )
  assert_eq(
    format_location(@i18n.SimplifiedChinese, PdfLocation(page=2, total=Some(2))),
    "第 2/2 页",
  )
  assert_eq(
    format_location(@i18n.English, PdfLocation(page=2, total=Some(2))),
    "Page 2/2",
  )

  assert_eq(
    format_location(@i18n.SimplifiedChinese, LineLocation(start=4, end=6)),
    "第 4–6 行",
  )
  assert_eq(
    format_location(@i18n.English, LineLocation(start=4, end=6)),
    "Lines 4–6",
  )
  assert_eq(
    format_location(@i18n.SimplifiedChinese, LineLocation(start=4, end=4)),
    "第 4 行",
  )
  assert_eq(
    format_location(@i18n.English, LineLocation(start=4, end=4)),
    "Line 4",
  )
}

///|
test "Option B focus matches exact/span phrases, rejects prefix truncation, and bounds long spans" {
  let text_ws = "The   acceptance   window is 30 days."
  assert_eq(
    match_focus_span(text_ws, Exact("acceptance window")),
    Some((6, 25)),
  )

  // Span where end matches a strict prefix of start must NOT truncate start.
  assert_eq(
    match_focus_span("Alpha beta gamma.", Span(start="Alpha beta", end="Alpha")),
    None,
  )

  let runs = [
    InlineRun::plain("甲方"),
    InlineRun::plain("必须在 30 天内", bold=true),
    InlineRun::plain("提交报告并完成验收。"),
  ]
  let (projected, matched, clipped) = apply_focus_to_runs(
    runs,
    Some(Span(start="必须在 30 天内", end="完成验收")),
  )
  assert_true(matched && !clipped)
  assert_eq(
    projected.iter().filter(r => r.highlight).map(r => r.text).join(""),
    "必须在 30 天内提交报告并完成验收",
  )
  assert_true(projected.iter().any(r => r.highlight && r.bold))

  // Long focus span exceeding max_chars must stay bounded by max_chars (+ ellipses).
  let huge_text = "START " + "中".repeat(900) + " END"
  let (bounded, bounded_match, bounded_clipped) = apply_focus_to_text(
    huge_text,
    Some(Span(start="START", end="END")),
    max_chars=120,
  )
  assert_true(bounded_match && bounded_clipped)
  assert_true(flatten_runs(bounded).length() <= 130)
}

///|
test "DOCX, XLSX, and PPTX extractors handle empty spacers, large tables, shapes, and strict errors" {
  // DOCX via @docx_pkg: range ending on empty spacer paragraph preserves interior paragraphs
  let doc_xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
    #|  <w:body>
    #|    <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>01 交付与验收</w:t></w:r></w:p>
    #|    <w:p><w:r><w:t>前导说明。</w:t></w:r></w:p>
    #|    <w:p><w:r><w:rPr><w:b/></w:rPr><w:t>必须在 30 天内</w:t></w:r><w:r><w:t>完成验收。</w:t></w:r></w:p>
    #|    <w:p><w:r><w:t>   </w:t></w:r></w:p>
    #|    <w:p><w:r><w:t>后续说明。</w:t></w:r></w:p>
    #|  </w:body>
    #|</w:document>
  let docx_bytes = make_zip([("word/document.xml", doc_xml)])
  let docx_ref = parse_view_fixture(
    "path: artifact/proposal.docx\nstart: /docx/body/p[2]\nend: /docx/body/p[4]\nfocus: 必须在 30 天内 .. 完成验收\ncontext: 0",
  )
  guard extract_docx(docx_bytes, docx_ref)
    is Ok({ inner: Document(blocks~, focus_matched=true, location=None, ..), }) else {
    fail("docx range across empty spacer")
  }
  // p[2] and p[3] are both kept as target blocks despite p[4] being empty!
  assert_eq(blocks.length(), 2)
  assert_true(blocks[0].target && blocks[1].target && blocks[1].has_focus)

  // DOCX 12-row table targeted at row 11 keeps row 11 in the windowed DocTable
  let tbl_xml = StringBuilder()
  tbl_xml.write_string(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body><w:tbl><w:tr><w:tc><w:p><w:r><w:t>Item</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Value</w:t></w:r></w:p></w:tc></w:tr>",
  )
  for r in 2..<=12 {
    tbl_xml.write_string(
      "<w:tr><w:tc><w:p><w:r><w:t>Row-\{r}</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Val-\{r}</w:t></w:r></w:p></w:tc></w:tr>",
    )
  }
  tbl_xml.write_string("</w:tbl></w:body></w:document>")
  let table_docx = make_zip([("word/document.xml", tbl_xml.to_string())])
  let table_ref = parse_view_fixture(
    "path: artifact/table.docx\nstart: /docx/body/t[1]/r[11]/c[2]\nfocus: Val-11",
  )
  guard extract_docx(table_docx, table_ref)
    is Ok({ inner: Document(blocks=tbl_blocks, focus_matched=true, ..), }) else {
    fail("docx deep table row")
  }
  assert_true(
    tbl_blocks
    .iter()
    .any(b => {
      match b.kind {
        DocTable(rows~, target_row=Some(11), target_col=Some(2), ..) =>
          rows.iter().any(pair => pair.0 == 11)
        _ => false
      }
    }),
  )

  // XLSX via @mbtexcel with O(1) lookup and reversed-range rejection
  let wb = @mbtexcel.new_workbook()
  ignore(wb.add_sheet("季度汇总") catch { _ => abort("add_sheet") })
  ignore(wb.set_cell("季度汇总", "A1", "区域") catch { _ => abort("A1") })
  ignore(wb.set_cell("季度汇总", "B1", "营收") catch { _ => abort("B1") })
  ignore(wb.set_cell("季度汇总", "A5", "华南") catch { _ => abort("A5") })
  ignore(wb.set_cell_int("季度汇总", "B5", 250) catch { _ => abort("B5") })
  let xlsx_bytes = @mbtexcel.write(wb) catch { _ => abort("write") }
  let xlsx_ref = parse_view_fixture(
    "path: docs/sales.xlsx\nstart: 季度汇总!$B$5\nfocus: 250\ncontext: 1",
  )
  guard extract_xlsx(xlsx_bytes, xlsx_ref)
    is Ok(
      {
        inner: Sheet(
          sheet_name=Some("季度汇总"),
          rows~,
          focus_matched=true,
          ..
        ),
      },
    ) else {
    fail("xlsx")
  }
  assert_eq(rows[0].row_number, 1)
  assert_true(
    extract_xlsx(
      xlsx_bytes,
      parse_view_fixture("path: docs/sales.xlsx\nstart: 季度汇总!C8:C5"),
    )
    is Err(_),
  )

  // PPTX via @pptx_pres (`Presentation::open` + `slide_at`) and strict shape bounds
  let pres = @pptx_pres.Presentation::new() catch { _ => abort("pptx new") }
  ignore(
    pres
    .add_title_content_slide_mut()
    .title("First Slide")
    .body("Overview")
    .finish_mut() catch {
      _ => abort("slide 1")
    },
  )
  ignore(
    pres
    .add_title_content_slide_mut()
    .title("Q4 Plan")
    .body("Key milestone")
    .finish_mut() catch {
      _ => abort("slide 2")
    },
  )
  let saved = pres.save() catch { _ => abort("pptx save") }
  let pptx_bytes = Bytes::makei(saved.length(), i => saved[i])
  let pptx_ref = parse_view_fixture(
    "path: artifact/deck.pptx\nstart: slide[2]/shape[2]\nfocus: Key milestone",
  )
  guard extract_pptx(pptx_bytes, pptx_ref)
    is Ok(
      {
        inner: Document(
          blocks=p_blocks,
          location=Some(SlideLocation(page=2, total=Some(2))),
          focus_matched=true,
          ..
        ),
      },
    ) else {
    fail("pptx")
  }
  assert_eq(p_blocks.length(), 2)
  assert_true(
    !p_blocks[0].target && p_blocks[1].target && p_blocks[1].has_focus,
  )
  // Out-of-range shape and cross-slide end must return Err
  assert_true(
    extract_pptx(
      pptx_bytes,
      parse_view_fixture("path: artifact/deck.pptx\nstart: slide[2]/shape[99]"),
    )
    is Err(_),
  )
  assert_true(
    extract_pptx(
      pptx_bytes,
      parse_view_fixture(
        "path: artifact/deck.pptx\nstart: slide[1]/shape[1]\nend: slide[2]/shape[2]",
      ),
    )
    is Err(_),
  )
}

///|
test "Markdown line anchors, CodeSnippet focus, CRLF, CSV safety, and base64/binary guards" {
  // Markdown line-anchored excerpt (`locs=true`) selects the actual lines, not block 0!
  let md = "# Intro\n\nFirst paragraph.\n\n## Second Section\n\nTarget line 7 text.\n\n```mbt\nlet answer = 42\n```\n"
  let md_line_ref = parse_view_fixture(
    "path: docs/design.md\nstart: L7\nfocus: Target line 7\ncontext: 0",
  )
  guard extract_markdown(md, md_line_ref)
    is Ok({ inner: Document(blocks=md_blocks, focus_matched=true, ..), }) else {
    fail("md line anchor")
  }
  assert_eq(md_blocks.length(), 1)
  assert_true(md_blocks[0].kind.plain_text().contains("Target line 7"))
  assert_true(
    extract_markdown(md, parse_view_fixture("path: docs/design.md\nstart: L99"))
    is Err(_),
  )

  // Markdown CodeSnippet target highlights inline focus cleanly
  let md_code_ref = parse_view_fixture(
    "path: docs/design.md\nstart: L9-L11\nfocus: answer = 42\ncontext: 0",
  )
  guard extract_markdown(md, md_code_ref)
    is Ok({ inner: Document(blocks=code_blocks, focus_matched=true, ..), }) else {
    fail("md code snippet focus")
  }
  assert_true(code_blocks[0].has_focus)

  // Windows CRLF code file has zero trailing \r; empty file & reversed range return Err;
  // target-first budget never clips target lines when context is non-zero.
  let crlf_code = "line1\r\nline2\r\nline3\r\nline4\r\n"
  guard extract_code(
      crlf_code,
      parse_view_fixture("path: src/a.mbt\nstart: L2-L3\ncontext: 1"),
    )
    is Ok({ inner: Code(lines=crlf_lines, ..), }) else {
    fail("crlf code")
  }
  assert_true(crlf_lines.iter().all(l => !flatten_runs(l.runs).contains("\r")))
  assert_true(
    extract_code("", parse_view_fixture("path: src/empty.mbt")) is Err(_),
  )
  assert_true(
    extract_code(crlf_code, parse_view_fixture("path: src/a.mbt\nstart: L4-L2"))
    is Err(_),
  )

  // 24 target lines with context: 2 must keep all 24 target lines (truncated == false)
  let big_code = Array::makei(40, i => "let v\{i} = \{i}").join("\n")
  guard extract_code(
      big_code,
      parse_view_fixture("path: src/big.mbt\nstart: L10-L33\ncontext: 2"),
    )
    is Ok({ inner: Code(lines=big_lines, truncated=false, ..), }) else {
    fail("target-first code budget")
  }
  assert_eq(big_lines.length(), 24)
  assert_eq(big_lines[0].number, 10)
  assert_eq(big_lines[23].number, 33)

  // CSV: CRLF, emoji non-BMP cell, out-of-bounds row returns Err (no panic!), sheet prefix rejected
  let csv = "name,emoji,score\r\nalpha,🚀,10\r\nbeta,🎉,42\r\n"
  guard extract_csv(
      csv,
      parse_view_fixture(
        "path: data/scores.csv\nstart: L3\nfocus: 🎉\ncontext: 0",
      ),
    )
    is Ok({ inner: Sheet(rows=csv_rows, focus_matched=true, ..), }) else {
    fail("csv emoji")
  }
  assert_eq(csv_rows.length(), 2)
  assert_true(
    extract_csv(
      csv,
      parse_view_fixture("path: data/scores.csv\nstart: L10\ncontext: 1"),
    )
    is Err(_),
  )
  assert_true(
    extract_csv(
      csv,
      parse_view_fixture("path: data/scores.csv\nstart: Sheet1!A1:B2"),
    )
    is Err(_),
  )

  // Malformed base64 returns Err (never throws JS exception), and TextPayload rejects binary exts
  assert_true(
    extract_excerpt_sync(
      BinaryPayload(
        data_base64="!!!not-base64!!!",
        media_type="application/octet-stream",
      ),
      parse_view_fixture("path: artifact/bad.docx"),
    )
    is Err(_),
  )
  assert_true(
    extract_excerpt_sync(
      BinaryPayload(data_base64="not valid!\"<>", media_type="image/png"),
      parse_view_fixture("path: artifact/bad.png"),
    )
    is Err(_),
  )
  assert_true(
    extract_excerpt_sync(
      TextPayload("raw pdf text"),
      parse_view_fixture("path: docs/a.pdf"),
    )
    is Err(_),
  )
  assert_true(
    extract_excerpt_sync(
      BinaryPayload(data_base64="PHN2Zz4=", media_type="image/svg+xml"),
      parse_view_fixture("path: artifact/bad.svg"),
    )
    is Err(_),
  )
  assert_true(
    extract_excerpt_sync(
      BinaryPayload(data_base64="iVBORw0KGgo=", media_type="image/png"),
      parse_view_fixture("path: artifact/chart.png\ncaption: 趋势图"),
    )
    is Ok(Some({ inner: Image(alt="趋势图", ..), })),
  )
}
