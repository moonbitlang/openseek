///|
async test "post-save verification rejects a replacement even at the same size" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-verify-")
  defer @fs.remove(dir, recursive=true)
  let path = "\{dir}/report.pdf"
  @fs.write_binary(path, b"other", create_mode=CreateNew)
  assert_true(
    verified_pdf_signature(path, b"local")
    is Err(PdfTextConflict(current_sig=Some(_))),
  )
  @fs.remove(path)
  assert_true(
    verified_pdf_signature(path, b"local")
    is Err(PdfTextConflict(current_sig=None)),
  )
}

///|
async test "a PDF read retries from the start after a revision change" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-read-")
  defer @fs.remove(dir, recursive=true)
  let path = "\{dir}/report.pdf"
  @fs.write_binary(path, b"first", create_mode=CreateNew)
  let file = @fs.open(path, mode=ReadWrite)
  defer file.close()
  let before = file_handle_stamp(file)
  file.at(0).write(b"second")
  let current = file_handle_stamp(file)
  assert_true(before != current)
  assert_eq(read_pdf_snapshot(file, 6, before), Some((b"second", current)))
  assert_true(read_pdf_snapshot(file, 5, current) is None)
}

///|
async test "failed PDF save reports incomplete rollback and preserves external edits" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-rollback-")
  defer @fs.remove(dir, recursive=true)
  let pdf = @fs.read_binary("../e2e/fixtures/office/two-pages.pdf")
  guard @pdfedit.Source::open(pdf) is Ok(source) else { fail("invalid PDF") }
  let first = "\{dir}/a.typ"
  let second = "\{dir}/b.typ"
  let patches = [first, second].map(path => @protocol.PdfTypstFilePatch::{
    path,
    source_file: path,
    before_sha256: @crypto.bytes_to_hex_string(@crypto.sha256(b"old")),
    after_sha256: @crypto.bytes_to_hex_string(@crypto.sha256(b"new")),
    hunks: [{ before_start: 0, after_start: 0, before: "old", after: "new", }],
  })
  guard source.edit(
      RestoreSnapshot(
        path="deck.pdf",
        workspace=Some(dir),
        expected_sig="pdf",
        data_base64=@base64.encode(pdf),
        typst_restore=Some({ direction: TypstRedo, patches, }),
      ),
      { bundled_fonts_dir: None, allow_system_fonts: false, },
      current_sig="pdf",
      preview=false,
      read=(_, path) => Some({ path, sig: "source", bytes: b"old", }),
    )
    is Write(_, _, _, writes) else {
    fail("missing writes")
  }
  let conflict = @protocol.PdfTextConflict(current_sig=None)
  @fs.write_binary(first, b"new", create_mode=CreateNew)
  @fs.write_binary(second, b"external", create_mode=CreateNew)
  let reply = rollback_sources(writes, conflict)
  assert_eq(@fs.read_binary(first), b"old")
  assert_eq(@fs.read_binary(second), b"external")
  assert_true(
    reply is PdfTextRefused(message~) &&
    message.contains(second) &&
    !message.contains(first),
  )
  @fs.write_binary(first, b"new", create_mode=CreateOrTruncate)
  assert_eq(rollback_sources(writes[:1], conflict), conflict)
  assert_eq(@fs.read_binary(first), b"old")
}
