///|
#derive(Eq)
priv struct GithubImportContext {
  id : String
  host : @interop.ChannelId?
  epoch : Int32
}

///|
#derive(Eq)
priv struct GithubPicker {
  context : GithubImportContext
  native_open : Bool
  loading_repos : Bool
  busy : @protocol.GithubImportRequest?
  connected : Bool
  connector_id : String?
  authorize : String?
  sso : String?
  partial : Bool
  login : String
  repos : Array[@github_types.Repository]
  query : String
  owner : String
  step : PickerStep
  error : String?
}

///|
#derive(Eq)
priv enum PickerStep {
  Repositories
  LoadingBranches(@github_types.Repository)
  Branches(BranchSelection)
}

///|
#derive(Eq)
priv struct BranchSelection {
  repo : @github_types.Repository
  choices : Array[String]
  selected : String
  next_page : Int32?
}

///|
priv enum GithubPickerMsg {
  Show
  BackToRepositories
  Close
  Refresh
  Search(String)
  Owner(String)
  Select(@github_types.Repository)
  MoreBranches
  Branch(String)
  Confirm
  Received(
    GithubImportContext,
    @protocol.GithubImportRequest,
    Result[@protocol.GithubImportReply, @cloud_client.Failure],
  )
}

///|
fn PickerStep::repository(self : PickerStep) -> @github_types.Repository? {
  match self {
    Repositories => None
    LoadingBranches(repo) | Branches({ repo, .. }) => Some(repo)
  }
}

///|
fn commits_project(request : @protocol.GithubImportRequest) -> Bool {
  request is (Import(_, _) | Reopen(_))
}

///|
fn GithubPicker::importing(self : GithubPicker) -> Bool {
  self.busy is Some(request) && commits_project(request)
}

///|
fn GithubPicker::load(
  self : GithubPicker,
  request : @protocol.GithubImportRequest,
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  let context = self.context
  let cmd = @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result : Result[@protocol.GithubImportReply, @cloud_client.Failure] = Ok(
        match context.host {
          Some(channel) =>
            @interop.bridge_request(channel, @commands.github_import, request)
          None =>
            if model.account is Some(account) {
              fetch_cloud_github(request, account.token)
            } else {
              raise @cloud_client.RequestError(Unauthorized)
            }
        },
      ) catch {
        @cloud_client.RequestError(error) => Err(error)
        @json.JsonDecodeError(_) => Err(@cloud_client.Malformed)
        error if context.host is Some(_) =>
          Err(@cloud_client.RemoteMessage(@interop.bridge_error_text(error)))
        _ => Err(@cloud_client.Unreachable)
      }
      scheduler.add(dispatch(GithubImport(Received(context, request, result))))
    })
    |> ignore
  })
  let picker = match request {
    Repositories(1) => { ..self, loading_repos: true, error: None, }
    Repositories(_) => { ..self, loading_repos: true, }
    _ => { ..self, busy: Some(request), error: None, }
  }
  let pending_project_adoption = if commits_project(request) {
    Some(Importing(context))
  } else {
    model.pending_project_adoption
  }
  (cmd, { ..model, github_import: Some(picker), pending_project_adoption, })
}

///|
fn github_link(url : String) -> String? {
  if url.has_prefix("https://github.com/") {
    Some(url)
  } else {
    None
  }
}

///|
fn GithubPicker::matches_connector(
  self : GithubPicker,
  row : @protocol.ConnectorInfo,
) -> Bool {
  match self.context.host {
    Some(_) => self.connector_id == Some(row.id)
    None => row.skill == "github" && row.name == "github" && row.auth == "oauth"
  }
}

///|
fn GithubPicker::list_reply(
  self : GithubPicker,
  page : Int32,
  result : @protocol.GithubRepositoryPage,
) -> GithubPicker {
  let rows = result.repos
  {
    ..self,
    connected: result.connected,
    connector_id: result.connector_id,
    loading_repos: result.has_more,
    step: if result.connected {
      self.step
    } else {
      Repositories
    },
    authorize: result.authorize_url.bind(github_link),
    sso: match result.sso_url {
      Some(url) => github_link(url)
      None if page > 1 => self.sso
      None => None
    },
    login: result.login.unwrap_or(self.login),
    partial: result.partial || (page > 1 && self.partial),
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
fn GithubPicker::fresh(
  model : Model,
  host : @interop.ChannelId?,
) -> GithubPicker {
  {
    context: { id: @repo_uuid.mint(), host, epoch: model.cloud.epoch, },
    native_open: false,
    loading_repos: false,
    busy: None,
    connected: false,
    connector_id: None,
    authorize: None,
    sso: None,
    partial: false,
    login: "",
    repos: [],
    query: "",
    owner: "",
    step: Repositories,
    error: None,
  }
}

///|
fn update_github_picker(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  msg : GithubPickerMsg,
) -> (@cmd.Cmd, Model) {
  guard !model.is_domestic_web() else { return (@cmd.none, model) }
  if msg is Show {
    guard model.cloud_account() is Some(_) else { return (@cmd.none, model) }
    if native_mobile_shell() {
      let picker = { ..GithubPicker::fresh(model, None), native_open: true, }
      return picker.load(Repositories(1), dispatch, model)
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
  // Only lookups belong to the hover menu. A confirmed import can finish
  // after the menu closes, or after navigation supersedes the choice.
  if msg is Received(context, request, reply) && commits_project(request) {
    return finish_github_import(dispatch, model, context, reply)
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
    Close if p.importing() => (@cmd.none, model)
    Close => (@cmd.none, { ..model, github_import: None, })
    Received(context, request, reply) => {
      guard context == p.context else { return (@cmd.none, model) }
      // Repository pages can arrive while loading branches or importing a project.
      let p = match request {
        Repositories(_) => { ..p, loading_repos: false, }
        _ => { ..p, busy: None, }
      }
      match (request, reply) {
        (Repositories(page), Ok(Repositories(result))) => {
          let next = p.list_reply(page, result)
          if !next.connected &&
            next.authorize is Some(_) &&
            model.connector_panel(context.host) is Some((owner, _)) {
            let (position, saved) = save(next)
            (
              @cmd.batch([position, dispatch(Connectors(owner, Refresh))]),
              saved,
            )
          } else if next.loading_repos {
            next.load(Repositories(page + 1), dispatch, model)
          } else {
            save(next)
          }
        }
        (Branches(_, 1), Ok(Project(project))) =>
          open_github_project(dispatch, model, context.host, project)
        (Branches(repo, 1), Ok(Detached)) if context.host is Some(_) =>
          p.load(Reopen(repo), dispatch, model)
        (Branches(_, page), Ok(Branches(result))) => {
          let (repo, choices, selected) = match p.step {
            LoadingBranches(repo) =>
              (repo, [repo.default_branch], repo.default_branch)
            Branches(selection) =>
              (selection.repo, selection.choices, selection.selected)
            Repositories => return save(p)
          }
          let rows = result.branches.filter(b => b != repo.default_branch)
          save({
            ..p,
            step: Branches({
              repo,
              selected,
              choices: choices + rows,
              next_page: if result.has_more {
                Some(page + 1)
              } else {
                None
              },
            }),
          })
        }
        _ =>
          save({
            ..p,
            step: if request is Branches(_, 1) {
              Repositories
            } else {
              p.step
            },
            error: Some(github_reply_error(model.locale, reply)),
            sso: match reply {
              Ok(Failed(403, Some(url))) => github_link(url)
              _ => p.sso
            },
          })
      }
    }
    _ if p.busy is Some(_) => (@cmd.none, model)
    BackToRepositories => save({ ..p, step: Repositories, error: None, })
    Refresh if p.loading_repos => (@cmd.none, model)
    Refresh => p.load(Repositories(1), dispatch, model)
    Search(query) => save({ ..p, query, step: Repositories, })
    Owner(owner) => save({ ..p, owner, step: Repositories, })
    Select(repo) =>
      { ..p, step: LoadingBranches(repo), sso: None, }.load(
        Branches(repo.full_name, 1),
        dispatch,
        model,
      )
    Branch(branch) => {
      guard p.step is Branches(selection) && selection.choices.contains(branch) else {
        return (@cmd.none, model)
      }
      save({ ..p, step: Branches({ ..selection, selected: branch, }), })
    }
    MoreBranches => {
      guard p.step is Branches({ repo, next_page: Some(page), .. }) else {
        return (@cmd.none, model)
      }
      p.load(Branches(repo.full_name, page), dispatch, model)
    }
    Confirm => {
      guard p.step is Branches({ repo, selected, .. }) else {
        return (@cmd.none, model)
      }
      p.load(Import(repo.full_name, selected), dispatch, model)
    }
  }
}

///|
fn github_reply_error(
  locale : @i18n.Locale,
  reply : Result[@protocol.GithubImportReply, @cloud_client.Failure],
) -> String {
  match reply {
    Err(failure) => github_failure(locale, failure)
    Ok(Failed(status, _)) => github_failure(locale, Http(status))
    _ => github_failure(locale, Malformed)
  }
}

///|
fn finish_github_import(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  context : GithubImportContext,
  reply : Result[@protocol.GithubImportReply, @cloud_client.Failure],
) -> (@cmd.Cmd, Model) {
  guard context.host is Some(_) || context.epoch == model.cloud.epoch else {
    return (@cmd.none, model)
  }
  let current = model.pending_project_adoption == Some(Importing(context))
  let model = if current {
    { ..model, pending_project_adoption: None, }
  } else {
    model
  }
  let picker = model.github_import.filter(p => p.context == context)
  if reply is Ok(Project(project)) {
    if current {
      return open_github_project(dispatch, model, context.host, project)
    }
    // Navigation superseded this import. Retire only its own picker.
    let model = if picker is Some(_) {
      { ..model, github_import: None, }
    } else {
      model
    }
    return if context.host is None {
      update_cloud(dispatch, @cloud.Refresh, model)
    } else {
      (@cmd.none, model)
    }
  }
  let message = github_reply_error(model.locale, reply)
  let model = if picker is Some(p) {
    {
      ..model,
      github_import: Some({
        ..p,
        step: if p.step is LoadingBranches(_) {
          Repositories
        } else {
          p.step
        },
        busy: None,
        error: Some(message),
      }),
    }
  } else {
    model
  }
  // A delayed hover dismissal can remove the inline error at any time.
  model.notify_error(dispatch, message)
}

///|
fn open_github_project(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  host : @interop.ChannelId?,
  project : @workspace_types.Project,
) -> (@cmd.Cmd, Model) {
  let closed = { ..model, github_import: None, select_menu: None, }
  let id = project.id.0
  if host is Some(channel) {
    guard Workspace::from_project(channel, project) is Some(target) else {
      return closed.notify_error(
        dispatch,
        github_failure(model.locale, Malformed),
      )
    }
    return open_registered_project(dispatch, closed, channel, target)
  }
  guard closed.cloud_account() is Some(account) else {
    return (@cmd.none, closed)
  }
  let (refresh, next) = update_cloud(dispatch, @cloud.Refresh, {
    ..closed,
    cloud: closed.cloud.with_project(project),
  })
  let (open, next) = update_msg(
    dispatch,
    NewCloudProjectChat(account, id),
    next,
  )
  (@cmd.batch([refresh, open]), next)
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
    Http(_) | Malformed =>
      github_text(
        locale, "GitHub request failed. Try again.", "GitHub 请求失败，请重试。",
        "GitHub 請求失敗，請重試。", "GitHub へのリクエストに失敗しました。もう一度お試しください。",
        "Falló la solicitud a GitHub. Inténtalo de nuevo.",
      )
    _ => failure.text(locale)
  }
}

///|
fn github_branch_label(locale : @i18n.Locale) -> String {
  github_text(locale, "Branch", "分支", "分支", "ブランチ", "Rama")
}

///|
test "Cloud import requires the GitHub skill's OAuth server" {
  let picker = GithubPicker::fresh(test_model(), None)
  let row : @protocol.ConnectorInfo = {
    id: "cloud:7",
    name: "github",
    skill: "github",
    source: "github",
    auth: "oauth",
    connected: false,
    error: None,
  }
  assert_true(picker.matches_connector(row))
  assert_false(picker.matches_connector({ ..row, skill: "notes", }))
  assert_false(picker.matches_connector({ ..row, name: "notes", }))
  assert_false(picker.matches_connector({ ..row, auth: "helper", }))
}

///|
test "GitHub branch pagination keeps the choice until the repository changes" {
  let dispatch = test_dispatch()
  let model = test_model()
  let picker = GithubPicker::fresh(model, Some(Local))
  let repo : @github_types.Repository = {
    full_name: "org/one",
    owner: "org",
    owner_type: "Organization",
    default_branch: "main",
  }
  fn step(model, msg) {
    update_github_picker(dispatch, model, msg).1
  }
  fn page(number, branches, more) -> GithubPickerMsg {
    Received(
      picker.context,
      Branches(repo.full_name, number),
      Ok(Branches({ branches, has_more: more, })),
    )
  }
  let opened = step({ ..model, github_import: Some(picker), }, Select(repo))
  let first = step(opened, page(1, ["main", "dev"], true))
  let next = step(step(first, Branch("dev")), MoreBranches)
  let loaded = step(next, page(2, ["release"], false))
  guard loaded.github_import is Some({ step: Branches(selection), .. }) else {
    fail("missing branches")
  }
  assert_eq(selection.choices, ["main", "dev", "release"])
  assert_eq(selection.selected, "dev")
  assert_eq(selection.next_page, None)
  for
    msg in [GithubPickerMsg::BackToRepositories, Search("new"), Owner("other")] {
    let cleared = step(loaded, msg)
    assert_true(cleared.github_import is Some({ step: Repositories, .. }))
    assert_true(step(cleared, Confirm).pending_project_adoption is None)
  }
}
