///|
#external
priv type PdfSession

///|
// language = javascript
extern "js" fn pdf_session(el : @dom.Element) -> @js.Nullable[PdfSession] =
  #|el => el.__officeViewerPdf ?? null

///|
// language = javascript
extern "js" fn PdfSession::viewport(
  self : PdfSession,
  page : Int32,
) -> @js.Nullable[PdfViewport] =
  #|(session,n) => session.viewer?.getPageView(n-1)?.viewport ?? null

///|
// language = javascript
extern "js" fn PdfSession::pending_pages(
  self : PdfSession,
) -> @js.Nullable[FixedArray[Int32]] =
  #|session => session.editSwap ?? null

///|
// PDF.js owns page nodes and may replace a canvas wrapper while scrolling.
// language = javascript
extern "js" fn PdfSession::observe(
  self : PdfSession,
  host : @dom.Element,
  layout : () -> Unit,
) -> () -> Unit =
  #|(session,host,layout) => {
  #|  let frame;
  #|  const schedule = () => {
  #|    frame ??= requestAnimationFrame(() => { frame = null; layout(); });
  #|  };
  #|  const bus = session.bus ?? session.eventBus;
  #|  const events = ["pagerendered", "scalechanging", "rotationchanging", "pagesloaded"];
  #|  for (const name of events) bus?.on(name, schedule);
  #|  const observer = new MutationObserver(records => {
  #|    if (records.some(r => !r.target.closest?.(".pdf-inplace-edit-layer"))) schedule();
  #|  });
  #|  observer.observe(host, {childList:true,subtree:true});
  #|  return () => {
  #|    observer.disconnect();
  #|    if (frame != null) cancelAnimationFrame(frame);
  #|    for (const name of events) bus?.off(name, schedule);
  #|  };
  #|}

///|
// Keep pending redraws on the viewer. The overlay can be closed and
// reopened while the same PDF.js session finishes loading a save.
fn refresh_pdf_page(
  bytes : Bytes,
  page : Int32,
  on_selection : (String) -> @cmd.Cmd,
  on_state : (String) -> @cmd.Cmd,
  reload : @cmd.Cmd,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    scheduler => {
      guard pdf_surface(OfficeSurfaceId).to_option() is Some(host) &&
        pdf_session(host).to_option() is Some(session) else {
        scheduler.add(reload)
        return
      }
      let previous = session.pending_pages().to_option().unwrap_or([])
      let pages = FixedArray::from_iter(
        previous.iter().filter(n => n != page).concat([page].iter()),
      )
      session.begin_refresh(pages, s => scheduler.add(on_selection(s)), e => {
        scheduler.add(on_state(e))
      })
      let current = () => {
        host.get_is_connected() &&
        pdf_session(host).to_option() is Some(live) &&
        physical_equal(session, live) &&
        session.pending_pages().to_option() is Some(latest) &&
        physical_equal(latest, pages)
      }
      @js.Promise::from_async(() => {
        try {
          let runtime = load_pdf_renderer().wait()
          guard current() else { return }
          session
          .replace_document(runtime, bytes, n => pages.contains(n), current)
          .wait()
          for n in pages {
            guard current() else { return }
            session.redraw(n).wait()
          }
        } catch {
          _ => {
            if current() {
              scheduler.add(reload)
            }
            return
          }
        }
        if current() {
          session.finish_refresh()
          after_pdf_refresh()
        }
      })
      |> ignore
    },
    kind=@cmd.after_render,
  )
}

///|
// language = javascript
extern "js" fn PdfSession::begin_refresh(
  self : PdfSession,
  pages : FixedArray[Int32],
  selection : (String) -> Unit,
  state : (String) -> Unit,
) -> Unit =
  #|(session,pages,onSelection,onState) => {
  #|  session.editSwap = pages;
  #|  if (session.options) Object.assign(session.options, {onSelection, onState});
  #|}

///|
// language = javascript
extern "js" fn PdfSession::finish_refresh(self : PdfSession) -> Unit =
  #|session => {
  #|  delete session.editSwap;
  #|  session.host.__officeViewerPageThumbnails?.invalidate();
  #|  if (session.query) session.findAgain(false, "");
  #|}

///|
// PDFViewer.setDocument tears down the viewport and the focused input.
// Acquire the loaded page proxies before rebinding views to the new document.
// language = javascript
extern "js" fn PdfSession::replace_document(
  self : PdfSession,
  runtime : PdfRuntime,
  bytes : Bytes,
  dirty : (Int32) -> Bool,
  current : () -> Bool,
) -> @js.Promise[Unit] =
  #|async (session, pdfjs, bytes, dirty, current) => {
  #|  const copy = Uint8Array.from(bytes);
  #|  const digest = await crypto.subtle.digest("SHA-256", copy);
  #|  const sha256 = [...new Uint8Array(digest)].map(x => x.toString(16).padStart(2, "0")).join("");
  #|  const task = pdfjs.open(copy);
  #|  const {viewer, task:old} = session;
  #|  try {
  #|    const doc = await task.promise;
  #|    if (!current()) return;
  #|    if (viewer.pagesCount !== doc.numPages) throw new Error("PDF page count changed");
  #|    const pages = [];
  #|    for (let i = 0; i < doc.numPages; i++) {
  #|      if (viewer.getPageView(i)?.pdfPage || dirty(i+1)) pages.push(i+1);
  #|    }
  #|    const proxies = await Promise.all(pages.map(n => doc.getPage(n)));
  #|    if (!current()) return;
  #|    session.task = task;
  #|    session.doc = doc;
  #|    session.identity = {
  #|      sha256, byte_length: bytes.length, parser: {name:"pdfjs",version:pdfjs.version},
  #|      fingerprints: doc.fingerprints, page_count: doc.numPages,
  #|    };
  #|    session.selectionRevision++;
  #|    clearTimeout(session.selectionTimer);
  #|    session.pages.clear();
  #|    viewer.pdfDocument = doc;
  #|    session.links?.setDocument(doc);
  #|    session.find?.setDocument(doc);
  #|    for (const [i, number] of pages.entries()) viewer.getPageView(number-1).pdfPage = proxies[i];
  #|  } finally {
  #|    const retired = session.task === task ? old : task;
  #|    retired?.destroy().catch(() => {});
  #|  }
  #|}

///|
// draw() enters RUNNING synchronously. Give it priority over prefetched pages.
// language = javascript
extern "js" fn PdfSession::redraw(
  self : PdfSession,
  page : Int32,
) -> @js.Promise[Unit] =
  #|async (session,n) => {
  #|  const view = session.viewer.getPageView(n-1);
  #|  view.reset({keepCanvasWrapper:true});
  #|  const drawing = view.draw();
  #|  view.renderingQueue?.renderView(view);
  #|  await drawing;
  #|}
