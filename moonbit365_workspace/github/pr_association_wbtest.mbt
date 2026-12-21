///|
async test "the recorded PR base follows the checked out branch and surfaces corrupt records" {
  let dir = @fs.tmpdir(prefix="github-workspace-pr-base-")
  defer git_test_cleanup(dir)
  let repo = git_test_repo(dir)
  git_test_run(dir, ["init", "-q", "-b", "topic"])
  git_test_run(dir, [
    "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgSign=false",
    "commit", "--allow-empty", "-qm", "base",
  ])
  let base = git_run(repo, ["rev-parse", "HEAD"])
  assert_eq(recorded_pull_request_base(dir), None)
  save_pr_association(repo, branch="topic", {
    url: "https://github.com/o/r/pull/1",
    base,
  })
  assert_eq(recorded_pull_request_base(dir), Some(base))
  git_test_run(dir, ["switch", "--detach", base])
  assert_eq(recorded_pull_request_base(dir), None)
  git_test_run(dir, ["switch", "-c", "other"])
  assert_eq(recorded_pull_request_base(dir), None)
  git_test_run(dir, ["switch", "topic"])
  assert_eq(recorded_pull_request_base(dir), Some(base))
  git_test_run(dir, ["config", "--local", "branch.topic.openseek-pr", "{}"])
  try recorded_pull_request_base(dir) catch {
    GitFailed(_) => ()
    error => raise error
  } noraise {
    _ => fail("invalid PR metadata must raise")
  }
}
