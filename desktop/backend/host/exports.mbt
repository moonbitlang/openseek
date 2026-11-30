///|
/// Imports the workspace analyzer cannot see: the Desktop window host in
/// `desktop/app` is its own module (`desktop/app/moon.work`), outside the root
/// workspace this package is measured in. Every block in this file is used
/// there and nowhere else in the workspace, so `moon ide analyze` reports it as
/// unused. They are exported on purpose, not accidentally.

///|
/// Locate the frontend from the resource directory. The supported
/// development launcher exposes `desktop/` as that directory, while every
/// installed app exposes the package root containing canonical `seekmoon/`.
///
/// Exported for the Desktop window host, which serves it as the window asset
/// (`desktop/app/main.mbt`).
pub async fn frontend_entry_path(resources : @resources.Resources) -> String {
  if !resources.packaged {
    let path = resources.dir
      .dirname()
      .join("desktop-dev.html")
      .normalize()
      .to_string()
    guard @fs.exists(path) else {
      raise HostError("development frontend does not exist: \{path}")
    }
    return path
  }
  let path = resources.dir
    .join(PackagedFrontendEntryPath)
    .normalize()
    .to_string()
  guard @fs.exists(path) else {
    raise HostError("packaged frontend does not exist: \{path}")
  }
  path
}

///|
/// The running .app bundle root, when the executable sits in a macOS bundle
/// layout (`…/Name.app/Contents/MacOS/exe`); None anywhere else — dev
/// binaries and other platforms — which disables self-update.
///
/// Exported for the Desktop window host, whose relaunch-after-update path
/// needs the bundle it is running from (`desktop/app/main.mbt`).
pub fn app_bundle_path(executable : String) -> String? {
  let macos_dir = @pathx.Path(executable).dirname()
  let contents_dir = macos_dir.dirname()
  guard macos_dir.basename() == "MacOS" && contents_dir.basename() == "Contents" else {
    return None
  }
  let bundle = contents_dir.dirname().to_string()
  if bundle.has_suffix(".app") {
    Some(bundle)
  } else {
    None
  }
}

///|
/// Resolve the packaged macOS CEF helper executable when a bundle's outer
/// `.app` directory name no longer matches the packaged helper name (for
/// example, an in-place self-update of an existing `SeekMoon.app` to
/// `MoonBit365`).
///
/// Proton derives its default helper path from the outer `.app` folder name
/// (`<Name> Helper.app`), so launching a `MoonBit365` bundle from
/// `/Applications/SeekMoon.app` fails to locate its renderer unless
/// `PROTON_SUBPROCESS_PATH` points at the helper inside `Contents/Frameworks`.
/// Returns `None` when the default helper already matches the outer bundle
/// name, when not packaged inside a `.app` bundle, when `Contents/Frameworks`
/// is absent, or when no unique base helper exists. Raises `HostError` when an
/// existing `Contents/Frameworks` directory cannot be read.
///
/// Exported for the Desktop window host (`desktop/app/main.mbt`).
pub async fn macos_bundle_subprocess_override(
  resources : @resources.Resources,
) -> String? {
  guard resources.packaged else { return None }
  let resources_dir = resources.dir.normalize()
  guard resources_dir.basename() == "Resources" else { return None }
  let contents_dir = resources_dir.dirname()
  guard contents_dir.basename() == "Contents" else { return None }
  let app_dir = contents_dir.dirname()
  guard app_dir.basename().strip_suffix(".app") is Some(outer_name) &&
    !outer_name.is_empty() else {
    return None
  }
  let frameworks_dir = contents_dir.join("Frameworks")
  let default_helper_name = "\{outer_name} Helper"
  let default_helper = frameworks_dir
    .join("\{default_helper_name}.app")
    .join("Contents")
    .join("MacOS")
    .join(default_helper_name)
  let frameworks_path = frameworks_dir.to_string()
  let default_helper_exists = @fs.exists(default_helper.to_string()) catch {
    error =>
      raise HostError(
        "could not inspect macOS Frameworks directory \{frameworks_path}: \{error}",
      )
  }
  if default_helper_exists {
    return None
  }
  let entries = @fs.readdir(frameworks_path) catch {
    @os_error.OsError(NotFound, ..) => return None
    error =>
      raise HostError(
        "could not read macOS Frameworks directory \{frameworks_path}: \{error}",
      )
  }
  let mut matched : String? = None
  for entry in entries {
    guard entry.strip_suffix(".app") is Some(helper_name) &&
      helper_name.has_suffix(" Helper") else {
      continue
    }
    let candidate = frameworks_dir
      .join(entry)
      .join("Contents")
      .join("MacOS")
      .join(helper_name.to_owned())
      .to_string()
    let candidate_exists = @fs.exists(candidate) catch {
      error =>
        raise HostError(
          "could not inspect macOS helper executable \{candidate}: \{error}",
        )
    }
    if candidate_exists {
      if matched is Some(_) {
        return None
      }
      matched = Some(candidate)
    }
  }
  matched
}

///|
/// Resolve this desktop bundle's working-host resources. Missing visualizer
/// files are reported when exporting, not when starting unrelated services.
///
/// Exported for the Desktop window host, which is the only caller that knows
/// Proton's resource directory and packaging state (`desktop/app/main.mbt`).
pub fn desktop_resources(resources : @resources.Resources) -> HostResources {
  let assets : VizAssets = if resources.packaged {
    let viz = resources.dir.join(PackagedVizDir)
    {
      shell: viz.join("index.html").normalize().to_string(),
      bundle: viz.join("viz_app.js").normalize().to_string(),
    }
  } else {
    let checkout = resources.dir.dirname()
    {
      shell: checkout.join(DevelopmentVizShellPath).normalize().to_string(),
      bundle: checkout.join(DevelopmentVizBundlePath).normalize().to_string(),
    }
  }
  {
    moonbit: DesktopBundle,
    viz: Some(assets),
    skills: Some(
      resources.dir
      .join(if resources.packaged { "seekmoon/skills" } else { "skills" })
      .normalize(),
    ),
  }
}

///|
/// A desktop page reload cannot reclaim its old emulator instances. Retire
/// those PTYs before attaching the new page; WebSocket-owned sessions are
/// cancelled automatically with their connection task group.
///
/// Exported for the Desktop window host, which owns the window's connection
/// and sweeps it on `host.connect` (`desktop/app/internal/extension`).
pub fn HostConnection::close_terminals(self : HostConnection) -> Unit {
  self.terminal.close_all()
}

///|
/// Route a local desktop file click, including targets for the native browser.
/// Bound only on the window so a remote path cannot become a local file URL.
///
/// Exported for the Desktop window host's window-only
/// `host.open_path_preview` command (`desktop/app/internal/extension`).
pub async fn open_path_preview(
  payload : @protocol.OpenPathPayload,
) -> @protocol.OpenPathReply {
  @opener.open_path(payload, preview_browser=true)
}
