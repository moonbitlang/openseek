///|
async fn write_text_fixture(path : String, text : String) -> Unit {
  @fs.write_binary(path, @utf8.encode(text), create_mode=CreateOrTruncate)
}

///|
async fn read_text_fixture(path : String) -> String {
  @utf8.decode(@fs.read_binary(path))
}

///|
fn test_sha256_hex(bytes : Bytes) -> String {
  let digest = @crypto.sha256(bytes)
  let out = StringBuilder()
  for b in digest {
    let v = b.to_int()
    let hi = (v >> 4) & 0x0f
    let lo = v & 0x0f
    out.write_char(
      (if hi < 10 { hi + 48 } else { hi - 10 + 97 }).unsafe_to_char(),
    )
    out.write_char(
      (if lo < 10 { lo + 48 } else { lo - 10 + 97 }).unsafe_to_char(),
    )
  }
  out.to_string()
}

///|
/// Build a deterministic single-page PDF with 3 lines ("Heading Title",
/// "Dynamic variable text", "Repeated loop item") and an embedded
/// `typst.sourcemap.json` mirroring Typst 0.15's output format.
fn build_typst_mapped_pdf_fixture(typ_content : String) -> Bytes raise {
  let pdf_name = (s : String) => @pdfcore.pdf_name_of_bytes(@utf8.encode(s))
  let doc = @pdf.pdf_document_empty()
  let helv = @pdf.PdfFont::PdfFontStandard({
    font: PdfHelvetica,
    encoding: PdfWinAnsiEncoding,
  })
  let helv_num = doc.write_font(helv)
  let ops : Array[@pdfcontent.PdfContentOp] = [
    Op_BT,
    Op_Tf(pdf_name("/F1"), 14.0),
    Op_Tm({ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 72.0, f: 760.0, }),
    Op_Tj(b"Heading Title"),
    Op_Tf(pdf_name("/F1"), 11.0),
    Op_Tm({ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 72.0, f: 730.0, }),
    Op_Tj(b"Body literal paragraph"),
    Op_Tm({ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 72.0, f: 700.0, }),
    Op_Tj(b"Dynamic variable text"),
    Op_Tm({ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 72.0, f: 670.0, }),
    Op_Tj(b"Repeated loop item"),
    Op_ET,
  ]
  let stream_num = doc.add_object(@pdf.pdf_content_stream_of_ops(ops))
  let blank = @pdfpage.pdf_page_blank(@pdfgeom.paper_a4)
  let resources = @pdfsyntax.PdfObject::PdfDictionary([
    (
      pdf_name("/Font"),
      PdfDictionary([(pdf_name("/F1"), PdfIndirect(helv_num))]),
    ),
  ])
  let page = { ..blank, content: [PdfIndirect(stream_num)], resources, }
  let pt_num = doc.add_pagetree([page])
  ignore(doc.add_root(pt_num, []))
  let raw_pdf = @pdf.pdf_write_document(doc)
  let parsed = @pdf.pdf_read_document_from_bytes(raw_pdf)
  let blocks = @textedit.inspect_page_text_blocks(parsed, 1)
  assert_eq(blocks.length(), 4)
  let typ_bytes = @utf8.encode(typ_content)
  let typ_sha = test_sha256_hex(typ_bytes)
  // Locate byte offsets in `typ_content`:
  // `#let dyn = "Dynamic variable text"\n= Heading Title\n\nBody literal paragraph\n\n#dyn\n\nRepeated loop item\n`
  let h_start = typ_content.find("Heading Title").unwrap()
  let h_end = h_start + "Heading Title".length()
  let b_start = typ_content.find("Body literal paragraph").unwrap()
  let b_end = b_start + "Body literal paragraph".length()
  let d_start = typ_content.find("#dyn").unwrap() + 1
  let d_end = d_start + 3
  let r_start = typ_content.find("Repeated loop item").unwrap()
  let r_end = r_start + "Repeated loop item".length()
  let page_h = 841.8897705078125
  let page_w = 595.2755737304688
  let to_region = (source_idx : Int32, blk : @textedit.EditableTextBlock) => {
    let bx = blk.trimmed_bbox
    (
      {
        "source": Json(source_idx),
        "x": Json(bx.min_x),
        "y": Json(page_h - bx.max_y),
        "width": Json(bx.max_x - bx.min_x),
        "height": Json(bx.max_y - bx.min_y),
      } : Json)
  }
  // Source 3 ("Repeated loop item") is referenced by TWO regions (simulating `#for`).
  let sm_json : Json = {
    "version": 1,
    "files": [{ "path": "deck.typ", "sha256": Json(typ_sha) }],
    "sources": [
      { "file": 0, "start": Json(h_start), "end": Json(h_end) },
      { "file": 0, "start": Json(b_start), "end": Json(b_end) },
      { "file": 0, "start": Json(d_start), "end": Json(d_end) },
      { "file": 0, "start": Json(r_start), "end": Json(r_end) },
    ],
    "pages": [
      {
        "width": Json(page_w),
        "height": Json(page_h),
        "regions": [
          to_region(0, blocks[0]),
          to_region(1, blocks[1]),
          to_region(2, blocks[2]),
          to_region(3, blocks[3]),
          { "source": 3, "x": 72.0, "y": 300.0, "width": 90.0, "height": 11.0 },
        ],
      },
    ],
  }
  let attached = parsed.attach_file(
    "typst.sourcemap.json",
    @utf8.encode(sm_json.stringify()),
    keep_version=true,
    description=Some("Typst source map"),
  )
  @pdf.pdf_write_document(attached)
}

///|
async test "edit_pdf_text syncs safe Typst literals across consecutive edits and undo/redo while classifying non-literals as fallback" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-typst-sync-")
  defer @fs.remove(dir, recursive=true)
  let ws_uri = @pathx.Path(@fs.realpath(dir)).resolve().resource_path()
  let typ_initial =
    #|#let dyn = "Dynamic variable text"
    #|= Heading Title
    #|
    #|Body literal paragraph
    #|
    #|#dyn
    #|
    #|Repeated loop item
    #|
  // The first edit grows past the viewer limit. Subsequent edits must still sync.
  let typ_initial = typ_initial.pad_end(@files.MaxEditorFileBytes, ' ')
  let typ_path = "\{dir}/deck.typ"
  write_text_fixture(typ_path, typ_initial)
  let initial_pdf = build_typst_mapped_pdf_fixture(typ_initial)
  let pdf_path = "\{dir}/deck.pdf"
  let pdf_uri = write_pdf_fixture(pdf_path, initial_pdf)
  guard @files.inspect_pdf_text({ path: pdf_uri, })
    is PdfTextLines(sig=sig0, lines=lines0) else {
    fail("expected PdfTextLines")
  }
  assert_eq(lines0.length(), 4)

  // 1. Edit literal heading (lengthening: "Heading Title" -> "Updated Very Long Heading")
  let edit1 = plain_line_edit_payload(
    pdf_uri,
    sig0,
    lines0[0],
    "Updated Very Long Heading",
  )
  let saved1 = @files.edit_pdf_text(
    ReplaceText(edit1, workspace=Some(ws_uri)),
    allow_system_fonts=false,
  )
  guard saved1
    is PdfTextSaved(
      data_base64=pdf1_b64,
      sig=sig1,
      lines=lines1,
      typst_sync=TypstSynced(patches=patches1),
    ) else {
    fail("expected TypstSynced for literal heading edit")
  }
  assert_eq(patches1.length(), 1)
  assert_eq(patches1[0].source_file, "deck.typ")
  let typ_after_1 = read_text_fixture(typ_path)
  assert_true(typ_after_1.contains("= Updated Very Long Heading\n"))
  assert_true(typ_after_1.contains("Body literal paragraph"))

  // 2. Edit the SAME heading a second time (shortening -> "Hi") AND then edit
  // the subsequent body literal (whose byte offsets shifted after edits 1 & 2!)
  let edit2 = plain_line_edit_payload(pdf_uri, sig1, lines1[0], "Hi")
  guard @files.edit_pdf_text(
      ReplaceText(edit2, workspace=Some(ws_uri)),
      allow_system_fonts=false,
    )
    is PdfTextSaved(
      sig=sig2,
      lines=lines2,
      typst_sync=TypstSynced(patches=patches2),
      ..
    ) else {
    fail("expected TypstSynced on second shortened edit of same heading")
  }
  assert_eq(patches2.length(), 1)
  assert_true(read_text_fixture(typ_path).contains("= Hi\n"))

  let edit3 = plain_line_edit_payload(
    pdf_uri,
    sig2,
    lines2[1],
    "Shifted body paragraph synced",
  )
  guard @files.edit_pdf_text(
      ReplaceText(edit3, workspace=Some(ws_uri)),
      allow_system_fonts=false,
    )
    is PdfTextSaved(
      data_base64=pdf3_b64,
      sig=sig3,
      lines=lines3,
      typst_sync=TypstSynced(patches=patches3),
    ) else {
    fail("expected TypstSynced on shifted downstream literal paragraph")
  }
  let typ_after_3 = read_text_fixture(typ_path)
  assert_true(typ_after_3.contains("= Hi\n\nShifted body paragraph synced\n"))
  let record = "\{dir}/\{@pdf_edits.Directory}/\{@pdf_edits.filename("deck.pdf")}"
  assert_false(@fs.exists(record))

  // 3. Non-literal variable (`#dyn`), multi-region loop item, and unsafe Typst
  // markup characters (`$100`) must all fall back cleanly without modifying `.typ`!
  let edit_var = plain_line_edit_payload(
    pdf_uri,
    sig3,
    lines3[2],
    "Edited variable value",
  )
  guard @files.edit_pdf_text(
      ReplaceText(edit_var, workspace=Some(ws_uri)),
      allow_system_fonts=false,
    )
    is PdfTextSaved(
      sig=sig4,
      lines=lines4,
      typst_sync=TypstFallback(source_files=fb_var),
      ..
    ) else {
    fail("expected TypstFallback for variable evaluation line")
  }
  assert_eq(fb_var, ["deck.typ"])
  let rows = read_text_fixture(record).split("\n")
  ignore(rows.next())
  let pending : @protocol.PdfTextChange = @json.from_json(
    @json.parse(rows.next().unwrap()),
  )
  assert_eq(pending.typst_sources, fb_var)
  assert_eq(pending.updated, "Edited variable value")
  assert_eq(read_text_fixture(typ_path), typ_after_3)
  assert_eq(lines4[2].text, "Edited variable value")

  let edit_loop = plain_line_edit_payload(
    pdf_uri,
    sig4,
    lines4[3],
    "Edited one loop item",
  )
  guard @files.edit_pdf_text(
      ReplaceText(edit_loop, workspace=Some(ws_uri)),
      allow_system_fonts=false,
    )
    is PdfTextSaved(
      sig=sig5,
      lines=lines5,
      typst_sync=TypstFallback(source_files=fb_loop),
      ..
    ) else {
    fail("expected TypstFallback for multi-region loop literal")
  }
  assert_eq(fb_loop, ["deck.typ"])
  assert_eq(read_text_fixture(typ_path), typ_after_3)

  let edit_unsafe = plain_line_edit_payload(
    pdf_uri,
    sig5,
    lines5[0],
    "Price $100 #tag",
  )
  guard @files.edit_pdf_text(
      ReplaceText(edit_unsafe, workspace=Some(ws_uri)),
      allow_system_fonts=false,
    )
    is PdfTextSaved(
      sig=sig6,
      typst_sync=TypstFallback(source_files=fb_unsafe),
      ..
    ) else {
    fail("expected TypstFallback for unsafe Typst markup characters")
  }
  assert_eq(fb_unsafe, ["deck.typ"])
  assert_eq(read_text_fixture(typ_path), typ_after_3)

  // 4. Undo edit3 (`pdf3_b64 -> pdf2` / `patches3`) and Redo edit3 (`patches3`)
  let pdf2_bytes = @base64.decode(pdf1_b64)
  ignore(pdf2_bytes)
  // Undo back to pre-edit3 PDF & pre-edit3 `.typ` (from `typ_after_3` -> `= Hi\n\nBody literal paragraph`)
  // First restore PDF to `pdf3_b64` (state after edit3), then undo edit3!
  guard @files.edit_pdf_text(
      RestoreSnapshot(
        path=pdf_uri,
        workspace=Some(ws_uri),
        expected_sig=sig6,
        data_base64=pdf3_b64,
        change=None,
        typst_restore=None,
      ),
      allow_system_fonts=false,
    )
    is PdfTextSaved(sig=sig7, ..) else {
    fail("restore to pdf3")
  }
  guard @files.edit_pdf_text(
      RestoreSnapshot(
        path=pdf_uri,
        workspace=Some(ws_uri),
        expected_sig=sig7,
        data_base64=pdf1_b64,
        change=None,
        typst_restore=Some({ direction: TypstUndo, patches: patches3, }),
      ),
      allow_system_fonts=false,
    )
    is PdfTextSaved(
      sig=sig8,
      typst_sync=TypstSynced(patches=undone_patches),
      ..
    ) else {
    fail("expected TypstSynced on Undo")
  }
  assert_eq(undone_patches, patches3)
  assert_true(
    read_text_fixture(typ_path).contains("= Hi\n\nBody literal paragraph\n"),
  )

  guard @files.edit_pdf_text(
      RestoreSnapshot(
        path=pdf_uri,
        workspace=Some(ws_uri),
        expected_sig=sig8,
        data_base64=pdf3_b64,
        change=None,
        typst_restore=Some({ direction: TypstRedo, patches: patches3, }),
      ),
      allow_system_fonts=false,
    )
    is PdfTextSaved(typst_sync=TypstSynced(..), ..) else {
    fail("expected TypstSynced on Redo")
  }
  assert_eq(read_text_fixture(typ_path), typ_after_3)
}

///|
async test "edit_pdf_text ignores Typst source files outside the workspace without recursive search" {
  let outer = @fs.tmpdir(prefix="openseek-pdf-typst-scope-")
  defer @fs.remove(outer, recursive=true)
  let ws_dir = "\{outer}/workspace"
  @fs.mkdir(ws_dir, permission=0o755)
  let ws_uri = @pathx.Path(@fs.realpath(ws_dir)).resolve().resource_path()
  let typ_initial =
    #|#let dyn = "Dynamic variable text"
    #|= Heading Title
    #|
    #|Body literal paragraph
    #|
    #|#dyn
    #|
    #|Repeated loop item
    #|
  // Place `deck.typ` ONLY in a nested subdirectory `workspace/nested/deck.typ`
  // (not beside `workspace/deck.pdf` and not at `workspace/deck.typ`).
  @fs.mkdir("\{ws_dir}/nested", permission=0o755)
  let nested_typ = "\{ws_dir}/nested/deck.typ"
  write_text_fixture(nested_typ, typ_initial)
  let initial_pdf = build_typst_mapped_pdf_fixture(typ_initial)
  let pdf_uri = write_pdf_fixture("\{ws_dir}/deck.pdf", initial_pdf)
  guard @files.inspect_pdf_text({ path: pdf_uri, })
    is PdfTextLines(sig~, lines~) else {
    fail("inspect")
  }
  let edit = plain_line_edit_payload(pdf_uri, sig, lines[0], "No recursive hit")
  guard @files.edit_pdf_text(
      ReplaceText(edit, workspace=Some(ws_uri)),
      allow_system_fonts=false,
    )
    is PdfTextSaved(typst_sync=NoTypstSource, ..) else {
    fail("expected NoTypstSource when .typ is hidden in an unreferenced subdir")
  }
  assert_eq(read_text_fixture(nested_typ), typ_initial)
}

///|
async test "edit_pdf_text rejects embedded Typst source maps with fractional integer fields" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-typst-frac-")
  defer @fs.remove(dir, recursive=true)
  let ws_uri = @pathx.Path(@fs.realpath(dir)).resolve().resource_path()
  let typ_initial = "= Heading Title\n"
  let typ_path = "\{dir}/deck.typ"
  write_text_fixture(typ_path, typ_initial)
  let base_pdf = build_typst_mapped_pdf_fixture(
    "#let dyn = \"Dynamic variable text\"\n= Heading Title\n\nBody literal paragraph\n\n#dyn\n\nRepeated loop item\n",
  )
  let parsed = @pdf.pdf_read_document_from_bytes(base_pdf)
  let cleaned = parsed.remove_attached_files()
  let malformed_sm : Json = {
    "version": 1,
    "files": [
      {
        "path": "deck.typ",
        "sha256": Json(test_sha256_hex(@utf8.encode(typ_initial))),
      },
    ],
    "sources": [{ "file": 0, "start": 2.5, "end": 15 }],
    "pages": [
      {
        "width": 595.28,
        "height": 841.89,
        "regions": [
          { "source": 0, "x": 72.0, "y": 60.0, "width": 120.0, "height": 20.0 },
        ],
      },
    ],
  }
  let attached = cleaned.attach_file(
    "typst.sourcemap.json",
    @utf8.encode(malformed_sm.stringify()),
    keep_version=true,
  )
  let pdf_uri = write_pdf_fixture(
    "\{dir}/deck.pdf",
    @pdf.pdf_write_document(attached),
  )
  guard @files.inspect_pdf_text({ path: pdf_uri, })
    is PdfTextLines(sig~, lines~) else {
    fail("inspect")
  }
  let edit = plain_line_edit_payload(pdf_uri, sig, lines[0], "Safe Fallback")
  guard @files.edit_pdf_text(
      ReplaceText(edit, workspace=Some(ws_uri)),
      allow_system_fonts=false,
    )
    is PdfTextSaved(typst_sync=NoTypstSource, ..) else {
    fail("expected fractional source-map offsets to be rejected")
  }
  assert_eq(read_text_fixture(typ_path), typ_initial)
}

///|
async test "edit_pdf_text syncs consecutive edits inside nested enclosing container spans" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-typst-container-")
  defer @fs.remove(dir, recursive=true)
  let ws_uri = @pathx.Path(@fs.realpath(dir)).resolve().resource_path()
  let typ_initial =
    #|#let slide(body) = block(body)
    #|#slide[
    #|  #rect[
    #|    = Card Title
    #|
    #|    Card body copy
    #|  ]
    #|]
    #|
  let typ_path = "\{dir}/deck.typ"
  write_text_fixture(typ_path, typ_initial)

  let pdf_name = (s : String) => @pdfcore.pdf_name_of_bytes(@utf8.encode(s))
  let doc = @pdf.pdf_document_empty()
  let helv = @pdf.PdfFont::PdfFontStandard({
    font: PdfHelvetica,
    encoding: PdfWinAnsiEncoding,
  })
  let helv_num = doc.write_font(helv)
  let ops : Array[@pdfcontent.PdfContentOp] = [
    Op_BT,
    Op_Tf(pdf_name("/F1"), 14.0),
    Op_Tm({ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 76.0, f: 750.0, }),
    Op_Tj(b"Card Title"),
    Op_Tf(pdf_name("/F1"), 11.0),
    Op_Tm({ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 76.0, f: 720.0, }),
    Op_Tj(b"Card body copy"),
    Op_ET,
  ]
  let stream_num = doc.add_object(@pdf.pdf_content_stream_of_ops(ops))
  let blank = @pdfpage.pdf_page_blank(@pdfgeom.paper_a4)
  let resources = @pdfsyntax.PdfObject::PdfDictionary([
    (
      pdf_name("/Font"),
      PdfDictionary([(pdf_name("/F1"), PdfIndirect(helv_num))]),
    ),
  ])
  let page = { ..blank, content: [PdfIndirect(stream_num)], resources, }
  let pt_num = doc.add_pagetree([page])
  ignore(doc.add_root(pt_num, []))
  let parsed = @pdf.pdf_read_document_from_bytes(@pdf.pdf_write_document(doc))
  let blocks = @textedit.inspect_page_text_blocks(parsed, 1)
  assert_eq(blocks.length(), 2)

  let slide_start = typ_content_offset(typ_initial, "#slide[") + 1
  let slide_end = typ_initial.length() - 1
  let rect_start = typ_content_offset(typ_initial, "#rect[") + 1
  let rect_end = slide_end - 2
  let title_start = typ_content_offset(typ_initial, "Card Title")
  let title_end = title_start + "Card Title".length()
  let body_start = typ_content_offset(typ_initial, "Card body copy")
  let body_end = body_start + "Card body copy".length()

  let page_h = 841.8897705078125
  let page_w = 595.2755737304688
  let leaf_region = (source_idx : Int32, blk : @textedit.EditableTextBlock) => {
    let bx = blk.trimmed_bbox
    (
      {
        "source": Json(source_idx),
        "x": Json(bx.min_x),
        "y": Json(page_h - bx.max_y),
        "width": Json(bx.max_x - bx.min_x),
        "height": Json(bx.max_y - bx.min_y),
      } : Json)
  }
  let sm_json : Json = {
    "version": 1,
    "files": [
      {
        "path": "deck.typ",
        "sha256": Json(test_sha256_hex(@utf8.encode(typ_initial))),
      },
    ],
    "sources": [
      { "file": 0, "start": Json(slide_start), "end": Json(slide_end) },
      { "file": 0, "start": Json(rect_start), "end": Json(rect_end) },
      { "file": 0, "start": Json(title_start), "end": Json(title_end) },
      { "file": 0, "start": Json(body_start), "end": Json(body_end) },
    ],
    "pages": [
      {
        "width": Json(page_w),
        "height": Json(page_h),
        "regions": [
          { "source": 0, "x": 68.0, "y": 70.0, "width": 260.0, "height": 70.0 },
          { "source": 1, "x": 72.0, "y": 74.0, "width": 240.0, "height": 62.0 },
          leaf_region(2, blocks[0]),
          leaf_region(3, blocks[1]),
        ],
      },
    ],
  }
  let attached = parsed.attach_file(
    "typst.sourcemap.json",
    @utf8.encode(sm_json.stringify()),
    keep_version=true,
  )
  let pdf_uri = write_pdf_fixture(
    "\{dir}/deck.pdf",
    @pdf.pdf_write_document(attached),
  )

  guard @files.inspect_pdf_text({ path: pdf_uri, })
    is PdfTextLines(sig=sig0, lines=lines0) else {
    fail("inspect0")
  }
  // 1. Lengthen the title inside nested `slide[rect[...]]`.
  let edit1 = plain_line_edit_payload(
    pdf_uri,
    sig0,
    lines0[0],
    "Expanded Container Title",
  )
  guard @files.edit_pdf_text(
      ReplaceText(edit1, workspace=Some(ws_uri)),
      allow_system_fonts=false,
    )
    is PdfTextSaved(sig=sig1, lines=lines1, typst_sync=TypstSynced(..), ..) else {
    fail("expected TypstSynced inside nested containers (edit 1)")
  }
  assert_true(
    read_text_fixture(typ_path).contains("= Expanded Container Title\n"),
  )

  // 2. Edit the sibling body block inside the same nested containers.
  let edit2 = plain_line_edit_payload(
    pdf_uri,
    sig1,
    lines1[1],
    "Updated inner card body",
  )
  guard @files.edit_pdf_text(
      ReplaceText(edit2, workspace=Some(ws_uri)),
      allow_system_fonts=false,
    )
    is PdfTextSaved(sig=sig2, lines=lines2, typst_sync=TypstSynced(..), ..) else {
    fail(
      "expected TypstSynced on sibling block inside nested containers (edit 2)",
    )
  }
  assert_true(read_text_fixture(typ_path).contains("Updated inner card body\n"))

  // 3. Shrink the title inside nested containers to verify negative delta on enclosing spans.
  let edit3 = plain_line_edit_payload(pdf_uri, sig2, lines2[0], "Brief")
  guard @files.edit_pdf_text(
      ReplaceText(edit3, workspace=Some(ws_uri)),
      allow_system_fonts=false,
    )
    is PdfTextSaved(typst_sync=TypstSynced(..), ..) else {
    fail(
      "expected TypstSynced when shrinking text inside nested containers (edit 3)",
    )
  }
  let final_typ = read_text_fixture(typ_path)
  assert_true(final_typ.contains("= Brief\n"))
  assert_true(final_typ.contains("Updated inner card body\n"))
}

///|
fn typ_content_offset(content : String, needle : String) -> Int32 {
  content.find(needle).unwrap()
}
