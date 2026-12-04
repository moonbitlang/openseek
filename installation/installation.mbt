///|
#cfg(target="native")
let native_distribution : Bool = true

///|
#cfg(not(target="native"))
let native_distribution : Bool = false

///|
fn is_windows() -> Bool {
  @async.platform is Windows
}

///|
fn executable_name(name : String) -> String {
  if is_windows() {
    name + ".exe"
  } else {
    name
  }
}

///|
const PosixEtxtbsy : Int32 = 26

///|
/// Linux `posix_spawn` can transiently fail with `ETXTBSY` when another thread
/// in the same process holds a newly written executable open across
/// `clone`/`vfork` before the child's `execve` closes `O_CLOEXEC` descriptors.
fn is_text_file_busy(error : Error) -> Bool {
  !is_windows() && error is @os_error.OsError(_, raw_code=PosixEtxtbsy, ..)
}

///|
async fn[T] retry_text_file_busy(
  strategy : @async.RetryMethod,
  max_retry : Int32,
  action : async () -> T,
) -> T {
  @async.retry(
    strategy,
    max_retry~,
    fatal_error=error => !is_text_file_busy(error),
    action,
  )
}

///|
async fn copy_file(
  source : String,
  destination : String,
  executable~ : Bool = false,
) -> Unit {
  let bytes = @fs.read_binary(source)
  let permission = if executable { 0o755 } else { 0o644 }
  @atomic_file.write_atomic(
    destination,
    file => file.write(bytes),
    replace=true,
    permission~,
  )
  if executable && !is_windows() {
    @fs.chmod(destination, 0o755)
  }
}

///|
async fn command(
  program : String,
  args : Array[String],
  extra_env~ : Map[String, String] = {},
) -> String {
  let result = retry_text_file_busy(
    ExponentialDelay(initial=10, factor=2.0, maximum=160),
    5,
    () => {
      @process.run(
        program,
        args,
        stdin=Empty,
        stdout=Collect,
        stderr=Collect,
        extra_env~,
        no_console_window=true,
      )
    },
  )
  guard result.exit_code == 0 else {
    fail("\{program} exited \{result.exit_code}: \{result.stderr_text()}")
  }
  result.stdout_text()
}

///|
async fn usable(program : String, args : Array[String]) -> Bool {
  try {
    ignore(command(program, args))
    true
  } catch {
    error if is_text_file_busy(error) => raise error
    _ => false
  }
}

///|
async fn moonbit_available(
  home : String,
  available : async (String, Array[String]) -> Bool,
) -> Bool {
  for
    (name, args) in [
      ("moon", ["version"]),
      ("moonc", ["-v"]),
      ("moonrun", ["--version"]),
      ("moonx", ["--version"]),
    ] {
    if !available(home + "/.moon/bin/" + executable_name(name), args) &&
      !available(name, args) {
      return false
    }
  }
  true
}

///|
async fn copy_tree(source : String, destination : String) -> Unit {
  if @fs.kind(source) is Directory {
    @fs.mkdir(destination, recursive=true, allow_existing=true)
    for name in @fs.readdir(source, include_hidden=true) {
      copy_tree(source + "/" + name, destination + "/" + name)
    }
  } else {
    copy_file(source, destination)
  }
}

///|
async fn install(
  home : String,
  source_cli : String,
  skills_dir? : String,
  available~ : async (String, Array[String]) -> Bool,
  toolchain~ : async (String) -> Unit,
) -> Unit {
  let source_cli = @fs.realpath(source_cli)
  let source = @path.Path(source_cli).dirname().dirname().to_string()
  let root = home + "/.openseek"
  let bin = root + "/bin"
  @fs.mkdir(bin, recursive=true, allow_existing=true)
  let lock = @fs.open(
    root + "/setup.lock",
    mode=ReadWrite,
    create_mode=OpenOrCreate,
    permission=0o600,
  )
  defer lock.close()
  @async.with_timeout(1200000, () => lock.lock(Exclusive))
  let cli_name = executable_name("openseek")
  let needs_cli = !available(bin + "/" + cli_name, ["--help"])
  // The installed CLI can run setup too: preserve its source before removal.
  let stage = @fs.tmpdir(prefix="openseek-share-")
  defer @fs.remove(stage, recursive=true)
  copy_tree(source + "/share", stage + "/share")
  let needs_moonbit = !moonbit_available(home, available)
  if needs_moonbit {
    toolchain(home + "/.moon")
  }
  @fs.remove(root + "/share", recursive=true) catch {
    @os_error.OsError(NotFound, ..) => ()
    error => raise error
  }
  copy_tree(stage + "/share", root + "/share")
  let source_builtin_skills = source + "/builtin-skills"
  let has_builtin_skills = (@fs.kind(source_builtin_skills) is Directory) catch {
    @os_error.OsError(NotFound | NotDirectory, ..) => false
    error => raise error
  }
  if has_builtin_skills {
    let builtins = @skill_library.BuiltinSkills()
    builtins.sync(
      bundled_dir=source_builtin_skills,
      library_dir=skills_dir.unwrap_or(root + "/skills"),
    )
    for err in builtins.errors() {
      @stdio.stderr.text.write(
        "Warning: built-in skill \{err.registry.module_name}: \{err.message}\n",
      )
    }
  }
  if needs_cli {
    copy_file(source_cli, bin + "/" + cli_name, executable=true)
  }
  let companion = executable_name("openseek-app-server")
  if @fs.exists(source + "/bin/" + companion) &&
    (needs_cli || !@fs.exists(bin + "/" + companion)) {
    copy_file(
      source + "/bin/" + companion,
      bin + "/" + companion,
      executable=true,
    )
  }
}

///|
fn curl_args(url : String) -> Array[String] {
  [
    "--fail", "--location", "--silent", "--show-error", "--proto", "=https", "--proto-redir",
    "=https", "--connect-timeout", "15", "--max-time", "600", "--retry", "2", url,
  ]
}

///|
async fn download_file(url : String, destination : String) -> Unit {
  ignore(command("curl", [..curl_args(url), "--output", destination]))
}

///|
async fn install_moonbit(destination : String) -> Unit {
  let stage = @fs.tmpdir(prefix="moonbit-install-")
  defer @fs.remove(stage, recursive=true)
  let windows = is_windows()
  let script = stage + (if windows { "/install.ps1" } else { "/install.sh" })
  download_file(
    "https://cli.moonbitlang.com/install/" +
    (if windows { "powershell.ps1" } else { "unix.sh" }),
    script,
  )
  let destination = if windows {
    destination.replace_all(old="/", new="\\")
  } else {
    destination
  }
  let extra_env = {
    "HOME": stage,
    "USERPROFILE": stage,
    "MOON_HOME": destination,
    "MOONBIT_INSTALL_DEV": "",
    "MOONBIT_INSTALL_VERSION": "",
    "PATH": destination +
    (if windows { "\\bin;" } else { "/bin:" }) +
    @env.get_env_var("PATH").unwrap_or(""),
  }
  @async.with_timeout(900000, () => {
    ignore(
      command(
        if windows {
          "powershell.exe"
        } else {
          "bash"
        },
        if windows {
          ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script]
        } else {
          [script]
        },
        extra_env~,
      ),
    )
  })
}

///|
/// Install the extracted native distribution and any missing MoonBit tools.
pub async fn setup() -> Unit {
  guard native_distribution else {
    fail("setup requires the native OpenSeek binary distribution")
  }
  let home = if is_windows() {
    @env.get_env_var("USERPROFILE")
  } else {
    @env.get_env_var("HOME")
  }
  guard home is Some(home) && @path.Path(home).is_absolute() else {
    fail("HOME (USERPROFILE on Windows) must name an absolute directory")
  }
  let skills_dir = match @env.get_env_var("OPENSEEK_GLOBAL_SKILLS_DIR") {
    Some(dir) if !dir.trim().is_empty() => Some(dir.trim().to_owned())
    _ => None
  }
  install(
    home,
    @exe.current_exe(),
    skills_dir?,
    available=usable,
    toolchain=install_moonbit,
  )
  @stdio.stdout.text.write(
    "Installation complete. Add \{home}/.moon/bin and \{home}/.openseek/bin to PATH.\n",
  )
}
