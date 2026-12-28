///|
/// The target host owns both GitHub authentication and the checkout.
#derive(Debug, Eq)
pub(all) enum GithubImportRequest {
  Repositories(Int32)
  Branches(String, Int32)
  Import(String, String)
}

///|
pub impl ToJson for GithubImportRequest with fn to_json(self) {
  match self {
    Repositories(page) => { "op": "repositories", "page": Json(page) }
    Branches(repo, page) =>
      { "op": "branches", "repo": Json(repo), "page": Json(page) }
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
    { "op": "import", "repo": String(repo), "branch": String(branch), .. } =>
      Import(repo, branch)
    _ => raise JsonDecodeError((path, "expected a GitHub project request"))
  }
}

///|
/// Carry the repository helper's status and payload over the host bridge.
pub(all) struct GithubImportReply {
  status : Int32
  data : Json
}

///|
pub impl ToJson for GithubImportReply with fn to_json(self) {
  { "status": Json(self.status), "data": self.data }
}

///|
pub impl FromJson for GithubImportReply with fn from_json(json, path) {
  guard json is { "status": status, "data": data, .. } else {
    raise JsonDecodeError((path, "expected a GitHub project response"))
  }
  { status: @json.from_json(status), data, }
}
