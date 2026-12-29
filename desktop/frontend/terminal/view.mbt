// The terminal surface: a titlebar with the workspace group's tab strip over
// the emulators' stable container element. The outer `.terminal-panel` drawer
// shell and top resize handle belong to the application layout layer, which
// keeps this surface mounted while hidden so attached emulators are never torn
// down (see host.mbt).

///|
#derive(Eq)
priv enum TabDisplayStatus {
  Starting
  Running
  Failed(String)
  Exited(Int32)
}

///|
fn TabPhase::to_display(self : TabPhase) -> TabDisplayStatus {
  match self {
    Waiting | Opening(..) => Starting
    Running(_) => Running
    Failed(message~) => Failed(message)
    Exited(code~) => Exited(code)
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
  NoWorkspaceDirectory
}

///|
/// Projected view state of the surface chrome. Derived via `state.map2(input, ...)`
/// so state mutations that do not affect rendered chrome (such as `open`,
/// `ViewportResized`, `InputSettled`, `TabOpening` transitions, or `focus`
/// updates) produce an equal projection and skip re-rendering `surface_view`.
#derive(Eq)
priv struct PanelViewState {
  maximized : Bool
  host_name : String?
  can_new_tab : Bool
  tabs : Array[TabViewItem]
  banner : StatusBanner
}

///|
fn State::panel_view_state(
  self : State,
  target : Target,
  maximized~ : Bool,
) -> PanelViewState {
  let can_new_tab = target.has_workspace()
  let (visible, active) = match (can_new_tab, workspace_key(target)) {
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
      status: tab.phase.to_display(),
      active: active is Some(current) && current.key == tab.key,
    }
  })
  let banner = if self.cloud_failures
    .iter()
    .find_first(failed => failed.0 == target.channel)
    is Some((_, reason)) {
    CloudFailure(reason)
  } else if target.channel is Cloud(..) &&
    self.interrupted_channels.contains(target.channel) {
    CloudClosed
  } else if !target.connected {
    Disconnected(target.connection_notice)
  } else if active is Some(tab) {
    match tab.phase {
      Waiting | Opening(..) => Starting
      Failed(message~) => Error(message)
      Exited(code~) => TabExit(code)
      Running(_) =>
        match tab.input_pause {
          Some(Reconnecting) => InputReconnecting
          Some(Failed(message)) => Error(message)
          None =>
            if self.interrupted_channels.contains(target.channel) {
              ReconnectedNewShell
            } else {
              NoBanner
            }
        }
    }
  } else if target.placement is None {
    WaitingForPlacement
  } else if target.placement is Some(@interop.MissingWorktree(..)) {
    CheckoutMissing
  } else if target.needs_workspace_directory() {
    NoWorkspaceDirectory
  } else {
    NoBanner
  }
  { maximized, host_name: target.host_name, can_new_tab, tabs, banner, }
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
      @ui.close_button(
        ui(locale, CloseTerminal),
        attrs=@html.Attrs::build().data_set("testid", "terminal-tab-close"),
        on_click=dispatch(TabClosed(key=tab.key)),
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
    NoWorkspaceDirectory => Some((ui(locale, NoWorkspaceDirectory), false))
  }
}

///|
fn surface_view(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  on_panel_action : (PanelAction) -> @cmd.Cmd,
  view_state : PanelViewState,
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
      @ui.icon_button(
        ui(locale, NewTerminal),
        @icons.icon(@icons.icon_add),
        class="terminal-new",
        compact=true,
        on_click=dispatch(NewTerminal),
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
    @ui.icon_button(
      maximize_label,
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
      class="terminal-maximize",
      compact=true,
      attrs=@html.Attrs::build().aria_pressed(view_state.maximized.to_string()),
      on_click=on_panel_action(ToggleMaximized),
    ),
  )
  items.push(
    @ui.icon_button(
      toggle_title(locale, open=true),
      @icons.icon(@icons.icon_close),
      class="terminal-close",
      compact=true,
      on_click=on_panel_action(Hide),
    ),
  )
  // Keyed map of declarative `@xterm.view` widgets (always a Map, including
  // empty, so Rabbita never switches child representation and recreates DOM).
  let host = @html.div(
    attrs=@html.Attrs::build().id(TerminalHostId).class("terminal-host"),
    instances,
  )
  @html.div(class="terminal-surface", [
    @html.div(class="terminal-titlebar", items),
    host,
  ])
}
