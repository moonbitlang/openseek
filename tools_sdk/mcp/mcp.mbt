///|
/// Calls `tool` on the MCP server `server` through the current OpenSeek
/// host's MCP host. `server` and `tool` are the server's own names, as
/// `search` lists them; `arguments` is forwarded unchanged. A tool failure is
/// a result with `is_error`; a connection/protocol failure, and a run with no
/// MCP host, raise `TransportError`. Never retries. MCP calls never wait for
/// approval, so every call keeps the ordinary 125-second deadline.
pub async fn call(
  server : String,
  tool : String,
  arguments : Json,
) -> CallResult {
  let reply = send(Call(server~, tool~, arguments~))
  {
    content: reply.content,
    is_error: reply.is_error,
    data: reply.data,
    images: reply.images,
  }
}

///|
/// Searches the MCP tools the current host has connected, returning lightweight
/// summaries without dumping JSON Schemas into `page.text`. `server` alone
/// lists that server's tools in order; `query` ranks tools by relevance (using
/// BM25 over server, name, description, and schema field names/descriptions),
/// within `server` when both are given; neither lists every tool. A blank
/// string is the same as leaving it out. Pages hold at most `limit` tools
/// (default 8) from `offset` (default 0). No match is a page with no tools.
/// Inspect a chosen tool's full description and arguments schema with
/// `@mcp.describe(server=..., tool=...)`.
///
/// The search runs in the script. The first search downloads the host's
/// catalog and later ones reuse it. The host waits a bounded time for servers
/// still connecting before it lists them: for `server` when it is given, for
/// every server otherwise, so a search for another server, or for every
/// server, downloads the catalog again unless it waited for every server
/// already. A search changes nothing, so every failure raises `SearchError`
/// and the search may simply run again.
pub async fn search(
  query? : String,
  server? : String,
  limit? : Int32,
  offset? : Int32,
) -> SearchPage raise SearchError {
  let catalog = catalog(server.filter(name => !name.is_blank()))
  let page = catalog.search(query?, server?, limit?, offset?) catch {
    @catalog.SearchError(message) => raise SearchError(message)
  }
  {
    text: page.text,
    instructions: page.instructions,
    tools: page.tools.map(entry => {
      server: entry.server,
      name: entry.tool.name,
      description: entry.tool.description,
    }),
    total: page.total,
    next_offset: page.next_offset,
  }
}

///|
/// Maximum response bytes read for a single `describe` reply (just above the
/// host's 1 MiB describe limit).
const MaxDescribeReadBytes : Int32 = 1_100_000

///|
const INVALID_DESCRIPTION = "Invalid MCP tool description from the MCP host"

///|
const DESCRIBE_UNSUPPORTED = "This OpenSeek host does not support `@mcp.describe`; upgrade the host or use an older `openseek_tools` SDK"

///|
/// Fetches the full description, arguments schema (`input_schema`), and any
/// bounded server `instructions` for one MCP tool directly from the host,
/// without the 16 KiB catalog schema cap. Printing the returned value shows a
/// UTF-8-byte-budgeted rendering (falling back to a structural outline when
/// `input_schema` is oversized) while `input_schema` always retains the raw
/// `Json`. Fails fast with `SearchError` on hosts that do not advertise the
/// `"describe"` feature.
pub async fn describe(
  server~ : String,
  tool~ : String,
) -> ToolDescription raise SearchError {
  guard !server.is_blank() else {
    raise SearchError("`server` must not be blank")
  }
  guard !tool.is_blank() else { raise SearchError("`tool` must not be blank") }
  let capability = read_capability() catch {
    TransportError(message) => raise SearchError(message)
  }
  guard capability.has_describe else { raise SearchError(DESCRIBE_UNSUPPORTED) }
  let reply = send_with_capability(
    capability,
    Describe(server~, tool~),
    max_response_bytes=MaxDescribeReadBytes,
  ) catch {
    TransportError(message) => raise SearchError(message)
  }
  guard !reply.is_error else { raise SearchError(reply.content) }
  decode_description(reply.data, expected_server=server, expected_tool=tool)
}

///|
fn decode_description(
  data : Json?,
  expected_server~ : String,
  expected_tool~ : String,
) -> ToolDescription raise SearchError {
  guard data
    is Some(
      {
        "server": String(server),
        "tool": {
          "name": String(name),
          "description": String(description),
          "input_schema": Object(_) as input_schema,
          ..
        },
        ..
      } as payload,
    ) &&
    server == expected_server &&
    name == expected_tool else {
    raise SearchError(INVALID_DESCRIPTION)
  }
  let instructions = match payload {
    { "instructions": Null, .. } => None
    { "instructions": String(text), .. } => Some(text)
    { "instructions": _, .. } => raise SearchError(INVALID_DESCRIPTION)
    _ => None
  }
  let text = @catalog.render_describe(
    server~,
    name~,
    description~,
    instructions?,
    input_schema~,
  )
  { server, name, description, instructions, input_schema, text, }
}

///|
const INVALID_CATALOG = "Invalid MCP catalog from the MCP host"

///|
/// A cached catalog scoped to the `(url, token)` handoff it was downloaded
/// from, with the server the host waited for before listing it (`None` when it
/// waited for every server).
priv struct CachedCatalog {
  url : String
  token : String
  waited : String?
  catalog : @catalog.Catalog
}

///|
/// The catalog this script downloaded. Keyed by `(url, token)` so switching or
/// clearing `OPENSEEK_MCP` never serves a stale catalog.
let downloaded : Ref[CachedCatalog?] = Ref(None)

///|
/// The host's catalog once `server` (every server when `None`) has settled:
/// the one this script already downloaded when the host waited for it then,
/// or a fresh download. A failed download is not kept, so the next search
/// tries again.
async fn catalog(server : String?) -> @catalog.Catalog raise SearchError {
  let capability = read_capability() catch {
    TransportError(message) => raise SearchError(message)
  }
  if downloaded.val is Some(cached) &&
    cached.url == capability.url &&
    cached.token == capability.token &&
    (cached.waited is None || cached.waited == server) {
    return cached.catalog
  }
  let catalog = decode_catalog(download(capability, server))
  downloaded.val = Some({
    url: capability.url,
    token: capability.token,
    waited: server,
    catalog,
  })
  catalog
}

///|
/// Every catalog item, one `list` request per reply's worth, in the host's
/// order. The first request names `server`, for the host to wait for before
/// it lists the catalog. Every request after the first names the snapshot the
/// first reply came from, so a catalog that changes meanwhile cannot shift
/// the pages. Rejects non-progressing cursors and unexpected snapshot switches.
async fn download(
  capability : Capability,
  server : String?,
) -> Array[Json] raise SearchError {
  let items : Array[Json] = []
  let mut cursor : Int32? = None
  let mut snapshot : Int32? = None
  for ;; {
    let reply = send_with_capability(
      capability,
      List(
        cursor~,
        snapshot~,
        server=if snapshot is None && cursor is None { server } else { None },
      ),
    ) catch {
      TransportError(message) => raise SearchError(message)
    }
    // A cursor the host refuses arrives as an error result with the reason.
    guard !reply.is_error else { raise SearchError(reply.content) }
    guard reply.data is Some({ "items": Array(page), .. } as data) else {
      raise SearchError(INVALID_CATALOG)
    }
    items.append(page)
    match data {
      { "snapshot": Number(id, ..), .. } if id >= 0.0 && id == id.floor() => {
        let id = id.to_int()
        match snapshot {
          Some(previous) if previous != id => raise SearchError(INVALID_CATALOG)
          _ => snapshot = Some(id)
        }
      }
      { "snapshot": _, .. } => raise SearchError(INVALID_CATALOG)
      _ => ()
    }
    match data {
      { "next_cursor": Number(next, ..), .. } if next >= 0.0 &&
        next == next.floor() => {
        let next = next.to_int()
        let progressed = match cursor {
          Some(previous) => next > previous
          None => next > 0
        }
        guard progressed else { raise SearchError(INVALID_CATALOG) }
        cursor = Some(next)
      }
      { "next_cursor": _, .. } => raise SearchError(INVALID_CATALOG)
      _ => break
    }
  }
  items
}

///|
/// A configured server as the catalog items describe it.
priv struct Server {
  name : String
  instructions : String?
  error : String?
  tools : Array[@catalog.Tool]
}

///|
/// The catalog of `items`: each server, in configuration order, followed by
/// its tools.
fn decode_catalog(items : Array[Json]) -> @catalog.Catalog raise SearchError {
  let servers : Array[Server] = []
  for item in items {
    match item {
      { "server": String(name), "tool": tool, .. } => {
        guard servers.last() is Some(server) && server.name == name else {
          raise SearchError(INVALID_CATALOG)
        }
        server.tools.push(decode_tool(tool))
      }
      { "server": String(name), .. } =>
        servers.push({
          name,
          instructions: optional_text(item, "instructions"),
          error: optional_text(item, "error"),
          tools: [],
        })
      _ => raise SearchError(INVALID_CATALOG)
    }
  }
  @catalog.Catalog(
    servers.map(server => {
      match server.error {
        // An unavailable server has no tools.
        Some(error) => @catalog.Source::unavailable(name=server.name, error~)
        None =>
          @catalog.Source(
            name=server.name,
            instructions?=server.instructions,
            tools=server.tools,
          )
      }
    }),
  )
}

///|
/// The string field `key` of `item`, `None` when absent.
fn optional_text(item : Json, key : String) -> String? raise SearchError {
  guard item is Object(fields) && fields.get(key) is Some(value) else {
    return None
  }
  guard value is String(text) else { raise SearchError(INVALID_CATALOG) }
  Some(text)
}

///|
fn decode_tool(tool : Json) -> @catalog.Tool raise SearchError {
  guard tool
    is {
      "name": String(name),
      "description": String(description),
      "input_schema": input_schema,
      ..
    } else {
    raise SearchError(INVALID_CATALOG)
  }
  let output_schema = match tool {
    { "output_schema": output_schema, .. } => Some(output_schema)
    _ => None
  }
  @catalog.Tool(name~, description~, input_schema~, output_schema?)
}
