///|
test "Numstat sums lines and counts a binary file without any" {
  assert_eq(parse_numstat(""), {
    added: 0,
    removed: 0,
    files: 0,
    base: None,
    partial: false,
  })
  assert_eq(
    parse_numstat("12\t3\tsrc/a.mbt\n-\t-\tassets/logo.png\n0\t7\tsrc/b.mbt\n"),
    { added: 12, removed: 10, files: 3, base: None, partial: false, },
  )
}

///|
test "Numstat reads a respelled path field without parsing it" {
  // Rename detection and `--no-index` both rewrite the path field into a
  // `{old => new}` form; only the two counts are ever read.
  assert_eq(parse_numstat("3\t0\t/{dev/null => src/new.mbt}\r\n"), {
    added: 3,
    removed: 0,
    files: 1,
    base: None,
    partial: false,
  })
  // A line Git never emits still must not be counted as a changed file.
  assert_eq(parse_numstat("garbage\n"), {
    added: 0,
    removed: 0,
    files: 0,
    base: None,
    partial: false,
  })
}

///|
async test "Git recognizes only origin HEAD's branch as the default" {
  let dir = @fs.tmpdir(prefix="openseek-git-default-branch-")
  let repo = git_test_repo(dir)
  defer git_test_cleanup(dir)
  git_test_run(dir, ["init", "--quiet"])
  @fs.write_text("\{dir}/tracked.txt", "first\n", create_mode=CreateOrTruncate)
  git_test_run(dir, ["add", "tracked.txt"])
  git_test_commit(dir, "first")
  // A branch spelling alone proves nothing until the remote declares its
  // default. Once it does, only that exact name is suppressed from PR lookup.
  assert_false(is_default_branch(repo, branch="main"))
  git_test_run(dir, ["update-ref", "refs/remotes/origin/main", "HEAD"])
  git_test_run(dir, [
    "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main",
  ])
  assert_true(is_default_branch(repo, branch="main"))
  assert_false(is_default_branch(repo, branch="feature/from-main"))
}

///|
async test "branch reads the supplied workspace and counts staged and untracked lines" {
  let dir = @fs.tmpdir(prefix="github-workspace-branch-")
  defer git_test_cleanup(dir)
  git_test_run(dir, ["init", "-q", "-b", "topic"])
  @fs.write_text("\{dir}/staged", "one\n", create_mode=CreateOrTruncate)
  git_test_run(dir, ["add", "staged"])
  @fs.write_text(
    "\{dir}/untracked",
    "two\nthree\n",
    create_mode=CreateOrTruncate,
  )
  let snapshot = branch(dir)
  assert_eq(snapshot.branch, Some("topic"))
  assert_eq(
    snapshot.diffstat,
    Some({ added: 3, removed: 0, files: 2, base: None, partial: false, }),
  )
}
