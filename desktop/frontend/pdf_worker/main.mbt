///|
extern "js" fn listen(
  handle : (@js.Nullable[Bytes], String) -> @js_async.Promise[Unit],
) -> Unit =
  #| handle => {
  #|   self.onmessage = ({data: {bytes, request}}) =>
  #|     handle(bytes, request).catch(() => postMessage(null));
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
  match request {
    Inspect => (Lines(source.editable_lines()), None)
    Preview(edit) | Save(edit) => {
      let outcome = source.edit(
        ReplaceText(edit, workspace=None),
        { bundled_fonts_dir: None, allow_system_fonts: false, },
        current_sig=edit.expected_sig,
        preview=request is Preview(_),
      )
      match outcome {
        Reply(reply) => (Edit(reply), None)
        Write(bytes, updated, ..) => {
          current.val = Some(Ok(updated))
          (Lines(updated.editable_lines()), Some(bytes))
        }
      }
    }
  }
}

///|
fn main {
  listen((bytes, request) => {
    @js_async.Promise::from_async(() => {
      let (reply, output) = process(
        bytes.to_option(),
        @json.from_json(@json.parse(request)),
      )
      respond(
        ToJson::to_json(reply).stringify(),
        @js.Nullable::from_option(output),
      )
    })
  })
}
