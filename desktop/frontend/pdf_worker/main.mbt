///|
extern "js" fn listen(
  handle : (@js.Nullable[Bytes], String, String, String) -> @js_async.Promise[
    Unit,
  ],
) -> Unit =
  #| handle => {
  #|   self.onmessage = ({data: {bytes, request, token, session}}) =>
  #|     handle(bytes, request, token, session).catch(() => postMessage(null));
  #| }

///|
extern "js" fn respond(reply : String, bytes : @js.Nullable[Bytes]) -> Unit =
  #| (reply, bytes) => postMessage({reply, bytes})

///|
let current : Ref[Result[@pdfedit.Source, @protocol.InspectPdfTextReply]?] = Ref(
  None,
)

///|
async fn process(
  bytes : Bytes?,
  request : @protocol.PdfLayoutRequest,
  token : String,
  session : String,
) -> (@protocol.PdfLayoutReply, Bytes?) {
  if bytes is Some(data) {
    current.val = Some(@pdfedit.Source::open(data))
  }
  let source = match current.val {
    Some(Ok(source)) => source
    Some(Err(PdfTextEncrypted)) => return (Encrypted, None)
    Some(Err(PdfTextInspectFailed(message~))) => return (Failed(message), None)
    _ => fail("Missing PDF source")
  }
  let write = match request {
    Inspect => return (Lines(source.editable_lines()), None)
    Preview(edit) => @protocol.ReplaceText(edit, workspace=None)
    Save(write) => write
  }
  let sig = match write {
    ReplaceText(edit, ..) => edit.expected_sig
    RestoreSnapshot(expected_sig~, ..) => expected_sig
  }
  let outcome = source.edit(
    write,
    { bundled_fonts_dir: None, allow_system_fonts: false, },
    current_sig=sig,
    preview=request is Preview(_),
    read=(root, path) => {
      guard root == "/" && path.strip_prefix("/") is Some(relative) else {
        return None
      }
      let name = relative.to_owned()
      let reply = @cloud_client.read_file(
        token,
        session,
        name,
        allow_large=true,
      ) catch {
        @cloud_client.RequestError(Http(404 | 403)) => return None
        err => raise err
      }
      match reply {
        Content(content~, sig~, ..) =>
          Some({ path: name, sig, bytes: @utf8.encode(content), })
        _ => None
      }
    },
  )
  match outcome {
    Reply(reply) => (Edit(reply), None)
    Write(bytes, updated, sync, writes) => {
      let changes = writes.map(w => @protocol.WorkspaceChange::{
        path: w.before.path,
        expected_sig: w.before.sig,
        data_base64: @base64.encode(w.after_bytes),
      })
      current.val = Some(Ok(updated))
      (Prepared(updated.editable_lines(), sync, changes), Some(bytes))
    }
  }
}

///|
fn main {
  listen((bytes, request, token, session) => {
    @js_async.Promise::from_async(() => {
      let (reply, output) = process(
        bytes.to_option(),
        @json.from_json(@json.parse(request)),
        token,
        session,
      )
      respond(
        ToJson::to_json(reply).stringify(),
        @js.Nullable::from_option(output),
      )
    })
  })
}
