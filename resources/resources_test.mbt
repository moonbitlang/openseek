///|
async test "Bundled resolves existing directory and returns None when missing" {
  let root = @fs.tmpdir(prefix="openseek-resources-bundled-")
  defer @fs.remove(root, recursive=true)
  let share = "\{root}/share"
  @fs.mkdir(share, recursive=true)
  assert_eq(@resources.Bundled(share).directory(), Some(@fs.realpath(share)))
  assert_eq(@resources.Bundled("\{root}/missing").directory(), None)
  assert_eq(@resources.Disabled.directory(), None)
}

///|
async test "Bundled raises on non-directory path" {
  let root = @fs.tmpdir(prefix="openseek-resources-file-")
  defer @fs.remove(root, recursive=true)
  let not_a_dir = "\{root}/file"
  @fs.write_text(not_a_dir, "x", create_mode=CreateOrTruncate)
  try @resources.Bundled(not_a_dir).directory() catch {
    error => assert_true("\{error}".contains("not a directory"))
  } noraise {
    _ => fail("expected non-directory error")
  }
}

///|
async test "Resources::list returns lexically sorted relative directories and skips dotfiles and _build" {
  let root = @fs.tmpdir(prefix="openseek-resources-list-")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir("\{root}/workflow")
  @fs.mkdir("\{root}/aardvark")
  @fs.mkdir("\{root}/z")
  @fs.mkdir("\{root}/doc/moonbit/language", recursive=true)
  @fs.mkdir("\{root}/.hidden")
  @fs.mkdir("\{root}/skills/moonbitlang-typst", recursive=true)
  @fs.mkdir("\{root}/workflow/_build/wasm", recursive=true)
  @fs.write_text("\{root}/doc/moonbit/index.md", "docs")
  assert_eq(@resources.Bundled(root).list(), [
    "aardvark", "doc", "doc/moonbit", "doc/moonbit/language", "workflow", "z",
  ])
  assert_eq(@resources.Disabled.list(), [])
  assert_eq(@resources.Bundled("\{root}/missing").list(), [])
}

///|
async test "Resources::skills_dir resolves bundled skills and raises on non-directory" {
  let root = @fs.tmpdir(prefix="openseek-resources-skills-")
  defer @fs.remove(root, recursive=true)
  let share = "\{root}/share"
  @fs.mkdir(share, recursive=true)
  assert_eq(@resources.Bundled(share).skills_dir(), None)
  assert_eq(@resources.Disabled.skills_dir(), None)
  assert_eq(@resources.Bundled("\{root}/missing").skills_dir(), None)
  let skills = "\{share}/skills"
  @fs.mkdir(skills, recursive=true)
  assert_eq(@resources.Bundled(share).skills_dir(), Some(@fs.realpath(skills)))
  let bad_share = "\{root}/bad-share"
  @fs.mkdir(bad_share, recursive=true)
  @fs.write_text(
    "\{bad_share}/skills",
    "not a dir",
    create_mode=CreateOrTruncate,
  )
  try @resources.Bundled(bad_share).skills_dir() catch {
    error => assert_true("\{error}".contains("not a directory"))
  } noraise {
    _ => fail("expected non-directory error for skills file")
  }
}

///|
test "Resources::apply_to_env propagates policy and normalizes relative paths" {
  let cwd = @path.Path(".").resolve()
  let disabled_env : Map[String, String] = {
    "OPENSEEK_RESOURCES_DIR": "relative-share",
  }
  @resources.Disabled.apply_to_env(disabled_env)
  assert_eq(disabled_env.get("OPENSEEK_RESOURCES_DIR"), Some(""))
  let bundled_env : Map[String, String] = Map([])
  @resources.Bundled("custom-share").apply_to_env(bundled_env)
  assert_eq(
    bundled_env.get("OPENSEEK_RESOURCES_DIR"),
    Some(cwd.join(Path("custom-share")).to_string()),
  )
  let default_rel : Map[String, String] = {
    "OPENSEEK_RESOURCES_DIR": "rel-share",
  }
  @resources.Default.apply_to_env(default_rel)
  assert_eq(
    default_rel.get("OPENSEEK_RESOURCES_DIR"),
    Some(cwd.join(Path("rel-share")).to_string()),
  )
  let default_blank : Map[String, String] = { "OPENSEEK_RESOURCES_DIR": "   " }
  @resources.Default.apply_to_env(default_blank)
  assert_eq(default_blank.get("OPENSEEK_RESOURCES_DIR"), Some(""))
  let default_unset : Map[String, String] = Map([])
  @resources.Default.apply_to_env(default_unset)
  assert_eq(default_unset.get("OPENSEEK_RESOURCES_DIR"), None)
}
