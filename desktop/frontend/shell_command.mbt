// The composer's `!` mode at the application root. A command runs in a
// terminal tab of its conversation's workspace — where the user can watch it
// and interrupt it — and when that tab reports, its output is sent the way a
// typed message is: it starts a turn while the conversation is idle, and
// steers or queues behind an open one. The agent therefore answers a command's
// output like any other message, and nothing about delivery is special to `!`.

///|
/// How long a `!` command waits for its conversation's checkout to become
/// known before it is handed back: `ShellPlacementRetries` checks,
/// `ShellPlacementRetryMs` apart.
const ShellPlacementRetries = 30

///|
const ShellPlacementRetryMs = 100

///|
/// The conversation whose `!` command `id` is still running.
fn Model::conversation_by_shell(self : Model, id : String) -> Conversation? {
  self.conversations
  .iter()
  .find_first(conv => conv.shell_commands.any(pending => pending.id == id))
}

///|
/// A `!` command was submitted from `conv`'s composer: list it as running and
/// start it. A fresh worktree-mode conversation creates its worktree first,
/// as its first prompt or goal would.
fn submit_shell_command(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  conv : Conversation,
  command : String,
) -> (@cmd.Cmd, Model) {
  // Advancing the submission sequence is the composer's acceptance signal: it
  // clears the `!` draft the way it clears a sent prompt. The id it mints
  // names the command's terminal tab.
  let (model, id) = model.allocate_submission_id()
  let model = model.replace_conversation({
    ..conv,
    task: "",
    images: [],
    mentions: [],
    composer_draft_present: false,
    shell_commands: [..conv.shell_commands, { id, command, }],
  })
  match conv.goal_creates_worktree() {
    Some(workspace) =>
      (
        run_shell_in_new_worktree(
          locale=model.locale,
          dispatch,
          conv.device,
          conv.session_id,
          workspace,
          id~,
        ),
        model,
      )
    None =>
      run_shell_command(
        dispatch,
        model,
        channel=conv.device,
        session=conv.session_id,
        id~,
        expected_worktree?=conv.worktree_name(),
      )
  }
}

///|
/// Open the terminal tab that runs `!` command `id`.
fn run_shell_command(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  channel~ : @interop.ChannelId,
  session~ : String,
  id~ : String,
  expected_worktree? : String,
  attempt~ : Int32 = 0,
) -> (@cmd.Cmd, Model) {
  guard model.find_conversation(channel, session) is Some(conv) &&
    conv.shell_commands.iter().find_first(pending => pending.id == id)
    is Some(pending) else {
    return (@cmd.none, model)
  }
  fn fail_start() {
    shell_not_started(
      dispatch,
      model,
      channel,
      session,
      id,
      shell_text(model.locale, ShellTerminalUnavailable),
    )
  }
  let owner = @interop.Host({ channel, session, })
  guard conv.worktree_name() == expected_worktree &&
    model.terminal_target_for(owner) is Some(target) else {
    return fail_start()
  }
  if target.placement is Some(placement) &&
    placement.worktree_name() != expected_worktree {
    return fail_start()
  }
  match target.readiness() {
    @terminal.Ready =>
      (
        dispatch(
          TerminalCommand(
            @terminal.Command::run_command(
              target~,
              shell=id,
              command=pending.command,
              on_screen=model.screen is Chat &&
                model
                .conversation_selection()
                .map_or(false, selected => {
                  selected.channel == channel && selected.session == session
                }),
            ),
          ),
        ),
        model,
      )
    // A worktree created a moment ago is bound before its registry row
    // arrives (`worktree.changed`), and the terminal needs that row to know
    // the checkout. Ask again shortly, for a bounded while.
    @terminal.Unresolved if attempt < ShellPlacementRetries =>
      (
        @cmd.delay(
          dispatch(
            RunShellCommand(
              channel~,
              session~,
              id~,
              expected_worktree~,
              attempt=attempt + 1,
            ),
          ),
          ShellPlacementRetryMs,
        ),
        model,
      )
    @terminal.Unresolved | @terminal.Unavailable => fail_start()
  }
}

///|
/// Restore an unstarted `!` command through the shared composer protocol and
/// surface `notice`. The composer keeps any newer draft intact.
fn restore_unstarted_shell(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  owner : @interop.ConversationIdentity,
  command : String,
  notice : NotificationMessage,
) -> (@cmd.Cmd, Model) {
  let restore = model
    .command_result_input(owner)
    .map_or(@cmd.none, input => {
      dispatch(ComposerCommandResult(@composer.Restore(input, "!" + command)))
    })
  let (report, model) = model.notify(dispatch, notice)
  (@cmd.batch([report, restore]), model)
}

///|
/// `!` command `id` never ran on a Host conversation: retire its row, keep
/// draft presence across the asynchronous composer restore so a fresh chat
/// stays kept, and hand the command back via `@composer.Restore`.
fn shell_not_started(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  channel : @interop.ChannelId,
  session : String,
  id : String,
  message : String,
) -> (@cmd.Cmd, Model) {
  guard model.find_conversation(channel, session) is Some(conv) &&
    conv.shell_commands.iter().find_first(pending => pending.id == id)
    is Some(pending) else {
    return (@cmd.none, model)
  }
  let owner = @interop.Host({ channel, session, })
  let model = model.replace_conversation({
    ..conv,
    shell_commands: conv.shell_commands.filter(other => other.id != id),
    // Keep draft presence true while `@composer.Restore` is in flight so a
    // fresh "New chat" does not momentarily appear empty (`draft_empty()`).
    composer_draft_present: true,
  })
  restore_unstarted_shell(dispatch, model, owner, pending.command, Raw(message))
}

///|
/// `!` command `shell` never ran on whichever Host or Cloud conversation owns
/// it: retire its row, restore `!<command>` through `@composer.Restore`, and
/// report `message`.
fn shell_command_not_started(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  shell : String,
  message : String,
) -> (@cmd.Cmd, Model) {
  match model.conversation_by_shell(shell) {
    Some(conv) =>
      shell_not_started(
        dispatch,
        model,
        conv.device,
        conv.session_id,
        shell,
        message,
      )
    None => cloud_shell_not_started(dispatch, model, shell, Raw(message))
  }
}

///|
/// The terminal tab of `!` command `shell` reported: the command is over.
/// `exit_code` is `None` when it did not exit on its own account (its tab was
/// closed, its connection dropped, a signal killed it), and `output` is the
/// plain text its terminal showed. The result is wrapped in the
/// `<user_shell_command>` envelope — which the transcript renders as a card —
/// and sent.
fn shell_command_finished(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  shell : String,
  exit_code : Int32?,
  output : String,
  truncated : Bool,
) -> (@cmd.Cmd, Model) {
  let host = model.conversation_by_shell(shell)
  let cloud = model.cloud.conversations
    .iter()
    .find_first(pair => pair.1.shell_commands.any(p => p.id == shell))
  let (owner, pending, model) = if host is Some(conv) {
    let pending = conv.shell_commands
      .iter()
      .find_first(p => p.id == shell)
      .unwrap()
    (
      @interop.Host({ channel: conv.device, session: conv.session_id, }),
      pending,
      model.replace_conversation({
        ..conv,
        shell_commands: conv.shell_commands.filter(p => p.id != shell),
      }),
    )
  } else if cloud is Some((session, conv)) &&
    model.cloud.user_id is Some(account) {
    let pending = conv.shell_commands
      .iter()
      .find_first(p => p.id == shell)
      .unwrap()
    (
      @interop.Cloud(account~, session~),
      pending,
      {
        ..model,
        cloud: model.cloud.replace(session, {
          ..conv,
          shell_commands: conv.shell_commands.filter(p => p.id != shell),
        }),
      },
    )
  } else {
    return (@cmd.none, model)
  }
  let model = model.bump_excerpt_revision(owner)
  let text = @command_context.encode(
    pending.command,
    Ok({ exit_code, text: output, output_limit_reached: truncated, }),
  )
  (
    model
    .command_result_input(owner)
    .map_or(@cmd.none, input => {
      dispatch(ComposerCommandResult(@composer.Ready(input, shell, text)))
    }),
    model,
  )
}
