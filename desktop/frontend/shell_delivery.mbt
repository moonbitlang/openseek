///|
/// Resolve the owning composer without changing navigation or borrowing a
/// different host's credentials.
fn Model::command_result_input(
  self : Model,
  owner : @interop.ConversationIdentity,
) -> @composer.Input? {
  match owner {
    @interop.Host(key) =>
      self
      .find_conversation(key.channel, key.session)
      .map(conv => self.host_composer_input_for(conv))
    @interop.Cloud(account~, session~) => {
      guard self.account.map(a => a.user.user_id) == Some(account) &&
        self.cloud.user_id == Some(account) &&
        self.cloud.conversations.contains(session) else {
        return None
      }
      self.cloud_composer_input_for(owner)
    }
  }
}

///|
fn submit_command_result(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  identity : @composer.Identity,
  id : String,
  text : String,
  choice : @composer.FollowupChoice?,
) -> (@cmd.Cmd, Model) {
  guard model.accepts_composer_action(identity) else {
    return (@cmd.none, model)
  }
  let owner = identity.owner
  match owner {
    @interop.Host(key) => {
      guard model.find_conversation(key.channel, key.session) is Some(conv) else {
        return (@cmd.none, model)
      }
      let (command, next, accepted) = send_conversation_message(
        dispatch,
        model,
        conv,
        { task: text, mentions: [], images: [], },
        followup?=choice,
        clear_draft=false,
        allow_queue_edit=false,
        restore_draft=true,
        scroll=model.conversation_is_visible(conv.device, conv.session_id),
      )
      (
        @cmd.batch([
          command,
          dispatch(
            ComposerCommandResult(@composer.Settled(owner, id, accepted)),
          ),
        ]),
        next,
      )
    }
    @interop.Cloud(session~, ..) => {
      guard model.cloud.conversations.get(session) is Some(before) else {
        return (@cmd.none, model)
      }
      let draft : @composer.Draft = { task: text, mentions: [], images: [], }
      // A command result is a new message, never an edit of a queued draft.
      let target = {
        ..model,
        cloud: model.cloud.replace(session, { ..before, queue_edit: None, }),
      }
      let message = match choice {
        Some(choice) =>
          @cloud.ControlAction(
            owner,
            @composer.FollowupSubmitted(identity~, draft~, choice~, attachments=[]),
          )
        None => @cloud.Submit(owner, draft)
      }
      let (command, next) = update_cloud(dispatch, message, target)
      guard next.cloud.conversations.get(session) is Some(after) else {
        return (command, next)
      }
      let (after, admitted) = after.with_preserved_draft(before, result_id=id)
      let next = { ..next, cloud: next.cloud.replace(session, after), }
      (
        @cmd.batch([
          command,
          if admitted {
            @cmd.none
          } else {
            dispatch(ComposerCommandResult(@composer.Settled(owner, id, false)))
          },
        ]),
        next,
      )
    }
  }
}

///|
/// Reuse Cloud's admission and receipt decisions, keeping terminal results
/// separate from editable drafts. HTTP acceptance alone never applies a steer.
fn cloud_command_results(
  dispatch : @cmd.Emit[Msg],
  before : @cloud.State,
  after : @cloud.State,
  message : @cloud.Msg,
) -> @cmd.Cmd {
  @cmd.batch(
    @cloud.command_result_settlements(before, after, message).map(entry => {
      let (owner, id, applied) = entry
      dispatch(ComposerCommandResult(@composer.Settled(owner, id, applied)))
    }),
  )
}

///|
/// A recovered result is a new message, never a replacement for a queued item.
fn recover_command_result(
  model : Model,
  identity : @composer.Identity,
) -> (@cmd.Cmd, Model) {
  guard model.accepts_composer_action(identity) else {
    return (@cmd.none, model)
  }
  match identity.owner {
    @interop.Host(key) => {
      guard model.find_conversation(key.channel, key.session) is Some(conv) else {
        return (@cmd.none, model)
      }
      let queue_edit = match conv.queue_edit {
        Some(Saving(id~, run_id~, ..) | SavingDetached(id~, run_id~)) =>
          Some(SavingDetached(id~, run_id~))
        _ => None
      }
      (@cmd.none, model.replace_conversation({ ..conv, queue_edit, }))
    }
    @interop.Cloud(account~, session~) => {
      guard model.cloud.user_id == Some(account) &&
        model.cloud.conversations.get(session) is Some(conv) else {
        return (@cmd.none, model)
      }
      (
        @cmd.none,
        {
          ..model,
          cloud: model.cloud.replace(session, { ..conv, queue_edit: None, }),
        },
      )
    }
  }
}
