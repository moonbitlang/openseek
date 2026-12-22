// The panel: a titlebar with the workspace group's tab strip over the
// emulators' stable container element. Rendered on every screen from the
// first paint — CSS hides the whole panel while closed — so the attached
// emulators are never torn down (see host.mbt).

///|
#derive(Eq)
priv struct TabViewItem {
  key : String
  label : String
  status : TabStatus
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
  TabError(String)
  TabExit(Int32)
  InputReconnecting
  InputError(String)
  ReconnectedNewShell
  WaitingForPlacement
  CheckoutMissing
}

///|
/// Projected view state of the panel chrome. Derived via `state.map2(input, ...)`
/// so state mutations that do not affect rendered chrome (such as
/// `ViewportResized`, `InputSettled`, or `focus` updates) produce an equal
/// projection and skip re-rendering `panel_view` and the outer shell.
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
  let visible = self.visible_tabs(ctx)
  let active = self.active_tab(ctx)
  let tabs = visible.map(tab => {
    let label = match tab.command {
      Some(command) => "$ \{command.text}"
      None => tab.workspace_label
    }
    {
      key: tab.key,
      label,
      status: tab.status,
      active: active is Some(current) && current.key == tab.key,
    }
  })
  let can_new_tab = ctx.placement is Some(placement) && placement.is_ready()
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
      TabFailed(message~) => TabError(message)
      TabExited(code~) => TabExit(code)
      TabRunning =>
        match tab.input.failure() {
          Some(Reconnecting) => InputReconnecting
          Some(Failed(message)) => InputError(message)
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
    TabOpening(..) => "starting…"
    TabRunning => tab.label
    TabFailed(message~) => message
    TabExited(code~) => "\{tab.label} (exit \{code})"
  }
  let status : Array[@html.Html] = if tab.status is TabFailed(..) {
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
  match view_state.banner {
    NoBanner => ()
    CloudFailure(reason) =>
      items.push(
        @html.span(
          class="terminal-status terminal-error",
          ui(locale, ConnectionFailed(reason)),
        ),
      )
    CloudClosed =>
      items.push(
        @html.span(class="terminal-status", ui(locale, ConnectionClosed)),
      )
    Disconnected(notice) =>
      items.push(
        @html.span(
          class="terminal-status",
          notice.unwrap_or(
            "Reconnecting… A new shell will open; previous input will not be replayed.",
          ),
        ),
      )
    Starting => items.push(@html.span(class="terminal-status", "starting…"))
    TabError(message) =>
      items.push(@html.span(class="terminal-status terminal-error", message))
    TabExit(code) =>
      items.push(@html.span(class="terminal-status", "exit \{code}"))
    InputReconnecting =>
      items.push(
        @html.span(
          class="terminal-status",
          "Reconnecting… Previous input will not be replayed.",
        ),
      )
    InputError(message) =>
      items.push(@html.span(class="terminal-status terminal-error", message))
    ReconnectedNewShell =>
      items.push(
        @html.span(
          class="terminal-status",
          "Reconnected with a new shell; previous input was not replayed.",
        ),
      )
    WaitingForPlacement =>
      items.push(
        @html.span(class="terminal-status", ui(locale, WaitingPlacement)),
      )
    CheckoutMissing =>
      items.push(
        @html.span(
          class="terminal-status terminal-error",
          ui(locale, MissingWorktree),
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
