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
    // Kernel namei semantics: `link/../artifacts/pwn.html` where `link -> .../scratch`
    // must expand `link` BEFORE popping `..`, blocking writes to sibling `artifacts/`.
    let scratch = root + "/.openseek/sessions/s1/scratch"
    @fs.mkdir(scratch, recursive=true)
    let scratch_link = root + "/scratch-link"
    @fs.symlink(target=scratch, scratch_link)
    assert_eq(
      guard_.deny_reason(scratch_link + "/../artifacts/pwn.html"),
      Some("use the artifact tool"),
    )
    // Also holds when `artifacts/` has not been materialized yet.
    let lazy_artifacts = root + "/.openseek/sessions/s2/artifacts"
    let lazy_scratch = root + "/.openseek/sessions/s2/scratch"
    @fs.mkdir(lazy_scratch, recursive=true)
    let lazy_link = root + "/lazy-scratch-link"
    @fs.symlink(target=lazy_scratch, lazy_link)
    let lazy_guard = @write_scope.DeniedWriteRoots(
      [lazy_artifacts],
      reason="use the artifact tool",
    )
    assert_eq(
      lazy_guard.deny_reason(lazy_link + "/../artifacts/pwn.html"),
      Some("use the artifact tool"),
    )
    // Symlink inside artifacts/ pointing outside is still blocked (requested form).
    let outside = root + "/outside.txt"
    @fs.write_text(outside, "ok", create_mode=CreateOrTruncate)
    let inside_link = artifacts + "/escape.txt"
    @fs.symlink(target=outside, inside_link)
    assert_eq(guard_.deny_reason(inside_link), Some("use the artifact tool"))
    // Case-insensitive hosts (macOS / Windows) block case-variant spellings even before creation.
    if @async.platform is (MacOS | Windows) {
      assert_eq(
        lazy_guard.deny_reason(
          root + "/.openseek/sessions/s2/ARTIFACTS/pwn.html",
        ),
        Some("use the artifact tool"),
      )
      assert_eq(
        guard_.deny_reason(root + "/.openseek/sessions/s1/ArTiFaCtS/pwn.html"),
        Some("use the artifact tool"),
      )
    }
  })
}
