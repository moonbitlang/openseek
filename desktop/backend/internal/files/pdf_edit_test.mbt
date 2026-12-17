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
  let saved = @files.edit_pdf_text(
    {
      path: uri_path,
      expected_sig: initial_sig,
      page: 1,
      line_id: lines[0].line_id,
      expected_text: "OpenSeek PDF preview",
      replacement_text: "OpenSeek PDF edited",
    },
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
  let conflict = @files.edit_pdf_text(
    {
      path: uri_path,
      expected_sig: initial_sig,
      page: 1,
      line_id: updated_lines[0].line_id,
      expected_text: "OpenSeek PDF edited",
      replacement_text: "Should Not Overwrite",
    },
    allow_system_fonts=false,
  )
  assert_eq(conflict, PdfTextConflict(current_sig=new_sig))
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
    {
      path: plain_uri,
      expected_sig: sig,
      page: 1,
      line_id: lines[0].line_id,
      expected_text: "OpenSeek PDF preview",
      replacement_text: "中文测试",
    },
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
  guard @files.edit_pdf_text({
      path: uri_path,
      expected_sig: sig0,
      page: 1,
      line_id: lines0[0].line_id,
      expected_text: "OpenSeek PDF preview",
      replacement_text: "证明即构造",
    })
    is PdfTextSaved(sig=sig1, lines=lines1, ..) else {
    fail("expected PdfTextSaved on edit 1")
  }
  assert_eq(lines1.length(), 4)
  assert_eq(lines1[0].text, "证明即构造")
  // 2. Replace "构造" with "term" -> must remain ONE visual line "证明即term"
  guard @files.edit_pdf_text({
      path: uri_path,
      expected_sig: sig1,
      page: 1,
      line_id: lines1[0].line_id,
      expected_text: "证明即构造",
      replacement_text: "证明即term",
    })
    is PdfTextSaved(sig=sig2, lines=lines2, ..) else {
    fail("expected PdfTextSaved on edit 2")
  }
  assert_eq(lines2.length(), 4)
  assert_eq(lines2[0].text, "证明即term")
  // 3. Edit the same mixed line again: "证明即term" -> "证明即lambda"
  guard @files.edit_pdf_text({
      path: uri_path,
      expected_sig: sig2,
      page: 1,
      line_id: lines2[0].line_id,
      expected_text: "证明即term",
      replacement_text: "证明即lambda",
    })
    is PdfTextSaved(sig=sig3, lines=lines3, ..) else {
    fail("expected PdfTextSaved on edit 3")
  }
  assert_eq(lines3.length(), 4)
  assert_eq(lines3[0].text, "证明即lambda")
  // 4. Edit a subsequent line on the same page right afterward
  guard @files.edit_pdf_text({
      path: uri_path,
      expected_sig: sig3,
      page: 1,
      line_id: lines3[1].line_id,
      expected_text: "Selectable first page text",
      replacement_text: "类型系统与构造证明",
    })
    is PdfTextSaved(lines=lines4, ..) else {
    fail("expected PdfTextSaved on edit 4")
  }
  assert_eq(lines4.length(), 4)
  assert_eq(lines4[0].text, "证明即lambda")
  assert_eq(lines4[1].text, "类型系统与构造证明")
}
