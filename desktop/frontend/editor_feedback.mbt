///|
fn Model::editor_feedback_enabled(self : Model) -> Bool {
  match self.cloud_identity() {
    Some(@interop.Cloud(session~, ..)) => self.cloud.can_compose(session)
    _ => !self.cloud_selected()
  }
}

///|
/// Cloud owns no root-model draft. Validate its resource identity, then address
/// the existing composer entry; that component keeps its ordinary send rules.
fn Model::cloud_feedback_reply(
  self : Model,
  resource : @fileeditor.ModelUri,
  content : @composer.ReplyContent,
  send~ : Bool,
  accepted~ : @cmd.Cmd,
) -> @composer.QuoteReply? {
  let ctx = file_ctx(self)
  guard self.cloud_identity() == Some(ctx.owner) &&
    ctx.cloud_files is Some(_) &&
    ctx.root() is Some(root) &&
    @resource.relative_to(resource.resource(), root) is Some(file) &&
    self.composer_input().quote_target() is Some(identity) else {
    return None
  }
  if content is @composer.Annotation(mention) &&
    mention.ref_ is Annotation(file=path, ..) &&
    path != file.0 {
    return None
  }
  Some({ identity, content, images: [], send, accepted, declined: @cmd.none, })
}

///|
/// Route one editor/diff annotation to whichever composer owns the document:
/// Cloud (via `ComposerReply`), Codex, or the active Host OpenSeek chat.
fn route_editor_annotation(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  resource~ : @fileeditor.ModelUri?,
  file~ : @pathx.Relative,
  range~ : @common.Range,
  quote~ : String,
  comment~ : String,
  side~ : @mention_context.AnnotationSide = WorkingRevision,
  clear~ : @cmd.Cmd,
  miss_cmd~ : @cmd.Cmd,
) -> (@cmd.Cmd, Model) {
  let mention = @composer.Mention::editor_annotation(
    file.0,
    range,
    quote,
    comment,
    side~,
  )
  if resource is Some(resource) &&
    resource.resource().scheme == "openseek-cloud" {
    let command = model
      .cloud_feedback_reply(
        resource,
        @composer.Annotation(mention),
        send=false,
        accepted=clear,
      )
      .map_or(@cmd.none, reply => dispatch(ComposerReply(reply)))
    return (command, model)
  }
  if model.screen is Codex {
    return (
      clear,
      {
        ..model,
        codex: model.codex.with_editor_comment(
          file.0,
          range,
          comment,
          quote,
          side~,
        ),
      },
    )
  }
  guard model.active_conversation() is Some(conv) else {
    return (miss_cmd, model)
  }
  let mentions = @composer.Draft::{
      images: conv.images,
      task: conv.task,
      mentions: conv.mentions,
    }.with_mention(mention).mentions
  (clear, model.replace_conversation({ ..conv, mentions, }))
}

///|
/// One route for editor and diff feedback. Owners retain their existing draft
/// writer and send path: Local Send, Codex submission, or component-owned Cloud
/// input.
fn update_editor_feedback(
  dispatch : @cmd.Emit[Msg],
  feedback : @fileeditor.Msg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  match feedback {
    EditorCommentAdded(resource~, file~, range~, quote~, comment~, feedback_id~) =>
      route_editor_annotation(
        dispatch,
        model,
        resource=Some(resource),
        file~,
        range~,
        quote~,
        comment~,
        clear=@fileeditor.remove_editor_feedback(resource, feedback_id),
        miss_cmd=@cmd.none,
      )
    // Full-diff comments carry both line domains because a deletion has no
    // working-document position. Prefer the modified line for additions and
    // context; retain the original line for an original-only deletion. Only a
    // modified-side comment receives a concrete editor range, so reopening a
    // deleted-line chip cannot claim stale source columns.
    DiffCommentAdded(
      file~,
      original_line_number~,
      modified_line_number~,
      quote~,
      comment~,
      resource~,
      feedback_id~,
    ) => {
      let clear = match (resource, feedback_id) {
        (Some(resource), Some(feedback_id)) =>
          @fileeditor.remove_editor_feedback(resource, feedback_id)
        _ => @cmd.none
      }
      let end_column = if quote.is_empty() { 1 } else { quote.length() + 1 }
      let (line_number, side) = match modified_line_number {
        Some(line_number) if line_number >= 1 =>
          (line_number, @mention_context.WorkingRevision)
        _ =>
          match original_line_number {
            Some(line_number) if line_number >= 1 =>
              (line_number, @mention_context.OriginalRevision)
            _ => return (clear, model)
          }
      }
      route_editor_annotation(
        dispatch,
        model,
        resource~,
        file~,
        range=@common.Range(line_number, 1, line_number, end_column),
        quote~,
        comment~,
        side~,
        clear~,
        miss_cmd=clear,
      )
    }
    ApplyEditorFeedback(resource) => {
      if resource.resource().scheme != "openseek-cloud" {
        return update_editor_feedback(dispatch, ApplyAllFeedback, model)
      }
      let command = model
        .cloud_feedback_reply(
          resource,
          @composer.Text(quote=None, comment=""),
          send=true,
          accepted=@cmd.none,
        )
        .map_or(@cmd.none, reply => dispatch(ComposerReply(reply)))
      (command, model)
    }
    ApplyAllFeedback =>
      match model.screen {
        Chat => update_send(dispatch, Send, model)
        Codex => {
          let input = model.codex_composer_input()
          update_codex_composer_action(
            dispatch,
            @composer.DraftSubmitted(identity=input.identity, draft=input.draft),
            model,
          )
        }
      }
    _ => (@cmd.none, model)
  }
}
