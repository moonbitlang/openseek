///|
#derive(Eq, Debug)
pub(all) struct GitBranchReply {
  branch : String?
  diffstat : GitDiffStat?
}

///|
#derive(Eq, Debug)
pub(all) struct GitChecks {
  passed : Int32
  failed : Int32
  pending : Int32
}

///|
#derive(Eq, Debug)
pub(all) struct GitDiffStat {
  added : Int32
  removed : Int32
  files : Int32
  base : String?
  partial : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct GitPullRequest {
  number : Int32
  title : String
  state : String
  draft : Bool
  url : String
  base : String
  additions : Int32
  deletions : Int32
  changed_files : Int32
  checks : GitChecks?
}

///|
#derive(Eq, Debug)
pub(all) struct GitPullRequestReply {
  pull_request : GitPullRequest?
  compare_url : String?
  branch : String?
}

///|
#derive(Eq, Debug)
pub(all) struct GithubCheck {
  name : String
  state : String
  url : String?
  workflow : String?
}

///|
#derive(Eq, Debug)
pub(all) enum GithubCheckoutChanges {
  Ask
  Stash
  Discard
  Carry
}

///|
#derive(Eq, Debug)
pub(all) struct GithubCheckoutPayload {
  cwd : String
  repository_url : String
  number : Int32
  changes : GithubCheckoutChanges
  update : Bool
}

///|
#derive(Eq, Debug)
pub(all) enum GithubCheckoutReply {
  CheckoutSuccess(String)
  CheckoutNeedsConfirmation
  CheckoutFailure(String, String?)
}

///|
#derive(Eq, Debug)
pub(all) struct GithubCheckoutStatus {
  branch : String?
  pull_request_url : String?
  has_open_pull_request : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct GithubComment {
  author : String?
  body_html : String
  url : String
  created_at : String
}

///|
#derive(Eq, Debug)
pub(all) struct GithubCommentableFile {
  path : String
  left_lines : Array[Int32]
  right_lines : Array[Int32]
}

///|
#derive(Eq, Debug)
pub(all) struct GithubItem {
  number : Int32
  title : String
  url : String
  author : String?
  avatar_url : String?
  draft : Bool
}

///|
#derive(Eq, Debug)
pub(all) enum GithubListKind {
  CreatedByMe
  AllOpen
  Issues
}

///|
#derive(Eq, Debug)
pub(all) struct GithubListPayload {
  cwd : String
  kind : GithubListKind
  limit : Int32
}

///|
#derive(Eq, Debug)
pub(all) struct GithubListReply {
  repository : String
  repository_url : String
  items : Array[GithubItem]
  has_more : Bool
  avatar_error : String?
}

///|
#derive(Eq, Debug)
pub(all) struct GithubPullRequestDetail {
  item : GithubItem
  state : String
  mergeable : String
  body_html : String
  base : String
  head : String
  additions : Int32
  deletions : Int32
  changed_files : Int32
  comments : Array[GithubComment]
  checks : Array[GithubCheck]
  created_at : String
  reviewers : Array[GithubReviewer]
  assignees : Array[String]
  labels : Array[String]
  milestone : String?
}

///|
#derive(Eq, Debug)
pub(all) struct GithubPullRequestPayload {
  cwd : String
  repository_url : String
  number : Int32
}

///|
#derive(Eq, Debug)
pub(all) struct GithubReview {
  url : String
  head : String
  base : String
  threads : Array[GithubReviewThread]
  commentable : Array[GithubCommentableFile]
}

///|
#derive(Eq, Debug)
pub(all) enum GithubReviewAction {
  Post(
    path~ : String,
    side~ : String,
    line~ : Int32,
    body~ : String,
    head~ : String,
  )
  Reply(comment~ : String, body~ : String)
  Delete(comment~ : String)
  Resolve(thread~ : String, resolved~ : Bool)
}

///|
#derive(Eq, Debug)
pub(all) struct GithubReviewComment {
  id : String
  body_html : String
  url : String
  author : String?
  avatar_url : String?
  created_at : String
  can_delete : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct GithubReviewFile {
  path : String
  original : String?
  modified : String?
}

///|
#derive(Eq, Debug)
pub(all) struct GithubReviewFilePayload {
  cwd : String
  path : String
  base : String
  head : String
}

///|
#derive(Eq, Debug)
pub(all) enum GithubReviewFileReply {
  ReviewFileLoaded(GithubReviewFile?)
  ReviewFileFailed(String)
}

///|
#derive(Eq, Debug)
pub(all) struct GithubReviewMutationPayload {
  cwd : String
  url : String
  action : GithubReviewAction
}

///|
#derive(Eq, Debug)
pub(all) enum GithubReviewMutationReply {
  ReviewMutationSuccess
  ReviewMutationFailure(String)
}

///|
#derive(Eq, Debug)
pub(all) enum GithubReviewReply {
  ReviewLoaded(GithubReview?)
  ReviewLoadFailed(String)
}

///|
#derive(Eq, Debug)
pub(all) struct GithubReviewThread {
  id : String
  path : String
  side : String
  line : Int32?
  original_line : Int32?
  resolved : Bool
  outdated : Bool
  can_reply : Bool
  can_resolve : Bool
  can_unresolve : Bool
  comments : Array[GithubReviewComment]
}

///|
#derive(Eq, Debug)
pub(all) struct GithubReviewer {
  name : String
  state : String
}
