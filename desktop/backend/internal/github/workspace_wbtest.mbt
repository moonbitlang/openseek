///|
test "the desktop review wire format preserves missing and empty file revisions" {
  let added = to_desktop_github_review_file({
    path: "empty.mbt",
    original: None,
    modified: Some(""),
  })
  let deleted = to_desktop_github_review_file({
    path: "empty.mbt",
    original: Some(""),
    modified: None,
  })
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
    to_workspace_github_review_action(action)
    is Post(
      path="changed.mbt",
      side="LEFT",
      line=7,
      body="before",
      head="pinned",
    ),
  )
  let review = to_desktop_github_review({
    url: "https://github.com/o/r/pull/1",
    head: "pinned",
    base: "base",
    threads: [],
    commentable: [{ path: "changed.mbt", left_lines: [7], right_lines: [], }],
  })
  let decoded : @protocol.GithubReview = @json.from_json(review.to_json())
  assert_true(decoded == review)
  assert_true(decoded.can_comment("changed.mbt", true, 7))
  assert_false(decoded.can_comment("changed.mbt", false, 7))
}
