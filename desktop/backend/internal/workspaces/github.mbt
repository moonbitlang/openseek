///|
async fn Registry::imported(
  self : Registry,
  repo : String,
) -> (@pathx.Absolute, @protocol.Project?)? {
  self.lock.acquire()
  defer self.lock.release()
  let snapshot = self.read_registry_unlocked()
  for path, source in snapshot.github {
    if source.to_lower() == repo.to_lower() &&
      @pathx.Path(path).to_absolute() is Some(dir) &&
      @fsx.is_dir(dir.to_path()) {
      let attached = if snapshot.workspaces.contains(dir) {
        Some(snapshot.project(dir))
      } else {
        None
      }
      return Some((dir, attached))
    }
  }
  None
}

///|
async fn Registry::import_repository(
  self : Registry,
  repo : String,
  branch : String?,
  on_committed : (Array[@protocol.Project]) -> Unit,
  clone : async (String, String) -> Unit,
) -> @protocol.Project {
  guard repo.split("/").to_array() is [owner, name] &&
    !(owner is ("" | "." | "..")) &&
    !(name is ("" | "." | "..")) &&
    !repo.any(ch => {
      !(ch is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '_' | '-' | '.' | '/'))
    }) &&
    branch != Some("") else {
    raise @repository.InvalidSelection
  }
  guard self.global_store_root() is Some(root) else {
    raise WorkspaceError("HOME unavailable")
  }
  let parent = root.join("github-projects")
  @fsx.ensure_dir(parent.to_path())
  // Keep Git outside the workspace registry lock. Two windows importing
  // the same repository must still share one checkout.
  let lock = @fsx.FileLock::acquire(
    parent.join(Relative("\{owner}_\{name}".to_lower())).to_path(),
  )
  defer lock.release()
  let mut committed = false
  async fn attach(path : @pathx.Absolute) -> @protocol.Project {
    self.add(
      path.0,
      projects => {
        committed = true
        on_committed(projects)
      },
      github=repo,
    )
  }
  if self.imported(repo) is Some((path, _)) {
    return attach(path)
  }
  guard branch is Some(branch) else { raise @repository.NotFound }
  let folder = parent.join(Relative(@uuid.mint()))
  @fs.mkdir(folder.0, permission=0o700)
  let dir = folder.join(Relative(name.to_owned()))
  errdefer (if !committed {
    @async.protect_from_cancel(() => {
      @fsx.rmdir(folder.to_path(), recursive=true)
    })
  })
  @fs.mkdir(dir.0)
  clone(branch, dir.0)
  attach(dir)
}

///|
pub async fn Registry::github_import(
  self : Registry,
  request : @protocol.GithubImportRequest,
  on_committed : (Array[@protocol.Project]) -> Unit,
  auth~ : async () -> @connectors.GithubAuth,
) -> @protocol.GithubImportReply {
  async fn checkout(
    repo : String,
    branch : String?,
  ) -> @protocol.GithubImportReply {
    let project = self.import_repository(repo, branch, on_committed, (
      branch,
      dir,
    ) => {
      let token = auth().token
      guard token is Some(token) else { raise @repository.AccessDenied(None) }
      @repository.clone_branch(repo, branch~, directory=dir, token~)
    })
    Project(project)
  }
  try {
    match request {
      Repositories(page) => {
        let { connector_id, client_id, token, } = auth()
        let rows = @repository.list(page~, client_id~, token?)
        Repositories({
          connected: rows.connected,
          connector_id: Some(connector_id),
          repos: rows.repos,
          has_more: rows.has_more,
          authorize_url: Some(rows.authorize_url),
          login: rows.login,
          partial: rows.partial,
          sso_url: rows.sso_url,
        })
      }
      Branches(repo, page) =>
        if page == 1 && self.imported(repo) is Some((_, attached)) {
          if attached is Some(project) {
            Project(project)
          } else {
            Detached
          }
        } else {
          let token = auth().token
          Branches(@repository.branches(repo, page~, token?))
        }
      Import(repo, branch) => checkout(repo, Some(branch))
      Reopen(repo) => checkout(repo, None)
    }
  } catch {
    @repository.AccessDenied(url) => Failed(403, url)
    error => Failed(@repository.http_error(error).0, None)
  }
}
