///|
fn native_close(locale : @i18n.Locale) -> String {
  tray_text(locale, "Close", "关闭", "關閉", "閉じる", "Cerrar")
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
fn native_search(
  search : @grep_search.State,
  form : @mobile_shell.Form[Msg],
  locale : @i18n.Locale,
) -> Unit {
  let results = search.text_results(locale)
  form.field(
    "query",
    workspace_label(locale, "search"),
    results.query,
    value => FileEditor(Search(QueryChanged(value))),
    input="search",
  )
  if results.error is Some(error) {
    form.text(error, error=true)
  }
  for index, hit in results.hits {
    guard hit.ranges is [first, ..] else { continue }
    let line = hit.line_number
    let range = @common.Range(line, first.start_column, line, first.end_column)
    form.button(
      "hit:\{index}",
      "\{hit.path}:\{line}",
      FileEditor(SearchMatchSelected(path=hit.path, range~)),
      detail=hit.preview,
    )
  }
  if results.more {
    form.button("more", "…", FileEditor(Search(ShowMore)))
  }
}

///|
fn native_directory(
  form : @mobile_shell.Form[Msg],
  panel : @fileeditor.State,
  locale : @i18n.Locale,
) -> Unit {
  let directory = panel.highlighted.unwrap_or(@pathx.Relative::root())
  let crumbs = [("", "/")]
  let mut path = ""
  for part in directory.0.split("/") {
    if part.is_empty() {
      continue
    }
    path = if path.is_empty() {
      part.to_owned()
    } else {
      path + "/" + part.to_owned()
    }
    crumbs.push((path, path))
  }
  if !directory.is_root() {
    let parent = crumbs[crumbs.length() - 2].0
    form.button("up", "..", FileEditor(RevealDirectory(Relative(parent))))
  }
  form.picker(
    "directory",
    workspace_label(locale, "files"),
    directory.0,
    crumbs,
    path => FileEditor(RevealDirectory(Relative(path))),
  )
  if panel.directory_errors.get(directory) is Some(error) {
    form.text(error.text(locale), error=true)
  }
  if panel.children.get(directory) is Some(entries) {
    for entry in entries {
      if entry.is_dir {
        form.button(
          "dir:" + entry.path.0,
          entry.name + "/",
          FileEditor(RevealDirectory(entry.path)),
        )
      } else {
        form.button(
          "file:" + entry.path.0,
          entry.name,
          FileEditor(FileSelected(path=entry.path, name=entry.name)),
        )
      }
    }
  }
}

///|
fn native_history(
  form : @mobile_shell.Form[Msg],
  panel : @fileeditor.State,
) -> Unit {
  guard panel.git_graph is GitGraphReady(commits~, ..) else { return }
  for commit in commits {
    form.button(
      "commit:" + commit.id,
      commit.subject,
      FileEditor(GitCommitSelected(commit.id)),
      detail=@fileeditor.short_commit(commit.id) + " · " + commit.author,
    )
    if panel.git_commit_files is GitCommitFilesReady(commit=id, parent~, files~) &&
      id == commit.id {
      for file in files {
        let diff : @dock.GitHistoryDiff = {
          commit: id,
          parent,
          path: Relative(file.path),
          original_path: file.original_path.map(path => @pathx.Relative(path)),
          status: file.status,
          kind: file.kind,
        }
        form.button(
          "history:" + file.path,
          file.path,
          FileEditor(HistoricalFileSelected(diff)),
          detail=file.status,
        )
      }
    }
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
    form.button("back", native_close(locale), Github(CloseDetail))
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
/// Count bytes only up to the bridge limit, without encoding the entire file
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
test "native file snapshots cap UTF-8 bytes without splitting supplementary characters" {
  let prefix = "🌙".repeat(65535)
  assert_eq(native_capped(prefix + "🌙"), (prefix + "🌙", false))
  assert_eq(native_capped(prefix + "abc🌙"), (prefix + "abc", true))
  let (patch, clipped) = native_diff("old", "a".repeat(300000))
  assert_true(clipped && patch.length() == 262144)
}

///|
/// A single unified hunk. Trim the unchanged prefix and suffix before
/// materializing the patch. Both input sides are bounded independently.
fn native_diff(original : String, modified : String) -> (String, Bool) {
  let (left, clipped_left) = native_capped(original)
  let (right, clipped_right) = native_capped(modified)
  let a = left.split("\n").to_array()
  let b = right.split("\n").to_array()
  let mut start = 0
  while start < a.length() && start < b.length() && a[start] == b[start] {
    start += 1
  }
  let mut end_a = a.length()
  let mut end_b = b.length()
  while end_a > start && end_b > start && a[end_a - 1] == b[end_b - 1] {
    end_a -= 1
    end_b -= 1
  }
  let patch = StringBuilder()
  if end_a != start || end_b != start {
    let old_start = if end_a == start { start } else { start + 1 }
    let new_start = if end_b == start { start } else { start + 1 }
    patch.write_string(
      "@@ -\{old_start},\{end_a-start} +\{new_start},\{end_b-start} @@\n",
    )
    for i in start..<end_a {
      patch.write_string("-\{a[i]}\n")
    }
    for i in start..<end_b {
      patch.write_string("+\{b[i]}\n")
    }
  }
  let (content, clipped) = native_capped(patch.to_string())
  (content, clipped || clipped_left || clipped_right)
}

///|
priv enum NativeDocument {
  Text(String)
  Image(String)
  Diff(String, String)
  Binary(truncated~ : Bool)
}

///|
fn Model::native_viewer(
  self : Model,
  form : @mobile_shell.Form[Msg],
  tab : @dock.DockTab,
) -> Json {
  let locale = self.locale
  let panel = self.file_panel
  let (path, target, document) : (String, String?, NativeDocument) = match tab {
    File(path=file) => {
      guard panel.docs.get(file) is Some(doc) else { return Json::null() }
      let path = match self.workspace_relative(file) {
        Some(relative) => relative.0
        None =>
          match self.cloud_identity() {
            Some(Cloud(account~, session~)) =>
              match
                @resource.cloud_artifact_root(
                  @cloud.cloud_origin, account, session,
                ).bind(root => @resource.relative_to(file, root)) {
                Some(relative) if !relative.is_root() =>
                  @workspace_file_ref.artifact_display_path(relative.0)
                _ => file.path
              }
            _ => file.path
          }
      }
      let target = if self.workspace_file(file.to_string()) == Some(file) &&
        !(doc.state is TabDeleted) {
        Some(file.to_string())
      } else {
        None
      }
      let content : NativeDocument = match doc.state {
        TabLoading => return Json::null()
        TabReadFailed(error) => {
          form.text(error.text(locale), error=true)
          return Json::null()
        }
        TabUnavailable(error) => {
          form.text(error, error=true)
          return Json::null()
        }
        TabLoaded(content~, ..) => Text(content)
        TabDeleted => Text("")
        TabImage(url~, ..) => Image(url)
        TabOversized => Binary(truncated=true)
        _ => Binary(truncated=false)
      }
      let content = if doc.review
        is Some({ view_mode: ReviewDiff, baseline, .. }) &&
        content is Text(modified) {
        match baseline {
          ReviewContent(original) => NativeDocument::Diff(original, modified)
          ReviewMissing => Diff("", modified)
          ReviewLoading => return Json::null()
          ReviewFailed(message) => {
            form.text(message, error=true)
            return Json::null()
          }
          ReviewBinary => Binary(truncated=false)
          ReviewOversized => Binary(truncated=true)
        }
      } else {
        content
      }
      (path, target, content)
    }
    GitDiff(diff~) => {
      guard panel.history_docs.values().find_first(doc => doc.diff == diff)
        is Some(doc) else {
        return Json::null()
      }
      let content : NativeDocument = match (doc.original, doc.modified) {
        (HistoryBlobContent(a), HistoryBlobContent(b)) => Diff(a, b)
        (HistoryBlobMissing, HistoryBlobContent(b)) => Diff("", b)
        (HistoryBlobContent(a), HistoryBlobMissing) => Diff(a, "")
        (HistoryBlobLoading, _) | (_, HistoryBlobLoading) => return Json::null()
        (HistoryBlobError(error), _) | (_, HistoryBlobError(error)) => {
          form.text(error, error=true)
          return Json::null()
        }
        (HistoryBlobOversized, _) | (_, HistoryBlobOversized) =>
          Binary(truncated=true)
        _ => Binary(truncated=false)
      }
      (diff.path.0, None, content)
    }
    _ => return Json::null()
  }
  let ext = @common.Posix::extname(path).to_lower()
  let (kind, content, truncated) = match document {
    Text(text) => {
      let (value, clipped) = native_capped(text)
      (
        if ext == ".md" || ext == ".markdown" {
          "markdown"
        } else {
          "code"
        },
        Some(value),
        clipped,
      )
    }
    Diff(a, b) => {
      let (patch, clipped) = native_diff(a, b)
      ("diff", Some(patch), clipped)
    }
    Image(url) =>
      if url.length() > 256 * 1024 {
        ("image", None, true)
      } else {
        ("image", Some(url), false)
      }
    Binary(truncated~) => ("binary", None, truncated)
  }
  let language = if kind == "diff" {
    Some("diff")
  } else if document is Text(_) && !ext.is_empty() {
    Some(ext[1:].to_owned())
  } else {
    None
  }
  // Both file sources currently expose read-only viewer documents. Never
  // acknowledge an edit as a save when the owner has no write operation.
  {
    "path": path,
    "kind": kind,
    "language": language.map_or(Json::null(), Json::string),
    "content": content.map_or(Json::null(), Json::string),
    "truncated": truncated,
    "editable": false,
    "dirty": false,
    "conflict": null,
    "saveAction": null,
    "previewAction": if target is Some(file) &&
      self.cloud_identity() is Some(_) &&
      !file.has_prefix("openseek-cloud-artifact:") &&
      @fileeditor.is_html_file(path) {
      form.control(
        "preview",
        tray_text(
          locale, "Preview", "预览", "預覽", "プレビュー", "Vista previa",
        ),
        PreviewFile(file),
      )
    } else {
      Json::null()
    },
    "shareAction": if target is Some(file) && !self.is_domestic_web() {
      form.control(
        "share",
        tray_text(locale, "Share", "分享", "分享", "共有", "Compartir"),
        ShareFile(file),
      )
    } else {
      Json::null()
    },
    "downloadAction": if target is Some(file) {
      form.control(
        "download",
        tray_text(
          locale, "Download", "下载", "下載", "ダウンロード", "Descargar",
        ),
        DownloadFile(file),
        enabled=panel.download is None,
      )
    } else {
      Json::null()
    },
  }
}

///|
/// Reuse the capped document across chat deltas until its source or controls change.
fn Model::same_native_viewer(self : Model, previous : Model) -> Bool {
  let dock = self.dock_state()
  dock.active is Some(File(..) | GitDiff(..)) &&
  dock == previous.dock_state() &&
  self.locale == previous.locale &&
  self.github.checkout == previous.github.checkout &&
  self.jobs.owner == previous.jobs.owner &&
  self.file_panel.download == previous.file_panel.download &&
  self.file_panel.placement == previous.file_panel.placement &&
  physical_equal(self.file_panel.docs, previous.file_panel.docs) &&
  physical_equal(self.file_panel.history_docs, previous.file_panel.history_docs)
}

///|
fn Model::native_workspace_panel(self : Model) -> NativeSurface? {
  guard self.file_panel_visible() else { return None }
  let locale = self.locale
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  let dock = self.dock_state()
  let tabs : Array[Json] = []
  let mut title = workspace_label(locale, "workspace")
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
    if kind == "jobs" &&
      self.cloud_selected() &&
      !(self.jobs.owner is Some(Cloud(_, _))) {
      continue
    }
    launcher.push(form.control(kind, workspace_label(locale, kind), action))
  }
  let panel = self.file_panel
  let mut viewer = Json::null()
  match dock.active {
    Some(FilePicker) =>
      match panel.explorer_mode {
        ExplorerFiles => native_directory(form, panel, locale)
        ExplorerChanges => {
          native_changes(form, panel)
          native_history(form, panel)
        }
        ExplorerSearch => native_search(panel.search, form, locale)
      }
    Some(Github) => native_github(form, self.github, locale)
    Some(Jobs) => native_jobs(form, self.jobs, locale)
    Some(Workflows) => self.native_workflows(form)
    Some(File(..) | GitDiff(..) as tab) =>
      viewer = self.native_viewer(form, tab)
    _ => ()
  }
  let close = form.control("close", native_close(locale), CloseRightPanel)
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
      "close": close,
      "tabs": Json::array(tabs),
      "launcher": Json::array(launcher),
      "content": Json::array(form.items),
      "viewer": viewer,
      "confirmation": confirmation,
    },
  })
}
