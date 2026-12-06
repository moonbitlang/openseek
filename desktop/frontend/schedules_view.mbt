///|
fn schedule_status(
  locale : @i18n.Locale,
  status : @protocol.ScheduleRunStatus,
) -> @html.Html {
  match status {
    Running => @rui.badge(ui(locale, RunningLabel))
    Succeeded => @rui.badge(variant=Secondary, ui(locale, CompletedLabel))
    Failed(message) =>
      @rui.badge(
        variant=Destructive,
        style=[
          "height:auto;max-width:100%;white-space:normal;overflow-wrap:anywhere",
        ],
        "\{ui(locale, FailedLabel)}\{message}",
      )
    Stopped => @rui.badge(variant=Outline, ui(locale, StoppedLabel))
    TimedOut => @rui.badge(variant=Destructive, ui(locale, TimedOutLabel))
    Interrupted => @rui.badge(variant=Outline, ui(locale, InterruptedLabel))
  }
}

///|
/// Whether a one-time schedule's time has passed with nothing left to run.
/// Resume cannot revive it; a new time or Run now can.
fn schedule_finished(entry : @protocol.ScheduleEntry, now : Int64) -> Bool {
  !entry.enabled && entry.spec.timing is Once(at) && at <= now
}

///|
fn schedules_page(
  dispatch : @cmd.Emit[Msg],
  locale : @i18n.Locale,
  page : SchedulePage,
  device_name : String,
  projects : Array[@common.Uri],
) -> @html.Html {
  let emit = dispatch.map(msg => SchedulePage(msg))
  let now = schedule_client_now()
  let content : Array[@html.Html] = [
    @html.div(class="page-header", [
      @html.div(class="page-eyebrow", device_name),
    ]),
    @html.div(class="schedule-toolbar", [
      @rui.button(
        variant=Default,
        disabled=page.changing(),
        on_click=emit(New),
        ui(locale, NewSchedule),
      ),
      @rui.button(
        variant=Secondary,
        on_click=emit(Poll),
        ui(locale, RefreshLabel),
      ),
    ]),
  ]
  if page.error is Some(error) {
    content.push(
      @rui.alert(variant=Destructive, [@rui.alert_description(error)]),
    )
  }
  // A new schedule's form opens under the button that asked for it; an
  // edited schedule's form replaces that schedule's card.
  if page.form is Some(form) && form.id is None {
    content.push(schedule_form_view(emit, locale, page, projects, form))
  }
  if page.snapshot.entries.is_empty() {
    content.push(@rui.empty_description(ui(locale, EmptySchedules)))
  }
  for entry in page.snapshot.entries {
    if page.form is Some(form) && form.id == Some(entry.id) {
      content.push(schedule_form_view(emit, locale, page, projects, form))
    } else {
      content.push(schedule_entry_card(emit, locale, page, entry, now))
    }
  }
  for running in [true, false] {
    let title = if running {
      ui(locale, RunningLabel)
    } else {
      ui(locale, RunHistory)
    }
    let runs = page.snapshot.runs.filter(run => {
      (run.status is Running) == running
    })
    let section : Array[@html.Html] = [
      @html.h2(class="schedule-history-title", title),
    ]
    if runs.is_empty() {
      section.push(
        @rui.empty_description(
          if running {
            ui(locale, NoRunningTasks)
          } else {
            ui(locale, NoFinishedRuns)
          },
        ),
      )
    }
    for run in runs.rev_iter() {
      section.push(schedule_run_card(emit, locale, page, run))
    }
    content.push(
      @html.section(attrs=@html.Attrs::build().aria_label(title), section),
    )
  }
  @ui.dialog_page(class="schedules-page", content)
}

///|
fn schedule_entry_card(
  emit : @cmd.Emit[SchedulePageMsg],
  locale : @i18n.Locale,
  page : SchedulePage,
  entry : @protocol.ScheduleEntry,
  now : Int64,
) -> @html.Html {
  let running = page.snapshot.runs.any(run => {
    run.schedule_id == entry.id && run.status is Running
  })
  let finished = schedule_finished(entry, now)
  let timing = match entry.spec.timing {
    Every(minutes) => schedule_interval_text(locale, minutes)
    Once(at) => "\{ui(locale, OnceLabel)}\{schedule_time(locale~, at)}"
  }
  let state = if entry.run_requested {
    @rui.badge(ui(locale, QueuedLabel))
  } else {
    match entry.next_at {
      Some(at) =>
        @html.text("\{ui(locale, NextLabel)}\{schedule_time(locale~, at)}")
      None =>
        if entry.enabled {
          @rui.badge(variant=Secondary, ui(locale, WaitingLabel))
        } else if finished {
          @rui.badge(variant=Outline, ui(locale, FinishedStatus))
        } else {
          @rui.badge(variant=Outline, ui(locale, PausedStatus))
        }
    }
  }
  let actions = if page.confirm_delete == Some(entry.id) {
    @html.div(class="schedule-confirm", [
      @html.p(schedule_delete_question(locale, entry.spec.name)),
      @html.div(class="schedule-toolbar", [
        @rui.button(
          variant=Secondary,
          on_click=emit(CancelDelete),
          ui(locale, CancelLabel),
        ),
        @rui.button(
          variant=Destructive,
          disabled=page.changing(),
          on_click=emit(Action(entry.id, Delete)),
          ui(locale, DeleteLabel),
        ),
      ]),
    ])
  } else {
    @html.div(class="schedule-toolbar", [
      @rui.button(
        variant=Secondary,
        disabled=page.changing() || running || entry.run_requested,
        on_click=emit(Action(entry.id, Run)),
        ui(locale, RunNow),
      ),
      if entry.enabled {
        @rui.button(
          variant=Secondary,
          disabled=page.changing(),
          on_click=emit(Action(entry.id, Pause)),
          ui(locale, PauseLabel),
        )
      } else if finished {
        // A passed one-time schedule resumes only through a new time.
        @html.nothing
      } else {
        @rui.button(
          variant=Secondary,
          disabled=page.changing(),
          on_click=emit(Action(entry.id, Resume)),
          ui(locale, ResumeLabel),
        )
      },
      @rui.button(
        variant=Secondary,
        disabled=page.changing(),
        on_click=emit(Edit(entry.id)),
        ui(locale, EditLabel),
      ),
      if running {
        @rui.button(
          variant=Secondary,
          disabled=page.changing(),
          on_click=emit(Action(entry.id, Stop)),
          ui(locale, StopRun),
        )
      } else {
        @rui.button(
          variant=Secondary,
          disabled=page.changing(),
          on_click=emit(AskDelete(entry.id)),
          ui(locale, DeleteLabel),
        )
      },
    ])
  }
  @html.div(class="schedule-card schedule-panel card-surface", [
    @html.h2(entry.spec.name),
    @html.p(class="schedule-meta", [@html.text("\{timing} · "), state]),
    @html.p(
      class="schedule-meta",
      entry.spec.workspace.unwrap_or(ui(locale, AutomaticDirectory)),
    ),
    @html.p(class="schedule-task", entry.spec.task),
    match entry.skipped {
      Some(skip) =>
        @html.p(class="schedule-meta", schedule_skip_text(locale, skip))
      None => @html.nothing
    },
    actions,
  ])
}

///|
fn schedule_run_card(
  emit : @cmd.Emit[SchedulePageMsg],
  locale : @i18n.Locale,
  page : SchedulePage,
  run : @protocol.ScheduleRun,
) -> @html.Html {
  // The log opens inside the run that asked for it, not at the top of the
  // page, where a run far down the history would show nothing happening.
  let log = match page.log {
    Some((path, text)) if path == run.log_path => Some(text)
    _ => None
  }
  @html.div(class="schedule-card schedule-panel card-surface", [
    @html.h3(run.name),
    @html.p(class="schedule-meta", [
      @html.text("\{schedule_time(locale~, run.started_at)} · "),
      schedule_status(locale, run.status),
    ]),
    @html.div(class="schedule-toolbar", [
      if run.status is Running {
        @rui.button(
          variant=Secondary,
          disabled=page.changing(),
          on_click=emit(Action(run.schedule_id, Stop)),
          ui(locale, StopRun),
        )
      } else {
        @html.nothing
      },
      @rui.button(
        variant=Secondary,
        on_click=emit(Open(run)),
        ui(locale, OpenSession),
      ),
      if log is Some(_) {
        @rui.button(
          variant=Secondary,
          on_click=emit(CloseLog),
          ui(locale, CloseLog),
        )
      } else {
        @rui.button(
          variant=Secondary,
          on_click=emit(Log(run.log_path)),
          ui(locale, ViewLog),
        )
      },
    ]),
    match log {
      Some(text) =>
        @html.div(
          class="schedule-log",
          attrs=@html.Attrs::build()
            .role("region")
            .aria_label(ui(locale, RunLog)),
          [
            @html.p(
              class="schedule-meta",
              "\{ui(locale, LogLabel)}\{run.log_path}",
            ),
            @html.pre(class="schedule-log-content", text),
          ],
        )
      None => @html.nothing
    },
  ])
}

///|
fn schedule_form_view(
  emit : @cmd.Emit[SchedulePageMsg],
  locale : @i18n.Locale,
  page : SchedulePage,
  projects : Array[@common.Uri],
  form : ScheduleForm,
) -> @html.Html {
  let workspace = form.workspace.unwrap_or("auto")
  let options = [
    @rui.native_select_option(value="auto", ui(locale, AutomaticallyCreate)),
  ]
  for project in projects {
    options.push(@rui.native_select_option(value=project.path, project.path))
  }
  fn field(id : String, label : UiMessage, control : @html.Html) -> @html.Html {
    @html.div(class="schedule-field", [
      @rui.label(for_=id, ui(locale, label)),
      control,
    ])
  }
  fn text_field(
    id : String,
    label : UiMessage,
    edit : (String) -> ScheduleField,
    value : String,
  ) -> @html.Html {
    field(
      id,
      label,
      @rui.input(
        id~,
        value~,
        attrs=@html.Attrs::build().data_set("focus-owner", ""),
        on_input=emit.map(value => Field(edit(value))),
      ),
    )
  }
  @html.div(class="schedule-form schedule-panel card-surface", [
    @html.h2(
      if form.id is Some(_) {
        ui(locale, EditSchedule)
      } else {
        ui(locale, NewSchedule)
      },
    ),
    text_field("schedule-name", NameLabel, value => Name(value), form.name),
    field(
      "schedule-workspace",
      WorkingDirectory,
      @rui.native_select(
        id="schedule-workspace",
        value=workspace,
        wrapper_style=["width:100%"],
        attrs=@html.Attrs::build().data_set("focus-owner", ""),
        on_change=emit.map(value => {
          Field(Workspace(if value == "auto" { None } else { Some(value) }))
        }),
        options,
      ),
    ),
    field(
      "schedule-task",
      TaskLabel,
      @rui.textarea(
        id="schedule-task",
        value=form.task,
        style=["--app-input-min-height:100px"],
        attrs=@html.Attrs::build().data_set("focus-owner", ""),
        on_input=emit.map(value => Field(Task(value))),
      ),
    ),
    @html.div(class="schedule-form-grid", [
      field(
        "schedule-timing",
        ScheduleLabel,
        @rui.native_select(
          id="schedule-timing",
          value=if form.once { "once" } else { "every" },
          wrapper_style=["width:100%"],
          attrs=@html.Attrs::build().data_set("focus-owner", ""),
          on_change=emit.map(value => Field(OneTime(value == "once"))),
          [
            @rui.native_select_option(value="every", ui(locale, EveryLabel)),
            @rui.native_select_option(value="once", ui(locale, OnceIn)),
          ],
        ),
      ),
      text_field(
        "schedule-minutes",
        MinutesLabel,
        value => Minutes(value),
        form.minutes,
      ),
      text_field(
        "schedule-timeout",
        TimeoutMinutes,
        value => Timeout(value),
        form.timeout,
      ),
    ]),
    text_field(
      "schedule-model",
      ModelDefault,
      value => Model(value),
      form.model,
    ),
    @html.div(class="schedule-toolbar", [
      @rui.button(
        variant=Default,
        disabled=page.changing(),
        on_click=emit(Save(false)),
        ui(locale, SaveSchedule),
      ),
      @rui.button(
        variant=Secondary,
        disabled=page.changing(),
        on_click=emit(Save(true)),
        ui(locale, SaveRunNow),
      ),
      @rui.button(
        variant=Secondary,
        on_click=emit(CloseForm),
        ui(locale, CancelLabel),
      ),
    ]),
  ])
}
