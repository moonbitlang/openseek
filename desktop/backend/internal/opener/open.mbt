// Opening a file reference: text, Office documents, and PDFs go to the file
// panel, raster images can use the native browser, and checkout-local directories
// go to its Files tree, and other existing paths go to the platform opener.
// Position suffixes apply only to built-in text files.

///|
priv struct LocatedHostReference {
  base : @pathx.Absolute?
  existing : ExistingPath
}

///|
/// Locate one transcript path once for both Open and Show in Folder without
/// opening or reading file contents. Keeping cwd fallback, home expansion,
/// position suffixes, and missing-path handling here prevents the two user
/// actions from drifting into different security or path semantics.
async fn locate_host_reference(
  payload : @protocol.OpenPathPayload,
) -> Result[LocatedHostReference, String] {
  // A live run hands us its cwd; a resumed conversation has none, so fall back
  // to the directory the session's engine runs in.
  let base = match payload.cwd {
    Some(cwd) => {
      let cwd = @pathx.Absolute::parse_resource_path(cwd) catch {
        InvalidResourcePath => return Err("Invalid working directory")
      }
      Some(cwd)
    }
    None =>
      @work_dir.session_cwd(payload.session) catch {
        @workspaces.WorkspaceError(message) => return Err(message)
        error => return Err("Could not resolve working directory: \{error}")
      }
  }
  let path = @home.expand(Path(payload.path))
  // Absolute system targets do not need a conversation checkout. Relative
  // paths still need one so they never fall back to the host process's cwd.
  if base is None && !path.is_host_absolute() {
    return Err("This conversation has no working directory")
  }
  let target = @work_dir.open_target(base, path)
  guard !target.0.is_empty() else { return Err("Empty path") }
  let located = Reference(target.0).locate() catch {
    error => return Err("Could not inspect \{target.0}: \{error}")
  }
  match located {
    Found(existing) => Ok({ base, existing, })
    Missing(missing) => Err("File does not exist: \{missing}")
  }
}

///|
/// Refusals travel inside the reply as `Refused(message)` rather than as a
/// raised error: the local bridge flattens a raise to the generic
/// "op ext:openseek/host.open_path failed" and hides the reason.
pub async fn open_path(
  payload : @protocol.OpenPathPayload,
  preview_browser~ : Bool = false,
) -> @protocol.OpenPathReply {
  let located = match locate_host_reference(payload) {
    Ok(located) => located
    Err(message) => return Refused(message)
  }
  let base = located.base
  let resolution = located.existing.resolve() catch {
    error =>
      return Refused("Could not inspect \{located.existing.path}: \{error}")
  }
  let system_path = match resolution {
    EditorPath(path~, line~, column~) => {
      // Text documents are addressed independently of the conversation checkout.
      // Keep the protocol path in URI form, including for an external symlink.
      guard @pathx.Path(path).to_absolute() is Some(absolute) &&
        absolute.to_uri_path() is Some(resource) else {
        return Refused("Invalid absolute file path: \{path}")
      }
      return Editor({ path: resource, line, column, })
    }
    BrowserPath(path) if preview_browser => {
      guard @pathx.Path(path).to_absolute() is Some(absolute) &&
        absolute.to_uri_path() is Some(resource) else {
        return Refused("Invalid absolute file path: \{path}")
      }
      return Browser(resource)
    }
    BrowserPath(path) | SystemPath(path) => path
  }
  // A literal directory inside this conversation belongs to the built-in Files
  // tree, except for macOS application bundles, which belong to LaunchServices.
  // Check both its lexical and real path so an in-checkout symlink cannot expose
  // a directory outside the checkout. Files retain the upstream text
  // classification above; other paths retain the system-opener policy.
  if base is Some(root) &&
    @pathx.Path(system_path).to_absolute() is Some(absolute) &&
    (absolute.relative_to(root~) catch {
      CurrentDirectoryUnavailable =>
        return Refused(
          "Could not resolve directory: current directory is unavailable",
        )
    })
    is Some(relative) {
    let kind = Some(@fs.kind(system_path)) catch { _ => None }
    if kind is Some(Directory) &&
      should_reveal_checkout_directory(
        system_path,
        is_darwin=@async.platform is MacOS,
      ) {
      let real_root_text = Some(@fs.realpath(root.to_string())) catch {
        _ => None
      }
      let real_path_text = Some(@fs.realpath(system_path)) catch { _ => None }
      if real_root_text is Some(real_root_text) &&
        real_path_text is Some(real_path_text) &&
        @pathx.Path(real_root_text).to_absolute() is Some(real_root) &&
        @pathx.Path(real_path_text).to_absolute() is Some(real_path) &&
        (real_path.relative_to(root=real_root) catch {
          CurrentDirectoryUnavailable =>
            return Refused(
              "Could not resolve directory: current directory is unavailable",
            )
        })
        is Some(_) {
        return Directory({ path: relative.0, })
      }
    }
  }
  let code = @platform.open_path(system_path) catch {
    error => return Refused("Could not open \{system_path}: \{error}")
  }
  guard code == 0 else { return Refused("Could not open \{system_path}") }
  Opened
}

///|
async fn reveal_existing_path(
  path : String,
  reveal : async (String) -> Int32,
) -> @protocol.RevealPathReply {
  let code = reveal(path) catch {
    error => return RevealRefused("Could not show \{path}: \{error}")
  }
  if code == 0 {
    Revealed
  } else {
    RevealRefused("Could not show \{path}")
  }
}

///|
async fn reveal_path_with(
  payload : @protocol.OpenPathPayload,
  reveal : async (String) -> Int32,
) -> @protocol.RevealPathReply {
  let located = match locate_host_reference(payload) {
    Ok(located) => located
    Err(message) => return RevealRefused(message)
  }
  reveal_existing_path(located.existing.path, reveal)
}

///|
/// Locate and reveal the same transcript path that `open_path` would target,
/// without opening or reading file contents. Position suffixes identify the
/// underlying file.
pub async fn reveal_path(
  payload : @protocol.OpenPathPayload,
) -> @protocol.RevealPathReply {
  reveal_path_with(payload, @platform.reveal_path)
}

///|
async fn reveal_resource_with(
  payload : @protocol.RevealResourcePayload,
  reveal : async (String) -> Int32,
) -> @protocol.RevealPathReply {
  let path = @pathx.Absolute::parse_resource_path(payload.path) catch {
    InvalidResourcePath => return RevealRefused("Invalid file path")
  }
  let target = path.to_string()
  let exists = @fs.exists(target) catch {
    error => return RevealRefused("Could not inspect \{target}: \{error}")
  }
  guard exists else { return RevealRefused("File does not exist: \{target}") }
  reveal_existing_path(target, reveal)
}

///|
/// Reveal an already-resolved local resource path (`/c:/...` on Windows,
/// `/...` on POSIX) in the host file manager without transcript suffix
/// stripping or file content reads.
pub async fn reveal_resource(
  payload : @protocol.RevealResourcePayload,
) -> @protocol.RevealPathReply {
  reveal_resource_with(payload, @platform.reveal_path)
}

///|
async test "reveal_path shares open_path reference refusals" {
  let root = @fs.tmpdir(prefix="openseek-host-reveal-missing-")
  defer @fs.remove(root, recursive=true)
  let missing = @pathx.Path(root).join("missing.mbt")
  let reply = reveal_path({
    session: "unused-for-absolute-path",
    cwd: None,
    path: "\{missing}:12",
  })
  guard reply is RevealRefused(message) &&
    message.strip_prefix("File does not exist: ") is Some(path) else {
    fail("expected Reveal to refuse the missing file")
  }
  assert_eq(@pathx.Path(path.to_owned()).normalize(), missing.normalize())
}

///|
async test "reveal_path does not read locked file contents and refuses invalid Windows names" {
  let root = @fs.tmpdir(prefix="openseek-host-reveal-locked-")
  defer @fs.remove(root, recursive=true)
  let lock_path = @pathx.Path(root).join("session.lock").normalize().to_string()
  let handle = @fs.open(lock_path, mode=ReadWrite, create_mode=CreateOrTruncate)
  defer handle.close()
  handle.lock(Exclusive)
  defer handle.unlock()
  let cwd = @pathx.Path(@fs.realpath(root))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  let seen : Array[String] = []
  let reply = reveal_path_with(
    { session: "unused", cwd: Some(cwd), path: "session.lock", },
    path => {
      seen.push(path)
      0
    },
  )
  assert_eq(reply, Revealed)
  assert_eq(seen.length(), 1)
  if @async.platform is Windows {
    let invalid = reveal_path_with(
      { session: "unused", cwd: Some(cwd), path: "\{cwd}/session.lock", },
      _ => 0,
    )
    assert_true(invalid is RevealRefused(_))
  }
}

///|
async test "reveal_resource decodes host resource paths without suffix stripping" {
  let root = @fs.tmpdir(prefix="openseek-host-reveal-resource-")
  defer @fs.remove(root, recursive=true)
  let file = @pathx.Path(root).join("moonbit-overview-1p.pdf").normalize()
  @fs.write_text(file.to_string(), "%PDF-1.7\n", create_mode=CreateOrTruncate)
  let resource = @pathx.Path(@fs.realpath(file.to_string()))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  let seen : Array[String] = []
  let ok = reveal_resource_with({ path: resource, }, path => {
    seen.push(path)
    0
  })
  assert_eq(ok, Revealed)
  assert_eq(seen.length(), 1)
  assert_eq(@fs.realpath(seen[0]), @fs.realpath(file.to_string()))
  if @async.platform is Windows {
    assert_false(seen[0].contains("/"))
  }
  // Position suffixes are never stripped on an already-resolved resource path.
  let suffixed = reveal_resource_with({ path: "\{resource}#L10", }, _ => 0)
  assert_true(suffixed is RevealRefused(_))
  let invalid = reveal_resource_with({ path: "relative/path.pdf", }, _ => 0)
  assert_eq(invalid, RevealRefused("Invalid file path"))
}

///|
async fn should_reveal_checkout_directory(
  path : String,
  is_darwin~ : Bool,
) -> Bool {
  guard is_darwin && path.has_suffix(".app") else { return true }
  let info_plist = "\{path}/Contents/Info.plist"
  let info_kind = Some(@fs.kind(info_plist)) catch { _ => None }
  !(info_kind is Some(Regular))
}

///|
async test "open_path only requires a working directory for relative paths" {
  let root = @fs.tmpdir(prefix="openseek-host-open-without-cwd-")
  defer @fs.remove(root, recursive=true)
  let missing_path = @pathx.Path(root).join("missing.bin")
  // The absolute target reached the existence check (not the working-
  // directory gate), proving it was treated as an absolute system path.
  let absolute_missing = open_path({
    session: "",
    cwd: None,
    path: missing_path.to_string(),
  })
  guard absolute_missing is Refused(message) &&
    message.strip_prefix("File does not exist: ") is Some(path) else {
    fail("expected Open to refuse the missing file")
  }
  assert_eq(@pathx.Path(path.to_owned()).normalize(), missing_path.normalize())
  let relative_missing = open_path({
    session: "",
    cwd: None,
    path: "missing.bin",
  })
  assert_eq(
    relative_missing,
    Refused("This conversation has no working directory"),
  )
  let text_path = "\{root}/source.mbt"
  @fs.write_text(text_path, "fn main {}", create_mode=CreateOrTruncate)
  let editor_without_cwd = open_path({
    session: "",
    cwd: None,
    path: text_path,
  })
  assert_eq(
    editor_without_cwd,
    Editor({
      path: @pathx.Path(text_path).to_absolute().unwrap().to_uri_path().unwrap(),
      line: None,
      column: None,
    }),
  )
}

///|
async test "open_path returns workspace editor positions without a system open" {
  let dir = @fs.tmpdir(prefix="openseek-host-open-editor-")
  defer @fs.remove(dir, recursive=true)
  let file = "\{dir}/source.mbt"
  @fs.write_text(file, "fn main {}", create_mode=CreateOrTruncate)
  let cwd = @pathx.Path(@fs.realpath(dir))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  let reply = open_path({
    session: "unused-for-explicit-cwd",
    cwd: Some(cwd),
    path: "source.mbt:2738:17",
  })
  assert_eq(
    reply,
    Editor({ path: "\{cwd}/source.mbt", line: Some(2738), column: Some(17), }),
  )
  @fs.mkdir("\{dir}/src")
  let directory_reply = open_path({
    session: "unused-for-explicit-cwd",
    cwd: Some(cwd),
    path: "src",
  })
  assert_eq(directory_reply, Directory({ path: "src", }))
  @fs.write_binary(
    "\{dir}/picture",
    b"\x89PNG\x0d\x0a\x1a\x0a",
    create_mode=CreateOrTruncate,
  )
  assert_eq(
    open_path(
      { session: "unused", cwd: Some(cwd), path: "picture", },
      preview_browser=true,
    ),
    Browser("\{cwd}/picture"),
  )
}

///|
async test "macOS application bundles bypass the workspace Files tree" {
  let dir = @fs.tmpdir(prefix="openseek-host-open-app-bundle-")
  let bundle = "\{dir}/MoonBit365.app"
  @fs.mkdir("\{bundle}/Contents", recursive=true)
  @fs.write_text(
    "\{bundle}/Contents/Info.plist",
    "<?xml version=\"1.0\"?>",
    create_mode=CreateOrTruncate,
  )
  assert_false(should_reveal_checkout_directory(bundle, is_darwin=true))
  assert_true(should_reveal_checkout_directory(bundle, is_darwin=false))
  let suffix_only = "\{dir}/NotAnApplication.app"
  @fs.mkdir(suffix_only)
  assert_true(should_reveal_checkout_directory(suffix_only, is_darwin=true))
}

///|
async test "open_path allows explicit references to text outside the workspace" {
  let root = @fs.tmpdir(prefix="openseek-host-open-boundary-")
  defer @fs.remove(root, recursive=true)
  let dir = "\{root}/workspace"
  @fs.mkdir(dir)
  let cwd = @pathx.Path(@fs.realpath(dir))
    .to_absolute()
    .unwrap()
    .to_uri_path()
    .unwrap()
  let outside = @pathx.Path(@fs.realpath(root)).join("outside.txt")
  @fs.write_text(outside.to_string(), "outside", create_mode=CreateOrTruncate)
  let parent_reply = open_path({
    session: "unused-for-explicit-cwd",
    cwd: Some(cwd),
    path: "../outside.txt#L7",
  })
  assert_eq(
    parent_reply,
    Editor({
      path: outside.to_absolute().unwrap().resource_path(),
      line: Some(7),
      column: None,
    }),
  )
  // A file symlink must keep its own resource URI, not the target's URI.
  @fs.symlink(target=outside.to_string(), "\{dir}/linked.txt") catch {
    // ERROR_PRIVILEGE_NOT_HELD: only the optional file-symlink case needs it.
    @os_error.OsError(_, raw_code=1314, ..) if @async.platform is Windows =>
      return
    error => raise error
  }
  assert_eq(
    open_path({
      session: "unused-for-explicit-cwd",
      cwd: Some(cwd),
      path: "linked.txt",
    }),
    Editor({ path: "\{cwd}/linked.txt", line: None, column: None, }),
  )
}
