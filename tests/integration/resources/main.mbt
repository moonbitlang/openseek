///|
priv struct Probe {
  executable : String
  workspace : String
}

///|
/// Run the staged probe binary in a clean subprocess environment and return its
/// printed `Resources::directory()` result (`Some(<dir>)` or `None`).
async fn Probe::directory(
  self : Probe,
  home~ : String,
  resources_dir? : String,
) -> String {
  let env : Map[String, String] = { "HOME": home, "USERPROFILE": home }
  if @env.get_env_var("SystemRoot") is Some(system_root) {
    env["SystemRoot"] = system_root
  }
  if resources_dir is Some(dir) {
    env["OPENSEEK_RESOURCES_DIR"] = dir
  }
  let result = @process.run(
    self.executable,
    ["--probe"],
    cwd=self.workspace,
    stdin=Empty,
    stdout=Collect,
    stderr=Collect,
    inherit_env=false,
    extra_env=env,
  )
  guard result.exit_code == 0 else {
    fail("probe failed (\{result.exit_code}): \{result.stderr_text()}")
  }
  result.stdout_text().trim().to_owned()
}

///|
fn main {
  if @env.args() is [_, "--probe"] {
    println(
      match @bundled_resources.default.directory() {
        Some(dir) => "Some(\{dir})"
        None => "None"
      },
    )
    return
  }
  guard @env.args() is [exe] else {
    fail("Run `moon run tests/integration/resources` without arguments")
  }
  let root = @fs.tmpdir(prefix="openseek-resources-integration-")
  defer @fs.remove(root, recursive=true)
  let root = @fs.realpath(root)

  // Stage the probe into a release-like `bin/` + sibling `share/` layout so we
  // verify the executable-relative `../share` fallback is no longer consulted.
  let suffix = if @async.platform is Windows { ".exe" } else { "" }
  let bundled_exe = "\{root}/bundle/bin/probe\{suffix}"
  @fs.mkdir("\{root}/bundle/bin", recursive=true)
  @fs.mkdir("\{root}/bundle/share/from-exe", recursive=true)
  @fs.write_binary(bundled_exe, @fs.read_binary(exe))
  if !(@async.platform is Windows) {
    @fs.chmod(bundled_exe, 0o755)
  }

  let workspace = "\{root}/workspace"
  let empty_home = "\{root}/empty-home"
  let home = "\{root}/home"
  let home_share = "\{home}/.openseek/share"
  let custom_share = "\{root}/custom-share"
  @fs.mkdir(workspace, recursive=true)
  @fs.mkdir(empty_home, recursive=true)
  @fs.mkdir(home_share, recursive=true)
  @fs.mkdir(custom_share, recursive=true)
  let real_home_share = @fs.realpath(home_share)
  let real_custom_share = @fs.realpath(custom_share)

  let probe : Probe = { executable: bundled_exe, workspace, }

  // 1. No OPENSEEK_RESOURCES_DIR and no ~/.openseek/share -> None
  //    (sibling ../share beside the executable is ignored).
  assert_eq(probe.directory(home=empty_home), "None")

  // 2. Unset OPENSEEK_RESOURCES_DIR uses ~/.openseek/share.
  assert_eq(probe.directory(home~), "Some(\{real_home_share})")

  // 3. Empty or blank OPENSEEK_RESOURCES_DIR disables bundled resources.
  assert_eq(probe.directory(home~, resources_dir=""), "None")
  assert_eq(probe.directory(home~, resources_dir="   "), "None")

  // 4. Non-empty OPENSEEK_RESOURCES_DIR takes precedence over ~/.openseek/share.
  assert_eq(
    probe.directory(home~, resources_dir=custom_share),
    "Some(\{real_custom_share})",
  )

  // 5. Relative HOME / USERPROFILE is ignored even when `../home/.openseek/share` exists.
  assert_eq(probe.directory(home="../home"), "None")

  println("resources resolution: all default lookup cases passed")
}
