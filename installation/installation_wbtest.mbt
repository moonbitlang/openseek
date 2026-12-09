///|
async fn executable(path : String, text : String) -> Unit {
  @fs.write_text(path, "#!/bin/sh\nprintf '\{text}\\n'\n", permission=0o755)
}

///|
async fn fixture_toolchain(destination : String) -> Unit {
  @fs.mkdir(destination + "/bin", recursive=true, allow_existing=true)
  for name in ["moon", "moonc", "moonrun", "moonx"] {
    executable(destination + "/bin/" + name, "existing-sdk")
  }
}

///|
async fn fixture_bundle(destination : String) -> Unit {
  @fs.mkdir(destination + "/bin", recursive=true, allow_existing=true)
  for directory in ["doc/moonbit/language", "doc/moonbit/toolchain", "workflow"] {
    @fs.mkdir(
      destination + "/share/" + directory,
      recursive=true,
      allow_existing=true,
    )
  }
  for
    file in [
      "doc/moonbit/index.md", "doc/moonbit/language/index.md", "doc/moonbit/language/fundamentals.md",
      "doc/moonbit/toolchain/index.md", "workflow/read.mbtx",
    ] {
    @fs.write_text(destination + "/share/" + file, "resource")
  }
  @fs.mkdir(destination + "/share/licenses", allow_existing=true)
  @fs.write_text(destination + "/share/licenses/LICENSE", "fixture license")
}

///|
async fn fixture_distribution(home : String) -> String {
  let directory = home + "/download"
  fixture_bundle(directory)
  let cli = directory + "/bin/openseek"
  executable(cli, "bootstrap-cli")
  cli
}

///|
async fn isolated_available(program : String, args : Array[String]) -> Bool {
  program.contains("/") && usable(program, args)
}

///|
async test "setup installs missing dependencies and reuses them offline" {
  if @async.platform is Windows {
    return
  }
  let home = @fs.tmpdir(prefix="openseek-setup-test-")
  defer @fs.remove(home, recursive=true)
  let source_cli = fixture_distribution(home)
  install(
    home,
    source_cli,
    available=isolated_available,
    toolchain=fixture_toolchain,
  )
  assert_eq(command(home + "/.moon/bin/moon", ["version"]), "existing-sdk\n")
  assert_eq(
    command(home + "/.openseek/bin/openseek", ["--help"]),
    "bootstrap-cli\n",
  )
  assert_eq(
    @fs.read_text(home + "/.openseek/share/licenses/LICENSE"),
    "fixture license",
  )
  @fs.remove(home + "/download", recursive=true)
  install(
    home,
    home + "/.openseek/bin/openseek",
    available=isolated_available,
    toolchain=_ => fail("must not reinstall SDK"),
  )
  assert_eq(
    @fs.read_text(
      home + "/.openseek/share/doc/moonbit/language/fundamentals.md",
    ),
    "resource",
  )
  assert_eq(
    @fs.read_text(home + "/.openseek/share/licenses/LICENSE"),
    "fixture license",
  )
}

///|
async test "setup resolves a launcher symlink outside the extracted distribution" {
  if @async.platform is Windows {
    return
  }
  let home = @fs.tmpdir(prefix="openseek-setup-test-")
  defer @fs.remove(home, recursive=true)
  let source_cli = fixture_distribution(home)
  let launcher = home + "/launchers/openseek"
  @fs.mkdir(home + "/launchers")
  @fs.symlink(target=source_cli, launcher)
  install(
    home,
    launcher,
    available=isolated_available,
    toolchain=fixture_toolchain,
  )
  assert_eq(
    command(home + "/.openseek/bin/openseek", ["--help"]),
    "bootstrap-cli\n",
  )
  assert_eq(
    @fs.read_text(home + "/.openseek/share/doc/moonbit/index.md"),
    "resource",
  )
}

///|
async test "setup reuses PATH MoonBit but replaces the complete resource tree" {
  if @async.platform is Windows {
    return
  }
  let home = @fs.tmpdir(prefix="openseek-setup-test-")
  defer @fs.remove(home, recursive=true)
  let source_cli = fixture_distribution(home)
  fixture_bundle(home + "/.openseek")
  @fs.write_text(
    home + "/.openseek/share/doc/moonbit/index.md",
    "old documentation",
  )
  @fs.write_text(home + "/.openseek/share/doc/moonbit/obsolete.md", "old")
  @fs.remove(home + "/.openseek/share/doc/moonbit/language/fundamentals.md")
  install(
    home,
    source_cli,
    available=(program, args) => {
      if ["moon", "moonc", "moonrun", "moonx"].contains(program) {
        true
      } else {
        isolated_available(program, args)
      }
    },
    toolchain=_ => fail("working SDK must be reused"),
  )
  assert_false(@fs.exists(home + "/.moon"))
  assert_eq(
    command(home + "/.openseek/bin/openseek", ["--help"]),
    "bootstrap-cli\n",
  )
  assert_eq(
    @fs.read_text(home + "/.openseek/share/doc/moonbit/index.md"),
    "resource",
  )
  assert_false(@fs.exists(home + "/.openseek/share/doc/moonbit/obsolete.md"))
  assert_eq(
    @fs.read_text(
      home + "/.openseek/share/doc/moonbit/language/fundamentals.md",
    ),
    "resource",
  )
}

///|
async test "setup keeps a working MoonBit and CLI" {
  if @async.platform is Windows {
    return
  }
  let home = @fs.tmpdir(prefix="openseek-setup-test-")
  defer @fs.remove(home, recursive=true)
  let source_cli = fixture_distribution(home)
  fixture_toolchain(home + "/.moon")
  fixture_bundle(home + "/.openseek")
  executable(home + "/.openseek/bin/openseek", "keep-cli")
  @fs.write_text(home + "/.moon/credentials", "keep")
  install(home, source_cli, available=isolated_available, toolchain=_ => {
    fail("SDK must not be replaced")
  })
  assert_eq(command(home + "/.openseek/bin/openseek", ["--help"]), "keep-cli\n")
  assert_eq(@fs.read_text(home + "/.moon/credentials"), "keep")
}

///|
async test "setup propagates installer failure and trusts successful return" {
  if @async.platform is Windows {
    return
  }
  let home = @fs.tmpdir(prefix="openseek-setup-test-")
  defer @fs.remove(home, recursive=true)
  let source_cli = fixture_distribution(home)
  let available : async (String, Array[String]) -> Bool = (program, args) => {
    if program.has_suffix("/openseek") {
      isolated_available(program, args)
    } else {
      false
    }
  }
  let error = try {
    install(home, source_cli, available~, toolchain=destination => {
      @fs.mkdir(destination, recursive=true)
      @fs.write_text(destination + "/credentials", "keep")
      fail("installer failed")
    })
    "accepted"
  } catch {
    error => "\{error}"
  }
  assert_true(error.contains("installer failed"))
  install(home, source_cli, available~, toolchain=fixture_toolchain)
  assert_eq(
    command(home + "/.openseek/bin/openseek", ["--help"]),
    "bootstrap-cli\n",
  )
  assert_eq(@fs.read_text(home + "/.moon/credentials"), "keep")
}

///|
async test "concurrent setup checks installed files again after taking the lock" {
  if @async.platform is Windows {
    return
  }
  let home = @fs.tmpdir(prefix="openseek-setup-test-")
  defer @fs.remove(home, recursive=true)
  let source_cli = fixture_distribution(home)
  let installations = Ref(0)
  let setup : async () -> Unit = () => {
    install(home, source_cli, available=isolated_available, toolchain=destination => {
      installations.val += 1
      fixture_toolchain(destination)
    })
  }
  @async.with_task_group(group => {
    let first = group.spawn(setup)
    let second = group.spawn(setup)
    first.wait()
    second.wait()
  })
  assert_eq(installations.val, 1)
}

///|
async test "a missing resource source fails before installing MoonBit or deleting resources" {
  if @async.platform is Windows {
    return
  }
  let home = @fs.tmpdir(prefix="openseek-setup-test-")
  defer @fs.remove(home, recursive=true)
  let source_cli = fixture_distribution(home)
  fixture_bundle(home + "/.openseek")
  @fs.remove(home + "/download/share", recursive=true)
  let error = try {
    install(home, source_cli, available=isolated_available, toolchain=_ => {
      fail("must validate the archive before installing MoonBit")
    })
    "accepted"
  } catch {
    error => "\{error}"
  }
  assert_true(error.contains(home + "/download/share"))
  assert_false(@fs.exists(home + "/.moon"))
  assert_eq(
    @fs.read_text(home + "/.openseek/share/licenses/LICENSE"),
    "fixture license",
  )
}

///|
async test "setup installs the app-server companion and repairs its absence" {
  if @async.platform is Windows {
    return
  }
  let home = @fs.tmpdir(prefix="openseek-setup-companion-")
  defer @fs.remove(home, recursive=true)
  let cli = fixture_distribution(home)
  let companion = home + "/download/bin/openseek-app-server"
  executable(companion, "fixture-server")
  install(home, cli, available=isolated_available, toolchain=fixture_toolchain)
  let installed = home + "/.openseek/bin/openseek-app-server"
  assert_eq(command(installed, []), "fixture-server\n")
  @fs.remove(installed)
  install(home, cli, available=isolated_available, toolchain=_ => {
    fail("SDK already prepared")
  })
  assert_eq(command(installed, []), "fixture-server\n")
  // Re-running setup from the installed distribution must not truncate itself.
  install(
    home,
    home + "/.openseek/bin/openseek",
    available=isolated_available,
    toolchain=_ => fail("SDK already prepared"),
  )
  assert_eq(command(installed, []), "fixture-server\n")
}

///|
async test "retry_text_file_busy retries transient ETXTBSY and stops on other errors" {
  if @async.platform is Windows {
    return
  }
  let attempts = Ref(0)
  let output = retry_text_file_busy(Immediate, 3, () => {
    attempts.val += 1
    if attempts.val < 3 {
      raise @os_error.OsError::from_errno(
        PosixEtxtbsy,
        context="@process.run()",
      )
    }
    "ok"
  })
  assert_eq(output, "ok")
  assert_eq(attempts.val, 3)

  let non_busy_attempts = Ref(0)
  let non_busy = try {
    let _ : String = retry_text_file_busy(Immediate, 2, () => {
      non_busy_attempts.val += 1
      raise @os_error.OsError::from_errno(2, context="@process.run()")
    })
    "unexpected"
  } catch {
    @os_error.OsError(NotFound, ..) => "not_found"
    error => "other: \{error}"
  }
  assert_eq(non_busy, "not_found")
  assert_eq(non_busy_attempts.val, 1)

  let exhausted_attempts = Ref(0)
  let exhausted = try {
    let _ : String = retry_text_file_busy(Immediate, 2, () => {
      exhausted_attempts.val += 1
      raise @os_error.OsError::from_errno(
        PosixEtxtbsy,
        context="@process.run()",
      )
    })
    "unexpected"
  } catch {
    error if is_text_file_busy(error) => "busy"
    error => "other: \{error}"
  }
  assert_eq(exhausted, "busy")
  assert_eq(exhausted_attempts.val, 3)
}

///|
async test "setup serializes share replacement on ~/.openseek/share.lock" {
  if @async.platform is Windows {
    return
  }
  let home = @fs.tmpdir(prefix="openseek-setup-share-lock-")
  defer @fs.remove(home, recursive=true)
  let source_cli = fixture_distribution(home)
  @fs.mkdir(home + "/.openseek", recursive=true, allow_existing=true)
  let lock = open_regular_lock_file(home + "/.openseek/share.lock")
  lock.lock(Exclusive)
  let order : Array[String] = []
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      install(
        home,
        source_cli,
        available=isolated_available,
        toolchain=fixture_toolchain,
      )
      order.push("setup finished")
    })
    @async.sleep(100)
    order.push("holder released")
    lock.unlock()
    lock.close()
  })
  assert_eq(order, ["holder released", "setup finished"])
  assert_eq(
    @fs.read_text(home + "/.openseek/share/doc/moonbit/index.md"),
    "resource",
  )
}

///|
async test "re-running setup from installed CLI fails when ~/.openseek/share is missing" {
  if @async.platform is Windows {
    return
  }
  let home = @fs.tmpdir(prefix="openseek-setup-missing-self-share-")
  defer @fs.remove(home, recursive=true)
  let source_cli = fixture_distribution(home)
  install(
    home,
    source_cli,
    available=isolated_available,
    toolchain=fixture_toolchain,
  )
  @fs.remove(home + "/.openseek/share", recursive=true)
  let error = try {
    install(
      home,
      home + "/.openseek/bin/openseek",
      available=isolated_available,
      toolchain=_ => fail("SDK already prepared"),
    )
    "accepted"
  } catch {
    error => "\{error}"
  }
  assert_true(error.contains(home + "/.openseek/share"))
}
