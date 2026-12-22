///|
fn SchedulePage::native_form(
  self : SchedulePage,
  locale : @i18n.Locale,
  projects : Array[@common.Uri],
  selector : @source_selector.Input[ScheduleOwner],
) -> @mobile_shell.Form[Msg] {
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  fn text(key : UiMessage) -> String {
    ui(locale, key)
  }
  let enabled = !self.changing()
  form.navigation(
    text(ScheduledTasks),
    shell_text(locale, DismissLabel),
    CloseSchedules,
  )
  selector.picker(form, "source", owner => SchedulePage(SelectSource(owner)))
  if self.error is Some(error) {
    form.text(error, error=true)
  }
  if self.form is Some(draft) {
    form.section(
      text(if draft.id is Some(_) { EditSchedule } else { NewSchedule }),
    )
    form.field(
      "name",
      text(NameLabel),
      draft.name,
      value => SchedulePage(Field(Name(value))),
      enabled~,
    )
    if self.owner is Some(Device(_)) {
      let options = [("auto", text(AutomaticallyCreate))]
      for project in projects {
        options.push((project.path, project.path))
      }
      if draft.workspace is Some(path) &&
        !options.any(option => option.0 == path) {
        options.push((path, path))
      }
      form.picker(
        "workspace",
        text(WorkingDirectory),
        draft.workspace.unwrap_or("auto"),
        options,
        path => {
          SchedulePage(
            Field(Workspace(if path == "auto" { None } else { Some(path) })),
          )
        },
        enabled~,
      )
    }
    form.field(
      "task",
      text(TaskLabel),
      draft.task,
      value => SchedulePage(Field(Task(value))),
      input="multiline",
      enabled~,
    )
    form.section(text(ExecutionSection))
    form.picker(
      "timing",
      text(ScheduleLabel),
      if draft.once {
        "once"
      } else {
        "every"
      },
      [("every", text(EveryLabel)), ("once", text(OnceIn))],
      id => SchedulePage(Field(OneTime(id == "once"))),
      enabled~,
    )
    form.field(
      "minutes",
      text(MinutesLabel),
      draft.minutes,
      value => SchedulePage(Field(Minutes(value))),
      input="number",
      enabled~,
    )
    form.field(
      "timeout",
      text(TimeoutMinutes),
      draft.timeout,
      value => SchedulePage(Field(Timeout(value))),
      input="number",
      enabled~,
    )
    form.field(
      "model",
      text(ModelLabel),
      draft.model,
      value => SchedulePage(Field(Model(value))),
      detail=text(ModelDescription),
      enabled~,
    )
    form.button("save", text(SaveSchedule), SchedulePage(Save(false)), enabled~)
    form.button("saveRun", text(SaveRunNow), SchedulePage(Save(true)), enabled~)
    form.button("cancel", text(CancelLabel), SchedulePage(CloseForm))
    return form
  }
  form.button("refresh", text(RefreshLabel), SchedulePage(Poll))
  form.button("new", text(NewSchedule), SchedulePage(New), enabled~)
  let runs = self.snapshot.runs
  let running = runs.filter(run => run.status is Running)
  if !running.is_empty() {
    form.section(schedules_running_count_text(locale, running.length()))
    for run in running.rev_iter() {
      self.native_run(form, locale, run)
    }
  }
  let entries = self.snapshot.entries
  if entries.is_empty() {
    form.text(text(EmptySchedules))
  }
  let now = schedule_client_now()
  for entry in entries {
    let id = entry.id
    let active = running.any(run => run.schedule_id == id)
    let timing = match entry.spec.timing {
      Every(minutes) => schedule_interval_text(locale, minutes)
      Once(at) => text(OnceLabel) + schedule_time(locale~, at)
    }
    let state = schedule_state_text(locale, entry)
    form.section(entry.spec.name)
    let meta = [timing + " · " + state]
    if self.owner is Some(Device(_)) {
      meta.push(entry.spec.workspace.unwrap_or(text(AutomaticDirectory)))
    }
    if entry.spec.model is Some(model) {
      meta.push(model)
    }
    if entry.skipped is Some(reason) {
      meta.push(schedule_skip_text(locale, reason))
    }
    form.text(entry.spec.task, detail=meta.join("\n"))
    if self.confirm_delete == Some(id) {
      form.text(schedule_delete_question(locale, entry.spec.name))
      form.button("cancelDelete", text(CancelLabel), SchedulePage(CancelDelete))
      form.button(
        "delete:" + id,
        text(DeleteLabel),
        SchedulePage(Action(id, Delete)),
        enabled~,
        danger=true,
      )
      continue
    }
    form.button(
      "run:" + id,
      text(RunNow),
      SchedulePage(Action(id, Run)),
      enabled=enabled && !active && !entry.run_requested,
    )
    if entry.state is Active(..) {
      form.button(
        "pause:" + id,
        text(PauseLabel),
        SchedulePage(Action(id, Pause)),
        enabled~,
      )
    } else if schedule_can_resume(entry, now) {
      form.button(
        "resume:" + id,
        text(ResumeLabel),
        SchedulePage(Action(id, Resume)),
        enabled~,
      )
    }
    form.button("edit:" + id, text(EditLabel), SchedulePage(Edit(id)), enabled~)
    if active {
      form.button(
        "stop:" + id,
        text(StopRun),
        SchedulePage(Action(id, Stop)),
        enabled~,
        danger=true,
      )
    } else {
      form.button(
        "ask:" + id,
        text(DeleteLabel),
        SchedulePage(AskDelete(id)),
        enabled~,
        danger=true,
      )
    }
  }
  if runs.length() > running.length() {
    form.section(text(RunHistory))
    for run in runs.rev_iter() {
      if !(run.status is Running) {
        self.native_run(form, locale, run)
      }
    }
  }
  form
}

///|
fn SchedulePage::native_run(
  self : SchedulePage,
  form : @mobile_shell.Form[Msg],
  locale : @i18n.Locale,
  run : @protocol.ScheduleRun,
) -> Unit {
  let key = run.id
  let status = match run.status {
    Running => ui(locale, RunningLabel)
    Succeeded => ui(locale, CompletedLabel)
    Failed(message) => ui(locale, FailedLabel) + message
    Stopped => ui(locale, StoppedLabel)
    TimedOut => ui(locale, TimedOutLabel)
    Interrupted => ui(locale, InterruptedLabel)
  }
  form.text(
    run.name,
    detail=schedule_time(locale~, run.started_at) + " · " + status,
  )
  if run.status is Running {
    form.button(
      "stopRun:" + key,
      ui(locale, StopRun),
      SchedulePage(Action(run.schedule_id, Stop)),
      enabled=!self.changing(),
      danger=true,
    )
  }
  form.button("open:" + key, ui(locale, OpenSession), SchedulePage(Open(run)))
  guard run.log_path is Some(log_path) else { return }
  if self.log is Some((path, text)) && path == log_path {
    form.button("closeLog", ui(locale, CloseLog), SchedulePage(CloseLog))
    form.text(ui(locale, LogLabel) + log_path, detail=text)
  } else {
    form.button("log:" + key, ui(locale, ViewLog), SchedulePage(Log(log_path)))
  }
}
