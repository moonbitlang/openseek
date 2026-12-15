// The JSON-RPC 2.0 message layer: the error a request can fail with, the
// envelope builders, and the classification the client routes inbound messages
// on. All pure (no transport), so it is unit-testable without a transport.

///|
/// Why a request did not yield a result: the peer answered with a JSON-RPC error
/// object, or the transport ended before any reply arrived.
pub suberror ResponseError {
  /// The peer answered with a JSON-RPC error object, carrying its `code` and
  /// `message`. `data` retains the optional protocol-defined diagnostic value
  /// instead of discarding the only structured context supplied by the peer.
  Failed(code~ : Int32, message~ : String, data~ : Json?)
  /// The transport ended before a reply to the request arrived.
  Closed
}

///|
pub impl Show for ResponseError with fn output(self, logger) {
  match self {
    Failed(code~, message~, data~) => {
      logger.write_string("JSON-RPC error \{code}: \{message}")
      if data is Some(data) {
        logger.write_string("; data=" + data.stringify())
      }
    }
    Closed => logger.write_string("transport closed before a reply")
  }
}

///|
/// Build a request envelope with a numeric id. Numeric ids let the client
/// correlate replies by `Int` rather than carrying arbitrary id shapes.
fn build_request(id : Int32, method_ : String, params : Json) -> Json {
  {
    "jsonrpc": "2.0",
    "id": Json(id.to_double()),
    "method": method_,
    "params": params,
  }
}

///|
/// Build a notification envelope — a request with no id, which the peer never
/// answers.
fn build_notification(method_ : String, params : Json) -> Json {
  { "jsonrpc": "2.0", "method": method_, "params": params }
}

///|
/// Build a success reply echoing a peer request's id (used to answer `ping`).
fn build_success_reply(id : Json, result : Json) -> Json {
  { "jsonrpc": "2.0", "id": id, "result": result }
}

///|
/// The JSON-RPC reserved code for an unimplemented method.
const MethodNotFound : Int32 = -32601

///|
/// Build an error reply echoing a peer request's id.
fn build_error_reply(id : Json, code : Int32, message : String) -> Json {
  {
    "jsonrpc": "2.0",
    "id": id,
    "error": { "code": Json(code.to_double()), "message": message },
  }
}

///|
/// One notification received from the peer (no id, no reply expected).
struct Notification {
  method_ : String
  params : Json
}

///|
/// One request received from the peer. Answer it via `Request::respond` or
/// `Request::respond_error`, preserving the single-writer transport rule.
struct Request {
  id : Json
  method_ : String
  params : Json
  client : Client
  mut answered : Bool
}

///|
/// An inbound peer-initiated JSON-RPC message delivered by `Client::recv`.
pub enum Message {
  Notification(Notification)
  Request(Request)
}

///|
/// Parsed request fields before binding to a `Client`.
priv struct RawRequest {
  id : Json
  method_ : String
  params : Json
}

///|
/// Buffered inbound item stored in `Client.inbound` without a back-reference to
/// `Client` (avoiding a reference cycle on the native RC backend).
priv enum QueuedMessage {
  QueuedNotification(Notification)
  QueuedRequest(RawRequest)
}

///|
/// What an inbound message is, so the client can route it: a reply to one of our
/// requests (carrying the outcome to deliver), a request from the peer we must
/// answer, or a notification delivered via `Client::recv`.
priv enum Incoming {
  Reply(Int32, Result[Json, ResponseError])
  IncomingRequest(RawRequest)
  IncomingNotification(Notification)
  // Neither — malformed, or a reply with a non-numeric/non-integer id we never
  // issue.
  Unknown
}

///|
/// Classify an inbound message. A `method` field marks a request (with id) or a
/// notification (without); otherwise an `id` marks a reply.
fn classify_incoming(message : Json) -> Incoming {
  if message is { "method": String(method_), .. } {
    // JSON-RPC 2.0 defines a notification by the *omission* of `id`; a present
    // `id` — even the discouraged `null` — is a request whose reply must echo
    // that id. So any message that carries an `id` member is a request.
    match message {
      { "id": id, "params": params, .. } =>
        IncomingRequest({ id, method_, params, })
      { "id": id, .. } => IncomingRequest({ id, method_, params: null, })
      { "params": params, .. } => IncomingNotification({ method_, params, })
      _ => IncomingNotification({ method_, params: null, })
    }
  } else {
    match message {
      { "id": Number(id, ..), .. } =>
        // JSON-RPC correlation requires the server to echo our exact id, and we
        // only ever issue integer ids. Accept a numeric id only when it is an
        // exact, in-range integer — `Double::to_int` truncates (1.5 -> 1) and
        // saturates out-of-range, which would misroute a reply to a real
        // pending id. A non-integer id is classified `Unknown` and dropped.
        if int_reply_id(id) is Some(reply_id) {
          // The outcome travels to the request awaiting this reply as ordinary
          // data — a peer error object is not a local failure — so the raise is
          // turned back into the `Result` that `Incoming::Reply` carries.
          let outcome : Result[Json, ResponseError] = Ok(parse_outcome(message)) catch {
            error => Err(error)
          }
          Reply(reply_id, outcome)
        } else {
          Unknown
        }
      _ => Unknown
    }
  }
}

///|
/// A numeric reply id as an `Int`, but only when it round-trips exactly (no
/// fractional part, in `Int` range). Otherwise `None`.
fn int_reply_id(id : Double) -> Int32? {
  let as_int = id.to_int()
  if as_int.to_double() == id {
    Some(as_int)
  } else {
    None
  }
}

///|
/// Read the outcome of a reply. A present, non-null `error` wins (so a failure
/// is never masked as success even when a peer sends both), but an explicit
/// `error: null` alongside a result — which many hand-rolled servers emit — is
/// not a failure; a reply with neither is a successful empty result.
///
/// Raises the peer's `ResponseError` for a real error object; the caller that
/// routes the message decides to carry it as reply data.
fn parse_outcome(message : Json) -> Json raise ResponseError {
  match message {
    { "error": error, .. } if !(error is Null) => raise parse_error(error)
    { "result": value, .. } => value
    _ => null
  }
}

///|
/// Pull `code`/`message` out of a JSON-RPC error object, defaulting each when
/// the peer omits it.
fn parse_error(error : Json) -> ResponseError {
  let code = match error {
    { "code": Number(code, ..), .. } => code.to_int()
    _ => 0
  }
  let message = match error {
    { "message": String(message), .. } => message
    _ => ""
  }
  let data = match error {
    { "data": data, .. } => Some(data)
    _ => None
  }
  Failed(code~, message~, data~)
}
