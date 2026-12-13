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
}

///|
pub fn Input::Input(
  ctx~ : Ctx,
  live_channels~ : Array[@interop.ChannelId],
  has_devices~ : Bool,
  cloud_access? : (String, String, Int32),
) -> Input {
  { ctx, live_channels, has_devices, cloud_access, }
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
    { ..self, open: false, }
  }
}

///|
/// Reconcile parent-owned inputs after every root update. Channel retirement,
/// conversation switches, and theme changes are ordinary state transitions;
/// the root bridge subscriptions own transport installation separately.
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
  // Output bypasses Rabbita, so refresh the terminal package's imperative
  // session-to-emulator routing after the low-frequency state transition that
  // can change it. This is a projection of `State`, not a second state owner.
  commands.push(state.sync_host_routes())
  ({ ..state, live_channels, }, @cmd.batch(commands))
}

///|
/// Render the root-owned terminal state directly.
pub fn component(
  locale : @rabbita.Val[@i18n.Locale],
  input : @rabbita.Val[Input],
  state : @rabbita.Val[State],
  dispatch : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let resize_handle = terminal_resize_handle()
  state.view4(input, locale, resize_handle, (
    state,
    input,
    locale,
    resize_handle,
  ) => panel_view(locale~, dispatch, state, input.ctx, resize_handle~))
}

///|
test "terminal visibility distinguishes disconnect from device removal" {
  let open = { ..State::empty(), open: true, }
  let disconnected = open.close_without_devices(true)
  assert_true(disconnected.open)
  let signed_out = open.close_without_devices(false)
  assert_false(signed_out.open)
}
