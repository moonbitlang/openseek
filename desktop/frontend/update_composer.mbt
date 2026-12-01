///|
/// Write a large selection through the Host only after the user submits it.
/// This still sends every match and its source in one request. Proton 0.2.11
/// rejects serialized payloads above 1 MiB before the Host can write the file;
/// the Host's artifact-size limit does not make those requests transferable.
/// The callback identifies this submission without carrying its draft again.
fn PendingSemanticSubmission::materialize(
  self : PendingSemanticSubmission,
  dispatch : @cmd.Emit[Msg],
  owner : @interop.ConversationKey,
) -> @cmd.Cmd {
  let reference = self.reference
  let submission_id = self.submission_id
  let pattern_count = reference.patterns.length()
  let payload = reference.materialize_payload(root=reference.root)
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply : @protocol.MaterializeSemanticSelectionReply = @interop.bridge_request(
        owner.channel,
        @commands.fs_materialize_semantic_selection,
        payload,
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              SemanticSelectionMaterializationFailed(
                owner~,
                submission_id~,
                message=@interop.bridge_error_text(error),
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        dispatch(
          SemanticSelectionMaterialized(owner~, submission_id~, artifact={
            path: reply.path,
            pattern_count,
            match_count: reply.match_count,
          }),
        ),
      )
    })
    |> ignore
  })
}

///|
/// Show the Search explorer filtered to the selection a semantic composer chip
/// stands for. The chip is the live selection itself, so nothing is restored.
fn open_semantic_selection(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  let (open_cmd, opened) = open_explorer(
    dispatch,
    model,
    @fileeditor.ExplorerSearch,
  )
  let (filter_cmd, filtered) = update_file_editor(
    dispatch,
    @fileeditor.Search(
      @grep_search.SetSemanticResultFilter(@grep_search.SelectedSemanticResults),
    ),
    opened,
  )
  (@cmd.batch([open_cmd, filter_cmd]), filtered)
}

///|
/// Run an operation that reads `model.focused` and `model.active_session`
/// against a specific conversation, then restore the visible selection while
/// keeping every state mutation made to the targeted conversation.
fn Model::with_targeted_conversation(
  self : Model,
  conv : Conversation,
  action : (Model) -> (@cmd.Cmd, Model),
) -> (@cmd.Cmd, Model) {
  let original_focus = self.focused
  let original_session = self.active_session
  let (command, updated) = action({
    ..self,
    focused: conv.device,
    active_session: conv.session_id,
  })
  (
    command,
    { ..updated, focused: original_focus, active_session: original_session, },
  )
}

///|
/// Open a composer mention chip on a Host/Codex conversation, routing semantic
/// selections to the Search explorer and file/annotation mentions to the editor.
fn open_host_mention(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  mention : Mention,
  return_to? : @interop.ConversationKey,
) -> (@cmd.Cmd, Model) {
  if mention.ref_ is @mention_context.SemanticSearch(_) {
    return open_semantic_selection(dispatch, model)
  }
  guard @mention_context.target(mention.ref_) is Some(target) else {
    return (@cmd.none, model)
  }
  let range = if mention.range is Some(_) {
    mention.range
  } else {
    target.range
  }
  request_open_path(
    dispatch,
    model,
    target.file,
    range,
    annotation?=target.annotation,
    return_to?,
  )
}

///|
/// Hand a Codex composer action the shell does not own to the Codex package.
fn codex_composer_action(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  action : @composer.Action,
) -> (@cmd.Cmd, Model) {
  let channel = model.focused
  let (command, codex) = @codex.update(
    locale=model.locale,
    dispatch.map(next => Codex(channel~, next)),
    @codex.Msg::composer_action(action),
    model.codex,
    channel,
    url => open_external_link(dispatch, url),
  )
  (command, model.with_codex(codex))
}

///|
fn Model::accepts_codex_composer(
  self : Model,
  identity : ComposerActionIdentity,
) -> Bool {
  self.screen is Codex &&
  self.codex.accepts_composer_identity(identity, self.focused)
}

///|
fn update_codex_composer_action(
  dispatch : @cmd.Emit[Msg],
  action : @composer.Action,
  model : Model,
) -> (@cmd.Cmd, Model) {
  match action {
    @composer.DraftSubmitted(..) if model.codex_project_adoption_pending() =>
      // The new project owns this draft as soon as Add is confirmed.
      // Do not start a thread in its old cwd while the registry settles.
      (@cmd.none, model)
    @composer.ModelMenuToggled(identity~)
    | @composer.ReasoningMenuToggled(identity~)
    | @composer.SelectMenuDismissed(identity~)
    | @composer.ModelSelected(identity~, ..)
    | @composer.ReasoningSelected(identity~, ..)
    | @composer.PermissionMenuToggled(identity~)
    | @composer.PermissionMenuDismissed(identity~)
    | @composer.PermissionSelected(identity~, ..)
    | @composer.ReviewChangesOpened(identity~, ..)
    | @composer.MentionOpened(identity~, ..)
    | @composer.FileIndexEnsured(identity~) => {
      guard model.accepts_codex_composer(identity) else {
        return (@cmd.none, model)
      }
      match action {
        @composer.ModelMenuToggled(..) =>
          update_msg(dispatch, ToggleSelectMenu(CodexModelMenu), model)
        @composer.ReasoningMenuToggled(..) =>
          update_msg(dispatch, ToggleSelectMenu(CodexReasoningMenu), model)
        @composer.SelectMenuDismissed(..)
        | @composer.PermissionMenuDismissed(..) =>
          update_msg(dispatch, CloseSelectMenu, model)
        @composer.ModelSelected(value~, draft~, ..) =>
          update_msg(dispatch, ModelPicked(value, draft~), model)
        @composer.ReasoningSelected(value~, ..) =>
          update_msg(dispatch, CodexEffortPicked(value), model)
        @composer.PermissionMenuToggled(..) =>
          if model.codex.can_open_permission_menu() {
            update_msg(dispatch, ToggleSelectMenu(CodexPermissionMenu), model)
          } else {
            (@cmd.none, model)
          }
        @composer.PermissionSelected(..) => {
          // The menu closes with the choice; Codex applies it, or asks to
          // confirm Full access first.
          let (_, closed) = update_msg(dispatch, CloseSelectMenu, model)
          codex_composer_action(dispatch, closed, action)
        }
        @composer.ReviewChangesOpened(selection~, ..) =>
          open_review_context(dispatch, model, selection)
        @composer.MentionOpened(mention~, ..) =>
          open_host_mention(dispatch, model, mention)
        @composer.FileIndexEnsured(..) =>
          update_file_editor(dispatch, @fileeditor.EnsureFileIndex, model)
        _ => (@cmd.none, model)
      }
    }
    _ => codex_composer_action(dispatch, model, action)
  }
}

///|
fn update_composer_action(
  dispatch : @cmd.Emit[Msg],
  action : @composer.Action,
  model : Model,
) -> (@cmd.Cmd, Model) {
  match action {
    @composer.FeedbackSignIn(identity~, draft~, held~) =>
      handle_composer_feedback_sign_in(dispatch, model, identity, draft, held)
    @composer.FeedbackSubmitted(identity~, request~, message~) =>
      model.submit_feedback(dispatch, identity, request, message)
    @composer.CommandResultRecovered(identity~) =>
      recover_command_result(model, identity)
    @composer.CommandResultSubmitted(identity~, id~, text~, choice~) =>
      submit_command_result(dispatch, model, identity, id, text, choice)
    _ if action.identity().owner is @interop.Cloud(..) =>
      update_cloud_composer_action(dispatch, action, model)
    _ => update_host_composer_action(dispatch, action, model)
  }
}

///|
fn handle_composer_feedback_sign_in(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  identity : ComposerActionIdentity,
  draft : String,
  held : String?,
) -> (@cmd.Cmd, Model) {
  guard model.accepts_composer_action(identity) &&
    !model.account_controls.connecting else {
    return (@cmd.none, model)
  }
  if !model.is_desktop {
    let saved : Json = {
      "owner": identity.owner.key(),
      "draft": draft,
      "held": match held {
        Some(command) => Json::string(command)
        None => Json::null()
      },
    }
    guard remember_feedback_login(saved.stringify()) else {
      return model.notify_error(
        dispatch, "Could not save the feedback draft for sign-in.",
      )
    }
  }
  begin_account_login(
    dispatch,
    model,
    rejected_token?=if model.is_desktop && identity.owner is @interop.Host(_) {
      // The local publisher already expired the rejected host credential.
      None
    } else {
      model.account.map(account => account.token)
    },
  )
}

///|
fn update_cloud_composer_action(
  dispatch : @cmd.Emit[Msg],
  action : @composer.Action,
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard model.accepts_composer_action(action.identity()) else {
    return (@cmd.none, model)
  }
  let selected = model.cloud_identity() == Some(action.identity().owner) ||
    model.cloud_draft_identity() == Some(action.identity().owner)
  match action {
    @composer.GitDetailsToggled(..) if selected =>
      update_msg(dispatch, ToggleGitDetails, model)
    @composer.ContextContinueRequested(identity~) => {
      guard selected &&
        model.cloud_display_status() is Some(Finished(ContextYield)) &&
        model.cloud_conversation() is Some({ queue_edit: None, .. }) else {
        return (@cmd.none, model)
      }
      update_cloud(
        dispatch,
        @cloud.Submit(identity.owner, {
          task: shell_text(model.locale, ContinuePrompt),
          mentions: [],
          images: [],
        }),
        model,
      )
    }
    @composer.ShellCommandSubmitted(identity~, command~) =>
      submit_cloud_shell(dispatch, model, identity.owner, command)
    @composer.ShellTerminalRequested(identity~, index~) => {
      guard model.cloud.conversations.get(identity.owner.session())
        is Some(conv) &&
        conv.shell_commands.get(index) is Some(pending) else {
        return (@cmd.none, model)
      }
      update_msg(
        dispatch,
        Terminal(@terminal.RevealCommand(shell=pending.id)),
        model,
      )
    }
    @composer.StopRequested(identity~)
    | @composer.ApprovalAnswered(identity~, ..)
    | @composer.FollowupSubmitted(identity~, ..)
    | @composer.QueuedInputEditRequested(identity~, ..)
    | @composer.QueuedInputSteerRequested(identity~, ..)
    | @composer.QueuedInputDeleteRequested(identity~, ..)
    | @composer.SlashCommand(identity~, ..)
    | @composer.GoalEditStarted(identity~)
    | @composer.GoalCancelled(identity~)
    | @composer.GoalCleared(identity~)
    | @composer.GoalSubmitted(identity~, ..) =>
      update_cloud(
        dispatch,
        @cloud.ControlAction(identity.owner, action),
        model,
      )
    @composer.DraftSubmitted(identity~, draft~) =>
      update_cloud(dispatch, @cloud.Submit(identity.owner, draft), model)
    @composer.DraftAttachmentsSubmitted(identity~, draft~, attachments~) =>
      update_cloud(
        dispatch,
        @cloud.SubmitAttachments(identity.owner, draft, attachments),
        model,
      )
    @composer.MentionOpened(identity~, mention~) => {
      if mention.ref_ is @mention_context.SemanticSearch(_) &&
        model.cloud_identity() == Some(identity.owner) {
        return open_semantic_selection(dispatch, model)
      }
      guard mention.ref_ is (File(..) | Annotation(side=WorkingRevision, ..)) &&
        @mention_context.target(mention.ref_) is Some(target) else {
        return (@cmd.none, model)
      }
      open_cloud_file(
        dispatch,
        model,
        identity.owner,
        target.file,
        match mention.range {
          Some(_) => mention.range
          None => target.range
        },
        annotation?=target.annotation,
      )
    }
    @composer.ReviewContextChanged(identity~, selections~) => {
      guard model.cloud_identity() == Some(identity.owner) &&
        model.file_panel.owner == Some(identity.owner) else {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        {
          ..model,
          file_panel: { ..model.file_panel, review_context: selections, },
        },
      )
    }
    @composer.ReviewChangesOpened(identity~, selection~) => {
      guard model.cloud_identity() == Some(identity.owner) else {
        return (@cmd.none, model)
      }
      open_review_context(dispatch, model, selection)
    }
    @composer.FileIndexEnsured(identity~) => {
      guard model.cloud_identity() == Some(identity.owner) else {
        return (@cmd.none, model)
      }
      update_file_editor(dispatch, @fileeditor.EnsureFileIndex, model)
    }
    // All three options share the draft and server-save lifecycle.
    @composer.ApprovalMenuToggled(identity~)
    | @composer.ModelMenuToggled(identity~)
    | @composer.ReasoningMenuToggled(identity~) => {
      guard model.screen is Chat &&
        selected &&
        model.cloud.can_choose_settings(identity.owner.session()) else {
        return (@cmd.none, model)
      }
      update_msg(
        dispatch,
        ToggleSelectMenu(
          match action {
            @composer.ModelMenuToggled(..) => OpenSeekModelMenu
            @composer.ReasoningMenuToggled(..) => OpenSeekReasoningMenu
            _ => OpenSeekApprovalMenu
          },
        ),
        model,
      )
    }
    @composer.SelectMenuDismissed(..) => {
      guard selected else { return (@cmd.none, model) }
      update_msg(dispatch, CloseSelectMenu, model)
    }
    @composer.ApprovalSelected(identity~, ..)
    | @composer.ModelSelected(identity~, ..)
    | @composer.ReasoningSelected(identity~, ..) => {
      guard selected && identity.owner is @interop.Cloud(account~, session~) else {
        return (@cmd.none, model)
      }
      let edit = match action {
        @composer.ApprovalSelected(mode~, ..) => @cloud.SetApproval(mode.wire())
        @composer.ModelSelected(value~, ..) => {
          guard ModelChoice::parse(value)
            is Some(OpenSeekModel(Deepseek(engine_model))) else {
            return (@cmd.none, model)
          }
          @cloud.SetModel(engine_model)
        }
        @composer.ReasoningSelected(value~, ..) => {
          guard @protocol.Thinking::parse(value) is Some(thinking) else {
            return (@cmd.none, model)
          }
          @cloud.SetThinking(thinking)
        }
        _ => return (@cmd.none, model)
      }
      let (close, closed) = update_msg(dispatch, CloseSelectMenu, model)
      let (save, next) = update_cloud(
        dispatch,
        @cloud.Edit(account~, session~, edit~),
        closed,
      )
      (@cmd.batch([close, save]), next)
    }
    _ => (@cmd.none, model)
  }
}

///|
fn Model::active_host_composer_conversation(
  self : Model,
  identity : ComposerActionIdentity,
) -> Conversation? {
  guard self.screen is Chat &&
    self.conversation_for_composer_action(identity) is Some(conv) &&
    conv.device == self.focused &&
    conv.session_id == self.active_session else {
    return None
  }
  Some(conv)
}

///|
fn update_active_host_composer_action(
  dispatch : @cmd.Emit[Msg],
  action : @composer.Action,
  conv : Conversation,
  model : Model,
) -> (@cmd.Cmd, Model) {
  match action {
    // Continuing after a context yield is an ordinary submission of a
    // prompt the composer wrote, so it takes the same path the Send
    // button does rather than a second way to start a turn.
    @composer.ContextContinueRequested(identity~) =>
      update_host_composer_action(
        dispatch,
        @composer.DraftSubmitted(identity~, draft={
          task: shell_text(model.locale, ContinuePrompt),
          mentions: [],
          images: [],
        }),
        model,
      )
    @composer.ModelMenuToggled(..) =>
      update_msg(dispatch, ToggleSelectMenu(OpenSeekModelMenu), model)
    @composer.ReasoningMenuToggled(..) =>
      update_msg(dispatch, ToggleSelectMenu(OpenSeekReasoningMenu), model)
    @composer.SelectMenuDismissed(..) =>
      update_msg(dispatch, CloseSelectMenu, model)
    @composer.ModelSelected(value~, draft~, ..) =>
      update_msg(dispatch, ModelPicked(value, draft~), model)
    @composer.ReasoningSelected(value~, ..) =>
      update_msg(dispatch, OpenSeekEffortPicked(value), model)
    @composer.ApprovalAnswered(allow~, ..) =>
      update_msg(dispatch, ApprovalAnswered(allow~), model)
    @composer.GitDetailsToggled(..) =>
      update_msg(dispatch, ToggleGitDetails, model)
    @composer.WorktreeModeToggled(..) =>
      update_msg(dispatch, ToggleWorktreeMode, model)
    @composer.ApiSetupRequested(..) =>
      update_msg(
        dispatch,
        if conv.prompt_ready() {
          OpenApiSetup
        } else {
          OpenSettingsAt(Engine)
        },
        model,
      )
    @composer.MoonBit365PrivacySettingsRequested(..) =>
      update_msg(dispatch, OpenSettingsAt(Engine), model)
    @composer.MoonBit365PrivacyDismissed(..) =>
      (
        save_moonbit365_privacy_notice_dismissed(),
        { ..model, moonbit365_privacy_notice: Dismissed, },
      )
    @composer.QueuedInputEditRequested(id~, ..) => {
      // The composer is frozen while a large semantic selection is
      // written for a submitted draft; loading a queued message over
      // that draft would lose it and retarget the send.
      guard conv.run is Open(stage~, ..) &&
        !(stage is Cancelling) &&
        conv.pending_semantic_submission is None &&
        !conv.saving_queue_edit() &&
        conv.queued_inputs.search_by(item => item.id == id) is Some(index) else {
        return (@cmd.none, model)
      }
      let item = conv.queued_inputs[index]
      (
        @cmd.none,
        model.replace_conversation({
          ..conv,
          task: editable_text(item.content),
          images: item.images,
          mentions: [],
          composer_draft_present: true,
          queue_edit: Some(Editing(id~)),
        }),
      )
    }
    @composer.QueuedInputSteerRequested(id~, ..) => {
      guard conv.run is Open(run_id~, stage~) &&
        !(stage is Cancelling) &&
        !conv.saving_queue_edit() else {
        return (@cmd.none, model)
      }
      guard conv.queued_inputs.search_by(item => item.id == id) is Some(index) &&
        !conv.pending_steers.any(input => input.submission_id == id) else {
        return (@cmd.none, model)
      }
      let item = conv.queued_inputs[index]
      let conv = conv.enqueue_steer(
        id,
        Some(run_id),
        item.content,
        editable_text(item.content),
        [],
        FollowupSteer,
        images=item.images,
      )
      (
        queue_openseek(
          locale=model.locale,
          dispatch,
          conv.device,
          conv.session_id,
          @protocol.QueueSteer(id~),
          run_id,
        ),
        model.replace_conversation(conv),
      )
    }
    @composer.QueuedInputDeleteRequested(id~, ..) => {
      guard conv.run is Open(run_id~, stage~) &&
        !(stage is Cancelling) &&
        !conv.saving_queue_edit() else {
        return (@cmd.none, model)
      }
      let editing = conv.queue_edit is Some(edit) && edit.id() == id
      // The edit being prepared for sending still targets this row.
      if editing && conv.pending_semantic_submission is Some(_) {
        return (@cmd.none, model)
      }
      (
        queue_openseek(
          locale=model.locale,
          dispatch,
          conv.device,
          conv.session_id,
          @protocol.QueueWithdraw(id~),
          run_id,
        ),
        if editing {
          model.replace_conversation({
            ..conv,
            task: "",
            images: [],
            mentions: [],
            composer_draft_present: false,
            queue_edit: None,
          })
        } else {
          model
        },
      )
    }
    @composer.WorktreePlacementRetried(..) =>
      update_msg(dispatch, RetryWorktreePlacement, model)
    @composer.MissingWorktreeRebuildRequested(..) =>
      update_msg(dispatch, RepairWorktree, model)
    @composer.MissingWorktreeArchiveRequested(..) =>
      update_msg(dispatch, ArchiveSession(conv.device, conv.session_id), model)
    // A running turn keeps the policy its engine started with; the
    // menu is locked meanwhile, so a late click changes nothing.
    @composer.ApprovalMenuToggled(..) =>
      if conv.is_running() {
        (@cmd.none, model)
      } else {
        update_msg(dispatch, ToggleSelectMenu(OpenSeekApprovalMenu), model)
      }
    @composer.ApprovalSelected(mode=approval, ..) => {
      let (_, closed) = update_msg(dispatch, CloseSelectMenu, model)
      guard !conv.is_running() else { return (@cmd.none, closed) }
      // The next start, compaction, or goal carries the choice, and
      // the host gives the conversation a new engine when it differs.
      (
        save_conversation_approval(
          conversation_storage_key(conv.device, conv.session_id),
          approval,
        ),
        closed.with_approval(conv.device, conv.session_id, approval),
      )
    }
    _ => (@cmd.none, model)
  }
}

///|
fn update_host_composer_action(
  dispatch : @cmd.Emit[Msg],
  action : @composer.Action,
  model : Model,
) -> (@cmd.Cmd, Model) {
  match action {
    @composer.FeedbackSignIn(..)
    | @composer.FeedbackSubmitted(..)
    | @composer.DraftAttachmentsSubmitted(..)
    | @composer.CommandResultSubmitted(..)
    | @composer.CommandResultRecovered(..)
    | @composer.ReviewContextChanged(..)
    | @composer.PermissionMenuToggled(..)
    | @composer.PermissionMenuDismissed(..)
    | @composer.PermissionSelected(..)
    | @composer.CodexRequestToggled(..)
    | @composer.CodexRequestAnswerChanged(..)
    | @composer.CodexQuestionChanged(..)
    | @composer.CodexRequestResponded(..) => (@cmd.none, model)
    @composer.ModelMenuToggled(..)
    | @composer.ReasoningMenuToggled(..)
    | @composer.SelectMenuDismissed(..)
    | @composer.ModelSelected(..)
    | @composer.ReasoningSelected(..)
    | @composer.ApprovalAnswered(..)
    | @composer.GitDetailsToggled(..)
    | @composer.WorktreeModeToggled(..)
    | @composer.ApprovalMenuToggled(..)
    | @composer.ApprovalSelected(..)
    | @composer.ApiSetupRequested(..)
    | @composer.MoonBit365PrivacySettingsRequested(..)
    | @composer.MoonBit365PrivacyDismissed(..)
    | @composer.QueuedInputEditRequested(..)
    | @composer.QueuedInputSteerRequested(..)
    | @composer.QueuedInputDeleteRequested(..)
    | @composer.WorktreePlacementRetried(..)
    | @composer.MissingWorktreeRebuildRequested(..)
    | @composer.MissingWorktreeArchiveRequested(..)
    | @composer.ContextContinueRequested(..) =>
      match model.active_host_composer_conversation(action.identity()) {
        Some(conv) =>
          update_active_host_composer_action(dispatch, action, conv, model)
        None => (@cmd.none, model)
      }
    @composer.DraftSubmitted(identity~, draft~)
    | @composer.FollowupSubmitted(identity~, draft~, ..) => {
      guard model.conversation_for_composer_action(identity) is Some(conv) else {
        return (@cmd.none, model)
      }
      // The root model may already be preparing a large semantic snapshot
      // while the component still holds its previous local draft. Ignore
      // duplicate submit events until that preparation settles.
      if conv.pending_semantic_submission is Some(_) || conv.saving_queue_edit() {
        return (@cmd.none, model)
      }
      let submit = match action {
        @composer.FollowupSubmitted(choice~, ..) => SendFollowup(choice)
        _ =>
          if model.focused == conv.device &&
            model.active_session == conv.session_id {
            Send
          } else {
            SendInBackground
          }
      }
      let staged = model.replace_conversation({
        ..conv,
        task: draft.task,
        images: draft.images,
        mentions: draft.mentions,
        composer_draft_present: true,
      })
      staged.with_targeted_conversation(conv, target => {
        update_send(dispatch, submit, target)
      })
    }
    @composer.DraftPresenceChanged(identity~, present~, cleared_source~) => {
      guard model.conversation_for_composer_action(identity) is Some(conv) else {
        return (@cmd.none, model)
      }
      let task = if !present &&
        cleared_source is Some(source) &&
        conv.task == source.task {
        ""
      } else {
        conv.task
      }
      let mentions = if !present &&
        cleared_source is Some(source) &&
        conv.mentions == source.mentions {
        []
      } else {
        conv.mentions
      }
      (
        @cmd.none,
        model.replace_conversation({
          ..conv,
          task,
          mentions,
          images: if !present &&
            cleared_source is Some(source) &&
            conv.images == source.images {
            []
          } else {
            conv.images
          },
          composer_draft_present: present,
        }),
      )
    }
    @composer.ReviewChangesRemoved(identity~, selections~) => {
      guard model.conversation_for_composer_action(identity) is Some(conv) else {
        return (@cmd.none, model)
      }
      let mut draft : @composer.Draft = {
        task: conv.task,
        mentions: conv.mentions,
        images: conv.images,
      }
      for selection in selections {
        draft = draft.with_review_changes(selection, adding=false)
      }
      (
        @cmd.none,
        model.replace_conversation({ ..conv, mentions: draft.mentions, }),
      )
    }
    @composer.ReviewChangesOpened(identity~, selection~) => {
      guard model.conversation_for_composer_action(identity) is Some(_) else {
        return (@cmd.none, model)
      }
      open_review_context(dispatch, model, selection)
    }
    @composer.RootMentionRemoved(identity~, mention~) => {
      guard model.conversation_for_composer_action(identity) is Some(conv) else {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        model.replace_conversation({
          ..conv,
          mentions: conv.mentions.filter(existing => {
            existing.ref_ != mention.ref_
          }),
        }),
      )
    }
    @composer.ShellCommandSubmitted(identity~, command~) => {
      guard model.conversation_for_composer_action(identity) is Some(conv) else {
        return (@cmd.none, model)
      }
      submit_shell_command(dispatch, model, conv, command)
    }
    @composer.ShellTerminalRequested(identity~, index~) => {
      guard model.conversation_for_composer_action(identity) is Some(conv) &&
        conv.shell_commands.get(index) is Some(pending) else {
        return (@cmd.none, model)
      }
      update_msg(
        dispatch,
        Terminal(@terminal.RevealCommand(shell=pending.id)),
        model,
      )
    }
    @composer.SlashCommand(identity~, command~) => {
      guard model.conversation_for_composer_action(identity) is Some(conv) else {
        return (@cmd.none, model)
      }
      model.with_targeted_conversation(conv, target => {
        run_slash_command(dispatch, target, command)
      })
    }
    @composer.MentionOpened(identity~, mention~) => {
      guard model.conversation_for_composer_action(identity) is Some(conv) else {
        return (@cmd.none, model)
      }
      let return_to = model.active_checkout().map(active => active.owner)
      model.with_targeted_conversation(conv, target => {
        open_host_mention(dispatch, target, mention, return_to?)
      })
    }
    @composer.GoalCancelled(identity~) => {
      guard model.conversation_for_composer_action(identity) is Some(conv) else {
        return (@cmd.none, model)
      }
      apply_engine_action(dispatch, model, conv, @engine_session.CloseGoal)
    }
    @composer.GoalEditStarted(identity~) => {
      guard model.conversation_for_composer_action(identity) is Some(conv) else {
        return (@cmd.none, model)
      }
      model.with_targeted_conversation(conv, target => {
        update_msg(dispatch, OpenGoalEditor, target)
      })
    }
    @composer.GoalCleared(identity~) => {
      guard model.conversation_for_composer_action(identity) is Some(conv) else {
        return (@cmd.none, model)
      }
      model.with_targeted_conversation(conv, target => {
        update_msg(dispatch, ClearGoal, target)
      })
    }
    @composer.GoalSubmitted(identity~, draft~, prompt_present~) => {
      guard model.conversation_for_composer_action(identity) is Some(conv) &&
        conv.controls.edit is Some(_) else {
        return (@cmd.none, model)
      }
      let staged = model.replace_conversation({
        ..conv,
        controls: { ..conv.controls, edit: Some({ draft, }), },
        composer_draft_present: prompt_present,
      })
      staged.with_targeted_conversation(conv, target => {
        update_msg(dispatch, SubmitGoal, target)
      })
    }
    @composer.FileIndexEnsured(identity~) => {
      guard model.conversation_for_composer_action(identity) is Some(conv) else {
        return (@cmd.none, model)
      }
      model.with_targeted_conversation(conv, target => {
        update_file_editor(dispatch, @fileeditor.EnsureFileIndex, target)
      })
    }
    @composer.StopRequested(identity~) => {
      guard model.conversation_for_composer_action(identity) is Some(conv) else {
        return (@cmd.none, model)
      }
      model.with_targeted_conversation(conv, target => {
        update_msg(dispatch, Stop, target)
      })
    }
  }
}

///|
fn update_send(
  dispatch : @cmd.Emit[Msg],
  msg : Msg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  // Re-pinning is for the reader of this conversation's transcript.
  let scroll = if msg is SendInBackground {
    @cmd.none
  } else {
    @transcript_component.scroll_to_latest()
  }
  let followup = match msg {
    SendFollowup(choice) => Some(choice)
    _ => None
  }
  let followup_behavior = match msg {
    SendFollowup(@composer.SteerNow) => FollowupSteer
    SendFollowup(@composer.QueueNext) => FollowupQueue
    _ => model.followup_behavior()
  }
  guard model.active_conversation() is Some(conv) else {
    return (@cmd.none, model)
  }
  if conv.is_archived_read_only() || model.scheduled_session_read_only(conv) {
    return (@cmd.none, model)
  }
  // A large selection is not allowed to degrade to a prompt marker while
  // its immutable JSONL snapshot is still being written.
  if conv.pending_semantic_submission is Some(_) || conv.saving_queue_edit() {
    return (@cmd.none, model)
  }
  let checkout = model.conversation_placement(conv)
  // The outgoing prompt is the typed text with the chips folded in as the
  // `<user_mentions>` envelope. The envelope is itself valid prompt
  // content, so an explicitly attached chip can be sent without text.
  let task = @composer.Draft::{
      images: conv.images,
      task: conv.task,
      mentions: conv.mentions,
    }
    .prompt()
    .trim()
    .to_owned()
  // A failed artifact follow-up can be retried from its button. Only
  // composer submissions have a draft to restore after a refusal.
  let (draft, draft_mentions) = if msg is SendArtifactFollowup {
    ("", [])
  } else {
    (conv.task, conv.mentions)
  }
  let sendable = conv.prompt_ready() &&
    conv.draft_sendable() &&
    model.bridge_state() is Connected &&
    model.api_ready() &&
    checkout is Some(placement) &&
    !(placement is @interop.MissingWorktree(..))
  guard sendable else { return (@cmd.none, model) }
  let large_reference = conv.mentions
    .iter()
    .filter_map(mention => {
      if mention.ref_ is @mention_context.SemanticSearch(reference) &&
        !reference.is_inlineable() {
        Some(reference)
      } else {
        None
      }
    })
    .nth(0)
  if large_reference is Some(reference) {
    return start_semantic_materialization(
      dispatch, model, conv, reference, followup,
    )
  }
  if conv.is_running() {
    return send_running_followup(
      dispatch, model, conv, task, draft, draft_mentions, followup_behavior, scroll,
    )
  }
  if !(conv.controls.compaction is NotCompacting) {
    // A prompt submitted mid-compaction would sit in the serve engine's
    // queue behind it, where Stop (which cancels only the compaction)
    // cannot reach it — the user's cancel would not stop the submitted
    // work. A queued or just-requested compaction is the same gap one
    // step earlier: the command is on its way and compaction_started has
    // not yet arrived. The draft stays in the composer until the
    // compaction settles.
    return (@cmd.none, model)
  }
  start_new_turn(dispatch, model, conv, task, draft, draft_mentions, scroll)
}

///|
fn start_semantic_materialization(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  conv : Conversation,
  reference : @mention_context.SemanticSearchReference,
  followup : @composer.FollowupChoice?,
) -> (@cmd.Cmd, Model) {
  let (model, submission_id) = model.allocate_submission_id()
  // The composer freezes on `pending_semantic_submission` so repeated
  // clicks are ignored while the Host writes the immutable snapshot.
  let pending_semantic_submission : PendingSemanticSubmission = {
    submission_id,
    reference,
    task: conv.task,
    mentions: conv.mentions.copy(),
    followup,
  }
  (
    pending_semantic_submission.materialize(dispatch, {
      channel: conv.device,
      session: conv.session_id,
    }),
    model.replace_conversation({
      ..conv,
      pending_semantic_submission: Some(pending_semantic_submission),
    }),
  )
}

///|
/// Submitting while this conversation's turn runs steers or queues it at the
/// next step boundary. A cancelling turn cannot accept follow-ups because they
/// could outlive the dying turn in the engine's queue and contaminate a later
/// prompt, so the text stays in the composer.
fn send_running_followup(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  conv : Conversation,
  task : String,
  draft : String,
  draft_mentions : Array[Mention],
  followup_behavior : FollowupBehavior,
  scroll : @cmd.Cmd,
) -> (@cmd.Cmd, Model) {
  guard conv.run is Open(run_id~, stage~) && !(stage is Cancelling) else {
    return (@cmd.none, model)
  }
  if conv.queue_edit is Some(Editing(id~)) {
    return (
      queue_openseek(
        locale=model.locale,
        dispatch,
        model.focused,
        conv.session_id,
        @protocol.QueueEdit(
          id~,
          text=task,
          images=conv.images.map(image => image.url),
        ),
        run_id,
      ),
      // Freeze this edit until the RPC settles. Both UI and update
      // guards reject repeated saves without replacing its draft.
      model.replace_conversation({
        ..conv,
        queue_edit: Some(Saving(id~, run_id~, mentions=conv.mentions.copy())),
      }),
    )
  }
  let (model, submission_id) = model.allocate_submission_id()
  let conv = conv.enqueue_steer(
    submission_id,
    Some(run_id),
    task,
    draft,
    draft_mentions,
    followup_behavior,
    images=conv.images,
  )
  let command = if followup_behavior is FollowupQueue {
    queue_openseek(
      locale=model.locale,
      dispatch,
      model.focused,
      conv.session_id,
      @protocol.QueueAdd(
        id=submission_id,
        text=task,
        images=conv.images.map(image => image.url),
      ),
      run_id,
    )
  } else {
    steer_openseek(
      dispatch,
      model.focused,
      conv.session_id,
      submission_id,
      task,
      run_id,
      images=conv.images.map(image => image.url),
    )
  }
  (
    @cmd.batch([command, scroll]),
    model.replace_conversation({
      ..conv,
      task: "",
      images: [],
      mentions: [],
      composer_draft_present: false,
    }),
  )
}

///|
fn start_new_turn(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  conv : Conversation,
  task : String,
  draft : String,
  draft_mentions : Array[Mention],
  scroll : @cmd.Cmd,
) -> (@cmd.Cmd, Model) {
  let (model, submission_id) = model.allocate_submission_id()
  // The worktree launch mode acts until a create has bound the
  // conversation; the eligibility must survive a rejected setup
  // attempt (see `wants_fresh_worktree`). Read before the pending
  // prompt below mutates the conversation.
  let fresh_worktree = conv.wants_fresh_worktree()
  let conv = {
    ..conv,
    pending_prompt: Some({
      submission_id,
      draft,
      mentions: draft_mentions.copy(),
      images: conv.images,
    }),
  }
  let next = {
    ..conv,
    task: "",
    images: [],
    mentions: [],
    composer_draft_present: false,
    run: Starting(submission_id~),
    // A turn starts from nothing observed. That includes the terminal
    // floor: the store may have advanced through an external CLI while
    // this page was idle, so only the real Started seam's causal
    // snapshot may establish this run's predecessor terminal.
    turn: RunState::for_run(conv.durable_frontier()),
    // The submit is the moment this run began as far as the user is
    // concerned: the wait they are watching starts here, not at the
    // host's `started`.
    run_started_ms: Some(@interop.now_ms()),
    // The session records what this turn runs on; a later pick in a
    // new chat must not move it.
    reasoning: Some(model.conversation_reasoning(conv)),
  }
  // The worktree launch mode's first submit creates the environment
  // (the host names it, binds this conversation) and starts inside
  // it, as one command; every other submit is a plain start — a
  // bound session's cwd comes from the host's registry.
  let payload = start_payload(
    task,
    conv.engine_model,
    model.conversation_reasoning(conv),
    model.max_steps,
    conv.session_id,
    submission_id,
    workspace=conv.project(),
    approval=model.approval_for(conv.device, conv.session_id),
    system_prompt?=conv.system_prompt,
    images=conv.images.map(image => image.url),
  )
  let start_cmd = if fresh_worktree && conv.workspace is Project(root=workspace) {
    start_in_new_worktree(
      locale=model.locale,
      dispatch,
      model.focused,
      payload,
      workspace,
    )
  } else {
    start_openseek(dispatch, model.focused, payload, workspace=conv.project())
  }
  // Re-pin now, before the durable User item arrives, so the early
  // streamed work is visible even if the reader had scrolled up.
  (@cmd.batch([start_cmd, scroll]), model.replace_conversation(next))
}

///|
fn finish_semantic_materialization(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  owner : @interop.ConversationKey,
  submission_id : String,
  artifact : @mention_context.SemanticSearchArtifact,
) -> (@cmd.Cmd, Model) {
  guard model.find_conversation(owner.channel, owner.session) is Some(conv) &&
    conv.pending_semantic_submission is Some(pending) &&
    pending.submission_id == submission_id else {
    return (@cmd.none, model)
  }
  // The composer was frozen while the file was written, so the only
  // thing that can differ from the captured snapshot is the Search
  // explorer selection. Whatever changed becomes the next draft, beside
  // the newly submitted turn.
  let next_mentions = conv.mentions.filter(mention => {
    !pending.mentions.any(existing => existing.ref_ == mention.ref_)
  })
  // The captured draft is the value the user submitted. Replace only the
  // matching semantic mention in that snapshot; other mentions are kept
  // in their original order and later UI edits cannot change this send.
  let mentions = pending.mentions.map(mention => {
    if mention.ref_ is @mention_context.SemanticSearch(current) &&
      current == pending.reference {
      { ..mention, ref_: @mention_context.SemanticSearchArtifact(artifact), }
    } else {
      mention
    }
  })
  let staged = model.replace_conversation({
    ..conv,
    task: pending.task,
    mentions,
    composer_draft_present: true,
    pending_semantic_submission: None,
  })
  let submit = pending.followup
    .map(choice => SendFollowup(choice))
    .unwrap_or(Send)
  staged.with_targeted_conversation(conv, target => {
    let (command, submitted) = update_send(dispatch, submit, target)
    let submitted = if !next_mentions.is_empty() &&
      submitted.find_conversation(owner.channel, owner.session)
      is Some(sent_conv) {
      submitted.replace_conversation({
        ..sent_conv,
        mentions: next_mentions,
        composer_draft_present: true,
      })
    } else {
      submitted
    }
    (command, submitted)
  })
}

///|
fn fail_semantic_materialization(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  owner : @interop.ConversationKey,
  submission_id : String,
  message : String,
) -> (@cmd.Cmd, Model) {
  guard model.find_conversation(owner.channel, owner.session) is Some(conv) &&
    conv.pending_semantic_submission is Some(pending) &&
    pending.submission_id == submission_id else {
    return (@cmd.none, model)
  }
  // Failure ends this send attempt. The composer already shows the
  // user's latest selection; only the frozen snapshot is dropped.
  let (toast, model) = model.notify_error(
    dispatch,
    "Could not prepare semantic-search selection: \{message}",
  )
  (
    toast,
    model.replace_conversation({ ..conv, pending_semantic_submission: None, }),
  )
}
