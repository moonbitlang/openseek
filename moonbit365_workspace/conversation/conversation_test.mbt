///|
async test "deleting an unused conversation creates no storage" {
  let tmp = @fs.tmpdir(prefix="conversation-")
  defer @fs.remove(tmp, recursive=true)
  let root = @pathx.Path(tmp).resolve().join("conversations")
  @conversation.remove_directory(root, "unused")
  assert_false(@fs.exists(root.to_string()))
}

///|
async test "resume keeps files and permanent deletion affects only one conversation" {
  let tmp = @fs.tmpdir(prefix="conversation-")
  defer @fs.remove(tmp, recursive=true)
  let root = @pathx.Path(tmp).resolve().join("conversations")
  let a = @conversation.ensure_directory(root, "a")
  let b = @conversation.ensure_directory(root, "b")
  @fs.mkdir(a.join("attachments").to_string())
  @fs.write_text(
    a.join("attachments/note").to_string(),
    "first",
    create_mode=CreateNew,
  )
  @fs.write_text(b.join("note").to_string(), "second", create_mode=CreateNew)
  let resumed = @conversation.ensure_directory(root, "a")
  assert_eq(resumed, a)
  assert_eq(
    @fs.read_text(resumed.join("attachments/note").to_string()),
    "first",
  )
  @conversation.remove_directory(root, "a")
  assert_false(@fs.exists(a.to_string()))
  assert_eq(@fs.read_text(b.join("note").to_string()), "second")
}

///|
async test "an ID cannot select the root, a parent or a nested path" {
  let tmp = @fs.tmpdir(prefix="conversation-")
  defer @fs.remove(tmp, recursive=true)
  let root = @pathx.Path(tmp).resolve().join("conversations")
  @fs.mkdir(root.to_string())
  for
    id in [
      "", ".", "..", "../other", "a/b", "a\\b", "C:other", "a\u{0}b", ".. ",
    ] {
    @test.assert_raise_async(() => @conversation.ensure_directory(root, id))
    @test.assert_raise_async(() => @conversation.remove_directory(root, id))
  }
  assert_true(@fs.exists(root.to_string()))
}

///|
async test "a file at the conversation path is never overwritten or deleted" {
  let tmp = @fs.tmpdir(prefix="conversation-")
  defer @fs.remove(tmp, recursive=true)
  let root = @pathx.Path(tmp).resolve()
  let file = root.join("a").to_string()
  @fs.write_text(file, "keep", create_mode=CreateNew)
  @test.assert_raise_async(() => @conversation.ensure_directory(root, "a"))
  @test.assert_raise_async(() => @conversation.remove_directory(root, "a"))
  assert_eq(@fs.read_text(file), "keep")
}

///|
#cfg(not(platform="windows"))
async test "a link cannot redirect a conversation into another directory" {
  let tmp = @fs.tmpdir(prefix="conversation-")
  defer @fs.remove(tmp, recursive=true)
  let root = @pathx.Path(tmp).resolve()
  let b = @conversation.ensure_directory(root, "b")
  @fs.symlink(root.join("a").to_string(), target=b.to_string())
  @test.assert_raise_async(() => @conversation.ensure_directory(root, "a"))
  @test.assert_raise_async(() => @conversation.remove_directory(root, "a"))
  assert_true(@fs.exists(b.to_string()))
}
