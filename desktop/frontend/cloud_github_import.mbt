///|
async fn github_branches(path : String, token : String) -> Json {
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
    if payload is { "sso_url": url, .. } && github_link(url) is Some(_) {
      return payload
    }
  }
  @cloud_client.check_status(response.code)
  data.json() catch {
    _ => raise @cloud_client.RequestError(Malformed)
  }
}

///|
async fn GithubRequest::fetch_cloud(
  self : GithubRequest,
  token : String,
) -> Json {
  let origin = @cloud_client.cloud_origin
  match self {
    Repositories(page) =>
      @cloud_client.request(
        origin,
        "/v1/me/github/repos?page=" + page.to_string(),
        Get,
        token~,
      )
    Branches(repo, page) =>
      github_branches(
        "/v1/me/github/repos/" +
        repo.full_name +
        "/branches?page=" +
        page.to_string(),
        token,
      )
    Create(key, repo, branch) =>
      @cloud_client.request(origin, "/v1/sessions", Post, token~, body={
        "creation_id": Json(key),
        "approval": "review",
        "github_resource": { "repo": Json(repo), "branch": Json(branch) },
      })
  }
}
