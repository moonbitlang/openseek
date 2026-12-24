///|
async test "directory browsing accepts native input and returns URI paths" {
  let dir = @fs.tmpdir(prefix="openseek-browse-path-")
  defer @fs.remove(dir, recursive=true)
  @fsx.ensure_dir(Path(dir + "/child"))
  let absolute = @pathx.Path(dir).resolve().normalize()
  guard browse({ path: Some(dir), }) is Listing(path~, entries~, ..) else {
    fail("expected a listing for an existing directory")
  }
  assert_eq(path, absolute.resource_path())
  assert_true(entries.contains("child"))
  // Navigation sends the path from the preceding reply back unchanged.
  guard browse({ path: Some(path), }) is Listing(path=again, ..) else {
    fail("expected a listing for the resource path")
  }
  assert_eq(again, path)
}

///|
async test "the resource root stays a real listing on POSIX hosts" {
  // On Windows the same address answers the drive list; POSIX hosts must
  // keep serving the filesystem root as an ordinary directory.
  if @async.platform is Windows {
    return
  }
  guard browse({ path: Some("/"), }) is Listing(path~, parent~, ..) else {
    fail("expected the filesystem root to list")
  }
  assert_eq(path, "/")
  assert_true(parent is None)
}

///|
async test "a bad browse path reports its refusal in the reply" {
  guard browse({ path: Some("/definitely/not/here-openseek"), })
    is BrowseError(message) else {
    fail("expected a browse refusal")
  }
  assert_true(message.contains("no such directory"))
}

///|
async test "directory creation makes and enters one direct child" {
  let dir = @fs.tmpdir(prefix="openseek-create-directory-")
  defer @fs.remove(dir, recursive=true)
  let parent = @pathx.Path(dir).resolve().normalize()
  guard create_directory({
      parent: parent.resource_path(),
      name: "new project",
    })
    is Listing(path~, parent=listed_parent, entries~) else {
    fail("expected the created directory to be listed")
  }
  assert_eq(
    path,
    parent.join(("new project" : @pathx.Relative)).resource_path(),
  )
  assert_eq(listed_parent, Some(parent.resource_path()))
  assert_true(entries.is_empty())
  assert_true(
    @fs.exists(parent.join(("new project" : @pathx.Relative)).to_string()),
  )
}

///|
async test "directory creation rejects traversal and existing names" {
  let dir = @fs.tmpdir(prefix="openseek-create-directory-refusal-")
  defer @fs.remove(dir, recursive=true)
  let parent = @pathx.Path(dir).resolve().normalize()
  @fs.mkdir(parent.join(("taken" : @pathx.Relative)).to_string())
  for name in ["../outside", "taken"] {
    guard create_directory({ parent: parent.resource_path(), name, })
      is BrowseError(_) else {
      fail("expected folder creation to reject \{name}")
    }
  }
}
