///|
/// The host a script needs for a tool call.
pub(all) enum Host {
  Ptc
  Mcp
}

///|
/// Both clients validate the handoff before sending. Once a request has
/// been sent, the host may already have executed the tool.
pub(all) suberror TransportError {
  NoHost(Host)
  InvalidHandoffJson(@json.ParseError)
  InvalidHandoff(@json.JsonDecodeError)
  HttpStatus(Int32)
  TimedOut(timeout_ms~ : Int32)
  Io(Error)
  InvalidResponseJson(@json.ParseError)
  InvalidResponse(@json.JsonDecodeError)
  /// Only MCP replies carry a list of saved images.
  InvalidImageList(@json.JsonDecodeError)
}

///|
/// The underlying reason, also used for read-only MCP catalog searches.
pub fn TransportError::message(self : TransportError) -> String {
  match self {
    NoHost(Ptc) => "No PTC host. Run with mbtx(ptc=true)."
    NoHost(Mcp) => "No MCP host: this run has no MCP servers configured."
    InvalidHandoffJson(_) => "Invalid JSON in host handoff"
    InvalidHandoff(_) => "Invalid host handoff"
    HttpStatus(code) => "Host request failed (HTTP \{code})"
    TimedOut(timeout_ms~) => "Host request timed out after \{timeout_ms} ms"
    Io(_) => "Host connection failed"
    InvalidResponseJson(_) => "Host returned invalid JSON"
    InvalidResponse(_) => "Invalid host response"
    InvalidImageList(_) => "Invalid MCP host image list"
  }
}

///|
/// Keep the underlying causes available without printing host data.
pub impl Show for TransportError with fn output(self, logger) {
  logger.write_string("TransportError: \{self.message()}")
  match self {
    NoHost(_) | InvalidHandoffJson(_) | InvalidHandoff(_) => ()
    _ => logger.write_string(". The host may already have executed the tool.")
  }
}
