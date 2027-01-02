///|
#cfg(all(target="native", not(platform="windows")))
const PreservesUnixPermissions : Bool = true

///|
#cfg(not(all(target="native", not(platform="windows"))))
const PreservesUnixPermissions : Bool = false

///|
async fn write_pdf_fixture(file : String, bytes : Bytes) -> String {
  @fs.write_binary(file, bytes, create_mode=CreateOrTruncate)
  @pathx.Path(@fs.realpath(file)).resolve().resource_path()
}

///|
fn plain_line_edit_payload(
  path : String,
  expected_sig : String,
  line : @protocol.PdfEditableLine,
  text : String,
) -> @protocol.EditPdfTextPayload {
  {
    path,
    expected_sig,
    page: line.page,
    block_id: line.block_id,
    // Replacing the entire selection empties any later style runs.
    segments: [
      for i in 0..<line.spans.length() => if i == 0 { text } else { "" }
    ],
  }
}

///|
async test "inspect_pdf_text and edit_pdf_text atomically rewrite text and track signatures" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-edit-")
  defer @fs.remove(dir, recursive=true)
  let fixture_bytes = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  let pdf_path = "\{dir}/report.pdf"
  let uri_path = write_pdf_fixture(pdf_path, fixture_bytes)
  let inspected = @files.inspect_pdf_text({ path: uri_path, })
  guard inspected is PdfTextLines(sig=initial_sig, lines~) else {
    fail("expected PdfTextLines from two-pages.pdf")
  }
  assert_eq(lines.length(), 4)
  assert_eq(lines[0].text, "OpenSeek PDF preview")
  assert_true(lines[0].editable)
  assert_true(!lines[0].spans.is_empty())
  let draft = plain_line_edit_payload(
    uri_path,
    initial_sig,
    lines[2],
    "Draft on page two",
  )
  guard @files.edit_pdf_text(ReplaceText(draft, workspace=None), preview=true)
    is PdfTextPreview(data_base64=preview, block=Some(preview_line), ..) else {
    fail("expected a one-page preview")
  }
  let preview_pdf = @pdf.pdf_read_document_from_bytes(@base64.decode(preview))
  assert_eq(preview_pdf.endpage(), 1)
  assert_eq(preview_line.text, "Draft on page two")
  assert_eq(@fs.read_binary(pdf_path), fixture_bytes)
  assert_eq(preview_line.page, 2)
  assert_eq(preview_line.block_id, draft.block_id)
  for preview in [true, false] {
    assert_true(
      @files.edit_pdf_text(
        ReplaceText({ ..draft, block_id: "unknown", }, workspace=None),
        preview~,
      )
      is PdfTextConflict(..),
    )
    assert_true(
      @files.edit_pdf_text(
        ReplaceText({ ..draft, segments: ["a", "b"], }, workspace=None),
        preview~,
      )
      is PdfTextRefused(..),
    )
  }
  assert_eq(@fs.read_binary(pdf_path), fixture_bytes)
  let saved = @files.edit_pdf_text(
    ReplaceText(
      plain_line_edit_payload(
        uri_path,
        initial_sig,
        lines[0],
        "OpenSeek PDF edited",
      ),
      workspace=None,
    ),
    allow_system_fonts=false,
  )
  guard saved
    is PdfTextSaved(data_base64~, sig=new_sig, lines=updated_lines, ..) else {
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
    @files.edit_pdf_text(ReplaceText(draft, workspace=None), preview=true),
    PdfTextConflict(current_sig=Some(new_sig)),
  )
  let conflict = @files.edit_pdf_text(
    ReplaceText(
      plain_line_edit_payload(
        uri_path,
        initial_sig,
        updated_lines[0],
        "Should Not Overwrite",
      ),
      workspace=None,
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
  let enc_uri = write_pdf_fixture(enc_path, encrypted_bytes)
  assert_eq(@files.inspect_pdf_text({ path: enc_uri, }), PdfTextEncrypted)

  let plain_bytes = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  let plain_path = "\{dir}/plain.pdf"
  let plain_uri = write_pdf_fixture(plain_path, plain_bytes)
  guard @files.inspect_pdf_text({ path: plain_uri, })
    is PdfTextLines(sig~, lines~) else {
    fail("expected PdfTextLines")
  }
  // Standard-14 Helvetica lacks CJK glyphs; with allow_system_fonts=false it must refuse cleanly
  let missing = plain_line_edit_payload(
    plain_uri,
    sig,
    lines[0],
    "中文测试",
  )
  for preview in [true, false] {
    assert_true(
      @files.edit_pdf_text(
        ReplaceText(missing, workspace=None),
        preview~,
        allow_system_fonts=false,
      )
      is PdfTextRefused(..),
    )
  }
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
  let uri_path = write_pdf_fixture(pdf_path, fixture_bytes)
  guard @files.inspect_pdf_text({ path: uri_path, })
    is PdfTextLines(sig=sig0, lines=lines0) else {
    fail("expected initial PdfTextLines")
  }
  assert_eq(lines0.length(), 4)
  let mut sig = sig0
  let mut lines = lines0
  for
    (index, text) in [
      (0, "证明即构造"),
      (0, "证明即term"),
      (0, "证明即lambda"),
      (1, "类型系统与构造证明"),
    ] {
    let edit = plain_line_edit_payload(uri_path, sig, lines[index], text)
    guard @files.edit_pdf_text(ReplaceText(edit, workspace=None), preview=true)
      is PdfTextPreview(block=Some(preview), ..) else {
      fail("failed to preview \{text}")
    }
    guard @files.edit_pdf_text(ReplaceText(edit, workspace=None))
      is PdfTextSaved(sig=next, lines=updated, ..) else {
      fail("failed to save \{text}")
    }
    assert_eq(updated.length(), 4)
    assert_eq(updated[index].text, text)
    assert_eq(preview.spans, updated[index].spans)
    assert_eq(preview.bounds, updated[index].bounds)
    sig = next
    lines = updated
  }
  assert_eq(lines[0].text, "证明即lambda")
}

///|
async test "edit_pdf_text ignores metadata-only ctime and mtime drift when disk bytes are unchanged" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-edit-meta-")
  defer @fs.remove(dir, recursive=true)
  let fixture_bytes = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  let pdf_path = "\{dir}/report.pdf"
  let uri_path = write_pdf_fixture(pdf_path, fixture_bytes)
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
        lines0[0],
        "OpenSeek PDF after drift",
      ),
      workspace=None,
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
        lines1[1],
        "Second edit without false conflict",
      ),
      workspace=None,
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
async test "editing preserves ICCBased ink and leaves unsupported text read-only" {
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
  let uri_path = write_pdf_fixture(pdf_path, pdf_bytes)
  guard @files.inspect_pdf_text({ path: uri_path, })
    is PdfTextLines(sig~, lines~) else {
    fail("expected PdfTextLines")
  }
  assert_eq(lines.length(), 5)
  assert_false(lines[4].editable)
  let edit = plain_line_edit_payload(uri_path, sig, lines[1], "Updated heading")
  guard @files.edit_pdf_text(ReplaceText(edit, workspace=None))
    is PdfTextSaved(..) else {
    fail("heading edit")
  }
  let saved = @pdf.pdf_read_document_from_bytes(@fs.read_binary(pdf_path))
  let blocks = @textedit.inspect_page_text_blocks(saved, 1)
  assert_eq(blocks[1].text, "Updated heading")
  guard blocks[1].spans[0].fill_colour is Some(PdfContentRGB(r, g, b)) else {
    fail("blue heading")
  }
  assert_eq([r, g, b].map(v => (v * 255).round().to_int()), [29, 78, 216])
  assert_eq(blocks[3].spans[0].fill_colour, None)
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
    Op_TJ(
      PdfArray([
        PdfString(b"Write"),
        PdfInteger(-300),
        PdfString(b"statement with "),
      ]),
    ),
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
  let uri_path = write_pdf_fixture(pdf_path, orig_bytes)
  if !(@async.platform is Windows) {
    @fs.chmod(pdf_path, 0o600)
  }

  guard @files.inspect_pdf_text({ path: uri_path, })
    is PdfTextLines(sig=sig0, lines=blocks0) else {
    fail("expected PdfTextLines")
  }
  assert_eq(blocks0.length(), 1)
  let para = blocks0[0]
  assert_eq(para.spans.length(), 4)
  // End on "to name" must precede the synthetic space before "it".
  assert_eq(para.spans[2].text, " to name ")
  assert_eq(para.spans[2].carets.last().unwrap().0, " to name".length())
  assert_eq(para.spans.last().unwrap().line_index, 1)
  assert_eq(para.spans[0].carets.length(), para.spans[0].text.length() + 1)
  // The TJ gap after "Write" has a caret on each side, 300/1000 of 11 pt apart.
  let stops = para.spans[0].carets
  assert_true((stops[6].1 - stops[5].1 - 3.3).abs() < 0.001)
  assert_eq(para.spans[1].carets.length(), 8)
  assert_true(
    (para.spans[1].carets[1].1 - para.spans[1].carets[0].1 - 5.4).abs() < 0.001,
  )

  let edit : @protocol.EditPdfTextPayload = {
    path: uri_path,
    expected_sig: sig0,
    page: 1,
    block_id: para.block_id,
    segments: [
      para.spans[0].text,
      "theorem",
      " to give a descriptive orem identifier for ",
      "it; kernel checks proof validity.",
    ],
  }
  guard @files.edit_pdf_text(
      ReplaceText(edit, workspace=None),
      preview=true,
      allow_system_fonts=false,
    )
    is PdfTextPreview(block=Some(preview), ..) else {
    fail("expected rich preview")
  }
  assert_eq(@fs.read_binary(pdf_path), orig_bytes)
  let edited = @files.edit_pdf_text(
    ReplaceText(edit, workspace=None),
    allow_system_fonts=false,
  )
  guard edited
    is PdfTextSaved(data_base64=edited_b64, sig=sig1, lines=blocks1, ..) else {
    fail("expected PdfTextSaved for rich paragraph edit")
  }
  async fn check_mode(expected : Int32) -> Unit {
    if !PreservesUnixPermissions {
      return
    }
    let result = @processx.collect_output_no_stdin("node", [
      "-e", "console.log(require('node:fs').statSync(process.argv[1]).mode & 0o777)",
      pdf_path,
    ])
    assert_eq(result.exit_code, 0, msg=result.stderr_text())
    assert_eq(result.stdout_text().trim(), expected.to_string())
  }
  check_mode(0o600)
  assert_eq(blocks1.length(), 1)
  assert_eq(preview.spans, blocks1[0].spans)
  assert_eq(preview.bounds, blocks1[0].bounds)
  let actual = @pdf.pdf_read_document_from_bytes(@base64.decode(edited_b64))
  let block = @textedit.inspect_page_text_blocks(actual, 1)[0]
  assert_true(block.line_ids.length() >= 3)
  guard block.spans.filter(s => s.font_profile.basefont == "Courier") is [mono] else {
    fail("inline run")
  }
  assert_eq(mono.text.trim(), "theorem")
  assert_eq(mono.font_size_user, 9.0)
  assert_eq(mono.fill_colour, Some(PdfContentRGB(1.0, 1.0, 1.0)))
  for s in block.spans {
    if s.text.contains("orem") && !s.text.contains("theorem") {
      assert_eq(s.font_profile.basefont, "Helvetica")
      assert_eq(s.font_size_user, 11.0)
    }
  }

  // Undo via `restore_data_base64` back to `orig_bytes`
  if !(@async.platform is Windows) {
    @fs.chmod(pdf_path, 0o640)
  }
  let undone = @files.edit_pdf_text(
    RestoreSnapshot(
      path=uri_path,
      workspace=None,
      expected_sig=sig1,
      data_base64=@base64.encode(orig_bytes),
      change=None,
      typst_restore=None,
    ),
    allow_system_fonts=false,
  )
  guard undone is PdfTextSaved(sig=sig2, lines=blocks2, ..) else {
    fail("expected PdfTextSaved on Undo restore")
  }
  assert_eq(@fs.read_binary(pdf_path), orig_bytes)
  check_mode(0o640)
  assert_eq(blocks2.length(), 1)
  assert_eq(blocks2[0], para)

  // Redo via `restore_data_base64` forward to `edited_b64`
  let redone = @files.edit_pdf_text(
    RestoreSnapshot(
      path=uri_path,
      workspace=None,
      expected_sig=sig2,
      data_base64=edited_b64,
      change=None,
      typst_restore=None,
    ),
    allow_system_fonts=false,
  )
  guard redone is PdfTextSaved(lines=blocks3, ..) else {
    fail("expected PdfTextSaved on Redo restore")
  }
  check_mode(0o640)
  assert_eq(blocks3.length(), 1)
  assert_eq(blocks3[0].text, blocks1[0].text)
}

///|
async test "preview drafts are isolated and cached pages match fresh inspection after a save" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-cache-")
  defer @fs.remove(dir, recursive=true)
  let file = "\{dir}/draft.pdf"
  let original = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  let path = write_pdf_fixture(file, original)
  guard @files.inspect_pdf_text({ path, }) is PdfTextLines(sig~, lines~) else {
    fail("inspect")
  }
  // Evict the cached source. A block ID must resolve again from the matching file.
  let other = write_pdf_fixture(dir + "/other.pdf", original)
  ignore(@files.inspect_pdf_text({ path: other, }))
  let edit = plain_line_edit_payload(path, sig, lines[2], "Final")
  for text in ["Discard", "Final"] {
    guard @files.edit_pdf_text(
        ReplaceText({ ..edit, segments: [text], }, workspace=None),
        preview=true,
      )
      is PdfTextPreview(block=Some(page), ..) else {
      fail("preview")
    }
    assert_eq(page.text, text)
  }
  guard @files.edit_pdf_text(ReplaceText(edit, workspace=None))
    is PdfTextSaved(sig=next, lines=saved, ..) else {
    fail("save")
  }
  assert_eq(saved[2].text, "Final")
  assert_eq(saved[0], lines[0])
  guard @files.inspect_pdf_text({ path, }) is PdfTextLines(lines=fresh, ..) else {
    fail("reopen")
  }
  assert_eq(saved, fresh)
  let subsequent = plain_line_edit_payload(path, next, fresh[0], "Another")
  assert_true(
    @files.edit_pdf_text(ReplaceText(subsequent, workspace=None), preview=true)
    is PdfTextPreview(..),
  )
  @fs.write_binary(file, original, create_mode=CreateOrTruncate)
  assert_true(
    @files.edit_pdf_text(ReplaceText(subsequent, workspace=None), preview=true)
    is PdfTextConflict(..),
  )
  assert_true(
    @files.edit_pdf_text(ReplaceText(subsequent, workspace=None))
    is PdfTextConflict(..),
  )
  assert_eq(@fs.read_binary(file), original)
}

///|
async test "paragraph previews lay out just the edited block and preserve neighboring text in the painted page" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-layout-")
  defer @fs.remove(dir, recursive=true)
  let file = "\{dir}/paragraphs.pdf"
  let original = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  let path = write_pdf_fixture(file, original)
  guard @files.inspect_pdf_text({ path, }) is PdfTextLines(sig~, lines~) else {
    fail("inspect")
  }
  for index in [2, 3, 0, 1] {
    let line = lines[index]
    for text in ["Short", "A much longer draft", "", "Next"] {
      let edit = plain_line_edit_payload(path, sig, line, text)
      guard @files.edit_pdf_text(
          ReplaceText(edit, workspace=None),
          preview=true,
          allow_system_fonts=false,
        )
        is PdfTextPreview(data_base64~, block=layout, dirty_rect~) else {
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
        assert_true(layout is None)
        assert_true(
          dirty_rect.0 <= line.bounds.0 && dirty_rect.2 >= line.bounds.2,
        )
        assert_eq(blocks.length(), 1)
      } else {
        assert_eq(layout.map(b => b.text), Some(text))
        assert_eq(blocks.length(), 2)
        assert_eq(blocks[index % 2].text, text)
        assert_eq(blocks[index % 2].bbox.min_y, line.spans[0].min_y)
      }
    }
  }
  assert_eq(@fs.read_binary(file), original)
}

///|
async test "PDF carets stay on their baseline and shared columns survive preview and save" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-columns-")
  defer @fs.remove(dir, recursive=true)
  let doc = @pdf.pdf_document_empty()
  let name = (s : String) => @pdfcore.pdf_name_of_bytes(@utf8.encode(s))
  let font = @pdf.pdf_make_font(name("/Courier"), PdfWinAnsiEncoding)
  let page = @pdfpage.PdfPage::{
    ..@pdfpage.pdf_page_blank(@pdfgeom.paper_a4),
    resources: PdfDictionary([
      (name("/Font"), PdfDictionary([(name("/F1"), font)])),
    ]),
    content: [
      @pdf.pdf_content_stream_of_ops([
        Op_BT,
        Op_Tf(name("/F1"), 20.0),
        Op_Td(72.0, 720.0),
        Op_TJ(PdfArray([PdfString(b"11"), PdfInteger(-3000), PdfString(b"99")])),
        // A smaller 1 lies inside the first column's bounds on another baseline.
        Op_Tf(name("/F1"), 8.0),
        Op_Td(6.0, 7.0),
        Op_Tj(b"1"),
        Op_ET,
      ]),
    ],
  }
  let root = doc.add_pagetree([page])
  ignore(doc.add_root(root, []))
  let path = write_pdf_fixture(
    dir + "/columns.pdf",
    @pdf.pdf_write_document(doc),
  )
  guard @files.inspect_pdf_text({ path, }) is PdfTextLines(sig~, lines~) else {
    fail("inspect columns")
  }
  let first = lines.iter().find_first(l => l.text == "11").unwrap()
  let second = lines.iter().find_first(l => l.text == "99").unwrap()
  assert_eq(first.spans[0].carets, [(0, 72.0), (1, 84.0), (2, 96.0)])
  let edit = plain_line_edit_payload(path, sig, first, "111")
  guard @files.edit_pdf_text(ReplaceText(edit, workspace=None), preview=true)
    is PdfTextPreview(block=Some(preview), ..) else {
    fail("preview first column")
  }
  assert_eq(preview.text, "111")
  guard @files.edit_pdf_text(ReplaceText(edit, workspace=None))
    is PdfTextSaved(lines=saved, ..) else {
    fail("save first column")
  }
  assert_true(saved.any(l => l.text == "111" && l.spans == preview.spans))
  assert_true(saved.any(l => l.text == "99" && l.bounds == second.bounds))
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
      workspace=None,
      expected_sig=sig,
      data_base64=@base64.encode(bytes),
      change=None,
      typst_restore=None,
    ),
  )
  assert_true(res is PdfTextConflict(..))
  assert_eq(@fs.read_binary(path), newer)
}

///|
async test "workspace PDF records follow disk revisions, undo and redo without a Typst source" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-record-")
  defer @fs.remove(dir, recursive=true)
  let workspace = Some(@pathx.Path(@fs.realpath(dir)).resolve().resource_path())
  let original = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  let path = write_pdf_fixture("\{dir}/deck.pdf", original)
  let record = "\{dir}/\{@pdf_edits.Directory}/\{@pdf_edits.filename("deck.pdf")}"
  guard @files.inspect_pdf_text({ path, }) is PdfTextLines(sig~, lines~) else {
    fail("inspect")
  }
  let edit = plain_line_edit_payload(path, sig, lines[0], "Updated title")
  let request = @protocol.ReplaceText(edit, workspace~)
  assert_true(@files.edit_pdf_text(request, preview=true) is PdfTextPreview(..))
  assert_false(@fs.exists(record))
  guard @files.edit_pdf_text(request)
    is PdfTextSaved(sig=next, data_base64~, typst_sync=NoTypstSource, ..) else {
    fail("save")
  }
  let saved = read_text_fixture(record)
  let change : @protocol.PdfTextChange = {
    page: edit.page,
    block_id: edit.block_id,
    original: lines[0].text,
    updated: "Updated title",
    typst_sources: [],
  }
  let header : @pdf_edits.Header = {
    pdf: "deck.pdf",
    sha256: test_sha256_hex(@base64.decode(data_base64)),
    count: 1,
  }
  let rows = saved.split("\n")
  assert_eq(@json.parse(rows.next().unwrap()), ToJson::to_json(header))
  let row : @protocol.PdfTextChange = @json.from_json(
    @json.parse(rows.next().unwrap()),
  )
  assert_eq(row, change)
  guard @files.edit_pdf_text(
      RestoreSnapshot(
        path~,
        workspace~,
        expected_sig=next,
        data_base64=@base64.encode(original),
        typst_restore=None,
        change=Some({
          ..change,
          original: change.updated,
          updated: change.original,
        }),
      ),
    )
    is PdfTextSaved(sig=undo, ..) else {
    fail("undo")
  }
  assert_true(
    @json.parse(read_text_fixture(record)) is { "count": Number(0, ..), .. },
  )
  assert_true(
    @files.edit_pdf_text(
      RestoreSnapshot(
        path~,
        workspace~,
        expected_sig=undo,
        data_base64~,
        typst_restore=None,
        change=Some(change),
      ),
    )
    is PdfTextSaved(..),
  )
  assert_eq(read_text_fixture(record), saved)
}

///|
async test "concurrent saves from one PDF revision keep the winning record" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-race-")
  defer @fs.remove(dir, recursive=true)
  let workspace = Some(@pathx.Path(@fs.realpath(dir)).resolve().resource_path())
  let bytes = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  let path = write_pdf_fixture("\{dir}/deck.pdf", bytes)
  let record = "\{dir}/\{@pdf_edits.Directory}/\{@pdf_edits.filename("deck.pdf")}"
  guard @files.inspect_pdf_text({ path, }) is PdfTextLines(sig~, lines~) else {
    fail("inspect")
  }
  let first = plain_line_edit_payload(path, sig, lines[0], "Initial")
  guard @files.edit_pdf_text(ReplaceText(first, workspace~))
    is PdfTextSaved(sig=next, lines=fresh, ..) else {
    fail("save")
  }
  let saved = []
  @async.with_task_group() <| group => {
    for text in ["Writer A", "Writer B"] {
      group.spawn_bg(() => {
        let edit = plain_line_edit_payload(path, next, fresh[2], text)
        match @files.edit_pdf_text(ReplaceText(edit, workspace~)) {
          PdfTextSaved(..) => saved.push(text)
          PdfTextConflict(..) => ()
          _ => fail("expected save or conflict")
        }
      })
    }
  }
  assert_eq(saved.length(), 1)
  let rows = read_text_fixture(record).split("\n")
  let header : @pdf_edits.Header = @json.from_json(
    @json.parse(rows.next().unwrap()),
  )
  assert_eq(header.sha256, test_sha256_hex(@fs.read_binary(path)))
  assert_eq(header.count, 2)
  ignore(rows.next())
  let last : @protocol.PdfTextChange = @json.from_json(
    @json.parse(rows.next().unwrap()),
  )
  assert_eq(last.updated, saved[0])
}

///|
async test "out-of-workspace PDFs save without recording text in the active project" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-external-")
  defer @fs.remove(dir, recursive=true)
  let project = "\{dir}/project"
  @fs.mkdir(project)
  let workspace = Some(
    @pathx.Path(@fs.realpath(project)).resolve().resource_path(),
  )
  let pdf = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  let path = write_pdf_fixture("\{dir}/outside.pdf", pdf)
  guard @files.inspect_pdf_text({ path, }) is PdfTextLines(sig~, lines~) else {
    fail("inspect")
  }
  let edit = plain_line_edit_payload(path, sig, lines[0], "External title")
  assert_true(
    @files.edit_pdf_text(ReplaceText(edit, workspace~)) is PdfTextSaved(..),
  )
  assert_false(@fs.exists("\{project}/.openseek"))
}

///|
#cfg(not(platform="windows"))
async test "PDF saves do not follow links out of the workspace for metadata" {
  let dir = @fs.tmpdir(prefix="pdf-record-links-")
  defer @fs.remove(dir, recursive=true)
  let project = "\{dir}/project"
  @fs.mkdir(project)
  let root = @pathx.Path(@fs.realpath(project)).resolve().resource_path()
  let pdf = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  let outside = write_pdf_fixture("\{dir}/outside.pdf", pdf)
  @fs.symlink(target=outside, "\{project}/link.pdf")
  for name in ["link.pdf", "inside.pdf"] {
    let path = "\{root}/\{name}"
    if name == "inside.pdf" {
      ignore(write_pdf_fixture(path, pdf))
      @fs.symlink(target=dir, "\{project}/.openseek")
    }
    guard @files.inspect_pdf_text({ path, }) is PdfTextLines(sig~, lines~) else {
      fail("inspect")
    }
    let edit = plain_line_edit_payload(path, sig, lines[0], "Updated title")
    let result = @files.edit_pdf_text(ReplaceText(edit, workspace=Some(root)))
    if name == "link.pdf" {
      assert_true(result is PdfTextSaved(..))
      assert_false(@fs.exists("\{project}/.openseek"))
    } else {
      assert_true(result is PdfTextRefused(..))
      assert_eq(@fs.read_binary(path), pdf)
      assert_false(@fs.exists("\{dir}/agent-context"))
    }
  }
}

///|
async test "cancelling a PDF save cannot lose the preceding change on retry" {
  let dir = @fs.tmpdir(prefix="pdf-cancel-")
  defer @fs.remove(dir, recursive=true)
  let workspace = Some(@pathx.Path(@fs.realpath(dir)).resolve().resource_path())
  let bytes = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  let path = write_pdf_fixture("\{dir}/deck.pdf", bytes)
  let record = "\{dir}/\{@pdf_edits.Directory}/\{@pdf_edits.filename("deck.pdf")}"
  guard @files.inspect_pdf_text({ path, }) is PdfTextLines(sig~, lines~) else {
    fail("inspect")
  }
  let first = plain_line_edit_payload(path, sig, lines[0], "First change")
  guard @files.edit_pdf_text(ReplaceText(first, workspace~))
    is PdfTextSaved(sig=next, lines=fresh, ..) else {
    fail("first save")
  }
  let prior = @fs.read_binary(record)
  let prior_pdf = @fs.read_binary(path)
  let edit = plain_line_edit_payload(path, next, fresh[2], "Second change")
  let mut completed = false
  @async.with_task_group() <| group => {
    group.spawn_bg(() => {
      guard @files.edit_pdf_text(ReplaceText(edit, workspace~))
        is PdfTextSaved(..) else {
        fail("second save")
      }
      completed = true
    })
    while !completed && @fs.read_binary(record) == prior {
      @async.pause()
    }
    group.return_immediately()
  }
  if completed {
    assert_true(@fs.read_binary(path) != prior_pdf)
    assert_true(@fs.read_text(record).contains("Second change"))
  } else {
    assert_eq(@fs.read_binary(record), prior)
    assert_eq(@fs.read_binary(path), prior_pdf)
    let retry = plain_line_edit_payload(path, next, fresh[2], "Retry")
    assert_true(
      @files.edit_pdf_text(ReplaceText(retry, workspace~)) is PdfTextSaved(..),
    )
    let log = @fs.read_text(record)
    assert_true(log.contains("First change") && log.contains("Retry"))
  }
}
