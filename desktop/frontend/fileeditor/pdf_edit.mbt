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
fn recover_pdf_draft(document : PdfDocument, draft : String) -> Array[String] {
  if draft.is_empty() || document.failed_edits.contains(draft) {
    return document.failed_edits
  }
  let failed = document.failed_edits.copy()
  failed.push(draft)
  failed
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
        document.write is Idle &&
        !(state.has_pinned_office_selection(ctx) ||
        state.pending_pdf_capture(ctx) is Some(_)) else {
        return (@cmd.none, state)
      }
      if document.edit_mode {
        let next_doc = { ..document, edit_mode: false, write: Idle, }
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
          write: Idle,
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
    PdfEditUndoRequested | PdfEditRedoRequested => {
      guard pdf_supports_host_edit(state, ctx, path) &&
        document.edit_mode &&
        document.status is PdfReady &&
        document.write is Idle else {
        return (@cmd.none, state)
      }
      let (kind, stack) = if msg is PdfEditUndoRequested {
        (PdfEditHistoryKind::PdfHistoryUndo, document.undo_stack)
      } else {
        (PdfEditHistoryKind::PdfHistoryRedo, document.redo_stack)
      }
      guard stack.last() is Some((page, target)) else {
        return (@cmd.none, state)
      }
      let next_doc = {
        ..document,
        write: Restoring(document.generation, kind),
        known_sigs: push_known_pdf_sig(document.known_sigs, sig),
      }
      let next = { ..state.with_pdf_document(path, next_doc), error: None, }
      guard dispatch is Some(emit) else { return (@cmd.none, next) }
      let cmd = submit_pdf_text_edit(
        emit,
        ctx.owner,
        state.surface_epoch(ctx.owner),
        path,
        sig,
        document.generation,
        page,
        RestoreSnapshot(
          path=path.path,
          expected_sig=sig,
          data_base64=@base64.encode(target),
        ),
      )
      (
        @cmd.batch([
          sync_pdf_edit_mode_command(emit, next, ctx, path, sig, next_doc),
          cmd,
        ]),
        next,
      )
    }
    PdfTextEditCommitted(owner~, epoch~, path=commit_path, generation~, edit~) => {
      let has_change = edit.expected_text != edit.replacement_text ||
        !edit.segments.is_empty()
      guard state.accepts_pdf_callback(
          ctx,
          owner,
          epoch,
          commit_path,
          edit.expected_sig,
          generation,
        ) &&
        document.edit_mode &&
        document.status is PdfReady &&
        !(document.write is Restoring(_, _)) &&
        has_change else {
        let resync = if dispatch is Some(emit) {
          sync_pdf_edit_mode_command(emit, state, ctx, path, sig, document)
        } else {
          @cmd.none
        }
        return (resync, state)
      }
      let payload = { ..edit, path: path.path, expected_sig: sig, }
      let queue = document.write.queue().copy()
      queue.push((generation, payload))
      if document.write is Saving(_) {
        return (
          @cmd.none,
          state.with_pdf_document(path, { ..document, write: Saving(queue), }),
        )
      }
      let next_doc = {
        ..document,
        write: Saving(queue),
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
            payload.page,
            ReplaceText(payload),
          )
        None => @cmd.none
      }
      (cmd, next_state)
    }
    _ => (@cmd.none, state)
  }
}

///|
fn finish_pdf_inspection(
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
      let failure : Failure = match result {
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
          // The signature, bytes and geometry must describe the same revision.
          // Do not publish the inspected revision before the file read settles.
          if reply_sig != cur_sig {
            let next = state.with_pdf_document(path, {
              ..document,
              text_lines: PdfTextLinesIdle,
            })
            let cmd = if dispatch is Some(emit) {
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
            return (cmd, next)
          }
          let next_doc = { ..document, text_lines: PdfTextLinesReady(lines), }
          let next_state = state.with_pdf_document(path, next_doc)
          let cmd = if is_active &&
            next_doc.edit_mode &&
            next_doc.status is PdfReady &&
            dispatch is Some(emit) {
            mount_pdf_edit_overlay_cmd(
              emit, next_state, ctx, path, cur_sig, next_doc, lines,
            )
          } else {
            @cmd.none
          }
          return (cmd, next_state)
        }
        Ok(PdfTextEncrypted) => PdfEditEncrypted
        Ok(PdfTextInspectFailed(message~)) => Diagnostic(message)
        Err(failure) => failure
      }
      let next_doc = {
        ..document,
        edit_mode: false,
        text_lines: PdfTextLinesIdle,
        write: Idle,
      }
      let next_state = {
        ..state.with_pdf_document(path, next_doc),
        error: Some(failure),
      }
      let cmd = if is_active {
        after_render_effect(() => dispose_pdf_text_edit_overlay(OfficeSurfaceId))
      } else {
        @cmd.none
      }
      (cmd, next_state)
    }
    _ => (@cmd.none, state)
  }
}
