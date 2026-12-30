///|
async test "post-save verification rejects a replacement even at the same size" {
  let dir = @fs.tmpdir(prefix="openseek-pdf-verify-")
  defer @fs.remove(dir, recursive=true)
  let path = "\{dir}/report.pdf"
  @fs.write_binary(path, b"other", create_mode=CreateNew)
  assert_true(
    saved_pdf_signature(path, b"local", @crypto.sha256(b"local"))
    is Err(PdfTextConflict(current_sig=Some(_))),
  )
  @fs.remove(path)
  assert_true(
    saved_pdf_signature(path, b"local", @crypto.sha256(b"local"))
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
  let pdf = "\{dir}/deck.pdf"
  @fs.write_binary(pdf, b"before")
  @fs.write_binary(first, b"old")
  @fs.write_binary(second, b"old")
  try
    publish_pdf(pdf, b"after", writes, () => {
      @fs.write_binary(second, b"external", create_mode=CreateOrTruncate)
      raise PdfChanged(None)
    })
  catch {
    InvalidRequest(message) => {
      assert_true(message.contains(second))
      assert_false(message.contains(first))
    }
    err => raise err
  } noraise {
    _ => fail("expected incomplete rollback")
  }
  assert_eq(@fs.read_binary(first), b"old")
  assert_eq(@fs.read_binary(second), b"external")
  assert_eq(@fs.read_binary(pdf), b"before")
  try
    publish_pdf(pdf, b"after", writes[:1], () => raise PdfChanged(None))
  catch {
    PdfChanged(None) => ()
    err => raise err
  } noraise {
    _ => fail("expected the original conflict")
  }
  assert_eq(@fs.read_binary(first), b"old")
}

///|
async test "rollback removes newly created edit records only while unchanged" {
  let dir = @fs.tmpdir(prefix="pdf-record-rollback-")
  defer @fs.remove(dir, recursive=true)
  let path = "\{dir}/new.jsonl"
  let batch : Array[LocalWrite] = [{ path, before: None, after: b"saved", }]
  @fs.write_binary(path, b"saved")
  rollback_writes(batch)
  assert_false(@fs.exists(path))
  @fs.write_binary(path, b"changed")
  try rollback_writes(batch) catch {
    InvalidRequest(message) => assert_true(message.contains(path))
    err => raise err
  } noraise {
    _ => fail("expected incomplete rollback")
  }
  assert_eq(@fs.read_binary(path), b"changed")
}

///|
async test "cancellation before the PDF rename restores replacements and removes creations" {
  let dir = @fs.tmpdir(prefix="pdf-before-rename-")
  defer @fs.remove(dir, recursive=true)
  let pdf = "\{dir}/deck.pdf"
  let source = "\{dir}/deck.typ"
  let record = "\{dir}/edits.jsonl"
  @fs.write_binary(pdf, b"old pdf")
  @fs.write_binary(source, b"old source")
  let writes : Array[LocalWrite] = [
    { path: source, before: Some(b"old source"), after: b"new source", },
    { path: record, before: None, after: b"pending", },
  ]
  @async.with_task_group() <| group => {
    publish_pdf(pdf, b"new pdf", writes, () => {
      assert_eq(@fs.read_binary(source), b"new source")
      assert_eq(@fs.read_binary(record), b"pending")
      group.return_immediately()
    })
    fail("expected cancellation")
  }
  assert_eq(@fs.read_binary(pdf), b"old pdf")
  assert_eq(@fs.read_binary(source), b"old source")
  assert_false(@fs.exists(record))
  assert_eq(@fs.readdir(dir, include_hidden=true).length(), 2)
}

///|
async test "cancellation after the PDF rename still delivers a content-bound revision" {
  let dir = @fs.tmpdir(prefix="pdf-after-rename-")
  defer @fs.remove(dir, recursive=true)
  let pdf = "\{dir}/deck.pdf"
  let record = "\{dir}/edits.jsonl"
  @fs.write_binary(pdf, b"old")
  let data = b"saved"
  let digest = @crypto.sha256(data)
  let writes : Array[LocalWrite] = [
    { path: record, before: None, after: b"pending", },
  ]
  let mut received = None
  @async.with_task_group() <| group => {
    publish_pdf(pdf, data, writes, () => ())
    ignore(@async.handle_cancellation(() => group.return_immediately()))
    received = Some(saved_pdf_signature(pdf, data, digest))
  }
  assert_eq(received, Some(Ok("sha256:\{@crypto.bytes_to_hex_string(digest)}")))
  assert_eq(@fs.read_binary(pdf), data)
  assert_eq(@fs.read_binary(record), b"pending")
}
