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
// An external change reloads the viewer. Capture the next open paragraph
// before that reload replaces its input, even if it has not blurred yet.
extern "js" fn active_pdf_draft(surface_id : String) -> String =
  #|id => typeof document === "object" ? document.getElementById(id)?.__openSeekPdfDraft?.() ?? "" : ""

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
            interrupted_draft=if result is Ok(PdfTextConflict(..)) {
              let text = active_pdf_draft(OfficeSurfaceId)
              if text.is_empty() {
                None
              } else {
                Some(text)
              }
            } else {
              None
            },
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
  let pending_json = Json::array(
    [
      for (_, edit) in document.pending_edits => Json::string(edit.line_id)
    ],
  ).stringify()
  let edit_label = ui(ctx.locale, PdfEditTextLineLabel)
  let readonly_label = ui(ctx.locale, PdfEditLineReadOnly)
  guard owner is @interop.Host(host) else { return @cmd.none }
  let preview_error = ui(ctx.locale, PdfPreviewFailed)
  @cmd.custom_cmd(
    scheduler => {
      mount_pdf_text_edit_overlay(
        OfficeSurfaceId,
        lines_json,
        pending_json,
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
        (document.saving_line is None || !document.pending_edits.is_empty()) &&
        has_change else {
        let resync = if dispatch is Some(emit) {
          sync_pdf_edit_mode_command(emit, state, ctx, path, sig, document)
        } else {
          @cmd.none
        }
        return (resync, state)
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
      let queue = document.pending_edits.copy()
      queue.push((generation, payload))
      if document.saving_line is Some(_) {
        return (
          @cmd.none,
          state.with_pdf_document(path, { ..document, pending_edits: queue, }),
        )
      }
      let next_doc = {
        ..document,
        saving_line: Some(line_id),
        pending_edits: queue,
        known_sigs: push_known_pdf_sig(document.known_sigs, sig),
      }
      let next_state = {
        ..state.with_pdf_document(path, next_doc),
        error: None,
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
// A rewrite may renumber content operators, even in another block on the
// same page. Only reuse a queued edit at the same baseline and with the same
// text and span layout. Never choose a target by its array index.
fn rebase_pdf_queue(
  document : PdfDocument,
  lines : Array[@protocol.PdfEditableLine],
  sig : String,
  generation : Int32,
) -> Array[(Int32, @protocol.EditPdfTextPayload)]? {
  if document.pending_edits.length() <= 1 {
    return Some([])
  }
  guard document.text_lines is PdfTextLinesReady(previous) else { return None }
  let result = []
  for (_, edit) in document.pending_edits[1:] {
    guard [
        for l in previous if l.page == edit.page && l.line_id == edit.line_id =>
          l
      ]
      is [old] else {
      return None
    }
    let matches = [
      for l in lines if l.editable &&
      l.page == edit.page &&
      l.text == edit.expected_text &&
      l.baseline_x == old.baseline_x &&
      l.baseline_y == old.baseline_y &&
      l.spans == old.spans => l
    ]
    guard matches is [line] else { return None }
    result.push(
      (
        generation,
        {
          ..edit,
          expected_sig: sig,
          line_id: line.line_id,
          line_ids: line.line_ids,
          expected_line_texts: line.expected_line_texts,
        },
      ),
    )
  }
  Some(result)
}

///|
fn failed_pdf_text(document : PdfDocument, skip : Int32) -> Array[String] {
  let failed = document.failed_edits.copy()
  for i, (_, edit) in document.pending_edits {
    if i >= skip && !failed.contains(edit.replacement_text) {
      failed.push(edit.replacement_text)
    }
  }
  failed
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
      interrupted_draft~,
      result~,
    ) => {
      guard state.owner == Some(owner) &&
        ctx.owner == owner &&
        state.accepts_surface_epoch(ctx, owner, epoch) &&
        state.docs.get(path)
        is Some({ state: TabPdf(document~, sig=cur_sig), .. } as doc) &&
        document.matches_sig(cur_sig, sig) &&
        (
          document.generation == generation ||
          (
            document.pending_edits is [(started, _), ..] &&
            started == generation
          )
        ) else {
        return (@cmd.none, state)
      }
      let is_active = ctx.active_history_diff is None &&
        ctx.active_file == Some(path)
      match result {
        Ok(PdfTextSaved(data_base64~, sig=new_sig, lines=new_lines)) => {
          let new_bytes = @base64.decode(data_base64) catch {
            _ =>
              return recover_pdf_edit_failure(
                dispatch,
                state,
                ctx,
                path,
                sig,
                document,
                is_active,
                PdfPreviewFailed,
              )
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
          let rebased = rebase_pdf_queue(document, new_lines, new_sig, next_gen)
          let pending_edits = rebased.unwrap_or([])
          let failed_edits = if rebased is None {
            failed_pdf_text(document, 1)
          } else if document.pending_edits is [(_, saved), ..] {
            document.failed_edits.filter(text => text != saved.replacement_text)
          } else {
            document.failed_edits
          }
          if pending_edits.is_empty() &&
            !is_active &&
            !ctx.open_files.contains(path) &&
            failed_edits.is_empty() {
            let docs = state.docs.copy()
            docs.remove(path)
            return (@cmd.none, { ..state, docs, })
          }
          let next_doc : PdfDocument = {
            ..document,
            bytes: new_bytes,
            generation: next_gen,
            status: next_status,
            password: "",
            edit_mode: true,
            text_lines: PdfTextLinesReady(new_lines),
            saving_line: pending_edits.get(0).map(item => item.1.line_id),
            pending_edits,
            failed_edits,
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
            error: if rebased is None {
              Some(PdfEditConflict)
            } else {
              None
            },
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
          if pending_edits is [(_, edit), ..] && dispatch is Some(emit) {
            let submit = submit_pdf_text_edit(
              emit,
              owner,
              epoch,
              path,
              new_sig,
              next_gen,
              PdfHistoryEdit,
              edit,
            )
            return (@cmd.batch([cmd, submit]), next_state)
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
          let document = if is_active && interrupted_draft is Some(text) {
            let failed_edits = document.failed_edits.copy()
            failed_edits.push(text)
            { ..document, failed_edits, }
          } else {
            document
          }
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
  let next_doc = {
    ..document,
    saving_line: None,
    pending_edits: [],
    failed_edits: failed_pdf_text(document, 0),
  }
  let next_state = {
    ..state.with_pdf_document(path, next_doc),
    error: Some(failure),
  }
  let clear_pending = after_render_effect(() => {
    clear_pdf_pending_history(OfficeSurfaceId)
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
    @cmd.none
  }
  (cmd, next_state)
}

///|
extern "js" fn clear_pdf_pending_history(surface_id : String) -> Unit =
  #|id => {
  #|  const host = typeof document === "object" ? document.getElementById(id) : null;
  #|  if (!host) return;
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
  #|  const dirty = session.pendingEditPages ??= new Set();
  #|  dirty.add(editedPage);
  #|  let settled = false;
  #|  const clearHotSwapBusy = () => {
  #|    if (settled) return;
  #|    settled = true;
  #|    if (host.__openSeekPdfHotSwapSeq === seq) {
  #|      delete host.__openSeekPdfHotSwapping;
  #|      for (const el of Array.from(host.querySelectorAll(".pdf-inplace-hot-swap-preview"))) {
  #|        if (!el.dataset.pending) el.remove();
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
  #|    let newTask = null, retiredTask;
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
  #|      retiredTask = session.task;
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
  #|      // A later save can supersede this refresh while another page is
  #|      // loading. Carry all affected pages forward to the newest document.
  #|      for (const number of dirty) {
  #|        const pageView = pagesArr[number - 1];
  #|        if (!pageView?.pdfPage) continue;
  #|        const page = number === targetPageNo ? newPage : await newDoc.getPage(number);
  #|        if (session.doc !== newDoc || host.__openSeekPdfHotSwapSeq !== seq) break;
  #|        pageView.pdfPage = page;
  #|        const div = pageView.div;
  #|        const layer = div.querySelector(":scope > .pdf-inplace-edit-layer");
  #|        const wrapper = div.querySelector(".canvasWrapper");
  #|        // PDF.js removes unknown children during reset. Temporarily park
  #|        // the editor in the retained wrapper without interrupting the IME.
  #|        const focused = layer?.contains(document.activeElement) && document.activeElement;
  #|        if (layer && wrapper?.moveBefore) wrapper.moveBefore(layer, null);
  #|        if (focused) focused.dataset.resetting = "true";
  #|        try {
  #|          pageView.reset({ keepCanvasWrapper: true });
  #|        } finally {
  #|          if (layer?.isConnected && div.moveBefore) div.moveBefore(layer, null);
  #|          else if (layer) div.appendChild(layer);
  #|          if (focused) {
  #|            delete focused.dataset.resetting;
  #|            focused.focus({preventScroll:true});
  #|          }
  #|        }
  #|        // draw() transitions to RUNNING synchronously. Give the running
  #|        // page priority or PDF.js may pause it behind a prefetched page.
  #|        const drawing = pageView.draw();
  #|        pageView.renderingQueue?.renderView(pageView);
  #|        await drawing;
  #|      }
  #|      if (host.__openSeekPdfHotSwapSeq === seq) dirty.clear();
  #|    } catch {
  #|      if (host.__openSeekPdfHotSwapSeq !== seq) return;
  #|      newTask?.destroy?.().catch(() => {});
  #|      clearHotSwapBusy();
  #|      if (session.alive && host.__officeViewerPdf === session && host.__openSeekPdfHotSwapSeq === seq) {
  #|        onFallbackReload();
  #|      }
  #|    } finally {
  #|      retiredTask?.destroy?.().catch(() => {});
  #|      clearHotSwapBusy();
  #|    }
  #|  })();
  #|}

///|
extern "js" fn mount_pdf_text_edit_overlay(
  surface_id : String,
  lines_json : String,
  pending_json : String,
  edit_label : String,
  readonly_label : String,
  preview_error : String,
  preview : (String) -> @js.Promise[String],
  on_commit_json : (String) -> Unit,
  on_undo : () -> Unit,
  on_redo : () -> Unit,
) -> Unit =
  #|(surfaceId, linesJson, pendingJson, editLabel, readonlyLabel, previewError, preview, onCommitJson, onUndo, onRedo) => {
  #|  if (typeof document !== "object") return;
  #|  const host = document.getElementById(surfaceId);
  #|  if (!host) return;
  #|  const lines = JSON.parse(linesJson);
  #|  const pending = new Set(JSON.parse(pendingJson));
  #|  const session = host.__officeViewerPdf;
  #|  if (host.__openSeekPdfRefresh?.(session, lines, pending, preview, onCommitJson)) return;
  #|  host.__openSeekPdfTextEditDispose?.(false);
  #|  host.dataset.pdfEditMode = "true";
  #|  let disposed = false;
  #|  // Warm a single worker on entry to edit mode. Moving between paragraphs
  #|  // may leave the previous task draining while the next one starts.
  #|  let worker, rendering = 0;
  #|  const releaseWorker = () => {
  #|    if (disposed && !rendering && worker) {
  #|      worker.destroy();
  #|      worker = null;
  #|    }
  #|  };
  #|  const pdfModule = import(new URL("/assets/vendor/pdfjs/build/pdf.js", document.baseURI).href)
  #|    .then(async pdfjs => {
  #|      if (disposed) return;
  #|      const starting = new pdfjs.PDFWorker();
  #|      await starting.promise;
  #|      worker = starting;
  #|      releaseWorker();
  #|      return pdfjs;
  #|    }).catch(() => null);
  #|  const isBusy = () => pending.size > 0 || Boolean(host.__openSeekPdfHotSwapping);
  #|  const byPage = new Map();
  #|  const indexLines = rows => {
  #|    byPage.clear();
  #|    for (const line of rows) {
  #|      const list = byPage.get(line.page) || [];
  #|      list.push(line);
  #|      byPage.set(line.page, list);
  #|    }
  #|  };
  #|  indexLines(lines);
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
  #|  // Reflow can split the paragraph into several inspected blocks. Only
  #|  // join fragments when they account for the exact input, ignoring wrap spaces.
  #|  const previewBlock = (line, lines, text) => {
  #|    const compact = s => s.replace(/\s/gu, "");
  #|    const target = compact(text);
  #|    const candidates = lines.filter(b => b.spans.length);
  #|    if (!target || !candidates.length) return null;
  #|    const first = nearest(candidates, b =>
  #|      Math.hypot(b.baseline_x - line.baseline_x, b.baseline_y - line.baseline_y));
  #|    let content = compact(first.text);
  #|    if (content === target) return first;
  #|    const block = { ...first, spans: [...first.spans] };
  #|    for (let i = candidates.indexOf(first) + 1; i < candidates.length; i++) {
  #|      const part = candidates[i];
  #|      content += compact(part.text);
  #|      if (!target.startsWith(content)) break;
  #|      for (const span of part.spans) {
  #|        const prev = block.spans.at(-1);
  #|        const row = prev.line_index + (Math.abs(span.baseline_y - prev.baseline_y) > 0.01 ? 1 : 0);
  #|        block.spans.push({ ...span, line_index: row });
  #|      }
  #|      for (const axis of ["x", "y"]) {
  #|        const lo = "trimmed_min_" + axis, hi = "trimmed_max_" + axis;
  #|        block[lo] = Math.min(block[lo], part[lo]);
  #|        block[hi] = Math.max(block[hi], part[hi]);
  #|      }
  #|      if (content === target) return block;
  #|    }
  #|    return first;
  #|  };
  #|  // Compare glyph intervals against the saved canvas. Reflow may merge
  #|  // spans even when every glyph in them stays in exactly the same place.
  #|  const previewRegion = (original, draft, viewport, source) => {
  #|    const glyphs = block => {
  #|      const result = [];
  #|      for (const span of block?.spans || []) {
  #|        for (let i = 1; i < span.carets.length; i++) {
  #|          const [from, x] = span.carets[i-1], [to, end] = span.carets[i];
  #|          result.push({ span, x, end, text: span.text.slice(from, to) });
  #|        }
  #|      }
  #|      return result;
  #|    };
  #|    const old = glyphs(original), next = glyphs(draft);
  #|    let start = 0, a = old.length, b = next.length;
  #|    const sx = source.width / viewport.width, sy = source.height / viewport.height;
  #|    // PDF number serialization can round coordinates by a few millionths.
  #|    const epsilon = 0.01 / (viewport.scale * Math.max(sx, sy));
  #|    const same = (x, y) => x.text === y.text && Math.abs(x.x - y.x) < epsilon &&
  #|      Math.abs(x.end - y.end) < epsilon && Math.abs(x.span.baseline_y - y.span.baseline_y) < epsilon &&
  #|      x.span.font_family === y.span.font_family && x.span.font_size_user === y.span.font_size_user &&
  #|      x.span.font_weight === y.span.font_weight && x.span.is_italic === y.span.is_italic &&
  #|      x.span.text_color === y.span.text_color;
  #|    while (start < a && start < b && same(old[start], next[start])) start++;
  #|    while (a > start && b > start && same(old[a - 1], next[b - 1])) { a--; b--; }
  #|    let left = source.width, top = source.height, right = 0, bottom = 0;
  #|    const include = ({ span, x: from, end }) => {
  #|      // Font ink can overhang its advance box (italic bearings, accents).
  #|      const pad = span.font_size_user * 0.25;
  #|      const [x, y] = viewport.convertToViewportPoint(Math.min(from, end) - pad, span.min_y - pad);
  #|      const [u, v] = viewport.convertToViewportPoint(Math.max(from, end) + pad, span.max_y + pad);
  #|      left = Math.min(left, Math.floor(Math.min(x,u)*sx)-1);
  #|      top = Math.min(top, Math.floor(Math.min(y,v)*sy)-1);
  #|      right = Math.max(right, Math.ceil(Math.max(x,u)*sx)+1);
  #|      bottom = Math.max(bottom, Math.ceil(Math.max(y,v)*sy)+1);
  #|    };
  #|    for (let i = start; i < a; i++) include(old[i]);
  #|    for (let i = start; i < b; i++) include(next[i]);
  #|    if (start === a && start === b) include({ span: original, x: original.min_x, end: original.max_x });
  #|    left = Math.max(0, left);
  #|    top = Math.max(0, top);
  #|    const width = Math.max(1, Math.min(source.width, right)-left);
  #|    const height = Math.max(1, Math.min(source.height, bottom)-top);
  #|    return { left, top, width, height, transform: [sx, 0, 0, sy, -left, -top] };
  #|  };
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
  #|        box.disabled = !line.editable || pending.has(line.line_id);
  #|        box.title = line.editable ? line.text : readonlyLabel;
  #|        box.setAttribute("aria-label", line.editable ? `${editLabel}: ${line.text}` : `${readonlyLabel}: ${line.text}`);
  #|        box.style.left = `${trimmed.left - 1}px`;
  #|        box.style.top = `${trimmed.top - 0.5}px`;
  #|        box.style.width = `${trimmed.width + 2}px`;
  #|        box.style.height = `${trimmed.height + 1}px`;
  #|        box.onpointerdown = line.editable ? ev => {
  #|          if (!activeInput || ev.button !== 0 || disposed || box.disabled) return;
  #|          ev.preventDefault();
  #|          activeInput.commit();
  #|          openInlineEditor(pageEl, layer, box, line, geometry(pageEl, viewport), {x: ev.clientX, y: ev.clientY});
  #|        } : null;
  #|        box.onclick = line.editable ? (ev) => {
  #|          ev.preventDefault();
  #|          ev.stopPropagation();
  #|          if (disposed || box.disabled) return;
  #|          const clickPt = ev.detail > 0 ? { x: ev.clientX, y: ev.clientY } : null;
  #|          const latestGeom = geometry(pageEl, viewport);
  #|          openInlineEditor(pageEl, layer, box, line, latestGeom, clickPt);
  #|        } : null;
  #|        if (activeInput?.line === line && activeInput.el.isConnected) {
  #|          activeInput.box = box;
  #|          box.style.visibility = "hidden";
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
  #|    if (disposed || pending.has(line.line_id) || activeInput?.line === line) return;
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
  #|    let revision = 0, queued = false, busy = false;
  #|    let renderTask, preferredRow;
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
  #|      rendering++;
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
  #|        if (!pdfjs) {
  #|          feedback.textContent = previewError;
  #|          return;
  #|        }
  #|        const asset = name => new URL("/assets/vendor/pdfjs/" + name + "/", document.baseURI).href;
  #|        task = pdfjs.getDocument({
  #|          worker, data: Uint8Array.fromBase64 ? Uint8Array.fromBase64(reply.data_base64) :
  #|            Uint8Array.from(atob(reply.data_base64), c => c.charCodeAt(0)),
  #|          cMapUrl: asset("cmaps"), cMapPacked: true, standardFontDataUrl: asset("standard_fonts"),
  #|          wasmUrl: asset("wasm"), iccUrl: asset("iccs"), isEvalSupported: false, enableXfa: false,
  #|        });
  #|        const doc = await task.promise;
  #|        const page = await doc.getPage(1);
  #|        if (!current()) return;
  #|        const source = pageEl.querySelector(".canvasWrapper canvas:not(.hiddenCanvasElement)");
  #|        const draft = previewBlock(line, reply.lines, text);
  #|        const viewport = geom.viewport;
  #|        const region = previewRegion(line, draft, viewport, source);
  #|        const next = document.createElement("canvas");
  #|        next.width = region.width;
  #|        next.height = region.height;
  #|        // Snap the crop in device pixels first, then place it relative to the
  #|        // original canvas so fractional zoom and rotated pages stay aligned.
  #|        next.style.left = 100 * region.left / source.width + "%";
  #|        next.style.top = 100 * region.top / source.height + "%";
  #|        next.style.width = 100 * region.width / source.width + "%";
  #|        next.style.height = 100 * region.height / source.height + "%";
  #|        renderTask = page.render({ canvasContext: next.getContext("2d"), viewport, transform: region.transform });
  #|        await renderTask.promise;
  #|        if (!current()) return;
  #|        next.className = canvas.className;
  #|        canvas.replaceWith(next);
  #|        canvas = next;
  #|        rendered = text;
  #|        block = draft || line;
  #|        feedback.textContent = "";
  #|        layout();
  #|      } catch (err) {
  #|        if (current()) feedback.textContent = previewError;
  #|      } finally {
  #|        renderTask = null;
  #|        if (task) await task.destroy().catch(() => {});
  #|        busy = false;
  #|        rendering--;
  #|        releaseWorker();
  #|        if (queued) render();
  #|      }
  #|    };
  #|    const schedulePreview = () => {
  #|      revision++;
  #|      renderTask?.cancel();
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
  #|      queueMicrotask(render);
  #|    };
  #|    const close = keepPreview => {
  #|      finished = true;
  #|      queued = false;
  #|      renderTask?.cancel();
  #|      editor.remove();
  #|      frame.remove();
  #|      marks.remove();
  #|      feedback.remove();
  #|      if (keepPreview && !canvas.hidden) {
  #|        canvas.classList.add("pdf-inplace-hot-swap-preview");
  #|        canvas.dataset.pending = line.line_id;
  #|      }
  #|      else canvas.remove();
  #|    };
  #|    const commit = () => {
  #|      if (disposed || finished || editor.readOnly) return;
  #|      if (editor.value === line.text) {
  #|        closeActiveInput(true);
  #|        return;
  #|      }
  #|      finished = true;
  #|      const draft = payload();
  #|      pending.add(line.line_id);
  #|      activeInput.box.disabled = true;
  #|      closeActiveInput(false, true);
  #|      onCommitJson(draft);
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
  #|    editor.onblur = () => { if (!editor.dataset.resetting) commit(); };
  #|    activeInput = {
  #|      line, box, el: editor, close, commit,
  #|      refresh(rows) {
  #|        const matches = rows.filter(l => l.page === line.page && l.editable &&
  #|          l.text === line.text && l.baseline_x === line.baseline_x &&
  #|          l.baseline_y === line.baseline_y && JSON.stringify(l.spans) === JSON.stringify(line.spans));
  #|        if (matches.length !== 1) {
  #|          // Keep the text selectable for recovery instead of writing to
  #|          // a block whose identity changed during the preceding save.
  #|          feedback.textContent = previewError;
  #|          editor.readOnly = true;
  #|          return;
  #|        }
  #|        line = this.line = matches[0];
  #|        editor.dataset.pdfEditInput = line.line_id;
  #|        schedulePreview();
  #|      },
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
  #|  // page hot swap settle; a failed save discards it (clear_pdf_pending_history).
  #|  const flushPendingHistory = () => {
  #|    if (disposed || isBusy() || activeInput) return false;
  #|    const kind = host.__openSeekPdfPendingHistory;
  #|    if (!kind) return false;
  #|    delete host.__openSeekPdfPendingHistory;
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
  #|  host.__openSeekPdfDraft = () => activeInput && activeInput.el.value !== activeInput.line.text ?
  #|    activeInput.el.value : "";
  #|  host.__openSeekPdfRefresh = (current, rows, nextPending, nextPreview, nextCommit) => {
  #|    if (disposed || current !== session) return false;
  #|    preview = nextPreview;
  #|    onCommitJson = nextCommit;
  #|    pending.clear();
  #|    for (const id of nextPending) pending.add(id);
  #|    for (const canvas of host.querySelectorAll(".pdf-inplace-hot-swap-preview")) {
  #|      if (!pending.has(canvas.dataset.pending)) delete canvas.dataset.pending;
  #|    }
  #|    indexLines(rows);
  #|    activeInput?.refresh(rows);
  #|    layoutBoxes();
  #|    return true;
  #|  };
  #|  host.__openSeekPdfTextEditRelayout = layoutBoxes;
  #|  host.__openSeekPdfTextEditFlushPending = flushPendingHistory;
  #|  host.__openSeekPdfTextEditDispose = (removeDom = true) => {
  #|    disposed = true;
  #|    releaseWorker();
  #|    delete host.__openSeekPdfRefresh;
  #|    delete host.__openSeekPdfDraft;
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
  #|    if (host.__openSeekPdfTextEditFlushPending === flushPendingHistory) {
  #|      delete host.__openSeekPdfTextEditFlushPending;
  #|    }
  #|    const keepPreview = !removeDom && Boolean(host.__openSeekPdfHotSwapping);
  #|    closeActiveInput(false, keepPreview);
  #|    if (removeDom) {
  #|      delete host.dataset.pdfEditMode;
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
  #|  flushPendingHistory();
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
  #|    delete host.__openSeekPdfPendingHistory;
  #|    delete host.__openSeekPdfHotSwapping;
  #|    for (const layer of Array.from(host.querySelectorAll(".pdf-inplace-edit-layer"))) {
  #|      if (layer.parentNode) layer.parentNode.removeChild(layer);
  #|    }
  #|  }
  #|}
