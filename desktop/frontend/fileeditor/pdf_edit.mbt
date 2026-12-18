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
fn submit_pdf_text_edit(
  dispatch : @cmd.Emit[Msg],
  owner : @interop.ConversationIdentity,
  epoch : Int32,
  path : @common.Uri,
  sig : String,
  generation : Int32,
  page : Int32,
  line_id : String,
  expected_text : String,
  replacement_text : String,
) -> @cmd.Cmd {
  guard owner is @interop.Host(host) && @resource.belongs_to(path, host.channel) else {
    return @cmd.none
  }
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result = try {
        let reply = @interop.bridge_request(
          host.channel,
          @commands.fs_edit_pdf_text,
          {
            path: path.path,
            expected_sig: sig,
            page,
            line_id,
            expected_text,
            replacement_text,
          },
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
        (page, line_id, expected_text, replacement_text) => {
          scheduler.add(
            dispatch(
              PdfTextEditCommitted(
                owner~,
                epoch~,
                path~,
                sig~,
                generation~,
                page~,
                line_id~,
                expected_text~,
                replacement_text~,
              ),
            ),
          )
        },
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
    PdfTextEditCommitted(
      owner~,
      epoch~,
      path=commit_path,
      sig=commit_sig,
      generation~,
      page~,
      line_id~,
      expected_text~,
      replacement_text~,
    ) => {
      guard state.accepts_pdf_callback(
          ctx, owner, epoch, commit_path, commit_sig, generation,
        ) &&
        document.edit_mode &&
        document.status is PdfReady &&
        document.saving_line is None &&
        expected_text != replacement_text else {
        // Never leave a disabled saving <input> stranded if a commit was fenced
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
      let cmd = match dispatch {
        Some(emit) =>
          submit_pdf_text_edit(
            emit, owner, epoch, path, sig, generation, page, line_id, expected_text,
            replacement_text,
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
          // Keep `status: PdfReady` across in-place edits so the viewer never
          // flashes a full-screen loading overlay or disables toolbar controls;
          // the active surface double-buffers the edited page canvas in place.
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
  #|  // Rebind live session callbacks immediately so scroll, zoom, rotation, and
  #|  // selections use the updated `(sig, generation)` token without delay.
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
  #|      const newPage = await newDoc.getPage(editedPage);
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
  #|        if (i + 1 === editedPage) {
  #|          pv.pdfPage = newPage;
  #|        } else if (pv.pdfPage) {
  #|          const pageNo = i + 1;
  #|          newDoc.getPage(pageNo).then(p => {
  #|            if (session.doc === newDoc) pv.pdfPage = p;
  #|          }).catch(() => {});
  #|        }
  #|      }
  #|      const pageView = session.viewer.getPageView?.(editedPage - 1);
  #|      if (pageView && typeof pageView.reset === "function" && typeof pageView.draw === "function") {
  #|        pageView.pdfPage = newPage;
  #|        // `keepCanvasWrapper: true` renders onto an offscreen canvas and swaps
  #|        // `prevCanvas` atomically when `draw()` completes; clearing the hot-swap
  #|        // preview right after `draw()` eliminates any frame of old canvas text.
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
  on_commit : (Int32, String, String, String) -> Unit,
) -> Unit =
  #|(surfaceId, linesJson, savingLineId, editLabel, readonlyLabel, onCommit) => {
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
  #|  const resolveCssFontFamily = (line) => {
  #|    const clean = cleanPdfFontName(line.font_family);
  #|    const norm = clean.toLowerCase().replace(/[^a-z0-9]/g, "");
  #|    const families = [];
  #|    const push = (...names) => {
  #|      for (const n of names) {
  #|        if (n && !families.includes(n)) families.push(n);
  #|      }
  #|    };
  #|    if (norm.includes("pingfang")) {
  #|      push('"PingFang SC"', '"Hiragino Sans GB"');
  #|    } else if (norm.includes("hiraginosans")) {
  #|      push('"Hiragino Sans GB"');
  #|    } else if (norm.includes("stheiti") || norm.includes("simhei") || norm.includes("heiti")) {
  #|      push('"Heiti SC"', '"STHeiti"', '"SimHei"', '"Hiragino Sans GB"');
  #|    } else if (norm.includes("yahei")) {
  #|      push('"Microsoft YaHei"', '"Hiragino Sans GB"');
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
  #|      push('"Songti SC"', '"STSong"', '"SimSun"', '"Noto Serif CJK SC"');
  #|    } else if (norm.includes("kaiti") || norm.includes("stkaiti") || norm.includes("fandolkai")) {
  #|      push('"Kaiti SC"', '"STKaiti"', '"KaiTi"', '"Songti SC"', '"STSong"');
  #|    } else if (norm.includes("fangsong")) {
  #|      push('"FangSong"', '"STFangsong"', '"Songti SC"', '"STSong"');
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
  #|      push('"Arial"', '"Helvetica"', '"Helvetica Neue"', '"Liberation Sans"');
  #|    } else if (norm.includes("calibri") || norm.includes("carlito")) {
  #|      push('"Calibri"', '"Carlito"', '"Liberation Sans"');
  #|    } else if (norm.includes("cambria")) {
  #|      push('"Cambria"', '"Times New Roman"', '"Times"', '"Liberation Serif"');
  #|    } else if (norm.includes("georgia")) {
  #|      push('"Georgia"', '"Times New Roman"', '"Times"', '"Liberation Serif"');
  #|    } else if (norm.includes("menlo")) {
  #|      push('"Menlo"', '"Consolas"', '"Courier New"', '"Courier"', '"Liberation Mono"');
  #|    } else if (norm.includes("consolas")) {
  #|      push('"Consolas"', '"Menlo"', '"Courier New"', '"Liberation Mono"');
  #|    } else if (norm.includes("courier")) {
  #|      push('"Courier New"', '"Courier"', '"Liberation Mono"', '"Menlo"');
  #|    } else if (
  #|      norm.includes("dejavusansmono") ||
  #|      norm.includes("firamono") ||
  #|      norm.includes("firacode") ||
  #|      norm.includes("jetbrainsmono")
  #|    ) {
  #|      const stripped = clean.replace(/-(Regular|Bold|Italic|Oblique|Medium|Semibold|Light|Book).*$/i, "");
  #|      if (stripped) push(`"${stripped.replace(/"/g, "")}"`);
  #|      push('"Menlo"', '"Consolas"', '"DejaVu Sans Mono"', '"Liberation Mono"');
  #|    } else if (clean) {
  #|      const stripped = clean.replace(/-(Regular|Bold|Italic|Oblique|Medium|Semibold|Demi|Light|Thin|Black|Heavy|W[0-9]|PSMT|MT).*$/i, "");
  #|      if (stripped) push(`"${stripped.replace(/"/g, "")}"`);
  #|    }
  #|    // Align category fallbacks 1:1 with `host_system_font_candidates` and
  #|    // `bundled_office_font_files` so live editing preview matches embedded glyphs on save.
  #|    if (line.is_monospace) {
  #|      push('"Menlo"', '"Consolas"', '"Courier New"', '"Courier"', '"DejaVu Sans Mono"', '"Liberation Mono"', '"Hiragino Sans GB"', '"Heiti SC"', '"Microsoft YaHei"', '"Noto Sans CJK SC"', "monospace");
  #|    } else if (line.is_serif) {
  #|      push('"Times New Roman"', '"Times"', '"Georgia"', '"Liberation Serif"', '"DejaVu Serif"', '"Songti SC"', '"STSong"', '"SimSun"', '"Noto Serif CJK SC"', "serif");
  #|    } else {
  #|      push('"Helvetica"', '"Helvetica Neue"', '"Arial"', '"Calibri"', '"Carlito"', '"Liberation Sans"', '"DejaVu Sans"', '"Hiragino Sans GB"', '"Heiti SC"', '"STHeiti"', '"Microsoft YaHei"', '"Noto Sans CJK SC"', '"PingFang SC"', '"Noto Sans SC Variable"', "sans-serif");
  #|    }
  #|    return families.join(", ");
  #|  };
  #|  const resolveFontWeight = (line) => {
  #|    const lower = cleanPdfFontName(line.font_family).toLowerCase();
  #|    if (lower.includes("heavy") || lower.includes("black") || lower.includes("w8") || lower.includes("w9")) return "800";
  #|    if (line.is_bold || lower.includes("bold") || lower.includes("w7")) return "700";
  #|    if (lower.includes("semibold") || lower.includes("demi") || lower.includes("w6")) return "600";
  #|    if (lower.includes("medium") || lower.includes("w5")) return "500";
  #|    if (lower.includes("light") || lower.includes("w2")) return "300";
  #|    return "400";
  #|  };
  #|  const resolveLineTypography = (line, scale) => {
  #|    const fontSize = Math.max(4, line.font_size_user * scale);
  #|    const fontFamily = resolveCssFontFamily(line);
  #|    const fontWeight = resolveFontWeight(line);
  #|    const fontStyle = line.is_italic ? "italic" : "normal";
  #|    const fontShorthand = `${fontStyle} ${fontWeight} ${fontSize}px ${fontFamily}`;
  #|    const textColor = typeof line.text_color === "string" ? line.text_color.trim() : "";
  #|    return { fontSize, fontFamily, fontWeight, fontStyle, fontShorthand, textColor };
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
  #|      if (w <= 0 || h <= 0 || w > 8192 || h > 2048) {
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
  #|      // When `pdflite` resolved an exact mathematical vector fill color from
  #|      // the PDF content stream (`Device*`, `ICCBased`, `Cal*`, `Lab`, `Indexed`,
  #|      // `Separation`, `DeviceN`), use it directly without anti-aliasing dilution.
  #|      // Only sample interior glyph pixels for non-solid `/Pattern` fills (`""`).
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
  #|        if (bgLum < 40) return { bg: "#ffffff", fg: defaultFg };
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
  #|  const caretIndexFromClick = (text, typo, offsetX) => {
  #|    if (!text || offsetX <= 0) return 0;
  #|    let bestIdx = 0;
  #|    let bestDist = offsetX;
  #|    let u16 = 0;
  #|    for (const ch of text) {
  #|      u16 += ch.length;
  #|      const w = measureTextPx(text.slice(0, u16), typo);
  #|      const dist = Math.abs(w - offsetX);
  #|      if (dist <= bestDist) {
  #|        bestDist = dist;
  #|        bestIdx = u16;
  #|      } else if (w > offsetX) {
  #|        break;
  #|      }
  #|    }
  #|    return bestIdx;
  #|  };
  #|  const baselineCache = new Map();
  #|  const measureInputBaselineOffset = (layer, typo, inputHeight) => {
  #|    const key = `${typo.fontShorthand}|${inputHeight}`;
  #|    const cached = baselineCache.get(key);
  #|    if (typeof cached === "number") return cached;
  #|    if (layer && layer.isConnected && typeof layer.getBoundingClientRect === "function") {
  #|      const wrap = document.createElement("div");
  #|      wrap.style.cssText = "position:absolute;left:0;top:0;visibility:hidden;pointer-events:none;white-space:nowrap;line-height:0;";
  #|      const probeInput = document.createElement("input");
  #|      probeInput.type = "text";
  #|      probeInput.size = 1;
  #|      probeInput.value = "Hg国";
  #|      probeInput.className = "pdf-inplace-edit-input";
  #|      probeInput.style.position = "static";
  #|      probeInput.style.display = "inline-block";
  #|      probeInput.style.verticalAlign = "baseline";
  #|      probeInput.style.width = "40px";
  #|      probeInput.style.height = `${inputHeight}px`;
  #|      probeInput.style.fontFamily = typo.fontFamily;
  #|      probeInput.style.fontWeight = typo.fontWeight;
  #|      probeInput.style.fontStyle = typo.fontStyle;
  #|      probeInput.style.fontSize = `${typo.fontSize}px`;
  #|      const probeSpan = document.createElement("span");
  #|      probeSpan.style.cssText = "display:inline-block;width:0;height:0;vertical-align:baseline;overflow:hidden;";
  #|      wrap.appendChild(probeInput);
  #|      wrap.appendChild(probeSpan);
  #|      layer.appendChild(wrap);
  #|      const inRect = probeInput.getBoundingClientRect();
  #|      const spRect = probeSpan.getBoundingClientRect();
  #|      safeRemove(wrap);
  #|      if (inRect.height > 0) {
  #|        const cssScale = inRect.height / inputHeight;
  #|        const rawDiff = (spRect.top - inRect.top) / (cssScale > 0 ? cssScale : 1);
  #|        if (Number.isFinite(rawDiff) && rawDiff > 0 && rawDiff <= inputHeight * 1.2) {
  #|          baselineCache.set(key, rawDiff);
  #|          return rawDiff;
  #|        }
  #|      }
  #|    }
  #|    const { ascent, descent } = measureVerticalMetrics(typo, inputHeight);
  #|    const fallback = (inputHeight - (ascent + descent)) / 2 + ascent;
  #|    baselineCache.set(key, fallback);
  #|    return fallback;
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
  #|  const computeLineGeometry = (pageEl, viewport, line) => {
  #|    const cssScaleX = viewport.width > 0 && pageEl.clientWidth > 0 ? pageEl.clientWidth / viewport.width : 1;
  #|    const cssScaleY = viewport.height > 0 && pageEl.clientHeight > 0 ? pageEl.clientHeight / viewport.height : 1;
  #|    const [rawX1, rawY1] = viewport.convertToViewportPoint(line.min_x, line.min_y);
  #|    const [rawX2, rawY2] = viewport.convertToViewportPoint(line.max_x, line.max_y);
  #|    const baseUserX = typeof line.baseline_x === "number" ? line.baseline_x : line.min_x;
  #|    const baseUserY = typeof line.baseline_y === "number" ? line.baseline_y : line.min_y + (line.max_y - line.min_y) * 0.2;
  #|    const [, rawBaseY] = viewport.convertToViewportPoint(baseUserX, baseUserY);
  #|    const vx1 = rawX1 * cssScaleX;
  #|    const vy1 = rawY1 * cssScaleY;
  #|    const vx2 = rawX2 * cssScaleX;
  #|    const vy2 = rawY2 * cssScaleY;
  #|    const left = Math.min(vx1, vx2);
  #|    const top = Math.min(vy1, vy2);
  #|    const width = Math.max(6, Math.abs(vx2 - vx1));
  #|    const height = Math.max(4, Math.abs(vy2 - vy1));
  #|    const baseY = rawBaseY * cssScaleY;
  #|    const scale = (viewport.scale || 1) * cssScaleY;
  #|    const typo = resolveLineTypography(line, scale);
  #|    return { left, top, width, height, baseY, typo };
  #|  };
  #|  const applyEditorMetrics = (pageEl, layer, geom, line, input, mask, colors) => {
  #|    const { left, top, width, height, baseY, typo } = geom;
  #|    const { ascent, descent } = measureVerticalMetrics(typo, height);
  #|    const inputHeight = Math.max(Math.ceil(ascent + descent), Math.ceil(height));
  #|    const baselineOffset = measureInputBaselineOffset(layer, typo, inputHeight);
  #|    input.style.left = `${left}px`;
  #|    input.style.top = `${baseY - baselineOffset}px`;
  #|    input.style.height = `${inputHeight}px`;
  #|    input.style.fontFamily = typo.fontFamily;
  #|    input.style.fontWeight = typo.fontWeight;
  #|    input.style.fontStyle = typo.fontStyle;
  #|    input.style.fontSize = `${typo.fontSize}px`;
  #|    input.style.color = colors.fg;
  #|    const measured = measureTextPx(input.value, typo);
  #|    const baseFloor = input.value === line.text ? width : Math.max(Math.ceil(typo.fontSize), 8);
  #|    const pageWidth = pageEl?.clientWidth || 0;
  #|    const maxAllowed = pageWidth > left + 24 ? pageWidth - left - 4 : 4096;
  #|    let nextW = Math.min(maxAllowed, Math.max(baseFloor, Math.ceil(measured + 3)));
  #|    input.style.width = `${nextW}px`;
  #|    if (input.isConnected && input.scrollWidth > nextW && nextW < maxAllowed) {
  #|      nextW = Math.min(maxAllowed, input.scrollWidth + 2);
  #|      input.style.width = `${nextW}px`;
  #|    }
  #|    // Keep the opaque background mask tightly clipped to the PDF line's own
  #|    // vertical bbox (`top..top + height`) so adjacent lines' descenders or
  #|    // ascenders are never clipped while still masking extended typed text.
  #|    mask.style.left = `${left - 0.5}px`;
  #|    mask.style.top = `${top}px`;
  #|    mask.style.width = `${Math.max(width, nextW) + 1}px`;
  #|    mask.style.height = `${height}px`;
  #|    mask.style.background = colors.bg;
  #|  };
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
  #|        const geom = computeLineGeometry(pageEl, viewport, line);
  #|        const { left, top, width, height } = geom;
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
  #|        box.style.left = `${left - 1}px`;
  #|        box.style.top = `${top}px`;
  #|        box.style.width = `${width + 2}px`;
  #|        box.style.height = `${height}px`;
  #|        box.onpointerdown = line.editable ? (ev) => {
  #|          ev.stopPropagation();
  #|          if (disposed || isBusy()) return;
  #|          // If another line's editor is currently open with unsaved edits,
  #|          // record this clicked line before `blur` commits the first edit so
  #|          // the fresh overlay automatically opens this line once saving completes.
  #|          if (activeInput && activeInput.line.line_id !== line.line_id && activeInput.el.value !== activeInput.line.text) {
  #|            const rect = box.getBoundingClientRect();
  #|            const clickOffsetX = ev.clientX >= rect.left ? Math.max(0, ev.clientX - rect.left - 1) : null;
  #|            host.__openSeekPdfPendingEditTarget = {
  #|              page: line.page,
  #|              pageLineIndex,
  #|              prevText: line.text,
  #|              clickOffsetX,
  #|            };
  #|          }
  #|        } : null;
  #|        box.onclick = line.editable ? (ev) => {
  #|          ev.preventDefault();
  #|          ev.stopPropagation();
  #|          if (disposed || isBusy()) return;
  #|          const rect = box.getBoundingClientRect();
  #|          const clickOffsetX = ev.detail > 0 ? Math.max(0, ev.clientX - rect.left - 1) : null;
  #|          const latestGeom = computeLineGeometry(pageEl, viewport, line);
  #|          openInlineEditor(pageEl, layer, box, line, latestGeom, clickOffsetX);
  #|        } : null;
  #|        if (activeInput && activeInput.line.line_id === line.line_id && activeInput.el.isConnected) {
  #|          activeInput.geom = geom;
  #|          applyEditorMetrics(pageEl, layer, geom, line, activeInput.el, activeInput.mask, activeInput.colors);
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
  #|  const openInlineEditor = (pageEl, layer, box, line, initialGeom, clickOffsetX) => {
  #|    if (disposed || isBusy()) return;
  #|    if (activeInput && activeInput.line.line_id === line.line_id) return;
  #|    closeActiveInput(false);
  #|    try {
  #|      window.getSelection?.()?.removeAllRanges?.();
  #|    } catch {}
  #|    const colors = sampleLineColors(
  #|      pageEl,
  #|      initialGeom.left,
  #|      initialGeom.top,
  #|      initialGeom.width,
  #|      initialGeom.height,
  #|      initialGeom.typo.textColor,
  #|    );
  #|    const mask = document.createElement("div");
  #|    mask.className = "pdf-inplace-edit-mask";
  #|    const input = document.createElement("input");
  #|    input.type = "text";
  #|    input.size = 1;
  #|    input.className = "pdf-inplace-edit-input";
  #|    input.dataset.pdfEditInput = line.line_id;
  #|    input.value = line.text;
  #|    input.spellcheck = false;
  #|    input.autocomplete = "off";
  #|    input.setAttribute("aria-label", editLabel);
  #|    box.style.visibility = "hidden";
  #|    let composing = false;
  #|    let finished = false;
  #|    const state = { line, box, el: input, mask, colors, geom: initialGeom, cancel: () => { finished = true; } };
  #|    const syncWidth = () => {
  #|      applyEditorMetrics(pageEl, layer, state.geom, line, input, mask, state.colors);
  #|    };
  #|    const commit = () => {
  #|      if (disposed || finished) return;
  #|      finished = true;
  #|      const nextText = input.value;
  #|      if (nextText === line.text) {
  #|        delete host.__openSeekPdfPendingEditTarget;
  #|        closeActiveInput(true);
  #|        return;
  #|      }
  #|      setCommittingState(true);
  #|      input.readOnly = true;
  #|      input.tabIndex = -1;
  #|      input.classList.add("saving");
  #|      onCommit(line.page, line.line_id, line.text, nextText);
  #|    };
  #|    input.addEventListener("compositionstart", () => { composing = true; });
  #|    input.addEventListener("compositionend", () => { composing = false; syncWidth(); });
  #|    input.addEventListener("input", syncWidth);
  #|    input.addEventListener("keydown", (ev) => {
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
  #|    input.addEventListener("blur", () => {
  #|      if (disposed || finished) return;
  #|      commit();
  #|    });
  #|    layer.appendChild(mask);
  #|    layer.appendChild(input);
  #|    activeInput = state;
  #|    syncWidth();
  #|    input.focus({ preventScroll: true });
  #|    if (typeof clickOffsetX === "number") {
  #|      const caret = caretIndexFromClick(line.text, state.geom.typo, clickOffsetX);
  #|      try {
  #|        input.setSelectionRange(caret, caret);
  #|      } catch {}
  #|    } else {
  #|      input.select();
  #|    }
  #|    input.scrollLeft = 0;
  #|  };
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
  #|        openInlineEditor(pageEl, layer, box, nextLine, geom, target.clickOffsetX);
  #|      }
  #|    }
  #|  };
  #|  host.__openSeekPdfTextEditRelayout = layoutBoxes;
  #|  host.__openSeekPdfTextEditFlushPending = flushPendingEditTarget;
  #|  host.__openSeekPdfTextEditDispose = (removeDom = true) => {
  #|    disposed = true;
  #|    if (frame) cancelAnimationFrame(frame);
  #|    frame = 0;
  #|    if (eventBus && typeof eventBus.off === "function") {
  #|      for (const name of busEvents) eventBus.off(name, scheduleLayout);
  #|    }
  #|    if (observer) observer.disconnect();
  #|    if (host.__openSeekPdfTextEditRelayout === layoutBoxes) {
  #|      delete host.__openSeekPdfTextEditRelayout;
  #|    }
  #|    if (host.__openSeekPdfTextEditFlushPending === flushPendingEditTarget) {
  #|      delete host.__openSeekPdfTextEditFlushPending;
  #|    }
  #|    const keepPreview = !removeDom && Boolean(host.__openSeekPdfHotSwapping);
  #|    closeActiveInput(false, keepPreview);
  #|    if (removeDom) {
  #|      delete host.dataset.pdfEditMode;
  #|      delete host.__openSeekPdfPendingEditTarget;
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
  #|  flushPendingEditTarget();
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
  #|    delete host.__openSeekPdfHotSwapping;
  #|    for (const layer of Array.from(host.querySelectorAll(".pdf-inplace-edit-layer"))) {
  #|      if (layer.parentNode) layer.parentNode.removeChild(layer);
  #|    }
  #|  }
  #|}
