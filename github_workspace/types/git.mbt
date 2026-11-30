///|
/// This branch's whole line delta, measured locally: from where it left the
/// remote's default branch all the way to the working tree, so committed and
/// uncommitted work count the same and untracked files are included. `base`
/// names the ref it was measured from, and is absent when the repository
/// offered none — then the count covers uncommitted work alone. `partial`
/// marks a count that stopped short of every untracked file, so the composer
/// can say the number is a floor rather than quietly under-reporting.
#derive(Debug, Eq)
pub(all) struct GitDiffStat {
  added : Int32
  removed : Int32
  files : Int32
  base : String?
  partial : Bool
}

///|
/// Reply to `git.branch`. `branch` is the checked-out branch (a detached
/// HEAD reads as its short hash); absent when the directory is not a git
/// repository or git is unavailable. `diffstat` summarizes the same working
/// tree the file panel lists.
///
/// `diffstat` is absent for the same reasons `branch` is (no repository, no
/// git), and additionally when the diff itself failed — the branch chip is
/// worth showing on its own. Older peers omit the field entirely, which
/// decodes to the same absence.
#derive(Debug, Eq)
pub(all) struct GitBranchReply {
  branch : String?
  diffstat : GitDiffStat?
}

///|
/// The CI rollup for a pull request's head commit, bucketed into the three
/// states a chip can show. Skipped, neutral, and cancelled checks count as
/// passed: they are finished and not something to act on.
#derive(Debug, Eq)
pub(all) struct GitChecks {
  passed : Int32
  failed : Int32
  pending : Int32
}

///|
/// One pull request as GitHub reports it. `state` is `open`, `merged`, or
/// `closed`; a draft is `open` with `draft` set, since drafts are open pull
/// requests that merely refuse to merge. `additions`/`deletions` are GitHub's
/// own totals against the pull request's base, which is why they can disagree
/// with anything measurable from a local checkout that has not fetched.
/// `checks` is absent when the head commit reports no checks at all.
/// `base` is the branch this pull request merges into — GitHub's own answer,
/// and the only source for it: a branch records nothing about where it came
/// from, and a base that is another feature branch (a stacked pull request)
/// is not something any local rule would guess.
#derive(Debug, Eq)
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
/// Reply to `git.pull_request`. `pull_request` and `compare_url` both absent
/// means the host could not answer at all — no repository, no GitHub remote,
/// or no usable `gh` — which the composer shows as no chip rather than an
/// error. `compare_url` alone is the ordinary "this branch has no pull request
/// yet" answer, and the composer offers it as a link to open one.
///
/// `branch` is the branch the host actually looked up, which is not
/// necessarily the one the client had in mind when it asked: the host reads
/// `HEAD` itself, and an agent can move the checkout in between. The client
/// labels the answer with this rather than with its own request, so a pull
/// request can never be shown against a branch it does not belong to.
#derive(Debug, Eq)
pub(all) struct GitPullRequestReply {
  pull_request : GitPullRequest?
  compare_url : String?
  branch : String?
}

///|
pub extend GitBranchReply with Debug::{to_repr}

///|
pub extend GitBranchReply with FromJson::{from_json}

///|
pub extend GitBranchReply with Eq::{equal, not_equal}

///|
pub extend GitBranchReply with ToJson::{to_json}

///|
pub extend GitChecks with Debug::{to_repr}

///|
pub extend GitChecks with FromJson::{from_json}

///|
pub extend GitChecks with Eq::{equal, not_equal}

///|
pub extend GitChecks with ToJson::{to_json}

///|
pub extend GitDiffStat with Debug::{to_repr}

///|
pub extend GitDiffStat with FromJson::{from_json}

///|
pub extend GitDiffStat with Eq::{equal, not_equal}

///|
pub extend GitDiffStat with ToJson::{to_json}

///|
pub extend GitPullRequest with Debug::{to_repr}

///|
pub extend GitPullRequest with FromJson::{from_json}

///|
pub extend GitPullRequest with Eq::{equal, not_equal}

///|
pub extend GitPullRequest with ToJson::{to_json}

///|
pub extend GitPullRequestReply with Debug::{to_repr}

///|
pub extend GitPullRequestReply with FromJson::{from_json}

///|
pub extend GitPullRequestReply with Eq::{equal, not_equal}

///|
pub extend GitPullRequestReply with ToJson::{to_json}

///|
pub impl FromJson for GitDiffStat with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "GitDiffStat")
  {
    added: @json.from_json(
      object.required_json("added"),
      path=path.add_key("added"),
    ),
    removed: @json.from_json(
      object.required_json("removed"),
      path=path.add_key("removed"),
    ),
    files: @json.from_json(
      object.required_json("files"),
      path=path.add_key("files"),
    ),
    base: match object.optional_json("base") {
      None => None
      Some(value) => Some(@json.from_json(value, path=path.add_key("base")))
    },
    partial: @json.from_json(
      object.required_json("partial"),
      path=path.add_key("partial"),
    ),
  }
}

///|
pub impl ToJson for GitDiffStat with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  fields["added"] = Json(self.added)
  fields["removed"] = Json(self.removed)
  fields["files"] = Json(self.files)
  if self.base is Some(value) {
    fields["base"] = Json(value)
  }
  fields["partial"] = Json(self.partial)
  Json(fields)
}

///|
pub impl FromJson for GitBranchReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "GitBranchReply")
  {
    branch: match object.optional_json("branch") {
      None => None
      Some(value) => Some(@json.from_json(value, path=path.add_key("branch")))
    },
    diffstat: match object.optional_json("diffstat") {
      None => None
      Some(value) => Some(@json.from_json(value, path=path.add_key("diffstat")))
    },
  }
}

///|
pub impl ToJson for GitBranchReply with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  if self.branch is Some(value) {
    fields["branch"] = Json(value)
  }
  if self.diffstat is Some(value) {
    fields["diffstat"] = value.to_json()
  }
  Json(fields)
}

///|
pub impl FromJson for GitChecks with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "GitChecks")
  {
    passed: @json.from_json(
      object.required_json("passed"),
      path=path.add_key("passed"),
    ),
    failed: @json.from_json(
      object.required_json("failed"),
      path=path.add_key("failed"),
    ),
    pending: @json.from_json(
      object.required_json("pending"),
      path=path.add_key("pending"),
    ),
  }
}

///|
pub impl ToJson for GitChecks with fn to_json(self) {
  {
    "passed": Json(self.passed),
    "failed": Json(self.failed),
    "pending": Json(self.pending),
  }
}

///|
pub impl FromJson for GitPullRequest with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "GitPullRequest")
  {
    number: @json.from_json(
      object.required_json("number"),
      path=path.add_key("number"),
    ),
    title: @json.from_json(
      object.required_json("title"),
      path=path.add_key("title"),
    ),
    state: @json.from_json(
      object.required_json("state"),
      path=path.add_key("state"),
    ),
    draft: @json.from_json(
      object.required_json("draft"),
      path=path.add_key("draft"),
    ),
    url: @json.from_json(object.required_json("url"), path=path.add_key("url")),
    base: @json.from_json(
      object.required_json("base"),
      path=path.add_key("base"),
    ),
    additions: @json.from_json(
      object.required_json("additions"),
      path=path.add_key("additions"),
    ),
    deletions: @json.from_json(
      object.required_json("deletions"),
      path=path.add_key("deletions"),
    ),
    changed_files: @json.from_json(
      object.required_json("changed_files"),
      path=path.add_key("changed_files"),
    ),
    checks: match object.optional_json("checks") {
      None => None
      Some(value) => Some(@json.from_json(value, path=path.add_key("checks")))
    },
  }
}

///|
pub impl ToJson for GitPullRequest with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  fields["number"] = Json(self.number)
  fields["title"] = Json(self.title)
  fields["state"] = Json(self.state)
  fields["draft"] = Json(self.draft)
  fields["url"] = Json(self.url)
  fields["base"] = Json(self.base)
  fields["additions"] = Json(self.additions)
  fields["deletions"] = Json(self.deletions)
  fields["changed_files"] = Json(self.changed_files)
  if self.checks is Some(value) {
    fields["checks"] = value.to_json()
  }
  Json(fields)
}

///|
pub impl FromJson for GitPullRequestReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "GitPullRequestReply")
  {
    pull_request: match object.optional_json("pull_request") {
      None => None
      Some(value) =>
        Some(@json.from_json(value, path=path.add_key("pull_request")))
    },
    compare_url: match object.optional_json("compare_url") {
      None => None
      Some(value) =>
        Some(@json.from_json(value, path=path.add_key("compare_url")))
    },
    branch: match object.optional_json("branch") {
      None => None
      Some(value) => Some(@json.from_json(value, path=path.add_key("branch")))
    },
  }
}

///|
pub impl ToJson for GitPullRequestReply with fn to_json(self) {
  let fields : Map[String, Json] = Map([])
  if self.pull_request is Some(value) {
    fields["pull_request"] = value.to_json()
  }
  if self.compare_url is Some(value) {
    fields["compare_url"] = Json(value)
  }
  if self.branch is Some(value) {
    fields["branch"] = Json(value)
  }
  Json(fields)
}
