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
fn schedule_scroll_attrs() -> @html.Attrs {
  @html.Attrs::build().on_scroll(event => {
    if event.current_target().to_option() is Some(target) &&
      target.to_element() is Some(scroll) {
      let scrolled = scroll.get_scroll_top() > 0.0
      if scrolled != scroll.has_attribute("data-scrolled") {
        if scrolled {
          scroll.set_attribute("data-scrolled", "")
        } else {
          scroll.remove_attribute("data-scrolled")
        }
      }
    }
    @cmd.none
  })
}

///|
fn schedules_page(
  dispatch : @cmd.Emit[Msg],
  locale : @i18n.Locale,
  page : SchedulePage,
  projects : Array[@common.Uri],
) -> @html.Html {
  let emit = dispatch.map(msg => SchedulePage(msg))
  match page.form {
    Some(form) => schedule_form_page(emit, locale, page, projects, form)
    None => schedules_overview_page(emit, locale, page)
  }
}

///|
fn schedules_overview_page(
  emit : @cmd.Emit[SchedulePageMsg],
  locale : @i18n.Locale,
  page : SchedulePage,
) -> @html.Html {
  let now = schedule_client_now()
  let running_runs = page.snapshot.runs.filter(run => run.status is Running)
  let finished_runs = page.snapshot.runs.filter(run => !(run.status is Running))
  let entries = page.snapshot.entries
  let summary : Array[@html.Html] = []
  if !entries.is_empty() {
    summary.push(
      @html.span(
        class="schedules-summary-count",
        schedules_count_text(locale, entries.length()),
      ),
    )
  }
  if !running_runs.is_empty() {
    summary.push(
      @html.span(class="schedules-live-pill", [
        @html.span(
          class="schedules-live-dot",
          attrs=@html.Attrs::build().aria_hidden("true"),
          "",
        ),
        @html.span(schedules_running_count_text(locale, running_runs.length())),
      ]),
    )
  }
  let topbar = @html.div(class="schedules-bar", [
    @html.div(class="schedules-bar-inner schedules-overview-width", [
      @html.div(class="schedules-bar-summary", summary),
      @html.div(class="schedules-bar-actions", [
        @rui.button(variant=Ghost, size=Sm, on_click=emit(Poll), [
          @icons.icon(@icons.icon_sync),
          @html.span(ui(locale, RefreshLabel)),
        ]),
        @rui.button(
          variant=Default,
          size=Sm,
          disabled=page.changing(),
          on_click=emit(New),
          [@icons.icon(@icons.icon_add), @html.span(ui(locale, NewSchedule))],
        ),
      ]),
    ]),
  ])
  let content : Array[@html.Html] = []
  if page.error is Some(error) {
    content.push(
      @rui.alert(variant=Destructive, [@rui.alert_description(error)]),
    )
  }
  if !running_runs.is_empty() {
    let title = ui(locale, RunningLabel)
    let rows : Array[@html.Html] = []
    for run in running_runs.rev_iter() {
      rows.push(schedule_run_row(emit, locale, page, run))
    }
    content.push(
      @html.section(
        class="schedules-section",
        attrs=@html.Attrs::build().aria_label(title),
        [
          @html.div(class="form-section-header", [
            @html.div(class="schedules-section-title", [
              @html.span(
                class="schedules-live-dot",
                attrs=@html.Attrs::build().aria_hidden("true"),
                "",
              ),
              @html.h2(title),
              @html.span(
                class="schedules-section-count",
                running_runs.length().to_string(),
              ),
            ]),
          ]),
          @html.div(class="schedules-list schedules-list-running", rows),
        ],
      ),
    )
  }
  if entries.is_empty() {
    content.push(
      @html.div(class="schedules-empty", [
        @html.div(
          class="schedules-empty-icon",
          attrs=@html.Attrs::build().aria_hidden("true"),
          [@icons.icon(@icons.icon_clockface)],
        ),
        @html.p(class="schedules-empty-text", ui(locale, EmptySchedules)),
      ]),
    )
  } else {
    let title = ui(locale, SchedulesSection)
    let rows : Array[@html.Html] = []
    for entry in entries {
      rows.push(schedule_entry_row(emit, locale, page, entry, now))
    }
    content.push(
      @html.section(
        class="schedules-section",
        attrs=@html.Attrs::build().aria_label(title),
        [
          @html.div(class="form-section-header", [
            @html.div(class="schedules-section-title", [
              @html.h2(title),
              @html.span(
                class="schedules-section-count",
                entries.length().to_string(),
              ),
            ]),
          ]),
          @html.div(class="schedules-list", rows),
        ],
      ),
    )
  }
  if !finished_runs.is_empty() {
    let title = ui(locale, RunHistory)
    let rows : Array[@html.Html] = []
    for run in finished_runs.rev_iter() {
      rows.push(schedule_run_row(emit, locale, page, run))
    }
    content.push(
      @html.section(
        class="schedules-section",
        attrs=@html.Attrs::build().aria_label(title),
        [
          @html.div(class="form-section-header", [
            @html.div(class="schedules-section-title", [
              @html.h2(title),
              @html.span(
                class="schedules-section-count",
                finished_runs.length().to_string(),
              ),
            ]),
          ]),
          @html.div(class="schedules-list", rows),
        ],
      ),
    )
  }
  @html.section(class="schedules-page", [
    topbar,
    @html.div(class="schedules-scroll", attrs=schedule_scroll_attrs(), [
      @html.div(class="schedules-container schedules-overview-width", content),
    ]),
  ])
}

///|
fn schedule_entry_row(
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
  let confirming = page.confirm_delete == Some(entry.id)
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
  let workspace_label = entry.spec.workspace.unwrap_or(
    ui(locale, AutomaticDirectory),
  )
  let meta_items : Array[@html.Html] = [
    @html.span(class="schedule-meta-item", [@html.text("\{timing} · "), state]),
    @html.span(
      class="schedule-meta-item schedule-meta-workspace",
      title=workspace_label,
      [
        @icons.icon(@icons.icon_folder),
        @html.span(class="schedule-meta-path", workspace_label),
      ],
    ),
  ]
  if entry.spec.model is Some(model_name) && !model_name.trim().is_empty() {
    meta_items.push(
      @html.span(class="schedule-meta-item schedule-meta-model", model_name),
    )
  }
  let head_actions = if confirming {
    @html.nothing
  } else {
    @html.div(class="schedule-row-actions", [
      @rui.button(
        variant=Outline,
        size=Sm,
        disabled=page.changing() || running || entry.run_requested,
        on_click=emit(Action(entry.id, Run)),
        [@icons.icon(@icons.icon_play), @html.span(ui(locale, RunNow))],
      ),
      if entry.enabled {
        @rui.button(
          variant=Ghost,
          size=Sm,
          disabled=page.changing(),
          on_click=emit(Action(entry.id, Pause)),
          ui(locale, PauseLabel),
        )
      } else if finished {
        // A passed one-time schedule resumes only through a new time.
        @html.nothing
      } else {
        @rui.button(
          variant=Ghost,
          size=Sm,
          disabled=page.changing(),
          on_click=emit(Action(entry.id, Resume)),
          ui(locale, ResumeLabel),
        )
      },
      @rui.button(
        variant=Ghost,
        size=Sm,
        disabled=page.changing(),
        on_click=emit(Edit(entry.id)),
        ui(locale, EditLabel),
      ),
      if running {
        @rui.button(
          variant=Destructive,
          size=Sm,
          disabled=page.changing(),
          on_click=emit(Action(entry.id, Stop)),
          ui(locale, StopRun),
        )
      } else {
        @rui.button(
          variant=Ghost,
          size=Sm,
          class="schedule-delete-button",
          disabled=page.changing(),
          on_click=emit(AskDelete(entry.id)),
          ui(locale, DeleteLabel),
        )
      },
    ])
  }
  let confirm_bar = if confirming {
    @html.div(class="schedule-confirm", [
      @html.p(
        class="schedule-confirm-text",
        schedule_delete_question(locale, entry.spec.name),
      ),
      @html.div(class="schedule-row-actions", [
        @rui.button(
          variant=Outline,
          size=Sm,
          on_click=emit(CancelDelete),
          ui(locale, CancelLabel),
        ),
        @rui.button(
          variant=Destructive,
          size=Sm,
          disabled=page.changing(),
          on_click=emit(Action(entry.id, Delete)),
          ui(locale, DeleteLabel),
        ),
      ]),
    ])
  } else {
    @html.nothing
  }
  @html.div(class="schedule-row schedule-entry", [
    @html.div(class="schedule-entry-head", [
      @html.div(class="schedule-entry-title-group", [
        @html.h3(class="schedule-entry-name", entry.spec.name),
        @html.div(class="schedule-meta-row", meta_items),
      ]),
      head_actions,
    ]),
    @html.p(class="schedule-task", entry.spec.task),
    match entry.skipped {
      Some(skip) =>
        @html.div(class="schedule-skip", schedule_skip_text(locale, skip))
      None => @html.nothing
    },
    confirm_bar,
  ])
}

///|
fn schedule_run_row(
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
  @html.div(class="schedule-row schedule-run", [
    @html.div(class="schedule-run-head", [
      @html.div(class="schedule-run-info", [
        @html.h3(class="schedule-run-name", run.name),
        @html.div(class="schedule-run-meta", [
          @html.span(
            class="schedule-run-time",
            schedule_time(locale~, run.started_at),
          ),
          schedule_status(locale, run.status),
        ]),
      ]),
      @html.div(class="schedule-row-actions", [
        if run.status is Running {
          @rui.button(
            variant=Destructive,
            size=Sm,
            disabled=page.changing(),
            on_click=emit(Action(run.schedule_id, Stop)),
            ui(locale, StopRun),
          )
        } else {
          @html.nothing
        },
        @rui.button(
          variant=Outline,
          size=Sm,
          on_click=emit(Open(run)),
          ui(locale, OpenSession),
        ),
        if log is Some(_) {
          @rui.button(
            variant=Ghost,
            size=Sm,
            on_click=emit(CloseLog),
            ui(locale, CloseLog),
          )
        } else {
          @rui.button(
            variant=Ghost,
            size=Sm,
            on_click=emit(Log(run.log_path)),
            ui(locale, ViewLog),
          )
        },
      ]),
    ]),
    match log {
      Some(text) =>
        @html.div(
          class="schedule-log",
          attrs=@html.Attrs::build()
            .role("region")
            .aria_label(ui(locale, RunLog)),
          [
            @html.div(
              class="schedule-log-path",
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
fn schedule_form_row(
  id : String,
  label : String,
  control : @html.Html,
  desc? : String,
  stack~ : Bool = false,
) -> @html.Html {
  let text : Array[@html.Html] = [
    @html.label(for_=id, class="form-row-label", label),
  ]
  if desc is Some(desc) && !desc.is_empty() {
    text.push(@html.div(class="form-row-description", desc))
  }
  @html.div(class=if stack { "form-row stack" } else { "form-row" }, [
    @html.div(class="form-row-text", text),
    @html.div(class="form-row-controls", [control]),
  ])
}

///|
fn schedule_form_page(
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
  let form_title = if form.id is Some(_) {
    ui(locale, EditSchedule)
  } else {
    ui(locale, NewSchedule)
  }
  let header = @html.div(class="schedules-bar schedules-form-bar", [
    @html.div(class="schedules-bar-inner schedules-form-width", [
      @html.div(class="schedules-form-heading", [
        @rui.button(
          variant=Ghost,
          size=IconSm,
          on_click=emit(CloseForm),
          attrs=@html.Attrs::build().aria_label(ui(locale, BackLabel)),
          @icons.icon(@icons.icon_arrow_left),
        ),
        @html.h2(class="schedules-form-title", form_title),
      ]),
    ]),
  ])
  let body_nodes : Array[@html.Html] = []
  if page.error is Some(error) {
    body_nodes.push(
      @rui.alert(variant=Destructive, [@rui.alert_description(error)]),
    )
  }
  let details_section = @ui.form_section(ui(locale, DetailsSection), [
    schedule_form_row(
      "schedule-name",
      ui(locale, NameLabel),
      @rui.input(
        id="schedule-name",
        class="schedule-input",
        value=form.name,
        placeholder=ui(locale, NamePlaceholder),
        attrs=@html.Attrs::build().data_set("focus-owner", ""),
        on_input=emit.map(value => Field(Name(value))),
      ),
    ),
    schedule_form_row(
      "schedule-workspace",
      ui(locale, WorkingDirectory),
      @rui.native_select(
        id="schedule-workspace",
        class="schedule-select",
        value=workspace,
        wrapper_style=["width:100%"],
        attrs=@html.Attrs::build().data_set("focus-owner", ""),
        on_change=emit.map(value => {
          Field(Workspace(if value == "auto" { None } else { Some(value) }))
        }),
        options,
      ),
    ),
    schedule_form_row(
      "schedule-task",
      ui(locale, TaskLabel),
      @rui.textarea(
        id="schedule-task",
        class="schedule-textarea",
        value=form.task,
        placeholder=ui(locale, TaskPlaceholder),
        attrs=@html.Attrs::build().data_set("focus-owner", ""),
        on_input=emit.map(value => Field(Task(value))),
      ),
      stack=true,
    ),
  ])
  let execution_section = @ui.form_section(ui(locale, ExecutionSection), [
    schedule_form_row(
      "schedule-timing",
      ui(locale, ScheduleLabel),
      @rui.native_select(
        id="schedule-timing",
        class="schedule-select-compact",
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
    schedule_form_row(
      "schedule-minutes",
      ui(locale, MinutesLabel),
      @rui.input(
        id="schedule-minutes",
        class="schedule-input-number",
        value=form.minutes,
        attrs=@html.Attrs::build().data_set("focus-owner", ""),
        on_input=emit.map(value => Field(Minutes(value))),
      ),
    ),
    schedule_form_row(
      "schedule-timeout",
      ui(locale, TimeoutMinutes),
      @rui.input(
        id="schedule-timeout",
        class="schedule-input-number",
        value=form.timeout,
        attrs=@html.Attrs::build().data_set("focus-owner", ""),
        on_input=emit.map(value => Field(Timeout(value))),
      ),
    ),
    schedule_form_row(
      "schedule-model",
      ui(locale, ModelLabel),
      @rui.input(
        id="schedule-model",
        class="schedule-input",
        value=form.model,
        placeholder=ui(locale, ModelPlaceholder),
        attrs=@html.Attrs::build().data_set("focus-owner", ""),
        on_input=emit.map(value => Field(Model(value))),
      ),
      desc=ui(locale, ModelDescription),
    ),
  ])
  body_nodes.push(
    @html.div(class="form-layout", [details_section, execution_section]),
  )
  let footer = @html.div(class="schedules-form-footer", [
    @html.div(class="schedules-form-footer-inner schedules-form-width", [
      @rui.button(
        variant=Ghost,
        on_click=emit(CloseForm),
        ui(locale, CancelLabel),
      ),
      @rui.button(
        variant=Secondary,
        disabled=page.changing(),
        on_click=emit(Save(true)),
        ui(locale, SaveRunNow),
      ),
      @rui.button(
        variant=Default,
        disabled=page.changing(),
        on_click=emit(Save(false)),
        ui(locale, SaveSchedule),
      ),
    ]),
  ])
  @html.section(class="schedules-page schedules-page-form", [
    header,
    @html.div(class="schedules-scroll", attrs=schedule_scroll_attrs(), [
      @html.div(
        class="schedules-container schedules-form-width schedule-form",
        body_nodes,
      ),
    ]),
    footer,
  ])
}
