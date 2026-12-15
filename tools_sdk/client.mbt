///|
/// The canonical SDK entry point for every host-enabled tool. The host owns
/// tool names, argument validation, defaults, and callable-tool permissions;
/// enabling another tool needs no SDK release. Arguments are forwarded unchanged.
/// Reads the run-scoped
/// OPENSEEK_PTC capability. Never retries. Missing/invalid capabilities fail
/// before sending a request; cancellation propagates to the caller.
pub async fn call(name : String, arguments : Json) -> CallResult {
  let handoff = decode_handoff(@env.get_env_var("OPENSEEK_PTC"))
  request(
    handoff.url,
    handoff.token,
    name,
    arguments,
    wait_for_approval=handoff.approval_tools.contains(name),
  )
}

///|
fn decode_handoff(raw : String?) -> @transport.Handoff raise TransportError {
  let handoff = raw.bind(text => {
    @transport.Handoff::try_from_json(@json.parse(text))
  }) catch {
    _ => raise TransportError("Invalid PTC host handoff")
  }
  guard handoff is Some(handoff) else {
    raise TransportError("No PTC host. Run with mbtx(ptc=true).")
  }
  handoff
}

///|
async fn request(
  url : String,
  token : String,
  name : String,
  arguments : Json,
  wait_for_approval~ : Bool = false,
  timeout_ms~ : Int32 = @transport.DefaultTimeoutMs,
) -> CallResult {
  let body : Json = { "version": 1, "name": name, "arguments": arguments }
  let result = @transport.post(
    url,
    token,
    body,
    label="PTC",
    wait_for_approval~,
    timeout_ms~,
  ) catch {
    @transport.TransportError(message) => raise TransportError(message)
  }
  decode_result(result)
}

///|
fn decode_result(result : Json) -> CallResult raise TransportError {
  let envelope : @transport.Envelope = @json.from_json(result) catch {
    @json.JsonDecodeError((path, _)) if path.to_string() == "/is_error" =>
      raise TransportError("Invalid PTC error flag")
    _ =>
      raise TransportError(
        "Invalid PTC response; execution outcome may be unknown",
      )
  }
  {
    content: envelope.content,
    is_error: envelope.is_error,
    data: envelope.data,
  }
}
