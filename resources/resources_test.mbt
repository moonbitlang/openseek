///|
async test "Bundled resolves existing directory and returns None when missing" {
  let root = @fs.tmpdir(prefix="openseek-resources-bundled-")
  defer @fs.remove(root, recursive=true)
  let share = "\{root}/share"
  @fs.mkdir(share, recursive=true)
  assert_eq(@resources.Bundled(share).directory(), Some(@fs.realpath(share)))
  assert_eq(@resources.Bundled("\{root}/missing").directory(), None)
  assert_eq(@resources.Disabled.directory(), None)
}

///|
async test "Bundled raises on non-directory path" {
  let root = @fs.tmpdir(prefix="openseek-resources-file-")
  defer @fs.remove(root, recursive=true)
  let not_a_dir = "\{root}/file"
  @fs.write_text(not_a_dir, "x", create_mode=CreateOrTruncate)
  try @resources.Bundled(not_a_dir).directory() catch {
    error => assert_true("\{error}".contains("not a directory"))
  } noraise {
    _ => fail("expected non-directory error")
  }
}

///|
async test "Resources::list returns lexically sorted relative directories and skips dotfiles and _build" {
  let root = @fs.tmpdir(prefix="openseek-resources-list-")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir("\{root}/workflow")
  @fs.mkdir("\{root}/aardvark")
  @fs.mkdir("\{root}/z")
  @fs.mkdir("\{root}/doc/moonbit/language", recursive=true)
  @fs.mkdir("\{root}/.hidden")
  @fs.mkdir("\{root}/workflow/_build/wasm", recursive=true)
  @fs.write_text("\{root}/doc/moonbit/index.md", "docs")
  assert_eq(@resources.Bundled(root).list(), [
    "aardvark", "doc", "doc/moonbit", "doc/moonbit/language", "workflow", "z",
  ])
  assert_eq(@resources.Disabled.list(), [])
  assert_eq(@resources.Bundled("\{root}/missing").list(), [])
}
