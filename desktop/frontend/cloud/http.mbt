///|
pub using @cloud_client {cloud_origin}

///|
using @cloud_client {check_status, request}

///|
priv enum ConditionalJson {
  Changed(Json, String?)
  Unchanged(String)
}

///|
async fn conditional_get(
  path : String,
  token : String,
  etag : String?,
) -> ConditionalJson {
  let headers : @http.Headers = { "Authorization": "Bearer " + token }
  if etag is Some(etag) {
    headers["If-None-Match"] = etag
  }
  let (response, body) = @http.get(path, headers~) catch {
    _ => raise @cloud_client.RequestError(Unreachable)
  }
  let validator = response.headers.get("ETag")
  if response.code == 304 && etag is Some(sent) {
    return Unchanged(validator.unwrap_or(sent))
  }
  check_status(response.code)
  let json = body.json() catch {
    _ => raise @cloud_client.RequestError(Malformed)
  }
  Changed(json, validator)
}

///|
async fn list_sessions(
  token : String,
  etag : String?,
  epoch : Int32,
  request : Int32,
) -> Msg {
  // Empty projects and renames do not change the session list ETag.
  let (sessions, projects) = @async.with_task_group(group => {
    let catalog = group.spawn(() => {
      decode_projects(
        @cloud_client.request(cloud_origin, "/v1/projects", Get, token~),
      )
    })
    let sessions = conditional_get(cloud_origin + "/v1/sessions", token, etag)
    (sessions, catalog.wait())
  })
  match sessions {
    Changed(reply, etag) =>
      Listed(
        epoch,
        request,
        decode_sessions(reply),
        projects~,
        allow_shell=match reply {
          { "allow_shell": True, .. } => Some(true)
          { "allow_shell": False, .. } => Some(false)
          _ => None
        },
        etag~,
        at_ms=@interop.now_ms(),
      )
    Unchanged(_) =>
      ListUnchanged(epoch, request, projects~, at_ms=@interop.now_ms())
  }
}

///|
priv suberror CheckoutConflict {
  ArchiveConflict(@protocol.ArchiveNeedsForceReply)
  DeleteConflict(@protocol.CheckoutRemoval)
}

///|
async fn check_delete(
  token : String,
  session : String,
) -> @protocol.CheckoutRemoval? {
  let json = request(
    cloud_origin,
    "/v1/sessions/\{@uri.encode_component(session)}/delete-check",
    Get,
    token~,
  )
  let reply : @protocol.SessionDeleteCheckReply = @json.from_json(json) catch {
    _ => raise @cloud_client.RequestError(Malformed)
  }
  reply.checkout
}

///|
async fn delete_session(
  token : String,
  id : String,
  checkout : @protocol.CheckoutRemoval?,
) -> Unit {
  let query = match checkout {
    Some(checkout) => {
      let force = @interop.discard_changes(checkout)
      "?worktree=\{@uri.encode_component(checkout.worktree)}&force=\{force}"
    }
    None => ""
  }
  delete_resource(
    token,
    "/v1/sessions/\{@uri.encode_component(id)}" + query,
    session=true,
  )
}

///|
async fn delete_resource(
  token : String,
  path : String,
  session~ : Bool = false,
) -> Unit {
  let (response, data) = @http.request(
    cloud_origin + path,
    Delete,
    { "Authorization": "Bearer " + token },
    "",
  ) catch {
    _ => raise @cloud_client.RequestError(Unreachable)
  }
  if session && response.code == 409 {
    // A busy session returns plain text. Only a structured removal can
    // authorize another confirmation.
    let body = data.json() catch { _ => raise @cloud_client.RequestError(Busy) }
    let checkout : @protocol.CheckoutRemoval = @json.from_json(body) catch {
      _ => raise @cloud_client.RequestError(Http(409))
    }
    raise DeleteConflict(checkout)
  }
  // Deletion is idempotent, and a successful 204 has no JSON body.
  if response.code != 404 {
    check_status(response.code)
  }
}

///|
/// A page is one turn; `HistoryWindow` indexes pages by turn offset.
const HistoryPageSize = 1

///|
/// A latest-page read validated by its cached ETag.
priv enum LatestHistory {
  Changed(History)
  Unchanged(String)
}

///|
async fn load_history(
  token : String,
  session : String,
  view : @protocol.CloudHistoryView,
  etag : String?,
  offset? : Int32,
) -> LatestHistory {
  let path = cloud_origin +
    "/v1/sessions/\{@uri.encode_component(session)}/messages?view=\{view.wire_name()}&limit=\{HistoryPageSize}"
  let path = offset.map_or(path, offset => path + "&offset=\{offset}")
  match conditional_get(path, token, etag) {
    Changed(json, etag) => Changed({ ..decode_history(json), etag, })
    Unchanged(etag) => Unchanged(etag)
  }
}

///|
async fn load_latest_history(
  token : String,
  session : String,
  view : @protocol.CloudHistoryView,
  etag : String?,
  epoch : Int32,
  request : Int32,
) -> Msg {
  match load_history(token, session, view, etag) {
    Changed(history) => Loaded(epoch, session, request, history)
    Unchanged(etag) => HistoryUnchanged(epoch, session, request, etag)
  }
}

///|
/// Read one earlier turn. No validator is sent, so the reply is always a page.
async fn load_turn_history(
  token : String,
  session : String,
  view : @protocol.CloudHistoryView,
  offset : Int32,
) -> History {
  guard load_history(token, session, view, None, offset~) is Changed(history) else {
    raise @cloud_client.RequestError(Malformed)
  }
  history
}

///|
async fn edit_session(
  token : String,
  session : String,
  edit : SessionEdit,
  force~ : Bool = false,
) -> Unit {
  let suffix = if force { "?force=true" } else { "" }
  let (response, data) = @http.request(
    cloud_origin + "/v1/sessions/\{@uri.encode_component(session)}" + suffix,
    Patch,
    { "Authorization": "Bearer " + token, "Content-Type": "application/json" },
    ToJson::to_json(edit).stringify(),
  ) catch {
    _ => raise @cloud_client.RequestError(Unreachable)
  }
  // Metadata updates return an empty 204, not a JSON document.
  if response.code == 409 {
    if edit is Archive(true) {
      let refusal : @protocol.ArchiveNeedsForceReply = @json.from_json(
        data.json(),
      ) catch {
        _ => raise @cloud_client.RequestError(Http(409))
      }
      raise ArchiveConflict(refusal)
    }
    raise @cloud_client.RequestError(Http(409))
  }
  check_status(response.code)
}

///|
/// The response acknowledges delivery only. The existing session subscription
/// owns engine receipts and task lifecycle; this request never retries.
async fn send_command(
  token : String,
  session : String,
  command : @wire.Command,
  task_id? : String,
  client_id? : String,
) -> ControlResult {
  let body : CommandRequest = { command, task_id, }
  // Older Cloud hosts ignore capability/originating-client query parameters and
  // still accept the prompt without rejecting unknown JSON fields.
  let query = if command is @wire.Prompt(..) {
    match client_id {
      Some(id) if !id.is_empty() =>
        "?session_questions=true&client_id=\{@uri.encode_component(id)}"
      _ => "?session_questions=true"
    }
  } else {
    ""
  }
  let (response, data) = @http.request(
    cloud_origin +
    "/v1/sessions/\{@uri.encode_component(session)}/commands" +
    query,
    Post,
    { "Authorization": "Bearer " + token, "Content-Type": "application/json" },
    ToJson::to_json(body).stringify(),
  ) catch {
    _ => raise @cloud_client.RequestError(Unreachable)
  }
  if response.code == 409 {
    // A refusal is definitive regardless of its body encoding.
    let body = data.text()
    let json : Json = @json.parse(body) catch { _ => null }
    let reason = match json {
      { "error": String(error), .. } => error.trim()
      _ => body.trim()
    }
    return ControlResult::refused(
      if reason.is_empty() {
        "HTTP 409"
      } else {
        reason.to_owned()
      },
    )
  }
  if response.code != 202 {
    check_status(response.code)
  }
  let json = data.json() catch {
    _ => raise @cloud_client.RequestError(Malformed)
  }
  if response.code == 202 && json is { "accepted": True, .. } {
    Accepted
  } else {
    raise @cloud_client.RequestError(Malformed)
  }
}

///|
/// Capture the server's standalone export from the original engine records.
pub async fn export_snapshot(
  token : String,
  session : String,
) -> @protocol.SessionSnapshot {
  let snapshot = request(
    cloud_origin,
    "/v1/sessions/\{@uri.encode_component(session)}/export",
    Get,
    token~,
  ) catch {
    @cloud_client.RequestError(Busy) =>
      raise @cloud_client.RequestError(ExportUnavailable)
    error => raise error
  }
  @json.from_json(snapshot) catch {
    _ => raise @cloud_client.RequestError(Malformed)
  }
}

///|
/// Publish a service-captured conversation or file; never download it for an upload.
pub async fn share(
  token : String,
  session : String,
  idempotency_key : String,
  path? : String,
  scope~ : @protocol.CloudFileScope = Workspace,
) -> String {
  let response = request(
    cloud_origin,
    "/v1/sessions/\{@uri.encode_component(session)}/" +
    (if path is Some(_) { "files/share" } else { "share" }),
    Post,
    token~,
    body=match path {
      Some(path) =>
        match scope {
          Workspace => { "path": path, "idempotency_key": idempotency_key }
          Artifact =>
            {
              "path": path,
              "idempotency_key": idempotency_key,
              "scope": "artifact",
            }
        }
      None => { "idempotency_key": idempotency_key }
    },
  ) catch {
    @cloud_client.RequestError(Busy) if path is None =>
      raise @cloud_client.RequestError(ExportUnavailable)
    error => raise error
  }
  guard response is { "url": String(url), .. } && !url.is_empty() else {
    raise @cloud_client.RequestError(Malformed)
  }
  url
}

///|
/// Create a Cloud chat from an export. The service downloads share links
/// itself, from its account origin, and answers 201 with the new session id.
/// Rejections the user can act on (wrong origin, missing or expired share,
/// unreachable share host) carry the service's explanation.
pub async fn import_session(
  token : String,
  source : @protocol.SessionImportSource,
) -> Result[String, @cloud_client.Failure] {
  let (response, data) = @http.request(
    cloud_origin + "/v1/sessions/import",
    Post,
    { "Authorization": "Bearer " + token, "Content-Type": "application/json" },
    ({ "source": source.to_json() } : Json).stringify(),
  ) catch {
    _ => return Err(@cloud_client.Unreachable)
  }
  if response.code is (400 | 404 | 410 | 502) {
    let message = data.text() catch { _ => "" }
    if !message.is_blank() {
      return Err(@cloud_client.RemoteMessage(message.trim().to_owned()))
    }
  }
  check_status(response.code) catch {
    @cloud_client.RequestError(failure) => return Err(failure)
  }
  let json = data.json() catch { _ => return Err(@cloud_client.Malformed) }
  guard response.code == 201 &&
    json is { "id": String(id), .. } &&
    !id.is_empty() else {
    return Err(@cloud_client.Malformed)
  }
  Ok(id)
}

///|
pub async fn answer_question(
  token : String,
  answer : @protocol.UserQuestionAnswer,
) -> @protocol.UserQuestionSnapshot {
  let (response, data) = @http.post(
    cloud_origin +
    "/v1/sessions/\{@uri.encode_component(answer.session)}/questions/answer",
    answer.to_json().stringify(),
    headers={
      "Authorization": "Bearer " + token,
      "Content-Type": "application/json",
    },
  ) catch {
    _ => raise @cloud_client.RequestError(Unreachable)
  }
  // A closed question returns its current snapshot. Other admission conflicts
  // carry no snapshot and must leave the draft available for retry.
  if response.code == 409 {
    return @json.from_json(data.json()) catch {
      _ => raise @cloud_client.RequestError(Busy)
    }
  }
  check_status(response.code)
  @json.from_json(data.json())
}

///|
pub async fn submit_feedback(
  token : String,
  session : String,
  metadata : @protocol.FeedbackMetadata,
) -> @protocol.FeedbackReceipt {
  @async.with_timeout(
    240_000,
    error=@cloud_client.RequestError(
      RemoteMessage(
        "The feedback request timed out. Delivery could not be confirmed.",
      ),
    ),
  ) <| () => {
    let (response, data) = @http.post(
      cloud_origin + "/v1/sessions/\{@uri.encode_component(session)}/feedback",
      ToJson::to_json(metadata).stringify(),
      headers={
        "Authorization": "Bearer " + token,
        "Content-Type": "application/json",
      },
    )
    if response.code == 401 {
      raise @cloud_client.RequestError(Unauthorized)
    }
    guard response.code == 201 else {
      let text = data.text()
      let json = @json.parse(text) catch { _ => null }
      let message = match json {
        { "error": String(detail), .. } => detail
        _ if response.headers.get("Content-Type") is Some(mime) &&
          mime.has_prefix("text/plain") => text
        _ => ""
      }
      if !message.is_blank() {
        raise @cloud_client.RequestError(RemoteMessage(message))
      }
      raise @cloud_client.RequestError(Http(response.code))
    }
    @json.from_json(data.json()) catch {
      _ => raise @cloud_client.RequestError(Malformed)
    }
  }
}
