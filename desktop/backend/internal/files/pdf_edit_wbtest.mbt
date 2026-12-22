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
