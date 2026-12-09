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
pub(all) struct DirectoryListing {
  entries : Array[@protocol.DirEntry]
  directories : Map[String, Array[@protocol.DirEntry]]
}

///|
/// Read three levels of the session tree, grouped by workspace-relative directory.
pub async fn read_directory(
  token : String,
  session : String,
  path : String,
) -> DirectoryListing {
  let json = request(
    cloud_origin,
    "/v1/sessions/\{@uri.encode_component(session)}/files?path=\{@uri.encode_component(path)}&depth=3",
    Get,
    token~,
  )
  guard json is { "entries": entries, "directories": directories, .. } else {
    raise RequestError(Malformed)
  }
  {
    entries: @json.from_json(entries),
    directories: @json.from_json(directories),
  } catch {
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
/// A Cloud content signature is the server's opaque HTTP validator. It stays
/// with the existing cached document; Host signatures keep their own meaning.
fn validated_reply(
  json : Json,
  etag : String?,
) -> @protocol.ReadFileReply raise RequestError {
  let reply : @protocol.ReadFileReply = @json.from_json(json) catch {
    _ => raise RequestError(Malformed)
  }
  match reply {
    Content(content~, absolute~, ..) => {
      guard etag is Some(sig) && !sig.is_empty() else {
        raise RequestError(Malformed)
      }
      Content(content~, absolute~, sig~)
    }
    BinaryContent(data_base64~, media_type~, ..) => {
      guard etag is Some(sig) && !sig.is_empty() else {
        raise RequestError(Malformed)
      }
      BinaryContent(data_base64~, media_type~, sig~)
    }
    Binary | Oversized => reply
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
  let (response, data) = @http.request(
    cloud_origin + file_content_path(session, path, allow_large),
    Get,
    { "Authorization": "Bearer " + token },
    "",
  ) catch {
    _ => raise RequestError(Unreachable)
  }
  check_status(response.code)
  let json = data.json() catch { _ => raise RequestError(Malformed) }
  validated_reply(json, response.headers.get("ETag"))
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
