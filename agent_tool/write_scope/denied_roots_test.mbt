///|
async test "denied write roots block direct, lazy, nested, and symlinked writes" {
  @vfs.with_tmpdir(root => {
    let artifacts = root + "/.openseek/sessions/s1/artifacts"
    let guard_ = @write_scope.DeniedWriteRoots(
      [artifacts],
      reason="use the artifact tool",
    )
    // Even before artifacts/ exists, direct and nested targets are blocked.
    assert_eq(
      guard_.deny_reason(artifacts + "/demo.html"),
      Some("use the artifact tool"),
    )
    assert_eq(guard_.deny_reason(artifacts), Some("use the artifact tool"))
    assert_eq(
      guard_.deny_reason(
        root + "/.openseek/sessions/s1/scratch/../artifacts/a.html",
      ),
      Some("use the artifact tool"),
    )
    // Sibling scratch and workspace files remain allowed.
    assert_eq(
      guard_.deny_reason(root + "/.openseek/sessions/s1/scratch/tmp.html"),
      None,
    )
    assert_eq(guard_.deny_reason(root + "/src/main.mbt"), None)
    assert_eq(
      guard_.deny_reason(root + "/.openseek/sessions/s1/artifacts2/x.html"),
      None,
    )
    // Symlink pointing into the materialized artifacts directory is blocked.
    @fs.mkdir(artifacts, recursive=true)
    let alias_dir = root + "/alias-artifacts"
    @fs.symlink(target=artifacts, alias_dir)
    assert_eq(
      guard_.deny_reason(alias_dir + "/sneak.html"),
      Some("use the artifact tool"),
    )
    // Dangling symlink fails closed.
    let dangling = root + "/dangling.html"
    @fs.symlink(target=artifacts + "/missing.html", dangling)
    assert_true(guard_.deny_reason(dangling) is Some(_))
  })
}
