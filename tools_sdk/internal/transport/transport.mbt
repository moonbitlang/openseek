///|
using @error {type TransportError}

///|
/// Default request timeout covering a host's 120-second tool deadline.
pub const DefaultTimeoutMs : Int32 = 125000

///|
/// Decoded v1 host handoff capability.
pub struct Handoff {
  url : String
  token : String
  approval_tools : Array[String]
}

///|
/// Decoded v1 host reply envelope.
pub struct Envelope {
  content : String
  is_error : Bool
  data : Json?
}

///|
/// Missing and explicitly unavailable handoffs both mean the host is absent.
pub fn decode_handoff(
  raw : String?,
  host~ : @error.Host,
) -> Handoff raise TransportError {
  let json = raw.map(text => @json.parse(text)) catch {
    error => raise InvalidHandoffJson(error)
  }
  let handoff = json.bind(Handoff::try_from_json) catch {
    error => raise InvalidHandoff(error)
  }
  guard handoff is Some(handoff) else { raise NoHost(host) }
  handoff
}

///|
/// A v1 host can explicitly mark the handoff unavailable. All other
/// payloads must describe a usable host.
fn Handoff::try_from_json(json : Json) -> Handoff? raise @json.JsonDecodeError {
  if json is { "version": 1, "available": false, .. } {
    None
  } else {
    Some(@json.from_json(json))
  }
}

///|
impl FromJson for Handoff with fn from_json(json, path) {
  guard json is { "version": 1, "url": String(url), "token": String(token), .. } else {
    raise path.error("expected a v1 host handoff with a URL and token")
  }
  let approval_tools = match json {
    { "approval_tools": Array(names), .. } =>
      [
        for name in names if name is String(name) => name
      ]
    _ => []
  }
  { url, token, approval_tools, }
}

///|
/// Send one v1 JSON POST to a host endpoint without retrying and return the
/// parsed JSON response body.
pub async fn post(
  url : String,
  token : String,
  request : Json,
  wait_for_approval~ : Bool = false,
  timeout_ms~ : Int32 = DefaultTimeoutMs,
) -> Json raise TransportError {
  // No retries: a lost response does not prove a call failed to execute.
  async fn send() -> Json {
    let client = @http.post_stream(url, headers={
      "Authorization": "Bearer \{token}",
      "Content-Type": "application/json",
    })
    defer client.close()
    client.text.write_json(request)
    let response = client.end_request()
    guard response.code == 200 else { raise @error.HttpStatus(response.code) }
    @json.parse(client.text.read_all())
  }

  try {
    if wait_for_approval {
      send()
    } else {
      @async.with_timeout(timeout_ms, send, error=@error.TimedOut(timeout_ms~))
    }
  } catch {
    TransportError::_ as error => raise error
    @json.ParseError::_ as error => raise InvalidResponseJson(error)
    error => raise Io(error)
  }
}

///|
/// Report invalid v1 fields together with the decoder's path.
pub fn Envelope::decode(json : Json) -> Envelope raise TransportError {
  @json.from_json(json) catch {
    error => raise InvalidResponse(error)
  }
}

///|
/// Decode the common v1 fields. An explicit null is still a data value.
impl FromJson for Envelope with fn from_json(json, path) {
  guard json
    is {
      "version": 1,
      "content": String(content),
      "is_error": is_error_json,
      ..
    } else {
    raise path.error("expected a v1 host response with content and is_error")
  }
  let is_error = @json.from_json(is_error_json, path=path.add_key("is_error"))
  let data = match json {
    { "data": data, .. } => Some(data)
    _ => None
  }
  { content, is_error, data, }
}
