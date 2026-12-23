// White-box tests for internal helpers (`slugify`, `valid_slug`,
// `decode_sidecar`, `library_lock_path`, `open_lock_file`).

///|
test "slugify turns an owner/name identity into a safe single segment" {
  assert_eq(slugify("Yoorkin/cowsay"), "yoorkin-cowsay")
  assert_eq(slugify("acme/widget"), "acme-widget")
  assert_eq(slugify("moonbit-community/moongrep"), "moonbit-community-moongrep")
  assert_eq(slugify("alice/alpha/cmd/run"), "alice-alpha-cmd-run")
  // Leading/trailing and repeated separators collapse; no stray dashes.
  assert_eq(slugify("/A..B/"), "a-b")
  // Every slugify output passes the path-safety guard.
  assert_true(valid_slug(slugify("Yoorkin/cowsay")))
}

///|
test "slug validation rejects anything that could escape the library" {
  assert_true(valid_slug("alice-alpha"))
  assert_true(valid_slug("a"))
  assert_false(valid_slug(""))
  assert_false(valid_slug(".."))
  assert_false(valid_slug("a/b"))
  assert_false(valid_slug("a\\b"))
  assert_false(valid_slug("Alice"))
  assert_false(valid_slug("a b"))
  let mut long = ""
  for _ in 0..<65 {
    long = "\{long}a"
  }
  assert_false(valid_slug(long))
}

///|
test "sidecar decoding renders the install source" {
  for
    text in [
      "{\"kind\":\"standalone\",\"module\":\"alice/alpha\",\"version\":\"0.2.0\"}",
      "{\"kind\":\"standalone\",\"module\":\"alice/alpha\",\"version\":\"0.2.0\",\"package\":\"\"}",
    ] {
    assert_eq(
      decode_sidecar(text).map(source => source.label),
      Some("alice/alpha@0.2.0"),
    )
  }
  assert_true(
    decode_sidecar("{\"module\":\"alice/alpha\",\"version\":\"0.2.0\"}") is None,
  )
  assert_true(decode_sidecar("not json") is None)
  assert_true(decode_sidecar("{\"version\":\"0.2.0\"}") is None)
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
