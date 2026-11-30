// The pull request a local branch was checked out from. The checkout records
// it in the branch's local Git config so Review keeps the PR's merge base
// across restarts and branch renames.

///|
priv struct PullRequestAssociation {
  url : String
  base : String
}

///|
fn PullRequestAssociation::PullRequestAssociation(
  url~ : String,
  base~ : String,
) -> PullRequestAssociation {
  { url, base, }
}

///|
/// Record `association` on `branch` once its merge base is in HEAD's history.
async fn save_pr_association(
  dir : @path.Path,
  branch~ : String,
  association : PullRequestAssociation,
) -> Unit {
  let _ = git_output(dir, [
    "merge-base",
    "--is-ancestor",
    association.base,
    "HEAD",
  ])
  let metadata : Json = { "url": association.url, "base": association.base }
  let _ = git_output(dir, [
    "config",
    "--local",
    "branch.\{branch}.openseek-pr",
    metadata.stringify(),
  ])
}

///|
/// Read the PR merge base recorded for the checked-out branch using local Git.
/// A detached HEAD, a branch without a record, or a base outside HEAD's
/// history returns None. Invalid records and Git failures raise.
pub async fn recorded_pull_request_base(cwd : String) -> String? {
  pr_association(workspace_path(cwd)).map(pr => pr.base)
}

///|
async fn pr_association(dir : @path.Path) -> PullRequestAssociation? {
  guard current_branch(dir) is Some(branch) else { return None }
  let (code, stdout) = git_output_with_status(dir, [
    "config",
    "--local",
    "--get",
    "branch.\{branch}.openseek-pr",
  ])
  if code == 1 {
    return None
  }
  let raw = @json.parse(stdout)
  guard raw is { "url": String(url), "base": String(base), .. } &&
    url.has_prefix("https://") &&
    valid_commit_identity(base) else {
    raise GitFailed("The current branch has invalid pull request metadata.")
  }
  let (code, _) = git_output_with_status(dir, [
    "merge-base", "--is-ancestor", base, "HEAD",
  ])
  if code == 1 {
    return None
  }
  guard current_branch(dir) == Some(branch) else {
    raise Stale(
      "The branch changed while reading its pull request. Refresh GitHub to retry.",
    )
  }
  Some({ url, base, })
}

///|
async fn current_branch(dir : @path.Path) -> String? {
  let (code, stdout) = git_output_with_status(dir, [
    "symbolic-ref", "--quiet", "--short", "HEAD",
  ])
  if code == 1 {
    return None
  }
  let branch = single_line(stdout)
  guard !branch.is_empty() else {
    raise GitFailed("Git returned an empty branch name.")
  }
  Some(branch)
}
