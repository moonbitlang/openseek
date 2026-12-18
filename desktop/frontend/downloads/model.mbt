// The relay console's app downloads, read from the relay's published
// desktop manifest. The sign-in page lists them inline; the sidebar opens
// the same list in a dialog, and the device menu opens the steps that add a
// computer as a device, starting from its installer.

///|
/// `Unavailable` covers a deployment without a manifest as well as a failed
/// or malformed fetch: either way the list points at the GitHub releases.
#derive(Eq)
pub enum Model {
  // No fetch has been started.
  Idle
  Loading
  Ready(version~ : String, page_url~ : String, targets~ : Array[Target])
  Unavailable
}

///|
/// The operating system an artifact installs on; the view marks each row
/// with its logo.
#derive(Eq, Debug)
pub(all) enum Os {
  MacOS
  Windows
  Linux
  Android
}

///|
/// Whether an app installed here can be added as a device. The Android app
/// wraps this console, so it reaches devices but never becomes one.
fn Os::hosts_device(self : Os) -> Bool {
  !(self is Android)
}

///|
/// The downloadable targets shown for a release, optionally omitting Android.
pub fn Model::visible_targets(
  self : Model,
  include_android~ : Bool = true,
) -> Array[Target] {
  match self {
    Ready(targets~, ..) =>
      targets.filter(target => include_android || !(target.os is Android))
    Idle | Loading | Unavailable => []
  }
}

///|
/// One downloadable artifact, labeled for display.
#derive(Eq)
pub struct Target {
  os : Os
  label : String
  url : String
  size : Int64?
}

///|
/// The reply to the `fetch` command the caller passes to `load` and `open`:
/// a GET of `ManifestPath`.
pub(all) enum Msg {
  Fetched(status~ : Int32, body~ : String)
  FetchFailed
}

///|
pub const ManifestPath : String = "/desktop/releases/latest.json"

///|
const DialogId : String = "download-dialog"

///|
const AddDeviceDialogId : String = "add-device-dialog"

///|
/// The public release page is available to both installed and browser clients.
pub const ReleasesUrl : String = "https://github.com/moonbitlang/openseek/releases/latest"

///|
pub fn Model::Model() -> Model {
  Idle
}

///|
pub fn Model::load(fetch : @cmd.Cmd) -> (@cmd.Cmd, Model) {
  (fetch, Loading)
}

///|
pub fn Model::open(self : Model, fetch : @cmd.Cmd) -> (@cmd.Cmd, Model) {
  self.open_dialog(DialogId, fetch)
}

///|
pub fn Model::open_add_device(
  self : Model,
  fetch : @cmd.Cmd,
  include_downloads~ : Bool,
) -> (@cmd.Cmd, Model) {
  if !include_downloads {
    return (@dialog.show(AddDeviceDialogId), self)
  }
  self.open_dialog(AddDeviceDialogId, fetch)
}

///|
/// Either dialog reuses a loaded or loading manifest and retries one that
/// never loaded or could not be read, so at most one fetch is ever in flight.
fn Model::open_dialog(
  self : Model,
  id : String,
  fetch : @cmd.Cmd,
) -> (@cmd.Cmd, Model) {
  let show = if id == AddDeviceDialogId && @mobile_shell.owns(DeviceDialogs) {
    @cmd.none
  } else {
    @dialog.show(id)
  }
  match self {
    Ready(..) | Loading => (show, self)
    Idle | Unavailable => (@cmd.batch([show, fetch]), Loading)
  }
}

///|
pub fn Model::update(msg : Msg) -> Model {
  match msg {
    Fetched(status=200, body~) => parse_manifest(body)
    Fetched(..) | FetchFailed => Unavailable
  }
}

///|
/// The platforms a person can install, in display order.
let platforms : Array[(String, Os, String)] = [
  ("macos-arm64", MacOS, "macOS · Apple Silicon"),
  ("macos-x64", MacOS, "macOS · Intel"),
  ("windows-x64", Windows, "Windows · x64"),
  ("windows-arm64", Windows, "Windows · ARM64"),
  ("linux-x64", Linux, "Linux · x64"),
  ("linux-arm64", Linux, "Linux · ARM64"),
  ("android", Android, "Android · APK"),
]

///|
fn manifest_target(entry : Json?, os : Os, label : String) -> Target? {
  guard entry is Some(Object(fields)) && fields.get("url") is Some(String(url)) else {
    return None
  }
  let size = if fields.get("size") is Some(Number(bytes, ..)) &&
    bytes >= 0.0 &&
    bytes <= 9_007_199_254_740_991.0 &&
    bytes == bytes.floor() {
    Some(bytes.to_int64())
  } else {
    None
  }
  Some({ os, label, url, size, })
}

///|
fn parse_manifest(body : String) -> Model {
  guard (@json.parse(body) catch { _ => return Unavailable }) is Object(fields) &&
    fields.get("version") is Some(String(version)) &&
    fields.get("url") is Some(String(page_url)) &&
    fields.get("platforms") is Some(Object(entries)) else {
    return Unavailable
  }
  let targets : Array[Target] = []
  for platform in platforms {
    let (key, os, label) = platform
    // macOS publishes its updater archive under the bare key and the
    // installer a person downloads under `<key>-dmg`.
    match
      (
        manifest_target(entries.get("\{key}-dmg"), os, label),
        manifest_target(entries.get(key), os, label),
      ) {
      (Some(target), _) | (None, Some(target)) => targets.push(target)
      (None, None) => ()
    }
  }
  Ready(version~, page_url~, targets~)
}
