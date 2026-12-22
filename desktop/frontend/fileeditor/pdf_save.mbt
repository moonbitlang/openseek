///|
// A rewrite may renumber content operators, even in another block on the
// same page. Only reuse a queued edit at the same baseline and with the same
// text and span layout. Never choose a target by its array index.
fn rebase_pdf_queue(
  job : PdfJob,
  lines : Array[@protocol.PdfEditableLine],
  sig : String,
) -> Array[PdfPendingEdit]? {
  if job.write.queue().length() <= 1 {
    return Some([])
  }
  guard job.baseline.text_lines is PdfTextLinesReady(previous) else {
    return None
  }
  let result = []
  for item in job.write.queue()[1:] {
    let edit = item.edit
    guard [
        for l in previous if l.page == edit.page && l.source == edit.source => l
      ]
      is [old] else {
      return None
    }
    guard pdf_match_line(old, lines) is Some(i) else { return None }
    let line = lines[i]
    result.push({
      ..item,
      edit: { ..edit, expected_sig: sig, source: line.source, },
    })
  }
  Some(result)
}

///|
fn submit_pdf_write(
  dispatch : @cmd.Emit[Msg],
  path : @common.Uri,
  job : PdfJob,
) -> @cmd.Cmd {
  let { owner, epoch, sig, .. } = job
  guard owner is @interop.Host(host) && @resource.belongs_to(path, host.channel) else {
    return @cmd.none
  }
  let (generation, page, payload) : (Int32, Int32, @protocol.PdfWriteRequest) = match
    job.write {
    Saving(started, [{ edit, .. }, ..], ..) =>
      (started, edit.page, ReplaceText(edit))
    Restoring(started, kind, ..) => {
      guard job.baseline.history_target(kind) is Some((page, target)) else {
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
fn PdfJob::saved(
  self : PdfJob,
  page : Int32,
  generation : Int32,
  reply : Result[@protocol.EditPdfTextReply, Failure],
) -> Result[(PdfJob, Bool), Failure] {
  let result = match reply {
    Ok(result) => result
    Err(error) => return Err(error)
  }
  let (data, sig, lines) = match result {
    PdfTextSaved(data_base64~, sig~, lines~) => (data_base64, sig, lines)
    PdfTextConflict(..) => return Err(PdfEditConflict)
    PdfTextRefused(message~) => return Err(Diagnostic(message))
    PdfTextPreview(..) => return Err(PdfPreviewFailed)
  }
  let bytes = @base64.decode(data) catch { _ => return Err(PdfPreviewFailed) }
  let doc = self.baseline
  let (undo_stack, redo_stack) = doc.history_after_write(
    self.write,
    page,
    bytes,
  )
  let baseline = {
    ..doc,
    bytes,
    generation,
    undo_stack,
    redo_stack,
    known_sigs: push_known_pdf_sig(
      push_known_pdf_sig(doc.known_sigs, self.sig),
      sig,
    ),
    text_lines: PdfTextLinesReady(lines),
  }
  let after = match self.write {
    Saving(_, _, after~) | Restoring(_, _, after~) => after
    Idle => None
  }
  let rebased = rebase_pdf_queue(self, lines, sig)
  let write = match rebased {
    Some([_, ..] as queue) => Saving(generation, queue, after~)
    Some([]) if after is Some(kind) => baseline.request_history(Idle, kind)
    _ => Idle
  }
  Ok(({ ..self, baseline, sig, write, }, rebased is None))
}

///|
fn PdfPendingEdit::draft(self : PdfPendingEdit) -> PdfDraft {
  let edit = self.edit
  {
    page: edit.page,
    line_id: edit.source[0].id,
    original: edit.source.map(l => l.text).join("\n"),
    text: edit.replacement_text(),
  }
}

///|
fn finish_pdf_write(
  dispatch : @cmd.Emit[Msg]?,
  state : State,
  ctx : Ctx,
  msg : Msg,
) -> (@cmd.Cmd, State) {
  guard msg
    is PdfTextEditFinished(
      owner~,
      epoch~,
      path~,
      sig~,
      generation~,
      page~,
      result~,
    ) &&
    state.pdf_jobs.get(path) is Some(job) &&
    job.owner == owner &&
    job.epoch == epoch &&
    job.sig == sig &&
    job.write.owns(generation) else {
    return (@cmd.none, state)
  }
  let saved = job.saved(page, state.pdf_generation + 1, result)
  let (next, failure) = match saved {
    Ok((next, ambiguous)) =>
      (next, if ambiguous { Some(Failure::PdfEditConflict) } else { None })
    Err(error) => ({ ..job, write: Idle, }, Some(error))
  }
  let pdf_jobs = state.pdf_jobs.copy()
  if next.write is Idle {
    pdf_jobs.remove(path)
  } else {
    pdf_jobs[path] = next
  }
  let mut state = {
    ..state,
    pdf_jobs,
    pdf_generation: if saved is Ok(_) {
      next.baseline.generation
    } else {
      state.pdf_generation
    },
  }
  let cmds = []
  if !(next.write is Idle) && dispatch is Some(emit) {
    cmds.push(submit_pdf_write(emit, path, next))
  }
  let queue = job.write.queue()
  if saved is Ok(_) &&
    queue is [first, ..] &&
    state.pdf_recovery.get(path) is Some(drafts) {
    let written = first.draft()
    let remaining = drafts.filter(d => d != written)
    let pdf_recovery = state.pdf_recovery.copy()
    if remaining.is_empty() {
      pdf_recovery.remove(path)
    } else {
      pdf_recovery[path] = remaining
    }
    state = { ..state, pdf_recovery, }
  }
  if failure is Some(_) {
    let skip = if saved is Ok(_) { 1 } else { 0 }
    for item in queue[skip:] {
      state = state.keep_pdf_draft(path, Some(item.draft()))
    }
  }
  // Only publish to the originating viewer. A newly mounted copy reads the
  // current disk revision instead of inheriting another conversation's UI.
  guard state.docs.get(path)
    is Some({ state: TabPdf(document~, sig=current), review: None, .. } as doc) &&
    ctx.checkout_ready() &&
    ctx.owner is @interop.Host(host) &&
    @resource.belongs_to(path, host.channel) else {
    return (@cmd.batch(cmds), state)
  }
  let active = ctx.active_history_diff is None && ctx.active_file == Some(path)
  let attached = state.owner == Some(owner) &&
    ctx.owner == owner &&
    state.accepts_surface_epoch(ctx, owner, epoch) &&
    document.edit_mode &&
    current == sig
  if next.write is Idle &&
    dispatch is Some(emit) &&
    (job.recheck || !attached || failure is Some(PdfEditConflict)) {
    cmds.push(
      stat_files(
        emit,
        host,
        state.request_epoch,
        [path],
        recheck_diagnostics=false,
      ),
    )
  }
  guard attached else { return (@cmd.batch(cmds), state) }
  state = { ..state, error: failure, }
  if saved is Ok(_) {
    let updated = {
      ..next.baseline,
      page: document.page,
      rotation: document.rotation,
      status: document.status,
      pages: document.pages,
      outline: document.outline,
      search: None,
    }
    let docs = state.docs.copy()
    docs[path] = {
      ..doc,
      state: TabPdf(document=updated, sig=next.sig),
      stale: false,
    }
    state = { ..state, docs, }
    if active && dispatch is Some(emit) {
      let edited_page = if updated.status is PdfReady {
        Some(page)
      } else {
        None
      }
      cmds.push(
        show_pdf_document(
          emit,
          state,
          ctx,
          path,
          updated,
          next.sig,
          edited_page?,
        ),
      )
    }
  } else if active && dispatch is Some(emit) {
    cmds.push(
      after_render_effect(() => clear_pdf_saved_previews(OfficeSurfaceId)),
    )
    cmds.push(sync_pdf_edit_mode_command(emit, state, ctx, path, sig, document))
  }
  (@cmd.batch(cmds), state)
}
