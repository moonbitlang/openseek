///|
/// Save without clobbering user edits, using the same canonical containment
/// checks as file tools and exclusive creation to reject a racing file.
/// Returns the resolved path the script lives at.
async fn save_script(
  workspace_root : String,
  filename : String,
  source : String,
  read_only~ : Bool,
  write_scope? : @write_scope.WriteScope,
  denied_writes? : @write_scope.DeniedWriteRoots,
  scratch_dir? : String,
) -> String {
  guard !read_only else {
    fail(
      "this read-only tool cannot save scripts. Run an existing filename without source, or use source alone",
    )
  }
  let path = @workspace_path.resolve(workspace_root, filename)
  let scope = @write_scope.WriteScope::create(root=workspace_root)
  let scratch_scope = match scratch_dir {
    Some(root) => Some(@write_scope.WriteScope::create(root~))
    None => None
  }
  async fn check_scope() {
    if scope.deny_reason(path) is Some(reason) &&
      !(scratch_scope is Some(scratch) && scratch.deny_reason(path) is None) {
      fail("save blocked: \{reason}")
    }
    if @write_scope.deny_write(write_scope?, denied_writes?, path)
      is Some(reason) {
      fail("save blocked: \{reason}")
    }
  }
  check_scope()
  let existing = try @fs.read_text(path) catch {
    @os_error.OsError(NotFound, ..) => None
    error => raise error
  } noraise {
    existing => Some(existing)
  }
  if existing is Some(existing) {
    guard existing == source else {
      fail(
        "\{filename} already exists with different content; nothing was overwritten or run. Use the edit tool to change it, choose a new filename, or omit source to run the existing file",
      )
    }
    return path
  }
  if @workspace_path.parent_dir(path) is Some(dir) && dir != "." {
    if denied_writes is Some(denied) &&
      denied.deny_mkdir_reason(dir) is Some(reason) {
      fail("save blocked: \{reason}")
    }
    @fs.mkdir(dir, recursive=true, allow_existing=true)
  }
  check_scope()
  @fs.write_text(path, source, create_mode=CreateNew)
  path
}
