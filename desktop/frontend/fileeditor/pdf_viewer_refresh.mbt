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
        load_pdf_renderer,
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
extern "js" fn hot_swap_edited_pdf_document(
  surface_id : String,
  load_renderer : () -> @js.Promise[@js.Value],
  bytes : Bytes,
  edited_page : Int32,
  on_selection : (String) -> Unit,
  on_state : (String) -> Unit,
  on_fallback_reload : () -> Unit,
) -> Unit =
  #|(surfaceId, loadRenderer, bytes, editedPage, onSelection, onState, onFallbackReload) => {
  #|  if (typeof document !== "object") return;
  #|  const host = document.getElementById(surfaceId);
  #|  const session = host?.__officeViewerPdf;
  #|  if (!host || !session?.alive || !session.viewer?.getPageView) {
  #|    onFallbackReload();
  #|    return;
  #|  }
  #|  if (session.options) {
  #|    session.options.onSelection = onSelection;
  #|    session.options.onState = onState;
  #|  }
  #|  // A superseding save inherits every page still waiting for a redraw.
  #|  const dirty = session.editSwap?.dirty ?? new Set();
  #|  dirty.add(editedPage);
  #|  const swap = { dirty };
  #|  session.editSwap = swap;
  #|  const current = () => session.alive && host.__officeViewerPdf === session && session.editSwap === swap;
  #|  (async () => {
  #|    let newTask = null, retiredTask;
  #|    try {
  #|      const pdfjs = await loadRenderer();
  #|      if (!current()) return;
  #|      const copy = Uint8Array.from(bytes);
  #|      const byteLength = copy.byteLength;
  #|      const digest = await crypto.subtle.digest("SHA-256", copy);
  #|      const sha256 = [...new Uint8Array(digest)].map(x => x.toString(16).padStart(2, "0")).join("");
  #|      newTask = pdfjs.open(copy);
  #|      const newDoc = await newTask.promise;
  #|      if (!current()) {
  #|        newTask.destroy().catch(() => {});
  #|        return;
  #|      }
  #|      const viewer = session.viewer;
  #|      if (viewer.pagesCount !== newDoc.numPages) throw new Error("PDF page count changed");
  #|      // PDFViewer.setDocument tears down the viewport and focused input.
  #|      // Rebind loaded views together before retiring their previous worker.
  #|      const pages = [];
  #|      for (let i = 0; i < newDoc.numPages; i++) {
  #|        const view = viewer.getPageView(i);
  #|        if (view?.pdfPage || dirty.has(i + 1)) pages.push(i + 1);
  #|      }
  #|      const proxies = await Promise.all(pages.map(n => newDoc.getPage(n)));
  #|      if (!current()) {
  #|        newTask.destroy().catch(() => {});
  #|        return;
  #|      }
  #|      retiredTask = session.task;
  #|      session.task = newTask;
  #|      session.doc = newDoc;
  #|      session.identity = {
  #|        sha256,
  #|        byte_length: byteLength,
  #|        parser: { name: "pdfjs", version: pdfjs.version },
  #|        fingerprints: newDoc.fingerprints,
  #|        page_count: newDoc.numPages,
  #|      };
  #|      session.pages?.clear?.();
  #|      session.viewer.pdfDocument = newDoc;
  #|      session.links?.setDocument?.(newDoc);
  #|      session.find?.setDocument?.(newDoc);
  #|      for (const [i, number] of pages.entries()) {
  #|        viewer.getPageView(number - 1).pdfPage = proxies[i];
  #|      }
  #|      for (const number of dirty) {
  #|        if (!current()) return;
  #|        const pageView = viewer.getPageView(number - 1);
  #|        pageView.reset({ keepCanvasWrapper: true });
  #|        // draw() transitions to RUNNING synchronously. Give the running
  #|        // page priority or PDF.js may pause it behind a prefetched page.
  #|        const drawing = pageView.draw();
  #|        pageView.renderingQueue?.renderView(pageView);
  #|        await drawing;
  #|      }
  #|    } catch {
  #|      if (newTask && newTask !== session.task) newTask.destroy().catch(() => {});
  #|      if (current()) onFallbackReload();
  #|    } finally {
  #|      retiredTask?.destroy?.().catch(() => {});
  #|      if (current()) {
  #|        delete session.editSwap;
  #|        host.__openSeekPdfEditor?.afterRefresh();
  #|      }
  #|    }
  #|  })();
  #|}
