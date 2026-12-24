///|
/// The group used in session requests never serves as a file root. A draft
/// can start a turn before its host has allocated a working directory.
#derive(Eq)
priv enum ConversationDirectory {
  Checking
  Available(@common.Uri?)
  Missing
  Unavailable(String)
}

///|
fn DeviceState::directory_for(
  self : DeviceState,
  session : String,
) -> ConversationDirectory? {
  if self.conversation_directory is Some((id, status)) && id == session {
    Some(status)
  } else {
    None
  }
}

///|
async fn resolve_conversation_directory(
  channel : @interop.ChannelId,
  session : String,
  group : @common.Uri,
  recreate~ : Bool,
) -> ConversationDirectory {
  let reply = @interop.bridge_request(
    channel,
    @commands.conversation_workspace,
    { session, recreate, },
  )
  guard reply.workspace == group.path else {
    fail("Conversation workspace changed")
  }
  if reply.missing {
    return Missing
  }
  guard reply.directory is Some(path) else { return Available(None) }
  guard @resource.of_path(channel, path) is Some(root) else {
    fail("Invalid conversation directory")
  }
  Available(Some(root))
}

///|
fn request_conversation_directory(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  conv : Conversation,
  recreate~ : Bool = false,
  refresh~ : Bool = false,
) -> (@cmd.Cmd, Model) {
  let channel = conv.device
  let session = conv.session_id
  guard conv.checkout is { store: group, location: Known(Standalone), } &&
    model.device_state(channel) is Some(dev) &&
    dev.bridge is Connected else {
    return (@cmd.none, model)
  }
  let generation = dev.directory_generation + 1
  let command = @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let status = resolve_conversation_directory(
        channel,
        session,
        group,
        recreate~,
      ) catch {
        error => Unavailable(@interop.bridge_error_text(error))
      }
      scheduler.add(
        dispatch(
          FromDevice(
            channel,
            ConversationDirectoryLoaded(session~, generation~, status),
          ),
        ),
      )
    })
    |> ignore
  })
  (
    command,
    model.replace_device({
      ..dev,
      directory_generation: generation,
      conversation_directory: if refresh {
        dev.conversation_directory
      } else {
        Some((session, Checking))
      },
    }),
  )
}

///|
/// A terminal or upload can be the first writer. Keep the existing draft
/// usable while reading back its directory, including other pending uploads.
fn workspace_prepared(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  key : @interop.ConversationKey,
) -> (@cmd.Cmd, Model) {
  guard !model.cloud_selected() &&
    model.active_conversation() is Some(conv) &&
    conv.device == key.channel &&
    conv.session_id == key.session &&
    model.device_state(key.channel) is Some(dev) &&
    dev.directory_for(key.session) is Some(Available(None)) else {
    return (@cmd.none, model)
  }
  request_conversation_directory(dispatch, model, conv, refresh=true)
}

///|
/// Recheck on activation, reconnect, and after a launch can have created
/// the folder or discovered that it disappeared outside the application.
fn reconcile_conversation_directory(
  dispatch : @cmd.Emit[Msg],
  msg : Msg,
  previous : Model,
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard !model.cloud_selected() &&
    model.active_conversation() is Some(conv) &&
    model.device_state(conv.device) is Some(dev) &&
    dev.bridge is Connected &&
    conv.checkout.location.is_independent() else {
    return (@cmd.none, model)
  }
  let refresh = match msg {
    FromDevice(channel, Started(session~, ..))
    | FromDevice(
      channel,
      SessionCommandDelivered(session~, delivery=@engine_session.Accepted, ..),
    ) =>
      channel == conv.device &&
      session == conv.session_id &&
      !(dev.directory_for(session) is Some(Available(Some(_))))
    FromDevice(channel, StartRejected(session~, ..)) =>
      channel == conv.device && session == conv.session_id
    _ => false
  }
  if refresh ||
    dev.directory_for(conv.session_id) is None ||
    previous.focused != conv.device ||
    previous.active_session != conv.session_id ||
    previous.active_conversation().map(active => active.store()) !=
    Some(conv.store()) {
    request_conversation_directory(dispatch, model, conv)
  } else {
    (@cmd.none, model)
  }
}
