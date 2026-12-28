///|
#external
priv type PdfViewport

///|
#external
priv type PdfRuntime

///|
#external
priv type PdfWorker

///|
priv enum PdfPreview {
  Idle
  Waiting
  Painting(PdfRenderJob)
}

///|
// One worker per overlay. A cancelled page can still be releasing its
// document when the next editor starts using the same worker.
priv struct PdfRenderer {
  ready : @js.Promise[Result[PdfWorker, Error]]
  mut users : Int32
  mut disposed : Bool
}

///|
fn PdfRenderer::new() -> PdfRenderer {
  let ready = @js.Promise::from_async(() => {
    Ok(start_pdf_worker(load_pdf_renderer()).wait()) catch {
      err => Err(err)
    }
  })
  { ready, users: 0, disposed: false, }
}

///|
fn PdfRenderer::release(self : PdfRenderer) -> Unit {
  if self.disposed && self.users == 0 {
    @js.Promise::from_async(() => {
      if self.ready.wait() is Ok(worker) {
        worker.destroy()
      }
    })
    |> ignore
  }
}

///|
#external
priv type PdfRenderJob

///|
// language = javascript
extern "js" fn PdfViewport::point(
  self : PdfViewport,
  x : Double,
  y : Double,
) -> FixedArray[Double] =
  #|(v,x,y) => v.convertToViewportPoint(x,y)

///|
// language = javascript
extern "js" fn PdfViewport::size(self : PdfViewport) -> FixedArray[Double] =
  #|v => [v.width,v.height]

///|
// language = javascript
extern "js" fn PdfRenderJob::cancel(self : PdfRenderJob) -> Unit =
  #|task => task.cancel()

///|
// Draft pages and saved documents must use the same PDF.js resources.
fn load_pdf_renderer() -> @js.Promise[PdfRuntime] {
  import_pdf_renderer(@interop.resolve_asset_url("/assets/vendor/pdfjs/"))
}

///|
// language = javascript
extern "js" fn import_pdf_renderer(base : String) -> @js.Promise[PdfRuntime] =
  #|async base => {
  #|  const asset = path => new URL(base + path, document.baseURI).href;
  #|  const pdfjs = await import(asset("build/pdf.js"));
  #|  if (!pdfjs.GlobalWorkerOptions.workerSrc) pdfjs.GlobalWorkerOptions.workerSrc = asset("build/pdf.worker.js");
  #|  return {
  #|    version: pdfjs.version,
  #|    createWorker: () => new pdfjs.PDFWorker(),
  #|    open: (data, worker) => pdfjs.getDocument({
  #|      data, worker, cMapUrl: asset("cmaps/"), cMapPacked: true,
  #|      standardFontDataUrl: asset("standard_fonts/"), wasmUrl: asset("wasm/"),
  #|      iccUrl: asset("iccs/"), isEvalSupported: false, enableXfa: false,
  #|    }),
  #|  };
  #|}

///|
// language = javascript
extern "js" fn start_pdf_worker(
  runtime : @js.Promise[PdfRuntime],
) -> @js.Promise[PdfWorker] =
  #|runtime => runtime.then(async pdfjs => {
  #|  const worker = pdfjs.createWorker();
  #|  try {
  #|    await worker.promise;
  #|    return {worker, open:pdfjs.open};
  #|  } catch (error) {
  #|    worker.destroy();
  #|    throw error;
  #|  }
  #|})

///|
// language = javascript
extern "js" fn PdfWorker::destroy(self : PdfWorker) -> Unit =
  #|handle => handle.worker.destroy()

///|
// The host returns a single PDF page. PDF.js retains the loaded document
// through the render task, including cancellation.
// language = javascript
extern "js" fn PdfWorker::paint(
  self : PdfWorker,
  data : String,
  viewport : PdfViewport,
  canvas : @dom.Element,
  transform : FixedArray[Double],
  current : () -> Bool,
  started : (PdfRenderJob) -> Unit,
) -> @js.Promise[Unit] =
  #|async ({worker,open},data,viewport,canvas,transform,current,started) => {
  #|  const bytes = Uint8Array.fromBase64 ? Uint8Array.fromBase64(data) :
  #|    Uint8Array.from(atob(data), c => c.charCodeAt(0));
  #|  const loading = open(bytes,worker);
  #|  try {
  #|    const doc = await loading.promise;
  #|    const page = await doc.getPage(1);
  #|    if (!current()) return;
  #|    const task = page.render({canvasContext:canvas.getContext("2d"),viewport,transform});
  #|    started(task);
  #|    await task.promise;
  #|  } finally {
  #|    await loading.destroy();
  #|  }
  #|}

///|
// Snap to device pixels before mapping back to CSS percentages. The same
// viewport projects the editable bounds, selection and repaint region.
async fn PdfEditor::paint(
  self : PdfEditor,
  source : @dom.HTMLCanvasElement,
  data : String,
  area : (Double, Double, Double, Double),
  current : () -> Bool,
) -> @dom.Element? {
  let renderer = self.overlay.renderer
  let ready = renderer.ready.wait()
  guard current() else { return None }
  guard ready is Ok(worker) else {
    self.message(self.overlay.view.preview_error)
    return None
  }
  renderer.users += 1
  defer {
    renderer.users -= 1
    renderer.release()
  }
  let w = source.get_width().to_double()
  let h = source.get_height().to_double()
  let viewport = self.geom.viewport
  let size = viewport.size()
  let geom : PdfProjection = { viewport, sx: w / size[0], sy: h / size[1], }
  let crop = geom.rect(area).snap(w, h)
  let canvas = @dom.document().create_element("canvas")
  canvas.set_attribute("width", crop.width.to_int().to_string())
  canvas.set_attribute("height", crop.height.to_int().to_string())
  canvas.set_attribute(
    "style",
    "left:\{100.0*crop.left/w}%;top:\{100.0*crop.top/h}%;width:\{100.0*crop.width/w}%;height:\{100.0*crop.height/h}%",
  )
  let transform : FixedArray[Double] = [
    geom.sx,
    0,
    0,
    geom.sy,
    -crop.left,
    -crop.top,
  ]
  worker
  .paint(data, viewport, canvas, transform, current, task => {
    self.preview_state = Painting(task)
  })
  .wait()
  Some(canvas)
}

///|
fn PdfRect::snap(self : PdfRect, w : Double, h : Double) -> PdfRect {
  let left = (self.left.floor() - 1).max(0)
  let top = (self.top.floor() - 1).max(0)
  let right = ((self.left + self.width).ceil() + 1).min(w)
  let bottom = ((self.top + self.height).ceil() + 1).min(h)
  { left, top, width: (right - left).max(1), height: (bottom - top).max(1), }
}
