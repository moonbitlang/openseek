///|
// Requests are ordered so a later draft cannot evict its own source while a
// fallback font is loading. The worker has no session credentials.
extern "js" fn listen(
  handle : (Bytes, String, String, Bool) -> @js_async.Promise[String],
) -> Unit =
  #| handle => {
  #|   let queue = Promise.resolve();
  #|   self.onmessage = ({data: {id, bytes, sig, request, preview}}) => {
  #|     queue = queue.then(() => handle(bytes, sig, request, preview))
  #|       .then(reply => postMessage({id, reply}), () => postMessage({id}));
  #|   };
  #| }

///|
let current : Ref[(String, @pdfedit.Source)?] = Ref(None)

///|
async fn process(
  bytes : Bytes,
  sig : String,
  request : String,
  preview : Bool,
) -> String {
  let source = if bytes.is_empty() &&
    current.val is Some((cached, source)) &&
    cached == sig {
    source
  } else {
    current.val = None
    match @pdfedit.Source::open(bytes) {
      Err(reply) if request.is_empty() => return reply.to_json().stringify()
      Err(_) => fail("PDF cannot be edited")
      Ok(source) => {
        current.val = Some((sig, source))
        source
      }
    }
  }
  if request.is_empty() {
    return @protocol.InspectPdfTextReply::PdfTextLines(
        sig~,
        lines=source.editable_lines(),
      )
      .to_json()
      .stringify()
  }
  let edit : @protocol.PdfWriteRequest = @json.from_json(@json.parse(request))
  let outcome = source.edit(
    edit,
    { bundled_fonts_dir: None, allow_system_fonts: false, },
    current_sig=sig,
    preview~,
  )
  let reply : @protocol.EditPdfTextReply = match outcome {
    Reply(reply) => reply
    Write(bytes, updated) =>
      PdfTextSaved(
        data_base64=@base64.encode(bytes),
        sig~,
        lines=updated.editable_lines(),
      )
  }
  reply.to_json().stringify()
}

///|
fn main {
  listen((bytes, sig, request, preview) => {
    @js_async.Promise::from_async(() => process(bytes, sig, request, preview))
  })
}
