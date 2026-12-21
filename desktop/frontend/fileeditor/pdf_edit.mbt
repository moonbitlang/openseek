///|
let max_pdf_undo_history : Int32 = 24

///|
pub fn State::is_pdf_text_editing(self : State, ctx : Ctx) -> Bool {
  active_pdf_document(self, ctx) is Some((_, document, _)) && document.edit_mode
}

///|
fn pdf_supports_host_edit(state : State, ctx : Ctx, path : @common.Uri) -> Bool {
  ctx.owner is @interop.Host(host) &&
  @resource.belongs_to(path, host.channel) &&
  state.docs.get(path) is Some({ review: None, .. })
}

///|
fn push_pdf_undo_snapshot(
  stack : Array[Bytes],
  snapshot : Bytes,
) -> Array[Bytes] {
  let next = stack.copy()
  if next.length() >= max_pdf_undo_history {
    ignore(next.remove(0))
  }
  next.push(snapshot)
  next
}

///|
fn pop_pdf_history_snapshot(stack : Array[Bytes]) -> Array[Bytes] {
  if stack.is_empty() {
    return []
  }
  let next = stack.copy()
  ignore(next.pop())
  next
}

///|
fn sync_pdf_edit_mode_command(
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  path : @common.Uri,
  sig : String,
  document : PdfDocument,
) -> @cmd.Cmd {
  if !document.edit_mode || !(document.status is PdfReady) {
    return after_render_effect(() => {
      dispose_pdf_text_edit_overlay(OfficeSurfaceId)
    })
  }
  match document.text_lines {
    PdfTextLinesReady(lines) =>
      mount_pdf_edit_overlay_cmd(
        dispatch, state, ctx, path, sig, document, lines,
      )
    PdfTextLinesIdle =>
      request_pdf_text_lines(
        dispatch,
        state,
        ctx,
        path,
        sig,
        document.generation,
      )
    PdfTextLinesLoading => @cmd.none
  }
}

///|
fn request_pdf_text_lines(
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  path : @common.Uri,
  sig : String,
  generation : Int32,
) -> @cmd.Cmd {
  let owner = ctx.owner
  guard owner is @interop.Host(host) && @resource.belongs_to(path, host.channel) else {
    return @cmd.none
  }
  let epoch = state.surface_epoch(owner)
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result = try {
        let reply = @interop.bridge_request(
          host.channel,
          @commands.fs_inspect_pdf_text,
          { path: path.path, },
        )
        Ok(reply)
      } catch {
        error => Err(Bridge(@interop.bridge_problem(error)))
      }
      scheduler.add(
        dispatch(
          PdfTextLinesLoaded(owner~, epoch~, path~, sig~, generation~, result~),
        ),
      )
    })
    |> ignore
  })
}

///|
fn submit_pdf_text_edit(
  dispatch : @cmd.Emit[Msg],
  owner : @interop.ConversationIdentity,
  epoch : Int32,
  path : @common.Uri,
  sig : String,
  generation : Int32,
  history_kind : PdfEditHistoryKind,
  payload : @protocol.EditPdfTextPayload,
) -> @cmd.Cmd {
  guard owner is @interop.Host(host) && @resource.belongs_to(path, host.channel) else {
    return @cmd.none
  }
  let page = payload.page
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result = try {
        let reply = @interop.bridge_request(
          host.channel,
          @commands.fs_edit_pdf_text,
          payload,
        )
        Ok(reply)
      } catch {
        error => Err(Bridge(@interop.bridge_problem(error)))
      }
      scheduler.add(
        dispatch(
          PdfTextEditFinished(
            owner~,
            epoch~,
            path~,
            sig~,
            generation~,
            page~,
            history_kind~,
            result~,
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
fn decode_overlay_commit_msg(
  owner : @interop.ConversationIdentity,
  epoch : Int32,
  path : @common.Uri,
  sig : String,
  generation : Int32,
  raw_json : String,
) -> Msg? {
  let parsed = @json.parse(raw_json) catch { _ => return None }
  guard parsed is Object(obj) else { return None }
  let page : Int32 = match obj.get("page") {
    Some(v) => @json.from_json(v) catch { _ => return None }
    None => return None
  }
  let line_id : String = match obj.get("line_id") {
    Some(v) => @json.from_json(v) catch { _ => return None }
    None => return None
  }
  let expected_text : String = match obj.get("expected_text") {
    Some(v) => @json.from_json(v) catch { _ => "" }
    None => ""
  }
  let replacement_text : String = match obj.get("replacement_text") {
    Some(v) => @json.from_json(v) catch { _ => "" }
    None => ""
  }
  let line_ids : Array[String] = match obj.get("line_ids") {
    Some(v) => @json.from_json(v) catch { _ => [line_id] }
    None => [line_id]
  }
  let expected_line_texts : Array[String] = match
    obj.get("expected_line_texts") {
    Some(v) => @json.from_json(v) catch { _ => [expected_text] }
    None => [expected_text]
  }
  let segments : Array[@protocol.PdfEditSegment] = match obj.get("segments") {
    Some(v) => @json.from_json(v) catch { _ => [] }
    None => []
  }
  let wrap_width_user : Double? = match obj.get("wrap_width_user") {
    Some(Null) | None => None
    Some(v) => Some(@json.from_json(v) catch { _ => return None })
  }
  let line_leading_user : Double? = match obj.get("line_leading_user") {
    Some(Null) | None => None
    Some(v) => Some(@json.from_json(v) catch { _ => return None })
  }
  Some(
    PdfTextEditCommitted(
      owner~,
      epoch~,
      path~,
      sig~,
      generation~,
      page~,
      line_id~,
      line_ids~,
      expected_text~,
      expected_line_texts~,
      replacement_text~,
      segments~,
      wrap_width_user~,
      line_leading_user~,
    ),
  )
}

///|
fn mount_pdf_edit_overlay_cmd(
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  path : @common.Uri,
  sig : String,
  document : PdfDocument,
  lines : Array[@protocol.PdfEditableLine],
) -> @cmd.Cmd {
  let owner = ctx.owner
  let epoch = state.surface_epoch(owner)
  let generation = document.generation
  let lines_json = Json::array([ for line in lines => line.to_json() ]).stringify()
  let saving_line_id = document.saving_line.unwrap_or("")
  let edit_label = ui(ctx.locale, PdfEditTextLineLabel)
  let readonly_label = ui(ctx.locale, PdfEditLineReadOnly)
  @cmd.custom_cmd(
    scheduler => {
      mount_pdf_text_edit_overlay(
        OfficeSurfaceId,
        lines_json,
        saving_line_id,
        edit_label,
        readonly_label,
        commit_json => {
          if decode_overlay_commit_msg(
              owner, epoch, path, sig, generation, commit_json,
            )
            is Some(commit_msg) {
            scheduler.add(dispatch(commit_msg))
          }
        },
        () => scheduler.add(dispatch(PdfEditUndoRequested)),
        () => scheduler.add(dispatch(PdfEditRedoRequested)),
      )
    },
    kind=@cmd.after_render,
  )
}

///|
fn hot_swap_pdf_after_edit_cmd(
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
  path : @common.Uri,
  document : PdfDocument,
  sig : String,
  edited_page : Int32,
  lines : Array[@protocol.PdfEditableLine],
) -> @cmd.Cmd {
  let owner = ctx.owner
  let epoch = state.surface_epoch(owner)
  let generation = document.generation
  let bytes = document.bytes
  let overlay_cmd = mount_pdf_edit_overlay_cmd(
    dispatch, state, ctx, path, sig, document, lines,
  )
  let fallback_cmd = show_pdf_document(
    dispatch, state, ctx, path, document, sig,
  )
  let swap_cmd = @cmd.custom_cmd(
    scheduler => {
      hot_swap_edited_pdf_document(
        OfficeSurfaceId,
        bytes,
        edited_page,
        selection => {
          scheduler.add(
            dispatch(
              PdfSelectionChanged(
                owner~,
                epoch~,
                path~,
                sig~,
                generation~,
                selection~,
              ),
            ),
          )
        },
        event => {
          scheduler.add(
            dispatch(
              PdfStateChanged(owner~, epoch~, path~, sig~, generation~, event~),
            ),
          )
        },
        () => scheduler.add(fallback_cmd),
      )
    },
    kind=@cmd.after_render,
  )
  @cmd.batch([
    swap_cmd,
    overlay_cmd,
    office_pages_command(state, pdf_surface_config(state, path)),
  ])
}

///|
fn update_pdf_edit_active(
  dispatch : @cmd.Emit[Msg]?,
  state : State,
  ctx : Ctx,
  path : @common.Uri,
  document : PdfDocument,
  sig : String,
  msg : Msg,
) -> (@cmd.Cmd, State) {
  match msg {
    PdfEditModeToggled => {
      guard pdf_supports_host_edit(state, ctx, path) &&
        document.status is PdfReady &&
        document.saving_line is None &&
        !(state.has_pinned_office_selection(ctx) ||
        state.pending_pdf_capture(ctx) is Some(_)) else {
        return (@cmd.none, state)
      }
      if document.edit_mode {
        let next_doc = { ..document, edit_mode: false, saving_line: None, }
        let next_state = state.with_pdf_document(path, next_doc)
        (
          after_render_effect(() => {
            dispose_pdf_text_edit_overlay(OfficeSurfaceId)
          }),
          next_state,
        )
      } else {
        let needs_fetch = document.text_lines is PdfTextLinesIdle
        let next_lines = if needs_fetch {
          PdfTextLinesLoading
        } else {
          document.text_lines
        }
        let next_doc = {
          ..document,
          edit_mode: true,
          text_lines: next_lines,
          saving_line: None,
        }
        let next_state = {
          ..state.with_pdf_document(path, next_doc),
          office_selection: None,
          office_selection_comment: None,
          error: None,
        }
        let clear_cmds : Array[@cmd.Cmd] = [
          @office_viewer.clear_selection_command(OfficeSurfaceId),
          hide_office_feedback(),
        ]
        if dispatch is Some(emit) {
          if needs_fetch {
            clear_cmds.push(
              request_pdf_text_lines(
                emit,
                next_state,
                ctx,
                path,
                sig,
                next_doc.generation,
              ),
            )
          } else if next_doc.text_lines is PdfTextLinesReady(lines) {
            clear_cmds.push(
              mount_pdf_edit_overlay_cmd(
                emit, next_state, ctx, path, sig, next_doc, lines,
              ),
            )
          }
        }
        (@cmd.batch(clear_cmds), next_state)
      }
    }
    PdfEditUndoRequested => {
      guard pdf_supports_host_edit(state, ctx, path) &&
        document.edit_mode &&
        document.status is PdfReady &&
        document.saving_line is None &&
        !document.undo_stack.is_empty() else {
        return (@cmd.none, state)
      }
      let target_bytes = document.undo_stack[document.undo_stack.length() - 1]
      let active_page = if document.page >= 1 { document.page } else { 1 }
      let next_doc = {
        ..document,
        saving_line: Some("__undo__"),
        known_sigs: push_known_pdf_sig(document.known_sigs, sig),
      }
      let next_state = {
        ..state.with_pdf_document(path, next_doc),
        error: None,
      }
      let payload : @protocol.EditPdfTextPayload = {
        path: path.path,
        expected_sig: sig,
        page: active_page,
        line_id: "",
        line_ids: [],
        expected_text: "",
        expected_line_texts: [],
        replacement_text: "",
        segments: [],
        wrap_width_user: None,
        line_leading_user: None,
        restore_data_base64: Some(@base64.encode(target_bytes)),
      }
      let cmd = match dispatch {
        Some(emit) =>
          submit_pdf_text_edit(
            emit,
            ctx.owner,
            state.surface_epoch(ctx.owner),
            path,
            sig,
            document.generation,
            PdfHistoryUndo,
            payload,
          )
        None => @cmd.none
      }
      (cmd, next_state)
    }
    PdfEditRedoRequested => {
      guard pdf_supports_host_edit(state, ctx, path) &&
        document.edit_mode &&
        document.status is PdfReady &&
        document.saving_line is None &&
        !document.redo_stack.is_empty() else {
        return (@cmd.none, state)
      }
      let target_bytes = document.redo_stack[document.redo_stack.length() - 1]
      let active_page = if document.page >= 1 { document.page } else { 1 }
      let next_doc = {
        ..document,
        saving_line: Some("__redo__"),
        known_sigs: push_known_pdf_sig(document.known_sigs, sig),
      }
      let next_state = {
        ..state.with_pdf_document(path, next_doc),
        error: None,
      }
      let payload : @protocol.EditPdfTextPayload = {
        path: path.path,
        expected_sig: sig,
        page: active_page,
        line_id: "",
        line_ids: [],
        expected_text: "",
        expected_line_texts: [],
        replacement_text: "",
        segments: [],
        wrap_width_user: None,
        line_leading_user: None,
        restore_data_base64: Some(@base64.encode(target_bytes)),
      }
      let cmd = match dispatch {
        Some(emit) =>
          submit_pdf_text_edit(
            emit,
            ctx.owner,
            state.surface_epoch(ctx.owner),
            path,
            sig,
            document.generation,
            PdfHistoryRedo,
            payload,
          )
        None => @cmd.none
      }
      (cmd, next_state)
    }
    PdfTextEditCommitted(
      owner~,
      epoch~,
      path=commit_path,
      sig=commit_sig,
      generation~,
      page~,
      line_id~,
      line_ids~,
      expected_text~,
      expected_line_texts~,
      replacement_text~,
      segments~,
      wrap_width_user~,
      line_leading_user~,
    ) => {
      let has_change = expected_text != replacement_text || !segments.is_empty()
      guard state.accepts_pdf_callback(
          ctx, owner, epoch, commit_path, commit_sig, generation,
        ) &&
        document.edit_mode &&
        document.status is PdfReady &&
        document.saving_line is None &&
        has_change else {
        let resync = if dispatch is Some(emit) {
          sync_pdf_edit_mode_command(emit, state, ctx, path, sig, document)
        } else {
          @cmd.none
        }
        return (resync, state)
      }
      let next_doc = {
        ..document,
        saving_line: Some(line_id),
        known_sigs: push_known_pdf_sig(document.known_sigs, sig),
      }
      let next_state = {
        ..state.with_pdf_document(path, next_doc),
        error: None,
      }
      let effective_ids = if line_ids.is_empty() { [line_id] } else { line_ids }
      let effective_expected = if expected_line_texts.is_empty() {
        [expected_text]
      } else {
        expected_line_texts
      }
      let payload : @protocol.EditPdfTextPayload = {
        path: path.path,
        expected_sig: sig,
        page,
        line_id,
        line_ids: effective_ids,
        expected_text,
        expected_line_texts: effective_expected,
        replacement_text,
        segments,
        wrap_width_user,
        line_leading_user,
        restore_data_base64: None,
      }
      let cmd = match dispatch {
        Some(emit) =>
          submit_pdf_text_edit(
            emit,
            owner,
            epoch,
            path,
            sig,
            generation,
            PdfHistoryEdit,
            payload,
          )
        None => @cmd.none
      }
      (cmd, next_state)
    }
    _ => (@cmd.none, state)
  }
}

///|
fn update_pdf_edit_async(
  dispatch : @cmd.Emit[Msg]?,
  state : State,
  ctx : Ctx,
  msg : Msg,
) -> (@cmd.Cmd, State) {
  match msg {
    PdfTextLinesLoaded(owner~, epoch~, path~, sig~, generation~, result~) => {
      guard state.owner == Some(owner) &&
        ctx.owner == owner &&
        state.accepts_surface_epoch(ctx, owner, epoch) &&
        state.docs.get(path)
        is Some(
          { state: TabPdf(document~, sig=cur_sig), stale: false, .. } as doc,
        ) &&
        document.matches_sig(cur_sig, sig) &&
        document.generation == generation else {
        return (@cmd.none, state)
      }
      let is_active = ctx.active_history_diff is None &&
        ctx.active_file == Some(path)
      match result {
        Ok(PdfTextLines(sig=reply_sig, lines~)) => {
          if reply_sig != cur_sig && document.known_sigs.contains(reply_sig) {
            let reset_doc = { ..document, text_lines: PdfTextLinesIdle, }
            let reset_state = state.with_pdf_document(path, reset_doc)
            let retry_cmd = if is_active &&
              reset_doc.edit_mode &&
              reset_doc.status is PdfReady &&
              dispatch is Some(emit) {
              request_pdf_text_lines(
                emit,
                reset_state,
                ctx,
                path,
                cur_sig,
                reset_doc.generation,
              )
            } else {
              @cmd.none
            }
            return (retry_cmd, reset_state)
          }
          let known = push_known_pdf_sig(
            push_known_pdf_sig(document.known_sigs, cur_sig),
            reply_sig,
          )
          let next_doc = {
            ..document,
            text_lines: PdfTextLinesReady(lines),
            known_sigs: known,
          }
          let docs = state.docs.copy()
          docs[path] = {
            ..doc,
            state: TabPdf(document=next_doc, sig=reply_sig),
          }
          let next_state = { ..state, docs, }
          let cmds : Array[@cmd.Cmd] = []
          if is_active &&
            next_doc.edit_mode &&
            next_doc.status is PdfReady &&
            dispatch is Some(emit) {
            cmds.push(
              mount_pdf_edit_overlay_cmd(
                emit, next_state, ctx, path, reply_sig, next_doc, lines,
              ),
            )
          }
          if reply_sig != cur_sig && is_active && dispatch is Some(emit) {
            cmds.push(
              read_file(
                emit,
                owner,
                state.request_epoch,
                path,
                doc.name,
                range=None,
                cloud?=ctx.cloud_files,
              ),
            )
          }
          (@cmd.batch(cmds), next_state)
        }
        Ok(PdfTextEncrypted) => {
          let next_doc = {
            ..document,
            edit_mode: false,
            text_lines: PdfTextLinesIdle,
            saving_line: None,
          }
          let next_state = {
            ..state.with_pdf_document(path, next_doc),
            error: Some(PdfEditEncrypted),
          }
          let cmd = if is_active {
            after_render_effect(() => {
              dispose_pdf_text_edit_overlay(OfficeSurfaceId)
            })
          } else {
            @cmd.none
          }
          (cmd, next_state)
        }
        Ok(PdfTextInspectFailed(message~)) => {
          let next_doc = {
            ..document,
            edit_mode: false,
            text_lines: PdfTextLinesIdle,
            saving_line: None,
          }
          let next_state = {
            ..state.with_pdf_document(path, next_doc),
            error: Some(Diagnostic(message)),
          }
          let cmd = if is_active {
            after_render_effect(() => {
              dispose_pdf_text_edit_overlay(OfficeSurfaceId)
            })
          } else {
            @cmd.none
          }
          (cmd, next_state)
        }
        Err(failure) => {
          let next_doc = {
            ..document,
            edit_mode: false,
            text_lines: PdfTextLinesIdle,
            saving_line: None,
          }
          let next_state = {
            ..state.with_pdf_document(path, next_doc),
            error: Some(failure),
          }
          let cmd = if is_active {
            after_render_effect(() => {
              dispose_pdf_text_edit_overlay(OfficeSurfaceId)
            })
          } else {
            @cmd.none
          }
          (cmd, next_state)
        }
      }
    }
    PdfTextEditFinished(
      owner~,
      epoch~,
      path~,
      sig~,
      generation~,
      page~,
      history_kind~,
      result~,
    ) => {
      guard state.owner == Some(owner) &&
        ctx.owner == owner &&
        state.accepts_surface_epoch(ctx, owner, epoch) &&
        state.docs.get(path)
        is Some({ state: TabPdf(document~, sig=cur_sig), .. } as doc) &&
        document.matches_sig(cur_sig, sig) &&
        document.generation == generation else {
        return (@cmd.none, state)
      }
      let is_active = ctx.active_history_diff is None &&
        ctx.active_file == Some(path)
      match result {
        Ok(PdfTextSaved(data_base64~, sig=new_sig, lines=new_lines)) => {
          let new_bytes = @base64.decode(data_base64) catch {
            _ => {
              let unlocked = { ..document, saving_line: None, }
              return (
                @cmd.none,
                {
                  ..state.with_pdf_document(path, unlocked),
                  error: Some(PdfPreviewFailed),
                },
              )
            }
          }
          let next_gen = state.pdf_generation + 1
          let next_status = if document.status is PdfReady {
            PdfReady
          } else {
            PdfLoading
          }
          let known_sigs = push_known_pdf_sig(
            push_known_pdf_sig(
              push_known_pdf_sig(document.known_sigs, sig),
              cur_sig,
            ),
            new_sig,
          )
          let (next_undo, next_redo) = match history_kind {
            PdfHistoryEdit =>
              if new_bytes != document.bytes {
                (
                  push_pdf_undo_snapshot(document.undo_stack, document.bytes),
                  [],
                )
              } else {
                (document.undo_stack, document.redo_stack)
              }
            PdfHistoryUndo =>
              (
                pop_pdf_history_snapshot(document.undo_stack),
                push_pdf_undo_snapshot(document.redo_stack, document.bytes),
              )
            PdfHistoryRedo =>
              (
                push_pdf_undo_snapshot(document.undo_stack, document.bytes),
                pop_pdf_history_snapshot(document.redo_stack),
              )
          }
          let next_doc : PdfDocument = {
            ..document,
            bytes: new_bytes,
            generation: next_gen,
            status: next_status,
            password: "",
            edit_mode: true,
            text_lines: PdfTextLinesReady(new_lines),
            saving_line: None,
            known_sigs,
            undo_stack: next_undo,
            redo_stack: next_redo,
          }
          let docs = state.docs.copy()
          docs[path] = {
            ..doc,
            state: TabPdf(document=next_doc, sig=new_sig),
            stale: false,
          }
          let next_state = {
            ..state,
            docs,
            pdf_generation: next_gen,
            error: None,
          }
          let cmd = if is_active && dispatch is Some(emit) {
            if next_status is PdfReady {
              hot_swap_pdf_after_edit_cmd(
                emit, next_state, ctx, path, next_doc, new_sig, page, new_lines,
              )
            } else {
              show_pdf_document(emit, next_state, ctx, path, next_doc, new_sig)
            }
          } else {
            @cmd.none
          }
          (cmd, next_state)
        }
        Ok(PdfTextConflict(..)) => {
          let (recover_cmd, next_state) = recover_pdf_edit_failure(
            dispatch,
            state,
            ctx,
            path,
            sig,
            document,
            is_active,
            PdfEditConflict,
          )
          let reload_cmd = if is_active && dispatch is Some(emit) {
            read_file(
              emit,
              owner,
              state.request_epoch,
              path,
              doc.name,
              range=None,
              cloud?=ctx.cloud_files,
            )
          } else {
            @cmd.none
          }
          (@cmd.batch([recover_cmd, reload_cmd]), next_state)
        }
        Ok(PdfTextRefused(message~)) =>
          recover_pdf_edit_failure(
            dispatch,
            state,
            ctx,
            path,
            sig,
            document,
            is_active,
            Diagnostic(message),
          )
        Err(failure) =>
          recover_pdf_edit_failure(
            dispatch, state, ctx, path, sig, document, is_active, failure,
          )
      }
    }
    _ => (@cmd.none, state)
  }
}

///|
fn recover_pdf_edit_failure(
  dispatch : @cmd.Emit[Msg]?,
  state : State,
  ctx : Ctx,
  path : @common.Uri,
  sig : String,
  document : PdfDocument,
  is_active : Bool,
  failure : Failure,
) -> (@cmd.Cmd, State) {
  let next_doc = { ..document, saving_line: None, }
  let next_state = {
    ..state.with_pdf_document(path, next_doc),
    error: Some(failure),
  }
  let clear_pending = after_render_effect(() => {
    clear_pdf_pending_edit_target(OfficeSurfaceId)
  })
  let cmd = if is_active &&
    next_doc.edit_mode &&
    next_doc.status is PdfReady &&
    next_doc.text_lines is PdfTextLinesReady(lines) &&
    dispatch is Some(emit) {
    @cmd.batch([
      clear_pending,
      mount_pdf_edit_overlay_cmd(
        emit, next_state, ctx, path, sig, next_doc, lines,
      ),
    ])
  } else {
    clear_pending
  }
  (cmd, next_state)
}

///|
extern "js" fn clear_pdf_pending_edit_target(surface_id : String) -> Unit =
  #|id => {
  #|  const host = typeof document === "object" ? document.getElementById(id) : null;
  #|  if (!host) return;
  #|  delete host.__openSeekPdfPendingEditTarget;
  #|  delete host.__openSeekPdfPendingHistory;
  #|  for (const el of Array.from(host.querySelectorAll(".pdf-inplace-hot-swap-preview"))) {
  #|    if (el.parentNode) el.parentNode.removeChild(el);
  #|  }
  #|}

///|
extern "js" fn hot_swap_edited_pdf_document(
  surface_id : String,
  bytes : Bytes,
  edited_page : Int32,
  on_selection : (String) -> Unit,
  on_state : (String) -> Unit,
  on_fallback_reload : () -> Unit,
) -> Unit =
  #|(surfaceId, bytes, editedPage, onSelection, onState, onFallbackReload) => {
  #|  if (typeof document !== "object") return;
  #|  const host = document.getElementById(surfaceId);
  #|  const session = host?.__officeViewerPdf;
  #|  if (!host || !session?.alive || !session.viewer) {
  #|    onFallbackReload();
  #|    return;
  #|  }
  #|  if (session.options) {
  #|    session.options.onSelection = onSelection;
  #|    session.options.onState = onState;
  #|  }
  #|  const seq = (host.__openSeekPdfHotSwapSeq || 0) + 1;
  #|  host.__openSeekPdfHotSwapSeq = seq;
  #|  host.__openSeekPdfHotSwapping = true;
  #|  let settled = false;
  #|  const clearHotSwapBusy = () => {
  #|    if (settled) return;
  #|    settled = true;
  #|    if (host.__openSeekPdfHotSwapSeq === seq) {
  #|      delete host.__openSeekPdfHotSwapping;
  #|      for (const el of Array.from(host.querySelectorAll(".pdf-inplace-hot-swap-preview"))) {
  #|        if (el.parentNode) el.parentNode.removeChild(el);
  #|      }
  #|      if (typeof host.__openSeekPdfTextEditRelayout === "function") {
  #|        host.__openSeekPdfTextEditRelayout();
  #|      }
  #|      if (typeof host.__openSeekPdfTextEditFlushPending === "function") {
  #|        host.__openSeekPdfTextEditFlushPending();
  #|      }
  #|    }
  #|  };
  #|  (async () => {
  #|    let newTask = null;
  #|    try {
  #|      const pdfjsUrl = new URL("/assets/vendor/pdfjs/build/pdf.js", document.baseURI).href;
  #|      const pdfjs = await import(pdfjsUrl);
  #|      if (!pdfjs.GlobalWorkerOptions.workerSrc) {
  #|        pdfjs.GlobalWorkerOptions.workerSrc = new URL("/assets/vendor/pdfjs/build/pdf.worker.js", document.baseURI).href;
  #|      }
  #|      if (!session.alive || host.__officeViewerPdf !== session || host.__openSeekPdfHotSwapSeq !== seq) return;
  #|      const asset = p => new URL(`/assets/vendor/pdfjs/${p}/`, document.baseURI).href;
  #|      const copy = Uint8Array.from(bytes);
  #|      const digest = await crypto.subtle.digest("SHA-256", copy);
  #|      const sha256 = [...new Uint8Array(digest)].map(x => x.toString(16).padStart(2, "0")).join("");
  #|      newTask = pdfjs.getDocument({
  #|        data: copy,
  #|        cMapUrl: asset("cmaps"),
  #|        cMapPacked: true,
  #|        standardFontDataUrl: asset("standard_fonts"),
  #|        wasmUrl: asset("wasm"),
  #|        iccUrl: asset("iccs"),
  #|        isEvalSupported: false,
  #|        enableXfa: false,
  #|      });
  #|      const newDoc = await newTask.promise;
  #|      if (!session.alive || host.__officeViewerPdf !== session || host.__openSeekPdfHotSwapSeq !== seq) {
  #|        newTask.destroy().catch(() => {});
  #|        return;
  #|      }
  #|      const targetPageNo = Math.min(Math.max(1, editedPage), newDoc.numPages);
  #|      const newPage = await newDoc.getPage(targetPageNo);
  #|      if (!session.alive || host.__officeViewerPdf !== session || host.__openSeekPdfHotSwapSeq !== seq) {
  #|        newTask.destroy().catch(() => {});
  #|        return;
  #|      }
  #|      const oldTask = session.task;
  #|      session.task = newTask;
  #|      session.doc = newDoc;
  #|      session.identity = {
  #|        sha256,
  #|        byte_length: copy.byteLength,
  #|        parser: { name: "pdfjs", version: pdfjs.version },
  #|        fingerprints: newDoc.fingerprints,
  #|        page_count: newDoc.numPages,
  #|      };
  #|      session.pages?.clear?.();
  #|      session.viewer.pdfDocument = newDoc;
  #|      session.links?.setDocument?.(newDoc);
  #|      session.find?.setDocument?.(newDoc);
  #|      const pagesArr = session.viewer._pages || [];
  #|      for (let i = 0; i < pagesArr.length; i++) {
  #|        const pv = pagesArr[i];
  #|        if (!pv) continue;
  #|        if (i + 1 === targetPageNo) {
  #|          pv.pdfPage = newPage;
  #|        } else if (pv.pdfPage) {
  #|          const pageNo = i + 1;
  #|          newDoc.getPage(pageNo).then(p => {
  #|            if (session.doc === newDoc) pv.pdfPage = p;
  #|          }).catch(() => {});
  #|        }
  #|      }
  #|      const pageView = session.viewer.getPageView?.(targetPageNo - 1);
  #|      if (pageView && typeof pageView.reset === "function" && typeof pageView.draw === "function") {
  #|        pageView.pdfPage = newPage;
  #|        pageView.reset({ keepCanvasWrapper: true });
  #|        await pageView.draw();
  #|      }
  #|      oldTask?.destroy?.().catch(() => {});
  #|    } catch {
  #|      newTask?.destroy?.().catch(() => {});
  #|      clearHotSwapBusy();
  #|      if (session.alive && host.__officeViewerPdf === session && host.__openSeekPdfHotSwapSeq === seq) {
  #|        onFallbackReload();
  #|      }
  #|    } finally {
  #|      clearHotSwapBusy();
  #|    }
  #|  })();
  #|}

///|
extern "js" fn mount_pdf_text_edit_overlay(
  surface_id : String,
  lines_json : String,
  saving_line_id : String,
  edit_label : String,
  readonly_label : String,
  on_commit_json : (String) -> Unit,
  on_undo : () -> Unit,
  on_redo : () -> Unit,
) -> Unit =
  #|(surfaceId, linesJson, savingLineId, editLabel, readonlyLabel, onCommitJson, onUndo, onRedo) => {
  #|  if (typeof document !== "object") return;
  #|  const host = document.getElementById(surfaceId);
  #|  if (!host) return;
  #|  if (typeof host.__openSeekPdfTextEditDispose === "function") {
  #|    host.__openSeekPdfTextEditDispose(false);
  #|  }
  #|  let lines = [];
  #|  try {
  #|    lines = JSON.parse(linesJson);
  #|  } catch {
  #|    lines = [];
  #|  }
  #|  host.dataset.pdfEditMode = "true";
  #|  let disposed = false;
  #|  let committing = Boolean(savingLineId);
  #|  const isBusy = () => committing || Boolean(host.__openSeekPdfHotSwapping);
  #|  const byPage = new Map();
  #|  for (const line of lines) {
  #|    const list = byPage.get(line.page) || [];
  #|    list.push(line);
  #|    byPage.set(line.page, list);
  #|  }
  #|  const safeRemove = (el) => {
  #|    if (el && el.parentNode) {
  #|      el.parentNode.removeChild(el);
  #|    }
  #|  };
  #|  const syncBoxDisabledState = () => {
  #|    const busy = isBusy();
  #|    for (const box of Array.from(host.querySelectorAll(".pdf-inplace-line-box"))) {
  #|      const isReadonly = box.classList.contains("readonly");
  #|      box.disabled = isReadonly || busy;
  #|    }
  #|  };
  #|  const setCommittingState = (locked) => {
  #|    committing = Boolean(locked);
  #|    syncBoxDisabledState();
  #|  };
  #|  const cleanPdfFontName = (raw) => {
  #|    if (!raw || typeof raw !== "string") return "";
  #|    let s = raw.trim().replace(/^\//, "");
  #|    if (/^[A-Z]{6}\+/.test(s)) s = s.slice(7);
  #|    return s;
  #|  };
  #|  const resolveCssFontFamily = (item) => {
  #|    const clean = cleanPdfFontName(item.font_family);
  #|    const norm = clean.toLowerCase().replace(/[^a-z0-9]/g, "");
  #|    const families = [];
  #|    const push = (...names) => {
  #|      for (const n of names) {
  #|        if (n && !families.includes(n)) families.push(n);
  #|      }
  #|    };
  #|    if (norm.includes("pingfang") || norm.includes("notosans") || norm.includes("sourcehansans")) {
  #|      push('"Helvetica Neue"', '"PingFang SC"', '"Noto Sans SC Variable"', '"Hiragino Sans GB"');
  #|    } else if (norm.includes("hiraginosans")) {
  #|      push('"Helvetica Neue"', '"Hiragino Sans GB"');
  #|    } else if (norm.includes("stheiti") || norm.includes("simhei") || norm.includes("heiti")) {
  #|      push('"Helvetica Neue"', '"Heiti SC"', '"STHeiti"', '"SimHei"', '"Hiragino Sans GB"');
  #|    } else if (norm.includes("yahei")) {
  #|      push('"Microsoft YaHei"', '"Helvetica Neue"', '"Hiragino Sans GB"');
  #|    } else if (norm.includes("dengxian")) {
  #|      push('"DengXian"', '"Microsoft YaHei"', '"Hiragino Sans GB"');
  #|    } else if (
  #|      norm.includes("songti") ||
  #|      norm.includes("stsong") ||
  #|      norm.includes("simsun") ||
  #|      norm.includes("fandolsong") ||
  #|      norm.includes("sourcehanserif") ||
  #|      norm.includes("notoserif")
  #|    ) {
  #|      push('"Times New Roman"', '"Songti SC"', '"STSong"', '"SimSun"', '"Noto Serif CJK SC"');
  #|    } else if (norm.includes("kaiti") || norm.includes("stkaiti") || norm.includes("fandolkai")) {
  #|      push('"Kaiti SC"', '"STKaiti"', '"KaiTi"', '"Songti SC"');
  #|    } else if (norm.includes("fangsong")) {
  #|      push('"FangSong"', '"STFangsong"', '"Songti SC"');
  #|    } else if (norm.includes("times")) {
  #|      push('"Times New Roman"', '"Times"', '"Liberation Serif"');
  #|    } else if (
  #|      norm.includes("libertinus") ||
  #|      norm.includes("newcm") ||
  #|      norm.includes("lmroman") ||
  #|      norm.startsWith("cmr") ||
  #|      norm.startsWith("cmbx") ||
  #|      norm.startsWith("cmti")
  #|    ) {
  #|      push('"Libertinus Serif"', '"Latin Modern Roman"', '"Times New Roman"', '"Times"', '"Liberation Serif"');
  #|    } else if (norm.includes("helveticaneue")) {
  #|      push('"Helvetica Neue"', '"Helvetica"', '"Arial"', '"Liberation Sans"');
  #|    } else if (norm.includes("helvetica")) {
  #|      push('"Helvetica"', '"Helvetica Neue"', '"Arial"', '"Liberation Sans"');
  #|    } else if (norm.includes("arial")) {
  #|      push('"Arial"', '"Helvetica Neue"', '"Helvetica"', '"Liberation Sans"');
  #|    } else if (norm.includes("calibri") || norm.includes("carlito")) {
  #|      push('"Calibri"', '"Carlito"', '"Liberation Sans"');
  #|    } else if (norm.includes("cambria")) {
  #|      push('"Cambria"', '"Times New Roman"', '"Times"', '"Liberation Serif"');
  #|    } else if (norm.includes("georgia")) {
  #|      push('"Georgia"', '"Times New Roman"', '"Times"', '"Liberation Serif"');
  #|    } else if (norm.includes("menlo")) {
  #|      push('"Menlo"', '"Google Sans Code Variable"', '"Consolas"', '"Courier New"', '"Liberation Mono"');
  #|    } else if (norm.includes("consolas")) {
  #|      push('"Consolas"', '"Menlo"', '"Courier New"', '"Liberation Mono"');
  #|    } else if (norm.includes("courier")) {
  #|      push('"Courier New"', '"Courier"', '"Liberation Mono"', '"Menlo"');
  #|    } else if (
  #|      norm.includes("dejavusansmono") ||
  #|      norm.includes("firamono") ||
  #|      norm.includes("firacode") ||
  #|      norm.includes("jetbrainsmono") ||
  #|      norm.includes("inconsolata")
  #|    ) {
  #|      const stripped = clean.replace(/-(Regular|Bold|Italic|Oblique|Medium|Semibold|Light|Book).*$/i, "");
  #|      if (stripped) push(`"${stripped.replace(/"/g, "")}"`);
  #|      push('"Menlo"', '"Google Sans Code Variable"', '"Consolas"', '"DejaVu Sans Mono"', '"Liberation Mono"');
  #|    } else if (clean) {
  #|      const stripped = clean.replace(/-(Regular|Bold|Italic|Oblique|Medium|Semibold|Demi|Light|Thin|Black|Heavy|W[0-9]|PSMT|MT).*$/i, "");
  #|      if (stripped) push(`"${stripped.replace(/"/g, "")}"`);
  #|    }
  #|    if (item.is_monospace) {
  #|      push('"Menlo"', '"Google Sans Code Variable"', '"Consolas"', '"Courier New"', '"Courier"', '"DejaVu Sans Mono"', '"Liberation Mono"', '"Hiragino Sans GB"', '"Microsoft YaHei"', '"Noto Sans CJK SC"', "monospace");
  #|    } else if (item.is_serif) {
  #|      push('"Times New Roman"', '"Times"', '"Georgia"', '"Liberation Serif"', '"DejaVu Serif"', '"Songti SC"', '"STSong"', '"SimSun"', '"Noto Serif CJK SC"', "serif");
  #|    } else {
  #|      push('"Helvetica Neue"', '"Arial"', '"Calibri"', '"Carlito"', '"Liberation Sans"', '"PingFang SC"', '"Noto Sans SC Variable"', '"Hiragino Sans GB"', '"Heiti SC"', '"Microsoft YaHei"', '"Noto Sans CJK SC"', "sans-serif");
  #|    }
  #|    return families.join(", ");
  #|  };
  #|  const resolveFontWeight = (item) => {
  #|    if (typeof item.font_weight === "number" && item.font_weight >= 100 && item.font_weight <= 900) {
  #|      return String(item.font_weight);
  #|    }
  #|    const lower = cleanPdfFontName(item.font_family).toLowerCase();
  #|    if (lower.includes("heavy") || lower.includes("black") || lower.includes("w8") || lower.includes("w9")) return "800";
  #|    if (item.is_bold || lower.includes("bold") || lower.includes("w7")) return "700";
  #|    if (lower.includes("semibold") || lower.includes("demi") || lower.includes("w6")) return "600";
  #|    if (lower.includes("medium") || lower.includes("w5")) return "500";
  #|    if (lower.includes("light") || lower.includes("w2")) return "300";
  #|    return "400";
  #|  };
  #|  const resolveItemTypography = (item, scale) => {
  #|    const fontSize = Math.max(4, (item.font_size_user || 12) * scale);
  #|    const fontFamily = resolveCssFontFamily(item);
  #|    const fontWeight = resolveFontWeight(item);
  #|    const fontStyle = item.is_italic ? "italic" : "normal";
  #|    const fontShorthand = `${fontStyle} ${fontWeight} ${fontSize}px ${fontFamily}`;
  #|    const textColor = typeof item.text_color === "string" ? item.text_color.trim() : "";
  #|    return { fontSize, fontFamily, fontWeight, fontStyle, fontShorthand, textColor };
  #|  };
  #|  const normalizeLineSpans = (line) => {
  #|    if (Array.isArray(line.spans) && line.spans.length > 0) {
  #|      return line.spans;
  #|    }
  #|    return [{
  #|      span_index: 0,
  #|      line_index: 0,
  #|      text: line.text || "",
  #|      min_x: line.min_x,
  #|      min_y: line.min_y,
  #|      max_x: line.max_x,
  #|      max_y: line.max_y,
  #|      baseline_x: typeof line.baseline_x === "number" ? line.baseline_x : line.min_x,
  #|      baseline_y: typeof line.baseline_y === "number" ? line.baseline_y : line.min_y + (line.max_y - line.min_y) * 0.2,
  #|      font_size_user: line.font_size_user,
  #|      font_weight: typeof line.font_weight === "number" ? line.font_weight : (line.is_bold ? 700 : 400),
  #|      font_family: line.font_family || "",
  #|      is_serif: Boolean(line.is_serif),
  #|      is_monospace: Boolean(line.is_monospace),
  #|      is_bold: Boolean(line.is_bold),
  #|      is_italic: Boolean(line.is_italic),
  #|      text_color: typeof line.text_color === "string" ? line.text_color : "#000000",
  #|    }];
  #|  };
  #|  const dominantProseSpan = (spans, fallbackLine) => {
  #|    let best = null;
  #|    let bestLen = -1;
  #|    for (const sp of spans) {
  #|      if (!sp.is_monospace) {
  #|        const n = (sp.text || "").trim().length;
  #|        if (n > bestLen) {
  #|          bestLen = n;
  #|          best = sp;
  #|        }
  #|      }
  #|    }
  #|    if (best) return best;
  #|    return spans[0] || fallbackLine;
  #|  };
  #|  const measureCanvas = document.createElement("canvas");
  #|  const measureCtx = measureCanvas.getContext("2d");
  #|  const measureTextPx = (text, typo) => {
  #|    if (measureCtx) {
  #|      measureCtx.font = typo.fontShorthand;
  #|      return measureCtx.measureText(text || "").width;
  #|    }
  #|    let units = 0;
  #|    for (const ch of (text || "")) {
  #|      units += ch.codePointAt(0) > 0x2E7F ? 1.0 : 0.58;
  #|    }
  #|    return units * typo.fontSize;
  #|  };
  #|  const measureVerticalMetrics = (typo, fallbackHeight) => {
  #|    if (measureCtx) {
  #|      measureCtx.font = typo.fontShorthand;
  #|      const m = measureCtx.measureText("Hg国");
  #|      if (
  #|        typeof m.fontBoundingBoxAscent === "number" &&
  #|        typeof m.fontBoundingBoxDescent === "number" &&
  #|        m.fontBoundingBoxAscent + m.fontBoundingBoxDescent > 0
  #|      ) {
  #|        return {
  #|          ascent: m.fontBoundingBoxAscent,
  #|          descent: m.fontBoundingBoxDescent,
  #|        };
  #|      }
  #|      if (
  #|        typeof m.actualBoundingBoxAscent === "number" &&
  #|        typeof m.actualBoundingBoxDescent === "number" &&
  #|        m.actualBoundingBoxAscent + m.actualBoundingBoxDescent > 0
  #|      ) {
  #|        return {
  #|          ascent: m.actualBoundingBoxAscent * 1.08,
  #|          descent: Math.max(m.actualBoundingBoxDescent * 1.15, typo.fontSize * 0.2),
  #|        };
  #|      }
  #|    }
  #|    const h = Math.max(fallbackHeight, typo.fontSize * 1.15);
  #|    return { ascent: h * 0.8, descent: h * 0.2 };
  #|  };
  #|  const sampleCanvas = document.createElement("canvas");
  #|  const sampleCtx = sampleCanvas.getContext("2d", { willReadFrequently: true });
  #|  const sampleLineColors = (pageEl, left, top, width, height, exactFg) => {
  #|    const hasExactFg = typeof exactFg === "string" && exactFg.length > 0;
  #|    const defaultFg = hasExactFg ? exactFg : "#000000";
  #|    const fallbackBg = hasExactFg && /^#(fff|ffffff)$/i.test(exactFg) ? "#0f172a" : "#ffffff";
  #|    try {
  #|      const canvas =
  #|        pageEl?.querySelector?.(".canvasWrapper canvas:not(.hiddenCanvasElement)") ||
  #|        pageEl?.querySelector?.(".canvasWrapper canvas");
  #|      if (!canvas || !canvas.width || !canvas.height || !sampleCtx) {
  #|        return { bg: fallbackBg, fg: defaultFg };
  #|      }
  #|      const cw = canvas.clientWidth || pageEl.clientWidth;
  #|      const ch = canvas.clientHeight || pageEl.clientHeight;
  #|      if (!cw || !ch) return { bg: fallbackBg, fg: defaultFg };
  #|      const rx = canvas.width / cw;
  #|      const ry = canvas.height / ch;
  #|      const padX = Math.max(2, Math.round(3 * rx));
  #|      const padY = Math.max(2, Math.round(3 * ry));
  #|      const ix0 = Math.max(0, Math.floor(left * rx));
  #|      const iy0 = Math.max(0, Math.floor(top * ry));
  #|      const ix1 = Math.min(canvas.width, Math.ceil((left + width) * rx));
  #|      const iy1 = Math.min(canvas.height, Math.ceil((top + height) * ry));
  #|      const x0 = Math.max(0, ix0 - padX);
  #|      const y0 = Math.max(0, iy0 - padY);
  #|      const x1 = Math.min(canvas.width, ix1 + padX);
  #|      const y1 = Math.min(canvas.height, iy1 + padY);
  #|      const w = x1 - x0;
  #|      const h = y1 - y0;
  #|      if (w <= 0 || h <= 0 || w > 8192 || h > 4096) {
  #|        return { bg: fallbackBg, fg: defaultFg };
  #|      }
  #|      sampleCanvas.width = w;
  #|      sampleCanvas.height = h;
  #|      sampleCtx.fillStyle = "#ffffff";
  #|      sampleCtx.fillRect(0, 0, w, h);
  #|      sampleCtx.drawImage(canvas, x0, y0, w, h, 0, 0, w, h);
  #|      const data = sampleCtx.getImageData(0, 0, w, h).data;
  #|      const ringLeft = Math.max(1, ix0 - x0);
  #|      const ringTop = Math.max(1, iy0 - y0);
  #|      const ringRight = Math.max(1, x1 - ix1);
  #|      const ringBottom = Math.max(1, y1 - iy1);
  #|      const bgBuckets = new Map();
  #|      let bestBg = null;
  #|      for (let py = 0; py < h; py++) {
  #|        const onOuterY = py < ringTop || py >= h - ringBottom;
  #|        for (let px = 0; px < w; px++) {
  #|          if (!onOuterY && px >= ringLeft && px < w - ringRight) continue;
  #|          const idx = (py * w + px) * 4;
  #|          const r = data[idx];
  #|          const g = data[idx + 1];
  #|          const b = data[idx + 2];
  #|          const key = ((r >> 2) << 12) | ((g >> 2) << 6) | (b >> 2);
  #|          let entry = bgBuckets.get(key);
  #|          if (!entry) {
  #|            entry = { count: 0, sumR: 0, sumG: 0, sumB: 0 };
  #|            bgBuckets.set(key, entry);
  #|          }
  #|          entry.count += 1;
  #|          entry.sumR += r;
  #|          entry.sumG += g;
  #|          entry.sumB += b;
  #|          if (!bestBg || entry.count > bestBg.count) bestBg = entry;
  #|        }
  #|      }
  #|      const bgR = bestBg && bestBg.count > 0 ? Math.round(bestBg.sumR / bestBg.count) : 255;
  #|      const bgG = bestBg && bestBg.count > 0 ? Math.round(bestBg.sumG / bestBg.count) : 255;
  #|      const bgB = bestBg && bestBg.count > 0 ? Math.round(bestBg.sumB / bestBg.count) : 255;
  #|      const bg = `rgb(${bgR}, ${bgG}, ${bgB})`;
  #|      if (hasExactFg) {
  #|        return { bg, fg: exactFg };
  #|      }
  #|      const innerLeft = Math.max(0, ix0 - x0);
  #|      const innerTop = Math.max(0, iy0 - y0);
  #|      const innerRight = Math.min(w, ix1 - x0);
  #|      const innerBottom = Math.min(h, iy1 - y0);
  #|      let maxD2 = 0;
  #|      for (let py = innerTop; py < innerBottom; py++) {
  #|        for (let px = innerLeft; px < innerRight; px++) {
  #|          const idx = (py * w + px) * 4;
  #|          const dr = data[idx] - bgR;
  #|          const dg = data[idx + 1] - bgG;
  #|          const db = data[idx + 2] - bgB;
  #|          const d2 = dr * dr + dg * dg + db * db;
  #|          if (d2 > maxD2) maxD2 = d2;
  #|        }
  #|      }
  #|      const bgLum = 0.2126 * bgR + 0.7152 * bgG + 0.0722 * bgB;
  #|      if (maxD2 < 625) {
  #|        return { bg, fg: bgLum < 120 ? "#ffffff" : defaultFg };
  #|      }
  #|      const thresholdD2 = maxD2 * 0.62;
  #|      const fgBuckets = new Map();
  #|      let bestFg = null;
  #|      for (let py = innerTop; py < innerBottom; py++) {
  #|        for (let px = innerLeft; px < innerRight; px++) {
  #|          const idx = (py * w + px) * 4;
  #|          const r = data[idx];
  #|          const g = data[idx + 1];
  #|          const b = data[idx + 2];
  #|          const dr = r - bgR;
  #|          const dg = g - bgG;
  #|          const db = b - bgB;
  #|          const d2 = dr * dr + dg * dg + db * db;
  #|          if (d2 < thresholdD2) continue;
  #|          const key = ((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3);
  #|          let entry = fgBuckets.get(key);
  #|          if (!entry) {
  #|            entry = { count: 0, peakD2: 0, peakR: r, peakG: g, peakB: b, hiCount: 0, hiR: 0, hiG: 0, hiB: 0 };
  #|            fgBuckets.set(key, entry);
  #|          }
  #|          entry.count += 1;
  #|          if (d2 > entry.peakD2) {
  #|            entry.peakD2 = d2;
  #|            entry.peakR = r;
  #|            entry.peakG = g;
  #|            entry.peakB = b;
  #|          }
  #|          if (d2 >= maxD2 * 0.97) {
  #|            entry.hiCount += 1;
  #|            entry.hiR += r;
  #|            entry.hiG += g;
  #|            entry.hiB += b;
  #|          }
  #|          if (!bestFg || entry.count > bestFg.count) bestFg = entry;
  #|        }
  #|      }
  #|      if (!bestFg || bestFg.count === 0) {
  #|        return { bg, fg: bgLum < 120 ? "#ffffff" : defaultFg };
  #|      }
  #|      const fgR = bestFg.hiCount > 0 ? Math.round(bestFg.hiR / bestFg.hiCount) : bestFg.peakR;
  #|      const fgG = bestFg.hiCount > 0 ? Math.round(bestFg.hiG / bestFg.hiCount) : bestFg.peakG;
  #|      const fgB = bestFg.hiCount > 0 ? Math.round(bestFg.hiB / bestFg.hiCount) : bestFg.peakB;
  #|      return { bg, fg: `rgb(${fgR}, ${fgG}, ${fgB})` };
  #|    } catch {
  #|      return { bg: fallbackBg, fg: defaultFg };
  #|    }
  #|  };
  #|  const baselineCache = new Map();
  #|  const measureBoxBaselineOffset = (layer, typo, lineHeightCss) => {
  #|    const key = `${typo.fontShorthand}|${lineHeightCss}`;
  #|    const cached = baselineCache.get(key);
  #|    if (typeof cached === "number") return cached;
  #|    if (layer && layer.isConnected && typeof layer.getBoundingClientRect === "function") {
  #|      const wrap = document.createElement("div");
  #|      wrap.style.cssText = "position:absolute;left:0;top:0;visibility:hidden;pointer-events:none;white-space:pre;";
  #|      wrap.style.fontFamily = typo.fontFamily;
  #|      wrap.style.fontWeight = typo.fontWeight;
  #|      wrap.style.fontStyle = typo.fontStyle;
  #|      wrap.style.fontSize = `${typo.fontSize}px`;
  #|      wrap.style.lineHeight = lineHeightCss;
  #|      const textSpan = document.createElement("span");
  #|      textSpan.textContent = "Hg国";
  #|      textSpan.style.verticalAlign = "baseline";
  #|      const probeSpan = document.createElement("span");
  #|      probeSpan.style.cssText = "display:inline-block;width:0;height:0;vertical-align:baseline;overflow:hidden;";
  #|      wrap.appendChild(textSpan);
  #|      wrap.appendChild(probeSpan);
  #|      layer.appendChild(wrap);
  #|      const wrapRect = wrap.getBoundingClientRect();
  #|      const spRect = probeSpan.getBoundingClientRect();
  #|      const actualWrapH = wrap.offsetHeight || wrapRect.height;
  #|      safeRemove(wrap);
  #|      if (wrapRect.height > 0 && actualWrapH > 0) {
  #|        const cssScale = wrapRect.height / actualWrapH;
  #|        const rawDiff = (spRect.top - wrapRect.top) / (cssScale > 0 ? cssScale : 1);
  #|        if (Number.isFinite(rawDiff) && rawDiff > 0 && rawDiff <= actualWrapH * 1.3) {
  #|          baselineCache.set(key, rawDiff);
  #|          return rawDiff;
  #|        }
  #|      }
  #|    }
  #|    const { ascent } = measureVerticalMetrics(typo, typo.fontSize * 1.2);
  #|    baselineCache.set(key, ascent);
  #|    return ascent;
  #|  };
  #|  const stopSurfaceBubble = (ev) => {
  #|    ev.stopPropagation();
  #|  };
  #|  const bindEditLayerIsolation = (layer) => {
  #|    if (layer.dataset.isolated === "true") return;
  #|    layer.dataset.isolated = "true";
  #|    for (const evtName of ["pointerdown", "mousedown", "click", "dblclick", "keydown", "keyup"]) {
  #|      layer.addEventListener(evtName, stopSurfaceBubble);
  #|    }
  #|  };
  #|  const convertRectToCss = (viewport, cssScaleX, cssScaleY, minX, minY, maxX, maxY) => {
  #|    const [rx1, ry1] = viewport.convertToViewportPoint(minX, minY);
  #|    const [rx2, ry2] = viewport.convertToViewportPoint(maxX, maxY);
  #|    const vx1 = rx1 * cssScaleX;
  #|    const vy1 = ry1 * cssScaleY;
  #|    const vx2 = rx2 * cssScaleX;
  #|    const vy2 = ry2 * cssScaleY;
  #|    return {
  #|      left: Math.min(vx1, vx2),
  #|      top: Math.min(vy1, vy2),
  #|      width: Math.max(4, Math.abs(vx2 - vx1)),
  #|      height: Math.max(4, Math.abs(vy2 - vy1)),
  #|    };
  #|  };
  #|  const computeLineGeometry = (pageEl, viewport, line) => {
  #|    const cssScaleX = viewport.width > 0 && pageEl.clientWidth > 0 ? pageEl.clientWidth / viewport.width : 1;
  #|    const cssScaleY = viewport.height > 0 && pageEl.clientHeight > 0 ? pageEl.clientHeight / viewport.height : 1;
  #|    const full = convertRectToCss(viewport, cssScaleX, cssScaleY, line.min_x, line.min_y, line.max_x, line.max_y);
  #|    const tMinX = typeof line.trimmed_min_x === "number" ? line.trimmed_min_x : line.min_x;
  #|    const tMinY = typeof line.trimmed_min_y === "number" ? line.trimmed_min_y : line.min_y;
  #|    const tMaxX = typeof line.trimmed_max_x === "number" ? line.trimmed_max_x : line.max_x;
  #|    const tMaxY = typeof line.trimmed_max_y === "number" ? line.trimmed_max_y : line.max_y;
  #|    const trimmed = convertRectToCss(viewport, cssScaleX, cssScaleY, tMinX, tMinY, tMaxX, tMaxY);
  #|    const baseUserX = typeof line.baseline_x === "number" ? line.baseline_x : line.min_x;
  #|    const baseUserY = typeof line.baseline_y === "number" ? line.baseline_y : line.min_y + (line.max_y - line.min_y) * 0.2;
  #|    const [, rawBaseY] = viewport.convertToViewportPoint(baseUserX, baseUserY);
  #|    const baseY = rawBaseY * cssScaleY;
  #|    const scale = (viewport.scale || 1) * cssScaleY;
  #|    const scaleX = (viewport.scale || 1) * cssScaleX;
  #|    const spans = normalizeLineSpans(line);
  #|    const domSpan = dominantProseSpan(spans, line);
  #|    const typo = resolveItemTypography(domSpan, scale);
  #|    return {
  #|      full,
  #|      trimmed,
  #|      baseY,
  #|      scale,
  #|      scaleX,
  #|      cssScaleX,
  #|      cssScaleY,
  #|      viewport,
  #|      spans,
  #|      typo,
  #|    };
  #|  };
  #|  // The browser snaps a text baseline to a whole device pixel while PDF.js
  #|  // draws at the exact fractional position, so a fixed `top` lands the
  #|  // editor's baseline up to a pixel off. Measure the rendered baseline and
  #|  // move the editor so it sits on the device pixel nearest the PDF baseline.
  #|  const alignEditorBaseline = (layer, editor, baseY) => {
  #|    if (!editor.isConnected || !layer.isConnected) return;
  #|    const first = editor.querySelector(".pdf-inplace-rich-span") || editor;
  #|    const layerRect = layer.getBoundingClientRect();
  #|    const ratio = layer.offsetHeight > 0 ? layerRect.height / layer.offsetHeight : 1;
  #|    if (!(ratio > 0) || !Number.isFinite(baseY)) return;
  #|    const devicePx = (window.devicePixelRatio || 1) * ratio;
  #|    const target = Math.round(baseY * devicePx) / devicePx;
  #|    for (let pass = 0; pass < 2; pass++) {
  #|      const probe = document.createElement("span");
  #|      probe.style.cssText = "display:inline-block;width:0;height:0;vertical-align:baseline;";
  #|      first.insertBefore(probe, first.firstChild);
  #|      const actual = (probe.getBoundingClientRect().top - layerRect.top) / ratio;
  #|      probe.remove();
  #|      const delta = target - actual;
  #|      if (!Number.isFinite(delta) || Math.abs(delta) < 0.05 || Math.abs(delta) > 8) break;
  #|      editor.style.top = `${(Number.parseFloat(editor.style.top) || 0) + delta}px`;
  #|    }
  #|  };
  #|  const applyEditorMetrics = (pageEl, layer, geom, line, editor, mask, colors, isInitialMount) => {
  #|    const { full, trimmed, baseY, scale, scaleX, cssScaleX, cssScaleY, viewport, spans, typo } = geom;
  #|    const isPara = Boolean(line.is_multiline_paragraph);
  #|    const leadingPx = isPara
  #|      ? Math.max(typo.fontSize * 1.1, (line.line_leading_user || line.font_size_user * 1.4) * scale)
  #|      : 0;
  #|    const lineHeightCss = isPara ? `${leadingPx}px` : "normal";
  #|    const baselineOffset = measureBoxBaselineOffset(layer, typo, lineHeightCss);
  #|    const indentPx = isPara ? Math.max(0, (line.first_line_indent_user || 0) * scaleX) : 0;
  #|    const colLeftPx = isPara ? Math.max(0, trimmed.left - indentPx) : full.left;
  #|    editor.style.left = `${colLeftPx}px`;
  #|    editor.style.top = `${baseY - baselineOffset}px`;
  #|    editor.style.fontFamily = typo.fontFamily;
  #|    editor.style.fontWeight = typo.fontWeight;
  #|    editor.style.fontStyle = typo.fontStyle;
  #|    editor.style.fontSize = `${typo.fontSize}px`;
  #|    editor.style.lineHeight = lineHeightCss;
  #|    editor.style.color = colors.fg;
  #|    editor.style.caretColor = colors.fg;
  #|    if (isPara) {
  #|      const wrapW = Math.max(typo.fontSize * 4, (line.wrap_width_user || (line.max_x - line.min_x)) * scaleX);
  #|      editor.style.width = `${Math.ceil(wrapW) + 2}px`;
  #|      editor.style.textIndent = indentPx > 0.5 ? `${indentPx}px` : "0px";
  #|    } else {
  #|      editor.style.width = "auto";
  #|      editor.style.textIndent = "0px";
  #|    }
  #|    const spanEls = Array.from(editor.querySelectorAll(".pdf-inplace-rich-span"));
  #|    for (const spanEl of spanEls) {
  #|      const idx = Number.parseInt(spanEl.dataset.pdfSpanIdx || "-1", 10);
  #|      const sp = spans.find(s => s.span_index === idx) || spans[0];
  #|      if (!sp) continue;
  #|      const spTypo = resolveItemTypography(sp, scale);
  #|      spanEl.style.fontFamily = spTypo.fontFamily;
  #|      spanEl.style.fontWeight = spTypo.fontWeight;
  #|      spanEl.style.fontStyle = spTypo.fontStyle;
  #|      spanEl.style.fontSize = `${spTypo.fontSize}px`;
  #|      spanEl.style.color = spTypo.textColor || colors.fg;
  #|      spanEl.style.caretColor = spTypo.textColor || colors.fg;
  #|      if (isInitialMount && spanEl.textContent === sp.text) {
  #|        const spRect = convertRectToCss(viewport, cssScaleX, cssScaleY, sp.min_x, sp.min_y, sp.max_x, sp.max_y);
  #|        // A paragraph span may end with the synthetic space that joins it to
  #|        // the next PDF line; that space has no width in the span's bounds.
  #|        const fitText = isPara ? (sp.text || "").replace(/ $/, "") : (sp.text || "");
  #|        const cssW = measureTextPx(fitText, spTypo);
  #|        const glyphCount = [...fitText].length;
  #|        if (glyphCount >= 1 && spRect.width > 2 && cssW > 2) {
  #|          const rawTrack = (spRect.width - cssW) / glyphCount;
  #|          const clamped = Math.max(-1.5, Math.min(2.2, rawTrack));
  #|          if (Math.abs(clamped) >= 0.04) {
  #|            spanEl.style.letterSpacing = `${clamped.toFixed(3)}px`;
  #|            spanEl.dataset.calibratedText = sp.text;
  #|          }
  #|        }
  #|      } else if (spanEl.dataset.calibratedText && spanEl.textContent !== spanEl.dataset.calibratedText) {
  #|        spanEl.style.letterSpacing = "normal";
  #|        delete spanEl.dataset.calibratedText;
  #|      }
  #|    }
  #|    alignEditorBaseline(layer, editor, baseY);
  #|    const editorW = editor.isConnected ? Math.max(editor.offsetWidth, editor.scrollWidth) : full.width;
  #|    const editorH = editor.isConnected ? editor.offsetHeight : full.height;
  #|    const maskLeft = Math.min(full.left, colLeftPx) - 0.5;
  #|    const maskRight = Math.max(full.left + full.width, colLeftPx + editorW) + 0.5;
  #|    mask.style.left = `${maskLeft}px`;
  #|    mask.style.top = `${full.top}px`;
  #|    mask.style.width = `${Math.max(4, maskRight - maskLeft)}px`;
  #|    mask.style.height = `${isPara ? Math.max(full.height, editorH) : full.height}px`;
  #|    mask.style.background = colors.bg;
  #|  };
  #|  const extractSegmentsFromEditor = (editor, origSpans, defaultSpanIdx) => {
  #|    const raw = [];
  #|    const pushSeg = (spanIdx, txt) => {
  #|      if (!txt) return;
  #|      if (raw.length > 0 && raw[raw.length - 1].span_index === spanIdx) {
  #|        raw[raw.length - 1].text += txt;
  #|      } else {
  #|        raw.push({ span_index: spanIdx, text: txt });
  #|      }
  #|    };
  #|    const walk = (node, activeSpanIdx) => {
  #|      if (node.nodeType === Node.TEXT_NODE) {
  #|        pushSeg(activeSpanIdx, node.nodeValue || "");
  #|        return;
  #|      }
  #|      if (node.nodeType !== Node.ELEMENT_NODE) return;
  #|      const el = node;
  #|      if (el.tagName === "BR") return;
  #|      let nextIdx = activeSpanIdx;
  #|      if (el.dataset && typeof el.dataset.pdfSpanIdx === "string") {
  #|        const parsed = Number.parseInt(el.dataset.pdfSpanIdx, 10);
  #|        if (Number.isInteger(parsed) && parsed >= 0) nextIdx = parsed;
  #|      }
  #|      for (const child of Array.from(el.childNodes)) {
  #|        walk(child, nextIdx);
  #|      }
  #|    };
  #|    walk(editor, defaultSpanIdx);
  #|    // Reconcile against `origSpans` so completely emptied spans still keep
  #|    // their ordered slot `{ span_index: k, text: "" }` for surgical single-line
  #|    // deletion when the remaining spans are in monotonically increasing order.
  #|    if (origSpans.length > 0) {
  #|      let monotonic = true;
  #|      let prevIdx = -1;
  #|      for (const seg of raw) {
  #|        if (typeof seg.span_index !== "number" || seg.span_index <= prevIdx || seg.span_index >= origSpans.length) {
  #|          monotonic = false;
  #|          break;
  #|        }
  #|        prevIdx = seg.span_index;
  #|      }
  #|      if (monotonic) {
  #|        const byIdx = new Map(raw.map(s => [s.span_index, s.text]));
  #|        return origSpans.map(sp => ({
  #|          span_index: sp.span_index,
  #|          text: byIdx.get(sp.span_index) || "",
  #|        }));
  #|      }
  #|    }
  #|    return raw;
  #|  };
  #|  const placeCaretAtPoint = (editor, clickPt) => {
  #|    const sel = window.getSelection?.();
  #|    if (!sel) return;
  #|    if (clickPt && typeof clickPt.x === "number" && typeof clickPt.y === "number") {
  #|      let range = null;
  #|      if (typeof document.caretRangeFromPoint === "function") {
  #|        try {
  #|          range = document.caretRangeFromPoint(clickPt.x, clickPt.y);
  #|        } catch {}
  #|      } else if (typeof document.caretPositionFromPoint === "function") {
  #|        try {
  #|          const pos = document.caretPositionFromPoint(clickPt.x, clickPt.y);
  #|          if (pos && pos.offsetNode) {
  #|            range = document.createRange();
  #|            range.setStart(pos.offsetNode, pos.offset);
  #|            range.collapse(true);
  #|          }
  #|        } catch {}
  #|      }
  #|      if (range && editor.contains(range.startContainer)) {
  #|        sel.removeAllRanges();
  #|        sel.addRange(range);
  #|        return;
  #|      }
  #|    }
  #|    const all = document.createRange();
  #|    all.selectNodeContents(editor);
  #|    sel.removeAllRanges();
  #|    sel.addRange(all);
  #|  };
  #|  let activeInput = null;
  #|  const editorHasUnsavedChange = (st) => {
  #|    if (!st || !st.el) return false;
  #|    const segs = extractSegmentsFromEditor(st.el, st.origSpans, st.defaultSpanIdx);
  #|    const fullText = segs.map(s => s.text).join("");
  #|    if (fullText !== st.line.text) return true;
  #|    if (segs.length !== st.origSpans.length) return true;
  #|    for (let i = 0; i < segs.length; i++) {
  #|      if (segs[i].text !== st.origSpans[i].text) return true;
  #|    }
  #|    return false;
  #|  };
  #|  const layoutBoxes = () => {
  #|    if (disposed) return;
  #|    const session = host.__officeViewerPdf;
  #|    const viewer = session?.viewer;
  #|    if (!viewer) return;
  #|    const pages = host.querySelectorAll(".pdfViewer .page[data-page-number]");
  #|    for (const pageEl of pages) {
  #|      const pageNum = Number.parseInt(pageEl.dataset.pageNumber || "", 10);
  #|      if (!Number.isInteger(pageNum) || pageNum < 1) continue;
  #|      const pageView = viewer.getPageView?.(pageNum - 1);
  #|      const viewport = pageView?.viewport;
  #|      if (!viewport || typeof viewport.convertToViewportPoint !== "function") continue;
  #|      let layer = pageEl.querySelector(":scope > .pdf-inplace-edit-layer");
  #|      if (!layer) {
  #|        layer = document.createElement("div");
  #|        layer.className = "pdf-inplace-edit-layer";
  #|        pageEl.appendChild(layer);
  #|      }
  #|      bindEditLayerIsolation(layer);
  #|      const pageLines = byPage.get(pageNum) || [];
  #|      const seen = new Set();
  #|      for (let pageLineIndex = 0; pageLineIndex < pageLines.length; pageLineIndex++) {
  #|        const line = pageLines[pageLineIndex];
  #|        seen.add(line.line_id);
  #|        const geom = computeLineGeometry(pageEl, viewport, line);
  #|        const { trimmed } = geom;
  #|        let box = layer.querySelector(`[data-pdf-edit-line="${CSS.escape(line.line_id)}"]`);
  #|        if (!box) {
  #|          box = document.createElement("button");
  #|          box.type = "button";
  #|          box.dataset.pdfEditLine = line.line_id;
  #|          box.dataset.pdfEditPage = String(line.page);
  #|          layer.appendChild(box);
  #|        }
  #|        box.className = line.editable ? "pdf-inplace-line-box" : "pdf-inplace-line-box readonly";
  #|        box.disabled = !line.editable || isBusy();
  #|        box.title = line.editable ? line.text : readonlyLabel;
  #|        box.setAttribute("aria-label", line.editable ? `${editLabel}: ${line.text}` : `${readonlyLabel}: ${line.text}`);
  #|        box.style.left = `${trimmed.left - 1}px`;
  #|        box.style.top = `${trimmed.top - 0.5}px`;
  #|        box.style.width = `${trimmed.width + 2}px`;
  #|        box.style.height = `${trimmed.height + 1}px`;
  #|        box.onpointerdown = line.editable ? (ev) => {
  #|          ev.stopPropagation();
  #|          if (disposed || isBusy()) return;
  #|          if (activeInput && activeInput.line.line_id !== line.line_id && editorHasUnsavedChange(activeInput)) {
  #|            host.__openSeekPdfPendingEditTarget = {
  #|              page: line.page,
  #|              pageLineIndex,
  #|              prevText: line.text,
  #|              clickPt: ev.clientX > 0 || ev.clientY > 0 ? { x: ev.clientX, y: ev.clientY } : null,
  #|            };
  #|          }
  #|        } : null;
  #|        box.onclick = line.editable ? (ev) => {
  #|          ev.preventDefault();
  #|          ev.stopPropagation();
  #|          if (disposed || isBusy()) return;
  #|          const clickPt = ev.detail > 0 ? { x: ev.clientX, y: ev.clientY } : null;
  #|          const latestGeom = computeLineGeometry(pageEl, viewport, line);
  #|          openInlineEditor(pageEl, layer, box, line, latestGeom, clickPt);
  #|        } : null;
  #|        if (activeInput && activeInput.line.line_id === line.line_id && activeInput.el.isConnected) {
  #|          activeInput.geom = geom;
  #|          applyEditorMetrics(pageEl, layer, geom, line, activeInput.el, activeInput.mask, activeInput.colors, false);
  #|        }
  #|      }
  #|      for (const child of Array.from(layer.querySelectorAll("[data-pdf-edit-line]"))) {
  #|        if (!seen.has(child.dataset.pdfEditLine)) safeRemove(child);
  #|      }
  #|    }
  #|  };
  #|  const closeActiveInput = (restoreFocus, keepAsHotSwapPreview = false) => {
  #|    if (!activeInput) return;
  #|    const prev = activeInput;
  #|    activeInput = null;
  #|    prev.cancel();
  #|    if (keepAsHotSwapPreview && prev.el.classList.contains("saving")) {
  #|      delete prev.el.dataset.pdfEditInput;
  #|      prev.el.removeAttribute("aria-label");
  #|      prev.el.contentEditable = "false";
  #|      prev.el.classList.add("pdf-inplace-hot-swap-preview");
  #|      prev.mask.classList.add("pdf-inplace-hot-swap-preview");
  #|      return;
  #|    }
  #|    safeRemove(prev.mask);
  #|    safeRemove(prev.el);
  #|    if (prev.box.isConnected) {
  #|      prev.box.style.visibility = "";
  #|      if (restoreFocus && !disposed) prev.box.focus({ preventScroll: true });
  #|    }
  #|  };
  #|  const openInlineEditor = (pageEl, layer, box, line, initialGeom, clickPt) => {
  #|    if (disposed || isBusy()) return;
  #|    if (activeInput && activeInput.line.line_id === line.line_id) return;
  #|    closeActiveInput(false);
  #|    try {
  #|      window.getSelection?.()?.removeAllRanges?.();
  #|    } catch {}
  #|    const colors = sampleLineColors(
  #|      pageEl,
  #|      initialGeom.full.left,
  #|      initialGeom.full.top,
  #|      initialGeom.full.width,
  #|      initialGeom.full.height,
  #|      initialGeom.typo.textColor,
  #|    );
  #|    const mask = document.createElement("div");
  #|    // Until the text changes, keep the PDF's own rendering visible: the mask
  #|    // stays hidden and the editor text is transparent, leaving only the caret
  #|    // and selection on top of the page. A second renderer never matches PDF.js
  #|    // pixel for pixel, so it is shown only once there is new text to show.
  #|    mask.className = "pdf-inplace-edit-mask pdf-inplace-pristine";
  #|    const editor = document.createElement("div");
  #|    editor.contentEditable = "true";
  #|    editor.setAttribute("role", "textbox");
  #|    editor.className = line.is_multiline_paragraph
  #|      ? "pdf-inplace-edit-input paragraph pdf-inplace-pristine"
  #|      : "pdf-inplace-edit-input pdf-inplace-pristine";
  #|    editor.dataset.pdfEditInput = line.line_id;
  #|    editor.spellcheck = false;
  #|    editor.setAttribute("aria-label", editLabel);
  #|    const origSpans = initialGeom.spans;
  #|    const domSpan = dominantProseSpan(origSpans, line);
  #|    const defaultSpanIdx = typeof domSpan?.span_index === "number" ? domSpan.span_index : 0;
  #|    let prevLineIndex = null;
  #|    for (const sp of origSpans) {
  #|      // Mirror the PDF's own line breaks while the text is unchanged, so the
  #|      // transparent editor's caret lines up with the glyphs on the page.
  #|      if (line.is_multiline_paragraph && prevLineIndex !== null && sp.line_index !== prevLineIndex) {
  #|        const br = document.createElement("br");
  #|        br.dataset.pdfPristineBreak = "true";
  #|        editor.appendChild(br);
  #|      }
  #|      prevLineIndex = sp.line_index;
  #|      const spanEl = document.createElement("span");
  #|      spanEl.className = "pdf-inplace-rich-span";
  #|      spanEl.dataset.pdfSpanIdx = String(sp.span_index);
  #|      spanEl.textContent = sp.text || "";
  #|      editor.appendChild(spanEl);
  #|    }
  #|    box.style.visibility = "hidden";
  #|    let composing = false;
  #|    let finished = false;
  #|    const state = {
  #|      line,
  #|      box,
  #|      el: editor,
  #|      mask,
  #|      colors,
  #|      geom: initialGeom,
  #|      origSpans,
  #|      defaultSpanIdx,
  #|      cancel: () => { finished = true; },
  #|    };
  #|    const syncMetrics = (isInit = false) => {
  #|      applyEditorMetrics(pageEl, layer, state.geom, line, editor, mask, state.colors, isInit);
  #|    };
  #|    const commit = () => {
  #|      if (disposed || finished) return;
  #|      finished = true;
  #|      const segments = extractSegmentsFromEditor(editor, origSpans, defaultSpanIdx);
  #|      const nextText = segments.map(s => s.text).join("");
  #|      let anySpanChanged = nextText !== line.text || segments.length !== origSpans.length;
  #|      if (!anySpanChanged) {
  #|        for (let i = 0; i < segments.length; i++) {
  #|          if (segments[i].text !== origSpans[i].text) {
  #|            anySpanChanged = true;
  #|            break;
  #|          }
  #|        }
  #|      }
  #|      if (!anySpanChanged) {
  #|        delete host.__openSeekPdfPendingEditTarget;
  #|        closeActiveInput(true);
  #|        return;
  #|      }
  #|      setCommittingState(true);
  #|      editor.contentEditable = "false";
  #|      editor.tabIndex = -1;
  #|      editor.classList.add("saving");
  #|      const payload = {
  #|        page: line.page,
  #|        line_id: line.line_id,
  #|        line_ids: Array.isArray(line.line_ids) && line.line_ids.length > 0 ? line.line_ids : [line.line_id],
  #|        expected_text: line.text,
  #|        expected_line_texts: Array.isArray(line.expected_line_texts) && line.expected_line_texts.length > 0 ? line.expected_line_texts : [line.text],
  #|        replacement_text: nextText,
  #|        segments,
  #|        wrap_width_user: line.is_multiline_paragraph ? line.wrap_width_user : null,
  #|        line_leading_user: line.is_multiline_paragraph ? line.line_leading_user : null,
  #|      };
  #|      onCommitJson(JSON.stringify(payload));
  #|    };
  #|    const reveal = () => {
  #|      if (!editor.classList.contains("pdf-inplace-pristine")) return;
  #|      editor.classList.remove("pdf-inplace-pristine");
  #|      mask.classList.remove("pdf-inplace-pristine");
  #|    };
  #|    // Drop the mirrored PDF line breaks once text changes so the paragraph
  #|    // wraps live. Never mutate the DOM in the middle of an IME composition.
  #|    const dropPristineBreaks = () => {
  #|      if (composing) return;
  #|      for (const br of Array.from(editor.querySelectorAll("br[data-pdf-pristine-break]"))) br.remove();
  #|    };
  #|    editor.addEventListener("beforeinput", reveal);
  #|    editor.addEventListener("compositionstart", () => { composing = true; reveal(); });
  #|    editor.addEventListener("compositionend", () => { composing = false; dropPristineBreaks(); syncMetrics(false); });
  #|    editor.addEventListener("input", () => { reveal(); dropPristineBreaks(); syncMetrics(false); });
  #|    editor.addEventListener("paste", (ev) => {
  #|      ev.preventDefault();
  #|      const text = (ev.clipboardData?.getData("text/plain") || "").replace(/\r?\n+/g, " ");
  #|      if (!text) return;
  #|      const sel = window.getSelection?.();
  #|      if (sel && sel.rangeCount > 0 && editor.contains(sel.anchorNode)) {
  #|        reveal();
  #|        const range = sel.getRangeAt(0);
  #|        range.deleteContents();
  #|        const tn = document.createTextNode(text);
  #|        range.insertNode(tn);
  #|        range.setStartAfter(tn);
  #|        range.collapse(true);
  #|        sel.removeAllRanges();
  #|        sel.addRange(range);
  #|        dropPristineBreaks();
  #|        syncMetrics(false);
  #|      }
  #|    });
  #|    editor.addEventListener("keydown", (ev) => {
  #|      ev.stopPropagation();
  #|      if (ev.key === "Enter") {
  #|        if (composing || ev.isComposing || ev.keyCode === 229) return;
  #|        ev.preventDefault();
  #|        delete host.__openSeekPdfPendingEditTarget;
  #|        commit();
  #|      } else if (ev.key === "Escape") {
  #|        if (composing || ev.isComposing || ev.keyCode === 229) return;
  #|        ev.preventDefault();
  #|        finished = true;
  #|        delete host.__openSeekPdfPendingEditTarget;
  #|        closeActiveInput(true);
  #|      }
  #|    });
  #|    editor.addEventListener("blur", () => {
  #|      if (disposed || finished) return;
  #|      commit();
  #|    });
  #|    layer.appendChild(mask);
  #|    layer.appendChild(editor);
  #|    activeInput = state;
  #|    syncMetrics(true);
  #|    editor.focus({ preventScroll: true });
  #|    placeCaretAtPoint(editor, clickPt);
  #|  };
  #|  const runHistory = (kind) => {
  #|    if (kind === "redo") onRedo();
  #|    else onUndo();
  #|  };
  #|  // An undo/redo pressed while a save is in flight runs once the save and
  #|  // page hot swap settle; a failed save discards it (clear_pdf_pending_edit_target).
  #|  const flushPendingHistory = () => {
  #|    if (disposed || isBusy() || activeInput) return false;
  #|    const kind = host.__openSeekPdfPendingHistory;
  #|    if (!kind) return false;
  #|    delete host.__openSeekPdfPendingHistory;
  #|    delete host.__openSeekPdfPendingEditTarget;
  #|    runHistory(kind);
  #|    return true;
  #|  };
  #|  const onWindowKeyDown = (ev) => {
  #|    if (disposed) return;
  #|    if (!isBusy() && activeInput) return;
  #|    const tgt = ev.target;
  #|    if (tgt instanceof Element) {
  #|      if (tgt.tagName === "INPUT" || tgt.tagName === "TEXTAREA" || tgt.closest('[contenteditable="true"]')) {
  #|        return;
  #|      }
  #|    }
  #|    if (!(ev.metaKey || ev.ctrlKey) || ev.altKey) return;
  #|    const k = (ev.key || "").toLowerCase();
  #|    let kind = null;
  #|    if (k === "z" && ev.shiftKey) kind = "redo";
  #|    else if (k === "y" && ev.ctrlKey && !ev.metaKey && !ev.shiftKey) kind = "redo";
  #|    else if (k === "z" && !ev.shiftKey) kind = "undo";
  #|    if (!kind) return;
  #|    ev.preventDefault();
  #|    if (isBusy()) {
  #|      host.__openSeekPdfPendingHistory = kind;
  #|      return;
  #|    }
  #|    runHistory(kind);
  #|  };
  #|  // Capture phase: the edit layer stops keydown bubbling, and closing an
  #|  // editor (Escape or an unchanged commit) returns focus to its line box.
  #|  window.addEventListener("keydown", onWindowKeyDown, true);
  #|  let frame = 0;
  #|  const scheduleLayout = () => {
  #|    if (disposed || frame) return;
  #|    frame = requestAnimationFrame(() => {
  #|      frame = 0;
  #|      layoutBoxes();
  #|    });
  #|  };
  #|  const eventBus = host.__officeViewerPdf?.bus || host.__officeViewerPdf?.eventBus;
  #|  const busEvents = ["pagerendered", "scalechanging", "rotationchanging", "pagesloaded"];
  #|  if (eventBus && typeof eventBus.on === "function") {
  #|    for (const name of busEvents) eventBus.on(name, scheduleLayout);
  #|  }
  #|  let observer = null;
  #|  const pdfViewerEl = host.querySelector(".pdfViewer");
  #|  if (pdfViewerEl && typeof MutationObserver === "function") {
  #|    observer = new MutationObserver((records) => {
  #|      if (disposed) return;
  #|      for (const rec of records) {
  #|        if (rec.target instanceof Element && rec.target.closest(".pdf-inplace-edit-layer")) continue;
  #|        scheduleLayout();
  #|        return;
  #|      }
  #|    });
  #|    observer.observe(pdfViewerEl, { childList: true, subtree: true });
  #|  }
  #|  const flushPendingEditTarget = () => {
  #|    if (disposed || isBusy() || !host.__openSeekPdfPendingEditTarget) return;
  #|    const target = host.__openSeekPdfPendingEditTarget;
  #|    delete host.__openSeekPdfPendingEditTarget;
  #|    const pageLines = byPage.get(target.page) || [];
  #|    let nextLine = pageLines.find(l => l.editable && l.text === target.prevText);
  #|    if (!nextLine && target.pageLineIndex >= 0 && target.pageLineIndex < pageLines.length) {
  #|      const candidate = pageLines[target.pageLineIndex];
  #|      if (candidate?.editable) nextLine = candidate;
  #|    }
  #|    if (nextLine) {
  #|      const pageEl = host.querySelector(`.pdfViewer .page[data-page-number="${target.page}"]`);
  #|      const layer = pageEl?.querySelector(":scope > .pdf-inplace-edit-layer");
  #|      const box = layer?.querySelector(`[data-pdf-edit-line="${CSS.escape(nextLine.line_id)}"]`);
  #|      const session = host.__officeViewerPdf;
  #|      const pageView = session?.viewer?.getPageView?.(target.page - 1);
  #|      const viewport = pageView?.viewport;
  #|      if (pageEl && layer && box && viewport && typeof viewport.convertToViewportPoint === "function") {
  #|        const geom = computeLineGeometry(pageEl, viewport, nextLine);
  #|        openInlineEditor(pageEl, layer, box, nextLine, geom, target.clickPt || null);
  #|      }
  #|    }
  #|  };
  #|  const flushPending = () => {
  #|    if (!flushPendingHistory()) flushPendingEditTarget();
  #|  };
  #|  host.__openSeekPdfTextEditRelayout = layoutBoxes;
  #|  host.__openSeekPdfTextEditFlushPending = flushPending;
  #|  host.__openSeekPdfTextEditDispose = (removeDom = true) => {
  #|    disposed = true;
  #|    window.removeEventListener("keydown", onWindowKeyDown, true);
  #|    if (frame) cancelAnimationFrame(frame);
  #|    frame = 0;
  #|    if (eventBus && typeof eventBus.off === "function") {
  #|      for (const name of busEvents) eventBus.off(name, scheduleLayout);
  #|    }
  #|    if (observer) observer.disconnect();
  #|    if (host.__openSeekPdfTextEditRelayout === layoutBoxes) {
  #|      delete host.__openSeekPdfTextEditRelayout;
  #|    }
  #|    if (host.__openSeekPdfTextEditFlushPending === flushPending) {
  #|      delete host.__openSeekPdfTextEditFlushPending;
  #|    }
  #|    const keepPreview = !removeDom && Boolean(host.__openSeekPdfHotSwapping);
  #|    closeActiveInput(false, keepPreview);
  #|    if (removeDom) {
  #|      delete host.dataset.pdfEditMode;
  #|      delete host.__openSeekPdfPendingEditTarget;
  #|      delete host.__openSeekPdfPendingHistory;
  #|      delete host.__openSeekPdfHotSwapping;
  #|      for (const layer of Array.from(host.querySelectorAll(".pdf-inplace-edit-layer"))) {
  #|        safeRemove(layer);
  #|      }
  #|    } else {
  #|      for (const staleInput of Array.from(host.querySelectorAll(".pdf-inplace-edit-input:not(.pdf-inplace-hot-swap-preview)"))) {
  #|        safeRemove(staleInput);
  #|      }
  #|      for (const staleMask of Array.from(host.querySelectorAll(".pdf-inplace-edit-mask:not(.pdf-inplace-hot-swap-preview)"))) {
  #|        safeRemove(staleMask);
  #|      }
  #|      if (!keepPreview) {
  #|        for (const el of Array.from(host.querySelectorAll(".pdf-inplace-hot-swap-preview"))) {
  #|          safeRemove(el);
  #|        }
  #|      }
  #|      for (const box of Array.from(host.querySelectorAll(".pdf-inplace-line-box"))) {
  #|        box.style.visibility = "";
  #|      }
  #|    }
  #|    delete host.__openSeekPdfTextEditDispose;
  #|  };
  #|  layoutBoxes();
  #|  flushPending();
  #|}

///|
extern "js" fn dispose_pdf_text_edit_overlay(surface_id : String) -> Unit =
  #|id => {
  #|  const host = typeof document === "object" ? document.getElementById(id) : null;
  #|  if (host && typeof host.__openSeekPdfTextEditDispose === "function") {
  #|    host.__openSeekPdfTextEditDispose(true);
  #|  } else if (host) {
  #|    delete host.dataset.pdfEditMode;
  #|    delete host.__openSeekPdfTextEditRelayout;
  #|    delete host.__openSeekPdfTextEditFlushPending;
  #|    delete host.__openSeekPdfPendingEditTarget;
  #|    delete host.__openSeekPdfPendingHistory;
  #|    delete host.__openSeekPdfHotSwapping;
  #|    for (const layer of Array.from(host.querySelectorAll(".pdf-inplace-edit-layer"))) {
  #|      if (layer.parentNode) layer.parentNode.removeChild(layer);
  #|    }
  #|  }
  #|}
