///|
const WindowsErrorPathNotFound : Int32 = 3

///|
/// Windows also reports ERROR_PATH_NOT_FOUND when a storage path descends
/// through a file. Walk back to the first existing ancestor to distinguish that
/// failure from a directory or preference that has not been created yet.
async fn host_storage_missing(path : @pathx.Path, error : Error) -> Bool {
  match error {
    @os_error.OsError(NotFound, raw_code=WindowsErrorPathNotFound, ..) if @async.platform
      is Windows =>
      for child = path {
        let parent = child.dirname()
        guard parent != child else { return true }
        try @fs.kind(parent.to_string()) catch {
          @os_error.OsError(NotFound, ..) => continue parent
          error => raise error
        } noraise {
          kind => return kind is Directory
        }
      }
    @os_error.OsError(NotFound, ..) => true
    _ => false
  }
}
