///|
#derive(Eq)
priv struct ArtifactFollowup {
  slot : String
  identity : @composer.Identity
  prompt : String
  title : String
  snapshot : @mention_context.ArtifactSnapshot?
}

///|
fn Model::artifact_followup_target(
  self : Model,
  slot : String,
) -> @composer.Identity? {
  guard self.artifact_quote_target(slot) is Some(ChatComposer(identity)) else {
    return None
  }
  match self.composer_input().presentation.primary_action {
    @composer.Send(available=true)
    | @composer.Running(steer_available=true, submit=Steer, ..)
    | @composer.Running(
      steer_available=true,
      queue_available=true,
      submit=Queue,
      ..
    ) => Some(identity)
    _ => None
  }
}

///|
/// Match an open follow-up dialog against the current composer target without
/// breaking when unrelated conversations advance `composer_entry_changes`.
fn Model::artifact_followup_matches(
  self : Model,
  followup : ArtifactFollowup,
) -> @composer.Identity? {
  guard self.artifact_followup_target(followup.slot) is Some(current) &&
    current.owner == followup.identity.owner &&
    self.accepts_composer_action(followup.identity) else {
    return None
  }
  Some(current)
}

///|
fn confirm_artifact_followup(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  let closed = { ..model, artifact_followup: None, }
  guard model.artifact_followup is Some(followup) &&
    model.artifact_followup_matches(followup) is Some(current_identity) else {
    return (@cmd.none, closed)
  }
  let mentions : Array[@composer.Mention] = match followup.snapshot {
    Some(snapshot) =>
      [{ ref_: @mention_context.InteractiveAnswer(snapshot), range: None, }]
    None => []
  }
  match followup.identity.owner {
    @interop.Host(_) => {
      guard model.active_conversation() is Some(conversation) else {
        return (@cmd.none, closed)
      }
      // Send the confirmed message through the normal turn path. The composer
      // keeps its own draft, including while this submission awaits a receipt.
      let (command, submitted) = send_active_conversation(
        dispatch,
        closed.replace_conversation({
          ..conversation,
          task: followup.prompt,
          mentions,
          images: [],
        }),
        restore_draft=false,
      )
      guard submitted.active_conversation() is Some(next) else {
        return (command, submitted)
      }
      (
        command,
        submitted.replace_conversation({
          ..next,
          task: conversation.task,
          mentions: conversation.mentions,
          images: conversation.images,
          composer_draft_present: conversation.composer_draft_present,
        }),
      )
    }
    @interop.Cloud(session~, ..) as owner => {
      guard closed.cloud.conversations.get(session) is Some(before) else {
        return (@cmd.none, closed)
      }
      let draft : @composer.Draft = {
        task: followup.prompt,
        mentions,
        images: [],
      }
      let message = match closed.composer_input().presentation.primary_action {
        @composer.Send(available=true) => @cloud.Submit(owner, draft)
        @composer.Running(steer_available=true, submit=Steer, ..) =>
          @cloud.ControlAction(
            owner,
            @composer.FollowupSubmitted(
              identity=current_identity,
              draft~,
              choice=@composer.SteerNow,
              attachments=[],
            ),
          )
        @composer.Running(
          steer_available=true,
          queue_available=true,
          submit=Queue,
          ..
        ) =>
          @cloud.ControlAction(
            owner,
            @composer.FollowupSubmitted(
              identity=current_identity,
              draft~,
              choice=@composer.QueueNext,
              attachments=[],
            ),
          )
        _ => return (@cmd.none, closed)
      }
      // An artifact follow-up is always a new message or steer/queue input,
      // never an edit of a queued item, and never consumes the composer draft.
      let target = {
        ..closed,
        cloud: closed.cloud.replace(session, { ..before, queue_edit: None, }),
      }
      let (command, next) = update_cloud(dispatch, message, target)
      guard next.cloud.conversations.get(session) is Some(after) else {
        return (command, next)
      }
      let (after, admitted) = after.with_preserved_draft(before)
      let scroll = if admitted {
        @transcript_component.scroll_to_latest()
      } else {
        @cmd.none
      }
      (
        @cmd.batch([command, scroll]),
        { ..next, cloud: next.cloud.replace(session, after), },
      )
    }
  }
}

///|
#derive(Eq)
priv struct ArtifactFollowupDialogInput {
  followup : ArtifactFollowup
  can_send : Bool
}

///|
fn Model::artifact_followup_dialog_input(
  self : Model,
) -> ArtifactFollowupDialogInput? {
  guard !@mobile_shell.owns(InlineSurfaces) else { return None }
  self.artifact_followup.map(followup => {
    followup,
    can_send: self.artifact_followup_matches(followup) is Some(_),
  })
}

///|
fn artifact_followup_modal(
  state : @rabbita.Val[Model],
  locale : @rabbita.Val[@i18n.Locale],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  @modal.view(
    id="artifact-followup-dialog",
    target=state.map(Model::artifact_followup_dialog_input),
    on_close=emit(ArtifactFollowupDismissed),
    on_open_sub=close => {
      @dismiss.on_back("artifact-followup-back", level=TopLayer, _ => close)
    },
    class="dialog-size-small",
    children=(modal, input_val) => {
      input_val.view2(locale, (input, locale) => {
        let followup = input.followup
        let title = if followup.title.is_empty() {
          shell_text(locale, ArtifactFollowupDefaultTitle)
        } else {
          followup.title
        }
        @html.fragment([
          @modal.header(@modal.title(modal~, title)),
          @html.div(class="artifact-followup-prompt", followup.prompt),
          match followup.snapshot {
            Some(snapshot) =>
              @html.details(class="artifact-followup-details", [
                @html.summary(class="artifact-followup-summary", snapshot.title),
                @html.pre(
                  class="artifact-followup-pre",
                  snapshot.state.stringify(indent=2),
                ),
              ])
            None => @html.nothing
          },
          @modal.footer([
            @rui.button(
              variant=Outline,
              on_click=modal.close(),
              shell_text(locale, CancelLabel),
            ),
            @rui.button(
              variant=Default,
              on_click=emit(ArtifactFollowupConfirmed),
              disabled=!input.can_send,
              shell_text(locale, SendLabel),
            ),
          ]),
        ])
      })
    },
  )
}
