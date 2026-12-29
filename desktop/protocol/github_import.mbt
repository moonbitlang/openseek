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
/// The GitHub application supplies the organization access link.
pub(all) struct GithubRepositoryPage {
  connected : Bool
  // Local and SSH identify the exact device grant. Cloud supplies its own connector list.
  connector_id : String?
  repos : Array[@types.Repository]
  has_more : Bool
  authorize_url : String?
  login : String?
  partial : Bool
  sso_url : String?
}

///|
pub impl FromJson for GithubRepositoryPage with fn from_json(json, path) {
  let page = JsonObject::decode(json, path, "GitHub repositories")
  {
    connected: page.required_bool("connected"),
    connector_id: page.optional_string("connector_id"),
    repos: page.required_array_of("repos"),
    has_more: page.required_bool("has_more"),
    authorize_url: page.optional_string("authorize_url"),
    login: page.optional_string("login"),
    partial: page.optional_bool("partial").unwrap_or(false),
    sso_url: page.optional_string("sso_url"),
  }
}

///|
pub impl ToJson for GithubRepositoryPage with fn to_json(self) {
  let fields : Map[String, Json] = {
    "connected": Json(self.connected),
    "repos": ToJson::to_json(self.repos),
    "has_more": Json(self.has_more),
    "partial": Json(self.partial),
  }
  if self.connector_id is Some(id) {
    fields["connector_id"] = Json(id)
  }
  if self.authorize_url is Some(url) {
    fields["authorize_url"] = Json(url)
  }
  if self.login is Some(login) {
    fields["login"] = Json(login)
  }
  if self.sso_url is Some(url) {
    fields["sso_url"] = Json(url)
  }
  Json::object(fields)
}

///|
/// An existing checkout can be detached from the project list. Looking it
/// up is read-only. Only Reopen registers it again.
pub(all) enum GithubImportReply {
  Repositories(GithubRepositoryPage)
  Branches(@types.BranchPage)
  Project(@workspace.Project)
  Detached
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
