///|
pub fn State::is_pdf_text_editing(self : State, ctx : Ctx) -> Bool {
  active_pdf_document(self, ctx) is Some((_, document, _)) && document.edit_mode
}

///|
fn pdf_supports_edit(state : State, ctx : Ctx, path : @common.Uri) -> Bool {
  state.docs.get(path) is Some({ review: None, .. }) &&
  (match ctx.owner {
    Host(host) => @resource.belongs_to(path, host.channel)
    Cloud(..) =>
      !ctx.cloud_scheduled &&
      state.owner == Some(ctx.owner) &&
      ctx.cloud_files is Some(files) &&
      state.cloud_epoch == Some(files.epoch) &&
      ctx.cloud_file_target(path) is Some((Workspace, _))
  })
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
    PdfTextLinesLoading => @cmd.none
    PdfTextLinesIdle => {
      let owner = ctx.owner
      let epoch = state.surface_epoch(owner)
      pdf_command(dispatch, () => {
        let result : Result[@protocol.InspectPdfTextReply, Failure] = match
          owner {
          Host(host) =>
            Ok(
              @interop.bridge_request(
                host.channel,
                @commands.fs_inspect_pdf_text,
                { path: path.path, },
              ),
            ) catch {
              error => Err(Bridge(@interop.bridge_problem(error)))
            }
          Cloud(..) =>
            try {
              match client_pdf_request(document.bytes, Inspect) {
                (Lines(lines), _) =>
                  Ok(@protocol.InspectPdfTextReply::PdfTextLines(sig~, lines~))
                (Encrypted, _) => Ok(PdfTextEncrypted)
                (Failed(message), _) => Ok(PdfTextInspectFailed(message~))
                _ => Err(PdfPreviewFailed)
              }
            } catch {
              _ => Err(PdfPreviewFailed)
            }
        }
        PdfTextLinesLoaded(
          owner~,
          epoch~,
          path~,
          sig~,
          generation=document.generation,
          result~,
        )
      })
    }
  }
}

///|
fn pdf_command(
  dispatch : @cmd.Emit[Msg],
  run : async () -> Msg noraise,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => scheduler.add(dispatch(run()))) |> ignore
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
  // An already open editor may commit during Cloud revalidation. The write
  // itself is conditional on the revision the user actually edited.
  guard pdf_supports_edit(state, ctx, path) &&
    (!state.docs[path].stale || (ctx.owner is Cloud(..) && document.edit_mode)) else {
    return (@cmd.none, state)
  }
  let current = state.pdf_write(path)
  let write : PdfWriteState = match msg {
    PdfEditModeToggled => {
      guard document.status is PdfReady &&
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
        let editing = { ..document, edit_mode: true, }
        let commands = [
          @office_viewer.clear_selection_command(OfficeSurfaceId),
          hide_office_feedback(),
        ]
        if dispatch is Some(emit) {
          commands.push(
            sync_pdf_edit_mode_command(emit, state, ctx, path, sig, editing),
          )
        }
        let next = if editing.text_lines is PdfTextLinesIdle {
          { ..editing, text_lines: PdfTextLinesLoading, }
        } else {
          editing
        }
        (
          @cmd.batch(commands),
          {
            ..state.with_pdf_document(path, next),
            office_selection: None,
            office_selection_comment: None,
            error: None,
          },
        )
      }
    }
    PdfEditUndoRequested | PdfEditRedoRequested => {
      guard document.edit_mode && document.status is PdfReady else {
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
      guard state.accepts_pdf_runtime(
          ctx,
          owner,
          epoch,
          commit_path,
          edit.expected_sig,
          generation,
        ) &&
        document.edit_mode &&
        document.status is PdfReady &&
        !current.blocks(edit.page, edit.block_id) &&
        !edit.segments.is_empty() &&
        document.text_lines is PdfTextLinesReady(lines) &&
        lines
        .iter()
        .find_first(l => {
          l.page == edit.page && l.block_id == edit.block_id && l.editable
        })
        is Some(original) else {
        let resync = if dispatch is Some(emit) {
          sync_pdf_edit_mode_command(emit, state, ctx, path, sig, document)
        } else {
          @cmd.none
        }
        return (resync, state)
      }
      let item : PdfPendingEdit = {
        id: pdf_edit_id(generation, edit.block_id),
        original,
        edit: { ..edit, path: path.path, expected_sig: sig, },
      }
      Saving([..current.queue(), item], after=[])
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
        workspace: ctx.root(),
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
          // Keep bytes and text geometry on the same revision. A superseded
          // inspection needs a retry, a new disk revision needs a file read.
          let next_doc = {
            ..document,
            text_lines: if reply_sig == cur_sig {
              PdfTextLinesReady(lines)
            } else {
              PdfTextLinesIdle
            },
          }
          let next = state.with_pdf_document(path, next_doc)
          guard dispatch is Some(emit) else { return (@cmd.none, next) }
          if !document.matches_sig(cur_sig, reply_sig) {
            return (
              read_file(
                emit,
                owner,
                state.request_epoch,
                path,
                doc.name,
                range=None,
                cloud?=ctx.cloud_files,
              ),
              next,
            )
          }
          let cmd = if is_active &&
            next_doc.edit_mode &&
            next_doc.status is PdfReady {
            sync_pdf_edit_mode_command(emit, next, ctx, path, cur_sig, next_doc)
          } else {
            @cmd.none
          }
          return (cmd, next)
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
