// The panel: a titlebar with the workspace group's tab strip over the
// emulators' stable container element. Rendered on every screen from the
// first paint — CSS hides the whole panel while closed — so the attached
// emulators are never torn down (see host.mbt).

///|
#derive(Eq)
priv enum TabDisplayStatus {
  Starting
  Running
  Failed(String)
  Exited(Int32)
}

///|
fn TabStatus::to_display(self : TabStatus) -> TabDisplayStatus {
  match self {
    TabOpening(..) => Starting
    TabRunning => Running
    TabFailed(message~) => Failed(message)
    TabExited(code~) => Exited(code)
  }
}

///|
#derive(Eq)
priv struct TabViewItem {
  key : String
  label : String
  status : TabDisplayStatus
  active : Bool
}

///|
#derive(Eq)
priv enum StatusBanner {
  NoBanner
  CloudFailure(String?)
  CloudClosed
  Disconnected(String?)
  Starting
  Error(String)
  TabExit(Int32)
  InputReconnecting
  ReconnectedNewShell
  WaitingForPlacement
  CheckoutMissing
}

///|
/// Projected view state of the panel chrome. Derived via `state.map2(input, ...)`
/// so state mutations that do not affect rendered chrome (such as
/// `ViewportResized`, `InputSettled`, `TabOpening` transitions, or `focus`
/// updates) produce an equal projection and skip re-rendering `panel_view` and
/// the outer shell.
#derive(Eq)
priv struct PanelViewState {
  open : Bool
  maximized : Bool
  host_name : String?
  can_new_tab : Bool
  tabs : Array[TabViewItem]
  banner : StatusBanner
}

///|
fn State::panel_view_state(self : State, ctx : Ctx) -> PanelViewState {
  let can_new_tab = ctx.placement is Some(placement) && placement.is_ready()
  let (visible, active) = match (can_new_tab, workspace_key(ctx)) {
    (true, Some(group)) => {
      let visible = self.tabs.filter(tab => tab.workspace == group)
      (visible, self.active_tab_in(group, visible))
    }
    _ => ([], None)
  }
  let tabs = visible.map(tab => {
    let label = match tab.command {
      Some(command) => "$ \{command.text}"
      None => tab.workspace_label
    }
    {
      key: tab.key,
      label,
      status: tab.status.to_display(),
      active: active is Some(current) && current.key == tab.key,
    }
  })
  let banner = if self.cloud_failures
    .iter()
    .find_first(failed => failed.0 == ctx.channel)
    is Some((_, reason)) {
    CloudFailure(reason)
  } else if ctx.channel is Cloud(..) &&
    self.interrupted_channels.contains(ctx.channel) {
    CloudClosed
  } else if !ctx.connected {
    Disconnected(ctx.connection_notice)
  } else if active is Some(tab) {
    match tab.status {
      TabOpening(..) => Starting
      TabFailed(message~) => Error(message)
      TabExited(code~) => TabExit(code)
      TabRunning =>
        match tab.input.failure() {
          Some(Reconnecting) => InputReconnecting
          Some(Failed(message)) => Error(message)
          None =>
            if self.interrupted_channels.contains(ctx.channel) {
              ReconnectedNewShell
            } else {
              NoBanner
            }
        }
    }
  } else if ctx.placement is None {
    WaitingForPlacement
  } else if ctx.placement is Some(@interop.MissingWorktree(..)) {
    CheckoutMissing
  } else {
    NoBanner
  }
  {
    open: self.open,
    maximized: self.maximized,
    host_name: ctx.host_name,
    can_new_tab,
    tabs,
    banner,
  }
}

///|
fn tab_view(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  tab : TabViewItem,
) -> @html.Html {
  let title = match tab.status {
    Starting => "starting…"
    Running => tab.label
    Failed(message) => message
    Exited(code) => "\{tab.label} (exit \{code})"
  }
  let status : Array[@html.Html] = if tab.status is Failed(_) {
    [@html.span(class="terminal-tab-failed", "!")]
  } else {
    []
  }
  @html.div(
    class=if tab.active { "terminal-tab active" } else { "terminal-tab" },
    [
      @html.button(
        class="terminal-tab-select",
        title~,
        on_click=dispatch(TabSelected(key=tab.key)),
        [@html.span(class="terminal-tab-label", tab.label), ..status],
      ),
      @html.button(
        class="terminal-tab-close",
        title=ui(locale, CloseTerminal),
        on_click=dispatch(TabClosed(key=tab.key)),
        "✕",
      ),
    ],
  )
}

///|
fn banner_content(
  locale : @i18n.Locale,
  banner : StatusBanner,
) -> (String, Bool)? {
  match banner {
    NoBanner => None
    CloudFailure(reason) => Some((ui(locale, ConnectionFailed(reason)), true))
    CloudClosed => Some((ui(locale, ConnectionClosed), false))
    Disconnected(notice) =>
      Some(
        (
          notice.unwrap_or(
            "Reconnecting… A new shell will open; previous input will not be replayed.",
          ),
          false,
        ),
      )
    Starting => Some(("starting…", false))
    Error(message) => Some((message, true))
    TabExit(code) => Some(("exit \{code}", false))
    InputReconnecting =>
      Some(("Reconnecting… Previous input will not be replayed.", false))
    ReconnectedNewShell =>
      Some(
        (
          "Reconnected with a new shell; previous input was not replayed.", false,
        ),
      )
    WaitingForPlacement => Some((ui(locale, WaitingPlacement), false))
    CheckoutMissing => Some((ui(locale, MissingWorktree), true))
  }
}

///|
fn panel_view(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  view_state : PanelViewState,
  resize_handle~ : @html.Html = @html.nothing,
  instances~ : Map[String, @html.Html] = Map([]),
) -> @html.Html {
  let items : Array[@html.Html] = [
    @html.span(class="terminal-title", ui(locale, TerminalLabel)),
    ..match view_state.host_name {
      Some(name) => [@html.span(class="terminal-host-label", title=name, name)]
      None => []
    },
  ]
  for tab in view_state.tabs {
    items.push(tab_view(locale~, dispatch, tab))
  }
  if view_state.can_new_tab {
    items.push(
      @html.button(
        class="terminal-new",
        title=ui(locale, NewTerminal),
        on_click=dispatch(NewTerminal),
        "+",
      ),
    )
  }
  if banner_content(locale, view_state.banner) is Some((text, is_error)) {
    items.push(
      @html.span(
        class=if is_error {
          "terminal-status terminal-error"
        } else {
          "terminal-status"
        },
        text,
      ),
    )
  }
  let maximize_label = ui(
    locale,
    if view_state.maximized {
      RestoreTerminal
    } else {
      MaximizeTerminal
    },
  )
  items.push(
    @html.button(
      class="terminal-maximize",
      title=maximize_label,
      attrs=@html.Attrs::build()
        .aria_label(maximize_label)
        .aria_pressed(view_state.maximized.to_string()),
      on_click=dispatch(ToggleMaximized),
      @svg.svg(
        width=16,
        height=16,
        view_box="0 0 16 16",
        attrs=@svg.Attrs::build()
          .fill("none")
          .stroke("currentColor")
          .stroke_linecap("round"),
        [
          @svg.path(
            d=if view_state.maximized {
              "M2.5 6H6V2.5M13.5 6H10V2.5M13.5 10H10v3.5M2.5 10H6v3.5"
            } else {
              "M6 2.5H2.5V6M10 2.5h3.5V6M13.5 10v3.5H10M6 13.5H2.5V10"
            },
          ),
        ],
      ),
    ),
  )
  items.push(
    @html.button(
      class="terminal-close",
      title=ui(locale, HideTerminal),
      on_click=dispatch(ToggleTerminal),
      "✕",
    ),
  )
  // Keyed map of declarative `@xterm.view` widgets (always a Map, including
  // empty, so Rabbita never switches child representation and recreates DOM).
  let host = @html.div(
    attrs=@html.Attrs::build().id(TerminalHostId).class("terminal-host"),
    instances,
  )
  @html.div(
    attrs=@html.Attrs::build().class(
      if view_state.open {
        "terminal-panel open"
      } else {
        "terminal-panel"
      },
    ),
    [
      resize_handle,
      @html.div(class="terminal-surface", [
        @html.div(class="terminal-titlebar", items),
        host,
      ]),
    ],
  )
}
