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
