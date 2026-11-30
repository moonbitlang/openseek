///|
const PackagedFrontendEntryPath = "seekmoon/web/index.html"

///|
const PackagedVizDir = "seekmoon/web/viz"

///|
/// The checkout-relative visualizer shell used during development. The
/// development launcher declares `desktop/` as Proton's resource directory,
/// so the shell sits one level above it, in the same place
/// `package/build.mjs` reads it from when staging a package.
const DevelopmentVizShellPath = "web/index.html"

///|
/// The development visualizer bundle. `package/build.mjs` builds the JS
/// targets at `debug` for the development launcher, the same profile
/// `engine_command` resolves for the development engine.
const DevelopmentVizBundlePath = "_build/js/debug/build/moonbitlang/openseek-viz-app/openseek-viz-app.js"

///|
/// Locate the visualizer assets belonging to this exact host build.
///
/// Both branches read the host's resource directory, exactly like
/// `frontend_entry_path`: an installed application resolves the canonical
/// `seekmoon/` tree, while the development launcher declares `desktop/` and
/// the checkout above it holds the shell and the bundle. Resolving both
/// entries the same way keeps them from disagreeing about which layout is
/// running. A missing asset fails instead of silently embedding an unrelated
/// artifact.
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

///|
async test "development frontend comes from the declared resource root" {
  let root : @pathx.Path = @fs.tmpdir(prefix="openseek-development-frontend-")
  defer @fs.remove(root.to_string(), recursive=true)
  let development = root.join("desktop-dev.html").to_string()
  @fs.write_text(development, "development", create_mode=CreateOrTruncate)
  let resources = root.join("desktop")
  @fs.mkdir(resources.to_string(), recursive=true)
  let packaged = resources.join(PackagedFrontendEntryPath)
  @fs.mkdir(packaged.dirname().to_string(), recursive=true)
  @fs.write_text(packaged.to_string(), "packaged", create_mode=CreateOrTruncate)
  // Development must never consume generated package inputs left in the
  // checkout; the launcher's declared resource root identifies the source
  // checkout without threading the host executable through this API.
  assert_eq(
    frontend_entry_path({ dir: resources, packaged: false, }),
    development,
  )
}

///|
async test "macos bundle subprocess override resolves renamed outer app bundle" {
  let root : @pathx.Path = @fs.tmpdir(prefix="openseek-macos-helper-")
  defer @fs.remove(root.to_string(), recursive=true)
  let contents = root.join("SeekMoon.app").join("Contents")
  let resources = contents.join("Resources")
  let frameworks = contents.join("Frameworks")
  @fs.mkdir(resources.to_string(), recursive=true)
  for
    helper in [
      "MoonBit365 Helper", "MoonBit365 Helper (GPU)", "MoonBit365 Helper (Plugin)",
      "MoonBit365 Helper (Renderer)",
    ] {
    let exe = frameworks
      .join("\{helper}.app")
      .join("Contents")
      .join("MacOS")
      .join(helper)
    @fs.mkdir(exe.dirname().to_string(), recursive=true)
    @fs.write_text(exe.to_string(), "helper", create_mode=CreateOrTruncate)
  }
  let expected = frameworks
    .join("MoonBit365 Helper.app")
    .join("Contents")
    .join("MacOS")
    .join("MoonBit365 Helper")
    .to_string()
  assert_eq(
    macos_bundle_subprocess_override({ dir: resources, packaged: true, }),
    Some(expected),
  )
  // Unpackaged runs never override Proton's subprocess resolution.
  assert_eq(
    macos_bundle_subprocess_override({ dir: resources, packaged: false, }),
    None,
  )
}

///|
async test "macos bundle subprocess override stays inactive when outer name matches helper" {
  let root : @pathx.Path = @fs.tmpdir(prefix="openseek-macos-helper-match-")
  defer @fs.remove(root.to_string(), recursive=true)
  let contents = root.join("MoonBit365.app").join("Contents")
  let resources = contents.join("Resources")
  let exe = contents
    .join("Frameworks")
    .join("MoonBit365 Helper.app")
    .join("Contents")
    .join("MacOS")
    .join("MoonBit365 Helper")
  @fs.mkdir(resources.to_string(), recursive=true)
  @fs.mkdir(exe.dirname().to_string(), recursive=true)
  @fs.write_text(exe.to_string(), "helper", create_mode=CreateOrTruncate)
  assert_eq(
    macos_bundle_subprocess_override({ dir: resources, packaged: true, }),
    None,
  )
}

///|
async test "macos bundle subprocess override propagates Frameworks read errors" {
  let root : @pathx.Path = @fs.tmpdir(prefix="openseek-macos-helper-err-")
  defer @fs.remove(root.to_string(), recursive=true)
  let contents = root.join("SeekMoon.app").join("Contents")
  let resources = contents.join("Resources")
  let frameworks = contents.join("Frameworks")
  @fs.mkdir(resources.to_string(), recursive=true)
  // Missing Frameworks directory is a normal absence (returns None).
  assert_eq(
    macos_bundle_subprocess_override({ dir: resources, packaged: true, }),
    None,
  )
  // A regular file at `Contents/Frameworks` makes traversal/listing fail
  // reliably (including under root in CI) instead of silently looking absent.
  @fs.write_text(
    frameworks.to_string(),
    "not a directory",
    create_mode=CreateOrTruncate,
  )
  let message = try {
    ignore(
      macos_bundle_subprocess_override({ dir: resources, packaged: true, }),
    )
    None
  } catch {
    HostError(message) => Some(message)
    error => fail("expected HostError, got \{Repr(error)}")
  }
  assert_true(message is Some(text) && text.contains(frameworks.to_string()))
}
