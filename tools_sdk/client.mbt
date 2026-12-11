///|
/// The canonical SDK entry point for every host-enabled tool. The host owns
/// tool names, argument validation, defaults, and callable-tool permissions;
/// enabling another tool needs no SDK release. Arguments are forwarded unchanged.
/// Reads the run-scoped
/// OPENSEEK_PTC capability. Never retries. Missing/invalid capabilities fail
/// before sending a request; cancellation propagates to the caller.
pub async fn call(name : String, arguments : Json) -> CallResult {
  let (url, token, approval_tools) = decode_handoff(
    @env.get_env_var("OPENSEEK_PTC"),
  )
  request(
    url,
    token,
    name,
    arguments,
    wait_for_approval=approval_tools.contains(name),
  )
}

///|
fn decode_handoff(
  raw : String?,
) -> (String, String, Array[String]) raise TransportError {
  let handoff = @transport.decode_handoff(
    raw,
    invalid="Invalid PTC host handoff",
  ) catch {
    @transport.TransportError(message) => raise TransportError(message)
  }
  guard handoff is Some(handoff) else {
    raise TransportError("No PTC host. Run with mbtx(ptc=true).")
  }
  let approval_tools : Array[String] = match handoff.raw {
    { "approval_tools": Array(names), .. } =>
      [
        for name in names if name is String(name) => name
      ]
    _ => []
  }
  (handoff.url, handoff.token, approval_tools)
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
  let envelope = @transport.decode_envelope(result, label="PTC") catch {
    @transport.TransportError(message) => raise TransportError(message)
  }
  {
    content: envelope.content,
    is_error: envelope.is_error,
    data: envelope.data,
  }
}
