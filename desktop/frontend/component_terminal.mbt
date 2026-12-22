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
      (account.user.user_id, account.token, self.cloud.epoch)
    }),
    font_scale=self.display.app_font_size
      .map(AppFontSize::base_pixels)
      .unwrap_or(AppFontSizeDefaultPixels),
    cloud_needs_draft=self.cloud_selected() && self.cloud_identity() is None,
  )
}
