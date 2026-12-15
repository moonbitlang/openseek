///|
/// A host tool result. Tool failures are values; transport failures raise.
pub struct CallResult {
  content : String
  is_error : Bool
  data : Json?
}

///|
/// The handoff is checked before sending. For failures during the exchange,
/// the host may already have executed the tool.
pub suberror TransportError {
  NoHost
  InvalidHandoffJson(@json.ParseError)
  InvalidHandoff(@json.JsonDecodeError)
  HttpStatus(Int32)
  TimedOut(timeout_ms~ : Int32)
  Io(Error)
  InvalidResponseJson(@json.ParseError)
  InvalidResponse(@json.JsonDecodeError)
}

///|
fn TransportError::message(self : TransportError) -> String {
  match self {
    NoHost => "No PTC host. Run with mbtx(ptc=true)."
    InvalidHandoffJson(_) => "Invalid JSON in PTC host handoff"
    InvalidHandoff(_) => "Invalid PTC host handoff"
    HttpStatus(code) => "PTC transport failed (HTTP \{code})"
    TimedOut(timeout_ms~) => "PTC request timed out after \{timeout_ms} ms"
    Io(_) => "PTC connection failed"
    InvalidResponseJson(_) => "PTC returned invalid JSON"
    InvalidResponse(_) => "Invalid PTC response"
  }
}

///|
/// Keep the underlying causes available without printing host data.
pub impl Show for TransportError with fn output(self, logger) {
  logger.write_string("TransportError: \{self.message()}")
  match self {
    NoHost | InvalidHandoffJson(_) | InvalidHandoff(_) => ()
    _ => logger.write_string(". The host may already have executed the tool.")
  }
}
