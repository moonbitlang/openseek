///|
/// The canonical SDK entry point for every host-enabled tool. The host owns
/// tool names, argument validation, defaults, and callable-tool permissions;
/// enabling another tool needs no SDK release. Arguments are forwarded unchanged.
/// Reads the run-scoped `OPENSEEK_PTC` capability. Missing or invalid
/// capabilities fail before sending. JSON and I/O errors propagate directly.
/// Never retries. Caller cancellation propagates.
pub async fn call(name : String, arguments : Json) -> CallResult {
  let raw = @env.get_env_var("OPENSEEK_PTC")
  let handoff = raw.bind(text => {
    @transport.Handoff::try_from_json(@json.parse(text))
  })
  guard handoff is Some(handoff) else { raise TransportError::NoHost(Ptc) }
  request(
    name,
    arguments,
    url=handoff.url,
    token=handoff.token,
    wait_for_approval=handoff.approval_tools.contains(name),
  )
}

///|
async fn request(
  name : String,
  arguments : Json,
  url~ : String,
  token~ : String,
  wait_for_approval~ : Bool = false,
  timeout_ms~ : Int32 = @transport.DefaultTimeoutMs,
) -> CallResult {
  let body : Json = { "version": 1, "name": name, "arguments": arguments }
  let result = @transport.post(
    body,
    url~,
    token~,
    wait_for_approval~,
    timeout_ms~,
  )
  decode_result(result)
}

///|
fn decode_result(result : Json) -> CallResult raise @json.JsonDecodeError {
  let envelope : @transport.Envelope = @json.from_json(result)
  {
    content: envelope.content,
    is_error: envelope.is_error,
    data: envelope.data,
  }
}
