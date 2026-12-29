///|
fn clone_environment(
  token : String?,
  null_device : String,
) -> Map[String, String] {
  let env : Map[String, String] = {
    "GIT_CONFIG_NOSYSTEM": "1",
    "GIT_CONFIG_GLOBAL": null_device,
    "GIT_TERMINAL_PROMPT": "0",
  }
  for key, value in @env.get_env_vars() {
    if key.to_upper() is ("PATH" | "SYSTEMROOT" | "PATHEXT" | "WINDIR") {
      env[key] = value
    }
  }
  if token is Some(token) {
    env["GIT_CONFIG_COUNT"] = "1"
    env["GIT_CONFIG_KEY_0"] = "http.https://github.com/.extraHeader"
    env["GIT_CONFIG_VALUE_0"] = "Authorization: Basic " +
      @base64.encode(@utf8.encode("x-access-token:" + token))
  }
  env
}

///|
async fn checkout(
  dir : String,
  url : String,
  branch : String,
  token : String?,
) -> Bool {
  // Reject NUL before spawning git: wasm process arguments fail with EINVAL
  // instead of truncating at the first NUL byte like native C strings.
  guard !branch.contains("\u0000") else { raise InvalidSelection }
  let null_device = if @async.platform is Windows { "NUL" } else { "/dev/null" }
  let env = clone_environment(token, null_device)
  async fn git(
    args : Array[String],
    stdout : @process.ProcessOutput,
  ) -> @process.ProcessResult {
    @process.run(
      "git",
      args,
      cwd=dir,
      extra_env=env,
      inherit_env=false,
      stdin=Empty,
      stdout~,
      stderr=Discard,
      no_console_window=true,
      accepted_exit_code=_ => true,
    )
  }
  let name = git(["check-ref-format", "--branch", branch], Collect)
  guard name.exit_code == 0 &&
    name.stdout_text().trim_end(chars="\r\n") == branch else {
    raise InvalidSelection
  }
  let result = git(
    [
      "-c",
      "core.hooksPath=" + null_device,
      "-c",
      "http.followRedirects=false",
      "clone",
      "--single-branch",
      "--no-tags",
      "--branch",
      branch,
      "--",
      url,
      ".",
    ],
    Discard,
  )
  guard result.exit_code == 0 else { return false }
  let head = git(["symbolic-ref", "-q", "HEAD"], Collect)
  guard head.exit_code == 0 &&
    head.stdout_text().trim_end(chars="\r\n") == "refs/heads/" + branch else {
    raise NotFound
  }
  true
}

///|
/// Clone the selected branch and its full history into an existing empty directory.
pub async fn clone_branch(
  repo : String,
  branch~ : String,
  directory~ : String,
  token? : String,
) -> Unit {
  let path = repository_path(repo)
  guard checkout(
    directory,
    "https://github.com/" + path + ".git",
    branch,
    token,
  ) else {
    // Git uses the same exit code for missing refs and transport failures.
    get("/repos/" + path + "/branches/" + @percent.encode(branch), token)
    |> ignore
    raise GithubUnavailable
  }
}
