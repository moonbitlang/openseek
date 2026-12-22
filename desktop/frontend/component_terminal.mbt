///|
/// Project the active conversation and live device set into the terminal
/// package. The projection is read-only; the opaque terminal state itself is
/// stored once in the application Model.
fn Model::terminal_input(self : Model) -> @terminal.Input {
  @terminal.Input(
    ctx=terminal_ctx(self),
    live_channels=self.devices
      .iter()
      .filter_map(device => {
        if device.state
          is Some({ bridge: Connected, reconnect_failures: 0, .. }) {
          Some(device.channel)
        } else {
          None
        }
      })
      .to_array(),
    has_devices=self.has_active_devices(),
    cloud_access?=self.account.map(account => {
      account: account.user.user_id,
      token: account.token,
      epoch: self.cloud.epoch,
    }),
    font_scale=self.display.app_font_size
      .map(AppFontSize::base_pixels)
      .unwrap_or(AppFontSizeDefaultPixels),
  )
}

///|
/// Project one explicit conversation owner into a `@terminal.Ctx` without
/// mutating or fabricating selection state.
fn Model::terminal_ctx_for(
  self : Model,
  owner : @interop.ConversationIdentity,
) -> @terminal.Ctx? {
  let dark_mode = self.display.theme.is_dark(self.system_dark)
  match owner {
    @interop.Host({ channel, session, }) => {
      guard self.find_conversation(channel, session) is Some(conv) else {
        return None
      }
      let connected = match self.device_state(channel) {
        Some(dev) => dev.bridge is Connected && dev.reconnect_failures == 0
        None => false
      }
      Some(
        @terminal.Ctx(
          channel~,
          session~,
          placement=self.conversation_placement(conv),
          dark_mode~,
          connected~,
        ),
      )
    }
    @interop.Cloud(account~, session~) => {
      let ready = self.cloud_draft_identity() != Some(owner) &&
        self.cloud_account() == Some(account) &&
        self.cloud.user_id == Some(account) &&
        self.cloud.conversations.contains(session) &&
        self.cloud.can_compose(session) &&
        !self.cloud.retired.contains(session)
      Some(
        @terminal.Ctx::cloud(
          account~,
          session~,
          epoch=self.cloud.epoch,
          ready~,
          dark_mode~,
        ),
      )
    }
  }
}
