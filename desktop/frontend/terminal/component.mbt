// Independent Rabbita 0.19 terminal surface component with a narrow imperative
// `Controller` handle (analogous to React `useRef` / `useImperativeHandle`).
// Coordination updates (`Command::sync`) and lifecycle invalidations are
// delivered through `Controller` in the same microtask drain as the root
// transition so the `Val` view graph remains completely pure with zero
// animation-frame lag.

///|
priv suberror TerminalSub {
  TerminalSub
}

///|
priv struct ControllerBinding {
  id : Int32
  emit : @cmd.Emit[Msg]
}

///|
/// Narrow cross-component command handle bound to the mounted `@terminal.view`
/// instance through its own Rabbita subscription lifecycle.
struct Controller {
  mut next_id : Int32
  mut binding : ControllerBinding?
}

///|
pub fn Controller::Controller() -> Controller {
  { next_id: 0, binding: None, }
}

///|
fn Controller::bind(self : Controller, emit : @cmd.Emit[Msg]) -> Int32 {
  self.next_id += 1
  let id = self.next_id
  self.binding = Some({ id, emit, })
  id
}

///|
fn Controller::unbind(self : Controller, id : Int32) -> Unit {
  if self.binding is Some(current) && current.id == id {
    self.binding = None
  }
}

///|
fn Controller::deliver(
  self : Controller,
  captured_id : Int32?,
  command : Command,
  on_command_not_started~ : (String, String) -> @cmd.Cmd,
) -> @cmd.Cmd {
  match (captured_id, self.binding) {
    (Some(expected), Some(current)) if expected == current.id =>
      (current.emit)(External(command))
    _ =>
      match command.kind {
        RunCommand(shell~, ..) =>
          on_command_not_started(shell, ui(English, ConnectionFailed(None)))
        _ => @cmd.none
      }
  }
}

///|
/// Dispatch one discrete command to the bound terminal component.
/// Validates binding identity at execution time so commands queued for a
/// retired component instance cannot be delivered to a later mount, and
/// surfaces `CommandNotStarted` explicitly when `RunCommand` hits an unmounted
/// controller instead of silently dropping it.
pub fn Controller::dispatch(
  self : Controller,
  command : Command,
  on_command_not_started~ : (String, String) -> @cmd.Cmd,
) -> @cmd.Cmd {
  let captured_id = self.binding.map(b => b.id)
  @cmd.custom_cmd(scheduler => {
    scheduler.add(self.deliver(captured_id, command, on_command_not_started~))
  })
}

///|
/// Mount the self-contained terminal surface (`.terminal-surface`) with
/// component-local tab/PTY state and one keyed `@xterm.view` per live tab via
/// `Val::assoc_by`.
///
/// The outer `.terminal-panel` drawer shell and resize handle are owned by the
/// application layout layer, which must keep this component mounted while
/// hidden so live tabs and PTYs outlive panel closes and page switches.
pub fn view(
  controller~ : Controller,
  locale~ : @rabbita.Val[@i18n.Locale],
  props~ : @rabbita.Val[Props],
  on_panel_action~ : (PanelAction) -> @cmd.Cmd,
  on_workspace_prepared~ : (@interop.ConversationKey) -> @cmd.Cmd,
  on_command_not_started~ : (String, String) -> @cmd.Cmd,
  on_command_finished~ : (String, Int32?, String, Bool) -> @cmd.Cmd,
  on_link~ : (String) -> @cmd.Cmd,
  on_input_failed~ : (String) -> @cmd.Cmd,
) -> @rabbita.Val[@html.Html] {
  let callbacks : Callbacks = {
    on_panel_action,
    on_command_not_started,
    on_command_finished,
    on_link,
    on_input_failed,
  }
  let sync_props : @rabbita.Val[SyncProps] = props.map(p => p.sync_props())
  let (state, dispatch) = @rabbita.create_state_with_input(
    input=sync_props,
    init=(emit, initial) => {
      let (next, cmd) = sync(emit, State::empty(), initial)
      (next, @cmd.batch([cmd, next.sync_host_routes(emit, initial.target)]))
    },
    update=(current, input, msg, emit) => {
      let (next, command) = step(emit, callbacks, current, input, msg)
      if msg is Opened(key~, ..) &&
        current.tab_by_key(key) is Some(tab) &&
        tab.workspace.channel() is Host(channel) {
        (
          next,
          @cmd.batch([
            command,
            on_workspace_prepared({ channel, session: tab.session, }),
          ]),
        )
      } else {
        (next, command)
      }
    },
    subscriptions=(_, _, emit) => {
      @sub.custom_sub(
        "terminal_controller",
        @sub.Scope::Local,
        TerminalSub,
        @sub.SubLoader((_, _) => {
          let binding_id = controller.bind(emit)
          Some({
            unload: _ => controller.unbind(binding_id),
            update_tagger: _ => (),
          })
        }),
      )
    },
  )
  let active_key : @rabbita.Val[String?] = state.map2(sync_props, (state, input) => {
    if input.open && !state.is_closing_panel(input) {
      state.active_tab(input.target).map(tab => tab.key)
    } else {
      None
    }
  })
  let focus_req : @rabbita.Val[FocusRequest?] = state.map(state => state.focus)
  let dark_mode : @rabbita.Val[Bool] = props.map(p => p.dark_mode)
  let font_scale : @rabbita.Val[Int32] = props.map(p => p.font_scale)
  let tab_keys : @rabbita.Val[@vector.Vector[String]] = state.map(state => {
    @vector.from_array(state.tabs.map(tab => tab.key))
  })
  let rendered_tabs = tab_keys.assoc_by(
    (key, _) => {
      let xterm_props : @rabbita.Val[@xterm.Props] = active_key.map4(
        focus_req,
        dark_mode,
        font_scale,
        (active, focus, dark_mode, font_scale) => {
          let visible = active == Some(key)
          let focus_seq = match focus {
            Some(req) if req.key == key => Some(req.seq)
            _ => None
          }
          @xterm.Props(visible~, focus_seq?, dark_mode~, font_scale~)
        },
      )
      @xterm.view(
        props=xterm_props,
        is_apple=@interop.browser_is_apple(),
        on_attach=handle => term_host.attach(key, handle),
        on_detach=handle => term_host.detach(key, handle),
        on_ready=size => {
          dispatch(EmulatorReady(key~, cols=size.cols, rows=size.rows))
        },
        on_load_error=message => {
          dispatch(OpenFailed(key~, message~, uncertain=false))
        },
        on_data=(data, send) => {
          dispatch_user_input(key, data, binary=false, send, dispatch)
        },
        on_binary=(data, send) => {
          dispatch_user_input(key, data, binary=true, send, dispatch)
        },
        on_resize=size => {
          dispatch(ViewportResized(key~, cols=size.cols, rows=size.rows))
        },
        on_link=url => dispatch(LinkClicked(key~, url~)),
      ).map(html => (key, html))
    },
    by=key => key,
  )
  let view_state : @rabbita.Val[PanelViewState] = state.map2(props, (
    state,
    props,
  ) => state.panel_view_state(props.target, maximized=props.panel.maximized))
  view_state.view3(locale, rendered_tabs, (view_state, locale, rendered_tabs) => {
    let instances : Map[String, @html.Html] = Map([])
    for entry in rendered_tabs {
      instances[entry.0] = entry.1
    }
    surface_view(
      locale~,
      dispatch,
      callbacks.on_panel_action,
      view_state,
      instances~,
    )
  })
}
