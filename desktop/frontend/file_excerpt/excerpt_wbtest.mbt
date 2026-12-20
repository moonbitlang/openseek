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
test "open_target and format_location localize labels and never leak raw AST indices" {
  let docx_p = parse_view_fixture(
    "path: artifact/proposal.docx\nstart: /docx/body/p[12]",
  )
  assert_eq(
    open_target(docx_p),
    "artifact/proposal.docx#paragraph=%2Fdocx%2Fbody%2Fp%5B12%5D",
  )
  assert_eq(initial_location(docx_p), None)

  let xlsx = parse_view_fixture(
    "path: reports/q1.xlsx\nstart: 'Q1 Sales'!B5:D8",
  )
  assert_eq(open_target(xlsx), "reports/q1.xlsx#sheet=Q1%20Sales&range=B5%3AD8")
  assert_eq(
    format_location(@i18n.SimplifiedChinese, initial_location(xlsx).unwrap()),
    "Q1 Sales!B5:D8",
  )

  let pptx = parse_view_fixture("path: deck.pptx\nstart: slide[2]/shape[3]")
  assert_eq(open_target(pptx), "deck.pptx#slide=2")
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
test "Option B focus matches exact/span phrases, preserves runs, and elides long paragraphs" {
  let text_ws = "The   acceptance   window is 30 days."
  assert_eq(
    match_focus_span(text_ws, Exact("acceptance window")),
    Some((6, 25)),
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

  let long_text = "前导说明🌙".repeat(45) +
    "关键条款：必须在 30 天内完成验收。" +
    "后续补充✨".repeat(45)
  let (elided, elided_match, was_clipped) = apply_focus_to_text(
    long_text,
    Some(Span(start="必须在 30 天内", end="完成验收")),
    max_chars=260,
  )
  assert_true(elided_match && was_clipped)
  let joined = flatten_runs(elided)
  assert_true(joined.has_prefix("… ") && joined.has_suffix(" …"))
  assert_true(joined.contains("必须在 30 天内完成验收"))
}

///|
test "DOCX, XLSX, and PPTX extractors reuse office.mbt cleanly" {
  // DOCX via @docx2html
  let doc_xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
    #|  <w:body>
    #|    <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>01 交付与验收</w:t></w:r></w:p>
    #|    <w:p><w:r><w:t>前导说明。</w:t></w:r></w:p>
    #|    <w:p><w:r><w:rPr><w:b/></w:rPr><w:t>必须在 30 天内</w:t></w:r><w:r><w:t>完成验收。</w:t></w:r></w:p>
    #|    <w:p><w:r><w:t>后续说明。</w:t></w:r></w:p>
    #|  </w:body>
    #|</w:document>
  let docx_bytes = make_zip([("word/document.xml", doc_xml)])
  let docx_ref = parse_view_fixture(
    "path: artifact/proposal.docx\nstart: /docx/body/p[3]\nfocus: 必须在 30 天内 .. 完成验收\ncontext: 1",
  )
  guard extract_docx(docx_bytes, docx_ref)
    is Ok(Document(blocks~, focus_matched=true, location=None, ..)) else {
    fail("docx match")
  }
  assert_eq(blocks.length(), 3)
  assert_true(
    !blocks[0].target &&
    blocks[1].target &&
    blocks[1].has_focus &&
    !blocks[2].target,
  )

  // Focus miss falls back to whole-block target highlight.
  let miss_ref = parse_view_fixture(
    "path: artifact/proposal.docx\nstart: p[3]\nfocus: 不存在\ncontext: 0",
  )
  guard extract_docx(docx_bytes, miss_ref)
    is Ok(Document(blocks=miss_blocks, focus_matched=false, ..)) else {
    fail("docx fallback")
  }
  assert_eq(miss_blocks.length(), 1)
  assert_true(miss_blocks[0].target && !miss_blocks[0].has_focus)

  // XLSX via @mbtexcel
  let wb = @mbtexcel.new_workbook()
  ignore(wb.add_sheet("季度汇总") catch { _ => abort("add_sheet") })
  ignore(wb.set_cell("季度汇总", "A1", "区域") catch { _ => abort("A1") })
  ignore(wb.set_cell("季度汇总", "B1", "营收") catch { _ => abort("B1") })
  ignore(wb.set_cell("季度汇总", "A5", "华南") catch { _ => abort("A5") })
  ignore(wb.set_cell_int("季度汇总", "B5", 250) catch { _ => abort("B5") })
  let xlsx_bytes = @mbtexcel.write(wb) catch { _ => abort("write") }
  let xlsx_ref = parse_view_fixture(
    "path: docs/sales.xlsx\nstart: 季度汇总!B5\nfocus: 250\ncontext: 1",
  )
  guard extract_xlsx(xlsx_bytes, xlsx_ref)
    is Ok(Sheet(sheet_name=Some("季度汇总"), rows~, focus_matched=true, ..)) else {
    fail("xlsx")
  }
  assert_eq(rows[0].row_number, 1)
  assert_true(
    rows
    .iter()
    .any(r => {
      r.row_number == 5 && r.cells.iter().any(c => c.target && c.has_focus)
    }),
  )

  // PPTX via @pptx_pres (`Presentation::open` + `slide_at`)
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
      Document(
        blocks=p_blocks,
        location=Some(SlideLocation(page=2, total=Some(2))),
        focus_matched=true,
        ..
      ),
    ) else {
    fail("pptx")
  }
  assert_eq(p_blocks.length(), 2)
  assert_true(
    !p_blocks[0].target && p_blocks[1].target && p_blocks[1].has_focus,
  )
}

///|
test "Markdown, Code, CSV, PDF blocks, and image MIME allowlist work cleanly" {
  let md = "# Intro\n\nFirst.\n\n## 架构设计\n\n核心 **AST 引擎** 跳过整份排版。\n"
  let md_ref = parse_view_fixture(
    "path: docs/design.md\nstart: heading:架构设计\nfocus: AST 引擎 .. 整份排版\ncontext: 1",
  )
  guard extract_markdown(md, md_ref)
    is Ok(Document(focus_matched=true, location=None, ..)) else {
    fail("md")
  }

  let code = "///|\npub fn calc(x : Int32) -> Int32 {\n  let y = x * 2\n  y + 1\n}\n"
  let code_ref = parse_view_fixture(
    "path: src/calc.mbt\nstart: L3-L4\nfocus: x * 2\ncontext: 1",
  )
  guard extract_code(code, code_ref)
    is Ok(
      Code(
        lines~,
        location=Some(LineLocation(start=3, end=4)),
        focus_matched=true,
        ..
      ),
    ) else {
    fail("code")
  }
  assert_true(
    lines
    .iter()
    .any(l => {
      l.number == 3 &&
      l.target &&
      l.has_focus &&
      l.runs.iter().any(r => r.syntax_class is Some(_))
    }),
  )

  let csv = "name,score\nalpha,10\nbeta,42\n"
  let csv_ref = parse_view_fixture(
    "path: data/scores.csv\nstart: L3\nfocus: 42\ncontext: 0",
  )
  guard extract_csv(csv, csv_ref) is Ok(Sheet(rows~, focus_matched=true, ..)) else {
    fail("csv")
  }
  assert_eq(rows.length(), 2)

  let pdf_ref = parse_view_fixture(
    "path: docs/spec.pdf\nstart: page[2]/b[2]\nfocus: target",
  )
  guard extract_pdf_blocks(pdf_ref, 2, 5, [
      "First block.", "Second target block.",
    ])
    is Ok(
      Document(
        location=Some(PdfLocation(page=2, total=Some(5))),
        focus_matched=true,
        ..
      ),
    ) else {
    fail("pdf")
  }

  // Raster image allowlist blocks SVG/HTML payloads.
  let svg_ref = parse_view_fixture("path: artifact/bad.svg")
  assert_true(
    extract_excerpt_sync(
      BinaryPayload(data_base64="PHN2Zz4=", media_type="image/svg+xml"),
      svg_ref,
    )
    is Err(_),
  )
  let png_ref = parse_view_fixture(
    "path: artifact/chart.png\ncaption: 趋势图",
  )
  assert_true(
    extract_excerpt_sync(
      BinaryPayload(data_base64="iVBORw0KGgo=", media_type="image/png"),
      png_ref,
    )
    is Ok(Some(Image(alt="趋势图", ..))),
  )
}
