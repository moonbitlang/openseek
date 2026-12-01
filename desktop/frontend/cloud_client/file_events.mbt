///|
priv struct WorkspaceEvent {
  events : Array[@protocol.FsEventPayload]?
}

///|
impl FromJson for WorkspaceEvent with fn from_json(json, path) {
  guard json is Object(fields) else {
    raise @json.JsonDecodeError((path, "expected workspace event object"))
  }
  let events = match fields.get("events") {
    Some(value) => Some(@json.from_json(value, path=path.add_key("events")))
    None => None
  }
  { events, }
}

///|
fn workspace_event(
  event : String,
  data : String,
) -> WorkspaceEvent? raise RequestError {
  guard event == "workspace_invalidated" else { return None }
  let json = @json.parse(data) catch { _ => raise RequestError(Malformed) }
  Some(@json.from_json(json) catch { _ => raise RequestError(Malformed) })
}

///|
#derive(FromJson)
priv struct WorkspaceDiagnostics {
  path : String
  diagnostics : Array[@protocol.LspDiagnostic]
}

///|
fn workspace_diagnostics(
  data : String,
) -> WorkspaceDiagnostics raise RequestError {
  @json.from_json(@json.parse(data)) catch {
    _ => raise RequestError(Malformed)
  }
}

///|
/// Watch one connection. The owner closes the exposed client on unload and
/// decides whether to reconnect after EOF or failure. The active guard also
/// fences a response that arrives after the owner has unloaded.
pub async fn watch_files(
  token : String,
  session : String,
  selection : String?,
  opened : (@http.Client) -> Unit,
  active : () -> Bool,
  invalidated : (Array[@protocol.FsEventPayload]?) -> Unit,
  published~ : (String, Array[@protocol.LspDiagnostic]) -> Unit = (_, _) => (),
) -> Unit {
  let client = @http.Client(cloud_origin, headers={
    "Authorization": "Bearer " + token,
    "Content-Type": "application/json",
    "Accept": "text/event-stream",
  }) catch {
    _ => raise RequestError(Unreachable)
  }
  defer client.close()
  guard active() else { return }
  opened(client)
  guard active() else { return }
  let path = "/v1/sessions/\{@uri.encode_component(session)}/files/events"
  let response = try {
    match selection {
      Some(body) => client.post(path, body)
      None => client.get(path)
    }
  } catch {
    _ => raise RequestError(Unreachable)
  }
  guard active() else { return }
  check_status(response.code)
  let parser = SseParser::new()
  while active() {
    let line = client.read_until("\n") catch {
      _ => raise RequestError(Unreachable)
    }
    guard active() else { break }
    guard line is Some(line) else { break }
    guard parser.line(line) is Some((event, data)) else { continue }
    if event == "diagnostics" {
      let push = workspace_diagnostics(data)
      published(push.path, push.diagnostics)
    } else if workspace_event(event, data) is Some(batch) {
      invalidated(batch.events)
    }
  }
}
