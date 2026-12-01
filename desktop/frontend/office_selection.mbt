///|
fn owns_office_selection(
  model : Model,
  owner : @interop.ConversationIdentity,
) -> Bool {
  if owner is @interop.Cloud(..) {
    return model.screen is Chat && model.cloud_identity() == Some(owner)
  }
  guard owner is @interop.Host(owner) else { return false }
  if model.screen is Codex {
    owner.channel == model.focused &&
    model.codex.active_id() == Some(owner.session)
  } else {
    model
    .active_conversation()
    .map(conv => {
      conv.device == owner.channel && conv.session_id == owner.session
    })
    .unwrap_or(false)
  }
}

///|
fn offer_office_selection(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  owner : @interop.ConversationIdentity,
  selection : String,
) -> (@cmd.Cmd, Model) {
  guard owns_office_selection(model, owner) else { return (@cmd.none, model) }
  match model.file_panel.offer_office_selection(file_ctx(model), selection) {
    Ok(file_panel) => {
      let command = if owner is @interop.Host(_) {
        file_panel
        .pending_office_selection(file_ctx(model))
        .map_or(@cmd.none, preview => {
          @fileeditor.show_office_feedback(
            dispatch.map(message => FileEditor(message)),
            preview,
          )
        })
      } else {
        @cmd.none
      }
      (command, { ..model, file_panel, })
    }
    Err(message) => model.notify_error(dispatch, message)
  }
}

///|
/// Confirmation consumes only the currently displayed preview. A queued click
/// on an older preview or another file/session cannot attach a quotation.
fn confirm_office_selection(
  model : Model,
  candidate : @fileeditor.OfficeSelectionPreview,
  comment? : String,
) -> (@cmd.Cmd, Model) {
  let ctx = file_ctx(model)
  guard model.file_panel.pending_office_selection(ctx) is Some(preview) &&
    preview == candidate &&
    owns_office_selection(model, preview.owner) else {
    return (@cmd.none, model)
  }
  guard preview.owner is @interop.Host(_) else { return (@cmd.none, model) }
  let materialized = if comment is Some(text) && !text.trim().is_empty() {
    let value = @json.parse(preview.materialized) catch {
      _ => return (@cmd.none, model)
    }
    guard value is Object(fields) else { return (@cmd.none, model) }
    fields.set("comment", Json::string(text.trim().to_owned()))
    Json::object(fields).stringify()
  } else {
    preview.materialized
  }
  let (clear, file_panel) = model.file_panel.dismiss_office_selection(
    ctx, preview,
  )
  let model = { ..model, file_panel, }
  if model.screen is Codex {
    return (
      clear,
      { ..model, codex: model.codex.with_office_selection(Some(materialized)), },
    )
  }
  guard model.active_conversation() is Some(conv) else {
    return (@cmd.none, model)
  }
  let draft : @composer.Draft = {
    task: conv.task,
    mentions: conv.mentions,
    images: conv.images,
  }
  (
    clear,
    model.replace_conversation({
      ..conv,
      mentions: draft.with_office_selection(Some(materialized)).mentions,
    }),
  )
}

///|
/// Text drafts and captured images own their source until submitted or
/// cancelled. Do not discard either while starting a replacement.
fn can_start_region_capture(model : Model, ctx : @fileeditor.Ctx) -> Bool {
  model.file_panel.office_region_request is None &&
  !model.file_panel.has_pinned_office_selection(ctx) &&
  model.file_panel.pending_region_feedback(ctx) is None
}

///|
/// Handle Office/PDF selection and region-capture messages intercepted from
/// `@fileeditor.Msg`.
fn update_office_or_pdf_editor_msg(
  dispatch : @cmd.Emit[Msg],
  msg : @fileeditor.Msg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  match msg {
    @fileeditor.OfficeSelectionChanged(owner~, epoch~, path~, sig~, selection~) => {
      guard model.file_panel.accepts_office_callback(
        file_ctx(model),
        owner,
        epoch,
        path,
        sig,
      ) else {
        return (@cmd.none, model)
      }
      offer_office_selection(dispatch, model, owner, selection)
    }
    @fileeditor.PdfSelectionChanged(
      owner~,
      epoch~,
      path~,
      sig~,
      generation~,
      selection~,
    ) => {
      guard model.file_panel.accepts_pdf_callback(
        file_ctx(model),
        owner,
        epoch,
        path,
        sig,
        generation,
      ) else {
        return (@cmd.none, model)
      }
      offer_office_selection(dispatch, model, owner, selection)
    }
    @fileeditor.OfficeSelectionConfirmed(preview) =>
      confirm_office_selection(
        model,
        preview,
        comment?=model.file_panel.office_selection_comment,
      )
    @fileeditor.OfficeFeedbackSubmitted(preview, text, apply~) => {
      guard model.file_panel.pending_office_selection(file_ctx(model)) ==
        Some(preview) &&
        owns_office_selection(model, preview.owner) &&
        !text.trim().is_empty() else {
        return (@cmd.none, model)
      }
      let (command, model) = confirm_office_selection(
        model,
        preview,
        comment=text,
      )
      if apply {
        let (send, model) = update_editor_feedback(
          dispatch,
          @fileeditor.ApplyAllFeedback,
          model,
        )
        (@cmd.batch([command, send]), model)
      } else {
        (command, model)
      }
    }
    @fileeditor.OfficeRegionRequested => {
      let ctx = file_ctx(model)
      guard can_start_region_capture(model, ctx) else {
        return (@cmd.none, model)
      }
      guard model.can_attach_pdf_capture() else {
        return model.notify_file_error(dispatch, @fileeditor.CaptureUnavailable)
      }
      let (command, panel) = model.file_panel.start_office_region(
        ctx,
        dispatch.map(msg => FileEditor(msg)),
      )
      (command, { ..model, file_panel: panel, })
    }
    @fileeditor.OfficeRegionFinished(request, result) => {
      let ctx = file_ctx(model)
      guard model.file_panel.office_region_request == Some(request) &&
        owns_office_selection(model, request.owner) &&
        model.file_panel.accepts_office_region(ctx, request) else {
        return (@cmd.none, model)
      }
      let model = {
        ..model,
        file_panel: { ..model.file_panel, office_region_request: None, },
      }
      guard result is Some(result) else { return (@cmd.none, model) }
      guard model.can_attach_pdf_capture() else {
        return model.notify_file_error(dispatch, @fileeditor.CaptureUnavailable)
      }
      match result {
        Err(message) => model.notify_error(dispatch, message)
        Ok(capture) =>
          (
            @cmd.none,
            {
              ..model,
              file_panel: {
                ..model.file_panel,
                office_region: Some({
                  preview: { request, capture, },
                  comment: "",
                }),
              },
            },
          )
      }
    }
    @fileeditor.OfficeRegionSubmissionDeclined(preview) => {
      guard model.file_panel
        .pending_office_region(file_ctx(model))
        .map(draft => draft.preview) ==
        Some(preview) else {
        return (@cmd.none, model)
      }
      model.notify_file_error(dispatch, @fileeditor.CaptureSubmissionDeclined)
    }
    @fileeditor.PdfCaptureRequested => {
      let ctx = file_ctx(model)
      guard can_start_region_capture(model, ctx) else {
        return (@cmd.none, model)
      }
      guard model.can_attach_pdf_capture() else {
        return model.notify_file_error(dispatch, @fileeditor.CaptureUnavailable)
      }
      (
        @fileeditor.capture_pdf_region(
          dispatch.map(msg => FileEditor(msg)),
          model.file_panel,
          ctx,
        ),
        { ..model, file_panel: { ..model.file_panel, pdf_capture: None, }, },
      )
    }
    @fileeditor.PdfCaptureFinished(
      owner~,
      epoch~,
      path~,
      sig~,
      generation~,
      result~,
    ) => {
      let ctx = file_ctx(model)
      guard ctx.panel_open &&
        owns_office_selection(model, owner) &&
        model.file_panel.accepts_pdf_callback(
          ctx, owner, epoch, path, sig, generation,
        ) else {
        return (@cmd.none, model)
      }
      guard model.can_attach_pdf_capture() else {
        return model.notify_file_error(dispatch, @fileeditor.CaptureUnavailable)
      }
      let capture = match result {
        Ok(capture) => capture
        Err(message) => return model.notify_error(dispatch, message)
      }
      let preview : @fileeditor.PdfCapturePreview = {
        id: model.file_panel.pdf_capture_id + 1L,
        owner,
        epoch,
        path,
        sig,
        generation,
        capture,
      }
      (
        @cmd.none,
        {
          ..model,
          file_panel: {
            ..model.file_panel,
            pdf_capture: Some({ preview, comment: "", }),
            pdf_capture_id: preview.id,
          },
        },
      )
    }
    @fileeditor.PdfCaptureSubmissionDeclined(preview) => {
      guard model.file_panel
        .pending_pdf_capture(file_ctx(model))
        .map(draft => draft.preview) ==
        Some(preview) else {
        return (@cmd.none, model)
      }
      model.notify_file_error(dispatch, @fileeditor.CaptureSubmissionDeclined)
    }
    _ => (@cmd.none, model)
  }
}
