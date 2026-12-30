///|
/// Imports the workspace analyzer cannot see: the Desktop window host in
/// `desktop/app` is its own module (`desktop/app/moon.work`), outside the root
/// workspace this package is measured in. Every block in this file is used
/// there and nowhere else in the workspace, so `moon ide analyze` reports it as
/// unused. They are exported on purpose, not accidentally.

///|
/// Locate the frontend from the resource directory holding canonical
/// `seekmoon/`.
///
/// Exported for the Desktop window host, which serves it as the window asset
/// (`desktop/app/main.mbt`).
pub async fn frontend_entry_path(resources : @resources.Resources) -> String {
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
/// Resolve this desktop bundle's working-host resources. Missing visualizer
/// files are reported when exporting, not when starting unrelated services.
///
/// Exported for the Desktop window host, which is the only caller that knows
/// Proton's resource directory (`desktop/app/main.mbt`).
pub fn desktop_resources(resources : @resources.Resources) -> HostResources {
  let viz = resources.dir.join(PackagedVizDir)
  let assets : VizAssets = {
    shell: viz.join("index.html").normalize().to_string(),
    bundle: viz.join("viz_app.js").normalize().to_string(),
  }
  {
    moonbit: DesktopBundle,
    viz: Some(assets),
    skills: Some(resources.dir.join("seekmoon/skills").normalize()),
    share: Some(resources.dir.join("seekmoon/share").normalize()),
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

///|
/// Reveal one resolved local resource path in the host file manager.
/// Bound only on the window because local file-manager actions apply only to
/// this desktop host.
///
/// Exported for the Desktop window host's window-only
/// `host.reveal_resource` command (`desktop/app/internal/extension`).
pub async fn reveal_resource(
  payload : @protocol.RevealResourcePayload,
) -> @protocol.RevealPathReply {
  @opener.reveal_resource(payload)
}
