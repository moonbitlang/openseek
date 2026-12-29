///|
async fn github_branches(
  path : String,
  token : String,
) -> @protocol.GithubImportReply {
  let (response, data) = @http.request(
    @cloud_client.cloud_origin + path,
    Get,
    { "Authorization": "Bearer " + token },
    "",
  ) catch {
    _ => raise @cloud_client.RequestError(Unreachable)
  }
  if response.code == 403 {
    let payload = data.json() catch { _ => Json::null() }
    if payload is { "sso_url": String(url), .. } {
      return Failed(403, github_link(url))
    }
  }
  @cloud_client.check_status(response.code)
  Branches(@json.from_json(data.json()))
}

///|
async fn fetch_cloud_github(
  request : @protocol.GithubImportRequest,
  token : String,
) -> @protocol.GithubImportReply {
  let origin = @cloud_client.cloud_origin
  let projects = "/v1/projects/github"
  match request {
    Repositories(page) => {
      let json = @cloud_client.request(
        origin,
        "/v1/me/github/repos?page=" + page.to_string(),
        Get,
        token~,
      )
      // Cloud omits optional account fields on some pages.
      guard json is Object(fields) else {
        raise @cloud_client.RequestError(Malformed)
      }
      if !fields.contains("partial") {
        fields["partial"] = false
      }
      if fields.get("authorize_url") is Some(Null) {
        fields["authorize_url"] = ""
      }
      for key in ["login", "sso_url"] {
        if fields.get(key) is Some(Null) {
          fields.remove(key)
        }
      }
      Repositories(@json.from_json(json))
    }
    Branches(repo, page) => {
      if page == 1 {
        let existing = @cloud_client.request(
          origin,
          projects + "?repo=" + @uri.encode_component(repo),
          Get,
          token~,
        )
        if !(existing is Null) {
          return Project(@cloud.decode_project(existing))
        }
      }
      github_branches(
        "/v1/me/github/repos/" + repo + "/branches?page=" + page.to_string(),
        token,
      )
    }
    Import(repo, branch) =>
      Project(
        @cloud.decode_project(
          @cloud_client.request(origin, projects, Post, token~, body={
            "repo": Json(repo),
            "branch": Json(branch),
          }),
        ),
      )
    Reopen(_) => raise @cloud_client.RequestError(Malformed)
  }
}
