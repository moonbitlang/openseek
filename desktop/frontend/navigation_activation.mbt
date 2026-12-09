///|
/// Whether picking `mode` in the sidebar header moves the main column: the
/// page on screen belongs to the other mode. Picking the mode already on
/// screen only changes the list, and a page without a host shows Chat alone.
fn Model::mode_switch_moves_column(self : Model, mode : @sidebar.Mode) -> Bool {
  self.has_host() &&
  self.navigation.location is Some(location) &&
  (if location.target.is_cloud() { @sidebar.ChatMode } else { WorkMode }) !=
  mode
}

///|
/// Enter `location`: record it in history, then activate it.
fn enter_location(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  location : @routes.Location,
  replace~ : Bool,
) -> (@cmd.Cmd, Model) {
  let (write, next) = navigation_visit(model, location, replace~)
  let (activate, next) = activate_navigation(dispatch, {
    ..next,
    navigation: { ..next.navigation, phase: Waiting, },
  })
  (@cmd.batch([write, activate]), next)
}

///|
fn replace_with_new_navigation(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  target : @routes.Target,
) -> (@cmd.Cmd, Model) {
  guard model.console.page_device is Some(device) else {
    return (@cmd.none, model)
  }
  enter_location(
    dispatch,
    model,
    { device: Some(device), target, },
    replace=true,
  )
}

///|
fn activate_navigation(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard model.navigation.location is Some(location) else {
    return (@cmd.none, model)
  }
  let model = { ..model, screen: navigation_screen(location.target), }
  guard model.navigation.phase is Waiting else { return (@cmd.none, model) }
  if location.target is Cloud {
    let next = {
      ..model,
      selected_conversation: None,
      loading_conversation: None,
      api_setup: model.api_setup.close(),
      sidebar_mode: @sidebar.ChatMode,
      navigation: { ..model.navigation, phase: Active, },
    }
    if next.account is Some(account) &&
      next.cloud.user_id == Some(account.user.user_id) {
      return update_cloud(dispatch, @cloud.Create, next)
    }
    return (@cmd.none, next)
  }
  if location.target is CloudSession(account=owner, session~) {
    guard model.account is Some(account) &&
      model.cloud.user_id == Some(account.user.user_id) else {
      return (@cmd.none, { ..model, selected_conversation: None, })
    }
    let account = account.user.user_id
    if (owner is Some(owner) && owner != account) ||
      model.cloud.retired.contains(session) {
      return (
        @cmd.none,
        {
          ..model,
          selected_conversation: None,
          navigation: { ..model.navigation, phase: Missing, },
        },
      )
    }
    let location = model.bind_cloud_location(location)
    let (command, next) = update_msg(
      dispatch,
      OpenCloudConversation(account~, session~),
      {
        ..model,
        navigation: { ..model.navigation, location: Some(location), },
      },
    )
    return (
      command,
      { ..next, navigation: { ..next.navigation, phase: Active, }, },
    )
  }
  if location.target is CloudDraft(account=owner, id~) {
    guard model.account is Some(account) &&
      model.cloud.user_id == Some(account.user.user_id) else {
      return (@cmd.none, { ..model, selected_conversation: None, })
    }
    let account = account.user.user_id
    guard (owner is None || owner == Some(account)) &&
      model.cloud.draft_identity() == Some(@interop.Cloud(account~, session=id)) else {
      return (
        @cmd.none,
        {
          ..model,
          selected_conversation: None,
          navigation: { ..model.navigation, phase: Missing, },
        },
      )
    }
    return (
      @cmd.none,
      {
        ..model,
        selected_conversation: Some(CloudDraftSelection(account~, id~)),
        navigation: {
          ..model.navigation,
          location: Some(model.bind_cloud_location(location)),
          phase: Active,
        },
      },
    )
  }
  // Browser authentication and device gates own connectivity UI. Do not turn
  // an unconnected or not-yet-listed target into a missing target.
  guard location.device is Some(_) &&
    model.focused_device() is Some(dev) &&
    dev.bridge is Connected else {
    return (@cmd.none, model)
  }
  // Session inventory can arrive before the workspace snapshot identifies
  // retired standalone chats or registered projects. Resolve project ownership
  // before restoring a URL.
  if location.target is (Session(_) | ChatDraft(_) | ChatNew) {
    match dev.project_catalog {
      None => return (@cmd.none, model)
      Some(Err(message)) =>
        return (
          @cmd.none,
          {
            ..model,
            navigation: { ..model.navigation, phase: Failed(message), },
          },
        )
      Some(Ok(_)) => ()
    }
  }
  let (command, next, phase) = match location.target {
    Cloud | CloudSession(..) | CloudDraft(..) => (@cmd.none, model, Active)
    Chat => return replace_with_new_navigation(dispatch, model, ChatNew)
    ChatNew =>
      match dev.registered_draft_project() {
        Some(project) =>
          return replace_with_new_navigation(
            dispatch,
            model,
            ChatDraft(project.path),
          )
        None => (@cmd.none, model, Active)
      }
    ChatDraft(workspace) =>
      match
        dev.workspaces
        .iter()
        .find_first(ws => {
          ws.uri.path == workspace && !dev.is_chat_workspace(ws.uri)
        })
        .map(ws => ws.uri) {
        Some(project) =>
          if model.workspace_draft(model.focused, project) is Some(draft) {
            (
              @cmd.none,
              {
                ..model.activate(model.focused, draft.session_id, project),
                screen: Chat,
                loading_conversation: None,
                conversation_load_failure: None,
              }.with_active_project(Some(project)),
              Active,
            )
          } else {
            let next = model
              .with_active_project(Some(project))
              .request_new_navigation()
            (
              rotate_session(dispatch, next.focused, next.navigation.revision),
              {
                ..next,
                selected_conversation: None,
                loading_conversation: None,
              },
              PreparingNew,
            )
          }
        None =>
          match dev.registered_draft_project() {
            Some(fallback) if fallback.path != workspace =>
              return replace_with_new_navigation(
                dispatch,
                model,
                ChatDraft(fallback.path),
              )
            _ => {
              let (write, next) = navigation_visit(
                model,
                { device: location.device, target: ChatNew, },
                replace=true,
              )
              return (write, next)
            }
          }
      }
    Session(id) =>
      if model.find_conversation(model.focused, id) is Some(conv) {
        if conv.sync is ReloadFailed(..) {
          let (cmd, next) = open_session_on(dispatch, model.focused, model, id)
          return (
            cmd,
            { ..next, navigation: { ..next.navigation, phase: Active, }, },
          )
        }
        let next = {
          ..model.activate(model.focused, id, conv.project()),
          screen: Chat,
          loading_conversation: if conv.sync is Reloading(..) {
            Some({ channel: model.focused, session: id, })
          } else {
            None
          },
        }.with_active_project(Some(conv.project()))
        (@cmd.none, next, Active)
      } else if model.session_project(model.focused, id) is Some(_) {
        let (cmd, next) = update_msg(
          dispatch,
          OpenSession(model.focused, id),
          model,
        )
        (cmd, next, Active)
      } else if dev.archived.iter().find_first(item => item.id == id)
        is Some(item) {
        let (cmd, next) = update_msg(
          dispatch,
          OpenArchivedSession(
            model.focused,
            session=id,
            workspace=item.workspace,
          ),
          model,
        )
        (cmd, next, Active)
      } else if model.navigation.sessions is Some(Err(message)) {
        (@cmd.none, model, Failed(message))
      } else if model.navigation.sessions is None {
        // An archive failure cannot decide whether a live session exists
        // while its catalog is still loading.
        (@cmd.none, model, Waiting)
      } else if model.navigation.archived is Some(Err(message)) {
        (@cmd.none, model, Failed(message))
      } else if model.navigation.sessions is Some(Ok(_)) &&
        model.navigation.archived is Some(Ok(_)) {
        (@cmd.none, model, Missing)
      } else {
        (@cmd.none, model, Waiting)
      }
  }
  let next = { ..next, navigation: { ..next.navigation, phase, }, }
  (command, next)
}
