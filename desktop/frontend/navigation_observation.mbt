///|
/// Facts accepted by the application update. This adapter alone interprets
/// root messages and compares domain state; history policy consumes these facts.
priv struct NavigationObservation {
  location : @routes.Location?
  user_visit : Bool
  session_rotated : Bool
  explicit : Bool
  repeat_visit : Bool
  retired : Array[String]
  promotion : (@routes.Location, @routes.Location)?
  durable : Array[(@routes.Location, @routes.Location)]
}

///|
fn Msg::is_navigation_visit(self : Msg) -> Bool {
  match self {
    OpenCloudConversation(..)
    | CloudAction(@cloud.Create)
    | OpenSession(_, _)
    | OpenSessionIn(_, _, _)
    | OpenSessionHere(_)
    | OpenArchivedSession(_, ..)
    | NotificationClicked(..)
    | QuickOpenAccepted(..)
    | SchedulePage(_) => true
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
    previous.cloud.user_id is Some(account) &&
    previous.cloud_draft_identity() ==
    Some(@interop.Cloud(account~, session=creation.id)) {
    let old_target : @routes.Target = match previous.navigation.location {
      Some({ target: Cloud, .. }) => Cloud
      _ => CloudDraft(account=Some(account), id=creation.id)
    }
    Some(
      (
        { device: None, target: old_target, },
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
  // Browse replies now stay inside the picker. Record a host switch when
  // the picker opens, before a confirmation starts project adoption.
  let user_visit = message.is_navigation_visit() ||
    cloud_opened ||
    (
      next.project_picker_seq != previous.project_picker_seq &&
      next.focused != previous.focused
    )
  let explicit = user_visit ||
    fork_opened ||
    message is (NewChat | NewChatIn(_, _) | NewChatRequested) ||
    (message is SessionRotated(_) && previous.navigation.new_chat_requested)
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
  let durable : Array[(@routes.Location, @routes.Location)] = []
  for conv in next.conversations {
    if next.route_device(conv.device) is Some(device) &&
      conv.has_begun() &&
      previous.find_conversation(conv.device, conv.session_id) is Some(old) &&
      !old.has_begun() {
      durable.push(
        (
          { device: Some(device), target: ChatDraft(conv.session_id), },
          { device: Some(device), target: Session(conv.session_id), },
        ),
      )
    }
  }
  {
    location: next.navigation_location(),
    user_visit,
    session_rotated: message is SessionRotated(_),
    explicit,
    repeat_visit: message
    is (OpenSession(_, _) | OpenSessionIn(_, _, _) | OpenSessionHere(_)),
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
