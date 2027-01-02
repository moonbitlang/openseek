///|
fn Model::open_terminal_panel(self : Model) -> Model {
  {
    ..self,
    terminal_panel: { ..self.terminal_panel, open: true, },
    terminal_panel_op_seq: self.terminal_panel_op_seq + 1,
  }
}

///|
fn Model::close_terminal_panel(self : Model) -> Model {
  if !self.terminal_panel.open {
    self
  } else {
    {
      ..self,
      terminal_panel: { ..self.terminal_panel, open: false, },
      terminal_panel_op_seq: self.terminal_panel_op_seq + 1,
    }
  }
}

///|
fn Model::live_host_channels(self : Model) -> Array[@interop.ChannelId] {
  self.devices
  .iter()
  .filter_map(device => {
    if device.state is Some({ bridge: Connected, reconnect_failures: 0, .. }) {
      Some(device.channel)
    } else {
      None
    }
  })
  .to_array()
}

///|
fn Model::terminal_cloud_access(self : Model) -> @pty.CloudAccount? {
  self.account.map(account => {
    account: account.user.user_id,
    token: account.token,
    epoch: self.cloud.epoch,
  })
}

///|
/// Emit non-lossy lifecycle invalidations to the independent terminal
/// component (host disconnect, Cloud account change/sign-out, missing
/// worktree), enforce root-owned controlled panel visibility invariants, and
/// coordinate `Command::sync()` in the same microtask drain when coordination
/// inputs change.
fn reconcile_terminal_lifecycle(
  dispatch : @cmd.Emit[Msg],
  msg : Msg,
  previous : Model,
  model : Model,
) -> (@cmd.Cmd, Model) {
  let commands : Array[@cmd.Cmd] = []
  let mut model = model
  let prev_cloud = previous.terminal_cloud_access()
  let next_cloud = model.terminal_cloud_access()
  if msg is Init || prev_cloud != next_cloud {
    commands.push(@pty.sync_cloud_account(next_cloud))
    if prev_cloud is Some(prev) &&
      next_cloud.map(access => (access.account, access.epoch)) !=
      Some((prev.account, prev.epoch)) {
      commands.push(
        dispatch(
          TerminalCommand(
            @terminal.Command::disconnect_cloud_account(
              account=prev.account,
              epoch=prev.epoch,
            ),
          ),
        ),
      )
      if model.terminal_panel.open && previous.cloud_selected() {
        model = model.close_terminal_panel()
      }
    }
  }
  let next_live = model.live_host_channels()
  for channel in previous.live_host_channels() {
    if !next_live.contains(channel) {
      commands.push(
        dispatch(TerminalCommand(@terminal.Command::disconnect_host(channel~))),
      )
    }
  }
  // A single list reply can retire background shells sharing this directory.
  if next_cloud is Some(access) &&
    !physical_equal(previous.cloud.worktrees, model.cloud.worktrees) {
    for session, _ in previous.cloud.conversations {
      if model.cloud.checkout_missing(session) &&
        !previous.cloud.checkout_missing(session) {
        commands.push(
          dispatch(
            TerminalCommand(
              @terminal.Command::retire_session(
                channel=Cloud(
                  account=access.account,
                  session~,
                  epoch=access.epoch,
                ),
                session~,
              ),
            ),
          ),
        )
      }
    }
  }
  let prev_target = terminal_target(previous)
  let next_target = terminal_target(model)
  if next_target.placement is Some(@interop.MissingWorktree(..)) &&
    next_target.channel is @pty.Host(_) &&
    (
      prev_target.channel != next_target.channel ||
      prev_target.session != next_target.session ||
      !(prev_target.placement is Some(@interop.MissingWorktree(..)))
    ) {
    commands.push(
      dispatch(
        TerminalCommand(
          @terminal.Command::retire_session(
            channel=next_target.channel,
            session=next_target.session,
          ),
        ),
      ),
    )
  }
  // A signed-out console with no active devices closes the panel, while
  // retained reconnecting devices preserve the user's visibility preference.
  if model.terminal_panel.open &&
    !(model.has_active_devices() || model.account is Some(_)) {
    model = model.close_terminal_panel()
  }
  // Bump `terminal_panel_op_seq` when switching active workspace group while
  // the panel is open so a delayed `CloseLastTab` from the old workspace
  // cannot close the new workspace's panel. Conversations sharing one project
  // workspace keep the same sequence so switching between them does not steal
  // composer focus.
  if model.terminal_panel.open && !prev_target.same_workspace(next_target) {
    model = { ..model, terminal_panel_op_seq: model.terminal_panel_op_seq + 1, }
  }
  // Coordinate the independent terminal component in the same microtask drain
  // whenever coordination inputs (`open`, `panel_op_seq`, `target`) change,
  // reusing `prev_target` and `next_target` resolved above. Pure visual updates
  // (`maximized`, `dark_mode`, `font_scale`) and unrelated root updates (such
  // as streaming tokens) emit nothing.
  if previous.terminal_panel.open != model.terminal_panel.open ||
    previous.terminal_panel_op_seq != model.terminal_panel_op_seq ||
    prev_target != next_target {
    commands.push(dispatch(TerminalCommand(@terminal.Command::sync())))
  }
  (@cmd.batch(commands), model)
}

///|
/// Project the active conversation and controlled panel state into the
/// independent `@terminal.view` component.
fn Model::terminal_props(
  self : Model,
  connection_notice? : String,
) -> @terminal.Props {
  @terminal.Props(
    panel=self.terminal_panel,
    panel_op_seq=self.terminal_panel_op_seq,
    target=terminal_target(self, connection_notice?),
    dark_mode=self.display.theme.is_dark(self.system_dark),
    font_scale=self.display.app_font_size
      .map(AppFontSize::base_pixels)
      .unwrap_or(AppFontSizeDefaultPixels),
  )
}

///|
/// Project one explicit conversation owner into a `@terminal.Target` without
/// mutating or fabricating selection state.
fn Model::terminal_target_for(
  self : Model,
  owner : @interop.ConversationIdentity,
) -> @terminal.Target? {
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
        @terminal.Target(
          channel~,
          session~,
          placement=self.conversation_placement(conv),
          connected~,
        ),
      )
    }
    @interop.Cloud(account~, session~) => {
      let ready = self.cloud_terminal_ready(account, session)
      Some(
        @terminal.Target::cloud(
          account~,
          session~,
          epoch=self.cloud.epoch,
          ready~,
        ),
      )
    }
  }
}

///|
fn Model::cloud_terminal_ready(
  self : Model,
  account : String,
  session : String,
) -> Bool {
  self.cloud_draft_identity() != Some(@interop.Cloud(account~, session~)) &&
  self.cloud_workspace_access(account, session) is Some(_) &&
  self.cloud.conversations.contains(session) &&
  self.cloud.can_compose(session)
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
/// independent `@terminal.view` surface and its emulators mounted at a fixed
/// `.content` sibling slot while hidden so tabs and PTYs outlive panel closes
/// and page switches.
fn terminal_panel_view(
  controller~ : @terminal.Controller,
  locale : @rabbita.Val[@i18n.Locale],
  state : @rabbita.Val[Model],
  ssh : @ssh.Ssh,
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let resize_handle = terminal_resize_handle()
  let active_channel = state.map(model => {
    match model.active_checkout() {
      Some(active) => active.owner.channel
      None => model.focused
    }
  })
  let ssh_notice = ssh.connection_notice(locale~, channel=active_channel)
  let props = state.map2(ssh_notice, (model, connection_notice) => {
    model.terminal_props(connection_notice?)
  })
  let surface = @terminal.view(
    controller~,
    locale~,
    props~,
    on_panel_action=action => emit(TerminalPanelAction(action)),
    on_workspace_prepared=key => emit(WorkspacePrepared(key)),
    on_command_not_started=(shell, message) => {
      emit(TerminalCommandNotStarted(shell~, message~))
    },
    on_command_finished=(shell, exit_code, output, truncated) => {
      emit(TerminalCommandFinished(shell~, exit_code~, output~, truncated~))
    },
    on_link=url => emit(TerminalLinkActivated(url~)),
    on_input_failed=message => emit(TerminalInputFailed(message~)),
  )
  state
  .map(model => model.terminal_panel.open)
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
