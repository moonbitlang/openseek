///|
#derive(Eq)
priv enum GithubRequest {
  Repositories(Int32)
  Branches(@github_types.Repository, Int32)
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
  repos : Array[@github_types.Repository]
  next_page : Int32?
  query : String
  owner : String
  selected : @github_types.Repository?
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
  Select(@github_types.Repository)
  MoreBranches
  Branch(String)
  Confirm
  Received(String, Int32, Result[Json, @cloud_client.Failure])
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
        request.fetch_cloud(account.token),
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
  let rows = values.map(v => @json.from_json(v))
  {
    ..self,
    connected,
    selected: if connected {
      self.selected
    } else {
      None
    },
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
fn GithubPicker::blocked(self : GithubPicker) -> Bool {
  match self.busy {
    None => false
    Some(Repositories(page)) => page == 1
    _ => true
  }
}

///|
fn GithubPicker::filtering(self : GithubPicker) -> Bool {
  !self.query.is_empty() || !self.owner.is_empty()
}

///|
fn GithubPicker::filtered_repos(
  self : GithubPicker,
) -> Array[@github_types.Repository] {
  let query = self.query.to_lower()
  self.repos.filter(r => {
    (self.owner.is_empty() || self.owner == r.owner) &&
    r.full_name.to_lower().contains(query)
  })
}

///|
const GITHUB_VISIBLE_ROWS = 12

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
  fn show_repos(p : GithubPicker) -> (@cmd.Cmd, Model) {
    // A short list may not scroll. Bound automatic searches on large accounts.
    if p.busy is None &&
      p.next_page is Some(page) &&
      page <= 3 &&
      p.filtering() &&
      p.filtered_repos().length() < GITHUB_VISIBLE_ROWS {
      p.load(Repositories(page), dispatch, model)
    } else {
      save(p)
    }
  }
  match msg {
    Show => (@cmd.none, model)
    Close if p.busy is Some(Create(_, _, _)) => (@cmd.none, model)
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
      if request is Branches(_, _) &&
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
          Repositories(page) => show_repos(p.list_reply(page, json))
          Branches(repo, page) => {
            let result : @github_types.BranchPage = @json.from_json(json)
            let rows = result.branches.filter(b => b != repo.default_branch)
            save({
              ..p,
              branches: (if page == 1 {
                [repo.default_branch]
              } else {
                p.branches
              }) +
              rows,
              next_branch_page: if result.has_more {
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
    Refresh =>
      match p.busy {
        None | Some(Repositories(_)) => p.load(Repositories(1), dispatch, model)
        _ => (@cmd.none, model)
      }
    _ if p.blocked() => (@cmd.none, model)
    More =>
      if p.busy is None && p.next_page is Some(page) {
        p.load(Repositories(page), dispatch, model)
      } else {
        (@cmd.none, model)
      }
    Search(query) =>
      show_repos({ ..p, query, selected: None, branch: "", creation_id: None, })
    Owner(owner) =>
      show_repos({ ..p, owner, selected: None, branch: "", creation_id: None, })
    Select(repo) =>
      {
        ..p,
        selected: Some(repo),
        branch: repo.default_branch,
        branches: [repo.default_branch],
        next_branch_page: None,
        creation_id: None,
      }.load(Branches(repo, 1), dispatch, model)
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
        Create(key, repo.full_name, p.branch),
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
  let busy = p.blocked()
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
    @rui.native_select(
      aria_label=label,
      value=current,
      disabled=busy,
      on_change=emit.map(change),
      options.map(o => @rui.native_select_option(value=o.0, o.1)),
    )
  }
  let repo_label = text(
    "Repository", "仓库", "儲存庫", "リポジトリ", "Repositorio",
  )
  let loading = text(
    "Loading…", "正在加载…", "載入中…", "読み込み中…", "Cargando…",
  )
  let refresh = @sidebar_messages.text(locale, Refresh)
  let refresh_button = @rui.button(
    variant=Ghost,
    size=IconSm,
    disabled=busy,
    title=refresh,
    attrs=@html.Attrs::build().aria_label(refresh),
    on_click=emit(Refresh),
    @icons.icon(@icons.icon_sync),
  )
  let body : Array[@html.Html] = []
  if p.connected {
    let owners = [
      (
        "",
        text(
          "All owners", "全部所有者", "所有擁有者", "すべての所有者",
          "Todos los propietarios",
        ),
      ),
    ]
    if !p.login.is_empty() {
      owners.push((p.login, p.login))
    }
    for r in p.repos {
      if r.owner_type == "Organization" && !owners.any(o => o.0 == r.owner) {
        owners.push((r.owner, r.owner))
      }
    }
    let search = text(
      "Filter repositories", "筛选仓库", "篩選儲存庫", "リポジトリを絞り込む",
      "Filtrar repositorios",
    )
    body.push(
      @html.div(class="picker-location-bar", [
        pick(
          text("Owner", "所有者", "擁有者", "所有者", "Propietario"),
          p.owner,
          owners,
          owner => Owner(owner),
        ),
        @rui.input(
          class="toolbar-filter",
          placeholder=search,
          attrs=@html.Attrs::build().aria_label(search),
          value=p.query,
          disabled=busy,
          on_input=emit.map(q => Search(q)),
        ),
        refresh_button,
      ]),
    )
    let repos = p.filtered_repos()
    if p.selected is Some(repo) &&
      !repos.any(r => r.full_name == repo.full_name) {
      repos.push(repo)
    }
    let rows = repos.map(r => {
      let selected = p.selected is Some(repo) && r.full_name == repo.full_name
      @project_picker.picker_row(
        r.full_name,
        @icons.icon(@icons.icon_github),
        selected~,
        disabled=busy,
        on_click=emit(Select(r)),
        attrs=@html.Attrs::build().aria_pressed(selected.to_string()),
      )
    })
    if rows.is_empty() && p.next_page is None && p.busy is None {
      rows.push(
        @html.div(
          class="picker-empty",
          attrs=@html.Attrs::build().role("status"),
          @html.span(
            class="picker-empty-title",
            text(
              "No repositories found", "未找到仓库", "找不到儲存庫", "リポジトリが見つかりません",
              "No se encontraron repositorios",
            ),
          ),
        ),
      )
    }
    if p.next_page is Some(_) &&
      p.busy is None &&
      (p.filtering() || p.error is Some(_)) {
      rows.push(
        @rui.button(
          variant=Ghost,
          on_click=emit(More),
          text(
            "Load more repositories", "加载更多仓库", "載入更多儲存庫",
            "リポジトリをさらに読み込む", "Cargar más repositorios",
          ),
        ),
      )
    }
    body.push(
      @project_picker.picker_list(
        repo_label,
        if p.busy is Some(Repositories(_)) {
          loading
        } else if p.next_page is Some(_) && !p.filtering() {
          repos.length().to_string() + "+"
        } else {
          repos.length().to_string()
        },
        attrs=@html.Attrs::build()
          .aria_label(repo_label)
          .on_scroll(event => {
            guard p.next_page is Some(_) &&
              p.busy is None &&
              p.error is None &&
              event.target().to_element() is Some(el) &&
              el.get_scroll_height() -
              el.get_scroll_top() -
              el.get_client_height() <=
              120.0 else {
              return @cmd.none
            }
            emit(More)
          }),
        rows,
      ),
    )
  } else if p.authorize is Some(_) {
    body.push(
      @html.div(
        class="dialog-content",
        @connectors.view(
          dispatch.map(msg => CloudConnectors(model.cloud.epoch, msg)),
          model.cloud_connectors,
          locale,
          cloud=true,
          disconnected="github",
        ),
      ),
    )
  } else if busy {
    body.push(
      @html.div(
        class="picker-empty",
        attrs=@html.Attrs::build().role("status"),
        loading,
      ),
    )
  }
  if p.selected is Some(_) {
    let branch_label = text(
      "Branch", "分支", "分支", "ブランチ", "Rama",
    )
    let branch_controls = [
      @html.span(branch_label),
      pick(branch_label, p.branch, p.branches.map(b => (b, b)), b => Branch(b)),
    ]
    if p.next_branch_page is Some(_) {
      branch_controls.push(
        @rui.button(
          variant=Ghost,
          on_click=emit(MoreBranches),
          disabled=busy,
          text(
            "Load more branches", "加载更多分支", "載入更多分支", "ブランチをさらに読み込む",
            "Cargar más ramas",
          ),
        ),
      )
    }
    body.push(@html.div(class="picker-location-bar", branch_controls))
  }
  fn access_link(url : String, label : String) -> @html.Html {
    @html.a(
      class="github-detail-link",
      href=url,
      target=Blank,
      rel="noopener noreferrer",
      escape=true,
      attrs=@html.Attrs::build().on_click(event => {
        if model.is_desktop {
          event.prevent_default()
          open_external_link(dispatch, url)
        } else {
          @cmd.none
        }
      }),
      label,
    )
  }
  let access : Array[@html.Html] = []
  if p.partial {
    access.push(
      @html.span(
        text(
          "Some organizations require authorization.", "部分组织需要授权。",
          "部分組織需要授權。", "一部の組織には承認が必要です。",
          "Algunas organizaciones requieren autorización.",
        ),
      ),
    )
  } else if p.connected && p.authorize is Some(_) {
    access.push(
      @html.span(
        text(
          "Missing a repository?", "找不到仓库？", "找不到儲存庫？",
          "リポジトリが見つかりませんか？", "¿Falta un repositorio?",
        ),
      ),
    )
  }
  if p.authorize is Some(url) {
    access.push(
      access_link(
        url,
        text(
          "Manage organization access on GitHub", "在 GitHub 管理组织授权",
          "在 GitHub 管理組織授權", "GitHub で組織のアクセスを管理",
          "Gestionar el acceso de organizaciones en GitHub",
        ),
      ),
    )
  }
  if p.sso is Some(url) {
    access.push(
      access_link(
        url,
        text(
          "Authorize SSO", "授权单点登录", "授權單一登入", "SSO を承認",
          "Autorizar SSO",
        ),
      ),
    )
  }
  if !p.connected {
    access.push(refresh_button)
  }
  if !access.is_empty() {
    body.push(@html.div(class="picker-location-bar picker-subtitle", access))
  }
  if p.error is Some(error) {
    body.push(
      @html.div(
        class="picker-location-bar",
        attrs=@html.Attrs::build().role("alert"),
        error,
      ),
    )
  }
  let creating = p.busy is Some(Create(_, _, _))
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
  let title = @sidebar_messages.text(locale, ImportGithub)
  @rui.dialog(
    id="github-import-dialog",
    class="dialog-size-medium dialog-scroll-layout",
    show_close=!creating,
    closedby=if creating { "none" } else { "any" },
    close_label=text("Close", "关闭", "關閉", "閉じる", "Cerrar"),
    on_close=_ => emit(Close),
    on_cancel=emit(Close),
    attrs=@html.Attrs::build().aria_labelledby("github-import-title"),
    [
      @rui.dialog_header([@rui.dialog_title(id="github-import-title", title)]),
      @html.div(class="picker-content dialog-scroll-body dialog-content", body),
      @rui.dialog_footer(class="picker-footer", [
        @html.div(
          class="picker-current-location",
          if p.selected is Some(repo) {
            [
              @html.span(class="picker-current-label", repo_label),
              @html.span(class="picker-current-path", repo.full_name),
            ]
          } else {
            []
          },
        ),
        @html.div(class="picker-actions", [
          @rui.button(
            variant=Outline,
            disabled=creating,
            on_click=emit(Close),
            text("Cancel", "取消", "取消", "キャンセル", "Cancelar"),
          ),
          @rui.button(
            disabled=busy || p.selected is None,
            on_click=emit(Confirm),
            caption,
          ),
        ]),
      ]),
    ],
  )
}
