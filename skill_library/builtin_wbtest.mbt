///|
async fn write_builtin_fixture(
  dir : String,
  slug : String,
  name~ : String,
  module_name~ : String,
  version~ : String,
  body~ : String,
) -> Unit {
  let target = "\{dir}/\{slug}"
  @fs.mkdir(target, recursive=true)
  @fs.write_text(
    "\{target}/SKILL.md",
    "---\nname: \{name}\ndescription: Built-in \{name}.\n---\n\{body}\n",
    create_mode=CreateOrTruncate,
  )
  let sidecar : Json = {
    "kind": "standalone",
    "module": module_name,
    "version": version,
  }
  @fs.write_text(
    "\{target}/.mooncakes.json",
    sidecar.stringify(),
    create_mode=CreateOrTruncate,
  )
}

///|
async test "read-only built-in layer creates no locks and works without a user root" {
  let root = @fs.tmpdir(prefix="builtin-readonly-")
  defer @fs.remove(root, recursive=true)
  let builtins = "\{root}/share/skills"
  write_builtin_fixture(
    builtins,
    "moonbitlang-typst",
    name="typst",
    module_name="moonbitlang/typst",
    version="0.1.11",
    body="Bundled typst docs",
  )
  let readonly_lib = SkillLibrary(builtin_dir=builtins)
  guard readonly_lib.installed() is [skill] else {
    fail("expected one built-in skill")
  }
  assert_eq(skill.id, "moonbitlang-typst")
  assert_eq(skill.name, "typst")
  assert_eq(skill.source, Some("moonbitlang/typst@0.1.11"))
  assert_true(skill.enabled && skill.builtin)
  assert_true(
    readonly_lib
    .read_content("moonbitlang-typst")
    .contains("Bundled typst docs"),
  )
  assert_false(@fs.exists(library_lock_path(builtins)))
  // Built-in mutations are refused before checking for a writable user root.
  let disable_err = try {
    readonly_lib.set_enabled("moonbitlang-typst", enabled=false)
    ""
  } catch {
    error => "\{error}"
  }
  assert_true(disable_err.contains("built-in skills cannot be disabled"))
  let uninstall_err = try {
    readonly_lib.uninstall("moonbitlang-typst")
    ""
  } catch {
    error => "\{error}"
  }
  assert_true(uninstall_err.contains("built-in skills cannot be uninstalled"))
  let install_builtin_err = try {
    ignore(
      readonly_lib.install(
        module_name="moonbitlang/typst",
        version="0.1.12",
        registry="http://127.0.0.1:1",
      ),
    )
    ""
  } catch {
    error => "\{error}"
  }
  assert_true(
    install_builtin_err.contains(
      "built-in skills are managed by OpenSeek and cannot be updated from the marketplace",
    ),
  )
  // Non-built-in mutations with `user: None` fail with configuration guidance.
  let missing_root_err = try {
    readonly_lib.set_enabled("custom-skill", enabled=false)
    ""
  } catch {
    error => "\{error}"
  }
  assert_true(
    missing_root_err.contains("set OPENSEEK_GLOBAL_SKILLS_DIR"),
    msg=missing_root_err,
  )
  // Works identically when user root is configured but absent on disk.
  let missing_user = "\{root}/missing-user-skills"
  let with_missing_user = SkillLibrary(root=missing_user, builtin_dir=builtins)
  assert_eq(with_missing_user.installed().length(), 1)
  assert_true(
    with_missing_user
    .read_content("moonbitlang-typst")
    .contains("Bundled typst docs"),
  )
  assert_false(@fs.exists(missing_user))
}

///|
async test "built-in slugs always win over user copies while renamed directories remain user-owned" {
  let root = @fs.tmpdir(prefix="builtin-precedence-")
  defer @fs.remove(root, recursive=true)
  let builtins = "\{root}/share/skills"
  let user = "\{root}/user/skills"
  write_builtin_fixture(
    builtins,
    "moonbitlang-typst",
    name="typst",
    module_name="moonbitlang/typst",
    version="0.1.11",
    body="Fresh bundled typst",
  )
  write_builtin_fixture(
    builtins,
    "moonbitlang-office-cli",
    name="office-cli",
    module_name="moonbitlang/office-cli",
    version="0.3.4",
    body="Fresh bundled office",
  )
  // Stale enabled copy at reserved slug.
  write_builtin_fixture(
    user,
    "moonbitlang-typst",
    name="typst",
    module_name="moonbitlang/typst",
    version="0.1.0",
    body="Stale user typst",
  )
  // Disabled copy at reserved slug.
  write_builtin_fixture(
    "\{user}/.disabled",
    "moonbitlang-office-cli",
    name="office-cli",
    module_name="moonbitlang/office-cli",
    version="0.1.0",
    body="Disabled user office",
  )
  // Renamed user directory keeps user ownership and can be read/uninstalled.
  write_builtin_fixture(
    "\{user}/.disabled",
    "moonbitlang-office",
    name="office-renamed",
    module_name="moonbitlang/office-cli",
    version="0.1.0",
    body="Renamed copy",
  )
  let library = SkillLibrary(root=user, builtin_dir=builtins)
  let listed = library
    .installed()
    .map(skill => (skill.id, skill.source, skill.enabled, skill.builtin))
  assert_eq(listed.length(), 3)
  assert_true(
    listed.contains(
      ("moonbitlang-typst", Some("moonbitlang/typst@0.1.11"), true, true),
    ),
  )
  assert_true(
    listed.contains(
      (
        "moonbitlang-office-cli",
        Some("moonbitlang/office-cli@0.3.4"),
        true,
        true,
      ),
    ),
  )
  assert_true(
    listed.contains(
      ("moonbitlang-office", Some("moonbitlang/office-cli@0.1.0"), false, false),
    ),
  )
  assert_true(
    library.read_content("moonbitlang-typst").contains("Fresh bundled typst"),
  )
  assert_true(
    library
    .read_content("moonbitlang-office-cli")
    .contains("Fresh bundled office"),
  )
  assert_true(
    library.read_content("moonbitlang-office").contains("Renamed copy"),
  )
  library.uninstall("moonbitlang-office")
  assert_eq(library.installed().length(), 2)
}

///|
async test "install refuses module and slug collisions with built-ins before network fetch" {
  @async.with_task_group() <| group => {
    let requests : Array[String] = []
    guard fake_registry(group, include_builtins=true, requests~) is Some(base) else {
      return
    }
    let root = @fs.tmpdir(prefix="builtin-install-guard-")
    defer @fs.remove(root, recursive=true)
    let builtins = "\{root}/share/skills"
    let user = "\{root}/user/skills"
    write_builtin_fixture(
      builtins,
      "moonbitlang-typst",
      name="typst",
      module_name="moonbitlang/typst",
      version="0.1.11",
      body="Bundled",
    )
    write_builtin_fixture(
      builtins,
      "custom-dir",
      name="widget",
      module_name="acme/widget",
      version="1.0.0",
      body="Bundled under custom dir",
    )
    let library = SkillLibrary(root=user, builtin_dir=builtins)
    // Collides by both slug and module_name.
    let slug_err = try {
      ignore(
        library.install(
          module_name="moonbitlang/typst",
          version="1.0.0",
          registry=base,
        ),
      )
      ""
    } catch {
      error => "\{error}"
    }
    assert_true(slug_err.contains("managed by OpenSeek"))
    // Collides by module_name recorded in sidecar even with different directory name.
    let mod_err = try {
      ignore(
        library.install(
          module_name="acme/widget",
          version="2.0.0",
          registry=base,
        ),
      )
      ""
    } catch {
      error => "\{error}"
    }
    assert_true(mod_err.contains("managed by OpenSeek"))
    assert_eq(requests, [])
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
  assert_eq(SkillLibrary(root=missing).installed().length(), 0)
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
  @fs.mkdir("\{lib}/notes", recursive=true)
  @fs.write_text(
    "\{lib}/notes/SKILL.md",
    "---\nname: notes\ndescription: Local note.\n---\nbody",
    create_mode=CreateOrTruncate,
  )
  assert_eq(SkillLibrary(root="\{lib}/.").installed().length(), 1)
  // Discovery skips `.lock` cleanly because it contains no SKILL.md.
  assert_true(@fs.exists(library_lock_path(lib)))
  let discovered = @agent_skill.discover_skills(lib)
  assert_eq(discovered.map(skill => skill.name()), ["notes"])
}
