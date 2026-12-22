///|
// Draft pages and saved documents must use the same PDF.js resources.
extern "js" fn load_pdf_renderer() -> @js.Promise[@js.Value] =
  #|async () => {
  #|  const asset = path => new URL("/assets/vendor/pdfjs/" + path, document.baseURI).href;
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
// A single worker lives for the editing session. A cancelled job may still
// be releasing its document when the next paragraph starts rendering.
extern "js" fn pdf_preview_renderer(
  runtime : @js.Promise[@js.Value],
) -> @js.Value =
  #|runtime => {
  #|  const deviceRegion = ([l,t,r,b], viewport, source) => {
  #|    const sx = source.width / viewport.width, sy = source.height / viewport.height;
  #|    const [x, y] = viewport.convertToViewportPoint(l,t);
  #|    const [u, v] = viewport.convertToViewportPoint(r,b);
  #|    const left = Math.max(0, Math.floor(Math.min(x,u)*sx)-1);
  #|    const top = Math.max(0, Math.floor(Math.min(y,v)*sy)-1);
  #|    const right = Math.min(source.width, Math.ceil(Math.max(x,u)*sx)+1);
  #|    const bottom = Math.min(source.height, Math.ceil(Math.max(y,v)*sy)+1);
  #|    return { left, top, width: Math.max(1,right-left), height: Math.max(1,bottom-top),
  #|      transform: [sx, 0, 0, sy, -left, -top] };
  #|  };
  #|  let disposed = false, worker, rendering = 0;
  #|  const release = () => {
  #|    if (disposed && !rendering && worker) {
  #|      worker.destroy();
  #|      worker = null;
  #|    }
  #|  };
  #|  const ready = runtime.then(async pdfjs => {
  #|    if (disposed) return;
  #|    const starting = pdfjs.createWorker();
  #|    await starting.promise;
  #|    worker = starting;
  #|    release();
  #|    return pdfjs;
  #|  }).catch(() => null);
  #|  const paint = async (job, data, area, viewport, source, current) => {
  #|    const pdfjs = await ready;
  #|    if (!current()) return;
  #|    if (!pdfjs) throw new Error("PDF preview worker unavailable");
  #|    let loading;
  #|    rendering++;
  #|    try {
  #|      const bytes = Uint8Array.fromBase64 ? Uint8Array.fromBase64(data) :
  #|        Uint8Array.from(atob(data), c => c.charCodeAt(0));
  #|      loading = pdfjs.open(bytes, worker);
  #|      const doc = await loading.promise;
  #|      const page = await doc.getPage(1);
  #|      if (!current()) return;
  #|      const region = deviceRegion(area, viewport, source);
  #|      const next = document.createElement("canvas");
  #|      next.width = region.width;
  #|      next.height = region.height;
  #|      // Snap the crop in device pixels first, then place it relative to the
  #|      // original canvas so fractional zoom and rotated pages stay aligned.
  #|      next.style.left = 100 * region.left / source.width + "%";
  #|      next.style.top = 100 * region.top / source.height + "%";
  #|      next.style.width = 100 * region.width / source.width + "%";
  #|      next.style.height = 100 * region.height / source.height + "%";
  #|      job.task = page.render({ canvasContext: next.getContext("2d"), viewport, transform: region.transform });
  #|      await job.task.promise;
  #|      return next;
  #|    } finally {
  #|      if (loading) await loading.destroy().catch(() => {});
  #|      rendering--;
  #|      release();
  #|    }
  #|  };
  #|  return { paint, dispose() { disposed = true; release(); } };
  #|}
