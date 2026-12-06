///|
fn widget_identity() -> RegistrySkillIdentity {
  { module_name: "acme/widget", }
}

///|
fn test_builtins(entries : Array[RegistrySkillIdentity]) -> BuiltinSkills {
  { entries, errors: [], }
}

///|
async test "startup installs and updates skills while preserving disablement and skipping matching versions" {
  @async.with_task_group() <| group => {
    let requests : Array[String] = []
    guard fake_registry(group, requests~) is Some(v1) else { return }
    guard fake_registry(group, catalog_version="2.0.0", requests~) is Some(v2) else {
      return
    }
    let lib = @fs.tmpdir(prefix="builtin-skills-")
    defer @fs.remove(lib, recursive=true)
    let builtins = test_builtins([widget_identity()])
    let mut callbacks = 0
    assert_eq(
      builtins.sync(registry=v1, library_dir=lib, on_changed=() => {
        callbacks += 1
      }),
      1,
    )
    guard installed_skills(library_dir=lib) is [installed] else {
      fail("expected new installation")
    }
    assert_eq(installed.source, Some("acme/widget@1.0.0"))
    assert_true(installed.enabled)
    set_skill_enabled(installed.id, enabled=false, library_dir=lib)
    assert_eq(
      builtins.sync(registry=v2, library_dir=lib, on_changed=() => {
        callbacks += 1
      }),
      1,
    )
    guard installed_skills(library_dir=lib) is [updated] else {
      fail("expected updated installation")
    }
    assert_eq(updated.source, Some("acme/widget@2.0.0"))
    assert_false(updated.enabled)
    assert_true(builtins.errors().is_empty())
    assert_eq(callbacks, 2)
    requests.clear()
    assert_eq(
      builtins.sync(registry=v2, library_dir=lib, on_changed=() => {
        callbacks += 1
      }),
      0,
    )
    assert_eq(callbacks, 2)
    assert_eq(requests, ["/api/v0/skills"])
  }
}

///|
async test "one missing catalog entry leaves other built-ins installable and offline errors return zero commits" {
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    let lib = @fs.tmpdir(prefix="builtin-skills-partial-")
    defer @fs.remove(lib, recursive=true)
    let builtins = test_builtins([
      { module_name: "acme/missing", },
      widget_identity(),
    ])
    let mut notifications = 0
    let committed = builtins.sync(registry=base, library_dir=lib, on_changed=() => {
      notifications += 1
    })
    assert_eq(committed, 1)
    // One notification for the recorded error, one for the committed install.
    assert_eq(notifications, 2)
    guard builtins.errors() is [error] else {
      fail("expected only missing skill error")
    }
    assert_eq(error.registry.module_name, "acme/missing")
    assert_eq(installed_skills(library_dir=lib).length(), 1)
    // Offline / unreachable registry notifies error listeners for UI refresh
    // while reporting zero committed installs.
    let offline = BuiltinSkills()
    let mut offline_notifications = 0
    let offline_commits = offline.sync(
      registry="http://127.0.0.1:1",
      library_dir=lib,
      on_changed=() => offline_notifications += 1,
    )
    assert_eq(offline_commits, 0)
    assert_eq(offline_notifications, 3)
    assert_eq(offline.errors().length(), 3)
  }
}

///|
async test "automatic commit skips an installation completed during download" {
  for updating in [false, true] {
    @async.with_task_group() <| group => {
      let gate : ArchiveGate = {
        arrived: Queue(kind=Blocking(1)),
        release: Queue(kind=Blocking(1)),
      }
      let version = if updating { "2.0.0" } else { "1.0.0" }
      guard fake_registry(
          group,
          catalog_version=version,
          archive_gate=gate,
          gate_entry="acme/widget@\{version}",
        )
        is Some(base) else {
        return
      }
      let lib = @fs.tmpdir(prefix="builtin-skills-race-")
      defer @fs.remove(lib, recursive=true)
      if updating {
        ignore(
          install_skill(
            module_name="acme/widget",
            version="1.0.0",
            registry=base,
            library_dir=lib,
          ),
        )
      }
      let builtins = test_builtins([widget_identity()])
      let finished : @async.Queue[Int32] = Queue(kind=Blocking(1))
      let mut commits = 0
      group.spawn_bg(() => {
        let count = builtins.sync(registry=base, library_dir=lib, on_changed=() => {
          commits += 1
        })
        finished.put(count)
      })
      gate.arrived.get()
      ignore(
        install_skill(
          module_name="acme/widget",
          version="3.0.0",
          registry=base,
          library_dir=lib,
        ),
      )
      gate.release.put(())
      assert_eq(finished.get(), 0)
      assert_eq(commits, 0)
      assert_true(builtins.errors().is_empty())
      guard installed_skills(library_dir=lib) is [installed] else {
        fail("expected manual installation")
      }
      assert_eq(installed.source, Some("acme/widget@3.0.0"))
    }
  }
}

///|
async test "sync installs at standard paths despite matching records in other directories" {
  @async.with_task_group() <| group => {
    guard fake_registry(group, include_builtins=true) is Some(base) else {
      return
    }
    let lib = @fs.tmpdir(prefix="builtin-locations-")
    defer @fs.remove(lib, recursive=true)
    for
      (id, sidecar) in [
        (
          "moonbitlang-typst-cli",
          (
            {
              "module": "moonbitlang/typst",
              "package": "cli",
              "version": "1.0.0",
            } : Json),
        ),
        (
          "moonbitlang-office",
          {
            "kind": "standalone",
            "module": "moonbitlang/office-cli",
            "version": "1.0.0",
          },
        ),
      ] {
      let directory = "\{lib}/.disabled/\{id}"
      @fs.mkdir(directory, recursive=true)
      @fs.write_text(
        "\{directory}/SKILL.md",
        "Old instructions",
        create_mode=CreateNew,
      )
      @fs.write_text(
        "\{directory}/.mooncakes.json",
        sidecar.stringify(),
        create_mode=CreateNew,
      )
    }
    let builtins = BuiltinSkills()
    assert_eq(builtins.sync(registry=base, library_dir=lib), 3)
    assert_true(builtins.errors().is_empty())
    let installed = installed_skills(library_dir=lib).map(skill => {
      (skill.id, skill.source, skill.enabled, skill.is_builtin())
    })
    assert_eq(installed.length(), 5)
    for
      expected in [
        (
          "moonbit-community-proton",
          Some("moonbit-community/proton@0.1.0"),
          true,
          true,
        ),
        (
          "moonbitlang-office",
          Some("moonbitlang/office-cli@1.0.0"),
          false,
          false,
        ),
        (
          "moonbitlang-office-cli",
          Some("moonbitlang/office-cli@1.0.0"),
          true,
          true,
        ),
        ("moonbitlang-typst", Some("moonbitlang/typst@1.0.0"), true, true),
        ("moonbitlang-typst-cli", None, false, false),
      ] {
      assert_true(installed.contains(expected))
    }
    for id in ["moonbitlang-office", "moonbitlang-typst-cli"] {
      assert_eq(read_skill_content(id, library_dir=lib), "Old instructions")
      uninstall_skill(id, library_dir=lib)
    }
  }
}

///|
async test "library aliases share a lock and missing-library reads create no storage" {
  let lib = @fs.tmpdir(prefix="skill-lock-")
  defer @fs.remove(lib, recursive=true)
  // Path aliases resolve to the exact same lock file inside `.lock/`.
  assert_eq(library_lock_path(lib), library_lock_path("\{lib}/."))
  // Reading a nonexistent directory must not create it or a lock file.
  let missing = "\{lib}/not-created"
  assert_eq(installed_skills(library_dir=missing).length(), 0)
  assert_false(@fs.exists(missing))
  assert_false(@fs.exists(library_lock_path(missing)))
  // Non-AlreadyExists errors from open_lock_file must not be misreported as
  // "not a regular file".
  let open_err = try {
    let f = open_lock_file("\{missing}/lock")
    f.close()
    ""
  } catch {
    error => "\{error}"
  }
  assert_false(open_err.is_empty())
  assert_false(open_err.contains("not a regular file"))
  @fs.write_text(
    "\{lib}/notes.md",
    "---\nname: notes\ndescription: Local note.\n---\nbody",
    create_mode=CreateOrTruncate,
  )
  // Reading an existing library must not create `.lock/`.
  assert_eq(installed_skills(library_dir="\{lib}/.").length(), 1)
  assert_eq(
    read_skill_content("notes", library_dir="\{lib}/."),
    "---\nname: notes\ndescription: Local note.\n---\nbody",
  )
  assert_false(@fs.exists(library_lock_dir(lib)))
  // Hold the library mutex: lock-free reads still complete immediately within a
  // bounded wait, while a writer waits until release.
  library_lock.acquire()
  let mut locked = true
  defer (if locked { library_lock.release() })
  let (listed_count, preview) = @async.with_timeout(2000, () => {
    (
      installed_skills(library_dir="\{lib}/.").length(),
      read_skill_content("notes", library_dir="\{lib}/."),
    )
  })
  assert_eq(listed_count, 1)
  assert_eq(preview, "---\nname: notes\ndescription: Local note.\n---\nbody")
  let write_done : @async.Queue[Unit] = Queue(kind=Blocking(1))
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      set_skill_enabled("notes", enabled=false, library_dir="\{lib}/.")
      write_done.put(())
    })
    @async.sleep(40)
    assert_true(write_done.try_get() is None)
    library_lock.release()
    locked = false
    write_done.get()
  })
  guard installed_skills(library_dir=lib) is [disabled] else {
    fail("expected disabled note after writer completed")
  }
  assert_false(disabled.enabled)
  // Discovery skips `.lock` cleanly because it contains no SKILL.md.
  assert_true(@fs.exists(library_lock_path(lib)))
  set_skill_enabled("notes", enabled=true, library_dir=lib)
  let discovered = @agent_skill.discover_skills(lib)
  assert_eq(discovered.map(skill => skill.name()), ["notes"])
}

///|
async test "manual installation clears its startup failure before on_committed runs" {
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    let lib = @fs.tmpdir(prefix="builtin-manual-install-")
    defer @fs.remove(lib, recursive=true)
    let builtins = BuiltinSkills()
    assert_eq(builtins.sync(registry=base, library_dir=lib), 0)
    let before = builtins.errors()
    assert_true(
      before.any(error => error.registry.module_name == "moonbitlang/office-cli"),
    )
    let mut cleared_at_commit = false
    let skill = builtins.install(
      module_name="moonbitlang/office-cli",
      version="1.0.0",
      registry=base,
      library_dir=lib,
      on_committed=() => {
        cleared_at_commit = builtins
          .errors()
          .all(error => error.registry.module_name != "moonbitlang/office-cli")
      },
    )
    assert_true(cleared_at_commit)
    assert_true(skill.is_builtin() && skill.enabled)
    assert_eq(
      builtins.errors(),
      before.filter(error => {
        error.registry.module_name != "moonbitlang/office-cli"
      }),
    )
    for enabled in [true, false] {
      set_skill_enabled(skill.id, enabled~, library_dir=lib)
      assert_true(
        uninstall_failure(lib, skill.id).contains("disable the skill instead"),
      )
      guard installed_skills(library_dir=lib) is [retained] else {
        fail("expected retained built-in skill")
      }
      assert_eq(retained.enabled, enabled)
    }
  }
}

///|
async test "startup sync recovers parked backups before checking for upgrades" {
  let lib = @fs.tmpdir(prefix="builtin-sync-recover-")
  defer @fs.remove(lib, recursive=true)
  @async.with_task_group() <| group => {
    guard fake_registry(group, catalog_version="2.0.0") is Some(base) else {
      return
    }
    // Simulate an interrupted upgrade that left v1.0.0 only in `.backup/`.
    @fs.mkdir("\{lib}/.backup/acme-widget", recursive=true)
    @fs.write_binary(
      "\{lib}/.backup/acme-widget/SKILL.md",
      skill_body,
      create_mode=CreateOrTruncate,
    )
    @fs.write_text(
      "\{lib}/.backup/acme-widget/.mooncakes.json",
      (
        {
          "kind": "standalone",
          "module": "acme/widget",
          "version": "1.0.0",
          "digest": "sha256:v1",
        } : Json).stringify(),
      create_mode=CreateOrTruncate,
    )
    let builtins = test_builtins([widget_identity()])
    let mut notifications = 0
    assert_eq(
      builtins.sync(registry=base, library_dir=lib, on_changed=() => {
        notifications += 1
      }),
      1,
    )
    // One notification for restoring the parked backup, one for the v2 upgrade.
    assert_eq(notifications, 2)
    assert_true(builtins.errors().is_empty())
    guard installed_skills(library_dir=lib) is [updated] else {
      fail("expected recovered and upgraded built-in skill")
    }
    assert_eq(updated.source, Some("acme/widget@2.0.0"))
    assert_false(@fs.exists("\{lib}/.backup/acme-widget"))

    // Cleaning stale `.staging` alone does not trigger `on_changed`.
    @fs.mkdir("\{lib}/.staging/acme-widget", recursive=true)
    @fs.write_text(
      "\{lib}/.staging/acme-widget/SKILL.md",
      "incomplete",
      create_mode=CreateOrTruncate,
    )
    let mut cleanup_notifications = 0
    assert_eq(
      builtins.sync(registry=base, library_dir=lib, on_changed=() => {
        cleanup_notifications += 1
      }),
      0,
    )
    assert_eq(cleanup_notifications, 0)
    assert_false(@fs.exists("\{lib}/.staging/acme-widget"))

    // Restoring a parked backup whose version already matches the catalog
    // still notifies readers without counting as a new install.
    @fs.mkdir("\{lib}/.backup", recursive=true, allow_existing=true)
    @fs.rename(
      "\{lib}/acme-widget",
      "\{lib}/.backup/acme-widget",
      replace=false,
    )
    let mut restore_notifications = 0
    assert_eq(
      builtins.sync(registry=base, library_dir=lib, on_changed=() => {
        restore_notifications += 1
      }),
      0,
    )
    assert_eq(restore_notifications, 1)
    assert_true(@fs.exists("\{lib}/acme-widget/SKILL.md"))
    assert_false(@fs.exists("\{lib}/.backup/acme-widget"))
  }
}
