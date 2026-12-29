///|
/// Keep a device code and all its polls on the connection that started it.
#derive(Eq)
priv enum ConnectorOwner {
  Host(@interop.ChannelId, Int32, Int32)
  Cloud(Int32)
}

///|
fn DeviceState::connector_owner(self : DeviceState) -> ConnectorOwner {
  Host(self.channel, self.websocket_epoch, self.connection_generation)
}

///|
fn Model::connector_panel(
  self : Model,
  host : @interop.ChannelId?,
) -> (ConnectorOwner, @connectors.State)? {
  match host {
    Some(channel) =>
      self
      .device_state(channel)
      .map(dev => (dev.connector_owner(), dev.connectors))
    None => Some((Cloud(self.cloud.epoch), self.cloud_connectors))
  }
}

///|
fn update_connectors(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  owner : ConnectorOwner,
  msg : @connectors.Msg,
) -> (@cmd.Cmd, Model) {
  fn step(
    target : @connectors.Target,
    state : @connectors.State,
  ) -> (@cmd.Cmd, @connectors.State) {
    @connectors.update(
      dispatch.map(msg => Connectors(owner, msg)),
      msg,
      state,
      target~,
      open_external=url => {
        if native_mobile_shell() {
          @cmd.none
        } else {
          open_external_link(dispatch, url)
        }
      },
    )
  }
  let (cmd, next, changed) = match owner {
    Host(channel, _, _) => {
      guard model.device_state(channel) is Some(dev) &&
        dev.connector_owner() == owner &&
        dev.bridge is Connected else {
        return (@cmd.none, model)
      }
      let (cmd, connectors) = step(Host(channel), dev.connectors)
      (
        cmd,
        model.replace_device({ ..dev, connectors, }),
        connectors != dev.connectors,
      )
    }
    Cloud(epoch) => {
      guard !model.is_domestic_web() &&
        model.cloud.epoch == epoch &&
        model.account is Some(account) else {
        return (@cmd.none, model)
      }
      let (cmd, cloud_connectors) = step(
        Cloud(account.token),
        model.cloud_connectors,
      )
      (
        cmd,
        { ..model, cloud_connectors, },
        cloud_connectors != model.cloud_connectors,
      )
    }
  }
  if changed &&
    model.github_import is Some(picker) &&
    !picker.connected &&
    model.connector_panel(picker.context.host) is Some((current, _)) &&
    current == owner &&
    msg
    is Received(
      _,
      Some(id),
      { authorization: None, error: None, connectors: rows, },
    ) &&
    rows.any(row => {
      row.id == id && row.connected && picker.matches_connector(row)
    }) {
    let (reload, refreshed) = update_github_picker(dispatch, next, Refresh)
    (@cmd.batch([cmd, reload]), refreshed)
  } else {
    (cmd, next)
  }
}
