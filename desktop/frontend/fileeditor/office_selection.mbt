///|
#derive(Eq)
pub(all) struct OfficeSelectionPreview {
  owner : @interop.ConversationIdentity
  epoch : Int32
  path : @common.Uri
  sig : String
  pdf_generation : Int32?
  materialized : String
  summary : @mention_context.OfficeSelectionSummary
  excel_table : ExcelSelectionTable?
}

///|
pub fn OfficeSelectionPreview::materialized_selection(
  self : OfficeSelectionPreview,
  comment : String,
) -> String? {
  let value = @json.parse(self.materialized) catch { _ => return None }
  guard value is Object(fields) && fields.get("source") is Some(Object(source)) else {
    return None
  }
  source["file"] = Json(reference_file(self.owner, self.path))
  if source.get("reference") is Some(Object(reference)) &&
    reference.get("file") is Some(String(_)) {
    reference["file"] = source["file"]
  }
  if !comment.is_blank() {
    fields["comment"] = Json(comment.trim().to_owned())
  }
  Some(value.stringify())
}

///|
pub fn State::accepts_office_callback(
  self : State,
  ctx : Ctx,
  owner : @interop.ConversationIdentity,
  epoch : Int32,
  path : @common.Uri,
  sig : String,
) -> Bool {
  ctx.panel_open &&
  self.owner == Some(owner) &&
  ctx.owner == owner &&
  self.accepts_surface_epoch(ctx, owner, epoch) &&
  ctx.active_file == Some(path) &&
  ctx.active_history_diff is None &&
  (match self.docs.get(path) {
    Some({ state: TabOffice(sig=current, ..), stale: false, .. }) =>
      current == sig
    _ => false
  })
}

///|
/// Recheck the source at confirmation time, including PDF runtime identity.
pub fn State::pending_office_selection(
  self : State,
  ctx : Ctx,
) -> OfficeSelectionPreview? {
  guard self.office_selection is Some(preview) && ctx.panel_open else {
    return None
  }
  let valid = match preview.pdf_generation {
    Some(generation) =>
      self.accepts_pdf_callback(
        ctx,
        preview.owner,
        preview.epoch,
        preview.path,
        preview.sig,
        generation,
      ) &&
      (match self.docs.get(preview.path) {
        Some({ state: TabPdf(document~, ..), .. }) =>
          document.status is PdfReady
        _ => false
      })
    None =>
      self.accepts_office_callback(
        ctx,
        preview.owner,
        preview.epoch,
        preview.path,
        preview.sig,
      )
  }
  if valid {
    Some(preview)
  } else {
    None
  }
}

///|
pub fn State::has_pinned_office_selection(self : State, ctx : Ctx) -> Bool {
  self.pending_office_selection(ctx) is Some(_) &&
  self.office_selection_comment is Some(comment) &&
  !comment.is_blank()
}

///|
pub fn State::offer_office_selection(
  self : State,
  ctx : Ctx,
  raw : String,
) -> Result[State, String] {
  let owner = ctx.owner

  guard ctx.panel_open &&
    self.owner == Some(ctx.owner) &&
    ctx.active_history_diff is None &&
    ctx.active_file is Some(path) else {
    return Ok(self)
  }
  if self.office_region_request is Some(_) ||
    self.pending_region_feedback(ctx) is Some(_) {
    return Ok(self)
  }
  let (sig, pdf_generation) = match self.docs.get(path) {
    Some({ state: TabOffice(sig~, ..), stale: false, .. }) => (sig, None)
    Some({ state: TabPdf(document~, sig~), stale: false, .. }) if document.status
      is PdfReady => (sig, Some(document.generation))
    _ => return Ok(self)
  }
  let materialized = match
    @office_viewer.materialize_selection_preview(raw, 4000) {
    Ok(value) => value
    Err(_) => return Err(ui(ctx.locale, OfficeSelectionFailed))
  }
  guard @mention_context.office_selection_summary(materialized) is Some(summary) &&
    summary.file == path.path else {
    return Err(ui(ctx.locale, OfficeSelectionFailed))
  }
  let preview : OfficeSelectionPreview = {
    owner,
    epoch: self.surface_epoch(ctx.owner),
    path,
    sig,
    pdf_generation,
    materialized,
    summary,
    excel_table: excel_selection_table(raw),
  }
  let state = {
    ..self,
    excel_copy_selection: if preview.excel_table is Some(_) {
      Some(preview)
    } else {
      None
    },
    excel_copy_feedback: None,
  }
  // A typed feedback draft stays pinned; clipboard actions follow the new
  // cell selection independently and never replace that draft's source.
  if self.has_pinned_office_selection(ctx) {
    return Ok(state)
  }
  Ok({
    ..state,
    office_selection_comment: Some(""),
    office_selection: Some(preview),
  })
}

///|
pub fn State::dismiss_office_selection(
  self : State,
  ctx : Ctx,
  candidate : OfficeSelectionPreview,
) -> (@cmd.Cmd, State) {
  guard self.pending_office_selection(ctx) is Some(preview) &&
    preview == candidate else {
    return (@cmd.none, self)
  }
  (
    @cmd.batch([
      hide_office_feedback(),
      if preview.excel_table is Some(_) {
        @cmd.none
      } else {
        @office_viewer.clear_selection_command(OfficeSurfaceId)
      },
    ]),
    { ..self, office_selection: None, office_selection_comment: None, },
  )
}

///|
fn State::sync_office_selection(self : State, ctx : Ctx) -> State {
  let state = if self.office_selection is Some(_) &&
    self.pending_office_selection(ctx) is None {
    { ..self, office_selection: None, office_selection_comment: None, }
  } else {
    self
  }
  let excel_copy_selection = state.pending_excel_selection(ctx)
  let excel_copy_feedback = state.excel_copy_feedback.filter(feedback => {
    excel_copy_selection == Some(feedback.preview)
  })
  if excel_copy_selection == state.excel_copy_selection &&
    excel_copy_feedback == state.excel_copy_feedback {
    state
  } else {
    { ..state, excel_copy_selection, excel_copy_feedback, }
  }
}
