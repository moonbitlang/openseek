///|
/// Windows desktop bundles ship a verified MinGit archive under
/// `seekmoon/toolchains/git/windows-x64` so hosts without a system Git
/// installation can still update the Mooncakes registry index (`moon` shells
/// out to `git clone`) and run Git operations.
const WindowsBundledGitPlatform : String = "windows-x64"

///|
async fn bundled_git_cmd_dir_in(
  seekmoon_root : @pathx.Absolute,
  platform~ : String,
  executable_suffix~ : String,
) -> @pathx.Absolute? {
  let cmd_dir = seekmoon_root.join("toolchains/git/\{platform}/cmd")
  let executable = cmd_dir.join("git\{executable_suffix}")
  guard @fsx.is_executable_file(executable.to_path()) else { return None }
  Some(cmd_dir)
}

///|
/// Locate the bundled MinGit `cmd` directory sibling to a packaged engine
/// (`seekmoon/bin/openseek.exe` -> `seekmoon/toolchains/git/windows-x64/cmd`).
/// Returns `None` outside Windows or when no bundled Git is present.
pub async fn bundled_git_cmd_dir(engine_command : String) -> @pathx.Absolute? {
  guard @async.platform is Windows else { return None }
  let command_dir = @pathx.Path(engine_command).dirname().resolve()
  let root = command_dir.join("..").normalize()
  bundled_git_cmd_dir_in(
    root,
    platform=WindowsBundledGitPlatform,
    executable_suffix=ExecutableSuffix,
  )
}

///|
/// Append the bundled MinGit `cmd` directory to `env`'s path variable as a
/// fallback when present, leaving any user-installed Git earlier on `PATH`
/// untouched.
pub async fn apply_bundled_git_fallback(
  env : Map[String, String],
  engine_command : String,
) -> Unit {
  guard bundled_git_cmd_dir(engine_command) is Some(cmd_dir) else { return }
  @env.append_path_entry(env, cmd_dir.to_string()) |> ignore
  if @xlog.debug() is Some(event) {
    event
    ..write_object_begin()
    ..write_object_field("event", "desktop_bundled_git_path")
    ..write_object_field("cmd_dir", cmd_dir.to_string())
    .write_object_end()
  }
}

///|
/// Append the bundled MinGit `cmd` directory to this host process's path
/// variable as a fallback when present, so host-side Git operations,
/// worktrees, integrated terminals, and child engines inherit it while
/// preserving precedence for any system Git installation.
pub async fn apply_process_bundled_git_fallback(
  engine_command : String,
) -> Unit {
  guard bundled_git_cmd_dir(engine_command) is Some(cmd_dir) else { return }
  if @env.append_process_path_entry(cmd_dir.to_string()) &&
    @xlog.info() is Some(event) {
    event
    ..write_object_begin()
    ..write_object_field("event", "desktop_bundled_git_process_path")
    ..write_object_field("cmd_dir", cmd_dir.to_string())
    .write_object_end()
  }
}
