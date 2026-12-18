///|
/// A request to the MCP host, which hands its capability over in
/// `OPENSEEK_MCP`. All requests are answered with the same result envelope.
priv enum Request {
  /// An MCP server's tool.
  Call(server~ : String, tool~ : String, arguments~ : Json)
  /// One reply's worth of catalog items from `cursor`, the start when absent,
  /// of the catalog snapshot a listing started from, a new one when absent.
  /// A new one is taken once `server` has settled, every server when absent.
  List(cursor~ : Int32?, snapshot~ : Int32?, server~ : String?)
  /// Full description and arguments schema of one tool on one server.
  Describe(server~ : String, tool~ : String)
}

///|
/// The decoded result envelope
/// `{"version":1,"content","is_error","data"?,"images"?}`. `images` are the
/// paths of files the MCP host saved a call's images in.
priv struct Reply {
  content : String
  is_error : Bool
  data : Json?
  images : Array[String]
}

///|
/// The run-scoped capability decoded from `OPENSEEK_MCP`.
priv struct Capability {
  url : String
  token : String
  has_describe : Bool
}

///|
const NO_HOST = "No MCP host: this run has no MCP servers configured."

///|
/// Read the current run-scoped `OPENSEEK_MCP` capability.
fn read_capability() -> Capability raise TransportError {
  decode_handoff(@env.get_env_var("OPENSEEK_MCP"))
}

///|
/// Reads the run-scoped `OPENSEEK_MCP` capability and sends one request.
/// Never retries. A missing or invalid capability fails before sending;
/// cancellation propagates to the caller.
async fn send(
  request : Request,
  max_response_bytes? : Int32,
) -> Reply raise TransportError {
  let capability = read_capability()
  send_with_capability(capability, request, max_response_bytes?)
}

///|
/// Sends `request` using an already-decoded `capability`.
async fn send_with_capability(
  capability : Capability,
  request : Request,
  max_response_bytes? : Int32,
) -> Reply raise TransportError {
  post(capability.url, capability.token, encode(request), max_response_bytes?)
}

///|
fn decode_handoff(raw : String?) -> Capability raise TransportError {
  guard raw is Some(raw) else { raise TransportError(NO_HOST) }
  let json = @json.parse(raw) catch {
    _ => raise TransportError("Invalid MCP host handoff")
  }
  if json is { "version": 1, "available": false, .. } {
    raise TransportError(NO_HOST)
  }
  guard json is { "version": 1, "url": String(url), "token": String(token), .. } else {
    raise TransportError("Invalid MCP host handoff")
  }
  let has_describe = match json {
    { "features": Array(features), .. } =>
      features.any(feature => feature is String("describe"))
    _ => false
  }
  { url, token, has_describe, }
}

///|
fn encode(request : Request) -> Json {
  match request {
    Call(server~, tool~, arguments~) =>
      {
        "version": 1,
        "call": { "server": server, "tool": tool, "arguments": arguments },
      }
    List(cursor~, snapshot~, server~) => {
      let list = Map([])
      if cursor is Some(cursor) {
        list["cursor"] = Json(cursor)
      }
      if snapshot is Some(snapshot) {
        list["snapshot"] = Json(snapshot)
      }
      if server is Some(server) {
        list["server"] = Json(server)
      }
      { "version": 1, "list": Json::object(list) }
    }
    Describe(server~, tool~) =>
      { "version": 1, "describe": { "server": server, "tool": tool } }
  }
}

///|
/// Read an HTTP response body into a UTF-8 string, failing fast if the stream
/// exceeds `max_bytes` so a malformed response cannot exhaust sandbox memory.
async fn read_bounded_text(
  client : @http.ClientConnection,
  max_bytes : Int32,
) -> String {
  let buf = @buffer.Buffer()
  let mut total = 0
  for ;; {
    match client.read() {
      None => break
      Some(chunk) => {
        total += chunk.length()
        if total > max_bytes {
          raise TransportError(
            "MCP host response exceeded the \{max_bytes}-byte limit",
          )
        }
        buf.write_bytesview(chunk)
      }
    }
  }
  @utf8.decode(buf.to_bytes())
}

///|
/// MCP calls never wait for approval, so every request has the deadline that
/// covers the host's 120-second tool deadline.
async fn post(
  url : String,
  token : String,
  request : Json,
  timeout_ms~ : Int32 = 125000,
  max_response_bytes? : Int32,
) -> Reply raise TransportError {
  // No retries: a lost response does not prove a call failed to execute.
  async fn send() -> Json {
    let client = @http.post_stream(url, headers={
      "Authorization": "Bearer \{token}",
      "Content-Type": "application/json",
    })
    defer client.close()
    client.text.write_json(request)
    let response = client.end_request()
    guard response.code == 200 else {
      raise TransportError(
        "MCP host transport failed (HTTP \{response.code}); execution outcome may be unknown",
      )
    }
    let body = match max_response_bytes {
      Some(limit) => read_bounded_text(client, limit)
      None => client.text.read_all()
    }
    @json.parse(body)
  }
  // Caller cancellation always propagates.
  let result = @async.with_timeout(timeout_ms, send) catch {
    TransportError(_) as error => raise error
    _ =>
      raise TransportError(
        "MCP host connection failed, timed out, or returned invalid JSON; execution outcome may be unknown",
      )
  }
  decode_reply(result)
}

///|
fn decode_reply(result : Json) -> Reply raise TransportError {
  guard result
    is {
      "version": 1,
      "content": String(content),
      "is_error": is_error_json,
      ..
    } else {
    raise TransportError(
      "Invalid MCP host response; execution outcome may be unknown",
    )
  }
  let is_error = match is_error_json {
    True => true
    False => false
    _ => raise TransportError("Invalid MCP host error flag")
  }
  let data = match result {
    { "data": data, .. } => Some(data)
    _ => None
  }
  let images = match result {
    { "images": Array(paths), .. } => {
      let images = []
      for path in paths {
        guard path is String(path) else {
          raise TransportError("Invalid MCP host image list")
        }
        images.push(path)
      }
      images
    }
    { "images": _, .. } => raise TransportError("Invalid MCP host image list")
    _ => []
  }
  { content, is_error, data, images, }
}
