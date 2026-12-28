///|
fn GithubPicker::owners(
  self : GithubPicker,
  locale : @i18n.Locale,
) -> Array[(String, String)] {
  let owners = [
    (
      "",
      github_text(
        locale, "All owners", "全部所有者", "所有擁有者", "すべての所有者",
        "Todos los propietarios",
      ),
    ),
  ]
  if !self.login.is_empty() {
    owners.push((self.login, self.login))
  }
  let seen = Set([self.login])
  for r in self.repos {
    if !seen.contains(r.owner) {
      seen.insert(r.owner)
      owners.push((r.owner, r.owner))
    }
  }
  owners
}

///|
fn GithubPicker::visible_repos(
  self : GithubPicker,
) -> Array[@github_types.Repository] {
  let query = self.query.to_lower()
  let repos = self.repos.filter(r => {
    (self.owner.is_empty() || self.owner == r.owner) &&
    (query.is_empty() || r.full_name.to_lower().contains(query))
  })
  if self.selected is Some(repo) &&
    !repos.any(r => r.full_name == repo.full_name) {
    repos.push(repo)
  }
  repos
}

///|
fn GithubPicker::native_form(
  self : GithubPicker,
  locale : @i18n.Locale,
  connectors : @connectors.State,
  epoch : Int32,
) -> @mobile_shell.Form[Msg] {
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  fn text(
    en : String,
    zh : String,
    tw : String,
    ja : String,
    es : String,
  ) -> String {
    github_text(locale, en, zh, tw, ja, es)
  }
  let busy = self.busy is Some(_)
  form.navigation(
    @sidebar_messages.text(locale, ImportGithub),
    shell_text(locale, CancelLabel),
    GithubImport(Close),
    enabled=!(self.busy is Some(Create(_, _))),
  )
  form.button(
    "refresh",
    @sidebar_messages.text(locale, Refresh),
    GithubImport(Refresh),
    enabled=!busy && !self.loading_repos,
  )
  if self.loading_repos {
    form.text(
      text(
        "Loading…", "正在加载…", "載入中…", "読み込み中…", "Cargando…",
      ),
    )
  }
  if self.error is Some(error) {
    form.text(error, error=true)
  }
  if self.connected {
    form.picker(
      "owner",
      text("Owner", "所有者", "擁有者", "所有者", "Propietario"),
      self.owner,
      self.owners(locale),
      value => GithubImport(Owner(value)),
      enabled=!busy,
    )
    form.field(
      "query",
      text(
        "Filter repositories", "筛选仓库", "篩選儲存庫", "リポジトリを絞り込む",
        "Filtrar repositorios",
      ),
      self.query,
      value => GithubImport(Search(value)),
      input="search",
      enabled=!busy,
    )
    let repos = self.visible_repos()
    if repos.is_empty() && !self.loading_repos && self.error is None {
      form.text(
        text(
          "No repositories found", "未找到仓库", "找不到儲存庫", "リポジトリが見つかりません",
          "No se encontraron repositorios",
        ),
      )
    }
    if self.selected is Some(repo) && !self.branches.is_empty() {
      form.text(repo.full_name)
      form.picker(
        "branch",
        text("Branch", "分支", "分支", "ブランチ", "Rama"),
        self.branch,
        self.branches.map(b => (b, b)),
        value => GithubImport(Branch(value)),
        enabled=!busy,
      )
      if self.next_branch_page is Some(_) {
        form.button(
          "more",
          text(
            "Load more branches", "加载更多分支", "載入更多分支", "ブランチをさらに読み込む",
            "Cargar más ramas",
          ),
          GithubImport(MoreBranches),
          enabled=!busy,
        )
      }
      form.button(
        "confirm",
        @sidebar_messages.text(locale, Import),
        GithubImport(Confirm),
        enabled=!busy,
      )
    }
    form.section(
      text(
        "Repository", "仓库", "儲存庫", "リポジトリ", "Repositorio",
      ),
    )
    for repo in repos {
      form.button(
        "select:" + repo.full_name,
        repo.full_name,
        GithubImport(Select(repo)),
        enabled=!busy,
      )
    }
  } else if self.host is Some(_) && !self.loading_repos && self.error is None {
    form.text(github_host_login(locale))
  } else if self.authorize is Some(_) {
    connectors
    .for_server("github")
    .form(locale, cloud=true, disconnected="github")
    .native_rows(form, msg => Msg::CloudConnectors(epoch, msg))
  }
  if self.partial {
    form.text(
      text(
        "Some organizations require authorization.", "部分组织需要授权。",
        "部分組織需要授權。", "一部の組織には承認が必要です。",
        "Algunas organizaciones requieren autorización.",
      ),
    )
  }
  if self.authorize is Some(url) {
    form.items.push({
      "kind": "link",
      "title": text(
        "Manage organization access on GitHub", "在 GitHub 管理组织授权",
        "在 GitHub 管理組織授權", "GitHub で組織のアクセスを管理",
        "Gestionar el acceso de organizaciones en GitHub",
      ),
      "url": url,
    })
  }
  if self.sso is Some(url) {
    form.items.push({
      "kind": "link",
      "title": text(
        "Authorize SSO", "授权单点登录", "授權單一登入", "SSO を承認",
        "Autorizar SSO",
      ),
      "url": url,
    })
  }
  form
}
