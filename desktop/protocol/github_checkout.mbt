///|
#derive(Eq, Debug)
pub(all) struct GithubWorkspacePayload {
  cwd : String
}

///|
pub impl FromJson for GithubWorkspacePayload with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "GitHub workspace request")
  { cwd: object.required_string("cwd"), }
}

///|
pub impl ToJson for GithubWorkspacePayload with fn to_json(self) {
  { "cwd": self.cwd }
}

///|
pub extend GithubWorkspacePayload with ToJson::{to_json}

///|
pub extend GithubWorkspacePayload with FromJson::{from_json}

///|
pub extend GithubWorkspacePayload with Eq::{equal, not_equal}

///|
pub extend GithubWorkspacePayload with Debug::{to_repr}
