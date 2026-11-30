///|
priv struct GithubReviewIdentity {
  host : String
  owner : String
  repo : String
  number : Int32
}

///|
fn github_review_identity(url : String) -> GithubReviewIdentity raise {
  let parts = url.split("/").map(part => part.to_owned()).collect()
  guard parts is ["https:", "", host, owner, repo, "pull", number] &&
    !host.is_empty() &&
    !owner.is_empty() &&
    !repo.is_empty() else {
    raise InvalidRequest("Select a GitHub pull request.")
  }
  let number = @string.parse_int(number)
  guard number > 0 else { raise InvalidRequest("Invalid pull request number.") }
  { host, owner, repo, number, }
}

///|
const GithubReviewCommentFields : String = "fullDatabaseId bodyHTML url author{login avatarUrl} createdAt viewerCanDelete"

///|
const GithubReviewThreadFields : String = "id path side:diffSide line original_line:originalLine resolved:isResolved outdated:isOutdated can_reply:viewerCanReply can_resolve:viewerCanResolve can_unresolve:viewerCanUnresolve"

///|
fn github_review_comment(raw : Json) -> GithubReviewComment raise {
  guard raw
    is {
      "fullDatabaseId": database_id,
      "bodyHTML": String(body_html),
      "url": String(url),
      "author": author,
      "createdAt": String(created_at),
      "viewerCanDelete": can_delete,
      ..
    } else {
    raise InvalidResponse("GitHub returned an invalid review comment.")
  }
  // GitHub comment IDs exceed a 32-bit MoonBit Int. Keep the decimal identity
  // intact across JS, native and the REST path, including BigInt's string form.
  let id = match database_id {
    String(id) if github_review_valid_id(id) => id
    Number(n, ..) if n > 0.0 && n <= 9007199254740991.0 && n.floor() == n =>
      n.to_int64().to_string()
    _ => raise InvalidResponse("GitHub returned an invalid review comment ID.")
  }
  let (author, avatar_url) = match author {
    Null => (None, None)
    { "login": String(login), "avatarUrl": String(avatar), .. } =>
      (Some(login), Some(avatar))
    _ => raise InvalidResponse("GitHub returned an invalid review author.")
  }
  {
    id,
    body_html,
    url,
    author,
    avatar_url,
    created_at,
    can_delete: @json.from_json(can_delete),
  }
}

///|
/// A null cursor is the sole end marker; malformed or repeated pagination is
/// an error, never a successful truncated discussion.
fn github_review_page(raw : Json) -> (Array[Json], String?) raise {
  guard raw
    is {
      "nodes": Array(nodes),
      "pageInfo": { "hasNextPage": more, "endCursor": cursor, .. },
      ..
    } else {
    raise InvalidResponse("GitHub returned invalid review pagination.")
  }
  match more {
    False => (nodes, None)
    True =>
      match cursor {
        String(cursor) if !cursor.is_empty() => (nodes, Some(cursor))
        _ => raise InvalidResponse("GitHub omitted the next review cursor.")
      }
    _ => raise InvalidResponse("GitHub returned invalid review pagination.")
  }
}

///|
async fn github_review_graphql(
  gh : @path.Path,
  dir : @path.Path,
  identity : GithubReviewIdentity,
  query : String,
  fields : Array[String],
) -> Json {
  let args = [
    "api",
    "graphql",
    "--hostname",
    identity.host,
    "-f",
    "query=\{query}",
  ]
  args.append(fields)
  let raw = github_panel_json(gh, dir, args)
  github_graphql_data(raw)
}

///|
fn github_graphql_data(raw : Json) -> Json raise {
  if raw is { "errors": Array(errors), .. } && !errors.is_empty() {
    raise Unavailable("GitHub request failed: \{Json(errors).stringify()}")
  }
  guard raw is { "data": data, .. } else {
    raise InvalidResponse("GitHub omitted the GraphQL response.")
  }
  data
}

///|
async fn github_review_threads_page(
  gh : @path.Path,
  dir : @path.Path,
  identity : GithubReviewIdentity,
  cursor : String?,
) -> Json {
  let query = "query($owner:String!,$repo:String!,$number:Int!,$after:String){repository(owner:$owner,name:$repo){pullRequest(number:$number){url head:headRefOid base:baseRefOid reviewThreads(first:50,after:$after){nodes{\{GithubReviewThreadFields} comments(first:100){nodes{\{GithubReviewCommentFields}} pageInfo{hasNextPage endCursor}}} pageInfo{hasNextPage endCursor}}}}}"
  let fields = [
    "-f",
    "owner=\{identity.owner}",
    "-f",
    "repo=\{identity.repo}",
    "-F",
    "number=\{identity.number}",
  ]
  if cursor is Some(cursor) {
    fields.append(["-f", "after=\{cursor}"])
  }
  let data = github_review_graphql(gh, dir, identity, query, fields)
  guard data is { "repository": { "pullRequest": pr, .. }, .. } else {
    raise Unavailable("The pull request is unavailable to your GitHub account.")
  }
  pr
}

///|
async fn github_review_thread(
  gh : @path.Path,
  dir : @path.Path,
  identity : GithubReviewIdentity,
  raw : Json,
) -> GithubReviewThread {
  guard raw is Object(fields) &&
    fields.get("id") is Some(String(id)) &&
    fields.get("comments") is Some(page) else {
    raise InvalidResponse("GitHub returned an invalid review thread.")
  }
  let (nodes, first_cursor) = github_review_page(page)
  let comments = nodes.map(github_review_comment)
  let mut cursor = first_cursor
  let seen : Array[String] = []
  while cursor is Some(after) {
    guard !seen.contains(after) else {
      raise Stale("GitHub repeated a comment page. Refresh to retry.")
    }
    seen.push(after)
    let query = "query($id:ID!,$after:String!){node(id:$id){... on PullRequestReviewThread{comments(first:100,after:$after){nodes{\{GithubReviewCommentFields}} pageInfo{hasNextPage endCursor}}}}}"
    let data = github_review_graphql(gh, dir, identity, query, [
      "-f",
      "id=\{id}",
      "-f",
      "after=\{after}",
    ])
    guard data is { "node": { "comments": page, .. }, .. } else {
      raise Stale("The review thread changed. Refresh to retry.")
    }
    let (nodes, next) = github_review_page(page)
    comments.append(nodes.map(github_review_comment))
    cursor = next
  }
  let thread = decode_review_thread(raw, comments)
  guard thread.side == "LEFT" || thread.side == "RIGHT" else {
    raise InvalidResponse("GitHub returned an unknown diff side.")
  }
  thread
}

///|
async fn github_review_file(
  dir : @path.Path,
  path : String,
  base : String,
  head : String,
) -> GithubReviewFile? {
  // Both revisions are immutable. File navigation only needs local Git, not
  // another round-trip through every PR file and every review thread.
  let changes = git_output(dir, [
    "diff", "--name-status", "-z", "--no-ext-diff", "--find-renames", base, head,
    "--",
  ])
  for change in parse_diff_name_status_z(changes) {
    guard change.path == path else { continue }
    let old_path = change.original_path.unwrap_or(path)
    let original = if change.status == "A" {
      None
    } else {
      Some(git_output(dir, ["show", "\{base}:\{old_path}"]))
    }
    let modified = if change.status == "D" {
      None
    } else {
      Some(git_output(dir, ["show", "\{head}:\{path}"]))
    }
    for content in [original, modified] {
      if content is Some(text) && text.contains("\u{0}") {
        raise InvalidRequest(
          "Inline comments are unavailable for binary files.",
        )
      }
    }
    return Some({ path, original, modified, })
  }
  None
}

///|
pub async fn review_file(
  payload : GithubReviewFilePayload,
) -> GithubReviewFileReply {
  try {
    let dir = workspace_path(payload.cwd)
    guard valid_commit_identity(payload.base) &&
      valid_commit_identity(payload.head) else {
      raise InvalidRequest("Select a checkout and a valid PR revision.")
    }
    ReviewFileLoaded(
      github_review_file(dir, payload.path, payload.base, payload.head),
    )
  } catch {
    error =>
      ReviewFileFailed(
        "Could not load this file at the GitHub PR revision. \{error}",
      )
  }
}

///|
async fn github_review_load(cwd : String) -> GithubReview? {
  let dir = workspace_path(cwd)
  let current = checkout_status(cwd)
  guard current.has_open_pull_request && current.pull_request_url is Some(url) else {
    return None
  }
  let identity = github_review_identity(url)
  guard resolve_gh() is Some(gh) else {
    raise Unavailable(
      "Install GitHub CLI and run gh auth login to load comments.",
    )
  }
  let first = github_review_threads_page(gh, dir, identity, None)
  guard first
    is {
      "url": String(url),
      "head": String(head),
      "base": String(base),
      "reviewThreads": page,
      ..
    } &&
    valid_commit_identity(head) &&
    valid_commit_identity(base) else {
    raise InvalidResponse("GitHub returned an invalid pull request revision.")
  }
  let merge_base = github_pull_request_merge_base(
    gh,
    dir,
    identity.host,
    identity.owner,
    identity.repo,
    base,
    head,
  )
  let (nodes, first_cursor) = github_review_page(page)
  let threads = [
    for raw in nodes => github_review_thread(gh, dir, identity, raw)
  ]
  let mut cursor = first_cursor
  let seen : Array[String] = []
  while cursor is Some(after) {
    guard !seen.contains(after) else {
      raise Stale("GitHub repeated a thread page. Refresh to retry.")
    }
    seen.push(after)
    let pr = github_review_threads_page(gh, dir, identity, cursor)
    guard pr is { "head": String(next_head), "reviewThreads": page, .. } &&
      next_head == head else {
      raise Stale(
        "The pull request changed while loading comments. Refresh to retry.",
      )
    }
    let (nodes, next) = github_review_page(page)
    for raw in nodes {
      threads.push(github_review_thread(gh, dir, identity, raw))
    }
    cursor = next
  }
  let commentable = github_review_commentable_files(
    github_panel_json(gh, dir, [
      "api",
      "--hostname",
      identity.host,
      "--paginate",
      "--slurp",
      "repos/\{identity.owner}/\{identity.repo}/pulls/\{identity.number}/files?per_page=100",
    ]),
  )
  let latest = github_panel_json(gh, dir, [
    "api",
    "--hostname",
    identity.host,
    "repos/\{identity.owner}/\{identity.repo}/pulls/\{identity.number}",
  ])
  guard latest
    is {
      "state": String("open"),
      "head": { "sha": String(latest_head), .. },
      "base": { "sha": String(latest_base), .. },
      ..
    } &&
    latest_head == head &&
    latest_base == base else {
    raise Stale(
      "The pull request changed while loading comments. Refresh to retry.",
    )
  }
  guard current_branch(dir) == current.branch else {
    raise Stale(
      "The checkout changed while loading comments. Refresh to retry.",
    )
  }
  Some({ url, head, base: merge_base, threads, commentable, })
}

///|
pub async fn review(cwd : String) -> GithubReviewReply {
  try {
    match @async.with_timeout_opt(45000, () => github_review_load(cwd)) {
      Some(review) => ReviewLoaded(review)
      None =>
        ReviewLoadFailed(
          "Loading GitHub comments timed out. Check your connection and refresh.",
        )
    }
  } catch {
    error => ReviewLoadFailed("\{error}")
  }
}

///|
fn github_review_mutation_args(
  identity : GithubReviewIdentity,
  action : GithubReviewAction,
) -> Array[String] raise {
  let root = "repos/\{identity.owner}/\{identity.repo}/pulls"
  let args = ["api", "--hostname", identity.host]
  match action {
    Post(path~, side~, line~, body~, head~) => {
      guard (side == "LEFT" || side == "RIGHT") &&
        line > 0 &&
        !path.is_empty() &&
        valid_commit_identity(head) &&
        !body.trim().is_empty() else {
        raise InvalidRequest("Choose a valid PR line and enter a comment.")
      }
      args.append([
        "--method",
        "POST",
        "\{root}/\{identity.number}/comments",
        "-f",
        "path=\{path}",
        "-f",
        "side=\{side}",
        "-F",
        "line=\{line}",
        "-f",
        "body=\{body}",
        "-f",
        "commit_id=\{head}",
      ])
    }
    Reply(comment~, body~) => {
      guard github_review_valid_id(comment) && !body.trim().is_empty() else {
        raise InvalidRequest("Enter a reply to an existing comment.")
      }
      args.append([
        "--method",
        "POST",
        "\{root}/\{identity.number}/comments/\{comment}/replies",
        "-f",
        "body=\{body}",
      ])
    }
    Delete(comment~) => {
      guard github_review_valid_id(comment) else {
        raise InvalidRequest("Invalid GitHub comment ID.")
      }
      args.append(["--method", "DELETE", "\{root}/comments/\{comment}"])
    }
    Resolve(thread~, resolved~) => {
      guard !thread.is_empty() else {
        raise InvalidRequest("Invalid GitHub thread ID.")
      }
      let mutation = if resolved {
        "resolveReviewThread"
      } else {
        "unresolveReviewThread"
      }
      args.append([
        "graphql",
        "-f",
        "query=mutation($id:ID!){\{mutation}(input:{threadId:$id}){thread{id isResolved}}}",
        "-f",
        "id=\{thread}",
      ])
    }
  }
  args
}

///|
fn github_review_valid_id(id : String) -> Bool {
  !id.is_empty() && id.all(c => c is ('0'..<='9')) && id.any(c => c != '0')
}

///|
pub async fn mutate_review(
  payload : GithubReviewMutationPayload,
) -> GithubReviewMutationReply {
  try {
    let result = @async.with_timeout_opt(30000, () => {
      let identity = github_review_identity(payload.url)
      let dir = workspace_path(payload.cwd)
      guard resolve_gh() is Some(gh) else {
        raise Unavailable("Install GitHub CLI and run gh auth login.")
      }
      if payload.action is Post(head~, ..) {
        let latest = github_panel_json(gh, dir, [
          "api",
          "--hostname",
          identity.host,
          "repos/\{identity.owner}/\{identity.repo}/pulls/\{identity.number}",
        ])
        guard latest is { "head": { "sha": String(current), .. }, .. } &&
          current == head else {
          raise Stale(
            "The pull request changed. Refresh comments before sending; your draft is kept locally.",
          )
        }
      }
      let output = github_command(
        gh,
        dir,
        github_review_mutation_args(identity, payload.action),
      )
      if payload.action is Resolve(thread~, resolved~) {
        let response = @json.parse(output)
        if response is { "errors": Array(errors), .. } && !errors.is_empty() {
          raise Unavailable(
            "GitHub could not update the conversation: \{Json(errors).stringify()}",
          )
        }
        let field = if resolved {
          "resolveReviewThread"
        } else {
          "unresolveReviewThread"
        }
        guard response is { "data": Object(data), .. } &&
          data.get(field)
          is Some(
            { "thread": { "id": String(id), "isResolved": confirmed, .. }, .. },
          ) &&
          id == thread &&
          confirmed == Json(resolved) else {
          raise Stale(
            "GitHub did not confirm the conversation update. Refresh before retrying.",
          )
        }
      }
    })
    match result {
      Some(_) => ReviewMutationSuccess
      None =>
        ReviewMutationFailure(
          "GitHub did not confirm the operation before timeout. Refresh comments to check whether it succeeded before retrying. Your draft is kept locally.",
        )
    }
  } catch {
    error => ReviewMutationFailure("\{error}")
  }
}

///|
fn decode_review_thread(
  raw : Json,
  comments : Array[GithubReviewComment],
) -> GithubReviewThread raise {
  guard raw
    is {
      "id": String(id),
      "path": String(path),
      "side": String(side),
      "resolved": resolved,
      "outdated": outdated,
      "can_reply": can_reply,
      "can_resolve": can_resolve,
      "can_unresolve": can_unresolve,
      ..
    } else {
    raise InvalidResponse("GitHub returned an invalid review thread.")
  }
  {
    id,
    path,
    side,
    line: optional_review_line(raw, "line"),
    original_line: optional_review_line(raw, "original_line"),
    resolved: @json.from_json(resolved),
    outdated: @json.from_json(outdated),
    can_reply: @json.from_json(can_reply),
    can_resolve: @json.from_json(can_resolve),
    can_unresolve: @json.from_json(can_unresolve),
    comments,
  }
}

///|
fn optional_review_line(raw : Json, key : String) -> Int32? raise {
  match raw {
    Object(fields) =>
      match fields.get(key) {
        None | Some(Null) => None
        Some(value) => Some(@json.from_json(value))
      }
    _ => None
  }
}

///|
priv struct RevisionChange {
  status : String
  path : String
  original_path : String?
}

///|
/// Parse `git diff --name-status -z`. NUL mode emits the status as its own
/// field, followed by one path for ordinary changes or source + destination
/// for renames and copies. Task comparisons are one logical working-tree
/// column; unlike porcelain status, they intentionally do not claim anything
/// about what is currently staged.
fn parse_diff_name_status_z(output : String) -> Array[RevisionChange] {
  if !output.is_empty() && !output.has_suffix("\u{0}") {
    return []
  }
  let fields = output.split("\u{0}").map(field => field.to_owned()).collect()
  let changes : Array[RevisionChange] = []
  let mut index = 0
  while index < fields.length() {
    let status = fields[index]
    index += 1
    if status.is_empty() {
      continue
    }
    let code = status.exact_view(end=1).to_owned()
    let has_source = code == "R" || code == "C"
    let field_count = if has_source { 2 } else { 1 }
    if index + field_count > fields.length() {
      break
    }
    let original_path = if has_source { Some(fields[index]) } else { None }
    let path_offset = if has_source { 1 } else { 0 }
    let path = fields[index + path_offset]
    index += field_count
    if path.is_empty() || original_path is Some("") {
      break
    }
    changes.push({ path, original_path, status: code, })
  }
  changes
}
