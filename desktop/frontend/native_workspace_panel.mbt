///|
#derive(Eq)
priv enum WorkspaceSection {
  ExplorerSection(@fileeditor.ExplorerMode)
  GithubSection
  JobsSection
  WorkflowsSection
}

///|
#derive(Eq)
priv struct WorkspaceReturn {
  owner : @interop.ConversationIdentity
  from_file : WorkspaceSection?
  from_search : WorkspaceSection?
}

///|
fn Model::current_workspace_section(self : Model) -> WorkspaceSection? {
  guard self.file_panel_visible() else { return None }
  match self.dock_state().active {
    Some(FilePicker) => Some(ExplorerSection(self.file_panel.explorer_mode))
    Some(Github) => Some(GithubSection)
    Some(Jobs) => Some(JobsSection)
    Some(Workflows) => Some(WorkflowsSection)
    _ => None
  }
}

///|
fn Model::workspace_return_for_owner(self : Model) -> WorkspaceReturn {
  let owner = self.dock_owner()
  match self.workspace_return {
    Some(ret) if ret.owner == owner => ret
    _ => { owner, from_file: None, from_search: None, }
  }
}

///|
fn Model::record_file_open_origin(self : Model) -> Model {
  if !self.file_panel_visible() {
    return { ..self, workspace_return: None, }
  }
  match self.current_workspace_section() {
    Some(section) => {
      let ret = self.workspace_return_for_owner()
      { ..self, workspace_return: Some({ ..ret, from_file: Some(section), }), }
    }
    None => self
  }
}

///|
fn Model::record_workspace_section_request(
  self : Model,
  target : WorkspaceSection,
) -> Model {
  match target {
    ExplorerSection(ExplorerSearch) => {
      guard self.file_panel_visible() else {
        return { ..self, workspace_return: None, }
      }
      let ret = self.workspace_return_for_owner()
      let from_search = match self.current_workspace_section() {
        Some(ExplorerSection(ExplorerSearch)) => ret.from_search
        Some(section) => Some(section)
        None =>
          match ret.from_file {
            Some(ExplorerSection(ExplorerSearch)) => ret.from_search
            Some(section) => Some(section)
            None => None
          }
      }
      let next_return = from_search.map(prev => WorkspaceReturn::{
        owner: ret.owner,
        from_file: None,
        from_search: Some(prev),
      })
      { ..self, workspace_return: next_return, }
    }
    _ => { ..self, workspace_return: None, }
  }
}

///|
fn open_workspace_section(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  section : WorkspaceSection,
) -> (@cmd.Cmd, Model) {
  match section {
    ExplorerSection(mode) => open_explorer(dispatch, model, mode)
    GithubSection =>
      if model.is_domestic_web() {
        open_explorer(dispatch, model, ExplorerFiles)
      } else {
        (
          @cmd.none,
          { ..model, right_panel_open: true, right_panel_menu_open: false, }.with_dock_state(
            @dock.open_github(model.dock_state()),
          ),
        )
      }
    JobsSection =>
      (
        @cmd.none,
        { ..model, right_panel_open: true, right_panel_menu_open: false, }.with_dock_state(
          @dock.open_jobs(model.dock_state()),
        ),
      )
    WorkflowsSection =>
      (
        @cmd.none,
        { ..model, right_panel_open: true, right_panel_menu_open: false, }.with_dock_state(
          @dock.open_workflows(model.dock_state()),
        ),
      )
  }
}

///|
fn native_close(locale : @i18n.Locale) -> String {
  tray_text(locale, "Close", "关闭", "關閉", "閉じる", "Cerrar")
}

///|
fn native_back(locale : @i18n.Locale) -> String {
  tray_text(locale, "Back", "返回", "返回", "戻る", "Atrás")
}

///|
fn workspace_label(locale : @i18n.Locale, kind : String) -> String {
  match kind {
    "files" =>
      tray_text(locale, "Files", "文件", "檔案", "ファイル", "Archivos")
    "changes" =>
      tray_text(locale, "Changes", "更改", "變更", "変更", "Cambios")
    "search" =>
      tray_text(locale, "Search", "搜索", "搜尋", "検索", "Buscar")
    "github" => "GitHub"
    "jobs" =>
      tray_text(
        locale, "Jobs", "后台任务", "背景任務", "バックグラウンドジョブ",
        "Trabajos",
      )
    "workflows" =>
      tray_text(
        locale, "Workflows", "工作流", "工作流程", "ワークフロー", "Flujos de trabajo",
      )
    _ =>
      tray_text(
        locale, "Workspace", "工作区", "工作區", "ワークスペース", "Espacio de trabajo",
      )
  }
}

///|
fn Model::workspace_tab_kind(self : Model, tab : @dock.DockTab?) -> String {
  match tab {
    Some(FilePicker) =>
      match self.file_panel.explorer_mode {
        ExplorerFiles => "files"
        ExplorerChanges => "changes"
        ExplorerSearch => "search"
      }
    Some(File(path~)) if self.file_panel.docs.get(path)
      is Some({ review: Some({ view_mode: ReviewDiff, .. }), .. }) => "diff"
    Some(File(..)) => "file"
    Some(GitDiff(..)) => "diff"
    Some(Github) => "github"
    Some(Jobs) => "jobs"
    Some(Workflows) => "workflows"
    None | Some(Browser(..)) => "files"
  }
}

///|
fn native_github(
  form : @mobile_shell.Form[Msg],
  state : @github.State,
  locale : @i18n.Locale,
) -> Unit {
  if state.detail is Some(detail) {
    let item = detail.item
    native_link(form, "#\{item.number} \{item.title}", item.url)
    if detail.reply is Some(reply) {
      form.text(
        "\{reply.head} → \{reply.base}",
        detail="\{reply.state} · \{reply.changed_files} · +\{reply.additions} −\{reply.deletions}",
      )
    }
    if detail.error is Some(error) {
      form.text(error, error=true)
    }
    form.button(
      "checkout",
      tray_text(
        locale, "Check out", "检出", "簽出", "チェックアウト", "Cambiar de rama",
      ),
      Github(Checkout(detail.repository_url, item)),
      enabled=!state.checkout_busy() && !state.is_current(item),
    )
    return
  }
  for
    (id, group, kind, title) in [
      (
        "created",
        state.created,
        @github_types.CreatedByMe,
        tray_text(
          locale, "Created by me", "我创建的", "我建立的", "自分が作成",
          "Creadas por mí",
        ),
      ),
      ("open", state.all_open, @github_types.AllOpen, "Pull requests"),
      ("issues", state.issues, @github_types.Issues, "Issues"),
    ] {
    form.toggle(id, title, group.expanded, Github(Toggle(kind)))
    if !group.expanded {
      continue
    }
    if group.error is Some(message) {
      form.text(message, error=true)
    }
    guard group.reply is Some(reply) else { continue }
    for item in reply.items {
      let label = "#\{item.number} \{item.title}"
      if kind is Issues {
        native_link(form, label, item.url)
      } else {
        form.button(
          "\{id}:\{item.number}",
          label,
          Github(Select(reply.repository_url, item)),
          detail=item.author.unwrap_or(""),
        )
      }
    }
    if reply.has_more {
      form.button(
        "more:" + id,
        "…",
        Github(More(kind)),
        enabled=!group.loading,
      )
    }
  }
}

///|
fn native_jobs(
  form : @mobile_shell.Form[Msg],
  jobs : @jobs.State,
  locale : @i18n.Locale,
) -> Unit {
  if jobs.error is Some(error) {
    form.text(error, error=true)
  }
  for view in jobs.jobs {
    let job = view.job
    let title = job.description.unwrap_or(job.command)
    form.button(
      "job:\{job.generation}:\{job.id}",
      title,
      Jobs(Select(job.generation, job.id)),
      detail=job.id,
    )
    if jobs.selected == Some((job.generation, job.id)) {
      if jobs.read_error is Some(error) {
        form.text(error, error=true)
      }
      let (output, _) = native_capped(jobs.text)
      form.items.push({
        "kind": "document",
        "title": title,
        "detail": output,
        "copy": tray_text(
          locale, "Copy", "复制", "複製", "コピー", "Copiar",
        ),
        "value": output,
      })
    }
  }
  if jobs.next_offset is Some(_) {
    form.button("more", "…", Jobs(More), enabled=!jobs.listing)
  }
}

///|
fn Model::native_workflows(
  self : Model,
  form : @mobile_shell.Form[Msg],
) -> Unit {
  let owner = self.dock_owner()
  let items = match self.cloud_conversation() {
    Some(conv) => conv.items(self.locale)
    None => self.active_conversation().map_or([], conv => conv.messages)
  }
  let runs = self.active_conversation().map_or([], conv => conv.workflows) +
    @workflow.script_runs(owner.session(), items, self.jobs.jobs)
  for run in runs {
    form.section(run.title.unwrap_or(run.id))
    for row in run.ordered_rows() {
      let action : Msg = match owner {
        Cloud(..) => OpenCloudTranscriptChild(owner, row.child)
        Host(_) => OpenSessionHere(row.child)
      }
      form.button(
        "child:" + row.child,
        row.label,
        action,
        detail=row.status.unwrap_or(row.kind),
      )
    }
  }
}

///|
/// Count bytes only up to the bridge limit, without encoding the entire output
/// or cutting a UTF-16 surrogate pair in half.
fn native_capped(text : String) -> (String, Bool) {
  let limit = 256 * 1024
  if text.length() <= limit / 3 {
    return (text, false)
  }
  let mut bytes = 0
  let mut units = 0
  for ch in text {
    let code = ch.to_int()
    bytes += if code < 128 {
      1
    } else if code < 2048 {
      2
    } else if code < 65536 {
      3
    } else {
      4
    }
    if bytes > limit {
      return (text[:units].to_owned(), true)
    }
    units += if code < 65536 { 1 } else { 2 }
  }
  (text, false)
}

///|
test "native job output caps UTF-8 bytes without splitting supplementary characters" {
  let prefix = "🌙".repeat(65535)
  assert_eq(native_capped(prefix + "🌙"), (prefix + "🌙", false))
  assert_eq(native_capped(prefix + "abc🌙"), (prefix + "abc", true))
}

///|
fn native_workspace_search_placeholder(locale : @i18n.Locale) -> String {
  match locale {
    English => "Search files or code…"
    Spanish => "Buscar archivos o código…"
    SimplifiedChinese => "搜索工作区文件名或代码…"
    TraditionalChinese => "搜尋工作區檔案或程式碼…"
    Japanese => "ファイル名またはコードを検索…"
  }
}

///|
fn Model::native_workspace_launcher(
  self : Model,
  form : @mobile_shell.Form[Msg],
  active_kind~ : String,
  include_search~ : Bool = true,
) -> (Array[Json], String?) {
  let locale = self.locale
  let has_root = file_ctx(self).root() is Some(_)
  let changes_badge = match self.file_panel.changes {
    ChangeListReady(repository=true, files~, ..) if !files.is_empty() =>
      Some(files.length().to_string())
    _ => None
  }
  let launcher : Array[Json] = []
  for
    (kind, action) in [
      ("files", Msg::ExplorerRequested(ExplorerFiles)),
      ("changes", ExplorerRequested(ExplorerChanges)),
      ("search", ExplorerRequested(ExplorerSearch)),
      ("github", GithubRequested),
      ("jobs", JobsRequested),
      ("workflows", WorkflowsRequested),
    ] {
    if kind == "search" && (!include_search || !has_root) {
      continue
    }
    if kind == "github" && self.is_domestic_web() {
      continue
    }
    if kind == "jobs" &&
      self.cloud_selected() &&
      !(self.jobs.owner is Some(Cloud(_, _))) {
      continue
    }
    launcher.push(
      form.control(
        kind,
        workspace_label(locale, kind),
        action,
        selected=active_kind == kind,
        badge=if kind == "changes" { changes_badge.unwrap_or("") } else { "" },
      ),
    )
  }
  (launcher, changes_badge)
}

///|
fn Model::native_workspace_panel(self : Model) -> NativeSurface? {
  guard self.file_panel_visible() else { return None }
  let locale = self.locale
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  let dock = self.dock_state()
  let active_kind = self.workspace_tab_kind(dock.active)
  let tabs : Array[Json] = []
  let mut title = workspace_label(locale, active_kind)
  for index, tab in dock.tabs {
    let kind = self.workspace_tab_kind(Some(tab))
    let label = match tab {
      File(path~) => @resource.label(path)
      GitDiff(diff~) =>
        @fileeditor.basename(diff.path) +
        " · " +
        @fileeditor.short_commit(diff.commit)
      _ => workspace_label(locale, kind)
    }
    let active = dock.active == Some(tab)
    if active {
      title = label
    }
    let id = "tab:\{index}"
    let close = "close:\{index}"
    ignore(form.control(id, label, Dock(TabActivated(tab))))
    ignore(form.control(close, native_close(locale), Dock(TabClosed(tab))))
    tabs.push({
      "id": id,
      "label": label,
      "kind": kind,
      "active": active,
      "closeable": true,
      "closeAction": close,
    })
  }
  let (launcher, changes_badge) = self.native_workspace_launcher(
    form,
    active_kind~,
  )
  let search : Json = if active_kind == "search" &&
    file_ctx(self).root() is Some(_) {
    form.register_edit("searchQuery", query => {
      FileEditor(Search(@grep_search.QueryChanged(query)))
    })
    let submit = form.control(
      "searchSubmit",
      workspace_label(locale, "search"),
      FileEditor(Search(@grep_search.Submit)),
    )
    {
      "id": "searchQuery",
      "placeholder": native_workspace_search_placeholder(locale),
      "value": self.file_panel.search.query(),
      "submit": submit,
    }
  } else {
    Json::null()
  }
  let badge = if active_kind == "changes" && changes_badge is Some(count) {
    Json::string(count)
  } else {
    Json::null()
  }
  let list : Json = match dock.active {
    Some(FilePicker) =>
      self.file_panel.mobile_workspace_list(file_ctx(self), locale~, (
        id,
        label,
        msg,
        enabled,
      ) => ignore(form.control(id, label, FileEditor(msg), enabled~)))
    _ => Json::null()
  }
  match dock.active {
    Some(Github) => native_github(form, self.github, locale)
    Some(Jobs) => native_jobs(form, self.jobs, locale)
    Some(Workflows) => self.native_workflows(form)
    _ => ()
  }
  let close = form.control("close", native_back(locale), NavigateBackRightPanel)
  let actions : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  let confirmation = match self.github.checkout {
    Some({ phase: Confirming, .. } as checkout) =>
      checkout.native_confirmation(locale, (id, label, msg, danger) => {
        actions.control(id, label, Github(msg), danger~)
      })
    _ => Json::null()
  }
  Some({
    form: if confirmation is Null {
      form
    } else {
      actions
    },
    fields: {
      "title": Json::string(title),
      "section": Json::string(active_kind),
      "badge": badge,
      "search": search,
      "list": list,
      "close": close,
      "tabs": Json::array(tabs),
      "launcher": Json::array(launcher),
      "content": Json::array(form.items),
      "confirmation": confirmation,
    },
  })
}
