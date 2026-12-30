// Filesystem tests for the editor/system routing contract.

///|
async fn resolve_reference(path : String) -> Resolution? {
  match Reference(path).locate() {
    Found(existing) => Some(existing.resolve())
    Missing(_) => None
  }
}

///|
async test "existing files win before editor positions" {
  let dir = @fs.tmpdir(prefix="openseek-opener-resolution-")
  defer @fs.remove(dir, recursive=true)
  let base = "\{dir}/source.mbt"
  @fs.write_text(base, "base", create_mode=CreateOrTruncate)
  let fragment = "\{base}#L5"
  @fs.write_text(fragment, "literal fragment", create_mode=CreateOrTruncate)
  assert_true(
    resolve_reference(fragment)
    is Some(EditorPath(path=actual, line=None, column=None)) &&
    actual == fragment,
  )
  let invalid_fragment = "\{base}#L0"
  assert_true(
    Reference(invalid_fragment).locate() is Missing(actual) &&
    actual == invalid_fragment,
  )
  assert_true(
    resolve_reference("\{dir}:12") is Some(SystemPath(actual)) && actual == dir,
  )
  let office = "\{dir}/slides.PPTX"
  @fs.write_binary(
    office,
    b"PK\x03\x04\x00office",
    create_mode=CreateOrTruncate,
  )
  assert_true(
    resolve_reference(office)
    is Some(EditorPath(path=actual, line=None, column=None)) &&
    actual == office,
  )
  let oversized_office = "\{dir}/large.xlsx"
  @fs.write_text(
    oversized_office,
    "x".repeat(@files.MaxOfficeFileBytes + 1),
    create_mode=CreateOrTruncate,
  )
  assert_true(
    resolve_reference(oversized_office) is Some(SystemPath(actual)) &&
    actual == oversized_office,
  )
  let oversized = "\{dir}/large.txt"
  let content = "x".repeat(@files.MaxEditorFileBytes + 1)
  @fs.write_text(oversized, content, create_mode=CreateOrTruncate)
  assert_true(
    resolve_reference(oversized) is Some(SystemPath(actual)) &&
    actual == oversized,
  )
}

///|
async test "PDF content is recognized before the text size limit" {
  let dir = @fs.tmpdir(prefix="openseek-opener-pdf-")
  defer @fs.remove(dir, recursive=true)
  let path = "\{dir}/中文 #100%"
  @fs.write_text(
    path,
    "%PDF-1.7\n" + "x".repeat(@files.MaxEditorFileBytes + 1),
    create_mode=CreateOrTruncate,
  )
  assert_true(
    resolve_reference(path) is Some(EditorPath(path=actual, ..)) &&
    actual == path,
  )
  @fs.write_text(
    path,
    "%PDF-1.7\n" + "x".repeat(@files.MaxOfficeFileBytes),
    create_mode=TruncateExisting,
  )
  assert_true(
    resolve_reference(path) is Some(SystemPath(actual)) && actual == path,
  )
}

///|
async test "raster images use browser routing regardless of name and text size limit" {
  let dir = @fs.tmpdir(prefix="openseek-opener-images-")
  defer @fs.remove(dir, recursive=true)
  let path = "\{dir}/image.txt"
  @fs.write_text(
    path,
    "GIF89a" + "x".repeat(@files.MaxEditorFileBytes + 1),
    create_mode=CreateOrTruncate,
  )
  assert_true(
    resolve_reference(path) is Some(BrowserPath(actual)) && actual == path,
  )
  @fs.write_binary(
    path,
    b"\x00unsupported binary",
    create_mode=TruncateExisting,
  )
  assert_true(
    resolve_reference(path) is Some(SystemPath(actual)) && actual == path,
  )
}
