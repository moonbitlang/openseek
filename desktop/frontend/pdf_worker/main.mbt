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
let current : Ref[
  (Result[@pdfedit.Source, @protocol.InspectPdfTextReply], Bytes)?,
] = Ref(None)

///|
async fn process(
  bytes : Bytes?,
  request : @protocol.PdfLayoutRequest,
  token : String,
  session : String,
) -> (@protocol.PdfLayoutReply, Bytes?) {
  if bytes is Some(data) {
    current.val = Some((@pdfedit.Source::open(data), data))
  }
  guard current.val is Some((result, baseline)) else {
    fail("Missing PDF source")
  }
  let source = match result {
    Ok(source) => source
    Err(PdfTextEncrypted) => return (Encrypted, None)
    Err(PdfTextInspectFailed(message~)) => return (Failed(message), None)
    _ => fail("Missing PDF source")
  }
  let write = match request {
    Inspect => return (Lines(source.editable_lines()), None)
    Preview(edit) => @protocol.ReplaceText(edit, workspace=None)
    Save(write) => write
  }
  let (sig, path) = match write {
    ReplaceText(edit, ..) => (edit.expected_sig, edit.path)
    RestoreSnapshot(expected_sig~, path~, ..) => (expected_sig, path)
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
    Write(bytes, updated, sync, writes, change) => {
      let changes = writes.map(w => @protocol.WorkspaceChange::{
        path: w.before.path,
        expected_sig: Some(w.before.sig),
        data_base64: @base64.encode(w.after_bytes),
      })
      if change is Some(change) {
        guard path.strip_prefix("/") is Some(relative) else {
          fail("Invalid workspace PDF path")
        }
        let pdf = relative.to_owned()
        let record = "\{@pdf_edits.Directory}/\{@pdf_edits.filename(pdf)}"
        let previous = try {
          guard @cloud_client.read_file(
              token,
              session,
              record,
              allow_large=true,
            )
            is Content(content~, sig~, ..) else {
            fail("Invalid PDF edit record")
          }
          Some((@utf8.encode(content), sig))
        } catch {
          @cloud_client.RequestError(Http(404)) => None
          err => raise err
        }
        if @pdfedit.update_record(
            pdf,
            previous.map(p => p.0),
            before=@crypto.bytes_to_hex_string(@crypto.sha256(baseline)),
            after=@crypto.bytes_to_hex_string(@crypto.sha256(bytes)),
            change~,
            synced=sync is TypstSynced(..),
            restoring=write is RestoreSnapshot(..),
          )
          is Some(data) {
          changes.push({
            path: record,
            expected_sig: previous.map(p => p.1),
            data_base64: @base64.encode(data),
          })
        }
      }
      current.val = Some((Ok(updated), bytes))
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
