///|
async test "skill content returns its error through a normal reply" {
  let reply = @skills.installed_content({ id: "../invalid", })
  assert_true(reply is SkillContentError("invalid skill id: ../invalid"))
  assert_eq(reply.to_json(), { "error": "invalid skill id: ../invalid" })
}

///|
async test "enablement returns library errors as typed replies" {
  let reply = @skills.set_enabled({ id: "../invalid", enabled: false, }, _ => ())
  assert_true(reply is SkillEnabledError("invalid skill id: ../invalid"))
  assert_eq(reply.to_json(), { "error": "invalid skill id: ../invalid" })
}

///|
async test "skill commits publish only actual changes in order" {
  let root = @fs.tmpdir(prefix="desktop-skills-commits-")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir("\{root}/acme-widget", recursive=true)
  @fs.write_text(
    "\{root}/acme-widget/SKILL.md",
    "widget",
    create_mode=CreateOrTruncate,
  )
  @fs.write_text(
    "\{root}/acme-widget/.mooncakes.json",
    "{\"kind\":\"standalone\",\"module\":\"acme/widget\",\"version\":\"1.0.0\"}",
    create_mode=CreateOrTruncate,
  )
  let changes = []
  for enabled in [false, false, true] {
    assert_true(
      @skills.set_enabled(
        { id: "acme-widget", enabled, },
        change => changes.push(change),
        library_dir=root,
      )
      is SkillEnabledSet,
    )
  }
  assert_true(
    @skills.uninstall(
      { id: "acme-widget", },
      change => changes.push(change),
      library_dir=root,
    )
    is SkillUninstalled,
  )
  assert_true(
    changes
    is [
      EnabledChanged(id="acme-widget", enabled=false),
      EnabledChanged(id="acme-widget", enabled=true),
      Removed("acme-widget"),
    ],
  )
}

///|
async test "bundled built-ins list, preview, and refuse mutations with empty builtin_errors" {
  let root = @fs.tmpdir(prefix="desktop-skills-ops-")
  defer @fs.remove(root, recursive=true)
  let builtins = "\{root}/share/skills"
  let user = "\{root}/missing-user-skills"
  @fs.mkdir("\{builtins}/moonbitlang-typst", recursive=true)
  @fs.write_text(
    "\{builtins}/moonbitlang-typst/SKILL.md",
    "---\nname: typst\ndescription: Typeset PDFs.\n---\nBundled body\n",
    create_mode=CreateOrTruncate,
  )
  @fs.write_text(
    "\{builtins}/moonbitlang-typst/.mooncakes.json",
    "{\"kind\":\"standalone\",\"module\":\"moonbitlang/typst\",\"version\":\"0.1.11\"}",
    create_mode=CreateOrTruncate,
  )
  let catalog = @skills.Catalog(fetch=() => raise Failure("offline"))
  guard @skills.inventory(
      catalog,
      refresh=false,
      library_dir=user,
      builtin_dir=builtins,
    )
    is Inventory(
      {
        installed: [{ item: skill, management: Fixed, .. }],
        builtin_errors: [],
        catalog_error: Some(_),
        ..
      },
    ) else {
    fail("expected one built-in skill with empty builtin_errors")
  }
  assert_eq(skill.id, "moonbitlang-typst")
  assert_eq(skill.source, "moonbitlang/typst@0.1.11")
  assert_true(skill.builtin && skill.enabled)
  guard @skills.installed_content(
      { id: "moonbitlang-typst", },
      library_dir=user,
      builtin_dir=builtins,
    )
    is SkillContent(body) else {
    fail("expected built-in skill content")
  }
  assert_true(body.contains("Bundled body"))
  let changes = []
  assert_true(
    @skills.set_enabled(
      { id: "moonbitlang-typst", enabled: false, },
      change => changes.push(change),
      library_dir=user,
      builtin_dir=builtins,
    )
    is SkillEnabledError(_),
  )
  assert_true(
    @skills.uninstall(
      { id: "moonbitlang-typst", },
      change => changes.push(change),
      library_dir=user,
      builtin_dir=builtins,
    )
    is SkillUninstallError(_),
  )
  assert_true(
    @skills.install(
      catalog,
      { module_name: "moonbitlang/typst", version: "0.1.12", },
      change => changes.push(change),
      library_dir=user,
      builtin_dir=builtins,
    )
    is ListingError(_),
  )
  assert_true(changes.is_empty())
}
