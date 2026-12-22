///|
/// Default application font-size scale (in base px) matching `tokens.css`.
const DefaultFontScale : Int32 = 15

///|
/// Application-owned values read by the terminal component. Tabs and emulator
/// lifecycle remain exclusively in the terminal Model.
#derive(Eq)
struct Input {
  ctx : Ctx
  live_channels : Array[@interop.ChannelId]
  // Stays true while a channel reconnects; only a device-less (signed-out)
  // console closes the panel. `live_channels` separately retires the dead PTY
  // generation.
  has_devices : Bool
  cloud_access : (String, String, Int32)?
  /// Application base font size in pixels, used as a reactive invalidation key
  /// for re-reading `--font-size-sm` from CSSOM inside `@xterm.view`.
  font_scale : Int32
  /// True when the active Cloud conversation has not created a durable draft
  /// yet, so toggling or adding a terminal should request draft creation first.
  cloud_needs_draft : Bool
}

///|
pub fn Input::Input(
  ctx~ : Ctx,
  live_channels~ : Array[@interop.ChannelId],
  has_devices~ : Bool,
  cloud_access? : (String, String, Int32),
  font_scale~ : Int32 = DefaultFontScale,
  cloud_needs_draft~ : Bool = false,
) -> Input {
  {
    ctx,
    live_channels,
    has_devices,
    cloud_access,
    font_scale,
    cloud_needs_draft,
  }
}

///|
/// A signed-out console has no devices. Close the panel at that ownership
/// boundary, but preserve the user's visibility choice while retained devices
/// reconnect; their old PTYs are still retired through `live_channels`
/// reconciliation.
fn State::close_without_devices(self : State, has_devices : Bool) -> State {
  if has_devices {
    self
  } else {
    { ..self, open: false, shown: None, focus: None, }
  }
}

///|
/// Reconcile parent-owned inputs after every root update. Channel retirement
/// and conversation switches are ordinary state transitions; the root bridge
/// subscriptions own transport installation separately.
pub fn State::reconcile(
  self : State,
  dispatch : @cmd.Emit[Msg],
  input : Input,
) -> (State, @cmd.Cmd) {
  let commands : Array[@cmd.Cmd] = []
  commands.push(sync_cloud_account(input.cloud_access))
  let live_channels = input.live_channels.map(channel => {
    Connection::Host(channel)
  })
  for
    connection in self.live_channels +
    self.tabs.map(tab => tab.workspace.channel()) {
    if connection is Cloud(account~, epoch~, ..) &&
      input.cloud_access.map(access => (access.0, access.2)) ==
      Some((account, epoch)) &&
      !live_channels.contains(connection) {
      live_channels.push(connection)
    }
  }
  let mut state = self
  for channel in self.live_channels {
    if !live_channels.contains(channel) {
      let was_shown = state.shown
        .bind(key => state.tab_by_key(key))
        .map_or(false, tab => tab.workspace.channel() == channel)
      let (command, next) = disconnect(dispatch, state, channel)
      commands.push(command)
      state = if channel is Cloud(..) {
        {
          ..next,
          open: next.open && !was_shown,
          cloud_failures: next.cloud_failures.filter(failed => {
            failed.0 != channel
          }),
          interrupted_channels: next.interrupted_channels.filter(current => {
            current != channel
          }),
        }
      } else {
        next
      }
    }
  }
  state = state.close_without_devices(
    input.has_devices || input.cloud_access is Some(_),
  )
  let (state, sync_command) = sync(dispatch, state, input.ctx)
  commands.push(sync_command)
  // Output and running-tab keystrokes bypass Rabbita, so refresh the terminal
  // package's imperative routing after the low-frequency state transition that
  // can change it. This is a projection of `State`, not a second state owner.
  commands.push(state.sync_host_routes(input.ctx))
  ({ ..state, live_channels, }, @cmd.batch(commands))
}

///|
/// Render the root-owned terminal state and mount one keyed `@xterm.view` per
/// live tab via `Val::assoc_by`.
pub fn component(
  locale : @rabbita.Val[@i18n.Locale],
  input : @rabbita.Val[Input],
  state : @rabbita.Val[State],
  dispatch : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let resize_handle = terminal_resize_handle()
  let active_key : @rabbita.Val[String?] = state.map2(input, (state, input) => {
    if state.open {
      state.active_tab(input.ctx).map(tab => tab.key)
    } else {
      None
    }
  })
  let focus_req : @rabbita.Val[FocusRequest?] = state.map(state => state.focus)
  let dark_mode : @rabbita.Val[Bool] = input.map(input => input.ctx.dark_mode)
  let font_scale : @rabbita.Val[Int32] = input.map(input => input.font_scale)
  let tab_keys : @rabbita.Val[@vector.Vector[String]] = state.map(state => {
    @vector.from_array(state.tabs.map(tab => tab.key))
  })
  let rendered_tabs = tab_keys.assoc_by(
    (key, _) => {
      let props : @rabbita.Val[@xterm.Props] = active_key.map4(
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
        props~,
        on_attach=handle => term_host.attach(key, handle),
        on_detach=handle => term_host.detach(key, handle),
        on_ready=size => {
          dispatch(EmulatorReady(key~, cols=size.cols, rows=size.rows))
        },
        on_load_error=message => dispatch(OpenFailed(key~, message~)),
        on_data=(data, send) => {
          term_host.dispatch_user_input(key, data, binary=false, send, dispatch)
        },
        on_binary=(data, send) => {
          term_host.dispatch_user_input(key, data, binary=true, send, dispatch)
        },
        on_resize=size => {
          dispatch(ViewportResized(key~, cols=size.cols, rows=size.rows))
        },
        on_link=url => dispatch(LinkActivated(url~)),
      ).map(html => (key, html))
    },
    by=key => key,
  )
  let view_state : @rabbita.Val[PanelViewState] = state.map2(input, (
    state,
    input,
  ) => state.panel_view_state(input.ctx))
  view_state.view4(locale, resize_handle, rendered_tabs, (
    view_state,
    locale,
    resize_handle,
    rendered_tabs,
  ) => {
    let instances : Map[String, @html.Html] = Map([])
    for entry in rendered_tabs {
      instances[entry.0] = entry.1
    }
    panel_view(locale~, dispatch, view_state, resize_handle~, instances~)
  })
}

///|
test "terminal visibility distinguishes disconnect from device removal" {
  let open = { ..State::empty(), open: true, }
  let disconnected = open.close_without_devices(true)
  assert_true(disconnected.open)
  let signed_out = open.close_without_devices(false)
  assert_false(signed_out.open)
}
