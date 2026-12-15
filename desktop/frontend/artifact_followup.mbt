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
fn artifact_followup_dialog(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> @html.Html {
  @rui.dialog(
    id="artifact-followup-dialog",
    class="dialog-size-small",
    show_close=false,
    on_close=_ => dispatch(ArtifactFollowupDismissed),
    attrs=@html.Attrs::build().aria_labelledby("artifact-followup-title"),
    model.artifact_followup
    .map(followup => artifact_followup_contents(dispatch, model, followup))
    .unwrap_or([]),
  )
}

///|
fn artifact_followup_contents(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  followup : ArtifactFollowup,
) -> Array[@html.Html] {
  let locale = model.locale
  let title = if followup.title.is_empty() {
    shell_text(locale, ArtifactFollowupDefaultTitle)
  } else {
    followup.title
  }
  [
    @rui.dialog_header(@rui.dialog_title(id="artifact-followup-title", title)),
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
    @rui.dialog_footer([
      @rui.button(
        variant=Outline,
        on_click=@dialog.close("artifact-followup-dialog"),
        shell_text(locale, CancelLabel),
      ),
      @rui.button(
        variant=Default,
        on_click=dispatch(ArtifactFollowupConfirmed),
        disabled=model.artifact_followup_matches(followup) is None,
        shell_text(locale, SendLabel),
      ),
    ]),
  ]
}
