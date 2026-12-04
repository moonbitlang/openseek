///|
fn widget_identity() -> RegistrySkillIdentity {
  { module_name: "acme/widget", }
}

///|
fn test_builtins(entries : Array[RegistrySkillIdentity]) -> BuiltinSkills {
  { entries, errors: [], }
}

///|
priv struct BundledFixture {
  module_name : String
  version : String
  archive : Bytes
}

///|
async fn write_bundled_skills(
  dir : String,
  entries : Array[BundledFixture],
) -> Unit {
  @fs.mkdir(dir, recursive=true, allow_existing=true)
  let manifest_entries : Array[Json] = []
  for entry in entries {
    let filename = "\{slugify(entry.module_name)}.zip"
    @fs.write_binary(
      "\{dir}/\{filename}",
      entry.archive,
      create_mode=CreateOrTruncate,
    )
    manifest_entries.push({
      "module": entry.module_name,
      "version": entry.version,
      "digest": "sha256:\{digest_of(entry.archive)}",
    })
  }
  let manifest : Json = { "skills": Json::array(manifest_entries) }
  @fs.write_text(
    "\{dir}/manifest.json",
    manifest.stringify(),
    create_mode=CreateOrTruncate,
  )
}

///|
async test "builtin_catalog matches skill_library/builtin_catalog.json" {
  let parsed = @json.parse(@fs.read_text("skill_library/builtin_catalog.json"))
  guard parsed is Array(items) else {
    fail("expected JSON array in skill_library/builtin_catalog.json")
  }
  let from_json : Array[String] = []
  for item in items {
    guard item is String(name) else {
      fail("expected string module name in skill_library/builtin_catalog.json")
    }
    from_json.push(name)
  }
  let from_code = builtin_catalog.iter().map(item => item.module_name).collect()
  assert_eq(from_code, from_json)
}

///|
test "should_install_bundled compares SemVer versions without downgrading" {
  assert_true(should_install_bundled(None, "1.0.0"))
  assert_false(should_install_bundled(Some("1.0.0"), "1.0.0"))
  assert_true(should_install_bundled(Some("1.0.0"), "1.0.1"))
  assert_true(should_install_bundled(Some("1.2.0"), "1.10.0"))
  assert_true(should_install_bundled(Some("1.0.0-alpha.1"), "1.0.0"))
  assert_true(should_install_bundled(Some("1.0.0-alpha.2"), "1.0.0-alpha.10"))
  assert_true(should_install_bundled(Some("1.0.0-1"), "1.0.0-alpha"))
  assert_false(should_install_bundled(Some("2.0.0"), "1.9.9"))
  assert_false(should_install_bundled(Some("1.10.0"), "1.2.0"))
  assert_false(should_install_bundled(Some("1.0.0"), "1.0.0-rc.1"))
  assert_false(should_install_bundled(Some("custom-version"), "2.0.0"))
}

///|
async test "offline sync installs, upgrades while preserving disablement, and never downgrades newer versions" {
  let root = @fs.tmpdir(prefix="builtin-skills-")
  defer @fs.remove(root, recursive=true)
  let lib = "\{root}/lib"
  let bundle_v1 = "\{root}/bundle-v1"
  let bundle_v2 = "\{root}/bundle-v2"
  let bundle_v3 = "\{root}/bundle-v3"
  write_bundled_skills(bundle_v1, [
    {
      module_name: "acme/widget",
      version: "1.0.0",
      archive: zip_of([
        ("SKILL.md", skill_body),
        ("reference/usage.md", reference_body),
      ]),
    },
  ])
  write_bundled_skills(bundle_v2, [
    {
      module_name: "acme/widget",
      version: "2.0.0",
      archive: zip_of([("SKILL.md", skill_body_v2)]),
    },
  ])
  write_bundled_skills(bundle_v3, [
    {
      module_name: "acme/widget",
      version: "3.0.0",
      archive: zip_of([("SKILL.md", skill_body_v2)]),
    },
  ])

  let builtins = test_builtins([widget_identity()])
  let mut callbacks = 0
  builtins.sync(bundled_dir=bundle_v1, library_dir=lib, on_changed=() => {
    callbacks += 1
  })
  assert_eq(callbacks, 1)
  guard installed_skills(library_dir=lib) is [installed] else {
    fail("expected new installation")
  }
  assert_eq(installed.source, Some("acme/widget@1.0.0"))
  assert_true(installed.enabled)

  // Disable locally, then upgrade from v2 bundle: disabled state is preserved.
  set_skill_enabled(installed.id, enabled=false, library_dir=lib)
  builtins.sync(bundled_dir=bundle_v2, library_dir=lib, on_changed=() => {
    callbacks += 1
  })
  guard installed_skills(library_dir=lib) is [updated] else {
    fail("expected updated installation")
  }
  assert_eq(updated.source, Some("acme/widget@2.0.0"))
  assert_false(updated.enabled)
  assert_true(builtins.errors().is_empty())
  assert_eq(callbacks, 2)

  // Repeating the same bundle version is a no-op.
  builtins.sync(bundled_dir=bundle_v2, library_dir=lib, on_changed=() => {
    callbacks += 1
  })
  assert_eq(callbacks, 2)

  // Upgrade to v3, then sync against older v2 bundle: must NOT downgrade.
  builtins.sync(bundled_dir=bundle_v3, library_dir=lib, on_changed=() => {
    callbacks += 1
  })
  builtins.sync(bundled_dir=bundle_v2, library_dir=lib, on_changed=() => {
    callbacks += 1
  })
  guard installed_skills(library_dir=lib) is [kept] else {
    fail("expected retained v3 installation")
  }
  assert_eq(kept.source, Some("acme/widget@3.0.0"))
  assert_false(kept.enabled)
  assert_true(builtins.errors().is_empty())
  assert_eq(callbacks, 3)
}

///|
async test "one missing or corrupt bundled entry leaves other built-ins installable" {
  let root = @fs.tmpdir(prefix="builtin-skills-partial-")
  defer @fs.remove(root, recursive=true)
  let lib = "\{root}/lib"
  let bundle = "\{root}/bundle"
  write_bundled_skills(bundle, [
    {
      module_name: "acme/widget",
      version: "1.0.0",
      archive: zip_of([("SKILL.md", skill_body)]),
    },
  ])
  let builtins = test_builtins([
    { module_name: "acme/missing", },
    widget_identity(),
  ])
  let mut notifications = 0
  builtins.sync(bundled_dir=bundle, library_dir=lib, on_changed=() => {
    notifications += 1
  })
  // One notification for the recorded error, one for the committed install.
  assert_eq(notifications, 2)
  guard builtins.errors() is [error] else {
    fail("expected only missing skill error")
  }
  assert_eq(error.registry.module_name, "acme/missing")
  assert_eq(installed_skills(library_dir=lib).length(), 1)

  // A corrupted archive fails digest verification without touching the library.
  let corrupt_bundle = "\{root}/corrupt"
  write_bundled_skills(corrupt_bundle, [
    {
      module_name: "acme/widget",
      version: "2.0.0",
      archive: zip_of([("SKILL.md", skill_body_v2)]),
    },
  ])
  @fs.write_binary(
    "\{corrupt_bundle}/acme-widget.zip",
    b"tampered bytes",
    create_mode=CreateOrTruncate,
  )
  let verifier = test_builtins([widget_identity()])
  verifier.sync(bundled_dir=corrupt_bundle, library_dir=lib)
  guard verifier.errors() is [digest_error] else {
    fail("expected digest mismatch error")
  }
  assert_true(digest_error.message.contains("digest mismatch"))
  guard installed_skills(library_dir=lib) is [unchanged] else {
    fail("expected original installation to remain")
  }
  assert_eq(unchanged.source, Some("acme/widget@1.0.0"))

  // Missing bundle directory records errors for all catalog entries.
  let missing_bundle = BuiltinSkills()
  let mut missing_notifications = 0
  missing_bundle.sync(bundled_dir="\{root}/does-not-exist", library_dir=lib, on_changed=() => {
    missing_notifications += 1
  })
  assert_eq(missing_notifications, 3)
  assert_eq(missing_bundle.errors().length(), 3)
}

///|
async test "offline sync installs at standard paths despite matching records in other directories" {
  let root = @fs.tmpdir(prefix="builtin-locations-")
  defer @fs.remove(root, recursive=true)
  let lib = "\{root}/lib"
  let bundle = "\{root}/bundle"
  write_bundled_skills(bundle, [
    {
      module_name: "moonbitlang/typst",
      version: "1.0.0",
      archive: zip_of([
        (
          "SKILL.md", b"---\nname: typst\ndescription: Typeset PDFs.\n---\nUse typst.\n",
        ),
      ]),
    },
    {
      module_name: "moonbitlang/office-cli",
      version: "1.0.0",
      archive: zip_of([
        (
          "SKILL.md", b"---\nname: office-cli\ndescription: Office tools.\n---\nUse office-cli.\n",
        ),
      ]),
    },
    {
      module_name: "moonbit-community/proton",
      version: "0.1.0",
      archive: zip_of([
        (
          "SKILL.md", b"---\nname: proton\ndescription: Desktop apps.\n---\nUse proton.\n",
        ),
      ]),
    },
  ])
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
  builtins.sync(bundled_dir=bundle, library_dir=lib)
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
      ("moonbitlang-office", Some("moonbitlang/office-cli@1.0.0"), false, false),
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

///|
async test "offline sync never overwrites a hand-written skill at the built-in path" {
  let root = @fs.tmpdir(prefix="builtin-handwritten-")
  defer @fs.remove(root, recursive=true)
  let lib = "\{root}/lib"
  let bundle = "\{root}/bundle"
  write_bundled_skills(bundle, [
    {
      module_name: "acme/widget",
      version: "1.0.0",
      archive: zip_of([("SKILL.md", skill_body)]),
    },
  ])
  @fs.mkdir("\{lib}/acme-widget", recursive=true)
  @fs.write_text(
    "\{lib}/acme-widget/SKILL.md",
    "---\nname: widget\ndescription: Hand-written.\n---\nCustom body",
    create_mode=CreateNew,
  )
  let builtins = test_builtins([widget_identity()])
  builtins.sync(bundled_dir=bundle, library_dir=lib)
  guard builtins.errors() is [error] else {
    fail("expected conflict error for hand-written skill")
  }
  assert_true(error.message.contains("not overwriting it"))
  assert_eq(
    read_skill_content("acme-widget", library_dir=lib),
    "---\nname: widget\ndescription: Hand-written.\n---\nCustom body",
  )
}

///|
async test "advisory library lock anchors inside the library and preserves creation errors" {
  let lib = @fs.tmpdir(prefix="skill-lock-")
  defer @fs.remove(lib, recursive=true)
  // Path aliases resolve to the exact same lock file inside `.lock/`.
  assert_eq(library_lock_path(lib), library_lock_path("\{lib}/."))
  assert_eq(library_lock_path(lib), "\{lib}/.lock/lock")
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
  // Hold the advisory lock from a second descriptor before starting a library
  // read via an aliased path, and verify the read waits until release.
  @fs.mkdir(library_lock_dir(lib), recursive=true, allow_existing=true)
  let lock_file = open_lock_file(library_lock_path(lib))
  lock_file.lock(Exclusive)
  let read_done : @async.Queue[Int32] = Queue(kind=Blocking(1))
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      let skills = installed_skills(library_dir="\{lib}/.")
      read_done.put(skills.length())
    })
    @async.sleep(40)
    assert_true(read_done.try_get() is None)
    lock_file.unlock()
    lock_file.close()
    assert_eq(read_done.get(), 1)
  })
  // Discovery skips `.lock` cleanly because it contains no SKILL.md.
  assert_true(@fs.exists(library_lock_path(lib)))
  let discovered = @agent_skill.discover_skills(lib)
  assert_eq(discovered.map(skill => skill.name()), ["notes"])
}

///|
async test "manual installation clears its startup failure before on_committed runs" {
  @async.with_task_group() <| group => {
    guard fake_registry(group) is Some(base) else { return }
    let root = @fs.tmpdir(prefix="builtin-manual-install-")
    defer @fs.remove(root, recursive=true)
    let lib = "\{root}/lib"
    let builtins = BuiltinSkills()
    builtins.sync(bundled_dir="\{root}/missing-bundle", library_dir=lib)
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
async test "offline sync rejects non-SemVer bundled versions before writing sidecars" {
  let root = @fs.tmpdir(prefix="builtin-bad-version-")
  defer @fs.remove(root, recursive=true)
  let lib = "\{root}/lib"
  let bundle = "\{root}/bundle"
  write_bundled_skills(bundle, [
    {
      module_name: "acme/widget",
      version: "1.0",
      archive: zip_of([("SKILL.md", skill_body)]),
    },
  ])
  let builtins = test_builtins([widget_identity()])
  builtins.sync(bundled_dir=bundle, library_dir=lib)
  guard builtins.errors() is [error] else {
    fail("expected manifest validation error for non-SemVer version")
  }
  assert_true(error.message.contains("invalid entry for acme/widget"))
  assert_eq(installed_skills(library_dir=lib).length(), 0)
}

///|
async test "offline sync rechecks concurrent installs before publishing errors" {
  let root = @fs.tmpdir(prefix="builtin-concurrent-recheck-")
  defer @fs.remove(root, recursive=true)
  let lib = "\{root}/lib"
  let bundle = "\{root}/bundle"
  write_bundled_skills(bundle, [
    {
      module_name: "acme/widget",
      version: "1.0.0",
      archive: zip_of([("SKILL.md", skill_body)]),
    },
  ])
  let manifest = load_bundled_manifest(bundle)
  // Break the bundled archive so sync_entry fails when trying to install.
  @fs.remove("\{bundle}/acme-widget.zip")
  let identity = widget_identity()

  // Simulate a concurrent manual install of a newer version after `before = []`.
  ignore(
    install_archive(
      module_name="acme/widget",
      version="2.0.0",
      archive=@zip.read_all(zip_of([("SKILL.md", skill_body)])),
      digest="sha256:0000",
      library_dir=lib,
      mode=Replace,
      on_committed=() => (),
    ),
  )
  let builtins = test_builtins([identity])
  builtins.sync_entry(identity, manifest, [], bundle, lib, None)
  assert_eq(builtins.errors(), [])

  // If the concurrent install is still older than the bundled version, keep
  // reporting the sync error.
  ignore(
    install_archive(
      module_name="acme/widget",
      version="0.9.0",
      archive=@zip.read_all(zip_of([("SKILL.md", skill_body)])),
      digest="sha256:0000",
      library_dir=lib,
      mode=Replace,
      on_committed=() => (),
    ),
  )
  builtins.sync_entry(identity, manifest, [], bundle, lib, None)
  assert_eq(builtins.errors().length(), 1)
}
