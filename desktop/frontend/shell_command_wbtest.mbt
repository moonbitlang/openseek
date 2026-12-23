///|
/// Exercise the real host command-result handoff (`shell_command_finished` ->
/// `submit_command_result` -> `Settled`, plus `recover_command_result` when
/// declined). Composer draft holding itself is covered in `composer/`.
fn finish_shell_to_host(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  id : String,
  exit : Int32?,
  output : String,
  truncated : Bool,
) -> (Bool, Model) {
  let reports : Array[(@composer.Identity, String, String)] = []
  let capture = @cmd.Emit(message => {
    if message is ComposerCommandResult(@composer.Ready(input, shell_id, text)) {
      reports.push((input.identity, shell_id, text))
    }
    @cmd.none
  })
  let (_, model) = shell_command_finished(
    capture, model, id, exit, output, truncated,
  )
  guard reports is [(identity, shell_id, text)] else { return (false, model) }
  let settled : Array[Bool] = []
  let settle_capture = @cmd.Emit(message => {
    if message is ComposerCommandResult(@composer.Settled(_, _, accepted)) {
      settled.push(accepted)
    }
    dispatch(message)
  })
  let (_, next) = submit_command_result(
    settle_capture,
    model,
    identity,
    shell_id,
    text,
    None,
  )
  let accepted = settled is [true]
  let next = if accepted {
    next
  } else {
    recover_command_result(next, identity).1
  }
  (accepted, next)
}

///|
/// A conversation with `!` command `s1` (`ls`) still running and the user's
/// own unsent writing in the composer.
fn with_running_shell(model : Model, conv : Conversation) -> Model {
  model.replace_conversation({
    ..conv,
    task: "my own draft",
    composer_draft_present: true,
    shell_commands: [{ id: "s1", command: "ls", }],
  })
}

///|
test "a finished ! command starts a turn with its result when the conversation is idle" {
  let dispatch = test_dispatch()
  let model = with_running_shell(test_model(), test_model().active())
  let (accepted, sent) = finish_shell_to_host(
    dispatch,
    model,
    "s1",
    Some(0),
    "README.md\nsrc",
    false,
  )
  assert_true(accepted)
  let conv = sent.active()
  assert_true(conv.shell_commands.is_empty())
  assert_true(conv.run is Starting(..))
  guard conv.pending_prompt is Some({ draft, .. }) &&
    @command_context.parse(draft) is Some(result) else {
    fail("the result was not sent as the turn's prompt")
  }
  assert_eq(result.command, "ls")
  assert_eq(result.exit, "0")
  assert_eq(result.output, ["README.md", "src"])
  // The user's own writing was set aside for the send, not consumed by it.
  assert_eq(conv.task, "my own draft")
  assert_true(conv.composer_draft_present)
}

///|
test "a finished ! command steers the turn that is running" {
  let dispatch = test_dispatch()
  let model = with_running_shell(test_model(), running_conversation())
  let (accepted, sent) = finish_shell_to_host(
    dispatch,
    model,
    "s1",
    None,
    "partial",
    false,
  )
  assert_true(accepted)
  let conv = sent.active()
  assert_true(conv.shell_commands.is_empty())
  guard conv.pending_steers is [steer] &&
    @command_context.parse(steer.content) is Some(result) else {
    fail("the result was not sent into the open turn")
  }
  assert_eq(steer.run_id, Some("r7"))
  // It did not exit on its own account: interrupted, or its tab was closed.
  assert_eq(result.exit, "cancelled")
  assert_eq(conv.task, "my own draft")
}

///|
test "a result that cannot be sent yet settles declined for composer recovery" {
  let dispatch = test_dispatch()
  let model = with_running_shell(test_model(), {
    ..test_model().active(),
    controls: { ..test_model().active().controls, compaction: Compacting, },
  })
  let (accepted, held) = finish_shell_to_host(
    dispatch,
    model,
    "s1",
    Some(0),
    "out",
    false,
  )
  assert_false(accepted)
  let conv = held.active()
  assert_true(conv.shell_commands.is_empty())
  assert_true(conv.run is NoRun(..))
  assert_eq(conv.task, "my own draft")
  assert_true(conv.composer_draft_present)
}

///|
test "a ! command that never ran restores through the shared composer protocol" {
  let restores : Array[(@interop.ConversationIdentity, String)] = []
  let capture = @cmd.Emit(message => {
    if message is ComposerCommandResult(@composer.Restore(input, text)) {
      restores.push((input.identity.owner, text))
    }
    @cmd.none
  })
  let conv = test_model().active()
  let host_owner = @interop.Host({
    channel: conv.device,
    session: conv.session_id,
  })
  let empty = test_model().replace_conversation({
    ..conv,
    shell_commands: [{ id: "s1", command: "moon test", }],
  })
  let (_, restored) = shell_command_not_started(
    capture, empty, "s1", "no terminal",
  )
  assert_true(restored.active().shell_commands.is_empty())
  // Draft restoration goes through `@composer.Restore` rather than mutating
  // `conv.task`, while keeping draft presence true so a fresh chat stays kept.
  assert_eq(restored.active().task, "")
  assert_true(restored.active().composer_draft_present)
  assert_true(restored.active().worth_keeping())
  assert_true(
    restored.notifications.any(toast => toast.message == Raw("no terminal")),
  )
  assert_eq(restores, [(host_owner, "!moon test")])
  // Existing host root draft is preserved untouched; composer decides whether
  // to ignore Restore when its entry holds a newer draft.
  restores.clear()
  let (_, kept) = shell_not_started(
    capture,
    with_running_shell(test_model(), conv),
    conv.device,
    conv.session_id,
    "s1",
    "no terminal",
  )
  assert_true(kept.active().shell_commands.is_empty())
  assert_eq(kept.active().task, "my own draft")
  assert_true(kept.active().composer_draft_present)
  assert_eq(restores, [(host_owner, "!ls")])
  // Cloud unstarted commands share the exact same Restore handoff.
  restores.clear()
  let cloud_base = integrated_cloud_model()
  let cloud_owner = cloud_base.cloud_identity().unwrap()
  let cloud_session = cloud_owner.session()
  let cloud_with_shell = {
    ..cloud_base,
    cloud: cloud_base.cloud.replace(cloud_session, {
      ..cloud_base.cloud.conversations[cloud_session],
      shell_commands: [{ id: "c1", command: "pwd", }],
    }),
  }
  let (_, cloud_restored) = shell_command_not_started(
    capture, cloud_with_shell, "c1", "cloud denied",
  )
  assert_true(
    cloud_restored.cloud.conversations[cloud_session].shell_commands.is_empty(),
  )
  assert_true(
    cloud_restored.notifications.any(toast => {
      toast.message == Raw("cloud denied")
    }),
  )
  assert_eq(restores, [(cloud_owner, "!pwd")])
  // An unknown shell id emits nothing.
  restores.clear()
  let (_, unchanged) = shell_command_not_started(
    capture, cloud_restored, "missing", "ignored",
  )
  assert_true(restores.is_empty())
  assert_eq(
    unchanged.notifications.length(),
    cloud_restored.notifications.length(),
  )
}

///|
test "a report for a command nobody is waiting on changes nothing" {
  let dispatch = test_dispatch()
  let model = test_model()
  let (_, same) = finish_shell_to_host(
    dispatch,
    model,
    "unknown",
    Some(0),
    "out",
    false,
  )
  assert_true(same.active() == model.active())
}

///|
test "a result from a device that is not focused settles declined without mutating its draft" {
  let dispatch = test_dispatch()
  let model = with_running_shell(test_model(), test_model().active())
  // The page mirrors host settings for the focused device only.
  let elsewhere = { ..model, focused: @interop.ChannelId::Remote("device-b"), }
  let (accepted, held) = finish_shell_to_host(
    dispatch,
    elsewhere,
    "s1",
    Some(0),
    "out",
    false,
  )
  assert_false(accepted)
  guard held.find_conversation(@interop.ChannelId::Local, "desktop-test")
    is Some(conv) else {
    fail("the conversation is gone")
  }
  assert_true(conv.shell_commands.is_empty())
  assert_true(conv.run is NoRun(..))
  assert_eq(conv.task, "my own draft")
}

///|
test "a recovered result takes the draft out of a queue edit" {
  let dispatch = test_dispatch()
  let conv = {
    ..running_conversation(),
    queue_edit: Some(Saving(id="queued-1", run_id="r7", mentions=[])),
    queued_inputs: [{ id: "queued-1", content: "original", images: [], }],
  }
  let model = with_running_shell(test_model(), conv)
  // A device that is not focused: the result settles declined and detaches.
  let elsewhere = { ..model, focused: @interop.ChannelId::Remote("device-b"), }
  let (accepted, held) = finish_shell_to_host(
    dispatch,
    elsewhere,
    "s1",
    Some(0),
    "out",
    false,
  )
  assert_false(accepted)
  guard held.find_conversation(@interop.ChannelId::Local, "desktop-test")
    is Some(after) else {
    fail("the conversation is gone")
  }
  // The recovered result detaches the draft, but cannot release the
  // outstanding request's lock and permit a second save of the same item.
  assert_true(after.queue_edit is Some(SavingDetached(..)))
  assert_eq(after.task, "my own draft")
  let focused = { ..held, focused: after.device, }
  let (_, edited) = update(
    dispatch,
    ComposerAction(
      @composer.QueuedInputEditRequested(
        identity=focused.composer_input().identity,
        id="queued-1",
      ),
    ),
    focused,
  )
  assert_true(edited.active().queue_edit == after.queue_edit)
  let (_, duplicate) = update(dispatch, Send, edited)
  assert_eq(duplicate.active().task, after.task)
  assert_true(duplicate.active().queue_edit == after.queue_edit)
  let (_, rejected) = update_device_msg(
    dispatch,
    after.device,
    QueueEditRejected(
      session=after.session_id,
      id="queued-1",
      run_id="r7",
      message="save rejected",
    ),
    focused,
  )
  assert_true(rejected.active().queue_edit is None)
  assert_eq(rejected.active().task, after.task)
  let accepted = QueueAccepted(
    session=after.session_id,
    action=QueueEdit(id="queued-1", text="accepted revision", images=[]),
    run_id="r7",
  )
  for _ in 0..<2 {
    let (_, updated) = update_device_msg(dispatch, after.device, accepted, held)
    guard updated.find_conversation(after.device, after.session_id)
      is Some(saved) else {
      fail("the conversation is gone")
    }
    assert_eq(saved.queued_inputs[0].content, "accepted revision")
    assert_true(saved.queue_edit is None)
    assert_eq(saved.task, after.task)
    assert_eq(updated.submission_sequence, held.submission_sequence)
  }
  assert_eq(after.queued_inputs[0].content, "original")
}

///|
test "terminal completion addresses the shared composer once without mutating its draft" {
  let reports : Array[@composer.CommandResult] = []
  let capture = @cmd.Emit(message => {
    if message is ComposerCommandResult(result) {
      reports.push(result)
    }
    @cmd.none
  })
  let model = with_running_shell(test_model(), test_model().active())
  let (_, next) = shell_command_finished(
    capture,
    model,
    "s1",
    Some(0),
    "output",
    false,
  )
  assert_eq(next.active().task, "my own draft")
  assert_true(next.active().shell_commands.is_empty())
  assert_true(next.active().run is NoRun(..))
  assert_true(
    reports is [@composer.Ready(input, "s1", text)] &&
    input.identity.owner.session() == "desktop-test" &&
    @command_context.parse(text) is Some(_),
  )
  let _ = shell_command_finished(capture, next, "s1", Some(0), "output", false)
  assert_eq(reports.length(), 1)
}

///|
test "shared result recovery detaches a queue edit without changing its queued message" {
  let conv = {
    ..running_conversation(),
    queue_edit: Some(Saving(id="queued-1", run_id="r7", mentions=[])),
    queued_inputs: [{ id: "queued-1", content: "original", images: [], }],
  }
  let model = test_model().replace_conversation(conv)
  let identity = model.composer_input().identity
  let (_, recovered) = recover_command_result(model, identity)
  assert_true(recovered.active().queue_edit is Some(SavingDetached(..)))
  assert_true(recovered.active().queued_inputs == conv.queued_inputs)
}

///|
test "first ! command in a fresh worktree chat handles setup failure and creates worktree on retry before terminal open" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let worktree_root = @interop.ChannelId::Local.test_resource(
    "/proj/.worktrees/wt-1",
  )
  let base = test_model()
    .replace_conversation({
      ..test_model().active(),
      checkout_location: Project(root=workspace),
      worktree_mode: true,
    })
    .with_dev(dev => {
      dev
      .with_workspaces([workspace])
      .with_workspace_settings(workspace, true, generation=1)
    })
  let conv = base.active()
  assert_true(conv.goal_creates_worktree() == Some(workspace))
  let terminal_cmds : Array[@terminal.Command] = []
  let track_dispatch = @cmd.Emit(message => {
    if message is TerminalCommand(command) {
      terminal_cmds.push(command)
    }
    @cmd.none
  })
  // First submit defers terminal creation until worktree setup succeeds.
  let (_, submitted) = submit_shell_command(track_dispatch, base, conv, "pwd")
  guard submitted.active().shell_commands is [{ id: first_id, command: "pwd", }] else {
    fail("expected first pending shell command")
  }
  assert_eq(submitted.active().task, "")
  assert_true(terminal_cmds.is_empty())
  assert_true(submitted.active().goal_creates_worktree() == Some(workspace))
  // Worktree setup failure restores `!pwd` via `@composer.Restore`, surfaces
  // the error, and leaves worktree mode ready for retry without opening a
  // terminal.
  let restored_drafts : Array[String] = []
  let capture = @cmd.Emit(message => {
    if message is ComposerCommandResult(@composer.Restore(_, text)) {
      restored_drafts.push(text)
    }
    @cmd.none
  })
  let failure_message = shell_text(English, ShellWorktreeFailed) + "git failed"
  let (_, failed) = update(
    capture,
    ShellNotStarted(
      channel=conv.device,
      session=conv.session_id,
      id=first_id,
      message=failure_message,
    ),
    submitted,
  )
  assert_true(failed.active().shell_commands.is_empty())
  assert_eq(failed.active().task, "")
  assert_true(failed.active().composer_draft_present)
  assert_true(failed.active().worth_keeping())
  assert_eq(restored_drafts, ["!pwd"])
  assert_true(failed.active().worktree_mode)
  assert_true(failed.active().goal_creates_worktree() == Some(workspace))
  assert_false(failed.terminal_panel.open)
  assert_true(
    failed.notifications.any(toast => toast.message == Raw(failure_message)),
  )
  // Retry submits a fresh command id, still waiting on worktree creation before
  // opening a terminal.
  let (_, retried) = submit_shell_command(
    track_dispatch,
    failed,
    failed.active(),
    "pwd",
  )
  guard retried.active().shell_commands is [{ id: retry_id, command: "pwd", }] else {
    fail("expected retried pending shell command")
  }
  assert_true(retry_id != first_id)
  assert_true(terminal_cmds.is_empty())
  // Worktree creation binds the conversation before `RunShellCommand` opens the
  // terminal. Before the registry row arrives, placement stays unresolved and
  // defers without failing the command.
  let (_, bound) = update_dev(
    dispatch,
    WorktreeCreated(workspace~, name="wt-1", session=conv.session_id),
    retried,
  )
  assert_eq(bound.active().worktree_name(), Some("wt-1"))
  assert_false(bound.active().worktree_mode)
  assert_true(bound.active().goal_creates_worktree() is None)
  assert_true(bound.conversation_placement(bound.active()) is None)
  let (_, waiting) = update(
    track_dispatch,
    RunShellCommand(
      channel=conv.device,
      session=conv.session_id,
      id=retry_id,
      expected_worktree=Some("wt-1"),
      attempt=0,
    ),
    bound,
  )
  assert_true(terminal_cmds.is_empty())
  assert_true(
    waiting.active().shell_commands == [{ id: retry_id, command: "pwd", }],
  )
  // Mismatched expected_worktree rejects without starting in the wrong checkout.
  restored_drafts.clear()
  let (_, mismatched) = update(
    capture,
    RunShellCommand(
      channel=conv.device,
      session=conv.session_id,
      id=retry_id,
      expected_worktree=Some("wt-other"),
      attempt=0,
    ),
    waiting,
  )
  assert_true(mismatched.active().shell_commands.is_empty())
  assert_eq(mismatched.active().task, "")
  assert_true(mismatched.active().composer_draft_present)
  assert_eq(restored_drafts, ["!pwd"])
  // Once the worktree registry row lands, `RunShellCommand` opens a terminal
  // tab in the newly created worktree.
  let ready = waiting.with_dev(dev => {
    dev.with_worktrees(
      workspace,
      [
        {
          name: "wt-1",
          sessions: [conv.session_id],
          path: Some(worktree_root),
          present: true,
        },
      ],
      generation=1,
    )
  })
  assert_true(
    ready.conversation_placement(ready.active())
    is Some(@interop.Worktree(name="wt-1", root~, ..)) &&
    root == worktree_root,
  )
  let (_, started) = update(
    track_dispatch,
    RunShellCommand(
      channel=conv.device,
      session=conv.session_id,
      id=retry_id,
      expected_worktree=Some("wt-1"),
      attempt=1,
    ),
    ready,
  )
  assert_eq(terminal_cmds.length(), 1)
  assert_false(started.terminal_panel.open)
  terminal_cmds.clear()
  let (_, revealed) = update(
    track_dispatch,
    ComposerAction(
      @composer.ShellTerminalRequested(
        identity=started.composer_input().identity,
        id=retry_id,
      ),
    ),
    started,
  )
  assert_true(revealed.terminal_panel.open)
  assert_true(
    terminal_cmds ==
    [
      @terminal.Command::reveal_command(shell=retry_id),
      @terminal.Command::sync(),
    ],
  )
}

///|
test "ShellTerminalRequested routes by stable id and ignores unloaded or background owners" {
  let terminal_cmds : Array[@terminal.Command] = []
  let dispatch = @cmd.Emit(message => {
    if message is TerminalCommand(command) {
      terminal_cmds.push(command)
    }
    @cmd.none
  })
  let base = test_model()
  let conv = base.active()
  let with_s2 = base.replace_conversation({
    ..conv,
    shell_commands: [{ id: "s-2", command: "sleep 2", }],
  })
  let (_, model) = run_shell_command(
    dispatch,
    with_s2,
    channel=conv.device,
    session=conv.session_id,
    id="s-2",
  )
  let identity = model.composer_input().identity
  terminal_cmds.clear()
  // Missing/finished id is ignored.
  let (_, missing) = update(
    dispatch,
    ComposerAction(@composer.ShellTerminalRequested(identity~, id="s-1")),
    model,
  )
  assert_false(missing.terminal_panel.open)
  assert_true(terminal_cmds.is_empty())
  // Unloaded Host transition ignores stale click from previous active session.
  let (_, loading) = update(
    dispatch,
    OpenSessionIn(conv.device, "unloaded-session", conv.store()),
    model,
  )
  let (_, ignored_loading) = update(
    dispatch,
    ComposerAction(@composer.ShellTerminalRequested(identity~, id="s-2")),
    loading,
  )
  assert_false(ignored_loading.terminal_panel.open)
  assert_true(terminal_cmds.is_empty())
  // Foreground surviving id reveals the terminal panel and dispatches RevealCommand.
  let (_, revealed) = update(
    dispatch,
    ComposerAction(@composer.ShellTerminalRequested(identity~, id="s-2")),
    model,
  )
  assert_true(revealed.terminal_panel.open)
  assert_true(
    terminal_cmds ==
    [@terminal.Command::reveal_command(shell="s-2"), @terminal.Command::sync()],
  )
  terminal_cmds.clear()
  // Background Cloud click after switching away is ignored.
  let cloud_base = integrated_cloud_model()
  let cloud_identity = cloud_base.composer_input().identity
  let cloud_with_cmd = {
    ..cloud_base,
    cloud: cloud_base.cloud.replace("cloud-a", {
      ..cloud_base.cloud.conversations["cloud-a"],
      shell_commands: [{ id: "cs-2", command: "sleep 2", }],
    }),
  }
  let (_, cloud_left) = update(
    dispatch,
    OpenSession(conv.device, conv.session_id),
    cloud_with_cmd,
  )
  terminal_cmds.clear()
  let (_, ignored_cloud) = update(
    dispatch,
    ComposerAction(
      @composer.ShellTerminalRequested(identity=cloud_identity, id="cs-2"),
    ),
    cloud_left,
  )
  assert_false(ignored_cloud.terminal_panel.open)
  assert_true(terminal_cmds.is_empty())
}

///|
test "mobile rejects ! commands without starting worktree or Cloud creation" {
  let dispatch = test_dispatch()
  let host_mobile = { ..test_model(), mobile: true, }
  let host_id = host_mobile.composer_input().identity
  assert_true(host_mobile.composer_input().shell is @composer.ShellUnavailable)
  for
    action in [
      @composer.ShellCommandUnavailable(identity=host_id),
      @composer.ShellCommandSubmitted(identity=host_id, command="ls"),
    ] {
    let (_, refused) = update(dispatch, ComposerAction(action), host_mobile)
    assert_true(refused.active().shell_commands.is_empty())
    assert_true(
      refused.notifications.any(toast => toast.message == ShellUnsupported),
    )
  }
  let (_, cloud_draft) = update(dispatch, CloudAction(@cloud.Create), {
    ..integrated_cloud_model(),
    mobile: true,
  })
  let cloud_id = cloud_draft.composer_input().identity
  assert_true(cloud_draft.composer_input().shell is @composer.ShellUnavailable)
  let (_, refused_cloud) = update(
    dispatch,
    ComposerAction(
      @composer.ShellCommandSubmitted(identity=cloud_id, command="ls"),
    ),
    cloud_draft,
  )
  assert_false(refused_cloud.cloud.creating_session())
  assert_true(
    refused_cloud.notifications.any(toast => toast.message == ShellUnsupported),
  )
}

///|
test "explicit composer projections preserve domestic guest drafts and background Cloud roots" {
  let dispatch = test_dispatch()
  // Domestic unauthenticated guest draft remains editable with ShellOff.
  let signed_out_cloud = {
    ..integrated_cloud_model(),
    is_desktop: false,
    show_icp_filing: true,
    is_guest: true,
    account: None,
    cloud: @cloud.State::empty(),
    selected_conversation: None,
  }
  let (_, guest_draft) = update(
    dispatch,
    CloudAction(@cloud.Create),
    signed_out_cloud,
  )
  assert_true(guest_draft.cloud_draft_identity() is Some(_))
  let guest_input = guest_draft.composer_input()
  assert_false(guest_input.presentation.disabled)
  assert_true(guest_input.shell is @composer.ShellOff)
  // Background Cloud command_result_input retains the owning session's root
  // even while a Host conversation is in the foreground.
  let cloud_base = integrated_cloud_model()
  let host_conv = cloud_base.conversations[0]
  let (_, on_host) = update(
    dispatch,
    OpenSession(host_conv.device, host_conv.session_id),
    cloud_base,
  )
  assert_false(on_host.cloud_selected())
  let owner_a = @interop.Cloud(account="fixture-user", session="cloud-a")
  guard on_host.command_result_input(owner_a) is Some(bg_input) else {
    fail("expected background Cloud command_result_input")
  }
  assert_eq(
    bg_input.root,
    @resource.cloud_root(@cloud.cloud_origin, "fixture-user", "cloud-a"),
  )
  // Background Host command delivery while viewing Cloud starts the Host
  // turn without changing the foreground Cloud selection or Host draft.
  let host_with_shell = cloud_base
    .with_host_endpoint(deepseek_key_saved=true)
    .replace_conversation({
      ..host_conv,
      task: "host draft",
      composer_draft_present: true,
    })
  let host_owner = @interop.Host({
    channel: host_conv.device,
    session: host_conv.session_id,
  })
  guard host_with_shell.command_result_input(host_owner) is Some(host_input) else {
    fail("expected background Host command_result_input")
  }
  let (_, after_bg_host) = submit_command_result(
    dispatch,
    host_with_shell,
    host_input.identity,
    "bg-1",
    "<user_shell_command>bg</user_shell_command>",
    None,
  )
  assert_true(after_bg_host.cloud_selected())
  assert_eq(after_bg_host.cloud_identity(), Some(owner_a))
  assert_true(
    after_bg_host
    .find_conversation(host_conv.device, host_conv.session_id)
    .map_or(false, c => c.run is Starting(..) && c.task == "host draft"),
  )
}

///|
test "Cloud command results survive outgoing client-tools wait and settle QueueAdd promotions as applied" {
  let settled : Array[(String, Bool)] = []
  let dispatch : @cmd.Emit[Msg] = @cmd.Emit(msg => {
    if msg is ComposerCommandResult(@composer.Settled(_, id, applied)) {
      settled.push((id, applied))
    }
    @cmd.none
  })
  let base = integrated_cloud_model()
  let owner = base.cloud_identity().unwrap()
  let identity = base.composer_input().identity
  // 1. Outgoing wait when client_tools=true and client_tools_ready=false.
  let waiting = {
    ..base,
    is_desktop: true,
    cloud: {
      ..base.cloud.replace("cloud-a", {
        ..base.cloud.conversations["cloud-a"],
        client_tools_ready: false,
        last_seq: Some(1),
        watch_status: Watching,
        loading: false,
        history_required: false,
      }),
      client_tools: true,
    },
  }
  let (_, queued_outgoing) = submit_command_result(
    dispatch,
    waiting,
    identity,
    "shell-out",
    "<user_shell_command>ok</user_shell_command>",
    None,
  )
  // Must NOT prematurely settle false while held in outgoing.
  assert_true(settled.is_empty())
  assert_true(
    queued_outgoing.cloud.conversations["cloud-a"].outgoing
    is Some(
      {
        input: @cloud.Prompt(
          preserve_draft=true,
          result_id=Some("shell-out"),
          ..
        ),
        ..
      },
    ),
  )
  // ClientToolsReady advances outgoing -> pending keeping result_id.
  let (_, promoted_pending) = update_cloud(
    dispatch,
    @cloud.ClientToolsReady(queued_outgoing.cloud.epoch, "cloud-a", true),
    queued_outgoing,
  )
  assert_true(settled.is_empty())
  let send_req = promoted_pending.cloud.conversations["cloud-a"].send_request
  // Definite SendFailed settles the result false once.
  let (_, _) = update_cloud(
    dispatch,
    @cloud.SendFailed(
      promoted_pending.cloud.epoch,
      "cloud-a",
      send_req,
      @cloud.Failure::Http(500),
    ),
    promoted_pending,
  )
  assert_eq(settled, [("shell-out", false)])
  ignore(owner)
}
