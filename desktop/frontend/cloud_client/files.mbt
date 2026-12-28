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
fn file_scope_query(scope : @protocol.CloudFileScope) -> String {
  match scope {
    Workspace => ""
    Artifact => "&scope=artifact"
  }
}

///|
fn file_content_path(
  session : String,
  path : String,
  allow_large : Bool,
  scope~ : @protocol.CloudFileScope = Workspace,
) -> String {
  let query = if allow_large { "&allow_large=true" } else { "" }
  let scope_query = file_scope_query(scope)
  "/v1/sessions/\{@uri.encode_component(session)}/files/content?path=\{@uri.encode_component(path)}\{query}\{scope_query}"
}

///|
/// Decode `ReadFileReply` with the JS engine's native UTF-8 and JSON decoders
/// so multi-megabyte `allow_large=true` artifact payloads do not stall the UI
/// thread or time out under pure-MoonBit JSON parsing.
// language = javascript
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
/// Read a `/files/content` response directly via `fetch` + streaming reader so
/// multi-megabyte `allow_large=true` artifact payloads bypass the small-chunk
/// coroutine pipe in `@http.request`, enforce an optional wire byte cap before
/// buffering the whole body, and cancel unread bodies on non-2xx responses.
// language = javascript
extern "js" fn fetch_raw_file(
  url : String,
  authorization : String,
  if_none_match : String,
  signal : @js_async.AbortSignal,
  max_wire_bytes : Int32,
) -> @js_async.Promise[RawFileResponse] =
  #| async (url, authorization, ifNoneMatch, signal, maxWireBytes) => {
  #|   const headers = { Authorization: authorization };
  #|   if (ifNoneMatch) headers["If-None-Match"] = ifNoneMatch;
  #|   const response = await fetch(url, {
  #|     method: "GET",
  #|     headers,
  #|     signal,
  #|   });
  #|   const status = response.status;
  #|   if (status === 304) {
  #|     try { await response.body?.cancel(); } catch {}
  #|     return {
  #|       status,
  #|       etag: response.headers.get("ETag") || ifNoneMatch,
  #|       bytes: new Uint8Array(0),
  #|       oversized: false,
  #|     };
  #|   }
  #|   if (status !== 200 && status !== 201 && status !== 204) {
  #|     try { await response.body?.cancel(); } catch {}
  #|     return { status, etag: "", bytes: new Uint8Array(0), oversized: false };
  #|   }
  #|   const etag = response.headers.get("ETag") || "";
  #|   if (maxWireBytes > 0) {
  #|     const contentLength = Number(response.headers.get("Content-Length") || "");
  #|     if (Number.isFinite(contentLength) && contentLength > maxWireBytes) {
  #|       try { await response.body?.cancel(); } catch {}
  #|       return { status, etag, bytes: new Uint8Array(0), oversized: true };
  #|     }
  #|     if (response.body && typeof response.body.getReader === "function") {
  #|       const reader = response.body.getReader();
  #|       const chunks = [];
  #|       let total = 0;
  #|       try {
  #|         while (true) {
  #|           const { done, value } = await reader.read();
  #|           if (done) break;
  #|           if (!value || value.byteLength === 0) continue;
  #|           total += value.byteLength;
  #|           if (total > maxWireBytes) {
  #|             try { await reader.cancel(); } catch {}
  #|             return { status, etag, bytes: new Uint8Array(0), oversized: true };
  #|           }
  #|           chunks.push(value);
  #|         }
  #|       } finally {
  #|         try { reader.releaseLock(); } catch {}
  #|       }
  #|       const bytes = new Uint8Array(total);
  #|       let offset = 0;
  #|       for (const chunk of chunks) {
  #|         bytes.set(chunk, offset);
  #|         offset += chunk.byteLength;
  #|       }
  #|       return { status, etag, bytes, oversized: false };
  #|     }
  #|   }
  #|   const bytes = new Uint8Array(await response.arrayBuffer());
  #|   if (maxWireBytes > 0 && bytes.byteLength > maxWireBytes) {
  #|     return { status, etag, bytes: new Uint8Array(0), oversized: true };
  #|   }
  #|   return { status, etag, bytes, oversized: false };
  #| }

///|
// language = javascript
extern "js" fn RawFileResponse::status(self : RawFileResponse) -> Int32 =
  #| (r) => r.status

///|
// language = javascript
extern "js" fn RawFileResponse::etag(self : RawFileResponse) -> String =
  #| (r) => r.etag

///|
// language = javascript
extern "js" fn RawFileResponse::bytes(self : RawFileResponse) -> Bytes =
  #| (r) => r.bytes

///|
// language = javascript
extern "js" fn RawFileResponse::oversized(self : RawFileResponse) -> Bool =
  #| (r) => Boolean(r.oversized)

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
/// Read a body under the existing size policy, optionally validating against
/// a cached HTTP `ETag` (`If-None-Match`). Returns `None` on HTTP `304 Not
/// Modified` without transferring the response body.
pub async fn read_file_if_changed(
  token : String,
  session : String,
  path : String,
  if_none_match? : String,
  allow_large~ : Bool = false,
  max_wire_bytes~ : Int32 = 0,
  scope~ : @protocol.CloudFileScope = Workspace,
) -> @protocol.ReadFileReply? {
  let validator = if_none_match.unwrap_or("")
  let raw = @js_async.run_promise(signal => {
    fetch_raw_file(
      cloud_origin + file_content_path(session, path, allow_large, scope~),
      "Bearer " + token,
      validator,
      signal,
      max_wire_bytes,
    )
  }) catch {
    err =>
      if @async.is_being_cancelled() {
        raise err
      } else {
        raise RequestError(Unreachable)
      }
  }
  if raw.status() == 304 && !validator.is_empty() {
    return None
  }
  check_status(raw.status())
  if raw.oversized() {
    return Some(@protocol.Oversized)
  }
  let etag = raw.etag()
  Some(
    decode_read_file_reply(
      raw.bytes(),
      if etag.is_empty() {
        None
      } else {
        Some(etag)
      },
    ),
  )
}

///|
/// Read a body under the existing size policy and retain its HTTP validator.
pub async fn read_file(
  token : String,
  session : String,
  path : String,
  allow_large~ : Bool = false,
  max_wire_bytes~ : Int32 = 0,
  scope~ : @protocol.CloudFileScope = Workspace,
) -> @protocol.ReadFileReply {
  match
    read_file_if_changed(
      token,
      session,
      path,
      allow_large~,
      max_wire_bytes~,
      scope~,
    ) {
    Some(reply) => reply
    None => raise RequestError(Malformed)
  }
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
  scope~ : @protocol.CloudFileScope = Workspace,
) -> @protocol.FileSignature {
  let headers : Map[@http.CaseInsensitiveString, String] = {
    "Authorization": "Bearer " + token,
  }
  if cached is Some(sig) {
    headers["If-None-Match"] = sig
  }
  let (response, _) = @http.request(
    cloud_origin + file_content_path(session, path, true, scope~),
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
  // A 200 OK without ETag occurs when the file grew past the server's
  // HEAD read limit; returning an empty signature never matches a cached
  // validator and triggers a reload into the oversized state.
  Present(response.headers.get("ETag").unwrap_or(""))
}

///|
/// Validate the complete representation without downloading its body. A
/// changed file must still be read through the default preview size limit.
pub async fn file_unchanged(
  token : String,
  session : String,
  path : String,
  etag : String,
  scope~ : @protocol.CloudFileScope = Workspace,
) -> Bool {
  let headers : Map[@http.CaseInsensitiveString, String] = {
    "Authorization": "Bearer " + token,
    "If-None-Match": etag,
  }
  let (response, _) = @http.request(
    cloud_origin + file_content_path(session, path, true, scope~),
    Head,
    headers,
    "",
  ) catch {
    _ => raise RequestError(Unreachable)
  }
  if response.code == 304 {
    return true
  }
  if response.code == 404 {
    raise RequestError(Http(404))
  }
  check_status(response.code)
  // A 200 OK without ETag occurs when the file grew past the server's
  // HEAD read limit (64 MiB); treat it as changed so callers fall back to
  // `/files/download`.
  response.headers.get("ETag") == Some(etag)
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
  scope~ : @protocol.CloudFileScope = Workspace,
) -> Bytes {
  let (response, data) = @http.get(
    cloud_origin +
    "/v1/sessions/\{@uri.encode_component(session)}/files/download?path=\{@uri.encode_component(path)}\{file_scope_query(scope)}",
    headers={ "Authorization": "Bearer " + token },
  ) catch {
    _ => raise RequestError(Unreachable)
  }
  check_status(response.code)
  data.binary()
}

///|
/// Replace the exact workspace revision read by the editor. Missing files
/// and stale revisions both require reloading rather than retrying the write.
pub async fn save_pdf(
  token : String,
  session : String,
  path : String,
  expected_sig : String,
  bytes : Bytes,
) -> String? {
  let url = cloud_origin +
    "/v1/sessions/\{@uri.encode_component(session)}/files/pdf?path=\{@uri.encode_component(path)}&expected_sig=\{@uri.encode_component(expected_sig)}"
  let (response, _) = @http.post(url, bytes, headers={
    "Content-Type": "application/pdf",
    "Authorization": "Bearer " + token,
  }) catch {
    _ => raise RequestError(Unreachable)
  }
  if response.code == 412 || response.code == 404 {
    return None
  }
  check_status(response.code)
  guard response.headers.get("ETag") is Some(sig) && !sig.is_empty() else {
    raise RequestError(Malformed)
  }
  Some(sig)
}
