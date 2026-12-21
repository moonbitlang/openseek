///|
pub(all) suberror ImportError {
  InvalidSelection
  NotFound
  AccessDenied(String?)
  GithubUnavailable
}

///|
priv suberror RejectedCredential {
  RejectedCredential
}

///|
/// HTTP status and response body for repository errors. Branch queries
/// can return an organization SSO link for the picker.
pub fn http_error(error : Error, sso_link~ : Bool = false) -> (Int32, Json) {
  match error {
    InvalidSelection => (400, "invalid GitHub repository or branch")
    NotFound => (404, "repository or branch not found or inaccessible")
    AccessDenied(Some(url)) if sso_link => (403, { "sso_url": Json(url) })
    RejectedCredential | AccessDenied(_) =>
      (403, "GitHub authorization or API access is required")
    _ => (502, "GitHub request failed")
  }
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
    401 => raise RejectedCredential
    403 => raise AccessDenied(sso_link(sso))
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
pub async fn list(
  page~ : Int32,
  client_id~ : String,
  token? : String,
) -> @types.RepositoryPage {
  repository_page(page, client_id, path => {
    guard token is Some(_) else { raise RejectedCredential }
    get(path, token)
  })
}

///|
async fn repository_page(
  page : Int32,
  client_id : String,
  fetch : async (String) -> Page,
) -> @types.RepositoryPage {
  guard page > 0 else { raise InvalidSelection }
  let authorize_url = "https://github.com/settings/connections/applications/" +
    client_id
  let disconnected : @types.RepositoryPage = {
    connected: false,
    authorize_url,
    repos: [],
    has_more: false,
    login: None,
    partial: false,
    sso_url: None,
  }
  let login = if page == 1 {
    let user = fetch("/user") catch {
      RejectedCredential => return disconnected
      error => raise error
    }
    guard user.data is { "login": String(name), .. } else {
      raise GithubUnavailable
    }
    Some(name)
  } else {
    None
  }
  let result = fetch(
    "/user/repos?sort=updated&per_page=100&page=" + page.to_string(),
  ) catch {
    RejectedCredential => return disconnected
    AccessDenied(Some(url)) =>
      return {
        ..disconnected,
        connected: true,
        login,
        partial: true,
        sso_url: Some(url),
      }
    error => raise error
  }
  guard result.data is Array(rows) else { raise GithubUnavailable }
  {
    connected: true,
    authorize_url,
    repos: rows.map(repository),
    has_more: result.more,
    login,
    partial: result.partial,
    sso_url: result.sso,
  }
}

///|
fn repository_path(repo : String) -> String raise {
  guard repo.split("/").to_array() is [owner, name] &&
    !(owner is ("" | "." | "..")) &&
    !(name is ("" | "." | "..")) else {
    raise InvalidSelection
  }
  @percent.encode(owner) + "/" + @percent.encode(name)
}

///|
pub async fn branches(
  repo : String,
  page~ : Int32,
  token? : String,
) -> @types.BranchPage {
  guard page > 0 else { raise InvalidSelection }
  let result = get(
    "/repos/" +
    repository_path(repo) +
    "/branches?per_page=100&page=" +
    page.to_string(),
    token,
  )
  guard result.data is Array(rows) else { raise GithubUnavailable }
  let branches = rows.map(row => {
    guard row is { "name": String(name), .. } else { raise GithubUnavailable }
    name
  })
  { branches, has_more: result.more, }
}
