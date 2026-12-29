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
  let first = "\{dir}/a.typ"
  let second = "\{dir}/b.typ"
  let writes = [first, second].map(path => LocalWrite::{
    path,
    before: Some(b"old"),
    after: b"new",
  })
  let conflict = @protocol.PdfTextConflict(current_sig=None)
  @fs.write_binary(first, b"new", create_mode=CreateNew)
  @fs.write_binary(second, b"external", create_mode=CreateNew)
  let reply = rollback_writes(writes, conflict)
  assert_eq(@fs.read_binary(first), b"old")
  assert_eq(@fs.read_binary(second), b"external")
  assert_true(
    reply is PdfTextRefused(message~) &&
    message.contains(second) &&
    !message.contains(first),
  )
  @fs.write_binary(first, b"new", create_mode=CreateOrTruncate)
  assert_eq(rollback_writes(writes[:1], conflict), conflict)
  assert_eq(@fs.read_binary(first), b"old")
}

///|
async test "rollback removes newly created edit records only while unchanged" {
  let dir = @fs.tmpdir(prefix="pdf-record-rollback-")
  defer @fs.remove(dir, recursive=true)
  let path = "\{dir}/new.jsonl"
  let conflict = @protocol.PdfTextConflict(current_sig=None)
  let batch : Array[LocalWrite] = [{ path, before: None, after: b"saved", }]
  @fs.write_binary(path, b"saved")
  assert_eq(rollback_writes(batch, conflict), conflict)
  assert_false(@fs.exists(path))
  @fs.write_binary(path, b"changed")
  assert_true(rollback_writes(batch, conflict) is PdfTextRefused(..))
  assert_eq(@fs.read_binary(path), b"changed")
}
