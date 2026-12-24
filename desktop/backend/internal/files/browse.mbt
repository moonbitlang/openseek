// The in-app folder picker's data source: list one host directory's
// subdirectories. Unlike `read_directory` this is not scoped to a
// conversation's workspace — its whole purpose is choosing a new workspace
// anywhere on the host, and the gateway's token already gates full host
// access (the engine executes arbitrary tools). The frontend renders the
// picker itself, so desktop and browser share one flow and the directories
// shown are always the host machine's.

///|
/// A refusal (bad path, not a directory, unreadable) travels inside the
/// reply: the local bridge would flatten a raised error down to
/// "op ext:openseek/fs.browse failed".
pub async fn browse(
  payload : @protocol.BrowseDirectoryPayload,
) -> @protocol.BrowseDirectoryReply {
  browse_directory_listing(payload) catch {
    error => BrowseError("\{error}")
  }
}

///|
async fn browse_directory_listing(
  payload : @protocol.BrowseDirectoryPayload,
) -> @protocol.BrowseDirectoryReply {
  let requested = payload.path.unwrap_or("").trim().to_owned()
  // The resource-path root "/" is a real location in every listing's URI
  // space, but on Windows no directory lives there: the level above the
  // drive roots is the drive list, and answering it is what lets the picker
  // reach another drive letter.
  if requested == "/" && @async.platform is Windows {
    return Drives(entries=windows_drive_list())
  }
  let target : @pathx.Absolute = if requested.is_empty() {
    guard @home.dir() is Some(home) else { raise NoHomeDirectory }
    home.resolve()
  } else {
    // Breadcrumb and directory-row clicks return the URI path from the
    // preceding reply, including `/C:/...` on Windows.
    @pathx.Absolute::parse_resource_path(requested) catch {
      InvalidResourcePath =>
        // Pasted paths also accept native Windows spelling, `~`, and relative
        // paths. Only this input-format mismatch selects the native parser.
        @home.expand(Path(requested)).resolve()
    }
  }
  let dir = target.normalize()
  // Fail before reading a directory we cannot name back to the frontend.
  // In particular, UNC cannot share the resource URI's device authority.
  let encoded_dir = dir.resource_path()
  let kind = @fs.kind(dir.to_string()) catch {
    _ => raise InvalidRequest("no such directory: \{dir}")
  }
  guard kind is Directory else {
    raise InvalidRequest("not a directory: \{dir}")
  }
  let names = @fs.readdir(dir.to_string())
  // Lexicographic, not shortlex — see the note in `read_directory`.
  names.sort_by((a, b) => a.lexical_compare(b))
  let entries : Array[String] = []
  for name in names {
    if name.has_prefix(".") {
      continue
    }
    let child = dir.join((name : @pathx.Relative)).to_string()
    let is_dir = (@fs.kind(child) catch { _ => Unknown }) is Directory
    if is_dir {
      entries.push(name)
    }
  }
  // Parent discovery is only used to serialize the picker reply, so drop the
  // absolute classification at this output boundary.
  let parent_path = dir.to_path().dirname()
  let parent = if parent_path.to_string() == dir.to_string() {
    None
  } else {
    Some(parent_path.resolve().resource_path())
  }
  Listing(path=encoded_dir, parent~, entries~)
}

///|
/// Create one folder directly under a location the picker already listed,
/// then return the new folder's listing. The frontend can therefore enter the
/// folder using the same fenced reply path as ordinary navigation.
pub async fn create_directory(
  payload : @protocol.CreateDirectoryPayload,
) -> @protocol.BrowseDirectoryReply {
  create_directory_listing(payload) catch {
    error => BrowseError("\{error}")
  }
}

///|
async fn create_directory_listing(
  payload : @protocol.CreateDirectoryPayload,
) -> @protocol.BrowseDirectoryReply {
  let name = payload.name.trim().to_owned()
  guard !name.is_empty() else {
    raise InvalidRequest("folder name cannot be empty")
  }
  guard name != "." && name != ".." && !name.contains_any(chars="/\\") else {
    raise InvalidRequest("folder name must be a single name")
  }
  let parent = @pathx.Absolute::parse_resource_path(payload.parent)
  let kind = @fs.kind(parent.to_string()) catch {
    _ => raise InvalidRequest("no such directory: \{parent}")
  }
  guard kind is Directory else {
    raise InvalidRequest("not a directory: \{parent}")
  }
  let target = parent.join((name : @pathx.Relative)).normalize()
  // `name` is a single leaf, but keep this containment assertion close to the
  // mutation so future path-policy changes cannot turn it into traversal.
  // Compare relative paths: normalization preserves a parent's trailing slash,
  // and dirname uses host separators rather than the serialized path spelling.
  guard target.relative_to(root=parent) is Some(relative) &&
    relative == (name : @pathx.Relative) else {
    raise InvalidRequest("folder name must be a single name")
  }
  if @fs.exists(target.to_string()) {
    raise InvalidRequest("a folder named “\{name}” already exists")
  }
  @fs.mkdir(target.to_string())
  browse_directory_listing({ path: Some(target.resource_path()), })
}

///|
/// The mounted Windows drives, by probing every letter: 26 stats are cheap
/// next to the listing's readdir, and a letter without media simply fails
/// the probe. Spellings are bare ("C:") because they are the drive list's
/// row names; the frontend enters a drive through its resource path.
async fn windows_drive_list() -> Array[String] {
  let drives : Array[String] = []
  for letter in "ABCDEFGHIJKLMNOPQRSTUVWXYZ" {
    let kind = @fs.kind("\{letter}:\\") catch { _ => continue }
    if kind is Directory {
      drives.push("\{letter}:")
    }
  }
  drives
}
