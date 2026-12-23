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

///|
/// Drag-to-resize for the bottom terminal panel's top seam. Writes
/// `--terminal-height` directly via CSSOM on `.content`; each mounted
/// `@xterm.view`'s ResizeObserver in `ui/xterm` notices each size change and
/// re-fits the visible emulator.
fn terminal_resize_handle() -> @rabbita.Val[@html.Html] {
  @resize_handle.resize_handle(
    spec=@rabbita.Val::constant(
      @resize_handle.Spec(
        axis=Row,
        container=".content",
        edge=End,
        property="--terminal-height",
        min_px=180.0,
        reserve_px=180.0,
      ),
    ),
    class=@rabbita.Val::constant("resize-handle terminal-resize-handle"),
  )
}

///|
/// Bottom drawer shell owned by the application layout layer. Keeps the
/// terminal surface and its emulators mounted at a fixed `.content` sibling
/// slot while hidden so tabs and PTYs outlive panel closes and page switches.
fn terminal_panel_view(
  locale : @rabbita.Val[@i18n.Locale],
  state : @rabbita.Val[Model],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let resize_handle = terminal_resize_handle()
  let surface = @terminal.component(
    locale,
    state.map(model => model.terminal_input()),
    state.map(model => model.terminal),
    emit.map(msg => Terminal(msg)),
  )
  state
  .map(model => model.terminal.is_open())
  .view3(resize_handle, surface, (open, resize_handle, surface) => {
    @html.div(
      attrs=@html.Attrs::build().class(
        if open {
          "terminal-panel open"
        } else {
          "terminal-panel"
        },
      ),
      [resize_handle, surface],
    )
  })
}
