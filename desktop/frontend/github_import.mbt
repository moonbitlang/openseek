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
  native_open : Bool
  loading_repos : Bool
  busy : GithubRequest?
  connected : Bool
  authorize : String?
  sso : String?
  partial : Bool
  login : String
  repos : Array[@github_types.Repository]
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
  Search(String)
  Owner(String)
  Select(@github_types.Repository)
  MoreBranches
  Branch(String)
  Confirm
  Received(String, GithubRequest, Result[Json, @cloud_client.Failure])
}

///|
fn GithubPicker::load(
  self : GithubPicker,
  request : GithubRequest,
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard model.account is Some(account) else { return (@cmd.none, model) }
  let cmd = @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result : Result[Json, @cloud_client.Failure] = Ok(
        request.fetch_cloud(account.token),
      ) catch {
        @cloud_client.RequestError(error) => Err(error)
        _ => Err(@cloud_client.Unreachable)
      }
      scheduler.add(
        dispatch(GithubImport(Received(self.dialog_id, request, result))),
      )
    })
    |> ignore
  })
  let picker = match request {
    Repositories(1) => { ..self, loading_repos: true, error: None, }
    Repositories(_) => { ..self, loading_repos: true, }
    _ => { ..self, busy: Some(request), error: None, }
  }
  (cmd, { ..model, github_import: Some(picker), })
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
  let rows : Array[@github_types.Repository] = values.map(v => {
    @json.from_json(v)
  })
  {
    ..self,
    connected,
    loading_repos: more,
    selected: if connected {
      self.selected
    } else {
      None
    },
    authorize: github_link(url),
    sso: match json {
      { "sso_url": url, .. } => github_link(url)
      _ if page > 1 => self.sso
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
      // The updated-at order can shift between pages.
      let seen = Set::from_array(self.repos.map(r => r.full_name))
      self.repos + rows.filter(r => !seen.contains(r.full_name))
    },
  }
}

///|
fn GithubPicker::fresh() -> GithubPicker {
  {
    dialog_id: @repo_uuid.mint(),
    native_open: false,
    loading_repos: false,
    busy: None,
    connected: false,
    authorize: None,
    sso: None,
    partial: false,
    login: "",
    repos: [],
    query: "",
    owner: "",
    selected: None,
    branches: [],
    next_branch_page: None,
    branch: "",
    creation_id: None,
    error: None,
  }
}

///|
fn update_github_picker(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  msg : GithubPickerMsg,
) -> (@cmd.Cmd, Model) {
  guard !model.is_domestic_web() && model.cloud_account() is Some(account) else {
    return (@cmd.none, model)
  }
  if msg is Show {
    if native_mobile_shell() {
      let picker = { ..GithubPicker::fresh(), native_open: true, }
      let (cmd, next) = picker.load(Repositories(1), dispatch, model)
      return (
        @cmd.batch([
          if @mobile_shell.owns(Transfers) {
            @cmd.none
          } else {
            @dialog.show("github-import-dialog")
          },
          cmd,
          dispatch(CloudConnectors(model.cloud.epoch, Refresh)),
        ]),
        next,
      )
    } else {
      let (cloud_cmd, cloud_draft) = switch_draft_to_cloud(dispatch, model)
      let opened = {
        ..cloud_draft,
        select_menu: Some(
          TrayProjectMenu(
            query="",
            github_open=true,
            owner_open=false,
            hover_seq=0,
          ),
        ),
      }
      let (gh_cmd, loaded) = ensure_github_picker_loaded(dispatch, opened)
      return (@cmd.batch([cloud_cmd, gh_cmd]), loaded)
    }
  }
  guard model.github_import is Some(p) else { return (@cmd.none, model) }
  fn save(p : GithubPicker) -> (@cmd.Cmd, Model) {
    let cmd = if model.select_menu is Some(TrayProjectMenu(..) | TrayBranchMenu) {
      position_session_tray_cmd()
    } else {
      @cmd.none
    }
    (cmd, { ..model, github_import: Some(p), })
  }
  match msg {
    Show => (@cmd.none, model)
    Close if p.busy is Some(Create(_, _, _)) => (@cmd.none, model)
    Close =>
      (
        @cmd.none,
        { ..model, github_import: Some({ ..p, native_open: false, }), },
      )
    Received(id, request, reply) => {
      guard id == p.dialog_id else { return (@cmd.none, model) }
      // Repository pages can arrive while loading branches or creating a chat.
      let p = match request {
        Repositories(_) => { ..p, loading_repos: false, }
        _ => { ..p, busy: None, }
      }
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
          Repositories(page) => {
            let next = p.list_reply(page, json)
            if next.loading_repos {
              next.load(Repositories(page + 1), dispatch, model)
            } else {
              let (cmd, saved) = save(next)
              if saved.select_menu is Some(TrayProjectMenu(..)) {
                (@cmd.batch([cmd, sync_session_tray_overlay_cmd()]), saved)
              } else {
                (cmd, saved)
              }
            }
          }
          Branches(repo, page) => {
            let result : @github_types.BranchPage = @json.from_json(json)
            let rows = result.branches.filter(b => b != repo.default_branch)
            let (cmd, saved) = save({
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
            if saved.select_menu is Some(TrayBranchMenu) {
              (@cmd.batch([cmd, sync_session_tray_overlay_cmd()]), saved)
            } else {
              (cmd, saved)
            }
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
    Refresh if p.loading_repos => (@cmd.none, model)
    Refresh => p.load(Repositories(1), dispatch, model)
    Search(query) =>
      save({ ..p, query, selected: None, branch: "", creation_id: None, })
    Owner(owner) =>
      save({ ..p, owner, selected: None, branch: "", creation_id: None, })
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
/// Fallback Web dialog used only by mobile shells that own `Sidebar` without
/// native `Transfers` (e.g. Android's drawer `From GitHub repository` action).
/// Desktop/Web leaves `native_open` false and uses the New Session tray menu.
fn github_import_dialog(
  dispatch : @cmd.Emit[Msg],
  state : @rabbita.Val[Model],
) -> @rabbita.Val[@html.Html] {
  let input = state.map(model => {
    guard !model.is_domestic_web() &&
      !@mobile_shell.owns(Transfers) &&
      model.github_import is Some(p) &&
      p.native_open else {
      return None
    }
    Some((model, p))
  })
  let emit = dispatch.map(m => GithubImport(m))
  let owner = @select.component(
    input.map(active => {
      guard active is Some((model, p)) && p.connected else { return None }
      Some(@select.Input::{
        label: github_text(
          model.locale,
          "Owner",
          "所有者",
          "擁有者",
          "所有者",
          "Propietario",
        ),
        selected: p.owner,
        choices: p
        .owners(model.locale)
        .map(pair => {
          let (value, label) = pair
          @select.Choice::{
            value,
            key: value,
            label,
            available: p.busy is None,
          }
        }),
      })
    }),
    id="github-import-owner",
    emit.map(value => Owner(value)),
  )
  let branch = @select.component(
    input.map(active => {
      guard active is Some((model, p)) && p.selected is Some(_) else {
        return None
      }
      Some(@select.Input::{
        label: github_branch_label(model.locale),
        selected: p.branch,
        choices: p.branches.map(value => @select.Choice::{
          value,
          key: value,
          label: value,
          available: p.busy is None,
        }),
      })
    }),
    id="github-import-branch",
    emit.map(value => Branch(value)),
  )
  input.view3(owner, branch, (active, owner, branch) => {
    guard active is Some((model, p)) else { return @html.nothing }
    github_import_view(dispatch, model, p, owner, branch)
  })
}

///|
fn github_branch_label(locale : @i18n.Locale) -> String {
  github_text(locale, "Branch", "分支", "分支", "ブランチ", "Rama")
}

///|
fn github_import_view(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  p : GithubPicker,
  owner : @html.Html,
  branch : @html.Html,
) -> @html.Html {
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
    disabled=busy || p.loading_repos,
    title=refresh,
    attrs=@html.Attrs::build().aria_label(refresh),
    on_click=emit(Refresh),
    @icons.icon(@icons.icon_sync),
  )
  let body : Array[@html.Html] = []
  if p.connected {
    let search = text(
      "Filter repositories", "筛选仓库", "篩選儲存庫", "リポジトリを絞り込む",
      "Filtrar repositorios",
    )
    body.push(
      @html.div(class="picker-location-bar", [
        owner,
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
    let repos = p.visible_repos()
    let rows = repos.map(r => {
      let selected = p.selected is Some(repo) && r.full_name == repo.full_name
      @ui.picker_row(
        r.full_name,
        @icons.icon(@icons.icon_github),
        Compact(emit(Select(r)), disabled=busy),
        selected~,
        attrs=@html.Attrs::build().aria_pressed(selected.to_string()),
      )
    })
    if rows.is_empty() && !p.loading_repos && p.error is None {
      rows.push(
        @project_picker.picker_empty(
          text(
            "No repositories found", "未找到仓库", "找不到儲存庫", "リポジトリが見つかりません",
            "No se encontraron repositorios",
          ),
        ),
      )
    }
    body.push(
      @project_picker.picker_list(
        repo_label,
        if p.loading_repos {
          loading
        } else {
          repos.length().to_string()
        },
        attrs=@html.Attrs::build().aria_label(repo_label),
        rows,
      ),
    )
  } else if p.authorize is Some(_) {
    body.push(
      @html.div(
        class="dialog-content",
        @connectors.view(
          dispatch.map(msg => CloudConnectors(model.cloud.epoch, msg)),
          model.cloud_connectors.for_server("github"),
          locale,
          cloud=true,
          disconnected="github",
        ),
      ),
    )
  } else if p.loading_repos {
    body.push(@project_picker.picker_empty(loading))
  }
  if p.selected is Some(_) {
    let branch_controls = [@html.span(github_branch_label(locale)), branch]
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
  @ui.management_dialog(
    id="github-import-dialog",
    title=Some(title),
    title_id="github-import-title",
    size=Medium,
    scroll=ScrollableBody,
    body_class="picker-content",
    show_close=!creating,
    closedby=if creating { "none" } else { "any" },
    close_label=text("Close", "关闭", "關閉", "閉じる", "Cerrar"),
    on_close=_ => emit(Close),
    on_cancel=emit(Close),
    footer=@rui.dialog_footer(class="picker-footer", [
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
    body,
  )
}
