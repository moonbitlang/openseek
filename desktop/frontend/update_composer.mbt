///|
fn Conversation::with_draft_mentions(
  self : Conversation,
  edit : (@composer.Draft) -> @composer.Draft,
) -> Conversation {
  let draft : @composer.Draft = {
    task: self.task,
    mentions: self.mentions,
    images: self.images,
  }
  { ..self, mentions: edit(draft).mentions, }
}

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
  let (command, updated) = action({
    ..self,
    focused: conv.device,
    active_session: conv.session_id,
  })
  (
    command,
    { ..updated, focused: self.focused, active_session: self.active_session, },
  )
}

///|
/// Open a composer mention chip on a Host conversation, routing semantic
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
  request_open_workspace_path(
    dispatch,
    model,
    target.file,
    range,
    annotation?=target.annotation,
    return_to?,
  )
}

///|
fn toggle_git_details(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  let opening = !model.git_details_open
  let model = { ..model, git_details_open: opening, }
  guard opening else { return (@cmd.none, model) }
  // Opening it is a request for current information, and everything it shows
  // goes stale on its own: CI finishes minutes after the run that started it,
  // and the working tree keeps moving. Re-probing branch + PR keeps it fresh.
  guard model.active_conversation() is Some(conv) else {
    return (@cmd.none, model)
  }
  probe_branch(
    dispatch,
    model,
    conv.device,
    conv.session_id,
    model.conversation_root(conv),
  )
}

///|
fn update_composer_action(
  dispatch : @cmd.Emit[Msg],
  action : @composer.Action,
  model : Model,
) -> (@cmd.Cmd, Model) {
  match action {
    @composer.DraftSubmitted(..)
    | @composer.DraftAttachmentsSubmitted(..)
    | @composer.ShellCommandSubmitted(..)
    | @composer.SlashCommand(..)
    | @composer.GoalSubmitted(..) if model.pending_project_adoption is Some(_) =>
      (@cmd.none, model)
    @composer.PreviewAttachment(identity~, path~, source~) => {
      guard model.screen is Chat &&
        model.dock_owner() == identity.owner &&
        model.accepts_composer_action(identity) else {
        return (@cmd.none, model)
      }
      guard source is Some(attachment) else {
        return update_msg(dispatch, Dock(TabClosed(File(path~))), model)
      }
      let model = model.begin_editor_navigation()
      show_editor_resource(
        dispatch,
        model,
        path,
        None,
        attachment~,
        file_link_generation=model.file_panel.file_link_generation,
      )
    }
    @composer.FeedbackSignIn(identity~, draft~, held~) =>
      handle_composer_feedback_sign_in(dispatch, model, identity, draft, held)
    @composer.FeedbackSubmitted(identity~, request~, message~) =>
      model.submit_feedback(dispatch, identity, request, message)
    @composer.CommandResultRecovered(identity~) =>
      recover_command_result(model, identity)
    @composer.CommandResultSubmitted(identity~, id~, text~, choice~) =>
      submit_command_result(dispatch, model, identity, id, text, choice)
    @composer.ShellCommandUnavailable(identity~) =>
      if model.accepts_composer_action(identity) {
        model.notify(dispatch, ShellUnsupported)
      } else {
        (@cmd.none, model)
      }
    @composer.ShellCommandSubmitted(identity~, ..) if !model.supports_terminal() =>
      if model.accepts_composer_action(identity) {
        model.notify(dispatch, ShellUnsupported)
      } else {
        (@cmd.none, model)
      }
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
/// The first send can move a local draft to the newly acquired account.
fn submit_cloud_draft(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  owner : @interop.ConversationIdentity,
  action : @composer.Action,
) -> (@cmd.Cmd, Model) {
  let msg = match action {
    @composer.DraftSubmitted(draft~, ..) => @cloud.Submit(owner, draft)
    @composer.DraftAttachmentsSubmitted(draft~, attachments~, ..) =>
      @cloud.SubmitAttachments(owner, draft, attachments)
    _ => return (@cmd.none, model)
  }
  let (command, next) = update_cloud(dispatch, msg, model)
  if model.cloud_identity() == Some(owner) ||
    model.cloud_draft_identity() == Some(owner) {
    (@cmd.batch([command, @transcript_component.scroll_to_latest()]), next)
  } else {
    (command, next)
  }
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
    @composer.ContextContinueRequested(identity~) => {
      guard selected &&
        model.cloud_context_yielded() &&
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
    @composer.ShellCommandUnavailable(..) => (@cmd.none, model)
    @composer.ShellTerminalRequested(identity~, id~) => {
      guard model.screen is Chat &&
        selected &&
        model.cloud.conversations.get(identity.owner.session()) is Some(conv) &&
        conv.shell_commands.any(pending => pending.id == id) else {
        return (@cmd.none, model)
      }
      (
        dispatch(TerminalCommand(@terminal.Command::reveal_command(shell=id))),
        model.open_terminal_panel(),
      )
    }
    @composer.GoalEditStarted(identity~) | @composer.GoalCleared(identity~) => {
      if model.cloud.conversations.get(identity.owner.session())
        is Some(conversation) &&
        model.cloud_composer_starting(identity.owner, conversation) {
        return (@cmd.none, model)
      }
      update_cloud(
        dispatch,
        @cloud.ControlAction(identity.owner, action),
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
    | @composer.GoalCancelled(identity~)
    | @composer.GoalSubmitted(identity~, ..) =>
      update_cloud(
        dispatch,
        @cloud.ControlAction(identity.owner, action),
        model,
      )
    @composer.DraftSubmitted(identity~, ..)
    | @composer.DraftAttachmentsSubmitted(identity~, ..) =>
      if model.account is None {
        start_guest(dispatch, model, action)
      } else {
        submit_cloud_draft(dispatch, model, identity.owner, action)
      }
    @composer.MentionOpened(identity~, mention~) => {
      if mention.ref_ is @mention_context.SemanticSearch(_) &&
        model.cloud_identity() == Some(identity.owner) {
        return open_semantic_selection(dispatch, model)
      }
      guard mention.ref_ is (File(..) | Annotation(side=WorkingRevision, ..)) &&
        @mention_context.target(mention.ref_) is Some(target) else {
        return (@cmd.none, model)
      }
      open_cloud_workspace_file(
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
        model.cloud_draft_identity() != Some(identity.owner) &&
        model.cloud.can_choose_settings(identity.owner.session()) else {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        model.toggle_select_menu(
          match action {
            @composer.ModelMenuToggled(..) => OpenSeekModelMenu
            @composer.ReasoningMenuToggled(..) => OpenSeekReasoningMenu
            _ => OpenSeekApprovalMenu
          },
        ),
      )
    }
    @composer.SelectMenuDismissed(..) => {
      guard selected else { return (@cmd.none, model) }
      (@cmd.none, { ..model, select_menu: None, })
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
          let cloud_model = match model.cloud.creation {
            Some(creation) if creation.id == session => creation.model
            _ =>
              match
                model.cloud.sessions
                .iter()
                .find_first(item => item.id == session) {
                Some(item) => item.model
                None => return (@cmd.none, model)
              }
          }
          guard @deepseek.Deepseek(cloud_model)
            .supported_thinking_levels()
            .contains(thinking) else {
            return (@cmd.none, model)
          }
          @cloud.SetThinking(thinking)
        }
        _ => return (@cmd.none, model)
      }
      update_cloud(dispatch, @cloud.Edit(account~, session~, edit~), {
        ..model,
        select_menu: None,
      })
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
  guard model.conversation_for_composer_action(action.identity()) is Some(conv) else {
    return (@cmd.none, model)
  }
  let is_active = model.screen is Chat &&
    !model.cloud_selected() &&
    conv.device == model.focused &&
    conv.session_id == model.active_session
  match action {
    // Continuing after a context yield is an ordinary submission of a prompt
    // the composer wrote, taking the same path as the Send button.
    @composer.ContextContinueRequested(identity~) if is_active =>
      update_host_composer_action(
        dispatch,
        @composer.DraftSubmitted(identity~, draft={
          task: shell_text(model.locale, ContinuePrompt),
          mentions: [],
          images: [],
        }),
        model,
      )
    @composer.ModelMenuToggled(..) if is_active =>
      (@cmd.none, model.toggle_select_menu(OpenSeekModelMenu))
    @composer.ReasoningMenuToggled(..) if is_active =>
      (@cmd.none, model.toggle_select_menu(OpenSeekReasoningMenu))
    @composer.SelectMenuDismissed(..) if is_active =>
      (@cmd.none, { ..model, select_menu: None, })
    @composer.ModelSelected(value~, ..) if is_active =>
      update_msg(dispatch, ModelPicked(value), model)
    @composer.ReasoningSelected(value~, ..) if is_active => {
      if model.provider_for(conv.device) is OpenAIOAuth {
        let effort = value.trim().to_lower().to_owned()
        guard model.openai_oauth_model_for(conv.device, conv.engine_model)
          is Some(entry) &&
          entry.supported_reasoning_levels.contains(effort) else {
          return (@cmd.none, model)
        }
        if !model.conversation_is_new_chat(conv) {
          return (
            @cmd.none,
            {
              ..model.replace_conversation({
                ..conv,
                reasoning_effort: Some(effort),
              }),
              select_menu: None,
            },
          )
        }
        return (
          save_openai_oauth_reasoning(effort),
          { ..model, openai_oauth_reasoning: Some(effort), select_menu: None, },
        )
      }
      guard @protocol.Thinking::parse(value) is Some(reasoning) &&
        conv.engine_model.supported_thinking_levels().contains(reasoning) else {
        return (@cmd.none, model)
      }
      // Like the model pick: a new chat's choice is the page preference new
      // chats start from; a started conversation keeps it to itself.
      if !model.conversation_is_new_chat(conv) {
        (
          @cmd.none,
          {
            ..model.replace_conversation({ ..conv, reasoning: Some(reasoning), }),
            select_menu: None,
          },
        )
      } else if conv.engine_model is Glm(_) {
        (
          reasoning.save_for_glm(),
          { ..model, glm_reasoning: reasoning, select_menu: None, },
        )
      } else {
        (
          reasoning.save(),
          { ..model, openseek_reasoning: reasoning, select_menu: None, },
        )
      }
    }
    @composer.ApprovalAnswered(id~, allow~, ..) if is_active => {
      guard conv.pending_approval is Some(pending) &&
        pending.id == id &&
        !pending.answered else {
        return (@cmd.none, model)
      }
      (
        approve_openseek(
          locale=model.locale,
          dispatch,
          conv.device,
          conv.session_id,
          pending.id,
          pending.run_id,
          allow~,
        ),
        model.replace_conversation({
          ..conv,
          pending_approval: Some({ ..pending, answered: true, }),
        }),
      )
    }
    @composer.GitDetailsToggled(..) if is_active =>
      toggle_git_details(dispatch, model)
    @composer.WorktreeModeToggled(..) if is_active =>
      // One predicate with the chip that offers this (`can_choose_launch_mode`).
      // Decides only THIS conversation; workspace default lives in settings.
      if model.can_choose_launch_mode(conv) {
        (
          @cmd.none,
          model.replace_conversation({
            ..conv,
            worktree: conv.worktree.toggled(),
          }),
        )
      } else {
        (@cmd.none, model)
      }
    @composer.ConversationDirectoryRequested(recreate~, ..) =>
      handle_conversation_directory_request(
        dispatch,
        model,
        conv,
        recreate~,
        is_active~,
      )
    @composer.WorktreePlacementRetried(..) if is_active => {
      guard model.conversation_placement(conv) is None &&
        conv.project() is Some(project) &&
        model.device_state(conv.device) is Some(dev) else {
        return (@cmd.none, model)
      }
      if dev.has_workspace(project) {
        let request_generation = dev.worktrees_request_generation + 1
        (
          fetch_worktrees(
            dispatch,
            conv.device,
            project,
            dev.connection_generation,
            request_generation,
          ),
          model.replace_device({
            ..dev,
            worktrees_request_generation: request_generation,
          }),
        )
      } else if dev.bridge is Connected && dev.project_catalog is Some(Err(_)) {
        let request_generation = dev.projects_request_generation + 1
        (
          fetch_projects(
            dispatch,
            conv.device,
            dev.connection_generation,
            request_generation,
          ),
          model.replace_device({
            ..dev,
            projects_request_generation: request_generation,
            project_catalog: None,
          }),
        )
      } else {
        (@cmd.none, model)
      }
    }
    @composer.MissingWorktreeRebuildRequested(..) if is_active => {
      guard model.conversation_placement(conv)
        is Some(@interop.MissingWorktree(..)) &&
        conv.checkout is { store: workspace, location: Known(Worktree(_, _)), } else {
        return (@cmd.none, model)
      }
      (
        repair_worktree_cmd(
          locale=model.locale,
          dispatch,
          conv.device,
          workspace.path,
          conv.session_id,
        ),
        model,
      )
    }
    @composer.MissingWorktreeArchiveRequested(..) if is_active =>
      update_msg(dispatch, ArchiveSession(conv.device, conv.session_id), model)
    @composer.ApiSetupRequested(..) if is_active =>
      if conv.prompt_ready() {
        (@cmd.none, { ..model, api_setup: Open, })
      } else {
        update_msg(dispatch, OpenSettingsAt(Engine), model)
      }
    @composer.MoonBit365PrivacySettingsRequested(..) if is_active =>
      update_msg(dispatch, OpenSettingsAt(Engine), model)
    @composer.MoonBit365PrivacyDismissed(..) if is_active =>
      (
        save_moonbit365_privacy_notice_dismissed(),
        { ..model, moonbit365_privacy_notice: Dismissed, },
      )
    // A running turn keeps the policy its engine started with; the menu is
    // locked meanwhile, so a late click changes nothing.
    @composer.ApprovalMenuToggled(..) if is_active =>
      if conv.is_running() {
        (@cmd.none, model)
      } else {
        (@cmd.none, model.toggle_select_menu(OpenSeekApprovalMenu))
      }
    @composer.ApprovalSelected(mode=approval, ..) if is_active => {
      let closed = { ..model, select_menu: None, }
      guard !conv.is_running() else { return (@cmd.none, closed) }
      // The next start, compaction, or goal carries the choice, and the host
      // gives the conversation a new engine when it differs.
      (
        save_conversation_approval(
          conversation_storage_key(conv.device, conv.session_id),
          approval,
        ),
        closed.with_approval(conv.device, conv.session_id, approval),
      )
    }
    @composer.QueuedInputEditRequested(id~, ..) if is_active => {
      // The composer is frozen while a large semantic selection is written;
      // loading a queued message over that draft would retarget the send.
      guard conv.run is Open(stage~, ..) &&
        !(stage is Cancelling) &&
        conv.pending_semantic_submission is None &&
        !conv.saving_queue_edit() &&
        conv.queued_inputs.search_by(item => item.id == id) is Some(index) else {
        return (@cmd.none, model)
      }
      let item = conv.queued_inputs[index]
      let (queued_pdf_edits, clean_content) = @mention_context.split_pdf_manual_edits(
        item.content,
      )
      let (task, mentions) : (String, Array[@composer.Mention]) = match
        @mention_context.parse(clean_content) {
        Some(parsed) =>
          (parsed.task, parsed.mentions.map(ref_ => { ref_, range: None, }))
        None => (editable_text(clean_content), [])
      }
      (
        @cmd.none,
        model.replace_conversation({
          ..conv,
          task,
          images: item.images,
          mentions,
          pdf_manual_edits: @mention_context.compose_pdf_manual_edits(
            queued_pdf_edits,
            conv.pdf_manual_edits,
          ),
          composer_draft_present: true,
          queue_edit: Some(Editing(id~)),
        }),
      )
    }
    @composer.QueuedInputSteerRequested(id~, ..) if is_active => {
      guard conv.run is Open(run_id~, stage~) &&
        !(stage is Cancelling) &&
        !conv.saving_queue_edit() &&
        conv.queued_inputs.search_by(item => item.id == id) is Some(index) &&
        !conv.pending_steers.any(input => input.submission_id == id) else {
        return (@cmd.none, model)
      }
      let item = conv.queued_inputs[index]
      let (raw_task, mentions) : (String, Array[@composer.Mention]) = match
        @mention_context.parse(item.content) {
        Some(parsed) =>
          (parsed.task, parsed.mentions.map(ref_ => { ref_, range: None, }))
        None => (editable_text(item.content), [])
      }
      let conv = conv.enqueue_steer(
        id,
        Some(run_id),
        item.content,
        raw_task,
        mentions,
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
    @composer.QueuedInputDeleteRequested(id~, ..) if is_active => {
      guard conv.run is Open(run_id~, stage~) &&
        !(stage is Cancelling) &&
        !conv.saving_queue_edit() else {
        return (@cmd.none, model)
      }
      let editing = conv.queue_edit is Some(edit) && edit.id() == id
      if editing && conv.pending_semantic_submission is Some(_) {
        return (@cmd.none, model)
      }
      let recovered_pdf_edits = if !editing &&
        conv.queued_inputs.search_by(item => item.id == id) is Some(index) {
        @mention_context.split_pdf_manual_edits(
          conv.queued_inputs[index].content,
        ).0
      } else {
        []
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
        } else if !recovered_pdf_edits.is_empty() {
          model.replace_conversation({
            ..conv,
            pdf_manual_edits: @mention_context.compose_pdf_manual_edits(
              recovered_pdf_edits,
              conv.pdf_manual_edits,
            ),
          })
        } else {
          model
        },
      )
    }
    @composer.DraftSubmitted(draft~, ..)
    | @composer.FollowupSubmitted(draft~, ..) => {
      // Ignore duplicate submits while a large semantic snapshot or queue edit
      // is already in flight.
      if conv.pending_semantic_submission is Some(_) || conv.saving_queue_edit() {
        return (@cmd.none, model)
      }
      let (followup, scroll) = match action {
        @composer.FollowupSubmitted(choice~, ..) => (Some(choice), true)
        _ =>
          (
            None,
            model.focused == conv.device &&
            model.active_session == conv.session_id,
          )
      }
      let staged = model.replace_conversation({
        ..conv,
        task: draft.task,
        images: draft.images,
        mentions: draft.mentions,
        composer_draft_present: true,
      })
      staged.with_targeted_conversation(conv, target => {
        send_active_conversation(dispatch, target, followup?, scroll~)
      })
    }
    @composer.DraftPresenceChanged(present~, cleared_source~, ..) =>
      (
        @cmd.none,
        model.replace_conversation({
          ..conv,
          task: if !present &&
            cleared_source is Some(source) &&
            conv.task == source.task {
            ""
          } else {
            conv.task
          },
          mentions: if !present &&
            cleared_source is Some(source) &&
            conv.mentions == source.mentions {
            []
          } else {
            conv.mentions
          },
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
    @composer.ReviewChangesRemoved(selections~, ..) =>
      (
        @cmd.none,
        model.replace_conversation(
          conv.with_draft_mentions(draft => {
            let mut next = draft
            for selection in selections {
              next = next.with_review_changes(selection, adding=false)
            }
            next
          }),
        ),
      )
    @composer.ReviewChangesOpened(selection~, ..) =>
      open_review_context(dispatch, model, selection)
    @composer.RootMentionRemoved(mention~, ..) =>
      (
        @cmd.none,
        model.replace_conversation({
          ..conv,
          mentions: conv.mentions.filter(existing => {
            existing.ref_ != mention.ref_
          }),
        }),
      )
    @composer.ShellCommandSubmitted(command~, ..) =>
      submit_shell_command(dispatch, model, conv, command)
    @composer.ShellCommandUnavailable(..) => (@cmd.none, model)
    @composer.ShellTerminalRequested(id~, ..) => {
      guard is_active &&
        model.selected_conversation_loaded() &&
        conv.shell_commands.any(pending => pending.id == id) else {
        return (@cmd.none, model)
      }
      (
        dispatch(TerminalCommand(@terminal.Command::reveal_command(shell=id))),
        model.open_terminal_panel(),
      )
    }
    @composer.SlashCommand(command~, ..) =>
      model.with_targeted_conversation(conv, target => {
        run_slash_command(dispatch, target, command)
      })
    @composer.MentionOpened(mention~, ..) => {
      let return_to = model.active_checkout().map(active => active.owner)
      model.with_targeted_conversation(conv, target => {
        open_host_mention(dispatch, target, mention, return_to?)
      })
    }
    @composer.GoalCancelled(..) =>
      apply_engine_action(dispatch, model, conv, @engine_session.CloseGoal)
    @composer.GoalEditStarted(..) | @composer.GoalCleared(..) if conv.is_archived_read_only() ||
      conv.composer_disabled() => (@cmd.none, model)
    @composer.GoalEditStarted(..) =>
      apply_engine_action(dispatch, model, conv, @engine_session.EditGoal)
    @composer.GoalCleared(..) =>
      apply_engine_action(dispatch, model, conv, @engine_session.ClearGoal)
    @composer.GoalSubmitted(draft~, prompt_present~, ..) => {
      if conv.is_archived_read_only() || model.scheduled_session_read_only(conv) {
        return (@cmd.none, model)
      }
      guard conv.controls.edit is Some(_) else { return (@cmd.none, model) }
      let updated = {
        ..conv,
        controls: { ..conv.controls, edit: Some({ draft, }), },
        composer_draft_present: prompt_present,
      }
      apply_engine_action(
        dispatch,
        model.replace_conversation(updated),
        updated,
        @engine_session.SetGoal(draft),
      )
    }
    @composer.FileIndexEnsured(..) =>
      model.with_targeted_conversation(conv, target => {
        update_file_editor(dispatch, @fileeditor.EnsureFileIndex, target)
      })
    @composer.StopRequested(..) =>
      if conv.run is Open(run_id~, ..) {
        (
          cancel_openseek(locale=model.locale, dispatch, conv.device, run_id),
          model.replace_conversation({
            ..conv,
            run: Open(run_id~, stage=Cancelling),
          }),
        )
      } else {
        (@cmd.none, model)
      }
    _ => (@cmd.none, model)
  }
}

///|
fn send_active_conversation(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  followup? : @composer.FollowupChoice,
  scroll~ : Bool = true,
  restore_draft~ : Bool = true,
) -> (@cmd.Cmd, Model) {
  guard model.pending_project_adoption is None &&
    model.active_conversation() is Some(conv) else {
    return (@cmd.none, model)
  }
  let draft : @composer.Draft = {
    images: conv.images,
    task: conv.task,
    mentions: conv.mentions,
  }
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
  if large_reference is Some(reference) &&
    model.can_send_conversation(conv, draft) {
    return start_semantic_materialization(
      dispatch, model, conv, reference, followup,
    )
  }
  let (cmd, next, _) = send_conversation_message(
    dispatch,
    model,
    conv,
    draft,
    followup?,
    clear_draft=true,
    allow_queue_edit=true,
    restore_draft~,
    scroll~,
  )
  (cmd, next)
}

///|
fn Model::can_send_conversation(
  self : Model,
  conv : Conversation,
  draft : @composer.Draft,
) -> Bool {
  guard self.focused == conv.device &&
    !self.draft_project_missing(conv) &&
    !conv.is_archived_read_only() &&
    !self.scheduled_session_read_only(conv) &&
    conv.pending_semantic_submission is None &&
    !conv.saving_queue_edit() else {
    return false
  }
  let checkout = self.conversation_placement(conv)
  conv.prompt_ready() &&
  !draft.is_blank() &&
  self.bridge_state() is Connected &&
  self.api_ready() &&
  self.conversation_model_ready(conv.engine_model) &&
  checkout is Some(placement) &&
  !(placement is @interop.MissingWorktree(..))
}

///|
/// Send an explicit `@composer.Draft` on `conv` without mutating selection
/// state. Returns `true` when the Host submission machinery accepted the
/// message and `false` when declined.
fn send_conversation_message(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  conv : Conversation,
  draft : @composer.Draft,
  followup? : @composer.FollowupChoice,
  clear_draft~ : Bool,
  allow_queue_edit~ : Bool,
  restore_draft~ : Bool,
  scroll~ : Bool,
) -> (@cmd.Cmd, Model, Bool) {
  guard model.can_send_conversation(conv, draft) else {
    return (@cmd.none, model, false)
  }
  let scroll_cmd = if scroll {
    @transcript_component.scroll_to_latest()
  } else {
    @cmd.none
  }
  let followup_behavior = match followup {
    Some(@composer.SteerNow) => FollowupSteer
    Some(@composer.QueueNext) => FollowupQueue
    None => model.followup_behavior()
  }
  let base_task = draft.prompt().trim().to_owned()
  let task = if clear_draft {
    @mention_context.prepend_pdf_manual_edits(conv.pdf_manual_edits, base_task)
  } else {
    base_task
  }
  let (restore_text, restore_mentions) = if restore_draft {
    (draft.task, draft.mentions)
  } else {
    ("", [])
  }
  if conv.is_running() {
    return send_running_followup(
      dispatch,
      model,
      conv,
      task,
      restore_text,
      restore_mentions,
      draft.images,
      followup_behavior,
      scroll_cmd,
      clear_draft~,
      allow_queue_edit~,
    )
  }
  if !(conv.controls.compaction is NotCompacting) {
    // A prompt submitted mid-compaction would sit in the serve engine's queue
    // where Stop (which cancels only compaction) cannot reach it.
    return (@cmd.none, model, false)
  }
  let (cmd, next) = start_new_turn(
    dispatch,
    model,
    conv,
    task,
    restore_text,
    restore_mentions,
    draft.images,
    scroll_cmd,
    clear_draft~,
  )
  (cmd, next, true)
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
/// Submitting while a turn runs steers or queues it at the next step boundary.
/// A cancelling turn refuses follow-ups so they cannot contaminate a later run.
fn send_running_followup(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  conv : Conversation,
  task : String,
  draft : String,
  draft_mentions : Array[Mention],
  images : Array[@composer.Image],
  followup_behavior : FollowupBehavior,
  scroll : @cmd.Cmd,
  clear_draft~ : Bool,
  allow_queue_edit~ : Bool,
) -> (@cmd.Cmd, Model, Bool) {
  guard conv.run is Open(run_id~, stage~) && !(stage is Cancelling) else {
    return (@cmd.none, model, false)
  }
  if allow_queue_edit && conv.queue_edit is Some(Editing(id~)) {
    return (
      queue_openseek(
        locale=model.locale,
        dispatch,
        conv.device,
        conv.session_id,
        @protocol.QueueEdit(
          id~,
          text=task,
          images=images.map(image => image.url),
        ),
        run_id,
      ),
      model.replace_conversation({
        ..conv,
        pdf_manual_edits: [],
        queue_edit: Some(Saving(id~, run_id~, mentions=conv.mentions.copy())),
      }),
      true,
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
    images~,
  )
  let command = if followup_behavior is FollowupQueue {
    queue_openseek(
      locale=model.locale,
      dispatch,
      conv.device,
      conv.session_id,
      @protocol.QueueAdd(
        id=submission_id,
        text=task,
        images=images.map(image => image.url),
      ),
      run_id,
    )
  } else {
    steer_openseek(
      dispatch,
      conv.device,
      conv.session_id,
      submission_id,
      task,
      run_id,
      images=images.map(image => image.url),
    )
  }
  let next_conv = if clear_draft {
    {
      ..conv,
      task: "",
      images: [],
      mentions: [],
      pdf_manual_edits: [],
      composer_draft_present: false,
    }
  } else {
    conv
  }
  (@cmd.batch([command, scroll]), model.replace_conversation(next_conv), true)
}

///|
fn start_new_turn(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  conv : Conversation,
  task : String,
  draft : String,
  draft_mentions : Array[Mention],
  images : Array[@composer.Image],
  scroll : @cmd.Cmd,
  clear_draft~ : Bool,
) -> (@cmd.Cmd, Model) {
  let (model, submission_id) = model.allocate_submission_id()
  let openai_effort = model.conversation_openai_reasoning(conv)
  let prompt : PendingPrompt = {
    submission_id,
    draft,
    mentions: draft_mentions.copy(),
    images,
    pdf_manual_edits: if clear_draft {
      conv.pdf_manual_edits
    } else {
      []
    },
  }
  let next = {
    ..conv.with_provisional_prompt(prompt),
    pending_prompt: Some(prompt),
    task: if clear_draft {
      ""
    } else {
      conv.task
    },
    images: if clear_draft {
      []
    } else {
      conv.images
    },
    mentions: if clear_draft {
      []
    } else {
      conv.mentions
    },
    pdf_manual_edits: if clear_draft {
      []
    } else {
      conv.pdf_manual_edits
    },
    composer_draft_present: if clear_draft {
      false
    } else {
      conv.composer_draft_present
    },
    run: Starting(submission_id~),
    turn: RunState::for_run(conv.durable_frontier()),
    run_started_ms: Some(@interop.now_ms()),
    reasoning: Some(model.conversation_reasoning(conv)),
    reasoning_effort: openai_effort,
  }
  let payload = start_payload(
    task,
    conv.engine_model,
    model.conversation_reasoning(conv),
    model.max_steps,
    conv.session_id,
    submission_id,
    workspace=conv.store(),
    approval=model.approval_for(conv.device, conv.session_id),
    system_prompt?=conv.system_prompt,
    images=images.map(image => image.url),
    supports_reasoning=!(model.provider_for(conv.device) is OpenAIOAuth) &&
      model.supports_reasoning_for(conv.device, conv.engine_model),
    reasoning_effort?=openai_effort,
  )
  let start_cmd = if conv.wants_fresh_worktree() {
    launch_in_worktree(model.locale, dispatch, conv, Prompt(payload))
  } else {
    start_openseek(dispatch, model.focused, payload, workspace=conv.store())
  }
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
  let next_mentions = conv.mentions.filter(mention => {
    !pending.mentions.any(existing => existing.ref_ == mention.ref_)
  })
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
  staged.with_targeted_conversation(conv, target => {
    let (command, submitted) = send_active_conversation(
      dispatch,
      target,
      followup?=pending.followup,
    )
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
  let (toast, model) = model.notify_error(
    dispatch,
    "Could not prepare semantic-search selection: \{message}",
  )
  (
    toast,
    model.replace_conversation({ ..conv, pending_semantic_submission: None, }),
  )
}
