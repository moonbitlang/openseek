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
fn ScheduleForm::workspace_input(
  self : ScheduleForm,
  locale : @i18n.Locale,
  projects : Array[@common.Uri],
) -> @select.Input[String?] {
  let choices : Array[@select.Choice[String?]] = [
    {
      value: None,
      key: "auto",
      label: ui(locale, AutomaticallyCreate),
      available: true,
    },
  ]
  fn add(path : String) -> Unit {
    choices.push({ value: Some(path), key: path, label: path, available: true, })
  }
  for project in projects {
    add(project.path)
  }
  if self.workspace is Some(path) && !projects.any(p => p.path == path) {
    add(path)
  }
  { label: ui(locale, WorkingDirectory), selected: self.workspace, choices, }
}

///|
fn ScheduleForm::timing_input(
  self : ScheduleForm,
  locale : @i18n.Locale,
  compact~ : Bool = false,
) -> @select.Input[Bool] {
  {
    label: ui(locale, ScheduleLabel),
    selected: self.once,
    choices: [
      {
        value: false,
        key: "every",
        label: ui(locale, if compact { RepeatLabel } else { EveryLabel }),
        available: true,
      },
      {
        value: true,
        key: "once",
        label: ui(locale, if compact { OnceOnly } else { OnceIn }),
        available: true,
      },
    ],
  }
}

///|
fn schedules_page(
  dispatch : @cmd.Emit[Msg],
  state : @rabbita.Val[Model],
  locale : @rabbita.Val[@i18n.Locale],
) -> @rabbita.Val[@html.Html] {
  let emit = dispatch.map(msg => SchedulePage(msg))
  let page = state.map(model => model.schedules)
  let workspace = @select.component(
    state.map(model => {
      guard model.schedules.form is Some(form) &&
        model.schedules.owner is Some(Device(_)) else {
        return None
      }
      let projects = model
        .schedule_device()
        .map_or([], dev => dev.workspace_uris())
      Some(form.workspace_input(model.locale, projects))
    }),
    id="schedule-workspace",
    emit.map(path => Field(Workspace(path))),
  )
  let timing = @select.component(
    page.map2(locale, (page, locale) => {
      page.form.map(form => form.timing_input(locale))
    }),
    id="schedule-timing",
    class="schedule-select-compact",
    emit.map(once => Field(OneTime(once))),
  )
  page.view4(locale, workspace, timing, (page, locale, workspace, timing) => {
    match page.form {
      Some(form) =>
        schedule_form_page(emit, locale, page, form, workspace, timing)
      None => schedules_overview_page(emit, locale, page)
    }
  })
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
    @html.div(class="schedules-bar-inner", [
      @html.div(class="schedules-bar-summary", summary),
      @html.div(class="schedules-bar-actions", [
        @rui.button(variant=Ghost, on_click=emit(Poll), [
          @icons.icon(@icons.icon_sync),
          @html.span(ui(locale, RefreshLabel)),
        ]),
        @rui.button(
          variant=Default,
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
      @html.div(class="schedules-container", content),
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
  let confirming = page.confirm_delete == Some(entry.id)
  let timing = match entry.spec.timing {
    Every(minutes) => schedule_interval_text(locale, minutes)
    Once(at) => "\{ui(locale, OnceLabel)}\{schedule_time(locale~, at)}"
  }
  let label = schedule_state_text(locale, entry)
  let state = if entry.run_requested {
    @rui.badge(label)
  } else if entry.state is Active(..) {
    @html.text(label)
  } else {
    @rui.badge(variant=Outline, label)
  }
  let meta_items : Array[@html.Html] = [
    @html.span(class="schedule-meta-item", [@html.text("\{timing} · "), state]),
  ]
  if page.owner is Some(Device(_)) {
    let workspace_label = entry.spec.workspace.unwrap_or(
      ui(locale, AutomaticDirectory),
    )
    meta_items.push(
      @html.span(
        class="schedule-meta-item schedule-meta-workspace",
        title=workspace_label,
        [
          @icons.icon(@icons.icon_folder),
          @html.span(class="schedule-meta-path", workspace_label),
        ],
      ),
    )
  }
  if entry.spec.model is Some(model_name) && !model_name.is_blank() {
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
        disabled=page.changing() || running || entry.run_requested,
        on_click=emit(Action(entry.id, Run)),
        [@icons.icon(@icons.icon_play), @html.span(ui(locale, RunNow))],
      ),
      if entry.state is Active(..) {
        @rui.button(
          variant=Ghost,
          disabled=page.changing(),
          on_click=emit(Action(entry.id, Pause)),
          ui(locale, PauseLabel),
        )
      } else if schedule_can_resume(entry, now) {
        @rui.button(
          variant=Ghost,
          disabled=page.changing(),
          on_click=emit(Action(entry.id, Resume)),
          ui(locale, ResumeLabel),
        )
      } else {
        @html.nothing
      },
      @rui.button(
        variant=Ghost,
        disabled=page.changing(),
        on_click=emit(Edit(entry.id)),
        ui(locale, EditLabel),
      ),
      if running {
        @rui.button(
          variant=Destructive,
          disabled=page.changing(),
          on_click=emit(Action(entry.id, Stop)),
          ui(locale, StopRun),
        )
      } else {
        @rui.button(
          variant=Ghost,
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
    Some((path, _)) if Some(path) == run.log_path => page.log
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
            disabled=page.changing(),
            on_click=emit(Action(run.schedule_id, Stop)),
            ui(locale, StopRun),
          )
        } else {
          @html.nothing
        },
        @rui.button(
          variant=Outline,
          on_click=emit(Open(run)),
          ui(locale, OpenSession),
        ),
        if log is Some(_) {
          @rui.button(
            variant=Ghost,
            on_click=emit(CloseLog),
            ui(locale, CloseLog),
          )
        } else if run.log_path is Some(path) {
          @rui.button(
            variant=Ghost,
            on_click=emit(Log(path)),
            ui(locale, ViewLog),
          )
        } else {
          @html.nothing
        },
      ]),
    ]),
    match log {
      Some((path, text)) =>
        @html.div(
          class="schedule-log",
          attrs=@html.Attrs::build()
            .role("region")
            .aria_label(ui(locale, RunLog)),
          [
            @html.div(
              class="schedule-log-path",
              "\{ui(locale, LogLabel)}\{path}",
            ),
            @html.pre(class="schedule-log-content", text),
          ],
        )
      None => @html.nothing
    },
  ])
}

///|
fn schedule_form_page(
  emit : @cmd.Emit[SchedulePageMsg],
  locale : @i18n.Locale,
  page : SchedulePage,
  form : ScheduleForm,
  workspace : @html.Html,
  timing : @html.Html,
) -> @html.Html {
  let form_title = if form.id is Some(_) {
    ui(locale, EditSchedule)
  } else {
    ui(locale, NewSchedule)
  }
  let header = @html.div(class="schedules-bar schedules-form-bar", [
    @html.div(class="schedules-bar-inner", [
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
    @ui.form_row(for_="schedule-name", ui(locale, NameLabel), [
      @rui.input(
        id="schedule-name",
        class="form-input",
        value=form.name,
        placeholder=ui(locale, NamePlaceholder),
        attrs=@html.Attrs::build().data_set("focus-owner", ""),
        on_input=emit.map(value => Field(Name(value))),
      ),
    ]),
    if page.owner is Some(Device(_)) {
      @ui.form_row(for_="schedule-workspace", ui(locale, WorkingDirectory), [
        workspace,
      ])
    } else {
      @html.nothing
    },
    @ui.form_row(
      for_="schedule-task",
      ui(locale, TaskLabel),
      [
        @rui.textarea(
          id="schedule-task",
          class="schedule-textarea",
          value=form.task,
          placeholder=ui(locale, TaskPlaceholder),
          attrs=@html.Attrs::build().data_set("focus-owner", ""),
          on_input=emit.map(value => Field(Task(value))),
        ),
      ],
      stack=true,
    ),
  ])
  let execution_section = @ui.form_section(ui(locale, ExecutionSection), [
    @ui.form_row(for_="schedule-timing", ui(locale, ScheduleLabel), [timing]),
    @ui.form_row(for_="schedule-minutes", ui(locale, MinutesLabel), [
      @rui.input(
        id="schedule-minutes",
        class="form-input compact",
        value=form.minutes,
        attrs=@html.Attrs::build().data_set("focus-owner", ""),
        on_input=emit.map(value => Field(Minutes(value))),
      ),
    ]),
    @ui.form_row(for_="schedule-timeout", ui(locale, TimeoutMinutes), [
      @rui.input(
        id="schedule-timeout",
        class="form-input compact",
        value=form.timeout,
        attrs=@html.Attrs::build().data_set("focus-owner", ""),
        on_input=emit.map(value => Field(Timeout(value))),
      ),
    ]),
    @ui.form_row(
      for_="schedule-model",
      ui(locale, ModelLabel),
      [
        @rui.input(
          id="schedule-model",
          class="form-input",
          value=form.model,
          placeholder=ui(locale, ModelPlaceholder),
          attrs=@html.Attrs::build().data_set("focus-owner", ""),
          on_input=emit.map(value => Field(Model(value))),
        ),
      ],
      desc=ui(locale, ModelDescription),
    ),
  ])
  body_nodes.push(
    @html.div(class="form-layout", [details_section, execution_section]),
  )
  let footer = @html.div(class="schedules-form-footer", [
    @html.div(class="schedules-form-footer-inner", [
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
      @html.div(class="schedules-container schedule-form", body_nodes),
    ]),
    footer,
  ])
}
