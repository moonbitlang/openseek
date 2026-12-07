///|
async fn check_fixture_command(
  command : String,
  args : Array[String],
  env? : Map[String, String],
) -> Unit {
  let result = @processx.collect_output_no_stdin(
    command,
    args,
    inherit_env=false,
    extra_env?=env,
  )
  assert_eq(result.exit_code, 0, msg=result.stderr_text())
  assert_eq(result.stdout_text().trim().to_owned(), "selected-toolchain")
}

///|
async test "language and semantic tools execute the explicit host toolchain" {
  let root = @pathx.Path(@fs.tmpdir(prefix="host-toolchain-")).resolve()
  defer @fs.remove(root.to_string(), recursive=true)
  let windows = @async.platform is Windows
  let platform = if windows { "windows-x64" } else { "linux-x64" }
  let suffix = if windows { ".exe" } else { "" }
  let seed = root.join("explicit seed")
  let runtime = root.join("runtime")
  let payload = runtime.join("toolchains/moonbit").join(platform)
  let marker = seed.join(".openseek-moonbit-seed-version").to_string()
  @fs.mkdir(seed.to_string())
  @fs.write_text(marker, "fixture")
  for
    name in [
      "bin/moonc" + suffix,
      "lib/core/_build/native/release/bundle/prelude/prelude.mi",
      "lib/core/_build/wasm-gc/release/bundle/prelude/prelude.mi",
    ] {
    let file = payload.join(name).to_path()
    @fs.mkdir(file.dirname().to_string(), recursive=true)
    @fs.write_text(file.to_string(), "")
  }
  let moon = payload.join("bin/moon" + suffix).to_string()
  let args = if windows {
    // Native Windows process creation requires a real executable, not a script named .exe.
    guard @env.get_env_var("SystemRoot") is Some(system_root) else {
      fail("SystemRoot is required to find the fixture executable")
    }
    let cmd = @pathx.Path(system_root).join("System32/cmd.exe").to_string()
    @fs.write_binary(moon, @fs.read_binary(cmd))
    ["/d", "/c", "echo", "selected-toolchain"]
  } else {
    @fs.write_text(
      moon,
      "#!/bin/sh\nprintf 'selected-toolchain'\n",
      permission=0o755,
    )
    []
  }
  @fs.write_text(
    payload.join(".openseek-moonbit-bundle-version").to_string(),
    "version=fixture",
  )
  let source : @moonbit.ToolchainSource = Bundled(platform~, seed_dir=seed)
  let cli = toolchain_config(
    "unbundled-engine",
    Some(runtime.to_path()),
    source,
  )
  assert_eq(cli.command, moon)
  check_fixture_command(cli.command, args, env?=cli.env)
  let provider = @moonbit.MoonxProvider(
    engine="unbundled-engine",
    runtime_dir=Some(runtime.to_path()),
    source~,
  )
  let selected = provider.resolve(env={ "MOON_HOME": "registry-home" })
  assert_eq(selected.command, payload.join("bin/moonx" + suffix).to_string())
  assert_eq(selected.environment.get("MOON_HOME"), Some("registry-home"))
  check_fixture_command(selected.command, args, env=selected.environment)
  @fs.remove(marker)
  try
    toolchain_config("unbundled-engine", Some(runtime.to_path()), source)
  catch {
    _ => ()
  } noraise {
    _ => fail("IDE fell back after losing the selected seed")
  }
  try provider.resolve() catch {
    _ => ()
  } noraise {
    _ => fail("semantic provider fell back after losing the selected seed")
  }
}
