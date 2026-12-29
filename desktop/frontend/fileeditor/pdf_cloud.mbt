///|
#external
priv type LayoutResult

///|
// Serialize requests against one worker. Its cached Source follows the last
// successful response, including the updated document returned by a write.
extern "js" fn run_layout(
  url : String,
  bytes : Bytes,
  request : String,
  token : String,
  session : String,
) -> @js.Promise[LayoutResult] =
  #| (() => {
  #|   let worker, source, timer, queue = Promise.resolve();
  #|   function stop() {
  #|     worker?.terminate();
  #|     worker = source = null;
  #|   }
  #|   return (url, bytes, request, token, session) => {
  #|     const result = queue.then(() => new Promise((resolve, reject) => {
  #|       clearTimeout(timer);
  #|       worker ??= new Worker(url);
  #|       worker.onerror = worker.onmessageerror = reject;
  #|       worker.onmessage = ({data}) => {
  #|         if (!data) return reject(new Error("PDF layout failed"));
  #|         source = data.bytes ?? bytes;
  #|         worker.onmessage = null;
  #|         timer = setTimeout(stop, 60000);
  #|         resolve(data);
  #|       };
  #|       worker.postMessage({bytes: source === bytes ? null : bytes, request, token, session});
  #|     }));
  #|     queue = result.then(() => {}, stop);
  #|     return result;
  #|   };
  #| })()

///|
extern "js" fn LayoutResult::reply(self : LayoutResult) -> String =
  #| result => result.reply

///|
extern "js" fn LayoutResult::bytes(self : LayoutResult) -> @js.Nullable[Bytes] =
  #| result => result.bytes

///|
async fn client_pdf_request(
  bytes : Bytes,
  request : @protocol.PdfLayoutRequest,
  token~ : String = "",
  session~ : String = "",
) -> (@protocol.PdfLayoutReply, Bytes?) {
  let result = run_layout(
    @interop.resolve_asset_url("/assets/pdf-worker.js"),
    bytes,
    ToJson::to_json(request).stringify(),
    token,
    session,
  ).wait()
  let reply : @protocol.PdfLayoutReply = @json.from_json(
    @json.parse(result.reply()),
  )
  (reply, result.bytes().to_option())
}

///|
pub(all) enum PdfCloudAction {
  Prepare(@protocol.PdfWriteRequest)
  Commit(
    Bytes,
    Array[@protocol.PdfEditableLine],
    @protocol.PdfTypstSync,
    Array[@protocol.WorkspaceChange],
  )
}

///|
/// Authorize both source reads and the final commit. Switching viewers keeps the original
/// job alive, while retiring a session or account removes it.
pub fn State::cloud_pdf_write(
  self : State,
  dispatch : @cmd.Emit[Msg],
  msg : Msg,
  account : String,
  token : String,
) -> @cmd.Cmd {
  guard msg is PdfCloudWrite(path~, job~, page~, action~) &&
    job.owner is Cloud(account=user, session~) &&
    user == account &&
    self.pdf_jobs.get(path) is Some(current) &&
    physical_equal(current.baseline, job.baseline) &&
    @resource.cloud_root(@cloud.cloud_origin, account, session) is Some(root) &&
    @resource.relative_to(path, root) is Some(relative) else {
    return @cmd.none
  }
  pdf_command(dispatch, () => {
    let result : Result[PdfSaved, Failure] = try {
      match action {
        Prepare(payload) =>
          match
            client_pdf_request(
              job.baseline.bytes,
              Save(payload),
              token~,
              session~,
            ) {
            (Prepared(lines, sync, changes), Some(bytes)) =>
              return PdfCloudWrite(
                path~,
                job~,
                page~,
                action=Commit(bytes, lines, sync, changes),
              )
            (Edit(reply), _) => host_pdf_result(reply)
            (Failed(message), _) => Err(Diagnostic(message))
            _ => Err(PdfPreviewFailed)
          }
        Commit(bytes, lines, typst_sync, changes) => {
          let pdf : @protocol.WorkspaceChange = {
            path: relative.0,
            expected_sig: Some(job.sig),
            data_base64: @base64.encode(bytes),
          }
          match @cloud_client.commit_files(token, session, [pdf, ..changes]) {
            Some([sig, ..]) => Ok(PdfSaved::{ bytes, sig, lines, typst_sync, })
            _ => Err(PdfEditConflict)
          }
        }
      }
    } catch {
      @cloud_client.RequestError::RequestError(failure) => Err(Cloud(failure))
      _ => Err(Cloud(Unreachable))
    }
    job.finished(path, page, result)
  })
}
