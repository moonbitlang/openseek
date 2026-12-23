///|
fn submit_cloud_shell(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  owner : @interop.ConversationIdentity,
  command : String,
) -> (@cmd.Cmd, Model) {
  guard owner is @interop.Cloud(account~, session~) &&
    model.cloud.user_id == Some(account) &&
    model.cloud.can_compose(session) &&
    model.cloud.can_launch(session) &&
    model.cloud.conversations.get(session) is Some(conv) &&
    conv.outgoing is None else {
    return (@cmd.none, model)
  }
  let (model, id) = model.allocate_submission_id()
  let shell : ShellCommand = { id, command, }
  let model = {
    ..model,
    cloud: model.cloud.replace(session, {
      ..conv,
      shell_commands: [..conv.shell_commands, shell],
      submission_sequence: conv.submission_sequence + 1,
      initial_submission: None,
      initial_attachments: [],
    }),
  }
  if model.cloud.draft_identity() == Some(owner) {
    update_cloud(dispatch, @cloud.TerminalRequested(owner, Some(shell)), model)
  } else {
    run_cloud_shell(dispatch, model, owner, shell)
  }
}

///|
fn run_cloud_shell(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  owner : @interop.ConversationIdentity,
  shell : ShellCommand,
) -> (@cmd.Cmd, Model) {
  guard owner is @interop.Cloud(..) &&
    model.terminal_target_for(owner) is Some(target) else {
    return cloud_shell_not_started(dispatch, model, shell.id, ShellUnavailable)
  }
  match target.readiness() {
    @terminal.Ready =>
      (
        dispatch(
          TerminalCommand(
            @terminal.Command::run_command(
              target~,
              shell=shell.id,
              command=shell.command,
              on_screen=model.screen is Chat &&
                model.cloud_identity() == Some(owner),
            ),
          ),
        ),
        model,
      )
    @terminal.Unavailable | @terminal.Unresolved =>
      cloud_shell_not_started(dispatch, model, shell.id, ShellUnavailable)
  }
}

///|
fn cloud_shell_not_started(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  id : String,
  notice : NotificationMessage,
) -> (@cmd.Cmd, Model) {
  guard model.cloud.user_id is Some(account) &&
    model.cloud.conversations
    .iter()
    .find_first(pair => pair.1.shell_commands.any(p => p.id == id))
    is Some((session, conv)) &&
    conv.shell_commands.iter().find_first(p => p.id == id) is Some(pending) else {
    return (@cmd.none, model)
  }
  let model = {
    ..model,
    cloud: model.cloud.replace(session, {
      ..conv,
      shell_commands: conv.shell_commands.filter(p => p.id != id),
    }),
  }
  let owner = @interop.Cloud(account~, session~)
  restore_unstarted_shell(dispatch, model, owner, pending.command, notice)
}
