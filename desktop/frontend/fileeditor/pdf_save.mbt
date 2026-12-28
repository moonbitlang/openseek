///|
// A rewrite may renumber content operators, even in another block on the
// same page. Only reuse a queued edit at the same bounds and with the same
// text and span layout. Never choose a target by its array index.
fn rebase_pdf_queue(
  job : PdfJob,
  lines : Array[@protocol.PdfEditableLine],
  sig : String,
) -> Array[PdfPendingEdit]? {
  let result = []
  for item in job.write.queue().iter().drop(1) {
    guard pdf_match_line(item.original, lines) is Some(line) else {
      return None
    }
    result.push({
      ..item,
      edit: { ..item.edit, expected_sig: sig, block_id: line.block_id, },
    })
  }
  Some(result)
}

///|
pub(all) struct PdfSaved {
  bytes : Bytes
  sig : String
  lines : Array[@protocol.PdfEditableLine]
  typst_sync : @protocol.PdfTypstSync
}

///|
fn PdfJob::finished(
  self : PdfJob,
  path : @common.Uri,
  page : Int32,
  result : Result[PdfSaved, Failure],
) -> Msg {
  PdfTextEditFinished(
    owner=self.owner,
    epoch=self.epoch,
    path~,
    sig=self.sig,
    generation=self.baseline.generation,
    page~,
    result~,
  )
}

///|
fn host_pdf_result(
  reply : @protocol.EditPdfTextReply,
) -> Result[PdfSaved, Failure] {
  match reply {
    PdfTextSaved(data_base64~, sig~, lines~, typst_sync~) => {
      let bytes = @base64.decode(data_base64) catch {
        _ => return Err(PdfPreviewFailed)
      }
      Ok({ bytes, sig, lines, typst_sync, })
    }
    PdfTextConflict(..) => Err(PdfEditConflict)
    PdfTextRefused(message~) => Err(Diagnostic(message))
    PdfTextPreview(..) => Err(PdfPreviewFailed)
  }
}

///|
fn submit_pdf_write(
  dispatch : @cmd.Emit[Msg],
  path : @common.Uri,
  job : PdfJob,
) -> @cmd.Cmd {
  let workspace = job.workspace.map(root => root.path)
  let (page, payload) = match job.write {
    Saving([{ edit, .. }, ..], ..) =>
      (edit.page, @protocol.ReplaceText(edit, workspace~))
    Restoring(kind, ..) => {
      guard job.baseline.history_target(kind) is Some(target) else {
        return @cmd.none
      }
      let typst_restore : @protocol.PdfTypstRestore? = if target.typst_patches.is_empty() {
        None
      } else {
        Some({
          direction: match kind {
            PdfHistoryUndo => TypstUndo
            PdfHistoryRedo => TypstRedo
          },
          patches: target.typst_patches,
        })
      }
      (
        target.page,
        @protocol.RestoreSnapshot(
          path=path.path,
          workspace~,
          typst_restore~,
          expected_sig=job.sig,
          data_base64=@base64.encode(target.bytes),
        ),
      )
    }
    _ => return @cmd.none
  }
  match job.owner {
    Cloud(..) =>
      dispatch(PdfCloudWrite(path~, job~, page~, action=Prepare(payload)))
    Host(host) =>
      pdf_command(dispatch, () => {
        let result = host_pdf_result(
          @interop.bridge_request(
            host.channel,
            @commands.fs_edit_pdf_text,
            payload,
          ),
        ) catch {
          error => Err(Bridge(@interop.bridge_problem(error)))
        }
        job.finished(path, page, result)
      })
  }
}

///|
fn PdfJob::saved(
  self : PdfJob,
  path : @common.Uri,
  page : Int32,
  generation : Int32,
  reply : Result[PdfSaved, Failure],
) -> Result[
  (PdfJob, Failure?, @mention_context.PdfManualEdit?, Array[String]),
  Failure,
] {
  let { bytes, sig, lines, typst_sync, } = match reply {
    Ok(result) => result
    Err(error) => return Err(error)
  }
  let doc = self.baseline
  let pdf_display_path = self.workspace
    .bind(root => @resource.relative_to(path, root))
    .map(rel => rel.to_string())
    .unwrap_or(path.path)
  let (undo_stack, redo_stack, manual_edit) = doc.history_after_write(
    self.write,
    page,
    bytes,
    typst_sync,
    pdf_display_path,
  )
  let synced_typst_paths = match typst_sync {
    TypstSynced(patches~) => patches.map(p => p.path)
    _ => []
  }
  let baseline = {
    ..doc,
    bytes,
    generation,
    undo_stack,
    redo_stack,
    // A Cloud content hash can become current again after an external undo.
    known_sigs: match self.owner {
      Host(_) =>
        push_known_pdf_sig(push_known_pdf_sig(doc.known_sigs, self.sig), sig)
      Cloud(..) => []
    },
    text_lines: PdfTextLinesReady(lines),
  }
  let after = match self.write {
    Saving(_, after~) | Restoring(_, after~) => after
    Idle => []
  }
  let rebased = rebase_pdf_queue(self, lines, sig)
  let write = match rebased {
    Some([_, ..] as queue) => Saving(queue, after~)
    Some([]) => baseline.next_history(after)
    None => Idle
  }
  Ok(
    (
      { ..self, baseline, sig, write, },
      if rebased is None {
        Some(PdfEditConflict)
      } else {
        None
      },
      manual_edit,
      synced_typst_paths,
    ),
  )
}

///|
fn PdfPendingEdit::draft(self : PdfPendingEdit) -> PdfDraft {
  let edit = self.edit
  {
    page: edit.page,
    line_id: edit.block_id,
    original: self.original.text,
    text: edit.segments.join(""),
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
    job.baseline.generation == generation else {
    return (@cmd.none, state)
  }
  let saved = job.saved(path, page, state.pdf_generation + 1, result)
  let (next, failure, manual_edit, synced_typst_paths) = match saved {
    Ok(outcome) => outcome
    Err(error) => ({ ..job, write: Idle, }, Some(error), None, [])
  }
  let pdf_jobs = state.pdf_jobs.copy()
  if next.write is Idle {
    pdf_jobs.remove(path)
  } else {
    pdf_jobs[path] = next
  }
  let pdf_manual_edits_outbox = match manual_edit {
    Some(edit) => [..state.pdf_manual_edits_outbox, (owner, edit)]
    None => state.pdf_manual_edits_outbox
  }
  let mut state = {
    ..state,
    pdf_jobs,
    pdf_manual_edits_outbox,
    pdf_generation: if saved is Ok(_) {
      next.baseline.generation
    } else {
      state.pdf_generation
    },
  }
  let cmds = []
  fn refresh(
    emit : @cmd.Emit[Msg],
    who : @interop.ConversationIdentity,
    paths : Array[@common.Uri],
  ) -> @cmd.Cmd {
    match who {
      Host(host) =>
        stat_files(
          emit,
          host,
          state.request_epoch,
          paths,
          recheck_diagnostics=false,
        )
      Cloud(session~, ..) =>
        cloud_stat_files(
          emit,
          ctx,
          session,
          state.request_epoch,
          paths,
          state.docs,
          baseline=false,
          recheck_diagnostics=false,
        )
    }
  }
  if !synced_typst_paths.is_empty() && dispatch is Some(emit) {
    let paths = state.docs
      .keys()
      .filter(uri => {
        synced_typst_paths.contains(uri.path) &&
        (match owner {
          Host(host) => @resource.channel(uri) == Some(host.channel)
          Cloud(..) =>
            owner == ctx.owner &&
            ctx.cloud_file_target(uri) is Some((Workspace, _))
        })
      })
      .collect()
    if !paths.is_empty() {
      cmds.push(refresh(emit, owner, paths))
    }
  }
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
    pdf_supports_edit(state, ctx, path) else {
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
    cmds.push(refresh(emit, ctx.owner, [path]))
  }
  guard attached else { return (@cmd.batch(cmds), state) }
  state = { ..state, error: failure, }
  if saved is Ok(_) {
    if active &&
      next.baseline.text_lines is PdfTextLinesReady(lines) &&
      current_pdf_overlay(OfficeSurfaceId)
      is Some({ view, active: Some(editor), .. }) &&
      view.path == path.path &&
      view.generation == document.generation &&
      pdf_match_line(editor.input.line, lines) is None {
      state = state.keep_active_pdf_draft(ctx, path)
    }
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
