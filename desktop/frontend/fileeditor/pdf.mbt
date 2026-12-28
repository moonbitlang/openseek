///|
#derive(Eq)
pub(all) enum PdfStatus {
  PdfLoading
  PdfReady
  PdfPasswordRequired(incorrect~ : Bool)
  PdfFailed(String)
}

///|
#derive(Debug, Eq)
pub(all) enum PdfTextLinesState {
  PdfTextLinesIdle
  PdfTextLinesLoading
  PdfTextLinesReady(Array[@protocol.PdfEditableLine])
}

///|
#derive(Debug, Eq)
pub(all) enum PdfEditHistoryKind {
  PdfHistoryUndo
  PdfHistoryRedo
}

///|
#derive(Debug, Eq)
pub(all) struct PdfPendingEdit {
  id : String
  original : @protocol.PdfEditableLine
  edit : @protocol.EditPdfTextPayload
}

///|
#derive(Eq)
pub(all) struct PdfDraft {
  page : Int32
  line_id : String
  original : String
  text : String
}

///|
#derive(Debug)
pub(all) struct PdfHistoryEntry {
  page : Int32
  bytes : Bytes
  typst_patches : Array[@protocol.PdfTypstFilePatch]
  original_text : String
  edited_text : String
  fallback_sources : Array[String]
}

///|
fn pdf_bytes_equal(left : Bytes, right : Bytes) -> Bool {
  physical_equal(left, right) || left == right
}

///|
pub impl Eq for PdfHistoryEntry with fn equal(self, other) {
  if physical_equal(self, other) {
    return true
  }
  let {
    page,
    bytes,
    typst_patches,
    original_text,
    edited_text,
    fallback_sources,
  } = self
  let {
    page: other_page,
    bytes: other_bytes,
    typst_patches: other_typst_patches,
    original_text: other_original_text,
    edited_text: other_edited_text,
    fallback_sources: other_fallback_sources,
  } = other
  page == other_page &&
  original_text == other_original_text &&
  edited_text == other_edited_text &&
  pdf_bytes_equal(bytes, other_bytes) &&
  (
    physical_equal(typst_patches, other_typst_patches) ||
    typst_patches == other_typst_patches
  ) &&
  (
    physical_equal(fallback_sources, other_fallback_sources) ||
    fallback_sources == other_fallback_sources
  )
}

///|
// An accepted write outlives its originating tab. Only its original owner
// can advance the queue, even when no viewer is mounted.
#derive(Eq)
pub(all) struct PdfJob {
  owner : @interop.ConversationIdentity
  workspace : @common.Uri?
  epoch : Int32
  sig : String
  baseline : PdfDocument
  write : PdfWriteState
  recheck : Bool
}

///|
fn State::pdf_write(self : State, path : @common.Uri) -> PdfWriteState {
  self.pdf_jobs.get(path).map_or(Idle, job => job.write)
}

///|
#derive(Debug, Eq)
pub(all) enum PdfWriteState {
  Idle
  Saving(Array[PdfPendingEdit], after~ : Array[PdfEditHistoryKind])
  Restoring(PdfEditHistoryKind, after~ : Array[PdfEditHistoryKind])
}

///|
fn PdfWriteState::queue(self : PdfWriteState) -> Array[PdfPendingEdit] {
  match self {
    Saving(queue, ..) => queue
    _ => []
  }
}

///|
fn PdfWriteState::blocks(
  self : PdfWriteState,
  page : Int32,
  id : String,
) -> Bool {
  match self {
    Idle => false
    Restoring(_, ..) => true
    Saving(queue, after~) =>
      !after.is_empty() ||
      queue
      .iter()
      .any(item => item.edit.page == page && item.edit.block_id == id)
  }
}

///|
/// A tab owns its bytes and reading position; one generation owns the mounted
/// PDF.js session. Password input is cleared after submission and every load.
pub(all) struct PdfDocument {
  bytes : Bytes
  generation : Int32
  status : PdfStatus
  page : Int32
  pages : Int32?
  rotation : Int32
  search : (Int32, Int32)?
  outline : Array[PdfOutlineItem]
  password : String
  edit_mode : Bool
  text_lines : PdfTextLinesState
  known_sigs : Array[String]
  undo_stack : Array[PdfHistoryEntry]
  redo_stack : Array[PdfHistoryEntry]
}

///|
pub impl Eq for PdfDocument with fn equal(self, other) {
  if physical_equal(self, other) {
    return true
  }
  let {
    bytes,
    generation,
    status,
    page,
    pages,
    rotation,
    search,
    outline,
    password,
    edit_mode,
    text_lines,
    known_sigs,
    undo_stack,
    redo_stack,
  } = self
  let {
    bytes: other_bytes,
    generation: other_generation,
    status: other_status,
    page: other_page,
    pages: other_pages,
    rotation: other_rotation,
    search: other_search,
    outline: other_outline,
    password: other_password,
    edit_mode: other_edit_mode,
    text_lines: other_text_lines,
    known_sigs: other_known_sigs,
    undo_stack: other_undo_stack,
    redo_stack: other_redo_stack,
  } = other
  generation == other_generation &&
  page == other_page &&
  pages == other_pages &&
  rotation == other_rotation &&
  edit_mode == other_edit_mode &&
  status == other_status &&
  search == other_search &&
  password == other_password &&
  pdf_bytes_equal(bytes, other_bytes) &&
  (physical_equal(outline, other_outline) || outline == other_outline) &&
  (
    physical_equal(text_lines, other_text_lines) ||
    text_lines == other_text_lines
  ) &&
  (
    physical_equal(known_sigs, other_known_sigs) ||
    known_sigs == other_known_sigs
  ) &&
  (
    physical_equal(undo_stack, other_undo_stack) ||
    undo_stack == other_undo_stack
  ) &&
  (
    physical_equal(redo_stack, other_redo_stack) ||
    redo_stack == other_redo_stack
  )
}

///|
fn push_known_pdf_sig(known : Array[String], sig : String) -> Array[String] {
  if sig.is_empty() || known.contains(sig) {
    return known
  }
  [..known[(known.length() - 31).max(0):], sig]
}

///|
fn PdfDocument::matches_sig(
  self : PdfDocument,
  current_sig : String,
  candidate_sig : String,
) -> Bool {
  current_sig == candidate_sig || self.known_sigs.contains(candidate_sig)
}

///|
fn decode_pdf_document(
  data_base64 : String,
  generation : Int32,
  sig? : String,
) -> Result[PdfDocument, Failure] {
  let bytes = @base64.decode(data_base64) catch {
    _ => return Err(PdfPreviewFailed)
  }
  let known_sigs = match sig {
    Some(s) if !s.is_empty() => [s]
    _ => []
  }
  Ok({
    bytes,
    generation,
    status: PdfLoading,
    page: 1,
    pages: None,
    rotation: 0,
    search: None,
    outline: [],
    password: "",
    edit_mode: false,
    text_lines: PdfTextLinesIdle,
    known_sigs,
    undo_stack: [],
    redo_stack: [],
  })
}

///|
fn active_pdf_document(
  state : State,
  ctx : Ctx,
) -> (@common.Uri, PdfDocument, String)? {
  guard ctx.active_history_diff is None && ctx.active_file is Some(path) else {
    return None
  }
  match state.docs.get(path) {
    Some({ state: TabPdf(document~, sig~), .. }) => Some((path, document, sig))
    _ => None
  }
}

///|
/// Validate asynchronous PDF callbacks before consuming state or a selection.
/// A reload, placement change, closed tab, or conversation switch retires them.
fn State::accepts_pdf_runtime(
  self : State,
  ctx : Ctx,
  owner : @interop.ConversationIdentity,
  epoch : Int32,
  path : @common.Uri,
  sig : String,
  generation : Int32,
) -> Bool {
  self.owner == Some(owner) &&
  ctx.owner == owner &&
  self.accepts_surface_epoch(ctx, owner, epoch) &&
  ctx.active_history_diff is None &&
  ctx.active_file == Some(path) &&
  (match self.docs.get(path) {
    Some({ state: TabPdf(document~, sig=current), .. }) =>
      document.matches_sig(current, sig) &&
      document.generation == generation &&
      !(document.status is PdfFailed(_))
    _ => false
  })
}

///|
pub fn State::accepts_pdf_callback(
  self : State,
  ctx : Ctx,
  owner : @interop.ConversationIdentity,
  epoch : Int32,
  path : @common.Uri,
  sig : String,
  generation : Int32,
) -> Bool {
  self.accepts_pdf_runtime(ctx, owner, epoch, path, sig, generation) &&
  self.docs.get(path) is Some({ stale: false, .. })
}

///|
fn pdf_surface_config(
  state : State,
  path : @common.Uri,
) -> @office_viewer.SurfaceConfig {
  {
    surface_id: OfficeSurfaceId,
    kind: Some(@office_viewer.Pdf),
    document_file: path.path,
    surface_html: @office_viewer.pdf_surface_html(),
    zoom: office_zoom_preference(state, path, @office_viewer.Pdf).zoom,
    query: state.office_query,
    prefer_system_fonts: false,
  }
}

///|
fn mount_pdf_runtime(
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  path : @common.Uri,
  document : PdfDocument,
  sig : String,
  edited_page? : Int32,
) -> @cmd.Cmd {
  let config = pdf_surface_config(state, path)
  let owner = ctx.owner
  let epoch = state.surface_epoch(owner)
  let generation = document.generation
  let selection = selection => {
    dispatch(
      PdfSelectionChanged(owner~, epoch~, path~, sig~, generation~, selection~),
    )
  }
  let event = event => {
    dispatch(PdfStateChanged(owner~, epoch~, path~, sig~, generation~, event~))
  }
  let load = @office_viewer.load_pdf_command(
    config,
    document.bytes,
    selection,
    event,
    runtime_url=@interop.resolve_asset_url("/assets/pdf-runtime.js"),
  )
  let reload = @cmd.batch([
    after_render_effect(@interop.ensure_pdf_stream_iteration),
    load,
    office_pinch_command(dispatch, config),
  ])
  guard edited_page is Some(page) &&
    document.text_lines is PdfTextLinesReady(lines) else {
    return reload
  }
  @cmd.batch([
    refresh_pdf_page(document.bytes, page, selection, event, reload),
    mount_pdf_edit_overlay_cmd(dispatch, state, ctx, path, sig, document, lines),
    office_pages_command(state, config),
  ])
}

///|
const PdfViewerStylesheetPath = "/assets/vendor/pdfjs/web/pdf_viewer.css"

///|
fn show_pdf_document(
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  path : @common.Uri,
  document : PdfDocument,
  sig : String,
  edited_page? : Int32,
) -> @cmd.Cmd {
  if @assets.is_stylesheet_loaded(PdfViewerStylesheetPath) {
    return mount_pdf_runtime(
      dispatch,
      state,
      ctx,
      path,
      document,
      sig,
      edited_page?,
    )
  }
  let owner = ctx.owner
  let epoch = state.surface_epoch(ctx.owner)
  let generation = document.generation
  @assets.with_stylesheet(
    PdfViewerStylesheetPath,
    on_ready=dispatch(
      PdfStateChanged(
        owner~,
        epoch~,
        path~,
        sig~,
        generation~,
        event="{\"status\":\"stylesheet-ready\"}",
      ),
    ),
    on_error=message => {
      let payload : Map[String, Json] = {
        "status": Json("error"),
        "message": Json(message),
      }
      dispatch(
        PdfStateChanged(
          owner~,
          epoch~,
          path~,
          sig~,
          generation~,
          event=Json::object(payload).stringify(),
        ),
      )
    },
  )
}

///|
fn State::with_pdf_document(
  self : State,
  path : @common.Uri,
  document : PdfDocument,
) -> State {
  guard self.docs.get(path) is Some(doc) && doc.state is TabPdf(sig~, ..) else {
    return self
  }
  let docs = self.docs.copy()
  docs[path] = { ..doc, state: TabPdf(document~, sig~), }
  { ..self, docs, }
}

///|
fn Doc::prepare_pdf_runtime(self : Doc, generation : Int32) -> Doc {
  match self.state {
    TabPdf(document~, sig~) => {
      let document = {
        ..document,
        generation,
        status: PdfLoading,
        outline: [],
        password: "",
        // A pending inspection belongs to the discarded viewer generation.
        text_lines: match document.text_lines {
          PdfTextLinesLoading => PdfTextLinesIdle
          lines => lines
        },
      }
      { ..self, state: TabPdf(document~, sig~), }
    }
    _ => self
  }
}

///|
fn State::record_pdf_generation(self : State, doc : Doc) -> State {
  match doc.state {
    TabPdf(document~, ..) if document.generation > self.pdf_generation =>
      { ..self, pdf_generation: document.generation, }
    _ => self
  }
}

///|
/// PDF.js emits JSON events through the reusable viewer's String callback.
/// Reject missing, null, fractional, non-finite, and out-of-range counts.
fn pdf_event_int(value : Json, allow_zero~ : Bool = false) -> Int32? {
  guard value is Number(number, ..) &&
    !number.is_nan() &&
    !number.is_inf() &&
    number >= (if allow_zero { 0.0 } else { 1.0 }) &&
    number <= 2147483647.0 &&
    number == number.to_int().to_double() else {
    return None
  }
  Some(number.to_int())
}

///|
fn apply_pdf_event_json(
  locale~ : @i18n.Locale = English,
  state : State,
  path : @common.Uri,
  document : PdfDocument,
  event : Json,
) -> (@cmd.Cmd, State) {
  let mut command = @cmd.none
  let next = match event {
    { "status": String("ready"), "pages": pages, .. } => {
      guard pdf_event_int(pages) is Some(pages) else {
        return (@cmd.none, state)
      }
      let page = if document.page > pages { pages } else { document.page }
      let pref = office_zoom_preference(state, path, @office_viewer.Pdf)
      let fit = if pref.fit_width {
        @office_viewer.pdf_fit_width_command(OfficeSurfaceId)
      } else if pref.fit_page {
        @office_viewer.pdf_fit_page_command(OfficeSurfaceId)
      } else {
        @cmd.none
      }
      command = @cmd.batch([
        @office_viewer.pdf_page_command(OfficeSurfaceId, page),
        @office_viewer.pdf_rotation_command(OfficeSurfaceId, document.rotation),
        fit,
        office_pages_command(state, pdf_surface_config(state, path)),
      ])
      { ..document, status: PdfReady, pages: Some(pages), page, password: "", }
    }
    { "status": String("page"), "page": page, .. } => {
      // pagesinit emits page 1 before ready. Preserve a parked tab's page
      // until ready restores it, rather than overwriting it during mounting.
      if document.status is PdfLoading {
        return (@cmd.none, state)
      }
      guard pdf_event_int(page) is Some(page) &&
        document.pages.map(pages => page <= pages).unwrap_or(true) else {
        return (@cmd.none, state)
      }
      { ..document, page, }
    }
    { "status": String("scale"), "zoom": zoom, .. } => {
      guard pdf_event_int(zoom) is Some(zoom) else { return (@cmd.none, state) }
      let current = office_zoom_preference(state, path, @office_viewer.Pdf)
      if state.office_zoom == zoom &&
        state.office_zoom_preferences.get(path) is Some(existing) &&
        existing.zoom == zoom {
        return (@cmd.none, state)
      }
      let preferences = state.office_zoom_preferences.copy()
      preferences[path] = { ..current, zoom, }
      return (
        @cmd.none,
        { ..state, office_zoom: zoom, office_zoom_preferences: preferences, },
      )
    }
    { "status": String("rotation"), "rotation": rotation, .. } => {
      guard pdf_event_int(rotation, allow_zero=true) is Some(rotation) &&
        rotation < 360 &&
        rotation % 90 == 0 else {
        return (@cmd.none, state)
      }
      { ..document, rotation, }
    }
    { "status": String("search"), "current": current, "total": total, .. } => {
      guard pdf_event_int(current, allow_zero=true) is Some(current) &&
        pdf_event_int(total, allow_zero=true) is Some(total) &&
        current <= total else {
        return (@cmd.none, state)
      }
      { ..document, search: Some((current, total)), }
    }
    { "status": String("outline"), "items": Array(raw_items), .. } =>
      { ..document, outline: parse_pdf_outline(raw_items), }
    { "status": String("password"), "incorrect": True | False as incorrect, .. } =>
      {
        ..document,
        status: PdfPasswordRequired(incorrect=incorrect is True),
        password: "",
      }
    { "status": String("error"), "message": String(_), .. } => {
      command = clear_office_surface()
      {
        ..document,
        status: PdfFailed(ui(locale, PdfPreviewFailed)),
        password: "",
      }
    }
    { "status": String("selection-error"), "message": String(_), .. } =>
      if document.edit_mode {
        return (@cmd.none, state)
      } else {
        return (@cmd.none, { ..state, error: Some(OfficeSelectionFailed), })
      }
    // Progress does not erase a password prompt or a ready document. Unknown
    // statuses and malformed events deliberately leave the tab unchanged.
    _ => return (@cmd.none, state)
  }
  (command, state.with_pdf_document(path, next))
}

///|
fn update_pdf(
  dispatch? : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  msg : Msg,
) -> (@cmd.Cmd, State) {
  if msg is PdfTextEditFinished(..) {
    return finish_pdf_write(dispatch, state, ctx, msg)
  }
  if msg is PdfTextLinesLoaded(..) {
    return finish_pdf_inspection(dispatch, state, ctx, msg)
  }
  guard active_pdf_document(state, ctx) is Some((path, document, current_sig)) else {
    return (@cmd.none, state)
  }
  match msg {
    PdfStateChanged(owner~, epoch~, path=event_path, sig~, generation~, event~) => {
      // The viewer may paint before a stale tab's read returns. Keep this
      // generation's runtime state, but defer interaction until validation.
      guard state.accepts_pdf_runtime(
        ctx, owner, epoch, event_path, sig, generation,
      ) else {
        return (@cmd.none, state)
      }
      let parsed = @json.parse(event) catch { _ => return (@cmd.none, state) }
      if parsed is { "status": String("stylesheet-ready"), .. } {
        guard document.status is PdfLoading && dispatch is Some(emit) else {
          return (@cmd.none, state)
        }
        return (mount_pdf_runtime(emit, state, ctx, path, document, sig), state)
      }
      let was_ready = document.status is PdfReady
      let (cmd, next_state) = apply_pdf_event_json(
        locale=ctx.locale,
        state,
        path,
        document,
        parsed,
      )
      if !was_ready &&
        !state.docs[path].stale &&
        dispatch is Some(emit) &&
        active_pdf_document(next_state, ctx) is Some((_, next_doc, next_sig)) &&
        next_doc.status is PdfReady &&
        next_doc.edit_mode {
        (
          @cmd.batch([
            cmd,
            sync_pdf_edit_mode_command(
              emit, next_state, ctx, path, next_sig, next_doc,
            ),
          ]),
          next_state,
        )
      } else {
        (cmd, next_state)
      }
    }
    PdfEditModeToggled
    | PdfEditUndoRequested
    | PdfEditRedoRequested
    | PdfTextEditCommitted(..) =>
      update_pdf_edit_active(
        dispatch, state, ctx, path, document, current_sig, msg,
      )
    PdfPageChanged(raw) => {
      guard document.status is PdfReady && document.pages is Some(pages) else {
        return (@cmd.none, state)
      }
      let page = @string.parse_int(raw) catch { _ => return (@cmd.none, state) }
      let page = if page < 1 { 1 } else if page > pages { pages } else { page }
      (@office_viewer.pdf_page_command(OfficeSurfaceId, page), state)
    }
    PdfFitWidth if document.status is PdfReady => {
      let preferences = state.office_zoom_preferences.copy()
      preferences[path] = {
        ..office_zoom_preference(state, path, @office_viewer.Pdf),
        fit_width: true,
        fit_page: false,
      }
      (
        @office_viewer.pdf_fit_width_command(OfficeSurfaceId),
        { ..state, office_zoom_preferences: preferences, },
      )
    }
    PdfFitPage if document.status is PdfReady => {
      let preferences = state.office_zoom_preferences.copy()
      preferences[path] = {
        ..office_zoom_preference(state, path, @office_viewer.Pdf),
        fit_width: false,
        fit_page: true,
      }
      (
        @office_viewer.pdf_fit_page_command(OfficeSurfaceId),
        { ..state, office_zoom_preferences: preferences, },
      )
    }
    PdfRotated if document.status is PdfReady =>
      (
        @office_viewer.pdf_rotation_command(
          OfficeSurfaceId,
          (document.rotation + 90) % 360,
        ),
        state,
      )
    PdfRotatedCounterClockwise if document.status is PdfReady =>
      (
        @office_viewer.pdf_rotation_command(
          OfficeSurfaceId,
          (document.rotation + 270) % 360,
        ),
        state,
      )
    PdfInvertToggled if document.status is PdfReady =>
      (@cmd.none, { ..state, pdf_invert_dark: !state.pdf_invert_dark, })
    PdfFind(previous) if document.status is PdfReady =>
      (@office_viewer.pdf_find_command(OfficeSurfaceId, previous), state)
    PdfPasswordChanged(password) if document.status is PdfPasswordRequired(_) =>
      (@cmd.none, state.with_pdf_document(path, { ..document, password, }))
    PdfPasswordSubmitted if document.status is PdfPasswordRequired(_) &&
      !document.password.is_empty() =>
      (
        @office_viewer.pdf_password_command(OfficeSurfaceId, document.password),
        state.with_pdf_document(path, {
          ..document,
          status: PdfLoading,
          password: "",
        }),
      )
    PdfPasswordCancelled if document.status is PdfPasswordRequired(_) =>
      (
        clear_document(),
        state.with_pdf_document(path, {
          ..document,
          status: PdfFailed(ui(ctx.locale, PdfPreviewCancelled)),
          password: "",
        }),
      )
    _ => (@cmd.none, state)
  }
}
