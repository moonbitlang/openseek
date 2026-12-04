// Workflows share one panel across live jobs and recorded sessions.

///|
/// What the panel can do: open a child's transcript. Root-owned, since
/// switching sessions allocates state in other packages.
pub(all) struct Actions {
  open_child : (String) -> @cmd.Cmd
}

///|
/// The panel body. Always rendered — CSS shows it only while its tab is
/// active — so the right panel's child order stays structural.
pub fn panel(
  locale~ : @i18n.Locale = English,
  runs : Array[Run],
  actions : Actions,
  notice? : String,
) -> @html.Html {
  if runs.is_empty() {
    return @html.div(class="workflow-panel workflow-panel-empty", [
      @html.p(
        class="workflow-empty",
        notice.unwrap_or(ui(locale, EmptyWorkflows)),
      ),
    ])
  }
  // Newest run first: the one a reader is most likely watching.
  let ordered = runs.copy()
  ordered.rev_in_place()
  @html.div(
    class="workflow-panel",
    attrs=@action_menu.content_attrs("workflow"),
    [
      ..if notice is Some(text) {
        [@html.p(text)]
      } else {
        []
      },
      ..ordered.map(run => run_view(locale~, run, actions)),
    ],
  )
}

///|
fn run_view(
  locale~ : @i18n.Locale = English,
  run : Run,
  actions : Actions,
) -> @html.Html {
  let rows = run.ordered_rows()
  let running = run.running() > 0 || run.parent_running
  let state = if run.closed {
    "finished"
  } else if running {
    "running"
  } else {
    "open"
  }
  let summary : Array[@html.Html] = [
    @html.span(class="workflow-run-id", run.title.unwrap_or(run.id)),
    @html.span(
      class="workflow-run-state workflow-run-state-\{state}",
      match locale {
        SimplifiedChinese =>
          if run.closed {
            "已结束"
          } else if running {
            "运行中"
          } else {
            "未结束"
          }
        TraditionalChinese =>
          if run.closed {
            "已結束"
          } else if running {
            "執行中"
          } else {
            "未結束"
          }
        Japanese =>
          if run.closed {
            "終了済み"
          } else if running {
            "実行中"
          } else {
            "未終了"
          }
        English => state
        Spanish =>
          if run.closed {
            "finalizado"
          } else if running {
            "en ejecución"
          } else {
            "abierto"
          }
      },
    ),
    @html.span(
      class="workflow-run-count",
      if run.title is Some(_) {
        match locale {
          English => "\{rows.length()} subagent\{plural(rows.length())}"
          Spanish => "\{rows.length()} subagente\{plural(rows.length())}"
          SimplifiedChinese => "\{rows.length()} 个子智能体"
          TraditionalChinese => "\{rows.length()} 個子代理程式"
          Japanese => "サブエージェント \{rows.length()}"
        }
      } else {
        match locale {
          SimplifiedChinese =>
            "子智能体 \{rows.length()}/\{run.child_count}"
          TraditionalChinese =>
            "子代理程式 \{rows.length()}/\{run.child_count}"
          Japanese =>
            "サブエージェント \{rows.length()}/\{run.child_count}"
          English =>
            "\{rows.length()} of \{run.child_count} subagent\{plural(run.child_count)}"
          Spanish =>
            if run.child_count == 1 {
              "\{rows.length()} de \{run.child_count} subagente"
            } else {
              "\{rows.length()} de \{run.child_count} subagentes"
            }
        }
      },
    ),
  ]
  // With a child's spend unknown, the totals are a floor, and say so.
  let unaccounted = run.unaccounted()
  let floor = if unaccounted > 0 { "≥ " } else { "" }
  if run.tokens() > 0 {
    summary.push(
      @html.span(
        class="workflow-run-tokens",
        "\{floor}\{@labels.compact_count(run.tokens())} tok",
      ),
    )
  }
  if run.cost_usd() is Some(cost) {
    summary.push(
      @html.span(class="workflow-run-cost", "\{floor}\{money(cost)}"),
    )
  }
  if unaccounted > 0 {
    summary.push(
      @html.span(
        class="workflow-run-unaccounted",
        match locale {
          SimplifiedChinese => "\{unaccounted} 个用量未知"
          TraditionalChinese => "\{unaccounted} 個用量未知"
          Japanese => "使用量不明 \{unaccounted} 件"
          English => "\{unaccounted} with usage unknown"
          Spanish => "\{unaccounted} con uso desconocido"
        },
      ),
    )
  }
  @html.section(class="workflow-run workflow-run-\{state}", [
    @html.header(class="workflow-run-head", summary),
    @html.div(
      class="workflow-rows",
      rows.map(row => row_view(locale~, row, closed=run.closed, actions)),
    ),
  ])
}

///|
fn row_view(
  locale~ : @i18n.Locale = English,
  row : Row,
  closed~ : Bool,
  actions : Actions,
) -> @html.Html {
  let (status, status_class) = row_status(locale~, row, closed~)
  let detail : Array[@html.Html] = []
  if row.phase is Some(phase) {
    detail.push(@html.span(class="workflow-row-phase", phase))
  }
  // Counts that are not the child's own account are not shown as if they
  // were: its row says the usage is unknown, and why on hover.
  if row.unaccounted is Some(reason) {
    detail.push(
      @html.span(
        class="workflow-row-unaccounted",
        title=reason,
        match locale {
          SimplifiedChinese => "用量未知"
          TraditionalChinese => "用量未知"
          Japanese => "使用量不明"
          English => "usage unknown"
          Spanish => "uso desconocido"
        },
      ),
    )
  } else if row.steps > 0 {
    detail.push(
      @html.span(
        class="workflow-row-steps",
        match locale {
          SimplifiedChinese => "\{row.steps} 步"
          TraditionalChinese => "\{row.steps} 步"
          Japanese => "\{row.steps} ステップ"
          English => "\{row.steps} step\{plural(row.steps)}"
          Spanish =>
            if row.steps == 1 {
              "\{row.steps} paso"
            } else {
              "\{row.steps} pasos"
            }
        },
      ),
    )
  }
  if row.unaccounted is None && row.tokens > 0 {
    detail.push(
      @html.span(
        class="workflow-row-tokens",
        "\{@labels.compact_count(row.tokens)} tok",
      ),
    )
  }
  if row.cost_usd is Some(cost) {
    detail.push(@html.span(class="workflow-row-cost", money(cost)))
  }
  if row.started_at is Some(started) && row.finished_at is Some(finished) {
    detail.push(
      @html.span(
        class="workflow-row-duration",
        @labels.duration(finished - started),
      ),
    )
  }
  let label = if row.label.is_empty() { row.child } else { row.label }
  @html.button(
    class="workflow-row workflow-row-\{status_class}",
    title=match locale {
      SimplifiedChinese => "打开 \{row.child}"
      TraditionalChinese => "開啟 \{row.child}"
      Japanese => "\{row.child} を開く"
      English => "Open \{row.child}"
      Spanish => "Abrir \{row.child}"
    },
    on_click=(actions.open_child)(row.child),
    [
      @html.span(class="workflow-row-mark", ""),
      @html.span(class="workflow-row-kind", row.kind),
      @html.span(class="workflow-row-label", label),
      @html.span(class="workflow-row-status", status),
      @html.span(class="workflow-row-detail", detail),
    ],
  )
}

///|
fn plural(n : Int32) -> String {
  if n == 1 {
    ""
  } else {
    "s"
  }
}

///|
/// Dollars to the cent, the way a cost line reads; a fraction of a cent is
/// still shown as one, never as zero.
fn money(cost : Double) -> String {
  let cents = (cost * 100.0 + 0.5).to_int()
  let cents = if cost > 0.0 && cents == 0 { 1 } else { cents }
  let dollars = cents / 100
  let rest = cents % 100
  let rest = if rest < 10 { "0\{rest}" } else { "\{rest}" }
  "$\{dollars}.\{rest}"
}
