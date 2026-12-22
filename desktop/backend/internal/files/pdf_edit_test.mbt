///|
fn plain_line_edit_payload(
  path : String,
  expected_sig : String,
  page : Int32,
  line_id : String,
  expected_text : String,
  replacement_text : String,
) -> @protocol.EditPdfTextPayload {
  {
    path,
    expected_sig,
    page,
    source: [{ id: line_id, text: expected_text, }],
    segments: [{ span_index: Some(0), text: replacement_text, }],
    wrap_width_user: None,
    line_leading_user: None,
  }
}

///|
async test "inspect_pdf_text and edit_pdf_text atomically rewrite text and track signatures" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-edit-")
  defer @fs.remove(dir, recursive=true)
  let fixture_bytes = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  let pdf_path = "\{dir}/report.pdf"
  @fs.write_binary(pdf_path, fixture_bytes, create_mode=CreateOrTruncate)
  let uri_path = @pathx.Path(@fs.realpath(pdf_path))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  let inspected = @files.inspect_pdf_text({ path: uri_path, })
  guard inspected is PdfTextLines(sig=initial_sig, lines~) else {
    fail("expected PdfTextLines from two-pages.pdf")
  }
  assert_eq(lines.length(), 4)
  assert_eq(lines[0].text, "OpenSeek PDF preview")
  assert_true(lines[0].editable)
  assert_true(!lines[0].spans[0].font_family.is_empty())
  assert_eq(lines[0].spans[0].text_color, Some("#000000"))
  assert_true(!lines[0].spans.is_empty())
  let draft = plain_line_edit_payload(
    uri_path,
    initial_sig,
    2,
    lines[2].line_id(),
    lines[2].text,
    "Draft on page two",
  )
  guard @files.edit_pdf_text(ReplaceText(draft), preview=true)
    is PdfTextPreview(data_base64=preview, lines=preview_lines) else {
    fail("expected a one-page preview")
  }
  let preview_pdf = @pdf.pdf_read_document_from_bytes(@base64.decode(preview))
  assert_eq(preview_pdf.endpage(), 1)
  assert_eq(preview_lines[0].text, "Draft on page two")
  assert_eq(@fs.read_binary(pdf_path), fixture_bytes)
  assert_true(
    lines[0].baseline_y >= lines[0].min_y &&
    lines[0].baseline_y <= lines[0].max_y,
  )
  let saved = @files.edit_pdf_text(
    ReplaceText(
      plain_line_edit_payload(
        uri_path,
        initial_sig,
        1,
        lines[0].line_id(),
        "OpenSeek PDF preview",
        "OpenSeek PDF edited",
      ),
    ),
    allow_system_fonts=false,
  )
  guard saved is PdfTextSaved(data_base64~, sig=new_sig, lines=updated_lines) else {
    fail("expected PdfTextSaved")
  }
  assert_true(new_sig != initial_sig)
  assert_eq(updated_lines.length(), 4)
  assert_eq(updated_lines[0].text, "OpenSeek PDF edited")
  assert_eq(updated_lines[1].text, "Selectable first page text")
  assert_eq(updated_lines[2].text, "Second page selection")
  // Disk read via read_file must return identical bytes and the exact new_sig
  match @files.read_file({ path: uri_path, root: None, max_bytes: None, }) {
    BinaryContent(
      data_base64=disk_b64,
      media_type="application/pdf",
      sig=disk_sig,
    ) => {
      assert_eq(disk_b64, data_base64)
      assert_eq(disk_sig, new_sig)
    }
    _ => fail("expected updated PDF BinaryContent on disk")
  }
  // Stale expected_sig must refuse with PdfTextConflict without altering disk bytes
  let disk_before_conflict = @fs.read_binary(pdf_path)
  assert_eq(
    @files.edit_pdf_text(ReplaceText(draft), preview=true),
    PdfTextConflict(current_sig=Some(new_sig)),
  )
  let conflict = @files.edit_pdf_text(
    ReplaceText(
      plain_line_edit_payload(
        uri_path,
        initial_sig,
        1,
        updated_lines[0].line_id(),
        "OpenSeek PDF edited",
        "Should Not Overwrite",
      ),
    ),
    allow_system_fonts=false,
  )
  assert_eq(conflict, PdfTextConflict(current_sig=Some(new_sig)))
  assert_eq(@fs.read_binary(pdf_path), disk_before_conflict)
}

///|
async test "inspect_pdf_text and edit_pdf_text cleanly refuse encrypted PDFs and missing glyphs" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-edit-refuse-")
  defer @fs.remove(dir, recursive=true)
  let encrypted_bytes = @fs.read_binary("../e2e/fixtures/office/encrypted.pdf")
  let enc_path = "\{dir}/encrypted.pdf"
  @fs.write_binary(enc_path, encrypted_bytes, create_mode=CreateOrTruncate)
  let enc_uri = @pathx.Path(@fs.realpath(enc_path))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  assert_eq(@files.inspect_pdf_text({ path: enc_uri, }), PdfTextEncrypted)

  let plain_bytes = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  let plain_path = "\{dir}/plain.pdf"
  @fs.write_binary(plain_path, plain_bytes, create_mode=CreateOrTruncate)
  let plain_uri = @pathx.Path(@fs.realpath(plain_path))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  guard @files.inspect_pdf_text({ path: plain_uri, })
    is PdfTextLines(sig~, lines~) else {
    fail("expected PdfTextLines")
  }
  // Standard-14 Helvetica lacks CJK glyphs; with allow_system_fonts=false and no extra_fonts it must refuse cleanly
  let missing = @files.edit_pdf_text(
    ReplaceText(
      plain_line_edit_payload(
        plain_uri,
        sig,
        1,
        lines[0].line_id(),
        "OpenSeek PDF preview",
        "中文测试",
      ),
    ),
    allow_system_fonts=false,
  )
  assert_true(missing is PdfTextRefused(..))
  assert_eq(@fs.read_binary(plain_path), plain_bytes)
}

///|
async test "edit_pdf_text keeps mixed CJK-Latin edits as one visual line across repeated saves" {
  let has_cjk_system_font = (@fs.exists(
      "/System/Library/Fonts/Hiragino Sans GB.ttc",
    ) catch {
      _ => false
    }) ||
    (@fs.exists("/System/Library/Fonts/Supplemental/Songti.ttc") catch {
      _ => false
    }) ||
    (@fs.exists("/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc") catch {
      _ => false
    }) ||
    (@fs.exists("C:/Windows/Fonts/msyh.ttc") catch { _ => false })
  if !has_cjk_system_font {
    return
  }
  let dir = @fs.tmpdir(prefix="openseek-pdf-cjk-edit-")
  defer @fs.remove(dir, recursive=true)
  let fixture_bytes = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  let pdf_path = "\{dir}/curry_howard.pdf"
  @fs.write_binary(pdf_path, fixture_bytes, create_mode=CreateOrTruncate)
  let uri_path = @pathx.Path(@fs.realpath(pdf_path))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  guard @files.inspect_pdf_text({ path: uri_path, })
    is PdfTextLines(sig=sig0, lines=lines0) else {
    fail("expected initial PdfTextLines")
  }
  assert_eq(lines0.length(), 4)
  // 1. Replace English title with Chinese "证明即构造" using real system CJK font
  guard @files.edit_pdf_text(
      ReplaceText(
        plain_line_edit_payload(
          uri_path,
          sig0,
          1,
          lines0[0].line_id(),
          "OpenSeek PDF preview",
          "证明即构造",
        ),
      ),
    )
    is PdfTextSaved(sig=sig1, lines=lines1, ..) else {
    fail("expected PdfTextSaved on edit 1")
  }
  assert_eq(lines1.length(), 4)
  assert_eq(lines1[0].text, "证明即构造")
  // 2. Replace "构造" with "term" -> must remain ONE visual line "证明即term"
  guard @files.edit_pdf_text(
      ReplaceText(
        plain_line_edit_payload(
          uri_path,
          sig1,
          1,
          lines1[0].line_id(),
          "证明即构造",
          "证明即term",
        ),
      ),
    )
    is PdfTextSaved(sig=sig2, lines=lines2, ..) else {
    fail("expected PdfTextSaved on edit 2")
  }
  assert_eq(lines2.length(), 4)
  assert_eq(lines2[0].text, "证明即term")
  // 3. Edit the same mixed line again: "证明即term" -> "证明即lambda"
  guard @files.edit_pdf_text(
      ReplaceText(
        plain_line_edit_payload(
          uri_path,
          sig2,
          1,
          lines2[0].line_id(),
          "证明即term",
          "证明即lambda",
        ),
      ),
    )
    is PdfTextSaved(sig=sig3, lines=lines3, ..) else {
    fail("expected PdfTextSaved on edit 3")
  }
  assert_eq(lines3.length(), 4)
  assert_eq(lines3[0].text, "证明即lambda")
  // 4. Edit a subsequent line on the same page right afterward
  guard @files.edit_pdf_text(
      ReplaceText(
        plain_line_edit_payload(
          uri_path,
          sig3,
          1,
          lines3[1].line_id(),
          "Selectable first page text",
          "类型系统与构造证明",
        ),
      ),
    )
    is PdfTextSaved(lines=lines4, ..) else {
    fail("expected PdfTextSaved on edit 4")
  }
  assert_eq(lines4.length(), 4)
  assert_eq(lines4[0].text, "证明即lambda")
  assert_eq(lines4[1].text, "类型系统与构造证明")
}

///|
async test "edit_pdf_text ignores metadata-only ctime and mtime drift when disk bytes are unchanged" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-edit-meta-")
  defer @fs.remove(dir, recursive=true)
  let fixture_bytes = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  let pdf_path = "\{dir}/report.pdf"
  @fs.write_binary(pdf_path, fixture_bytes, create_mode=CreateOrTruncate)
  let uri_path = @pathx.Path(@fs.realpath(pdf_path))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  guard @files.read_file({ path: uri_path, root: None, max_bytes: None, })
    is BinaryContent(media_type="application/pdf", sig=sig0, ..) else {
    fail("expected initial PDF read")
  }
  guard @files.inspect_pdf_text({ path: uri_path, })
    is PdfTextLines(lines=lines0, ..) else {
    fail("expected initial PdfTextLines")
  }
  // Simulate Spotlight / iCloud / Finder / touch updating inode timestamps
  // without altering a single byte of the PDF content on disk
  @async.sleep(15)
  @fs.write_binary(pdf_path, fixture_bytes, create_mode=CreateOrTruncate)
  let drifted = @files.stat_files({ paths: [uri_path], })
  guard drifted.stats is [{ signature: Present(drifted_sig), .. }] &&
    drifted_sig != sig0 else {
    fail("expected filesystem metadata stamp to drift")
  }
  // Edit #1 with expected_sig=sig0 must succeed because PDF content SHA-256 matches
  let saved1 = @files.edit_pdf_text(
    ReplaceText(
      plain_line_edit_payload(
        uri_path,
        sig0,
        1,
        lines0[0].line_id(),
        "OpenSeek PDF preview",
        "OpenSeek PDF after drift",
      ),
    ),
    allow_system_fonts=false,
  )
  guard saved1 is PdfTextSaved(sig=sig1, lines=lines1, ..) else {
    fail(
      "expected PdfTextSaved despite metadata-only drift, got \{saved1.to_json().stringify()}",
    )
  }
  // Drift metadata a second time right after Edit #1's atomic save
  let edited1_bytes = @fs.read_binary(pdf_path)
  @async.sleep(15)
  @fs.write_binary(pdf_path, edited1_bytes, create_mode=CreateOrTruncate)
  let saved2 = @files.edit_pdf_text(
    ReplaceText(
      plain_line_edit_payload(
        uri_path,
        sig1,
        1,
        lines1[1].line_id(),
        "Selectable first page text",
        "Second edit without false conflict",
      ),
    ),
    allow_system_fonts=false,
  )
  guard saved2 is PdfTextSaved(lines=lines2, ..) else {
    fail(
      "expected second PdfTextSaved despite metadata drift, got \{saved2.to_json().stringify()}",
    )
  }
  assert_eq(lines2[0].text, "OpenSeek PDF after drift")
  assert_eq(lines2[1].text, "Second edit without false conflict")
}

///|
async test "inspect_pdf_text extracts exact CSS hex colors from ICCBased cs/scn and preserves absent Pattern colors" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-colourspace-")
  defer @fs.remove(dir, recursive=true)
  let pdf_name = (s : String) => @pdfcore.pdf_name_of_bytes(@utf8.encode(s))
  let doc = @pdf.pdf_document_empty()
  let helv = @pdf.PdfFont::PdfFontStandard({
    font: PdfHelvetica,
    encoding: PdfWinAnsiEncoding,
  })
  let font_num = doc.write_font(helv)
  let icc_stream_num = doc.add_object(
    @pdfsyntax.pdf_stream(
      PdfDictionary([
        (pdf_name("/N"), PdfInteger(3)),
        (pdf_name("/Alternate"), PdfNameObject(pdf_name("/DeviceRGB"))),
        (pdf_name("/Length"), PdfInteger(0)),
      ]),
      StreamGot(b""),
    ),
  )
  let ops : Array[@pdfcontent.PdfContentOp] = [
    Op_BT,
    Op_Tf(pdf_name("/F1"), 14.0),
    Op_Tm({ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 72.0, f: 740.0, }),
    Op_Tj(b"Implicit Black"),
    Op_ET,
    Op_q,
    Op_cs(pdf_name("/CsSrgb")),
    Op_scn([29.0 / 255.0, 78.0 / 255.0, 216.0 / 255.0]),
    Op_BT,
    Op_Tf(pdf_name("/F1"), 14.0),
    Op_Tm({ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 72.0, f: 710.0, }),
    Op_Tj(b"Typst Blue Heading"),
    Op_ET,
    Op_scn([1.0, 1.0, 1.0]),
    Op_BT,
    Op_Tf(pdf_name("/F1"), 14.0),
    Op_Tm({ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 72.0, f: 680.0, }),
    Op_Tj(b"White Banner Text"),
    Op_ET,
    Op_Q,
    Op_cs(pdf_name("/Pattern")),
    Op_scnName(pdf_name("/P1"), []),
    Op_BT,
    Op_Tf(pdf_name("/F1"), 14.0),
    Op_Tm({ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 72.0, f: 650.0, }),
    Op_Tj(b"Pattern Heading"),
    Op_ET,
    Op_BT,
    Op_Tf(pdf_name("/F1"), 14.0),
    Op_Tm({ a: 0.0, b: 1.0, c: -1.0, d: 0.0, e: 100.0, f: 100.0, }),
    Op_Tj(b"Rotated label"),
    Op_ET,
  ]
  let stream_num = doc.add_object(@pdf.pdf_content_stream_of_ops(ops))
  let blank = @pdfpage.pdf_page_blank(@pdfgeom.paper_a4)
  let resources = @pdfsyntax.PdfObject::PdfDictionary([
    (
      pdf_name("/Font"),
      PdfDictionary([(pdf_name("/F1"), PdfIndirect(font_num))]),
    ),
    (
      pdf_name("/ColorSpace"),
      PdfDictionary([
        (
          pdf_name("/CsSrgb"),
          PdfArray([
            PdfNameObject(pdf_name("/ICCBased")),
            PdfIndirect(icc_stream_num),
          ]),
        ),
      ]),
    ),
  ])
  let page = { ..blank, content: [PdfIndirect(stream_num)], resources, }
  let pt_num = doc.add_pagetree([page])
  ignore(doc.add_root(pt_num, []))
  let pdf_bytes = @pdf.pdf_write_document(doc)
  let pdf_path = "\{dir}/colourspace.pdf"
  @fs.write_binary(pdf_path, pdf_bytes, create_mode=CreateOrTruncate)
  let uri_path = @pathx.Path(@fs.realpath(pdf_path))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  guard @files.inspect_pdf_text({ path: uri_path, }) is PdfTextLines(lines~, ..) else {
    fail("expected PdfTextLines")
  }
  assert_eq(lines.length(), 5)
  assert_false(lines[4].editable)
  assert_eq(lines[0].spans[0].text_color, Some("#000000"))
  assert_eq(lines[1].spans[0].text_color, Some("#1d4ed8"))
  assert_eq(lines[2].spans[0].text_color, Some("#ffffff"))
  assert_eq(lines[3].spans[0].text_color, None)
}

///|
async test "edit_pdf_text preserves per-span rich typography across wrapped paragraphs and supports restore_data_base64 undo/redo" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-rich-reflow-")
  defer @fs.remove(dir, recursive=true)
  let pdf_name = (s : String) => @pdfcore.pdf_name_of_bytes(@utf8.encode(s))
  let doc = @pdf.pdf_document_empty()
  let helv = @pdf.PdfFont::PdfFontStandard({
    font: PdfHelvetica,
    encoding: PdfWinAnsiEncoding,
  })
  let cour = @pdf.PdfFont::PdfFontStandard({
    font: PdfCourier,
    encoding: PdfWinAnsiEncoding,
  })
  let helv_num = doc.write_font(helv)
  let cour_num = doc.write_font(cour)
  // Two wrapped prose lines in a 180pt column with an inline 9pt monospace span:
  // Line 0 (y=720): "Write statement with " (11pt Helv gray) + "theorem" (9pt Cour white) + " to name"
  // Line 1 (y=704): "it; kernel checks proof validity."
  let ops : Array[@pdfcontent.PdfContentOp] = [
    Op_BT,
    Op_rg(0.65, 0.70, 0.78),
    Op_Tf(pdf_name("/F1"), 11.0),
    Op_Tm({ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 72.0, f: 720.0, }),
    Op_Tj(b"Write statement with "),
    Op_rg(1.0, 1.0, 1.0),
    Op_Tf(pdf_name("/F2"), 9.0),
    Op_Tj(b"theorem"),
    Op_rg(0.65, 0.70, 0.78),
    Op_Tf(pdf_name("/F1"), 11.0),
    Op_Tj(b" to name"),
    Op_Tm({ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 72.0, f: 704.0, }),
    Op_Tj(b"it; kernel checks proof validity."),
    Op_ET,
  ]
  let stream_num = doc.add_object(@pdf.pdf_content_stream_of_ops(ops))
  let blank = @pdfpage.pdf_page_blank(@pdfgeom.paper_a4)
  let resources = @pdfsyntax.PdfObject::PdfDictionary([
    (
      pdf_name("/Font"),
      PdfDictionary([
        (pdf_name("/F1"), PdfIndirect(helv_num)),
        (pdf_name("/F2"), PdfIndirect(cour_num)),
      ]),
    ),
  ])
  let page = { ..blank, content: [PdfIndirect(stream_num)], resources, }
  let pt_num = doc.add_pagetree([page])
  ignore(doc.add_root(pt_num, []))
  let orig_bytes = @pdf.pdf_write_document(doc)
  let pdf_path = "\{dir}/lean_para.pdf"
  @fs.write_binary(pdf_path, orig_bytes, create_mode=CreateOrTruncate)
  let uri_path = @pathx.Path(@fs.realpath(pdf_path))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()

  guard @files.inspect_pdf_text({ path: uri_path, })
    is PdfTextLines(sig=sig0, lines=blocks0) else {
    fail("expected PdfTextLines")
  }
  assert_eq(blocks0.length(), 1)
  let para = blocks0[0]
  assert_true(para.is_multiline_paragraph)
  assert_eq(para.source.length(), 2)
  assert_eq(para.spans.length(), 4)
  assert_true(!para.spans[0].is_monospace)
  assert_true(para.spans[1].is_monospace)
  assert_eq(para.spans[1].font_size_user, 9.0)
  assert_eq(para.spans[1].text_color, Some("#ffffff"))
  assert_eq(para.spans[0].carets.length(), para.spans[0].text.length() + 1)
  assert_eq(para.spans[1].carets.length(), 8)
  assert_true(
    (para.spans[1].carets[1].1 - para.spans[1].min_x - 5.4).abs() < 0.001,
  )

  // Lengthen prose span 2 (" to name" -> " to give a descriptive orem identifier for ")
  // so it reflows cleanly within `para.wrap_width_user` while keeping `theorem` 9pt monospace
  // and keeping `"orem"` 11pt proportional!
  let edit : @protocol.EditPdfTextPayload = {
    path: uri_path,
    expected_sig: sig0,
    page: 1,
    source: para.source,
    segments: [
      { span_index: Some(0), text: para.spans[0].text, },
      { span_index: Some(1), text: "theorem", },
      {
        span_index: Some(2),
        text: " to give a descriptive orem identifier for ",
      },
      { span_index: Some(3), text: "it; kernel checks proof validity.", },
    ],
    wrap_width_user: Some(para.wrap_width_user),
    line_leading_user: Some(para.line_leading_user),
  }
  guard @files.edit_pdf_text(
      ReplaceText(edit),
      preview=true,
      allow_system_fonts=false,
    )
    is PdfTextPreview(lines=preview_lines, ..) else {
    fail("expected rich preview")
  }
  assert_eq(@fs.read_binary(pdf_path), orig_bytes)
  let edited = @files.edit_pdf_text(ReplaceText(edit), allow_system_fonts=false)
  guard edited is PdfTextSaved(data_base64=edited_b64, sig=sig1, lines=blocks1) else {
    fail("expected PdfTextSaved for rich paragraph edit")
  }
  assert_eq(blocks1.length(), 1)
  assert_eq(preview_lines, blocks1)
  assert_true(blocks1[0].source.length() >= 3)
  let mono_spans = [ for s in blocks1[0].spans if s.is_monospace => s ]
  assert_eq(mono_spans.length(), 1)
  assert_eq(mono_spans[0].text.trim(), "theorem")
  assert_eq(mono_spans[0].font_size_user, 9.0)
  for s in blocks1[0].spans {
    if s.text.contains("orem") && !s.text.contains("theorem") {
      assert_true(!s.is_monospace)
      assert_eq(s.font_size_user, 11.0)
    }
  }

  // Undo via `restore_data_base64` back to `orig_bytes`
  let undone = @files.edit_pdf_text(
    RestoreSnapshot(
      path=uri_path,
      expected_sig=sig1,
      data_base64=@base64.encode(orig_bytes),
    ),
    allow_system_fonts=false,
  )
  guard undone is PdfTextSaved(sig=sig2, lines=blocks2, ..) else {
    fail("expected PdfTextSaved on Undo restore")
  }
  assert_eq(@fs.read_binary(pdf_path), orig_bytes)
  assert_eq(blocks2.length(), 1)
  assert_eq(blocks2[0].source.length(), 2)
  assert_eq(blocks2[0].text, para.text)

  // Redo via `restore_data_base64` forward to `edited_b64`
  let redone = @files.edit_pdf_text(
    RestoreSnapshot(path=uri_path, expected_sig=sig2, data_base64=edited_b64),
    allow_system_fonts=false,
  )
  guard redone is PdfTextSaved(lines=blocks3, ..) else {
    fail("expected PdfTextSaved on Redo restore")
  }
  assert_eq(blocks3.length(), 1)
  assert_eq(blocks3[0].text, blocks1[0].text)
}

///|
async test "preview drafts are isolated and cached pages match fresh inspection after a save" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-cache-")
  defer @fs.remove(dir, recursive=true)
  let file = "\{dir}/draft.pdf"
  let original = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  @fs.write_binary(file, original, create_mode=CreateOrTruncate)
  let path = @pathx.Path(@fs.realpath(file))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  guard @files.inspect_pdf_text({ path, }) is PdfTextLines(sig~, lines~) else {
    fail("inspect")
  }
  let edit = plain_line_edit_payload(
    path,
    sig,
    2,
    lines[2].line_id(),
    lines[2].text,
    "Final",
  )
  for text in ["Discard", "Final"] {
    guard @files.edit_pdf_text(
        ReplaceText({ ..edit, segments: [{ span_index: Some(0), text, }], }),
        preview=true,
      )
      is PdfTextPreview(lines=page, ..) else {
      fail("preview")
    }
    assert_eq(page[0].text, text)
  }
  guard @files.edit_pdf_text(ReplaceText(edit))
    is PdfTextSaved(sig=next, lines=saved, ..) else {
    fail("save")
  }
  assert_eq(saved[2].text, "Final")
  assert_eq(saved[0], lines[0])
  guard @files.inspect_pdf_text({ path, }) is PdfTextLines(lines=fresh, ..) else {
    fail("reopen")
  }
  assert_eq(saved, fresh)
  let subsequent = plain_line_edit_payload(
    path,
    next,
    1,
    fresh[0].line_id(),
    fresh[0].text,
    "Another",
  )
  assert_true(
    @files.edit_pdf_text(ReplaceText(subsequent), preview=true)
    is PdfTextPreview(..),
  )
  @fs.write_binary(file, original, create_mode=CreateOrTruncate)
  assert_true(
    @files.edit_pdf_text(ReplaceText(subsequent), preview=true)
    is PdfTextConflict(..),
  )
  assert_true(
    @files.edit_pdf_text(ReplaceText(subsequent)) is PdfTextConflict(..),
  )
  assert_eq(@fs.read_binary(file), original)
}

///|
async test "paragraph previews lay out just the edited block and preserve neighboring text in the painted page" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-layout-")
  defer @fs.remove(dir, recursive=true)
  let file = "\{dir}/paragraphs.pdf"
  let original = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  @fs.write_binary(file, original, create_mode=CreateOrTruncate)
  let path = @pathx.Path(@fs.realpath(file))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  guard @files.inspect_pdf_text({ path, }) is PdfTextLines(sig~, lines~) else {
    fail("inspect")
  }
  for index in [2, 3, 0, 1] {
    let line = lines[index]
    for text in ["Short", "A much longer draft", "", "Next"] {
      let edit = plain_line_edit_payload(
        path,
        sig,
        line.page,
        line.line_id(),
        line.text,
        text,
      )
      guard @files.edit_pdf_text(
          ReplaceText(edit),
          preview=true,
          allow_system_fonts=false,
        )
        is PdfTextPreview(data_base64~, lines=layout) else {
        fail("preview")
      }
      let painted = @pdf.pdf_read_document_from_bytes(
        @base64.decode(data_base64),
      )
      assert_eq(painted.endpage(), 1)
      let blocks = @textedit.inspect_page_text_blocks(painted, 1)
      let neighbor = lines[if index % 2 == 0 { index + 1 } else { index - 1 }]
      assert_true(blocks.any(b => b.text == neighbor.text))
      if text.is_empty() {
        assert_true(layout.is_empty())
        assert_eq(blocks.length(), 1)
      } else {
        assert_eq(layout.map(b => b.text), [text])
        assert_eq(blocks.length(), 2)
        assert_eq(blocks[index % 2].text, text)
        assert_eq(blocks[index % 2].baseline_origin.y, line.baseline_y)
      }
    }
  }
  assert_eq(@fs.read_binary(file), original)
}

///|
async test "a restore with an evicted digest rejects equal-size replacements preserving mtime" {
  let dir = @pathx.Path(@fs.tmpdir(prefix="openseek-audit-")).resolve()
  defer @fs.remove(dir.to_string(), recursive=true)
  let document = dir.join("report.pdf")
  let path = document.to_string()
  let resource = document.resource_path()
  let bytes = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  @fs.write_binary(path, bytes, create_mode=CreateOrTruncate)
  let other = dir.join("external.pdf").to_string()
  let array = bytes.to_array()
  let mut changed = false
  for i in 0..<(array.length() - 8) {
    if bytes[i:i + 8].to_owned() == b"OpenSeek" {
      array[i] = b'X'
      changed = true
      break
    }
  }
  assert_true(changed)
  let newer = Bytes::from_array(array)
  @fs.write_binary(other, newer, create_mode=CreateOrTruncate)
  let result = @processx.collect_output_no_stdin("node", [
    "-e", "for (const file of process.argv.slice(1)) require('node:fs').utimesSync(file,1700000000,1700000000)",
    path, other,
  ])
  assert_eq(result.exit_code, 0)
  guard @files.inspect_pdf_text({ path: resource, }) is PdfTextLines(sig~, ..) else {
    fail("initial")
  }
  for i in 0..<128 {
    let item = dir.join("\{i}.pdf")
    @fs.write_binary(item.to_string(), bytes, create_mode=CreateOrTruncate)
    ignore(
      @files.read_file({
        path: item.resource_path(),
        root: None,
        max_bytes: None,
      }),
    )
  }
  @fs.rename(other, path, replace=true)
  guard @files.stat_files({ paths: [resource], }).stats
    is [{ signature: Present(latest), .. }] else {
    fail("stat")
  }
  assert_true(latest != sig)
  let res = @files.edit_pdf_text(
    RestoreSnapshot(
      path=resource,
      expected_sig=sig,
      data_base64=@base64.encode(bytes),
    ),
  )
  assert_true(res is PdfTextConflict(..))
  assert_eq(@fs.read_binary(path), newer)
}
