///|
test "the desktop review wire format preserves missing and empty file revisions" {
  let added : @protocol.GithubReviewFile = {
    path: "empty.mbt",
    original: None,
    modified: Some(""),
  }
  let deleted : @workspace.GithubReviewFile = {
    path: "empty.mbt",
    original: Some(""),
    modified: None,
  }
  assert_true(added.to_json() == { "path": "empty.mbt", "modified": "" })
  assert_true(deleted.to_json() == { "path": "empty.mbt", "original": "" })
  for file in [added, deleted] {
    let decoded : @protocol.GithubReviewFile = @json.from_json(file.to_json())
    assert_true(decoded == file)
  }
}

///|
test "desktop inline reviews preserve the pinned revision and GitHub diff side" {
  let action : @protocol.GithubReviewAction = Post(
    path="changed.mbt",
    side="LEFT",
    line=7,
    body="before",
    head="pinned",
  )
  assert_true(
    (@json.from_json(action.to_json()) : @workspace.GithubReviewAction)
    is Post(
      path="changed.mbt",
      side="LEFT",
      line=7,
      body="before",
      head="pinned",
    ),
  )
  let review : @workspace.GithubReview = {
    url: "https://github.com/o/r/pull/1",
    head: "pinned",
    base: "base",
    threads: [],
    commentable: [{ path: "changed.mbt", left_lines: [7], right_lines: [], }],
  }
  let decoded : @protocol.GithubReview = @json.from_json(review.to_json())
  assert_true(decoded == review)
  assert_true(decoded.can_comment("changed.mbt", true, 7))
  assert_false(decoded.can_comment("changed.mbt", false, 7))
}

///|
async test "invalid resource paths keep each Desktop operation's failure contract" {
  let cwd = "relative/workspace"
  let repository_url = "https://github.com/o/r"
  let current = @github.current_pull_request({
    session: "",
    cwd: Some(cwd),
    branch_hint: None,
  })
  assert_true(
    current == { pull_request: None, compare_url: None, branch: None, },
  )
  try @github.list({ cwd, kind: AllOpen, limit: 10, }) catch {
    @pathx.InvalidResourcePath => ()
    error => raise error
  } noraise {
    _ => fail("expected invalid workspace path")
  }
  assert_true(
    @github.checkout({
      cwd,
      repository_url,
      number: 1,
      changes: Ask,
      update: false,
    })
    is CheckoutFailure("path is not absolute", None),
  )
  assert_true(
    @github.review({ cwd, }) is ReviewLoadFailed("path is not absolute"),
  )
  assert_true(
    @github.review_file({ cwd, path: "file", base: "base", head: "head", })
    is ReviewFileFailed(
      "Could not load this file at the GitHub PR revision. path is not absolute",
    ),
  )
  assert_true(
    @github.mutate_review({
      cwd,
      url: "https://github.com/o/r/pull/1",
      action: Delete(comment="1"),
    })
    is ReviewMutationFailure("path is not absolute"),
  )
}
