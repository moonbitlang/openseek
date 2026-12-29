///|
/// Never follow a workspace symlink to read or publish editor metadata.
pub async fn directory(root : String, create~ : Bool) -> String? {
  let mut dir = root
  for part in Directory.split("/") {
    dir = "\{dir}/\{part}"
    if create {
      @fs.mkdir(dir) catch {
        @os_error.OsError(AlreadyExists, ..) => ()
        err => raise err
      }
    }
    let kind = @fs.kind(dir, follow_symlink=false) catch {
      @os_error.OsError(NotFound, ..) => return None
      err => raise err
    }
    guard kind is Directory else { fail("Invalid PDF edit directory: \{dir}") }
  }
  Some(dir)
}
