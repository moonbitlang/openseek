///|
fn valid_branch(s : String) -> Bool {
  !s.is_empty() &&
  @utf8.encode(s).length() <= 1024 &&
  s != "HEAD" &&
  !s.has_prefix("-") &&
  !s.has_suffix(".") &&
  !s.contains("..") &&
  !s.contains("@{") &&
  s
  .iter()
  .all(c => {
    !c.is_ascii_control() && c != ' ' && !"~^:?*[\\".contains(c.to_string())
  }) &&
  s
  .split("/")
  .all(c => !c.is_empty() && !c.has_prefix(".") && !c.has_suffix(".lock"))
}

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
  let null_device = if @async.platform is Windows { "NUL" } else { "/dev/null" }
  let env = clone_environment(token, null_device)
  let result = @process.run(
    "git",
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
    cwd=dir,
    extra_env=env,
    inherit_env=false,
    stdin=Empty,
    stdout=Discard,
    stderr=Discard,
    accepted_exit_code=_ => true,
  )
  guard result.exit_code == 0 else { return false }
  let head = @process.run(
    "git",
    ["symbolic-ref", "-q", "HEAD"],
    cwd=dir,
    extra_env=env,
    inherit_env=false,
    stdin=Empty,
    stdout=Collect,
    stderr=Discard,
    accepted_exit_code=_ => true,
  )
  guard head.exit_code == 0 &&
    head.stdout_text().trim_end() == "refs/heads/" + branch else {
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
  guard @types.valid_repository_name(repo) && valid_branch(branch) else {
    raise InvalidSelection
  }
  guard checkout(
    directory,
    "https://github.com/" + repo + ".git",
    branch,
    token,
  ) else {
    // Git uses the same exit code for missing refs and transport failures.
    get("/repos/" + repo + "/branches/" + @percent.encode(branch), token)
    |> ignore
    raise GithubUnavailable
  }
}
