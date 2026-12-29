///|
/// Hand one UTF-16 target to the native opener. The C stub calls
/// `ShellExecuteW` on Windows and returns failure elsewhere; the public
/// wrappers only select it on Windows. MoonBit strings are NUL-terminated
/// UTF-16 on the native backend, which is exactly what `ShellExecuteW`
/// consumes, so no command interpreter sees the target.
#cfg(all(target="native", platform="windows"))
#borrow(target)
extern "C" fn windows_open(target : String) -> Int32 = "moonbit_openseek_desktop_platform_open"

///|
#cfg(not(all(target="native", platform="windows")))
fn windows_open(_target : String) -> Int32 {
  1
}

///|
/// Ask Explorer to show and select one path without routing it through a
/// command interpreter. The non-Windows stub fails closed; the public wrapper
/// selects it only on Windows.
#cfg(all(target="native", platform="windows"))
#borrow(target)
extern "C" fn windows_reveal(target : String) -> Int32 = "moonbit_openseek_desktop_platform_reveal"

///|
#cfg(not(all(target="native", platform="windows")))
fn windows_reveal(_target : String) -> Int32 {
  1
}

///|
/// Hand `path` to the platform's default opener, returning its exit code. The
/// opener returns as soon as it has handed the file off (LaunchServices on
/// macOS, the desktop portal on Linux), so the code reports the hand-off, not
/// the opened app's lifetime. `path` should already be absolute.
pub async fn open_path(path : String) -> Int32 {
  if @async.platform is Windows {
    windows_open(path)
  } else if @async.platform is MacOS {
    // Respect the file's app association, but fall back to the default text
    // editor for types with none. Oversized source files are deliberately
    // routed here, and extensions such as `.mbt` may have no association.
    let code = @process.run("open", [path]).exit_code
    if code == 0 {
      code
    } else {
      @process.run("open", ["-t", path]).exit_code
    }
  } else {
    @process.run("xdg-open", [path]).exit_code
  }
}

///|
/// Open a URL in the system's default browser, returning the opener's exit
/// code. Unlike `open_path` there is no text-editor fallback — a URL that
/// the opener rejects should fail, not land in an editor.
pub async fn open_url(url : String) -> Int32 {
  if @async.platform is Windows {
    windows_open(url)
  } else if @async.platform is MacOS {
    @process.run("open", [url]).exit_code
  } else {
    @process.run("xdg-open", [url]).exit_code
  }
}

///|
/// Show `path` in the host's file manager. macOS and Windows select the exact
/// target; Linux has no universal selection protocol, so its portable fallback
/// opens the containing directory. The code reports the hand-off only.
pub async fn reveal_path(path : String) -> Int32 {
  if @async.platform is Windows {
    windows_reveal(path)
  } else if @async.platform is MacOS {
    @process.run("open", ["-R", path]).exit_code
  } else {
    @process.run("xdg-open", [@pathx.Path(path).dirname().to_string()]).exit_code
  }
}

///|
/// The machine's hostname, for labeling this device on a relay; `None` when
/// the probe fails. `hostname` ships with macOS, Linux, and Windows alike.
pub async fn machine_hostname() -> String? {
  let result = @processx.collect_output_no_stdin("hostname", []) catch {
    _ => return None
  }
  let code = result.exit_code
  guard code == 0 else { return None }
  let name = result.stdout_text().trim().to_owned() catch { _ => return None }
  guard !name.is_empty() else { return None }
  Some(name)
}
