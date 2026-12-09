///|
const ShareSeedHashFile : String = ".hash"

///|
fn join_path(base : String, child : String) -> String {
  @path.Path(base).join(Path(child)).to_string()
}

///|
/// Process-wide serialization for `~/.openseek/share` updates, paired with the
/// cross-process `share.lock` sidecar shared by CLI `setup` and Desktop.
let share_lock : @semaphore.Semaphore = Semaphore(1, initial_value=1)

///|
async fn open_regular_lock_file(path : String) -> @fs.File {
  let created = Some(
    @fs.open(path, mode=ReadWrite, create_mode=CreateNew, permission=0o600),
  ) catch {
    _ => None
  }
  if created is Some(file) {
    return file
  }
  let regular = (@fs.kind(path, follow_symlink=false) is Regular) catch {
    _ => false
  }
  guard regular else {
    fail("\{path} is not a regular file; refusing to lock through it")
  }
  @fs.open(path, mode=ReadWrite, create_mode=OpenExisting)
}

///|
async fn remove_if_exists(path : String) -> Unit {
  try @fs.kind(path, follow_symlink=false) catch {
    @os_error.OsError(NotFound, ..) => ()
    error => raise error
  } noraise {
    Directory => @fs.remove(path, recursive=true)
    _ => @fs.remove(path)
  }
}

///|
async fn read_trimmed_if_exists(path : String) -> String? {
  let raw = @fs.read_text(path) catch {
    @os_error.OsError(NotFound, ..) => return None
    error => raise error
  }
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    None
  } else {
    Some(trimmed)
  }
}

///|
async fn replace_share_locked(source~ : String, target~ : String) -> Unit {
  let parent = @path.Path(target).dirname().to_string()
  let staging = join_path(parent, ".share.staging")
  remove_if_exists(staging)
  errdefer @async.protect_from_cancel(() => {
    remove_if_exists(staging) catch {
      _ => ()
    }
  })
  copy_tree(source, staging)
  @async.protect_from_cancel(() => {
    remove_if_exists(target)
    @fs.rename(staging, target, replace=false)
  })
}

///|
async fn[T] with_share_lock(target : String, action : async () -> T) -> T {
  let parent = @path.Path(target).dirname().to_string()
  @fs.mkdir(parent, recursive=true, allow_existing=true)
  share_lock.acquire()
  defer share_lock.release()
  let lock = open_regular_lock_file(join_path(parent, "share.lock"))
  defer lock.close()
  @async.with_timeout(1200000, () => lock.lock(Exclusive))
  action()
}

///|
/// Unconditionally replace `target` (typically `~/.openseek/share`) with
/// `source`, serialized across processes via `<parent>/share.lock` and staged
/// on the same filesystem before swapping.
async fn install_share(source~ : String, target~ : String) -> Unit {
  with_share_lock(target, () => replace_share_locked(source~, target~))
}

///|
/// Sync a hashed `source` seed (containing `.hash`) into `target` (typically
/// `~/.openseek/share`).
///
/// Reuses an existing `target` directory when `target/.hash` already matches
/// `source/.hash`, preserving user edits across restarts of the same version.
/// Replaces `target` when it is absent or its `.hash` differs. Returns `true`
/// when `target` was written.
pub async fn sync_share(source~ : String, target~ : String) -> Bool {
  guard read_trimmed_if_exists(join_path(source, ShareSeedHashFile))
    is Some(seed_hash) else {
    return false
  }
  let target_hash = join_path(target, ShareSeedHashFile)
  let fast_match = try
    @fs.kind(target) is Directory &&
    read_trimmed_if_exists(target_hash) == Some(seed_hash)
  catch {
    _ => false
  }
  if fast_match {
    return false
  }
  with_share_lock(target, () => {
    if @fs.exists(target) {
      guard @fs.kind(target) is Directory else {
        fail("bundled share target exists and is not a directory: \{target}")
      }
      if read_trimmed_if_exists(target_hash) == Some(seed_hash) {
        return false
      }
    }
    replace_share_locked(source~, target~)
    true
  })
}

///|
async fn verify_installed_share(root : String) -> Unit {
  let target = join_path(root, "share")
  with_share_lock(target, () => {
    guard @fs.kind(target) is Directory else {
      fail("bundled resources path is not a directory: \{target}")
    }
  })
}
