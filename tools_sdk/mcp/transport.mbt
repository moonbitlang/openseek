///|
/// A request to the MCP host, which hands its capability over in
/// `OPENSEEK_MCP`. Both are answered with the same result envelope.
priv enum Request {
  /// An MCP server's tool.
  Call(server~ : String, tool~ : String, arguments~ : Json)
  /// One reply's worth of catalog items from `cursor`, the start when absent,
  /// of the catalog snapshot a listing started from, a new one when absent.
  /// A new one is taken once `server` has settled, every server when absent.
  List(cursor~ : Int32?, snapshot~ : Int32?, server~ : String?)
}

///|
/// The decoded result envelope
/// `{"version":1,"content","is_error","data"?,"images"?}`. `images` are the
/// paths of files the MCP host saved a call's images in.
priv struct Reply {
  content : String
  is_error : Bool
  data : Json?
  images : Array[String]
}

///|
/// Reads the run-scoped `OPENSEEK_MCP` capability and sends one request.
/// Never retries. A missing or invalid capability fails before sending;
/// cancellation propagates to the caller.
async fn send(request : Request) -> Reply {
  let raw = @env.get_env_var("OPENSEEK_MCP")
  let handoff = raw.bind(text => {
    @transport.Handoff::try_from_json(@json.parse(text))
  })
  guard handoff is Some(handoff) else { raise TransportError::NoHost(Mcp) }
  post(encode(request), url=handoff.url, token=handoff.token)
}

///|
fn encode(request : Request) -> Json {
  match request {
    Call(server~, tool~, arguments~) =>
      {
        "version": 1,
        "call": { "server": server, "tool": tool, "arguments": arguments },
      }
    List(cursor~, snapshot~, server~) => {
      let list = Map([])
      if cursor is Some(cursor) {
        list["cursor"] = Json(cursor)
      }
      if snapshot is Some(snapshot) {
        list["snapshot"] = Json(snapshot)
      }
      if server is Some(server) {
        list["server"] = Json(server)
      }
      { "version": 1, "list": Json::object(list) }
    }
  }
}

///|
/// MCP calls never wait for approval, so every request has the deadline that
/// covers the host's 120-second tool deadline.
async fn post(
  request : Json,
  url~ : String,
  token~ : String,
  timeout_ms~ : Int32 = @transport.DefaultTimeoutMs,
) -> Reply {
  let result = @transport.post(request, url~, token~, timeout_ms~)
  @json.from_json(result)
}

///|
impl FromJson for Reply with fn from_json(result, path) {
  let envelope : @transport.Envelope = @json.from_json(result, path~)
  let images : Array[String] = match result {
    { "images": paths, .. } =>
      @json.from_json(paths, path=path.add_key("images"))
    _ => []
  }
  {
    content: envelope.content,
    is_error: envelope.is_error,
    data: envelope.data,
    images,
  }
}
