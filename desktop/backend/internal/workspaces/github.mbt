///|
async fn github_token() -> String? {
  let result = @processx.collect_output_no_stdin("gh", [
    "auth", "token", "--hostname", "github.com",
  ]) catch {
    _ => return None
  }
  guard result.exit_code == 0 else { return None }
  let token = result.stdout_text().trim().to_owned() catch { _ => return None }
  if token.is_empty() {
    None
  } else {
    Some(token)
  }
}

///|
pub async fn Registry::catalog(
  self : Registry,
) -> (Array[@pathx.Absolute], Map[String, String]) {
  self.lock.acquire()
  defer self.lock.release()
  let snapshot = self.read_registry_unlocked()
  let names = Map([])
  for path in snapshot.workspaces {
    if snapshot.github.get(path.0) is Some(repo) {
      names[path.resource_path()] = repo
    }
  }
  (snapshot.workspaces, names)
}

///|
async fn Registry::imported(self : Registry, repo : String) -> @pathx.Absolute? {
  for path, source in self.read_registry_unlocked().github {
    if source.to_lower() == repo.to_lower() &&
      @pathx.Path(path).to_absolute() is Some(dir) &&
      @fsx.is_dir(dir.to_path()) {
      return Some(dir)
    }
  }
  None
}

///|
async fn Registry::import_repository(
  self : Registry,
  repo : String,
  branch : String,
  on_committed : (Array[String], String, String) -> Unit,
  clone : async (String) -> Unit,
) -> @pathx.Absolute {
  guard repo.split("/").to_array() is [owner, name] &&
    !(owner is ("" | "." | "..")) &&
    !(name is ("" | "." | "..")) &&
    !repo.any(ch => {
      !(ch is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '_' | '-' | '.' | '/'))
    }) &&
    !branch.is_empty() else {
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
  async fn attach(path : @pathx.Absolute, source : String) -> @pathx.Absolute {
    let path = canonical_path(path)
    let id = path.resource_path()
    ignore(
      self.add(
        path.0,
        paths => {
          committed = true
          on_committed(paths.map(p => p.resource_path()), id, source)
        },
        github=source,
      ),
    )
    path
  }
  if self.imported(repo) is Some(path) {
    return attach(path, repo)
  }
  let folder = parent.join(Relative(@uuid.mint()))
  @fs.mkdir(folder.0, permission=0o700)
  let dir = folder.join(Relative(name.to_owned()))
  errdefer (if !committed {
    @async.protect_from_cancel(() => {
      @fsx.rmdir(folder.to_path(), recursive=true)
    })
  })
  @fs.mkdir(dir.0)
  clone(dir.0)
  attach(dir, repo)
}

///|
pub async fn Registry::github_import(
  self : Registry,
  request : @protocol.GithubImportRequest,
  on_committed : (Array[String], String, String) -> Unit,
) -> @protocol.GithubImportReply {
  let data = try {
    match request {
      Repositories(page) =>
        ToJson::to_json(
          @repository.list(page~, client_id="", token?=github_token()),
        )
      Branches(repo, page) =>
        if page == 1 &&
          self.imported(repo) is Some(path) &&
          self.registered().contains(path) {
          Json::object({ "id": Json(path.resource_path()), "name": Json(repo) })
        } else {
          ToJson::to_json(
            @repository.branches(repo, page~, token?=github_token()),
          )
        }
      Import(repo, branch) => {
        let path = self.import_repository(repo, branch, on_committed, dir => {
          guard github_token() is Some(token) else {
            raise @repository.AccessDenied(None)
          }
          @repository.clone_branch(repo, branch~, directory=dir, token~)
        })
        Json::object({ "id": Json(path.resource_path()), "name": Json(repo) })
      }
    }
  } catch {
    error => {
      let (status, data) = @repository.http_error(error, sso_link=true)
      return { status, data, }
    }
  }
  { status: 200, data, }
}
