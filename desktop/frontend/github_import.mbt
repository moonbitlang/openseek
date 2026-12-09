///|
#derive(Eq)
priv struct GithubRepo {
  name : String
  owner : String
  organization : Bool
  default_branch : String
}

///|
#derive(Eq)
priv enum GithubRequest {
  Repositories(Int32)
  Lookup(String)
  Branches(GithubRepo, Int32)
  Create(String, String, String)
}

///|
#derive(Eq)
priv struct GithubPicker {
  dialog_id : String
  request : Int32
  busy : GithubRequest?
  connected : Bool
  authorize : String?
  sso : String?
  partial : Bool
  login : String
  repos : Array[GithubRepo]
  next_page : Int32?
  query : String
  owner : String
  selected : GithubRepo?
  branches : Array[String]
  next_branch_page : Int32?
  branch : String
  creation_id : String?
  error : String?
}

///|
priv enum GithubPickerMsg {
  Show
  Close
  Refresh
  More
  Search(String)
  Owner(String)
  Select(GithubRepo)
  Exact
  MoreBranches
  Branch(String)
  Confirm
  Received(String, Int32, Result[Json, @cloud_client.Failure])
}

///|
fn github_repo(value : Json) -> GithubRepo raise {
  guard value
    is {
      "full_name": String(name),
      "owner": String(owner),
      "owner_type": String(kind),
      "default_branch": String(default_branch),
      ..
    } else {
    raise @cloud_client.RequestError(Malformed)
  }
  { name, owner, organization: kind == "Organization", default_branch, }
}

///|
fn github_repo_path(name : String) -> String? {
  let value = name.trim().trim_end(chars="/").to_owned()
  let slug = match value.strip_prefix("https://github.com/") {
    Some(path) => path.strip_suffix(".git").unwrap_or(path).to_owned()
    None => value
  }
  guard slug.split("/").to_array() is [owner, repo] &&
    !owner.is_empty() &&
    !repo.is_empty() &&
    owner != "." &&
    owner != ".." &&
    repo != "." &&
    repo != ".." else {
    return None
  }
  Some(
    "/v1/me/github/repos/" +
    @uri.encode_component(owner.to_owned()) +
    "/" +
    @uri.encode_component(repo.to_owned()),
  )
}

///|
async fn github_lookup(path : String, token : String) -> Json {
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
async fn GithubRequest::fetch(self : GithubRequest, token : String) -> Json {
  let origin = @cloud_client.cloud_origin
  match self {
    Repositories(page) =>
      @cloud_client.request(
        origin,
        "/v1/me/github/repos?page=" + page.to_string(),
        Get,
        token~,
      )
    Lookup(path) => github_lookup(path, token)
    Branches(repo, page) => {
      guard github_repo_path(repo.name) is Some(path) else {
        raise @cloud_client.RequestError(Malformed)
      }
      github_lookup(path + "/branches?page=" + page.to_string(), token)
    }
    Create(key, repo, branch) =>
      @cloud_client.request(origin, "/v1/sessions", Post, token~, body={
        "creation_id": Json(key),
        "approval": "review",
        "github_resource": { "repo": Json(repo), "branch": Json(branch) },
      })
  }
}

///|
fn GithubPicker::load(
  self : GithubPicker,
  request : GithubRequest,
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard model.account is Some(account) else { return (@cmd.none, model) }
  let n = self.request + 1
  let cmd = @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result : Result[Json, @cloud_client.Failure] = Ok(
        request.fetch(account.token),
      ) catch {
        @cloud_client.RequestError(error) => Err(error)
        _ => Err(@cloud_client.Unreachable)
      }
      scheduler.add(dispatch(GithubImport(Received(self.dialog_id, n, result))))
    })
    |> ignore
  })
  (
    cmd,
    {
      ..model,
      github_import: Some({
        ..self,
        request: n,
        busy: Some(request),
        error: None,
      }),
    },
  )
}

///|
fn github_link(value : Json) -> String? {
  if value is String(url) && url.has_prefix("https://github.com/") {
    Some(url)
  } else {
    None
  }
}

///|
fn GithubPicker::list_reply(
  self : GithubPicker,
  page : Int32,
  json : Json,
) -> GithubPicker raise {
  guard json
    is {
      "repos": Array(values),
      "connected": connected_value,
      "has_more": more_value,
      "authorize_url": url,
      ..
    } else {
    raise @cloud_client.RequestError(Malformed)
  }
  let connected : Bool = @json.from_json(connected_value)
  let more : Bool = @json.from_json(more_value)
  let rows = values.map(github_repo)
  {
    ..self,
    connected,
    authorize: github_link(url),
    sso: match json {
      { "sso_url": url, .. } => github_link(url)
      _ => None
    },
    login: match json {
      { "login": String(login), .. } => login
      _ => self.login
    },
    partial: json is { "partial": True, .. } || (page > 1 && self.partial),
    repos: if page == 1 {
      rows
    } else {
      self.repos + rows
    },
    next_page: if more {
      Some(page + 1)
    } else {
      None
    },
  }
}

///|
fn update_github_picker(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  msg : GithubPickerMsg,
) -> (@cmd.Cmd, Model) {
  guard model.cloud_account() is Some(account) else {
    return (@cmd.none, model)
  }
  if msg is Show {
    let picker : GithubPicker = {
      dialog_id: @repo_uuid.mint(),
      request: 0,
      busy: None,
      connected: false,
      authorize: None,
      sso: None,
      partial: false,
      login: "",
      repos: [],
      next_page: None,
      query: "",
      owner: "",
      selected: None,
      branches: [],
      next_branch_page: None,
      branch: "",
      creation_id: None,
      error: None,
    }
    let (cmd, next) = picker.load(Repositories(1), dispatch, model)
    return (
      @cmd.batch([
        @dialog.show("github-import-dialog"),
        cmd,
        dispatch(CloudConnectors(model.cloud.epoch, Refresh)),
      ]),
      next,
    )
  }
  guard model.github_import is Some(p) else { return (@cmd.none, model) }
  fn save(p : GithubPicker) -> (@cmd.Cmd, Model) {
    (@cmd.none, { ..model, github_import: Some(p), })
  }
  fn select(repo : GithubRepo) -> (@cmd.Cmd, Model) {
    {
      ..p,
      selected: Some(repo),
      branch: repo.default_branch,
      branches: [repo.default_branch],
      next_branch_page: None,
      creation_id: None,
    }.load(Branches(repo, 1), dispatch, model)
  }
  match msg {
    Show => (@cmd.none, model)
    Close => (@cmd.none, { ..model, github_import: None, })
    Received(id, n, reply) => {
      guard id == p.dialog_id && n == p.request && p.busy is Some(request) else {
        return (@cmd.none, model)
      }
      let p = { ..p, busy: None, }
      let json = match reply {
        Ok(json) => json
        Err(failure) =>
          return save({
            ..p,
            error: Some(github_failure(model.locale, failure)),
          })
      }
      if request is (Lookup(_) | Branches(_, _)) &&
        json is { "sso_url": url, .. } &&
        github_link(url) is Some(link) {
        return save({
          ..p,
          sso: Some(link),
          error: Some(github_failure(model.locale, Http(403))),
        })
      }
      try {
        match request {
          Repositories(page) => save(p.list_reply(page, json))
          Lookup(_) => select(github_repo(json))
          Branches(repo, page) => {
            guard json
              is { "branches": Array(values), "has_more": more_value, .. } else {
              raise @cloud_client.RequestError(Malformed)
            }
            let more : Bool = @json.from_json(more_value)
            let rows : Array[String] = []
            for value in values {
              guard value is String(branch) else {
                raise @cloud_client.RequestError(Malformed)
              }
              if branch != repo.default_branch {
                rows.push(branch)
              }
            }
            save({
              ..p,
              branches: (if page == 1 {
                [repo.default_branch]
              } else {
                p.branches
              }) +
              rows,
              next_branch_page: if more {
                Some(page + 1)
              } else {
                None
              },
            })
          }
          Create(_, _, _) => {
            guard json is { "id": String(session), .. } else {
              raise @cloud_client.RequestError(Malformed)
            }
            let (refresh, next) = update_cloud(dispatch, @cloud.Refresh, {
              ..model,
              github_import: None,
            })
            let (open, next) = update_msg(
              dispatch,
              OpenCloudConversation(account~, session~),
              {
                ..next.close_sidebar_tool_dialogs(),
                chat_navigation_generation: next.chat_navigation_generation + 1,
              },
            )
            (@cmd.batch([refresh, open]), next)
          }
        }
      } catch {
        _ =>
          save({ ..p, error: Some(github_failure(model.locale, Malformed)), })
      }
    }
    _ if p.busy is Some(_) => (@cmd.none, model)
    Refresh => p.load(Repositories(1), dispatch, model)
    More =>
      if p.next_page is Some(page) {
        p.load(Repositories(page), dispatch, model)
      } else {
        (@cmd.none, model)
      }
    Exact =>
      if github_repo_path(p.query) is Some(path) {
        p.load(Lookup(path), dispatch, model)
      } else {
        (@cmd.none, model)
      }
    Search(query) =>
      save({ ..p, query, selected: None, branch: "", creation_id: None, })
    Owner(owner) =>
      save({ ..p, owner, selected: None, branch: "", creation_id: None, })
    Select(repo) => select(repo)
    Branch(branch) => save({ ..p, branch, creation_id: None, })
    MoreBranches =>
      if p.selected is Some(repo) && p.next_branch_page is Some(page) {
        p.load(Branches(repo, page), dispatch, model)
      } else {
        (@cmd.none, model)
      }
    Confirm => {
      guard p.selected is Some(repo) && !p.branch.is_empty() else {
        return (@cmd.none, model)
      }
      let key = match p.creation_id {
        Some(key) => key
        None => @repo_uuid.mint()
      }
      { ..p, creation_id: Some(key), }.load(
        Create(key, repo.name, p.branch),
        dispatch,
        model,
      )
    }
  }
}

///|
fn github_text(
  locale : @i18n.Locale,
  en : String,
  zh : String,
  tw : String,
  ja : String,
  es : String,
) -> String {
  match locale {
    English => en
    SimplifiedChinese => zh
    TraditionalChinese => tw
    Japanese => ja
    Spanish => es
  }
}

///|
fn github_failure(
  locale : @i18n.Locale,
  failure : @cloud_client.Failure,
) -> String {
  match failure {
    Busy =>
      github_text(
        locale, "Import is still running. Retry shortly.", "导入仍在进行，请稍后重试。",
        "匯入仍在進行，請稍後重試。", "インポート中です。後ほど再試行してください。",
        "La importación sigue en curso. Reinténtalo en breve.",
      )
    Http(404) =>
      github_text(
        locale, "Repository or branch not found or inaccessible.", "找不到仓库或分支，或当前账号无权访问。",
        "找不到儲存庫或分支，或無權存取。", "リポジトリまたはブランチが見つからないか、アクセスできません。",
        "Repositorio o rama no disponible.",
      )
    Http(403) =>
      github_text(
        locale, "Check GitHub access and organization authorization.", "请检查 GitHub 仓库访问权限和组织授权。",
        "請檢查 GitHub 存取權和組織授權。", "GitHub のアクセス権と組織の承認を確認してください。",
        "Comprueba el acceso a GitHub y la autorización de la organización.",
      )
    Http(413) =>
      github_text(
        locale, "Repository exceeds the import size limit.", "仓库超过导入大小限制。",
        "儲存庫超出匯入大小限制。", "リポジトリがサイズ制限を超えています。",
        "El repositorio supera el límite de tamaño.",
      )
    Http(504) =>
      github_text(
        locale, "Import timed out. Retry to check the result.", "导入超时，请重试以确认结果。",
        "匯入逾時，請重試以確認結果。", "タイムアウトしました。再試行してください。",
        "Se agotó el tiempo. Reintenta para comprobar el resultado.",
      )
    _ => failure.text(locale)
  }
}

///|
fn github_import_dialog(dispatch : @cmd.Emit[Msg], model : Model) -> @html.Html {
  guard model.github_import is Some(p) else { return @html.nothing }
  let locale = model.locale
  let emit = dispatch.map(m => GithubImport(m))
  let busy = p.busy is Some(_)
  fn text(
    en : String,
    zh : String,
    tw : String,
    ja : String,
    es : String,
  ) -> String {
    github_text(locale, en, zh, tw, ja, es)
  }
  fn pick(
    label : String,
    current : String,
    options : Array[(String, String)],
    change : (String) -> GithubPickerMsg,
  ) -> @html.Html {
    @ui.form_row(label, [
      @html.select(
        attrs=@html.Attrs::build().aria_label(label),
        disabled=busy,
        on_change=emit.map(change),
        options.map(o => @html.option(value=o.0, selected=o.0 == current, o.1)),
      ),
    ])
  }
  let more = text(
    "Load more", "加载更多", "載入更多", "さらに読み込む", "Cargar más",
  )
  let owner_options = [
    ("", text("All", "全部", "全部", "すべて", "Todos")),
  ]
  if !p.login.is_empty() {
    owner_options.push((p.login, p.login))
  }
  for r in p.repos {
    if r.organization && !owner_options.any(o => o.0 == r.owner) {
      owner_options.push((r.owner, r.owner))
    }
  }
  let search = text(
    "Search loaded repositories or paste owner/repo", "搜索已加载的仓库或粘贴 owner/repo",
    "搜尋已載入的儲存庫或貼上 owner/repo", "読み込み済みの一覧を検索、または owner/repo を入力",
    "Busca en los repositorios cargados o pega owner/repo",
  )
  let controls : Array[@html.Html] = [
    @rui.dialog_header([
      @rui.dialog_title(
        id="github-import-title",
        @sidebar_messages.text(locale, ImportGithub),
      ),
    ]),
    @rui.input(
      placeholder=search,
      attrs=@html.Attrs::build().aria_label(search),
      value=p.query,
      disabled=busy,
      on_input=emit.map(q => Search(q)),
    ),
  ]
  if github_repo_path(p.query) is Some(_) {
    controls.push(
      @rui.button(
        variant=Outline,
        disabled=busy,
        on_click=emit(Exact),
        text(
          "Find repository", "查找仓库", "查找儲存庫", "リポジトリを検索",
          "Buscar repositorio",
        ),
      ),
    )
  }
  if p.connected {
    controls.push(
      pick(
        text("Owner", "所有者", "擁有者", "所有者", "Propietario"),
        p.owner,
        owner_options,
        owner => Owner(owner),
      ),
    )
    let options = [
      (
        "",
        text(
          "Select repository", "选择仓库", "選擇儲存庫", "リポジトリを選択",
          "Seleccionar repositorio",
        ),
      ),
    ]
    for r in p.repos {
      if (p.owner.is_empty() || r.owner == p.owner) &&
        r.name.to_lower().contains(p.query.to_lower()) {
        options.push((r.name, r.name))
      }
    }
    if p.selected is Some(repo) && !options.any(o => o.0 == repo.name) {
      options.push((repo.name, repo.name))
    }
    controls.push(
      @ui.form_row(
        text(
          "Repository", "仓库", "儲存庫", "リポジトリ", "Repositorio",
        ),
        [
          @html.select(
            disabled=busy,
            attrs=@html.Attrs::build().aria_label(
              text(
                "Repository", "仓库", "儲存庫", "リポジトリ", "Repositorio",
              ),
            ),
            on_change=@cmd.Emit(value => {
              for r in p.repos {
                if r.name == value {
                  return emit(Select(r))
                }
              }
              @cmd.none
            }),
            options.map(o => {
              @html.option(
                value=o.0,
                disabled=o.0.is_empty(),
                selected=o.0 == p.selected.map_or("", r => r.name),
                o.1,
              )
            }),
          ),
        ],
      ),
    )
    if p.next_page is Some(_) {
      controls.push(
        @rui.button(variant=Ghost, on_click=emit(More), disabled=busy, more),
      )
    }
  } else if p.authorize is Some(_) {
    controls.push(
      @connectors.view(
        dispatch.map(msg => CloudConnectors(model.cloud.epoch, msg)),
        model.cloud_connectors,
        locale,
        cloud=true,
      ),
    )
  }
  if p.selected is Some(repo) {
    if !p.connected {
      controls.push(@html.p(repo.name))
    }
    controls.push(
      pick(
        text("Branch", "分支", "分支", "ブランチ", "Rama"),
        p.branch,
        p.branches.map(b => (b, b)),
        b => Branch(b),
      ),
    )
    if p.next_branch_page is Some(_) {
      controls.push(
        @rui.button(
          variant=Ghost,
          on_click=emit(MoreBranches),
          disabled=busy,
          more,
        ),
      )
    }
  }
  if p.partial {
    controls.push(
      @html.p(
        text(
          "Some organizations require authorization.", "部分组织需要授权。",
          "部分組織需要授權。", "一部の組織には承認が必要です。",
          "Algunas organizaciones requieren autorización.",
        ),
      ),
    )
  }
  fn authorization_link(url : String, label : String) -> Unit {
    controls.push(
      if model.is_desktop {
        @rui.button(
          variant=Ghost,
          disabled=busy,
          on_click=open_external_link(dispatch, url),
          label,
        )
      } else {
        @html.a(
          href=url,
          escape=true,
          target=Blank,
          rel="noopener noreferrer",
          label,
        )
      },
    )
  }
  if p.authorize is Some(url) {
    authorization_link(
      url,
      text(
        "Authorize organizations", "授权组织", "授權組織", "組織を承認",
        "Autorizar organizaciones",
      ),
    )
  }
  if p.sso is Some(url) {
    authorization_link(
      url,
      text(
        "Authorize SSO", "授权单点登录", "授權單一登入", "SSO を承認",
        "Autorizar SSO",
      ),
    )
  }
  if p.error is Some(error) {
    controls.push(@html.p(attrs=@html.Attrs::build().role("alert"), error))
  }
  let caption = if p.busy is Some(Create(_, repo, branch)) {
    text("Preparing", "正在准备", "正在準備", "準備中", "Preparando") +
    " " +
    repo +
    " · " +
    branch +
    "…"
  } else {
    @sidebar_messages.text(locale, Import)
  }
  controls.push(
    @rui.dialog_footer([
      @rui.button(
        variant=Outline,
        disabled=busy,
        on_click=emit(Refresh),
        @sidebar_messages.text(locale, Refresh),
      ),
      @rui.button(
        disabled=busy || p.selected is None,
        on_click=emit(Confirm),
        caption,
      ),
    ]),
  )
  @rui.dialog(
    id="github-import-dialog",
    class="dialog-size-medium",
    close_label=text("Close", "关闭", "關閉", "閉じる", "Cerrar"),
    on_close=_ => emit(Close),
    on_cancel=emit(Close),
    attrs=@html.Attrs::build().aria_labelledby("github-import-title"),
    controls,
  )
}
