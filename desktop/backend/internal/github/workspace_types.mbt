///|
fn to_workspace_github_checkout_changes(
  value : @protocol.GithubCheckoutChanges,
) -> @workspace.GithubCheckoutChanges {
  match value {
    Ask => Ask
    Stash => Stash
    Discard => Discard
    Carry => Carry
  }
}

///|
fn to_workspace_github_checkout_payload(
  value : @protocol.GithubCheckoutPayload,
) -> @workspace.GithubCheckoutPayload raise @pathx.InvalidResourcePath {
  {
    cwd: native_cwd(value.cwd),
    repository_url: value.repository_url,
    number: value.number,
    changes: to_workspace_github_checkout_changes(value.changes),
    update: value.update,
  }
}

///|
fn to_desktop_github_checkout_reply(
  value : @workspace.GithubCheckoutReply,
) -> @protocol.GithubCheckoutReply {
  match value {
    CheckoutSuccess(branch) => CheckoutSuccess(branch)
    CheckoutNeedsConfirmation => CheckoutNeedsConfirmation
    CheckoutFailure(message, details) => CheckoutFailure(message, details)
  }
}

///|
fn to_desktop_github_checkout_status(
  value : @workspace.GithubCheckoutStatus,
) -> @protocol.GithubCheckoutStatus {
  {
    branch: value.branch,
    pull_request_url: value.pull_request_url,
    has_open_pull_request: value.has_open_pull_request,
  }
}

///|
fn to_workspace_github_pull_request_payload(
  value : @protocol.GithubPullRequestPayload,
) -> @workspace.GithubPullRequestPayload raise @pathx.InvalidResourcePath {
  {
    cwd: native_cwd(value.cwd),
    repository_url: value.repository_url,
    number: value.number,
  }
}

///|
fn to_desktop_github_item(
  value : @workspace.GithubItem,
) -> @protocol.GithubItem {
  {
    number: value.number,
    title: value.title,
    url: value.url,
    author: value.author,
    avatar_url: value.avatar_url,
    draft: value.draft,
  }
}

///|
fn to_desktop_github_comment(
  value : @workspace.GithubComment,
) -> @protocol.GithubComment {
  {
    author: value.author,
    body_html: value.body_html,
    url: value.url,
    created_at: value.created_at,
  }
}

///|
fn to_desktop_github_check(
  value : @workspace.GithubCheck,
) -> @protocol.GithubCheck {
  {
    name: value.name,
    state: value.state,
    url: value.url,
    workflow: value.workflow,
  }
}

///|
fn to_desktop_github_reviewer(
  value : @workspace.GithubReviewer,
) -> @protocol.GithubReviewer {
  { name: value.name, state: value.state, }
}

///|
fn to_desktop_github_pull_request_detail(
  value : @workspace.GithubPullRequestDetail,
) -> @protocol.GithubPullRequestDetail {
  {
    item: to_desktop_github_item(value.item),
    state: value.state,
    mergeable: value.mergeable,
    body_html: value.body_html,
    base: value.base,
    head: value.head,
    additions: value.additions,
    deletions: value.deletions,
    changed_files: value.changed_files,
    comments: value.comments.map(to_desktop_github_comment),
    checks: value.checks.map(to_desktop_github_check),
    created_at: value.created_at,
    reviewers: value.reviewers.map(to_desktop_github_reviewer),
    assignees: value.assignees,
    labels: value.labels,
    milestone: value.milestone,
  }
}

///|
fn to_desktop_git_checks(value : @workspace.GitChecks) -> @protocol.GitChecks {
  { passed: value.passed, failed: value.failed, pending: value.pending, }
}

///|
fn to_desktop_git_pull_request(
  value : @workspace.GitPullRequest,
) -> @protocol.GitPullRequest {
  {
    number: value.number,
    title: value.title,
    state: value.state,
    draft: value.draft,
    url: value.url,
    base: value.base,
    additions: value.additions,
    deletions: value.deletions,
    changed_files: value.changed_files,
    checks: value.checks.map(to_desktop_git_checks),
  }
}

///|
fn to_desktop_git_pull_request_reply(
  value : @workspace.GitPullRequestReply,
) -> @protocol.GitPullRequestReply {
  {
    pull_request: value.pull_request.map(to_desktop_git_pull_request),
    compare_url: value.compare_url,
    branch: value.branch,
  }
}

///|
fn to_workspace_github_list_kind(
  value : @protocol.GithubListKind,
) -> @workspace.GithubListKind {
  match value {
    CreatedByMe => CreatedByMe
    AllOpen => AllOpen
    Issues => Issues
  }
}

///|
fn to_workspace_github_list_payload(
  value : @protocol.GithubListPayload,
) -> @workspace.GithubListPayload raise @pathx.InvalidResourcePath {
  {
    cwd: native_cwd(value.cwd),
    kind: to_workspace_github_list_kind(value.kind),
    limit: value.limit,
  }
}

///|
fn to_desktop_github_list_reply(
  value : @workspace.GithubListReply,
) -> @protocol.GithubListReply {
  {
    repository: value.repository,
    repository_url: value.repository_url,
    items: value.items.map(to_desktop_github_item),
    has_more: value.has_more,
    avatar_error: value.avatar_error,
  }
}

///|
fn to_workspace_github_review_file_payload(
  value : @protocol.GithubReviewFilePayload,
) -> @workspace.GithubReviewFilePayload raise @pathx.InvalidResourcePath {
  {
    cwd: native_cwd(value.cwd),
    path: value.path,
    base: value.base,
    head: value.head,
  }
}

///|
fn to_desktop_github_review_file(
  value : @workspace.GithubReviewFile,
) -> @protocol.GithubReviewFile {
  { path: value.path, original: value.original, modified: value.modified, }
}

///|
fn to_desktop_github_review_file_reply(
  value : @workspace.GithubReviewFileReply,
) -> @protocol.GithubReviewFileReply {
  match value {
    ReviewFileLoaded(file) =>
      ReviewFileLoaded(file.map(to_desktop_github_review_file))
    ReviewFileFailed(message) => ReviewFileFailed(message)
  }
}

///|
fn to_desktop_github_review_comment(
  value : @workspace.GithubReviewComment,
) -> @protocol.GithubReviewComment {
  {
    id: value.id,
    body_html: value.body_html,
    url: value.url,
    author: value.author,
    avatar_url: value.avatar_url,
    created_at: value.created_at,
    can_delete: value.can_delete,
  }
}

///|
fn to_desktop_github_review_thread(
  value : @workspace.GithubReviewThread,
) -> @protocol.GithubReviewThread {
  {
    id: value.id,
    path: value.path,
    side: value.side,
    line: value.line,
    original_line: value.original_line,
    resolved: value.resolved,
    outdated: value.outdated,
    can_reply: value.can_reply,
    can_resolve: value.can_resolve,
    can_unresolve: value.can_unresolve,
    comments: value.comments.map(to_desktop_github_review_comment),
  }
}

///|
fn to_desktop_github_commentable_file(
  value : @workspace.GithubCommentableFile,
) -> @protocol.GithubCommentableFile {
  {
    path: value.path,
    left_lines: value.left_lines,
    right_lines: value.right_lines,
  }
}

///|
fn to_desktop_github_review(
  value : @workspace.GithubReview,
) -> @protocol.GithubReview {
  {
    url: value.url,
    head: value.head,
    base: value.base,
    threads: value.threads.map(to_desktop_github_review_thread),
    commentable: value.commentable.map(to_desktop_github_commentable_file),
  }
}

///|
fn to_desktop_github_review_reply(
  value : @workspace.GithubReviewReply,
) -> @protocol.GithubReviewReply {
  match value {
    ReviewLoaded(review) => ReviewLoaded(review.map(to_desktop_github_review))
    ReviewLoadFailed(message) => ReviewLoadFailed(message)
  }
}

///|
fn to_workspace_github_review_action(
  value : @protocol.GithubReviewAction,
) -> @workspace.GithubReviewAction {
  match value {
    Post(path~, side~, line~, body~, head~) =>
      Post(path~, side~, line~, body~, head~)
    Reply(comment~, body~) => Reply(comment~, body~)
    Delete(comment~) => Delete(comment~)
    Resolve(thread~, resolved~) => Resolve(thread~, resolved~)
  }
}

///|
fn to_workspace_github_review_mutation_payload(
  value : @protocol.GithubReviewMutationPayload,
) -> @workspace.GithubReviewMutationPayload raise @pathx.InvalidResourcePath {
  {
    cwd: native_cwd(value.cwd),
    url: value.url,
    action: to_workspace_github_review_action(value.action),
  }
}

///|
fn to_desktop_github_review_mutation_reply(
  value : @workspace.GithubReviewMutationReply,
) -> @protocol.GithubReviewMutationReply {
  match value {
    ReviewMutationSuccess => ReviewMutationSuccess
    ReviewMutationFailure(message) => ReviewMutationFailure(message)
  }
}
