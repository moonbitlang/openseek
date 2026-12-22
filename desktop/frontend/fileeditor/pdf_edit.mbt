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
fn pdf_edit_id(generation : Int32, line : String) -> String {
  "\{generation}:\{line}"
}

///|
fn State::keep_pdf_draft(
  self : State,
  path : @common.Uri,
  draft : PdfDraft?,
) -> State {
  guard draft is Some(draft) else { return self }
  let items = self.pdf_recovery.get(path).unwrap_or([])
  if items.contains(draft) {
    return self
  }
  let pdf_recovery = self.pdf_recovery.copy()
  pdf_recovery[path] = [..items, draft]
  { ..self, pdf_recovery, }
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
  if state.pdf_jobs.get(path) is Some(job) &&
    (
      job.owner != ctx.owner ||
      job.sig != sig ||
      !state.accepts_surface_epoch(ctx, job.owner, job.epoch)
    ) {
    return (@cmd.none, state)
  }
  let current = state.pdf_write(path)
  let write : PdfWriteState = match msg {
    PdfEditModeToggled => {
      guard pdf_supports_host_edit(state, ctx, path) &&
        document.status is PdfReady &&
        current is Idle &&
        !(state.has_pinned_office_selection(ctx) ||
        state.pending_pdf_capture(ctx) is Some(_)) else {
        return (@cmd.none, state)
      }
      return if document.edit_mode {
        let next_doc = { ..document, edit_mode: false, }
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
        let next_doc = { ..document, edit_mode: true, text_lines: next_lines, }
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
        document.status is PdfReady else {
        return (@cmd.none, state)
      }
      document.request_history(
        current,
        if msg is PdfEditUndoRequested {
          PdfHistoryUndo
        } else {
          PdfHistoryRedo
        },
      )
    }
    PdfTextEditCommitted(owner~, epoch~, path=commit_path, generation~, edit~) => {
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
        !current.blocks(edit.page, edit.source[0].id) &&
        !edit.segments.is_empty() else {
        let resync = if dispatch is Some(emit) {
          sync_pdf_edit_mode_command(emit, state, ctx, path, sig, document)
        } else {
          @cmd.none
        }
        return (resync, state)
      }
      let queue = current.queue().copy()
      queue.push({
        id: pdf_edit_id(generation, edit.source[0].id),
        edit: { ..edit, path: path.path, expected_sig: sig, },
      })
      let started = match current {
        Saving(started, _, ..) => started
        _ => generation
      }
      Saving(started, queue, after=None)
    }
    _ => return (@cmd.none, state)
  }
  guard !(write is Idle) else { return (@cmd.none, state) }
  let pdf_jobs = state.pdf_jobs.copy()
  let job : PdfJob = match pdf_jobs.get(path) {
    Some(job) => { ..job, write, }
    None =>
      {
        owner: ctx.owner,
        epoch: state.surface_epoch(ctx.owner),
        sig,
        baseline: document,
        write,
        recheck: false,
      }
  }
  pdf_jobs[path] = job
  let next = { ..state, pdf_jobs, error: None, }
  guard dispatch is Some(emit) else { return (@cmd.none, next) }
  let sync = sync_pdf_edit_mode_command(emit, next, ctx, path, sig, document)
  guard current is Idle else { return (sync, next) }
  (@cmd.batch([sync, submit_pdf_write(emit, path, job)]), next)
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

///|
fn State::keep_active_pdf_draft(
  self : State,
  ctx : Ctx,
  path : @common.Uri,
) -> State {
  if ctx.active_file == Some(path) && ctx.active_history_diff is None {
    self.keep_pdf_draft(path, active_pdf_draft(OfficeSurfaceId))
  } else {
    self
  }
}

///|
fn State::defer_pdf_check(self : State, path : @common.Uri) -> State {
  guard self.pdf_jobs.get(path) is Some(job) && !job.recheck else {
    return self
  }
  let pdf_jobs = self.pdf_jobs.copy()
  pdf_jobs[path] = { ..job, recheck: true, }
  { ..self, pdf_jobs, }
}
