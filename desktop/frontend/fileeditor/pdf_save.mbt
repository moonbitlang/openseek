///|
// A rewrite may renumber content operators, even in another block on the
// same page. Only reuse a queued edit at the same baseline and with the same
// text and span layout. Never choose a target by its array index.
fn rebase_pdf_queue(
  document : PdfDocument,
  lines : Array[@protocol.PdfEditableLine],
  sig : String,
) -> Array[@protocol.EditPdfTextPayload]? {
  if document.write.queue().length() <= 1 {
    return Some([])
  }
  guard document.text_lines is PdfTextLinesReady(previous) else { return None }
  let result = []
  for edit in document.write.queue()[1:] {
    guard [
        for l in previous if l.page == edit.page && l.line_id == edit.line_id =>
          l
      ]
      is [old] else {
      return None
    }
    guard old.text == edit.expected_text &&
      pdf_match_line(old, lines) is Some(i) else {
      return None
    }
    let line = lines[i]
    result.push({
      ..edit,
      expected_sig: sig,
      line_id: line.line_id,
      line_ids: line.line_ids,
      expected_line_texts: line.expected_line_texts,
    })
  }
  Some(result)
}

///|
fn failed_pdf_text(document : PdfDocument, skip : Int32) -> Array[String] {
  let failed = document.failed_edits.copy()
  for i, edit in document.write.queue() {
    if i >= skip && !failed.contains(edit.replacement_text) {
      failed.push(edit.replacement_text)
    }
  }
  failed
}

///|
fn submit_pdf_write(
  dispatch : @cmd.Emit[Msg],
  owner : @interop.ConversationIdentity,
  epoch : Int32,
  path : @common.Uri,
  sig : String,
  document : PdfDocument,
) -> @cmd.Cmd {
  guard owner is @interop.Host(host) && @resource.belongs_to(path, host.channel) else {
    return @cmd.none
  }
  let (generation, page, payload) : (Int32, Int32, @protocol.PdfWriteRequest) = match
    document.write {
    Saving(started, [edit, ..], ..) => (started, edit.page, ReplaceText(edit))
    Restoring(started, kind, ..) => {
      guard document.history_target(kind) is Some((page, target)) else {
        return @cmd.none
      }
      (
        started,
        page,
        RestoreSnapshot(
          path=path.path,
          expected_sig=sig,
          data_base64=@base64.encode(target),
        ),
      )
    }
    _ => return @cmd.none
  }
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
            result~,
          ),
        ),
      )
    })
    |> ignore
  })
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
    write: Idle,
    failed_edits: failed_pdf_text(document, 0),
  }
  let next_state = {
    ..state.with_pdf_document(path, next_doc),
    error: Some(failure),
  }
  let clear_pending = after_render_effect(() => {
    clear_pdf_saved_previews(OfficeSurfaceId)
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
fn finish_pdf_write(
  dispatch : @cmd.Emit[Msg]?,
  state : State,
  ctx : Ctx,
  msg : Msg,
) -> (@cmd.Cmd, State) {
  match msg {
    PdfTextEditFinished(
      owner~,
      epoch~,
      path~,
      sig~,
      generation~,
      page~,
      result~,
    ) => {
      guard state.owner == Some(owner) &&
        ctx.owner == owner &&
        state.accepts_surface_epoch(ctx, owner, epoch) &&
        state.docs.get(path)
        is Some({ state: TabPdf(document~, sig=cur_sig), .. } as doc) &&
        document.matches_sig(cur_sig, sig) &&
        document.write.owns(generation) else {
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
          let (next_undo, next_redo) = document.history_after_write(
            page, new_bytes,
          )
          let rebased = rebase_pdf_queue(document, new_lines, new_sig)
          let failed_edits = if rebased is None {
            failed_pdf_text(document, 1)
          } else if document.write.queue() is [saved, ..] {
            document.failed_edits.filter(text => text != saved.replacement_text)
          } else {
            document.failed_edits
          }
          let after = match document.write {
            Saving(_, _, after~) | Restoring(_, _, after~) => after
            Idle => None
          }
          let next_doc : PdfDocument = {
            ..document,
            bytes: new_bytes,
            generation: next_gen,
            status: next_status,
            password: "",
            edit_mode: true,
            text_lines: PdfTextLinesReady(new_lines),
            write: Idle,
            failed_edits,
            known_sigs,
            undo_stack: next_undo,
            redo_stack: next_redo,
          }
          let next_doc = match rebased {
            Some([_, ..] as queue) =>
              { ..next_doc, write: Saving(next_gen, queue, after~), }
            Some([]) if after is Some(kind) =>
              { ..next_doc, write: next_doc.request_history(kind), }
            _ => next_doc
          }
          if next_doc.write is Idle &&
            !is_active &&
            !ctx.open_files.contains(path) &&
            failed_edits.is_empty() {
            let docs = state.docs.copy()
            docs.remove(path)
            return (@cmd.none, { ..state, docs, })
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
            let edited_page = if next_status is PdfReady {
              Some(page)
            } else {
              None
            }
            show_pdf_document(
              emit,
              next_state,
              ctx,
              path,
              next_doc,
              new_sig,
              edited_page?,
            )
          } else {
            @cmd.none
          }
          if !(next_doc.write is Idle) && dispatch is Some(emit) {
            let submit = submit_pdf_write(
              emit, owner, epoch, path, new_sig, next_doc,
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
          let document = if is_active {
            let text = active_pdf_draft(OfficeSurfaceId)
            let failed_edits = recover_pdf_draft(document, text)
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
