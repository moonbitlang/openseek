///|
/// Decode the complete workspace-relative file index. Unknown fields are ignored.
fn decode_file_index(json : Json) -> Array[String] raise RequestError {
  guard json is { "files": Array(files), .. } else {
    raise RequestError(Malformed)
  }
  files.map(file => {
    guard file is String(path) else { raise RequestError(Malformed) }
    path
  })
}

///|
/// Read one complete snapshot for the composer's existing file candidates.
pub async fn read_file_index(token : String, session : String) -> Array[String] {
  decode_file_index(
    request(
      cloud_origin,
      "/v1/sessions/\{@uri.encode_component(session)}/files/index",
      Get,
      token~,
    ),
  )
}

///|
/// Read the immediate children of a session's workspace-relative directory.
pub async fn read_directory(
  token : String,
  session : String,
  path : String,
) -> @protocol.ReadDirReply {
  let json = request(
    cloud_origin,
    "/v1/sessions/\{@uri.encode_component(session)}/files?path=\{@uri.encode_component(path)}",
    Get,
    token~,
  )
  @json.from_json(json) catch {
    _ => raise RequestError(Malformed)
  }
}

///|
/// Create a browser preview of a saved workspace-relative HTML file.
pub async fn create_preview(
  token : String,
  session : String,
  path : String,
) -> String {
  let json = request(
    cloud_origin,
    "/v1/sessions/\{@uri.encode_component(session)}/previews",
    Post,
    token~,
    body={ "path": path },
  )
  guard json is { "url": String(url), .. } && !url.is_empty() else {
    raise RequestError(Malformed)
  }
  url
}

///|
fn file_content_path(
  session : String,
  path : String,
  allow_large : Bool,
) -> String {
  let query = if allow_large { "&allow_large=true" } else { "" }
  "/v1/sessions/\{@uri.encode_component(session)}/files/content?path=\{@uri.encode_component(path)}\{query}"
}

///|
/// Decode `ReadFileReply` with the JS engine's native UTF-8 and JSON decoders
/// so multi-megabyte `allow_large=true` artifact payloads do not stall the UI
/// thread or time out under pure-MoonBit JSON parsing.
extern "js" fn decode_read_file_reply_raw(bytes : Bytes) -> FixedArray[String] =
  #| (bytes) => {
  #|   try {
  #|     const text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  #|     const v = JSON.parse(text);
  #|     if (!v || typeof v !== "object" || Array.isArray(v)) return [];
  #|     if (v.kind === "binary") return ["binary"];
  #|     if (v.kind === "oversized") return ["oversized"];
  #|     if (
  #|       v.kind === "content" &&
  #|       typeof v.content === "string" &&
  #|       typeof v.absolute === "string" &&
  #|       typeof v.sig === "string"
  #|     ) {
  #|       return ["content", v.content, v.absolute, v.sig];
  #|     }
  #|     if (
  #|       v.kind === "binary_content" &&
  #|       typeof v.data_base64 === "string" &&
  #|       typeof v.media_type === "string" &&
  #|       typeof v.sig === "string"
  #|     ) {
  #|       return ["binary_content", v.data_base64, v.media_type, v.sig];
  #|     }
  #|     return [];
  #|   } catch {
  #|     return [];
  #|   }
  #| }

///|
#external
priv type RawFileResponse

///|
/// Read a `/files/content` response directly via `fetch` + `arrayBuffer()` so
/// multi-megabyte `allow_large=true` artifact payloads bypass the small-chunk
/// coroutine pipe in `@http.request`.
extern "js" fn fetch_raw_file(
  url : String,
  authorization : String,
  signal : @js_async.AbortSignal,
) -> @js_async.Promise[RawFileResponse] =
  #| async (url, authorization, signal) => {
  #|   const response = await fetch(url, {
  #|     method: "GET",
  #|     headers: { Authorization: authorization },
  #|     signal,
  #|   });
  #|   const status = response.status;
  #|   if (status !== 200 && status !== 201 && status !== 204) {
  #|     return { status, etag: "", bytes: new Uint8Array(0) };
  #|   }
  #|   const etag = response.headers.get("ETag") || "";
  #|   const bytes = new Uint8Array(await response.arrayBuffer());
  #|   return { status, etag, bytes };
  #| }

///|
extern "js" fn RawFileResponse::status(self : RawFileResponse) -> Int32 =
  #| (r) => r.status

///|
extern "js" fn RawFileResponse::etag(self : RawFileResponse) -> String =
  #| (r) => r.etag

///|
extern "js" fn RawFileResponse::bytes(self : RawFileResponse) -> Bytes =
  #| (r) => r.bytes

///|
/// A Cloud content signature is the server's opaque HTTP validator. It stays
/// with the existing cached document; Host signatures keep their own meaning.
fn decode_read_file_reply(
  bytes : Bytes,
  etag : String?,
) -> @protocol.ReadFileReply raise RequestError {
  match decode_read_file_reply_raw(bytes) {
    ["binary"] => @protocol.Binary
    ["oversized"] => @protocol.Oversized
    ["content", content, absolute, _] => {
      guard etag is Some(sig) && !sig.is_empty() else {
        raise RequestError(Malformed)
      }
      @protocol.Content(content~, absolute~, sig~)
    }
    ["binary_content", data_base64, media_type, _] => {
      guard etag is Some(sig) && !sig.is_empty() else {
        raise RequestError(Malformed)
      }
      @protocol.BinaryContent(data_base64~, media_type~, sig~)
    }
    _ => raise RequestError(Malformed)
  }
}

///|
/// Read a body under the existing size policy and retain its HTTP validator.
pub async fn read_file(
  token : String,
  session : String,
  path : String,
  allow_large~ : Bool = false,
) -> @protocol.ReadFileReply {
  let abort_controller = @js_async.AbortController::new()
  let raw = fetch_raw_file(
    cloud_origin + file_content_path(session, path, allow_large),
    "Bearer " + token,
    abort_controller.signal(),
  ).wait(abort_controller~) catch {
    _ => raise RequestError(Unreachable)
  }
  check_status(raw.status())
  let etag = raw.etag()
  decode_read_file_reply(
    raw.bytes(),
    if etag.is_empty() {
      None
    } else {
      Some(etag)
    },
  )
}

///|
/// Toolchain sources share the file response and size policy, but are readonly.
pub async fn read_moonide_source(
  token : String,
  session : String,
  path : String,
  allow_large~ : Bool = false,
) -> @protocol.ReadFileReply {
  let query = if allow_large { "&allow_large=true" } else { "" }
  let json = request(
    cloud_origin,
    "/v1/sessions/\{@uri.encode_component(session)}/moonide/source?source=stdlib&path=\{@uri.encode_component(path)}\{query}",
    Get,
    token~,
  )
  @json.from_json(json) catch {
    _ => raise RequestError(Malformed)
  }
}

///|
/// Return the same validator stored by a file read, without its body.
pub async fn file_signature(
  token : String,
  session : String,
  path : String,
  cached? : String,
) -> @protocol.FileSignature {
  let headers : Map[@http.CaseInsensitiveString, String] = {
    "Authorization": "Bearer " + token,
  }
  if cached is Some(sig) {
    headers["If-None-Match"] = sig
  }
  let (response, _) = @http.request(
    cloud_origin + file_content_path(session, path, true),
    Head,
    headers,
    "",
  ) catch {
    _ => raise RequestError(Unreachable)
  }
  if response.code == 304 && cached is Some(sig) {
    return Present(sig)
  }
  if response.code == 404 {
    return Missing
  }
  check_status(response.code)
  guard response.headers.get("ETag") is Some(sig) else {
    raise RequestError(Malformed)
  }
  Present(sig)
}

///|
/// Validate the complete representation without downloading its body. A
/// changed file must still be read through the default preview size limit.
pub async fn file_unchanged(
  token : String,
  session : String,
  path : String,
  etag : String,
) -> Bool {
  match file_signature(token, session, path, cached=etag) {
    Present(sig) => sig == etag
    Missing => raise RequestError(Http(404))
    Failed(_) => raise RequestError(Malformed)
  }
}

///|
/// The session owns the workspace; only relative selection data crosses HTTP.
pub async fn materialize_semantic_selection(
  token : String,
  session : String,
  payload : @protocol.MaterializeSemanticSelectionPayload,
) -> @protocol.MaterializeSemanticSelectionReply {
  let body : Json = {
    "artifact_id": payload.artifact_id,
    "patterns": payload.patterns,
    "include_glob": payload.include_glob,
    "exclude_glob": payload.exclude_glob,
    "matches": payload.matches,
  }
  let json = request(
    cloud_origin,
    "/v1/sessions/\{@uri.encode_component(session)}/files/search/semantic/selection",
    Post,
    token~,
    body~,
  ) catch {
    RequestError(Busy) => raise RequestError(Http(409))
    error => raise error
  }
  @json.from_json(json) catch {
    _ => raise RequestError(Malformed)
  }
}

///|
/// Download the original bytes, independently of preview support and size limits.
pub async fn download_file(
  token : String,
  session : String,
  path : String,
) -> Bytes {
  let (response, data) = @http.get(
    cloud_origin +
    "/v1/sessions/\{@uri.encode_component(session)}/files/download?path=\{@uri.encode_component(path)}",
    headers={ "Authorization": "Bearer " + token },
  ) catch {
    _ => raise RequestError(Unreachable)
  }
  check_status(response.code)
  data.binary()
}
