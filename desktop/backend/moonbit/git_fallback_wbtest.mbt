///|
async test "bundled git discovery locates cmd dir only when git executable exists" {
  with_toolchain_test_tree(root => {
    let seekmoon = root.join("seekmoon")
    assert_true(
      bundled_git_cmd_dir_in(
        seekmoon,
        platform=WindowsBundledGitPlatform,
        executable_suffix=ExecutableSuffix,
      )
      is None,
    )
    let cmd_dir = seekmoon.join("toolchains/git/windows-x64/cmd")
    let git_exe = cmd_dir.join("git" + ExecutableSuffix)
    // A directory named like the executable does not count.
    @fs.mkdir(git_exe.to_string(), recursive=true)
    assert_true(
      bundled_git_cmd_dir_in(
        seekmoon,
        platform=WindowsBundledGitPlatform,
        executable_suffix=ExecutableSuffix,
      )
      is None,
    )
    @fs.remove(git_exe.to_string(), recursive=true)
    touch_fake_executable(git_exe.to_path())
    assert_eq(
      bundled_git_cmd_dir_in(
        seekmoon,
        platform=WindowsBundledGitPlatform,
        executable_suffix=ExecutableSuffix,
      ).map(dir => dir.to_string()),
      Some(cmd_dir.to_string()),
    )
  })
}

///|
#cfg(platform="windows")
async test "windows bundled git fallback honors DesktopBundle policy and appends after user PATH" {
  with_toolchain_test_tree(root => {
    let seekmoon = root.join("seekmoon")
    let engine = seekmoon.join("bin/openseek.exe")
    let cmd_dir = seekmoon.join("toolchains/git/windows-x64/cmd")
    touch_fake_executable(engine.to_path())
    touch_fake_executable(cmd_dir.join("git.exe").to_path())
    assert_eq(
      bundled_git_cmd_dir(engine.to_string(), source=DesktopBundle).map(dir => {
        dir.to_string()
      }),
      Some(cmd_dir.to_string()),
    )
    // Unbundled hosts using External must not discover or inject MinGit.
    assert_true(
      bundled_git_cmd_dir(engine.to_string(), source=External) is None,
    )
    // A bare engine name must not probe relative to the working directory.
    assert_true(
      bundled_git_cmd_dir("openseek.exe", source=DesktopBundle) is None,
    )
    let external_env : Map[String, String] = { "Path": "C:\\Windows\\System32" }
    apply_bundled_git_fallback(
      external_env,
      engine.to_string(),
      source=External,
    )
    assert_eq(external_env.get("Path"), Some("C:\\Windows\\System32"))
    let env : Map[String, String] = { "Path": "C:\\Program Files\\Git\\cmd" }
    apply_bundled_git_fallback(env, engine.to_string(), source=DesktopBundle)
    let expected = "C:\\Program Files\\Git\\cmd;\{cmd_dir}"
    assert_eq(env.get("Path"), Some(expected))
    assert_eq(env.get("PATH"), None)
    // Re-applying is idempotent and does not duplicate the fallback entry.
    apply_bundled_git_fallback(env, engine.to_string(), source=DesktopBundle)
    assert_eq(env.get("Path"), Some(expected))
  })
}
