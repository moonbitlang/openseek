///|
/// Default request timeout covering a host's 120-second tool deadline.
pub const DefaultTimeoutMs : Int32 = 125000

///|
/// Decoded v1 host handoff capability.
pub struct Handoff {
  url : String
  token : String
  raw : Json
}

///|
/// Decoded v1 host reply envelope.
pub struct Envelope {
  content : String
  is_error : Bool
  data : Json?
  raw : Json
}

///|
/// Low-level transport/framing failure before or during a host call.
pub suberror TransportError {
  TransportError(String)
}

///|
/// Decode a v1 host handoff from an environment variable. Returns `None` for
/// expected absence (an unset variable or `{"version":1,"available":false}`)
/// and raises `TransportError(invalid)` when the payload is malformed.
pub fn decode_handoff(
  raw : String?,
  invalid~ : String,
) -> Handoff? raise TransportError {
  guard raw is Some(raw) else { return None }
  let json = @json.parse(raw) catch { _ => raise TransportError(invalid) }
  if json is { "version": 1, "available": false, .. } {
    return None
  }
  guard json is { "version": 1, "url": String(url), "token": String(token), .. } else {
    raise TransportError(invalid)
  }
  Some({ url, token, raw: json, })
}

///|
/// Send one v1 JSON POST to a host endpoint without retrying and return the
/// parsed JSON response body.
pub async fn post(
  url : String,
  token : String,
  request : Json,
  label~ : String,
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
    guard response.code == 200 else {
      raise TransportError(
        "\{label} transport failed (HTTP \{response.code}); execution outcome may be unknown",
      )
    }
    @json.parse(client.text.read_all())
  }

  try {
    if wait_for_approval {
      send()
    } else {
      @async.with_timeout(timeout_ms, send)
    }
  } catch {
    TransportError(_) as error => raise error
    _ =>
      raise TransportError(
        "\{label} connection failed, timed out, or returned invalid JSON; execution outcome may be unknown",
      )
  }
}

///|
/// Decode a v1 host reply envelope.
pub fn decode_envelope(
  result : Json,
  label~ : String,
) -> Envelope raise TransportError {
  guard result
    is {
      "version": 1,
      "content": String(content),
      "is_error": is_error_json,
      ..
    } else {
    raise TransportError(
      "Invalid \{label} response; execution outcome may be unknown",
    )
  }
  let is_error = match is_error_json {
    True => true
    False => false
    _ => raise TransportError("Invalid \{label} error flag")
  }
  let data = match result {
    { "data": data, .. } => Some(data)
    _ => None
  }
  { content, is_error, data, raw: result, }
}
