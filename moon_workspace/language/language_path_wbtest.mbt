///|
async fn language_path_error(
  lookup : async (String, String) -> @pathx.Absolute?,
  session : String,
  root : String,
  path : String,
  stdlib_root? : @pathx.Absolute,
) -> Error? {
  try LanguagePath::resolve(session, root, path, lookup~, stdlib_root?) catch {
    error => Some(error)
  } noraise {
    _ => None
  }
}

///|
async test "language paths accept frontend resource roots and reject escapes" {
  let dir = @fs.tmpdir(prefix="openseek-language-root-")
  let outside = @fs.tmpdir(prefix="openseek-language-outside-")
  defer @fs.remove(outside, recursive=true)
  defer @fs.remove(dir, recursive=true)
  let root = @pathx.Path(dir).resolve()
  let resource = root.resource_path()
  @fs.mkdir(dir + "/src")
  @fs.write_text(dir + "/src/main.mbt", "fn main {}")
  let private_dir = outside + "/private"
  @fs.mkdir(private_dir)
  @fs.write_text(private_dir + "/secret.mbt", "fn secret {}")
  // Directory links use junctions on Windows and need no symlink privilege.
  @fs.symlink(dir + "/src/link", target=private_dir)
  let lookup : async (String, String) -> @pathx.Absolute? = (session, path) => {
    if session == "language-test" && path == resource {
      Some(root)
    } else {
      None
    }
  }
  let resolved = LanguagePath::resolve(
    "language-test",
    resource,
    "src/main.mbt",
    lookup~,
  )
  assert_eq(resolved.cli_path(), "src/main.mbt")
  assert_true(
    language_path_error(lookup, "unbound", resource, "src/main.mbt")
    is Some(LanguageError::RootNotOwned),
  )
  for path in ["../outside.mbt", "src/link/secret.mbt"] {
    assert_true(
      language_path_error(lookup, "language-test", resource, path)
      is Some(LanguageError::PathOutsideRoot),
    )
  }
  let core = outside + "/core"
  @fs.mkdir(core)
  @fs.write_text(core + "/source.mbt", "fn source {}")
  @fs.symlink(core + "/escape", target=private_dir)
  let stdlib = @pathx.Path(@fs.realpath(core)).resolve()
  let file = stdlib.join("source.mbt")
  let target = file.resource_path()
  let external = LanguagePath::resolve(
    "language-test",
    resource,
    target,
    lookup~,
    stdlib_root=stdlib,
  )
  assert_eq(external.cli_path(), file.to_string())
  assert_true(
    language_path_error(lookup, "language-test", resource, target)
    is Some(LanguageError::PathOutsideRoot),
  )
  assert_true(
    language_path_error(lookup, "unbound", resource, target, stdlib_root=stdlib)
    is Some(LanguageError::RootNotOwned),
  )
  for path in [root.join("src/main.mbt"), stdlib.join("escape/secret.mbt")] {
    assert_true(
      language_path_error(
        lookup,
        "language-test",
        resource,
        path.resource_path(),
        stdlib_root=stdlib,
      )
      is Some(LanguageError::PathOutsideRoot),
    )
  }
}
