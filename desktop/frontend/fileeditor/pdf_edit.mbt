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
fn decode_overlay_edit(
  path : @common.Uri,
  sig : String,
  raw_json : String,
) -> @protocol.EditPdfTextPayload raise {
  guard @json.parse(raw_json) is Object(obj) else { fail("Invalid PDF edit") }
  obj["path"] = Json(path.path)
  obj["expected_sig"] = Json(sig)
  @json.from_json(Json::object(obj))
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
  guard owner is @interop.Host(host) else { return @cmd.none }
  let preview_error = ui(ctx.locale, PdfPreviewFailed)
  @cmd.custom_cmd(
    scheduler => {
      mount_pdf_text_edit_overlay(
        OfficeSurfaceId,
        lines_json,
        saving_line_id,
        edit_label,
        readonly_label,
        preview_error,
        raw => {
          @js.Promise::from_async(() => {
            let edit = decode_overlay_edit(path, sig, raw)
            let reply = @interop.bridge_request(
              host.channel,
              @commands.fs_preview_pdf_text,
              edit,
            )
            match reply {
              PdfTextConflict(..) =>
                @protocol.EditPdfTextReply::PdfTextRefused(
                  message=ui(ctx.locale, PdfEditConflict),
                )
                .to_json()
                .stringify()
              _ => reply.to_json().stringify()
            }
          })
        },
        commit_json => {
          let edit = decode_overlay_edit(path, sig, commit_json) catch {
            _ => return
          }
          scheduler.add(
            dispatch(
              PdfTextEditCommitted(
                owner~,
                epoch~,
                path~,
                sig~,
                generation~,
                page=edit.page,
                line_id=edit.line_id,
                line_ids=edit.line_ids,
                expected_text=edit.expected_text,
                expected_line_texts=edit.expected_line_texts,
                replacement_text=edit.replacement_text,
                segments=edit.segments,
                wrap_width_user=edit.wrap_width_user,
                line_leading_user=edit.line_leading_user,
              ),
            ),
          )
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
        Ok(PdfTextPreview(..)) =>
          recover_pdf_edit_failure(
            dispatch,
            state,
            ctx,
            path,
            sig,
            document,
            is_active,
            PdfPreviewFailed,
          )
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
  preview_error : String,
  preview : (String) -> @js.Promise[String],
  on_commit_json : (String) -> Unit,
  on_undo : () -> Unit,
  on_redo : () -> Unit,
) -> Unit =
  #|(surfaceId, linesJson, savingLineId, editLabel, readonlyLabel, previewError, preview, onCommitJson, onUndo, onRedo) => {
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
  #|  // PDF coordinates drive both hit testing and painting, including page rotation.
  #|  const geometry = (page, viewport) => {
  #|    const sx = page.clientWidth / viewport.width;
  #|    const sy = page.clientHeight / viewport.height;
  #|    const point = (x, y) => {
  #|      const [px, py] = viewport.convertToViewportPoint(x, y);
  #|      return [px * sx, py * sy];
  #|    };
  #|    const rect = (l, b, r, t) => {
  #|      const [x, y] = point(l, b), [xx, yy] = point(r, t);
  #|      return { left: Math.min(x, xx), top: Math.min(y, yy), width: Math.abs(xx-x), height: Math.abs(yy-y) };
  #|    };
  #|    return { rect, viewport };
  #|  };
  #|  const position = (el, rect) => {
  #|    for (const key of ["left", "top", "width", "height"]) el.style[key] = rect[key] + "px";
  #|  };
  #|  const bounds = (geom, line) => geom.rect(line.trimmed_min_x, line.trimmed_min_y, line.trimmed_max_x, line.trimmed_max_y);
  #|  // New text keeps the style at the insertion point. Keep empty span slots
  #|  // because pdflite uses the original indices to identify unchanged runs.
  #|  const replaceRange = (segments, start, end, inserted) => {
  #|    let offset = 0;
  #|    let placed = false;
  #|    for (const segment of segments) {
  #|      const text = segment.text;
  #|      const next = offset + text.length;
  #|      if (start <= next && end >= offset) {
  #|        const prefix = text.slice(0, Math.max(0, start - offset));
  #|        const suffix = text.slice(Math.max(0, end - offset));
  #|        const here = !placed && (start < next || start === end || segment === segments.at(-1));
  #|        segment.text = prefix + (here ? inserted : "") + suffix;
  #|        placed ||= here;
  #|      }
  #|      offset = next;
  #|    }
  #|  };
  #|  const inputSegments = (segments, value, caret) => {
  #|    const old = segments.map(s => s.text).join("");
  #|    let start = 0, end = old.length, stop = value.length;
  #|    while (start < caret && start < end && old[start] === value[start]) start++;
  #|    while (end > start && stop > start && old[end-1] === value[stop-1]) { end--; stop--; }
  #|    replaceRange(segments, start, end, value.slice(start, stop));
  #|  };
  #|  // Runs in a reflowed preview may omit a wrap space or include a synthetic
  #|  // one. Map their glyph boundaries back to the textarea's UTF-16 offsets.
  #|  const caretLayout = (block, text, geom) => {
  #|    const stops = [];
  #|    let offset = 0;
  #|    for (const span of block.spans) {
  #|      const offsets = [offset];
  #|      for (const char of span.text) {
  #|        if (!/\s/u.test(char)) {
  #|          while (/\s/u.test(text[offset] || "")) offset++;
  #|          offsets[offsets.length-1] = offset;
  #|        }
  #|        if (text.startsWith(char, offset)) offset += char.length;
  #|        if (char.length === 2) offsets.push(offset);
  #|        offsets.push(offset);
  #|      }
  #|      for (const [k, x] of span.carets) {
  #|        const rect = geom.rect(x, span.min_y, x, span.max_y);
  #|        const horizontal = geom.viewport.rotation % 180 !== 0;
  #|        if (horizontal) rect.height = 1.5;
  #|        else rect.width = 1.5;
  #|        stops.push({ ...rect, index: offsets[k], row: span.line_index, x, span });
  #|      }
  #|    }
  #|    return stops;
  #|  };
  #|  const distance = (r, x, y) =>
  #|    Math.hypot(Math.max(r.left-x, 0, x-r.left-r.width), Math.max(r.top-y, 0, y-r.top-r.height));
  #|  const nearest = (list, score) => list.reduce((a,b) => score(a) <= score(b) ? a : b);
  #|  let activeInput = null;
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
  #|        const geom = geometry(pageEl, viewport);
  #|        const trimmed = bounds(geom, line);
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
  #|          if (activeInput && activeInput.line !== line && activeInput.el.value !== activeInput.line.text) {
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
  #|          const latestGeom = geometry(pageEl, viewport);
  #|          openInlineEditor(pageEl, layer, box, line, latestGeom, clickPt);
  #|        } : null;
  #|        if (activeInput?.line === line && activeInput.el.isConnected) {
  #|          activeInput.relayout(geom);
  #|        }
  #|      }
  #|      for (const child of Array.from(layer.querySelectorAll("[data-pdf-edit-line]"))) {
  #|        if (!seen.has(child.dataset.pdfEditLine)) child.remove();
  #|      }
  #|    }
  #|  };
  #|  const closeActiveInput = (restoreFocus, keepPreview = false) => {
  #|    const active = activeInput;
  #|    if (!active) return;
  #|    activeInput = null;
  #|    active.close(keepPreview);
  #|    active.box.style.visibility = "";
  #|    if (restoreFocus && !disposed) active.box.focus({ preventScroll: true });
  #|  };
  #|  const openInlineEditor = (pageEl, layer, box, line, geom, clickPt) => {
  #|    if (disposed || isBusy() || activeInput?.line === line) return;
  #|    closeActiveInput(false);
  #|    const segments = line.spans.map(({ span_index, text }) => ({ span_index, text }));
  #|    const editor = document.createElement("textarea");
  #|    editor.className = "pdf-inplace-edit-input";
  #|    editor.dataset.pdfEditInput = line.line_id;
  #|    editor.setAttribute("aria-label", editLabel);
  #|    editor.spellcheck = false;
  #|    editor.wrap = "off";
  #|    editor.value = line.text;
  #|    const frame = document.createElement("div");
  #|    frame.className = "pdf-inplace-frame";
  #|    const feedback = document.createElement("div");
  #|    feedback.className = "pdf-inplace-feedback";
  #|    feedback.setAttribute("role", "status");
  #|    const marks = document.createElement("div");
  #|    marks.className = "pdf-inplace-marks";
  #|    let canvas = document.createElement("canvas");
  #|    canvas.className = "pdf-inplace-preview";
  #|    canvas.hidden = true;
  #|    layer.append(canvas, frame, marks, feedback, editor);
  #|    box.style.visibility = "hidden";
  #|    let block = line, rendered = line.text;
  #|    let stops = [], composing = false, finished = false;
  #|    let revision = 0, queued = false, busy = false, timer;
  #|    let worker, renderTask, preferredRow;
  #|    // Start the PDF.js worker while the user positions the cursor.
  #|    const pdfModule = import(new URL("/assets/vendor/pdfjs/build/pdf.js", document.baseURI).href)
  #|      .then(async pdfjs => {
  #|        if (finished) return;
  #|        const pending = new pdfjs.PDFWorker();
  #|        // Escape or a quick commit can close the editor during the worker
  #|        // handshake. PDF.js rejects its startup promise if destroyed early.
  #|        await pending.promise;
  #|        if (finished) {
  #|          pending.destroy();
  #|          return;
  #|        }
  #|        worker = pending;
  #|        return pdfjs;
  #|      });
  #|    pdfModule.catch(() => { if (!finished) feedback.textContent = previewError; });
  #|    const payload = () => JSON.stringify({
  #|      page: line.page, line_id: line.line_id, line_ids: line.line_ids,
  #|      expected_text: line.text, expected_line_texts: line.expected_line_texts,
  #|      replacement_text: editor.value, segments,
  #|      wrap_width_user: line.is_multiline_paragraph ? line.wrap_width_user : null,
  #|      line_leading_user: line.is_multiline_paragraph ? line.line_leading_user : null,
  #|    });
  #|    const focusOffset = () => editor.selectionDirection === "backward" ? editor.selectionStart : editor.selectionEnd;
  #|    // Two visual rows can share one logical offset at a soft wrap.
  #|    const stopAt = index => nearest(stops, s =>
  #|      Math.abs(s.index - index) * 2 + (s.row === preferredRow ? 0 : 1));
  #|    const paintSelection = () => {
  #|      if (finished || !stops.length) return;
  #|      const caret = stopAt(focusOffset());
  #|      editor.style.left = caret.left + "px";
  #|      editor.style.top = caret.top + "px";
  #|      editor.style.height = caret.height + "px";
  #|      feedback.style.left = caret.left + "px";
  #|      feedback.style.top = caret.top + caret.height + "px";
  #|      marks.replaceChildren();
  #|      const mark = (rect, cls) => {
  #|        const el = document.createElement("div");
  #|        el.className = cls;
  #|        position(el, rect);
  #|        marks.appendChild(el);
  #|      };
  #|      const { selectionStart: start, selectionEnd: end } = editor;
  #|      if (start === end || rendered !== editor.value) {
  #|        mark(caret, "pdf-inplace-caret");
  #|        return;
  #|      }
  #|      for (let i = 1; i < stops.length; i++) {
  #|        const a = stops[i-1], b = stops[i];
  #|        if (a.span !== b.span || a.index >= end || b.index <= start) continue;
  #|        mark(geom.rect(a.x, a.span.min_y, b.x, a.span.max_y), "pdf-inplace-selection");
  #|      }
  #|    };
  #|    const layout = () => {
  #|      stops = caretLayout(block, rendered, geom);
  #|      const rect = bounds(geom, block);
  #|      position(frame, rect);
  #|      paintSelection();
  #|    };
  #|    const hit = pt => {
  #|      const r = layer.getBoundingClientRect();
  #|      const x = (pt.x - r.left) * layer.clientWidth / r.width;
  #|      const y = (pt.y - r.top) * layer.clientHeight / r.height;
  #|      const stop = nearest(stops, s => distance(s, x, y));
  #|      preferredRow = stop.row;
  #|      return stop.index;
  #|    };
  #|    const select = (from, to) => {
  #|      editor.setSelectionRange(Math.min(from, to), Math.max(from, to), from > to ? "backward" : "forward");
  #|      paintSelection();
  #|    };
  #|    let anchor;
  #|    frame.onpointerdown = ev => {
  #|      ev.preventDefault();
  #|      if (finished || composing) return;
  #|      frame.setPointerCapture(ev.pointerId);
  #|      const at = hit(ev);
  #|      anchor = ev.shiftKey ? (editor.selectionDirection === "backward" ? editor.selectionEnd : editor.selectionStart) : at;
  #|      select(anchor, at);
  #|    };
  #|    frame.onpointermove = ev => {
  #|      if (frame.hasPointerCapture(ev.pointerId)) select(anchor, hit(ev));
  #|    };
  #|    frame.ondblclick = ev => {
  #|      const at = hit(ev);
  #|      const word = new Intl.Segmenter(undefined, {granularity:"word"}).segment(editor.value).containing(at);
  #|      if (word) select(word.index, word.index + word.segment.length);
  #|    };
  #|    editor.addEventListener("selectionchange", paintSelection);
  #|    editor.addEventListener("select", paintSelection);
  #|    // One in-flight page, one pending draft. Render off screen and publish
  #|    // the pixels and their matching caret map together, only for the latest edit.
  #|    const render = async () => {
  #|      if (busy || finished || !queued) return;
  #|      queued = false;
  #|      busy = true;
  #|      const seq = revision;
  #|      const current = () => !finished && seq === revision && layer.isConnected;
  #|      const text = editor.value;
  #|      let task;
  #|      try {
  #|        const reply = JSON.parse(await preview(payload()));
  #|        if (!current()) return;
  #|        if (reply.kind !== "preview") {
  #|          feedback.textContent = reply.message || previewError;
  #|          return;
  #|        }
  #|        const pdfjs = await pdfModule;
  #|        if (!current()) return;
  #|        const asset = name => new URL("/assets/vendor/pdfjs/" + name + "/", document.baseURI).href;
  #|        task = pdfjs.getDocument({
  #|          worker, data: Uint8Array.from(atob(reply.data_base64), c => c.charCodeAt(0)),
  #|          cMapUrl: asset("cmaps"), cMapPacked: true, standardFontDataUrl: asset("standard_fonts"),
  #|          wasmUrl: asset("wasm"), iccUrl: asset("iccs"), isEvalSupported: false, enableXfa: false,
  #|        });
  #|        const doc = await task.promise;
  #|        const page = await doc.getPage(1);
  #|        if (!current()) return;
  #|        const source = pageEl.querySelector(".canvasWrapper canvas:not(.hiddenCanvasElement)");
  #|        const next = document.createElement("canvas");
  #|        next.width = source.width;
  #|        next.height = source.height;
  #|        const viewport = geom.viewport;
  #|        renderTask = page.render({ canvasContext: next.getContext("2d"), viewport,
  #|          transform: [next.width / viewport.width, 0, 0, next.height / viewport.height, 0, 0] });
  #|        await renderTask.promise;
  #|        if (!current()) return;
  #|        next.className = canvas.className;
  #|        canvas.replaceWith(next);
  #|        canvas = next;
  #|        rendered = text;
  #|        const candidates = reply.lines.filter(b => b.spans.length);
  #|        block = text.trim() && candidates.length ? nearest(candidates, b =>
  #|          Math.hypot(b.baseline_x - line.baseline_x, b.baseline_y - line.baseline_y)) : line;
  #|        feedback.textContent = "";
  #|        layout();
  #|      } catch (err) {
  #|        if (current()) feedback.textContent = previewError;
  #|      } finally {
  #|        renderTask = null;
  #|        if (task) await task.destroy();
  #|        busy = false;
  #|        if (finished) worker?.destroy();
  #|        else if (queued) render();
  #|      }
  #|    };
  #|    const schedulePreview = () => {
  #|      revision++;
  #|      renderTask?.cancel();
  #|      clearTimeout(timer);
  #|      queued = false;
  #|      if (composing) return;
  #|      feedback.textContent = "";
  #|      if (editor.value === line.text) {
  #|        canvas.hidden = true;
  #|        block = line;
  #|        rendered = line.text;
  #|        layout();
  #|        return;
  #|      }
  #|      queued = true;
  #|      timer = setTimeout(render, 16);
  #|    };
  #|    const close = keepPreview => {
  #|      finished = true;
  #|      queued = false;
  #|      clearTimeout(timer);
  #|      renderTask?.cancel();
  #|      if (!busy) worker?.destroy();
  #|      editor.remove();
  #|      frame.remove();
  #|      marks.remove();
  #|      feedback.remove();
  #|      if (keepPreview && !canvas.hidden) canvas.classList.add("pdf-inplace-hot-swap-preview");
  #|      else canvas.remove();
  #|    };
  #|    const commit = () => {
  #|      if (disposed || finished) return;
  #|      if (editor.value === line.text) {
  #|        delete host.__openSeekPdfPendingEditTarget;
  #|        closeActiveInput(true);
  #|        return;
  #|      }
  #|      finished = true;
  #|      clearTimeout(timer);
  #|      setCommittingState(true);
  #|      editor.readOnly = true;
  #|      editor.tabIndex = -1;
  #|      editor.blur();
  #|      marks.replaceChildren();
  #|      frame.classList.add("saving");
  #|      onCommitJson(payload());
  #|    };
  #|    editor.oncompositionstart = () => { composing = true; schedulePreview(); };
  #|    editor.oncompositionupdate = ev => { feedback.textContent = ev.data; };
  #|    editor.oncompositionend = () => { composing = false; schedulePreview(); };
  #|    editor.oninput = () => {
  #|      inputSegments(segments, editor.value, editor.selectionStart);
  #|      schedulePreview();
  #|    };
  #|    editor.onpaste = ev => {
  #|      ev.preventDefault();
  #|      const text = ev.clipboardData.getData("text/plain").replace(/[\r\n]+/g, " ");
  #|      if (!text) return;
  #|      editor.setRangeText(text, editor.selectionStart, editor.selectionEnd, "end");
  #|      editor.oninput();
  #|    };
  #|    editor.onkeydown = ev => {
  #|      if (composing || ev.isComposing || ev.keyCode === 229) return;
  #|      if (ev.key === "Enter" || ev.key === "Escape") {
  #|        ev.preventDefault();
  #|        delete host.__openSeekPdfPendingEditTarget;
  #|        if (ev.key === "Enter") commit();
  #|        else closeActiveInput(true);
  #|        return;
  #|      }
  #|      if (["ArrowUp", "ArrowDown", "Home", "End"].includes(ev.key) && !ev.metaKey && !ev.ctrlKey) {
  #|        const focus = stopAt(focusOffset());
  #|        const row = focus.row + (ev.key === "ArrowUp" ? -1 : ev.key === "ArrowDown" ? 1 : 0);
  #|        const candidates = stops.filter(s => s.row === row);
  #|        if (!candidates.length) return;
  #|        ev.preventDefault();
  #|        const to = ev.key === "Home" ? candidates[0] : ev.key === "End" ? candidates.at(-1) :
  #|          nearest(candidates, s => Math.abs(s.x - focus.x));
  #|        const from = editor.selectionDirection === "backward" ? editor.selectionEnd : editor.selectionStart;
  #|        preferredRow = to.row;
  #|        select(ev.shiftKey ? from : to.index, to.index);
  #|      }
  #|    };
  #|    editor.onblur = commit;
  #|    activeInput = {
  #|      line, box, el: editor, close,
  #|      relayout(next) {
  #|        const changed = geom.viewport !== next.viewport;
  #|        geom = next;
  #|        layout();
  #|        if (changed && !finished) schedulePreview();
  #|      },
  #|    };
  #|    layout();
  #|    editor.focus({ preventScroll: true });
  #|    if (clickPt) {
  #|      const index = hit(clickPt);
  #|      select(index, index);
  #|    } else select(0, editor.value.length);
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
  #|        const geom = geometry(pageEl, viewport);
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
  #|        layer.remove();
  #|      }
  #|    } else {
  #|      if (!keepPreview) {
  #|        for (const el of Array.from(host.querySelectorAll(".pdf-inplace-hot-swap-preview"))) {
  #|          el.remove();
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
