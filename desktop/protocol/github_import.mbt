///|
/// The target host owns both GitHub authentication and the checkout.
#derive(Debug, Eq)
pub(all) enum GithubImportRequest {
  Repositories(Int32)
  Branches(String, Int32)
  Reopen(String)
  Import(String, String)
}

///|
pub impl ToJson for GithubImportRequest with fn to_json(self) {
  match self {
    Repositories(page) => { "op": "repositories", "page": Json(page) }
    Branches(repo, page) =>
      { "op": "branches", "repo": Json(repo), "page": Json(page) }
    Reopen(repo) => { "op": "reopen", "repo": Json(repo) }
    Import(repo, branch) =>
      { "op": "import", "repo": Json(repo), "branch": Json(branch) }
  }
}

///|
pub impl FromJson for GithubImportRequest with fn from_json(json, path) {
  match json {
    { "op": "repositories", "page": page, .. } =>
      Repositories(@json.from_json(page))
    { "op": "branches", "repo": String(repo), "page": page, .. } =>
      Branches(repo, @json.from_json(page))
    { "op": "reopen", "repo": String(repo), .. } => Reopen(repo)
    { "op": "import", "repo": String(repo), "branch": String(branch), .. } =>
      Import(repo, branch)
    _ => raise JsonDecodeError((path, "expected a GitHub project request"))
  }
}

///|
/// An existing checkout can be detached from the project list. Looking it
/// up is read-only. Only Reopen registers it again.
pub(all) enum GithubImportReply {
  Repositories(@types.RepositoryPage)
  Branches(@types.BranchPage)
  Project(@workspace.Project)
  Detached
  CliUnavailable
  CliFailed
  Failed(Int32, String?)
}

///|
pub impl ToJson for GithubImportReply with fn to_json(self) {
  match self {
    Repositories(page) =>
      { "kind": "repositories", "data": ToJson::to_json(page) }
    Branches(page) => { "kind": "branches", "data": ToJson::to_json(page) }
    Project(project) =>
      {
        "kind": "project",
        "id": Json(project.id.0),
        "name": Json(project.name),
      }
    Detached => { "kind": "detached" }
    CliUnavailable => { "kind": "cli_unavailable" }
    CliFailed => { "kind": "cli_failed" }
    Failed(status, Some(url)) =>
      { "kind": "failed", "status": Json(status), "sso_url": Json(url) }
    Failed(status, None) => { "kind": "failed", "status": Json(status) }
  }
}

///|
pub impl FromJson for GithubImportReply with fn from_json(json, path) {
  match json {
    { "kind": "repositories", "data": page, .. } =>
      Repositories(@json.from_json(page))
    { "kind": "branches", "data": page, .. } => Branches(@json.from_json(page))
    { "kind": "project", "id": String(id), "name": String(name), .. } if !id.is_empty() =>
      Project({ id: ProjectId(id), name, })
    { "kind": "detached", .. } => Detached
    { "kind": "cli_unavailable", .. } => CliUnavailable
    { "kind": "cli_failed", .. } => CliFailed
    { "kind": "failed", "status": value, .. } => {
      let status : Int32 = @json.from_json(value)
      guard status >= 400 && status < 600 && json is Object(fields) else {
        raise JsonDecodeError((path, "expected a GitHub error status"))
      }
      Failed(status, JsonObject::of(fields, path).optional_string("sso_url"))
    }
    _ => raise JsonDecodeError((path, "expected a GitHub project response"))
  }
}
