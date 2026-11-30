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
  let cwd = native_cwd(payload.cwd) catch {
    error => return CheckoutFailure(error.to_string(), None)
  }
  @workspace.checkout({ ..payload, cwd, })
}

///|
pub async fn checkout_status(
  payload : @protocol.GithubWorkspacePayload,
) -> @protocol.GithubCheckoutStatus {
  @workspace.checkout_status(native_cwd(payload.cwd))
}

///|
pub async fn pull_request(
  payload : @protocol.GithubPullRequestPayload,
) -> @protocol.GithubPullRequestDetail {
  @workspace.pull_request({ ..payload, cwd: native_cwd(payload.cwd), })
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
  @workspace.current_pull_request(cwd, branch_hint?=payload.branch_hint)
}

///|
pub async fn list(
  payload : @protocol.GithubListPayload,
) -> @protocol.GithubListReply {
  @workspace.list({ ..payload, cwd: native_cwd(payload.cwd), })
}

///|
pub async fn pull_request_summary(
  payload : @protocol.GithubPullRequestSummaryPayload,
) -> @protocol.GithubPullRequestSummaryReply {
  {
    pull_request: @workspace.pull_request_summary(
      @pathx.Path(".").resolve().to_string(),
      payload.url,
    ),
  }
}

///|
pub async fn pull_request_summaries(
  payload : @protocol.GithubPullRequestSummariesPayload,
) -> @protocol.GithubPullRequestSummariesReply {
  {
    pull_requests: @workspace.pull_request_summaries(
      @pathx.Path(".").resolve().to_string(),
      payload.urls,
    ),
  }
}

///|
pub async fn review_file(
  payload : @protocol.GithubReviewFilePayload,
) -> @protocol.GithubReviewFileReply {
  let cwd = native_cwd(payload.cwd) catch {
    error =>
      return ReviewFileFailed(
        "Could not load this file at the GitHub PR revision. \{error}",
      )
  }
  @workspace.review_file({ ..payload, cwd, })
}

///|
pub async fn review(
  payload : @protocol.GithubWorkspacePayload,
) -> @protocol.GithubReviewReply {
  let cwd = native_cwd(payload.cwd) catch {
    error => return ReviewLoadFailed(error.to_string())
  }
  @workspace.review(cwd)
}

///|
pub async fn mutate_review(
  payload : @protocol.GithubReviewMutationPayload,
) -> @protocol.GithubReviewMutationReply {
  let cwd = native_cwd(payload.cwd) catch {
    error => return ReviewMutationFailure(error.to_string())
  }
  @workspace.mutate_review({ ..payload, cwd, })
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
