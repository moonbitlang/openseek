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
/// lightweight summaries for the model once a script prints it, and `tools`
/// holds them as summary records (`server`, `name`, `description`) for the
/// script to select from. Inspect a chosen tool's full description and
/// arguments schema with `@mcp.describe(server=..., tool=...)`.
/// Printing the page directly displays `text`.
pub struct SearchPage {
  /// The lightweight page rendered for the model.
  text : String
  /// The named server's instructions, on the first page of a search that
  /// names a `server`.
  instructions : String?
  /// Lightweight summaries of the tools shown on this page.
  tools : Array[ToolSummary]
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
/// Lightweight summary of one MCP tool returned by `@mcp.search`. Pass
/// `server` and `name` to `@mcp.describe(server=..., tool=...)` to inspect its
/// full description and arguments schema, or directly to `@mcp.call`.
pub struct ToolSummary {
  server : String
  name : String
  description : String
}

///|
/// Full description and arguments schema of one MCP tool returned by
/// `@mcp.describe(server~, tool~)`. Printing the value directly displays `text`,
/// which is budgeted in UTF-8 bytes to fit comfortably within `mbtx`'s output
/// limit while `input_schema` always retains the complete raw JSON Schema.
pub struct ToolDescription {
  server : String
  name : String
  description : String
  /// The server's bounded instructions when it supplied any.
  instructions : String?
  /// The complete JSON Schema of the tool's arguments (never truncated at 16 KiB).
  input_schema : Json
  /// The description and schema (or structural outline when oversized) rendered
  /// for the model.
  text : String
}

///|
pub impl Show for ToolDescription with fn output(self, logger) {
  logger.write_string(self.text)
}

///|
/// A discovery request (`@mcp.search` or `@mcp.describe`) was refused (an
/// unknown server or tool, invalid arguments, an unsupported host feature, or
/// a transport/protocol failure). Discovery changes nothing, so it is always
/// safe to run again.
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
/// The MCP host connection failed, or this run has no MCP host; a call may
/// already have executed.
pub suberror TransportError {
  TransportError(String)
}

///|
/// The reason, so a script that lets the error escape prints why.
pub impl Show for TransportError with fn output(self, logger) {
  let TransportError(message) = self
  logger.write_string("TransportError: \{message}")
}
