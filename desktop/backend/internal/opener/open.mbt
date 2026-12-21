// Opening a file reference: text, Office documents, and PDFs go to the file
// panel, raster images can use the native browser, and checkout-local directories
// go to its Files tree, and other existing paths go to the platform opener.
// Position suffixes apply only to built-in text files.

///|
priv struct ResolvedHostReference {
  base : @pathx.Absolute?
  resolution : Resolution
}

///|
/// Resolve one transcript path once for both Open and Show in Folder. Keeping
/// cwd fallback, home expansion, position suffixes, and missing-path handling
/// here prevents the two user actions from drifting into different security
/// or path semantics.
async fn resolve_host_reference(
  payload : @protocol.OpenPathPayload,
) -> Result[ResolvedHostReference, String] {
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
        error => raise error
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
  let resolution = Reference(target.0).resolve()
  if resolution is MissingPath(path) {
    return Err("File does not exist: \{path}")
  }
  Ok({ base, resolution, })
}

///|
/// Refusals travel inside the reply as `Refused(message)` rather than as a
/// raised error: the local bridge flattens a raise to the generic
/// "op ext:openseek/host.open_path failed" and hides the reason.
pub async fn open_path(
  payload : @protocol.OpenPathPayload,
  preview_browser~ : Bool = false,
) -> @protocol.OpenPathReply {
  let reference = match resolve_host_reference(payload) {
    Ok(reference) => reference
    Err(message) => return Refused(message)
  }
  let base = reference.base
  let resolution = reference.resolution
  if resolution is EditorPath(path~, line~, column~) {
    // Text documents are addressed independently of the conversation checkout.
    // Keep the protocol path in URI form, including for an external symlink.
    guard @pathx.Path(path).to_absolute() is Some(absolute) &&
      absolute.to_uri_path() is Some(resource) else {
      return Refused("Invalid absolute file path: \{path}")
    }
    return Editor({ path: resource, line, column, })
  }
  let system_path = match resolution {
    BrowserPath(path) if preview_browser => {
      guard @pathx.Path(path).to_absolute() is Some(absolute) &&
        absolute.to_uri_path() is Some(resource) else {
        return Refused("Invalid absolute file path: \{path}")
      }
      return Browser(resource)
    }
    BrowserPath(path) | SystemPath(path) => path
    _ => return Refused("Could not resolve path")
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
/// Resolve and reveal the same path that `open_path` would route, but never
/// substitute the built-in editor or a default application for the file
/// manager. Position suffixes identify the underlying file.
pub async fn reveal_path(
  payload : @protocol.OpenPathPayload,
) -> @protocol.RevealPathReply {
  let reference = match resolve_host_reference(payload) {
    Ok(reference) => reference
    Err(message) => return RevealRefused(message)
  }
  let path = match reference.resolution {
    EditorPath(path~, ..) => path
    BrowserPath(path) | SystemPath(path) => path
    MissingPath(path) => return RevealRefused("File does not exist: \{path}")
  }
  let code = @platform.reveal_path(path) catch {
    error => return RevealRefused("Could not show \{path}: \{error}")
  }
  if code == 0 {
    Revealed
  } else {
    RevealRefused("Could not show \{path}")
  }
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
