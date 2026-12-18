///|
fn native_link(
  form : @mobile_shell.Form[Msg],
  title : String,
  url : String,
) -> Unit {
  form.items.push({ "kind": "link", "title": title, "url": url })
}

///|
fn native_changes(
  form : @mobile_shell.Form[Msg],
  panel : @fileeditor.State,
) -> Unit {
  if panel.git_graph is GitGraphReady(repository=true, snapshot~, ..) {
    form.text(
      snapshot.branch.unwrap_or("HEAD"),
      detail=snapshot.head.map_or("", @fileeditor.short_commit),
    )
  } else if panel.git_graph is GitGraphFailed(message) {
    form.text(message, error=true)
  }
  match panel.changes {
    ChangeListReady(files~, ..) =>
      for file in files {
        form.button(
          "file:" + file.path.0,
          file.path.0,
          FileEditor(ChangedFileSelected(file)),
          detail=file.index_status + file.worktree_status,
          enabled=!(file.kind is (ChangeSubmodule | ChangeSymlink)) &&
            !file.path.0.has_suffix("/"),
        )
      }
    ChangeListFailed(message) => form.text(message, error=true)
    _ => ()
  }
}

///|
fn Model::native_overview(self : Model) -> NativeSurface? {
  guard self.overview_open && self.transcript_slot() is Some(_) else {
    return None
  }
  let locale = self.locale
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  form.navigation(
    tray_text(locale, "Overview", "概览", "概覽", "概要", "Resumen"),
    native_close(locale),
    CloseOverview,
  )
  form.section(workspace_label(locale, "changes"))
  let owner = self.dock_owner()
  let conversation = if self.cloud_selected() {
    None
  } else {
    self.active_conversation()
  }
  let checkout = conversation.bind(conv => conv.overview_checkout())
  if checkout is Some(info) {
    let detail = info.diff.map_or("", diff => {
      "\{diff.files} · +\{diff.added} −\{diff.removed}"
    })
    form.text(info.branch, detail~)
    if info.pull_request is Some(pr) {
      native_link(form, "#\{pr.number} \{pr.title}", pr.url)
    }
  }
  if self.file_panel.owner == Some(owner) {
    native_changes(form, self.file_panel)
  }
  match self.changes.phase_for(owner) {
    Loaded(artifacts) | Reloading(artifacts) =>
      for artifact in artifacts {
        let title = self.changes
          .summary(artifact.url, owner~)
          .map_or(artifact.url, pr => "#\{pr.number} \{pr.title}")
        if !(checkout is Some({ pull_request: Some(pr), .. }) &&
          pr.url == artifact.url) {
          native_link(form, title, artifact.url)
        }
        form.button(
          "remove:" + artifact.url,
          tray_text(locale, "Remove", "移除", "移除", "削除", "Eliminar"),
          Changes(Remove(owner, artifact)),
          detail=title,
          danger=true,
          enabled=!self.changes.removing.contains(artifact),
        )
      }
    CheckFailed(error) => form.text(error, error=true)
    _ => ()
  }
  if self.changes.conversation == Some(owner) &&
    self.changes.remove_error is Some(error) {
    form.text(error, error=true)
  }
  if conversation is Some(conv) {
    form.section(
      tray_text(
        locale, "Background tasks", "后台任务", "背景任務", "バックグラウンドタスク",
        "Tareas en segundo plano",
      ),
    )
    let tasks = self.overview_tasks(conv)
    let jobs = tasks.map_or([], tasks => tasks.jobs.map(job => job.command))
    let children = tasks.map_or([], tasks => tasks.subagents)
    let jobs_label = workspace_label(locale, "jobs")
    let workflows_label = workspace_label(locale, "workflows")
    form.text("\{jobs_label} · \{jobs.length()}", detail=jobs.join("\n"))
    form.text(
      "\{workflows_label} · \{children.length()}",
      detail=children.join("\n"),
    )
    form.button("jobs", jobs_label, JobsRequested)
    form.button("workflows", workflows_label, WorkflowsRequested)
  }
  Some({ form, fields: { "items": Json::array(form.items) }, })
}
