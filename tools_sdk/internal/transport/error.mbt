///|
/// The host a script needs for a tool call.
pub(all) enum Host {
  Ptc
  Mcp
}

///|
/// Internal failures shared by PTC and MCP. JSON and I/O errors propagate directly.
pub(all) suberror TransportError {
  NoHost(Host)
  HttpStatus(Int32)
  TimedOut(timeout_ms~ : Int32)
}

///|
/// The underlying reason, also used for read-only MCP catalog searches.
pub fn TransportError::message(self : TransportError) -> String {
  match self {
    NoHost(Ptc) => "No PTC host. Run with mbtx(ptc=true)."
    NoHost(Mcp) => "No MCP host: this run has no MCP servers configured."
    HttpStatus(code) => "Host request failed (HTTP \{code})"
    TimedOut(timeout_ms~) => "Host request timed out after \{timeout_ms} ms"
  }
}

///|
/// Warn when a failed request may already have reached the host.
pub impl Show for TransportError with fn output(self, logger) {
  logger.write_string("TransportError: \{self.message()}")
  match self {
    NoHost(_) => ()
    HttpStatus(_) | TimedOut(..) =>
      logger.write_string(". The host may already have executed the tool.")
  }
}
