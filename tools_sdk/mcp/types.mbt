///|
/// An MCP tool's result. A tool failure is a value with `is_error`; a
/// transport failure raises `TransportError`.
pub struct CallResult {
  /// The tool's text, which names each saved image's file.
  content : String
  is_error : Bool
  /// The tool's structured result, when it has one and it fits beside the
  /// text.
  data : Json?
  /// Files the host saved the tool's images in. Show one to the model by
  /// passing its path to `@openseek_tools.call("image", { "path": path })`.
  images : Array[String]
}

///|
/// One page of an MCP tool search. The same tools appear twice: `text` renders
/// them for the model once a script prints it, and `tools` holds them as
/// records with their raw JSON Schemas for the script to select from.
/// Printing the page directly displays `text`.
pub struct SearchPage {
  /// The page rendered for the model.
  text : String
  /// The named server's instructions, on the first page of a search that
  /// names a `server`.
  instructions : String?
  tools : Array[Tool]
  /// The number of matching tools across every page.
  total : Int32
  /// The `offset` that continues the listing, when more tools match.
  next_offset : Int32?
}

///|
pub impl Show for SearchPage with fn output(self, logger) {
  logger.write_string(self.text)
}

///|
/// An MCP tool as its server describes it. `server` and `name` are what
/// `call` takes.
pub struct Tool {
  server : String
  name : String
  description : String
  /// The JSON Schema of the tool's arguments.
  input_schema : Json
  /// The JSON Schema of the result `data`, when the server declares one.
  output_schema : Json?
}

///|
/// The search was refused (an unknown server or invalid arguments), or the
/// host's catalog could not be downloaded. A search changes nothing, so it is
/// always safe to run again.
pub suberror SearchError {
  SearchError(String)
}

///|
/// The reason, so a script that lets the error escape prints why.
pub impl Show for SearchError with fn output(self, logger) {
  let SearchError(message) = self
  logger.write_string("SearchError: \{message}")
}

///|
/// The handoff is checked before sending. For failures during the exchange,
/// the MCP host may already have executed the tool.
pub suberror TransportError {
  NoHost
  InvalidHandoffJson(@json.ParseError)
  InvalidHandoff(@json.JsonDecodeError)
  HttpStatus(Int32)
  TimedOut(timeout_ms~ : Int32)
  Io(Error)
  InvalidResponseJson(@json.ParseError)
  InvalidResponse(@json.JsonDecodeError)
  InvalidImageList(@json.JsonDecodeError)
}

///|
fn TransportError::message(self : TransportError) -> String {
  match self {
    NoHost => "No MCP host: this run has no MCP servers configured."
    InvalidHandoffJson(_) => "Invalid JSON in MCP host handoff"
    InvalidHandoff(_) => "Invalid MCP host handoff"
    HttpStatus(code) => "MCP host transport failed (HTTP \{code})"
    TimedOut(timeout_ms~) => "MCP host request timed out after \{timeout_ms} ms"
    Io(_) => "MCP host connection failed"
    InvalidResponseJson(_) => "MCP host returned invalid JSON"
    InvalidResponse(_) => "Invalid MCP host response"
    InvalidImageList(_) => "Invalid MCP host image list"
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
