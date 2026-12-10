///|
pub(all) suberror ImportError {
  InvalidSelection
  NotFound
  AccessDenied(String?)
  GithubUnavailable
}

///|
priv struct Page {
  data : Json
  more : Bool
  partial : Bool
  sso : String?
}

///|
fn sso_link(header : String) -> String? {
  for field in header.split(";") {
    if field.trim().strip_prefix("url=") is Some(url) &&
      url.has_prefix("https://github.com/") {
      return Some(url.to_owned())
    }
  }
  None
}

///|
async fn get(path : String, token : String?) -> Page {
  let headers : Map[@http.CaseInsensitiveString, String] = {
    "User-Agent": "OpenSeek",
    "Accept": "application/vnd.github+json",
  }
  if token is Some(token) {
    headers["Authorization"] = "Bearer " + token
  }
  let (response, body) = @async.with_timeout(12000, () => {
    @http.get("https://api.github.com" + path, headers~)
  })
  let sso = response.headers.get("X-GitHub-SSO").unwrap_or("")
  match response.code {
    200 =>
      {
        data: body.json(),
        more: response.headers
        .get("Link")
        .unwrap_or("")
        .contains("rel=\"next\""),
        partial: sso.has_prefix("partial-results"),
        sso: sso_link(sso),
      }
    401 | 403 => raise AccessDenied(sso_link(sso))
    404 => raise NotFound
    _ => raise GithubUnavailable
  }
}

///|
fn repository(value : Json) -> @types.Repository raise {
  guard value
    is {
      "full_name": String(full_name),
      "default_branch": String(default_branch),
      "owner": { "login": String(owner), "type": String(owner_type), .. },
      ..
    } else {
    raise GithubUnavailable
  }
  { full_name, owner, owner_type, default_branch, }
}

///|
pub async fn list(page~ : Int32, token? : String) -> @types.RepositoryPage {
  guard page > 0 else { raise InvalidSelection }
  guard token is Some(_) else {
    return {
      repos: [],
      has_more: false,
      login: None,
      partial: false,
      sso_url: None,
    }
  }
  let login = if page == 1 {
    guard get("/user", token).data is { "login": String(name), .. } else {
      raise GithubUnavailable
    }
    Some(name)
  } else {
    None
  }
  let result = get(
    "/user/repos?sort=updated&per_page=100&page=" + page.to_string(),
    token,
  ) catch {
    AccessDenied(Some(url)) =>
      return {
        repos: [],
        has_more: false,
        login,
        partial: true,
        sso_url: Some(url),
      }
    error => raise error
  }
  guard result.data is Array(rows) else { raise GithubUnavailable }
  {
    repos: rows.map(repository),
    has_more: result.more,
    login,
    partial: result.partial,
    sso_url: result.sso,
  }
}

///|
pub async fn lookup(repo : String, token? : String) -> @types.Repository {
  guard @types.valid_repository_name(repo) else { raise InvalidSelection }
  repository(get("/repos/" + repo, token).data)
}

///|
pub async fn branches(
  repo : String,
  page~ : Int32,
  token? : String,
) -> @types.BranchPage {
  guard @types.valid_repository_name(repo) && page > 0 else {
    raise InvalidSelection
  }
  let result = get(
    "/repos/" + repo + "/branches?per_page=100&page=" + page.to_string(),
    token,
  )
  guard result.data is Array(rows) else { raise GithubUnavailable }
  let branches = rows.map(row => {
    guard row is { "name": String(name), .. } else { raise GithubUnavailable }
    name
  })
  { branches, has_more: result.more, }
}
