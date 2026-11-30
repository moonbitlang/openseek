///|
/// Remove Git subprocess overrides while retaining PATH, identity, locale, and
/// the user's ordinary Git configuration through HOME/XDG_CONFIG_HOME. Hooks
/// and nested Git commands export repository-local variables, and explicit
/// config/quarantine overrides can redirect object and hook lookup too. The
/// backend must instead discover everything from the validated `cwd` it runs
/// git in. Matching is case-insensitive because Windows preserves arbitrary
/// key casing; removing the whole namespace also covers future Git overrides.
fn sanitize_environment(env : Map[String, String]) -> Unit {
  let remove = [
    for name, _ in env if name.to_upper().has_prefix("GIT_") => name
  ]
  for name in remove {
    env.remove(name)
  }
}

///|
/// The complete environment every git child runs with: this process's
/// environment minus the `GIT_*` namespace. Exposed for tools that run git on
/// their own (gh), which must not be redirected either; pass it with
/// `inherit_env=false`.
fn git_environment() -> Map[String, String] {
  let env = @sys.get_env_vars()
  sanitize_environment(env)
  env
}

///|
/// Start git in `dir` with the sanitized environment and collect its exit
/// status and both streams. Only a failure to run git raises.
async fn collect(
  dir : @path.Path,
  args : Array[String],
) -> @process.ProcessResult {
  collect_output_no_stdin(
    "git",
    args,
    cwd=dir.to_string(),
    extra_env=git_environment(),
    inherit_env=false,
  ) catch {
    error => raise GitFailed("failed to run git: \{error}")
  }
}

///|
/// The refusal for a git command that exited with `code`: git's own stderr,
/// or the command and status when git said nothing.
fn refusal(
  args : Array[String],
  result : @process.ProcessResult,
) -> GithubError {
  let code = result.exit_code
  let detail = (result.stderr_text() catch { _ => "" }).trim().to_owned()
  GitFailed(
    if detail.is_empty() {
      "git \{args.join(" ")} exited with code \{code}"
    } else {
      detail
    },
  )
}

///|
/// Run git in `dir` and return its stdout exactly. Porcelain `-z` callers need
/// the leading status-space and NUL separators intact; ordinary callers trim
/// this value in `run` below.
async fn git_output(dir : @path.Path, args : Array[String]) -> String {
  let result = collect(dir, args)
  let code = result.exit_code
  guard code == 0 else { raise refusal(args, result) }
  result.stdout_text() catch {
    _ => raise GitFailed("git produced non-text output")
  }
}

///|
/// Run git for a command whose exit status 1 is an answer rather than a
/// failure — `config --get` with no such key, `merge-base --is-ancestor`
/// saying no, `symbolic-ref --quiet` on a detached HEAD, `diff --no-index`
/// finding differences — and return that status with the exact stdout. Any
/// other nonzero status raises with git's own message, like `output`.
async fn git_output_with_status(
  dir : @path.Path,
  args : Array[String],
) -> (Int32, String) {
  let result = collect(dir, args)
  let code = result.exit_code
  guard code == 0 || code == 1 else { raise refusal(args, result) }
  let text = result.stdout_text() catch {
    _ => raise GitFailed("git produced non-text output")
  }
  (code, text)
}

///|
/// Run git in `dir` and return its trimmed stdout; a failure raises with
/// git's own message so refusals ("branch already exists", a checkout
/// conflict) reach the user verbatim.
async fn git_run(dir : @path.Path, args : Array[String]) -> String {
  git_output(dir, args).trim().to_owned()
}

///|
/// Probe variant of `run`: `None` when git is unavailable or the command
/// fails, for questions where failure itself is the answer (is this a
/// repository? does this branch exist?).
async fn git_probe(dir : @path.Path, args : Array[String]) -> String? {
  let result = collect(dir, args) catch { _ => return None }
  let code = result.exit_code
  guard code == 0 else { return None }
  let text = result.stdout_text() catch { _ => return None }
  Some(text.trim().to_owned())
}

///|
/// Run a one-shot command with an empty standard input, collecting stdout and
/// stderr separately. A Desktop GUI process on Windows may have no
/// standard-input handle to inherit; an empty input gives the child a valid
/// handle without allowing it to wait for input. Console-window suppression is
/// also unconditional because these commands are launched by the Desktop GUI
/// and never own an interactive console.
async fn collect_output_no_stdin(
  command : StringView,
  args : ArrayView[String],
  extra_env~ : Map[String, String] = Map([]),
  inherit_env~ : Bool = true,
  cwd? : StringView,
) -> @process.ProcessResult {
  @process.run(
    command,
    args,
    extra_env~,
    inherit_env~,
    stdin=Empty,
    stdout=Collect,
    stderr=Collect,
    cwd?,
    no_console_window=true,
  )
}

///|
/// True when `path` names a regular executable file — the right probe for
/// "can I spawn this binary". `can_execute` alone is not enough: X_OK on a
/// directory means searchable, so a directory shadowing a binary's name
/// would pass it. Sequenced as two statements — async calls joined with
/// `&&` are evaluated eagerly, and `kind` raises on a missing path. Probe
/// errors (an ENOTDIR from a file-shaped ancestor, a race with deletion)
/// mean "not a usable executable" — a probe answers a question, it does not
/// propagate the filesystem's mood.
async fn is_executable_file(path : @path.Path) -> Bool {
  try {
    if !@fs.can_execute(path.to_string()) {
      return false
    }
    @fs.kind(path.to_string()) is Regular
  } catch {
    _ => false
  }
}

///|
/// The `name` environment variable, trimmed; `None` when unset or blank.
fn env_value(name : String) -> String? {
  guard @sys.get_env_var(name) is Some(value) else { return None }
  let value = value.trim().to_owned()
  if value.is_empty() {
    None
  } else {
    Some(value)
  }
}

///|
/// The user's home directory: `USERPROFILE` on Windows, otherwise `HOME`.
#cfg(platform="windows")
fn home_dir() -> @path.Path? {
  if env_value("USERPROFILE") is Some(userprofile) {
    return Some(Path(userprofile))
  }
  if env_value("HOME") is Some(home) {
    return Some(Path(home))
  }
  None
}

///|
#cfg(not(platform="windows"))
fn home_dir() -> @path.Path? {
  if env_value("HOME") is Some(home) {
    Some(Path(home))
  } else {
    None
  }
}

///|
fn workspace_path(cwd : String) -> @path.Path raise GithubError {
  let path = @path.Path(cwd)
  guard path.is_absolute() else { raise InvalidRequest("path is not absolute") }
  path.normalize()
}
