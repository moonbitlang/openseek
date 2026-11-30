///|
pub using @workspace {
  canonical_pull_request_url,
  type PullRequestCheckSnapshot,
  type PullRequestChecks,
}

///|
/// Convert a Desktop resource path (for example /C:/workspace) to its native spelling.
fn native_cwd(
  resource_path : String,
) -> String raise @pathx.InvalidResourcePath {
  @pathx.Absolute::parse_resource_path(resource_path).to_string()
}

///|
pub async fn checkout(
  payload : @protocol.GithubCheckoutPayload,
) -> @protocol.GithubCheckoutReply {
  let request = to_workspace_github_checkout_payload(payload) catch {
    error => return CheckoutFailure(error.to_string(), None)
  }
  to_desktop_github_checkout_reply(@workspace.checkout(request))
}

///|
pub async fn checkout_status(
  payload : @protocol.GithubWorkspacePayload,
) -> @protocol.GithubCheckoutStatus {
  to_desktop_github_checkout_status(
    @workspace.checkout_status(native_cwd(payload.cwd)),
  )
}

///|
pub async fn pull_request(
  payload : @protocol.GithubPullRequestPayload,
) -> @protocol.GithubPullRequestDetail {
  to_desktop_github_pull_request_detail(
    @workspace.pull_request(to_workspace_github_pull_request_payload(payload)),
  )
}

///|
pub async fn current_pull_request(
  payload : @protocol.GitPullRequestPayload,
) -> @protocol.GitPullRequestReply {
  let cwd = if payload.cwd is Some(cwd) {
    native_cwd(cwd) catch {
      _ => return { pull_request: None, compare_url: None, branch: None, }
    }
  } else if @work_dir.session_cwd(payload.session) is Some(dir) {
    dir.to_string()
  } else {
    return { pull_request: None, compare_url: None, branch: None, }
  }
  to_desktop_git_pull_request_reply(
    @workspace.current_pull_request(cwd, branch_hint?=payload.branch_hint),
  )
}

///|
pub async fn list(
  payload : @protocol.GithubListPayload,
) -> @protocol.GithubListReply {
  to_desktop_github_list_reply(
    @workspace.list(to_workspace_github_list_payload(payload)),
  )
}

///|
pub async fn pull_request_summary(
  payload : @protocol.GithubPullRequestSummaryPayload,
) -> @protocol.GithubPullRequestSummaryReply {
  {
    pull_request: @workspace.pull_request_summary(
      @pathx.Path(".").resolve().to_string(),
      payload.url,
    ).map(to_desktop_git_pull_request),
  }
}

///|
pub async fn pull_request_summaries(
  payload : @protocol.GithubPullRequestSummariesPayload,
) -> @protocol.GithubPullRequestSummariesReply {
  let items = @workspace.pull_request_summaries(
    @pathx.Path(".").resolve().to_string(),
    payload.urls,
  )
  {
    pull_requests: Map::from_iter(
      items.iter().map(entry => (entry.0, to_desktop_git_pull_request(entry.1))),
    ),
  }
}

///|
pub async fn review_file(
  payload : @protocol.GithubReviewFilePayload,
) -> @protocol.GithubReviewFileReply {
  let request = to_workspace_github_review_file_payload(payload) catch {
    error =>
      return ReviewFileFailed(
        "Could not load this file at the GitHub PR revision. \{error}",
      )
  }
  to_desktop_github_review_file_reply(@workspace.review_file(request))
}

///|
pub async fn review(
  payload : @protocol.GithubWorkspacePayload,
) -> @protocol.GithubReviewReply {
  let cwd = native_cwd(payload.cwd) catch {
    error => return ReviewLoadFailed(error.to_string())
  }
  to_desktop_github_review_reply(@workspace.review(cwd))
}

///|
pub async fn mutate_review(
  payload : @protocol.GithubReviewMutationPayload,
) -> @protocol.GithubReviewMutationReply {
  let request = to_workspace_github_review_mutation_payload(payload) catch {
    error => return ReviewMutationFailure(error.to_string())
  }
  to_desktop_github_review_mutation_reply(@workspace.mutate_review(request))
}

///|
pub async fn pull_request_checks_batch(
  urls : Array[String],
) -> Map[String, PullRequestCheckSnapshot] {
  @workspace.pull_request_checks_batch(
    @pathx.Path(".").resolve().to_string(),
    urls,
  )
}
