///|
#derive(Debug)
pub(all) suberror DirectoryError {
  InvalidConversationId
  NotConversationDirectory(@pathx.Absolute)
}

///|
/// The ID must name one child on both Unix and Windows. Windows can strip
/// trailing dots and spaces or interpret a colon as a drive prefix.
pub fn directory(
  root : @pathx.Absolute,
  conversation : String,
) -> @pathx.Absolute raise DirectoryError {
  guard !conversation.is_empty() &&
    !conversation.contains_any(chars="/\\:\u{0}") &&
    !conversation.has_suffix(".") &&
    !conversation.has_suffix(" ") else {
    raise InvalidConversationId
  }
  root.join(Relative(conversation))
}

///|
/// A link to another conversation must never stand in for this directory.
async fn require_directory(dir : @pathx.Absolute) -> Unit {
  guard @fs.kind(dir.to_string(), follow_symlink=false) is Directory else {
    raise NotConversationDirectory(dir)
  }
}

///|
/// Create the working directory on first use, or reuse its existing files.
/// The host supplies a root dedicated to standalone conversations.
pub async fn ensure_directory(
  root : @pathx.Absolute,
  conversation : String,
) -> @pathx.Absolute {
  let dir = directory(root, conversation)
  @fs.mkdir(dir.to_string(), recursive=true) catch {
    @os_error.OsError(AlreadyExists, ..) => require_directory(dir)
    error => raise error
  }
  dir
}

///|
/// Remove this conversation's files after the host confirms permanent
/// deletion. A conversation that never needed a directory has no files.
pub async fn remove_directory(
  root : @pathx.Absolute,
  conversation : String,
) -> Unit {
  let dir = directory(root, conversation)
  require_directory(dir) catch {
    @os_error.OsError(NotFound, ..) => return
    error => raise error
  }
  @fs.remove(dir.to_string(), recursive=true, allow_missing=true)
}
