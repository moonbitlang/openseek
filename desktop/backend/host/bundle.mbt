///|
const PackagedFrontendEntryPath = "seekmoon/web/index.html"

///|
const PackagedVizDir = "seekmoon/web/viz"

///|
/// Locate the visualizer assets belonging to this exact host build.
///
/// Packaged applications resolve the canonical `seekmoon/` tree under the
/// host's resource directory. A missing asset fails instead of silently
/// embedding an unrelated artifact.
pub async fn HostState::viz_assets(self : HostState) -> VizAssets {
  guard self.resources.viz is Some(assets) else {
    raise HostError("this host has no bundled session visualizer")
  }
  guard @fs.exists(assets.shell) else {
    raise HostError("session visualizer shell does not exist: \{assets.shell}")
  }
  guard @fs.exists(assets.bundle) else {
    raise HostError(
      "session visualizer bundle does not exist: \{assets.bundle}",
    )
  }
  assets
}

///|
/// Read the visualizer shell and bundle selected by `viz_assets`.
pub async fn VizAssets::read(self : VizAssets) -> (String, String) {
  let shell = @fs.read_text(self.shell) catch {
    error =>
      raise HostError("could not read session visualizer shell: \{error}")
  }
  let bundle = @fs.read_text(self.bundle) catch {
    error =>
      raise HostError("could not read session visualizer bundle: \{error}")
  }
  (shell, bundle)
}
