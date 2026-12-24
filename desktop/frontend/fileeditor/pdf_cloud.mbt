///|
#external
priv type LayoutWorker

///|
// Keep one worker warm while editing. Send a saved revision only once, even
// if several preview requests arrive before the first has finished.
extern "js" fn layout_worker() -> LayoutWorker =
  #| () => {
  #|   let worker, source, version, timer, seq = 0;
  #|   const pending = new Map();
  #|   function stop() {
  #|     worker?.terminate();
  #|     worker = source = null;
  #|     for (const {reject} of pending.values()) reject(new Error("PDF worker stopped"));
  #|     pending.clear();
  #|   }
  #|   return (url, bytes, sig, request, preview) => new Promise((resolve, reject) => {
  #|     clearTimeout(timer);
  #|     if (!worker) {
  #|       worker = new Worker(url);
  #|       worker.onerror = worker.onmessageerror = stop;
  #|       worker.onmessage = ({data: {id, reply}}) => {
  #|         const call = pending.get(id);
  #|         pending.delete(id);
  #|         if (reply) call.resolve(reply);
  #|         else call.reject(new Error("PDF layout failed"));
  #|         if (!pending.size) timer = setTimeout(stop, 60000);
  #|       };
  #|     }
  #|     const id = ++seq;
  #|     worker.postMessage({id, bytes: bytes === source && version === sig && request ? new Uint8Array() : bytes, sig, request, preview});
  #|     source = bytes;
  #|     version = sig;
  #|     pending.set(id, {resolve, reject});
  #|   });
  #| }

///|
let pdf_layout_worker : LayoutWorker = layout_worker()

///|
extern "js" fn LayoutWorker::run(
  self : LayoutWorker,
  url : String,
  bytes : Bytes,
  sig : String,
  request : String,
  preview : Bool,
) -> @js.Promise[String] =
  #| (run, ...args) => run(...args)

///|
async fn[T : FromJson] client_pdf_request(
  bytes : Bytes,
  sig : String,
  write? : @protocol.PdfWriteRequest,
  preview~ : Bool = false,
) -> T {
  let request = write.map_or("", w => w.to_json().stringify())
  let raw = pdf_layout_worker
    .run(
      @interop.resolve_asset_url("/assets/pdf-worker.js"),
      bytes,
      sig,
      request,
      preview,
    )
    .wait()
  @json.from_json(@json.parse(raw))
}

///|
async fn save_cloud_pdf(
  ctx : Ctx,
  path : @common.Uri,
  job : PdfJob,
  payload : @protocol.PdfWriteRequest,
) -> @protocol.EditPdfTextReply {
  guard job.owner == ctx.owner &&
    ctx.owner is @interop.Cloud(session~, ..) &&
    ctx.cloud_files is Some(files) &&
    ctx.cloud_file_target(path) is Some((Workspace, relative)) else {
    raise SourceError(CloudFileOwnershipLost)
  }
  let reply : @protocol.EditPdfTextReply = client_pdf_request(
    job.baseline.bytes,
    job.sig,
    write=payload,
  )
  guard reply is PdfTextSaved(data_base64~, lines~, ..) else { return reply }
  let bytes = @base64.decode(data_base64)
  let saved = @cloud_client.save_pdf(
    files.token,
    session,
    relative.0,
    job.sig,
    bytes,
  ) catch {
    @cloud_client.RequestError::RequestError(failure) =>
      raise SourceError(Cloud(failure))
    error => raise error
  }
  match saved {
    None => PdfTextConflict(current_sig=None)
    Some(sig) => PdfTextSaved(data_base64~, sig~, lines~)
  }
}
