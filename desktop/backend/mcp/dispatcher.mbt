///|
/// Transport-independent MCP tools and JSON-RPC dispatch. Handlers keep the
/// browser and session objects supplied by the host that constructs them.
struct Dispatcher {
  version : String
  tools : Map[String, Tool]
}

///|
/// Construct a dispatcher without opening any transport or process streams.
pub fn Dispatcher::Dispatcher(
  tools : Array[Tool],
  version~ : String,
) -> Dispatcher {
  { version, tools: Map::from_array(tools.map(tool => (tool.name, tool))), }
}

///|
/// Reported as `serverInfo.name`.
const ServerName = "seekmoon"
