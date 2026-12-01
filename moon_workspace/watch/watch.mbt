///|
/// The immutable selection captured by one watcher. `paths` contains every
/// explicitly selected file/directory and its ancestors. `directories`
/// additionally keeps each selected directory's immediate children so create,
/// remove, and rename events can be discovered without descending further.
#derive(Debug, Eq)
pub struct WatchInterest {
  paths : Set[@pathx.Relative]
  directories : Set[@pathx.Relative]
  recursive : Bool
}

///|
pub fn WatchInterest::WatchInterest(
  payload : @protocol.WatchWorkspacePayload,
) -> WatchInterest {
  let interest = {
    paths: Set([]),
    directories: Set([]),
    recursive: payload.recursive.unwrap_or(false),
  }
  for path in payload.files {
    let path = @pathx.Relative(path).normalize()
    // A recursive watcher already covers ordinary workspace paths. Retain
    // only explicit selections beneath a pruned directory; this makes shallow
    // explorer changes compare equal without losing deliberately opened files.
    if !interest.recursive || @file_search_policy.excludes_directory(path.0) {
      interest.remember(path)
    }
  }
  for path in payload.directories {
    let path = @pathx.Relative(path).normalize()
    if !interest.recursive || @file_search_policy.excludes_directory(path.0) {
      interest.directories.insert(path)
      interest.remember(path)
    }
  }
  interest
}

///|
/// Retain `path` and each directory needed to reach it from the watch root.
fn WatchInterest::remember(
  self : WatchInterest,
  path : @pathx.Relative,
) -> Unit {
  let mut prefix = ""
  for segment in path.0.split("/") {
    if !segment.is_empty() {
      prefix = if prefix.is_empty() {
        segment.to_owned()
      } else {
        "\{prefix}/\{segment}"
      }
      self.paths.insert(Relative(prefix))
    }
  }
}

///|
/// Keep selected paths, their ancestors, and one level below every selected
/// directory. A child directory is opened so its own create/remove can be
/// observed, but its descendants are ignored unless that directory is also
/// selected or leads to an opened file.
fn WatchInterest::ignores(self : WatchInterest, path : @pathx.Relative) -> Bool {
  // Open files and their ancestors are explicit selections. Keep them even
  // under a conventionally ignored directory without admitting that
  // directory's unrelated siblings.
  if self.paths.contains(path) {
    return false
  }
  // An explicitly expanded directory also retains its immediate children.
  // This check precedes recursive pruning so an ignored directory can still
  // keep its visible explorer listing current.
  for directory in self.directories {
    if directory.is_root() {
      if !path.0.contains("/") {
        return false
      }
    } else if path.0.strip_prefix("\{directory.0}/") is Some(rest) &&
      !rest.contains("/") {
      return false
    }
  }
  // A live workspace index needs structural events from directories that have
  // no indexed file yet and from paths beyond the bounded frontend result.
  // Reuse file search's directory policy so dependency/build churn remains
  // pruned even though the native watcher itself is recursive.
  if self.recursive {
    return @file_search_policy.excludes_descendant(path.0)
  }
  true
}

///|
fn fs_event(event : @fs.FsEvent) -> @protocol.FsEventPayload {
  match event {
    Modify(path) => { kind_: "modify", path, old_path: None, }
    Create(path) => { kind_: "create", path, old_path: None, }
    Remove(path) => { kind_: "remove", path, old_path: None, }
    Rename(old~, new~) => { kind_: "rename", path: new, old_path: Some(old), }
  }
}

///|
test "filesystem events keep their concrete kind and paths on the wire" {
  assert_eq(fs_event(Rename(old="src/old.mbt", new="src/new.mbt")), {
    kind_: "rename",
    path: "src/new.mbt",
    old_path: Some("src/old.mbt"),
  })
  assert_eq(fs_event(Modify("README.md")), {
    kind_: "modify",
    path: "README.md",
    old_path: None,
  })
}

// The watcher's pruning rules and the stat op's wire shapes.

///|
test "watch interest retains selected files, listed children, and ancestors" {
  let payload : @protocol.WatchWorkspacePayload = {
    path: "/work/project",
    files: ["src/main.mbt", "node_modules/pkg/index.js"],
    directories: ["", "docs"],
    recursive: Some(false),
    generation: "page-a:7",
  }
  let interest = WatchInterest(payload)
  // Root rows and one level under an expanded directory stay observable.
  assert_false(interest.ignores(Relative("README.md")))
  assert_false(interest.ignores(Relative("src")))
  assert_false(interest.ignores(Relative("docs/guide.md")))
  assert_false(interest.ignores(Relative("docs/reference")))
  assert_true(interest.ignores(Relative("docs/reference/deep.md")))
  // An opened file and all of its ancestors override conventional churn
  // directory names without admitting their unrelated siblings.
  assert_false(interest.ignores(Relative("src/main.mbt")))
  assert_true(interest.ignores(Relative("src/other.mbt")))
  assert_false(interest.ignores(Relative("node_modules")))
  assert_false(interest.ignores(Relative("node_modules/pkg")))
  assert_false(interest.ignores(Relative("node_modules/pkg/index.js")))
  assert_true(interest.ignores(Relative("node_modules/other/index.js")))
}

///|
test "recursive watch interest covers non-indexed workspace directories" {
  let interest = WatchInterest({
    path: "/work/project",
    files: ["node_modules/pkg/index.js"],
    directories: ["node_modules/vendor"],
    recursive: Some(true),
    generation: "page-a:8",
  })
  assert_false(interest.ignores(Relative("empty/deep/new.mbt")))
  assert_false(interest.ignores(Relative("beyond-result-cap/new.mbt")))
  assert_false(interest.ignores(Relative("node_modules")))
  assert_false(interest.ignores(Relative("node_modules/pkg")))
  assert_false(interest.ignores(Relative("node_modules/pkg/index.js")))
  assert_true(interest.ignores(Relative("node_modules/other")))
  assert_false(interest.ignores(Relative("node_modules/vendor/new.js")))
  assert_true(interest.ignores(Relative("node_modules/vendor/deep/new.js")))
  // An ignored basename itself remains observable because it can be a regular
  // file. If it is a directory, only its descendants are pruned.
  assert_false(interest.ignores(Relative("_build")))
  assert_true(interest.ignores(Relative("_build/cache")))
}

///|
test "recursive watch interest ignores shallow non-pruned selections" {
  let initial = WatchInterest({
    path: "/work/project",
    files: ["src/main.mbt"],
    directories: ["", "src"],
    recursive: Some(true),
    generation: "page-a:8",
  })
  let navigated = WatchInterest({
    path: "/work/project",
    files: ["docs/guide.md"],
    directories: ["", "docs"],
    recursive: Some(true),
    generation: "page-a:9",
  })
  assert_eq(initial, navigated)
}

///|
pub struct Watcher(@fs.Watcher)

///|
pub async fn Watcher::open(root : String, interest? : WatchInterest) -> Watcher {
  Watcher(
    @fs.Watcher(root, ignored_paths=path => {
      interest.map_or(false, selection => {
        selection.ignores(@pathx.Relative(path).normalize())
      })
    }),
  )
}

///|
pub fn Watcher::close(self : Watcher) -> Unit {
  self.0.close()
}

///|
pub async fn Watcher::wait(self : Watcher) -> Array[@protocol.FsEventPayload] {
  for ;; {
    // TODO(upstream): EINTR looping should be done in async. macOS kqueue may
    // return EINTR when an unrelated process signal lands between the
    // non-blocking event probe and its async wait. No event was consumed, so
    // retrying preserves Watcher::wait's contract. A task cancellation must
    // still propagate so replacing this watcher cannot keep the retired child
    // alive.
    let events = self.0.wait() catch {
      // `EINTR` is 4 on both Linux and macOS, and has no `Kind` of its own.
      @os_error.OsError(_, raw_code=4, ..) if @async.platform is (Linux | MacOS) =>
        continue
      error => raise error
    }
    return events.map(fs_event)
  }
}
