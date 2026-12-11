///|
/// Facts accepted by the application update. This adapter alone interprets
/// root messages and compares domain state; history policy consumes these facts.
priv struct NavigationObservation {
  location : @routes.Location?
  user_visit : Bool
  session_rotated : Bool
  explicit : Bool
  repeat_visit : Bool
  detached_draft : Bool
  retired : Array[String]
  promotion : (@routes.Location, @routes.Location)?
  durable : (@routes.Location, @routes.Location)?
}

///|
fn Msg::is_navigation_visit(self : Msg) -> Bool {
  match self {
    Ssh(Open)
    | OpenCloudConversation(..)
    | CloudAction(@cloud.Create)
    | OpenSession(_, _)
    | OpenSessionHere(_)
    | OpenArchivedSession(_, ..)
    | NotificationClicked(..)
    | QuickOpen(_)
    | SchedulePage(_)
    | ProjectPicker(_) => true
    _ => false
  }
}

///|
fn observe_navigation_catalogs(message : Msg, model : Model) -> AppNavigation {
  // Readiness is independent from empty lists and errors. Only accepted
  // generation-bearing replies establish absence.
  if message is FromDevice(channel, reply) &&
    channel == model.focused &&
    model.device_state(channel) is Some(dev) {
    let navigation = match reply {
      BridgeReady => { ..model.navigation, sessions: None, archived: None, }
      SessionsLoaded(_, connection_generation~, request_generation~) if connection_generation ==
        dev.connection_generation &&
        request_generation == dev.sessions_request_generation =>
        { ..model.navigation, sessions: Some(Ok(())), }
      ArchivedLoaded(_, connection_generation~, request_generation~, ..) if connection_generation ==
        dev.connection_generation &&
        request_generation == dev.archived_request_generation =>
        { ..model.navigation, archived: Some(Ok(())), }
      ArchivedFailed(message~, connection_generation~, request_generation~) if connection_generation ==
        dev.connection_generation &&
        request_generation == dev.archived_request_generation =>
        { ..model.navigation, archived: Some(Err(message)), }
      SessionsFailed(message~, connection_generation~, request_generation~)
      | SessionsPartiallyLoaded(
        _,
        message~,
        connection_generation~,
        request_generation~,
        ..
      ) if connection_generation == dev.connection_generation &&
        request_generation == dev.sessions_request_generation =>
        {
          ..model.navigation,
          sessions: Some(Err(message)),
          archived: Some(Err(message)),
        }
      _ => model.navigation
    }
    return navigation
  }
  model.navigation
}

///|
fn observe_navigation(
  message : Msg,
  previous : Model,
  next : Model,
) -> NavigationObservation {
  let promotion : (@routes.Location, @routes.Location)? = if message
    is CloudAction(@cloud.Created(epoch, request, session)) &&
    epoch == previous.cloud.epoch &&
    previous.cloud.creation is Some(creation) &&
    creation.request == request &&
    next.cloud.creation is None &&
    previous.cloud.user_id is Some(account) {
    Some(
      (
        {
          device: None,
          target: CloudDraft(account=Some(account), id=creation.id),
        },
        { device: None, target: CloudSession(account=Some(account), session~), },
      ),
    )
  } else {
    None
  }
  // A successful RPC may settle in the background or be rejected as stale.
  // Only the accepted foreground transition owns a new history entry.
  let fork_opened = message is ForkCompleted(pending, Ok(reply), ..) &&
    previous.conversation_fork == Some(pending) &&
    previous.screen is Chat &&
    previous.navigation.phase is Active &&
    previous.navigation.location is Some({ target: Session(source), .. }) &&
    source == pending.source.session &&
    previous.conversation_selection() == Some(pending.source) &&
    next
    .conversation_selection()
    .map(selection => (selection.channel, selection.session)) ==
    Some((pending.source.channel, reply.session))
  // A cleared selection on a Cloud URL is not a visit: it keeps that URL's
  // unavailable state instead of falling back to the Cloud landing page.
  let cloud_opened = message
    is (CloudAction(_)
    | AccountLoaded(_, _)
    | SessionImport(_)
    | GithubImport(_)) &&
    (next.cloud_identity() is Some(_) || next.cloud_draft_identity() is Some(_)) &&
    next.selected_conversation != previous.selected_conversation
  let explicit = message.is_navigation_visit() ||
    cloud_opened ||
    fork_opened ||
    message
    is (NewChat
    | NewChatIn(_, _)
    | NewChatRequested
    | ProjectMenuProjectChosen(_)) ||
    (
      message is SessionRotated(_) &&
      previous.navigation.new_chat_requested &&
      !(previous.navigation.phase is PreparingNew)
    )
  // Conversations this page itself deleted. Their replacement draft takes
  // over the current entry; a delete from elsewhere is only observed through
  // the missing target.
  let retired : Array[String] = match message {
    FromDevice(channel, SessionsChanged(change="deleted", key~, ..)) if channel ==
      previous.focused &&
      previous.owns_deletion(channel, key) => [key.session]
    // Only a reply the update accepts removed anything; a stale one is
    // discarded there and must not move navigation either.
    FromDevice(
      channel,
      ArchivedDeleted(
        sessions~,
        connection_generation~,
        request_generation~,
        ..
      ),
    ) if channel == previous.focused &&
      previous.device_state(channel) is Some(dev) &&
      connection_generation == dev.connection_generation &&
      request_generation == dev.archived_request_generation => sessions
    _ => []
  }
  let durable : (@routes.Location, @routes.Location)? = if previous.active_conversation()
    is Some(old) &&
    !old.has_begun() &&
    next.find_conversation(old.device, old.session_id) is Some(conv) &&
    conv.has_begun() &&
    next.route_device(conv.device) is Some(device) {
    Some(
      (
        { device: Some(device), target: ChatDraft(conv.project().path), },
        { device: Some(device), target: Session(conv.session_id), },
      ),
    )
  } else {
    None
  }
  let projected = next.navigation_location()
  let detached_draft = match next.navigation.location {
    Some({ target: ChatDraft(workspace), .. }) if next.navigation.phase
      is Active &&
      next.focused_device() is Some(dev) &&
      dev.project_catalog is Some(Ok(_)) &&
      !dev.workspaces.any(ws => {
        ws.uri.path == workspace && !dev.is_chat_workspace(ws.uri)
      }) =>
      match projected {
        Some({ target: Session(_), .. }) => true
        Some({ target: ChatNew, .. }) =>
          dev.workspaces.is_empty() && next.pending_project_adoption is None
        _ => false
      }
    _ => false
  }
  {
    location: projected,
    user_visit: message.is_navigation_visit() || cloud_opened,
    session_rotated: message is SessionRotated(_),
    explicit,
    repeat_visit: message
    is (Ssh(Open) | OpenSession(_, _) | OpenSessionHere(_)),
    detached_draft,
    retired,
    promotion,
    durable,
  }
}

///|
/// The device a channel's host routes name. A relay page routes each device
/// by its own id; the desktop window and the Local Console route their one
/// page device.
fn Model::route_device(self : Model, channel : @interop.ChannelId) -> String? {
  if self.is_relay_console() {
    Some(channel.device_id())
  } else {
    self.console.page_device
  }
}
