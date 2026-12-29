///|
priv suberror GithubCliError {
  NotInstalled
  CommandFailed
}

///|
async fn github_token(executable~ : StringView = "gh") -> String? {
  let result = @processx.collect_output_no_stdin(executable, [
    "auth", "token", "--hostname", "github.com",
  ]) catch {
    @os_error.OsError(NotFound, ..) => raise NotInstalled
    _ => raise CommandFailed
  }
  let (stdout, stderr) = (result.stdout_text(), result.stderr_text()) catch {
    _ => raise CommandFailed
  }
  decode_github_token(result.exit_code, stdout, stderr)
}

///|
fn decode_github_token(
  code : Int32,
  stdout : String,
  stderr : String,
) -> String? raise GithubCliError {
  // gh auth token uses exit 1 with this diagnostic when no account is configured.
  if code == 4 || (code == 1 && stderr.contains("no oauth token found")) {
    return None
  }
  guard code == 0 else { raise CommandFailed }
  let token = stdout.trim().to_owned()
  guard !token.is_empty() else { raise CommandFailed }
  Some(token)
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
async fn Registry::imported(
  self : Registry,
  repo : String,
) -> (@pathx.Absolute, Bool)? {
  self.lock.acquire()
  defer self.lock.release()
  let snapshot = self.read_registry_unlocked()
  for path, source in snapshot.github {
    if source.to_lower() == repo.to_lower() &&
      @pathx.Path(path).to_absolute() is Some(dir) &&
      @fsx.is_dir(dir.to_path()) {
      return Some((dir, snapshot.workspaces.contains(dir)))
    }
  }
  None
}

///|
async fn Registry::import_repository(
  self : Registry,
  repo : String,
  branch : String?,
  on_committed : (Array[String], String, String) -> Unit,
  clone : async (String, String) -> Unit,
) -> @pathx.Absolute {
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
  if self.imported(repo) is Some((path, _)) {
    return attach(path, repo)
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
  attach(dir, repo)
}

///|
pub async fn Registry::github_import(
  self : Registry,
  request : @protocol.GithubImportRequest,
  on_committed : (Array[String], String, String) -> Unit,
) -> @protocol.GithubImportReply {
  fn project(
    path : @pathx.Absolute,
    name : String,
  ) -> @protocol.GithubImportReply raise {
    Project({ id: ProjectId(path.resource_path()), name, })
  }
  async fn checkout(
    repo : String,
    branch : String?,
  ) -> @protocol.GithubImportReply {
    let path = self.import_repository(repo, branch, on_committed, (branch, dir) => {
      guard github_token() is Some(token) else {
        raise @repository.AccessDenied(None)
      }
      @repository.clone_branch(repo, branch~, directory=dir, token~)
    })
    project(path, repo)
  }
  try {
    match request {
      Repositories(page) =>
        Repositories(
          @repository.list(page~, client_id="", token?=github_token()),
        )
      Branches(repo, page) =>
        if page == 1 && self.imported(repo) is Some((path, attached)) {
          if attached {
            project(path, repo)
          } else {
            Detached
          }
        } else {
          Branches(@repository.branches(repo, page~, token?=github_token()))
        }
      Import(repo, branch) => checkout(repo, Some(branch))
      Reopen(repo) => checkout(repo, None)
    }
  } catch {
    NotInstalled => CliUnavailable
    CommandFailed => CliFailed
    @repository.AccessDenied(url) => Failed(403, url)
    error => Failed(@repository.http_error(error).0, None)
  }
}
