// The engine's MCP host: a loopback service beside PTC through which scripts
// list the MCP catalog and call servers' tools, with the tools SDK's `mcp`
// package. PTC knows nothing of it; mbtx hands every sandboxed script both
// handoffs.

///|
/// Bounds per session and per request, as PTC sets its own.
const MaxConnections : Int32 = 16

///|
const AdmissionTimeoutMs : Int32 = 5000

///|
const SendTimeoutMs : Int32 = 5000

///|
/// A serialized reply above this is replaced by an explicit "executed but
/// oversized" error. Catalog listings pack their items below it.
const MaxReplyChars : Int32 = 65536

///|
/// Maximum serialized length of one catalog item (with separator comma),
/// leaving room for the `list_reply` envelope, summary, and cursor.
const MaxCatalogItemChars : Int32 = MaxReplyChars - 512

///|
/// Serialized UTF-8 byte cap for a single `describe` reply (1 MiB), large
/// enough to deliver real-world >16 KiB input schemas intact to scripts while
/// keeping loopback memory bounded.
const MaxDescribeReplyBytes : Int32 = 1_048_576

///|
/// Cap on server instructions or notices synthesized into catalog entries.
const MaxSyntheticNoteChars : Int32 = 4000

///|
/// Catalog snapshots kept for listings in progress. A listing takes a few
/// requests, so only the latest few catalogs are needed.
const MaxSnapshots : Int32 = 4

///|
/// The script closed its connection before its reply.
priv suberror ScriptGone

///|
/// One session-owned listener with one capability: the host does not know
/// which script is calling, so it records nothing per script.
struct Service {
  server : @socket.TcpServer
  token : String
  /// The configured servers, in configuration order, being connected.
  servers : Array[@mcptools.Server]
  ask_user : (async (@protocol.AskUserPayload) -> String)?
  mut question_inputs : Set[String]
  snapshots : Snapshots
  /// Where a result's images are saved, when there is anywhere.
  image_directory : String?
  mut stop : (async () -> Unit)?
}

///|
/// Serve the tools of `servers` on the session's task group until it ends.
/// A call goes to the server it names once that server has settled
/// (`Server::call`). A new listing waits for the server a scoped search
/// names, or for every server (`@mcptools.settle`), then lists the catalog
/// (`@mcptools.catalog_items`). Both waits are bounded, so a server that
/// never settles cannot outlast the SDK's request deadline. Images in call
/// results are saved under `image_directory`, created on first use; without
/// one they are dropped with a note.
pub async fn Service::start(
  group : @async.TaskGroup,
  servers : Array[@mcptools.Server],
  image_directory? : String,
  ask_user? : async (@protocol.AskUserPayload) -> String,
) -> Service {
  guard @env.rand(32) is Some(entropy) else {
    fail("MCP host: secure random capability unavailable")
  }
  let server = @socket.TcpServer(@loopback_http.callback_address())
  let service : Service = {
    server,
    token: @crypto.bytes_to_hex_string(entropy),
    servers,
    ask_user,
    question_inputs: Set([]),
    snapshots: { kept: [], next: 0, },
    image_directory,
    stop: None,
  }
  let worker = group.spawn(no_wait=true, () => {
    server.run_forever(max_connections=MaxConnections, allow_failure=true, socket => {
      let conn = @http.ServerConnection(socket)
      defer conn.close()
      let reader = @loopback_http.RequestReader(socket)
      // Bound the entire admission phase, as PTC does: nothing runs until
      // authentication and body framing have both succeeded.
      let admitted = @async.with_timeout(AdmissionTimeoutMs, () => {
        let headers = reader.head()
        guard !headers.contains("origin") &&
          headers.get("authorization") is Some([.. "Bearer ", .. token]) &&
          token == service.token else {
          return None
        }
        Some(reader.body(headers))
      }) catch {
        _ => {
          send_text(
            conn,
            error_result(
              "Invalid MCP host request: expected bounded HTTP and UTF-8 JSON within 5 seconds; nothing executed",
            ).stringify(),
          )
          return
        }
      }
      guard admitted is Some(input) else {
        @async.with_timeout(SendTimeoutMs, () => {
          conn.send_response(403, "Forbidden")
          conn.end_response()
        })
        return
      }
      // One request per connection: once its body is read the script sends
      // nothing more, so a read that returns means it closed the connection,
      // which it does when it is stopped. Cancel what it asked for then, as
      // stopping a script cancels its PTC calls; the MCP client tells the
      // server the request is cancelled.
      let reply = @async.any([
        () => service.answer(input),
        () => {
          let probe = FixedArray::make(1, b'\x00')
          ignore(socket.read_into(probe.mut_view())) catch {
            _ => ()
          }
          raise ScriptGone
        },
      ]) catch {
        ScriptGone => return
        error => raise error
      }
      send_text(conn, reply)
    })
  })
  service.stop = Some(() => {
    worker.cancel()
    @async.protect_from_cancel(() => worker.wait() catch { _ => () })
  })
  group.add_defer(() => service.close())
  service
}

///|
/// Submission IDs expected from successful ask_user calls in this turn.
pub fn Service::begin_turn(self : Service) -> Set[String] {
  self.question_inputs = Set([])
  self.question_inputs
}

///|
/// Stop serving and close the listener when the session's group ends. Calls
/// in flight are cancelled.
async fn Service::close(self : Service) -> Unit nocancel {
  @async.protect_from_cancel(() => {
    if self.stop is Some(stop) {
      self.stop = None
      stop()
    }
    self.server.close()
  })
}

///|
/// Guest environment for every script: the SDK's `mcp` package handoff.
pub fn Service::env(self : Service) -> Map[String, String] {
  {
    "OPENSEEK_MCP": (
      {
        "version": 1,
        "url": "http://\{self.server.local_addr()}/call",
        "token": self.token,
        "features": ["describe"],
      } : Json).stringify(),
  }
}

///|
/// The serialized JSON reply to one request body.
async fn Service::answer(self : Service, input : Json) -> String {
  match input {
    { "version": 1, "list": Object(fields), .. } => {
      let reply = self.list(fields) catch {
        InvalidList(message) => error_result(message)
        error => raise error
      }
      reply.stringify()
    }
    {
      "version": 1,
      "describe": { "server": String(server), "tool": String(tool), .. },
      ..
    } => self.describe(server, tool)
    {
      "version": 1,
      "call": {
        "server": String(server),
        "tool": String(tool),
        "arguments": arguments,
        ..
      },
      ..
    } => {
      let turn = self.question_inputs
      let output = if server == "seekmoon" &&
        tool == "ask_user" &&
        self.ask_user is Some(ask) {
        try {
          let payload : @protocol.AskUserPayload = @json.from_json(arguments)
          @mcptools.CallOutput(
            @protocol.question_receipt(ask(payload)).stringify(),
          )
        } catch {
          error => CallOutput(error.to_string(), is_error=true)
        }
      } else {
        guard self.servers.search_by(configured => {
            configured.config().name() == server
          })
          is Some(index) else {
          return deliverable(
            error_result(
              "no MCP server `\{brief_name(server, limit=128)}`; list them with `@mcp.search()`",
            ),
          )
        }
        self.servers[index].call(tool, arguments)
      }
      if server == "seekmoon" &&
        tool == "ask_user" &&
        !output.is_error &&
        (@json.parse(output.content) catch { _ => null })
        is { "status": "pending", "id": String(id), .. } {
        turn.insert(id + "-result")
      }
      deliverable(call_reply(output, image_directory?=self.image_directory))
    }
    _ =>
      error_result(
        "MCP host requires version=1 and a list, describe (server, tool), or call (server, tool, arguments)",
      ).stringify()
  }
}

///|
/// The serialized JSON reply to a `describe` request for `(server, tool)`.
/// Synthetic `seekmoon / ask_user` resolves immediately before waiting on any
/// configured device server. Configured servers return their uncapped
/// description and normalized object `input_schema` (up to
/// `MaxDescribeReplyBytes` UTF-8 bytes) plus bounded server instructions.
async fn Service::describe(
  self : Service,
  server : String,
  tool : String,
) -> String {
  if server == "seekmoon" && self.ask_user is Some(_) {
    if tool == "ask_user" {
      return deliverable_describe({
        "version": 1,
        "content": "seekmoon / ask_user",
        "is_error": false,
        "data": {
          "server": "seekmoon",
          "tool": {
            "name": "ask_user",
            "description": @protocol.AskUserDescription,
            "input_schema": @protocol.ask_user_schema(),
          },
        },
      })
    }
    if self.servers.search_by(configured => {
        configured.config().name() == "seekmoon"
      })
      is None {
      return deliverable(
        error_result(
          "MCP server `seekmoon` has no tool `\{brief_name(tool, limit=128)}`; find its tools with `@mcp.search(server=\"seekmoon\")`",
        ),
      )
    }
  }
  guard self.servers.search_by(configured => {
      configured.config().name() == server
    })
    is Some(index) else {
    let message = if self.servers.is_empty() && self.ask_user is None {
      "no MCP server `\{brief_name(server, limit=128)}`: none are configured"
    } else {
      let names : Array[String] = []
      let mut has_seekmoon = false
      for configured in self.servers {
        let name = configured.config().name()
        if name == "seekmoon" {
          has_seekmoon = true
        }
        names.push("`\{brief_name(name, limit=128)}`")
      }
      if self.ask_user is Some(_) && !has_seekmoon {
        names.push("`seekmoon`")
      }
      "no MCP server `\{brief_name(server, limit=128)}`; servers: \{brief_list(names, limit=2000)}"
    }
    return deliverable(error_result(message))
  }
  match self.servers[index].describe(tool) {
    Found(instructions~, name~, description~, input_schema~) => {
      let data : Map[String, Json] = {
        "server": Json(server),
        "tool": {
          "name": Json(name),
          "description": Json(description),
          "input_schema": input_schema,
        },
      }
      if instructions is Some(text) {
        data["instructions"] = Json(text)
      }
      deliverable_describe({
        "version": 1,
        "content": Json(
          "\{brief_name(server, limit=128)} / \{brief_name(name, limit=128)}",
        ),
        "is_error": false,
        "data": Json::object(data),
      })
    }
    Unavailable(message) => deliverable(error_result(message))
  }
}

///|
/// A `list` request the host cannot answer, with the reason.
priv suberror InvalidList {
  InvalidList(String)
}

///|
/// The reply to a `list` request with these fields: a page of the snapshot
/// it names, or of a new one when it names none, taken once the server it
/// names (every server when it names none) has settled.
async fn Service::list(self : Service, fields : Map[String, Json]) -> Json {
  let cursor = index(fields, "cursor").unwrap_or(0)
  let snapshot = if index(fields, "snapshot") is Some(id) {
    guard self.snapshots.find(id) is Some(snapshot) else {
      raise InvalidList(
        "MCP host no longer keeps catalog snapshot \{id}; list the catalog again",
      )
    }
    snapshot
  } else {
    let server = match fields.get("server") {
      None | Some(Null) => None
      Some(String(server)) => Some(server)
      _ => raise InvalidList("MCP host list requires a string server")
    }
    @mcptools.settle(self.servers, server?)
    let items = @mcptools.catalog_items(self.servers)
    let items = if self.ask_user is Some(_) {
      inject_ask_user(items)
    } else {
      items
    }
    self.snapshots.take(drop_oversized_items(items))
  }
  list_reply(snapshot, cursor)
}

///|
/// The optional non-negative integer field `key` of a `list` request.
fn index(fields : Map[String, Json], key : String) -> Int32? raise InvalidList {
  match fields.get(key) {
    None | Some(Null) => None
    Some(Number(number, ..)) if number >= 0.0 && number == number.floor() =>
      Some(number.to_int())
    _ =>
      raise InvalidList("MCP host list requires a non-negative integer \{key}")
  }
}

///|
/// The catalogs recent listings started from, oldest first: every page of a
/// listing comes from the one it started from, so a catalog that changes
/// meanwhile cannot shift its pages.
priv struct Snapshots {
  kept : Array[Snapshot]
  mut next : Int32
}

///|
/// The kept snapshot with this id, if it is still kept.
fn Snapshots::find(self : Snapshots, id : Int32) -> Snapshot? {
  self.kept.iter().find_first(snapshot => snapshot.id == id)
}

///|
/// `items` as a snapshot a new listing can page through: the latest one when
/// the catalog has not changed since, otherwise a new one, which pushes out
/// the oldest once more than `MaxSnapshots` are kept.
fn Snapshots::take(self : Snapshots, items : Array[Json]) -> Snapshot {
  if self.kept.last() is Some(latest) && latest.items == items {
    return latest
  }
  let snapshot = { id: self.next, items, }
  self.next += 1
  self.kept.push(snapshot)
  if self.kept.length() > MaxSnapshots {
    ignore(self.kept.remove(0))
  }
  snapshot
}

///|
/// The catalog's items at one moment, under the id a listing names it by.
priv struct Snapshot {
  id : Int32
  items : Array[Json]
}

///|
/// The snapshot's items from `cursor`: as many whole items as fit one reply
/// (always at least one), the snapshot's id, and the cursor of the rest while
/// any remain.
fn list_reply(snapshot : Snapshot, cursor : Int32) -> Json raise InvalidList {
  let items = snapshot.items
  guard cursor < items.length() || (cursor == 0 && items.is_empty()) else {
    raise InvalidList(
      "MCP host list cursor \{cursor} is past the catalog's \{items.length()} items",
    )
  }
  // Room kept for the envelope, the summary, and the next cursor.
  let budget = MaxCatalogItemChars
  let listed : Array[Json] = []
  let mut used = 0
  for item in items[cursor:] {
    let size = item.stringify().length() + 1
    if used + size > budget {
      if listed.is_empty() {
        raise InvalidList(
          "MCP catalog item at index \{cursor} exceeds the host reply limit",
        )
      }
      break
    }
    listed.push(item)
    used += size
  }
  let next = cursor + listed.length()
  let data : Map[String, Json] = {
    "items": Json::array(listed),
    "snapshot": Json(snapshot.id),
  }
  if next < items.length() {
    data["next_cursor"] = Json(next)
  }
  let summary = if items.is_empty() {
    "The MCP catalog is empty"
  } else {
    "MCP catalog items \{cursor + 1}–\{next} of \{items.length()}"
  }
  { "version": 1, "content": summary, "is_error": false, "data": data }
}

///|
/// A tool's result as a script receives it. A reply is JSON, so images
/// cannot travel in it: each is saved to a file, its path is named in the
/// text and listed in `images`, and the script shows it to the model with
/// `image`. Images are saved under `image_directory`.
async fn call_reply(
  output : @mcptools.CallOutput,
  image_directory? : String,
) -> Json {
  let notes : Array[String] = []
  let paths : Array[Json] = []
  for image in output.images {
    match save_image(image, image_directory?) {
      Ok(path) => {
        notes.push(
          "[image \{image.media_type} saved to \{path}; show it to the model with image]",
        )
        paths.push(Json(path))
      }
      Err(reason) =>
        notes.push("[image \{image.media_type} not saved: \{reason}]")
    }
  }
  let content = if notes.is_empty() {
    output.content
  } else if output.content.is_empty() {
    notes.join("\n")
  } else {
    "\{output.content}\n\{notes.join("\n")}"
  }
  let fields : Map[String, Json] = {
    "version": 1,
    "content": Json(content),
    "is_error": Json(output.is_error),
  }
  if output.data is Some(data) {
    fields["data"] = data
  }
  if !paths.is_empty() {
    fields["images"] = Json::array(paths)
  }
  Json::object(fields)
}

///|
/// Save `image` in a file of its own under `image_directory`, readable only
/// by the user, or say why it was not. The call has already run, so a
/// failure here only loses the image.
async fn save_image(
  image : @protocol.Image,
  image_directory? : String,
) -> Result[String, String] {
  guard image_directory is Some(directory) else {
    return Err("this session has no directory to save images in")
  }
  guard @env.rand(16) is Some(entropy) else {
    return Err("secure random file name unavailable")
  }
  let extension = match image.media_type {
    "image/png" => ".png"
    "image/jpeg" => ".jpg"
    "image/gif" => ".gif"
    "image/webp" => ".webp"
    _ => ""
  }
  let path = "\{directory}/mcp-image-\{@crypto.bytes_to_hex_string(entropy)}\{extension}"
  try {
    @fs.mkdir(directory, permission=0o700, recursive=true, allow_existing=true)
    @fs.write_binary(path, image.bytes, create_mode=CreateNew, permission=0o600)
  } catch {
    error => Err("\{error}")
  } noraise {
    _ => Ok(path)
  }
}

///|
/// Omit any catalog item that cannot fit a single host reply frame so one
/// misbehaving server advertising an oversized identifier cannot break catalog
/// downloads for healthy servers. If a server header item itself is oversized,
/// its tools are skipped together with it.
fn drop_oversized_items(items : Array[Json]) -> Array[Json] {
  let kept : Array[Json] = []
  let mut skipped_server : String? = None
  for item in items {
    let fits = item.stringify().length() + 1 <= MaxCatalogItemChars
    match item {
      { "server": String(name), "tool": _, .. } =>
        if skipped_server != Some(name) && fits {
          kept.push(item)
        }
      { "server": String(name), .. } =>
        if fits {
          skipped_server = None
          kept.push(item)
        } else {
          skipped_server = Some(name)
        }
      _ => if fits { kept.push(item) }
    }
  }
  kept
}

///|
/// Insert the local synthetic `seekmoon / ask_user` tool inside the `seekmoon`
/// server group (or append a new `seekmoon` group when none is configured),
/// deduplicating any device-supplied `ask_user`. When a configured `seekmoon`
/// device server has an `error`, convert it into an available group carrying
/// the device error in `instructions` so `ask_user` remains discoverable.
fn inject_ask_user(items : Array[Json]) -> Array[Json] {
  let ask_tool : Json = {
    "server": "seekmoon",
    "tool": {
      "name": "ask_user",
      "description": @protocol.AskUserDescription,
      "input_schema": @protocol.ask_user_schema(),
    },
  }
  let out : Array[Json] = []
  let mut in_seekmoon = false
  let mut inserted = false
  for item in items {
    match item {
      { "server": "seekmoon", "tool": { "name": "ask_user", .. }, .. } => ()
      { "server": "seekmoon", "tool": _, .. } => out.push(item)
      { "server": "seekmoon", .. } => {
        in_seekmoon = true
        match item {
          { "error": String(err), .. } => {
            let note = brief_name(
              "Other `seekmoon` device tools are currently unavailable (\{err}); `ask_user` is available.",
              limit=MaxSyntheticNoteChars,
            )
            out.push({ "server": "seekmoon", "instructions": Json(note) })
          }
          _ => out.push(item)
        }
      }
      _ => {
        if in_seekmoon && !inserted {
          out.push(ask_tool)
          inserted = true
          in_seekmoon = false
        }
        out.push(item)
      }
    }
  }
  if in_seekmoon && !inserted {
    out.push(ask_tool)
  } else if !inserted {
    out.push({ "server": "seekmoon" })
    out.push(ask_tool)
  }
  out
}

///|
/// `reply` as a script receives it: an explicit error in its place when it is
/// over `MaxReplyChars` once serialized. The call has already run, so the
/// error says not to run it again for its output.
fn deliverable(reply : Json) -> String {
  let serialized = reply.stringify()
  if serialized.length() > MaxReplyChars {
    error_result(
      "MCP tool executed, but its result exceeded the 64K character limit. Do not retry a mutation merely to retrieve output.",
    ).stringify()
  } else {
    serialized
  }
}

///|
/// Serialized `describe` reply bounded in UTF-8 bytes (`MaxDescribeReplyBytes`),
/// returning an explicit error when exceeded without double-serializing.
fn deliverable_describe(reply : Json) -> String {
  let serialized = reply.stringify()
  if @utf8.encode(serialized).length() <= MaxDescribeReplyBytes {
    serialized
  } else {
    error_result("MCP tool schema exceeded the 1 MiB describe limit.").stringify()
  }
}

///|
/// Join `items` with `", "` up to `limit` characters, noting how many remain.
fn brief_list(items : Array[String], limit~ : Int32) -> String {
  let out = StringBuilder()
  let mut shown = 0
  let mut used = 0
  for item in items {
    let sep = if shown == 0 { "" } else { ", " }
    let added = sep.length() + item.length()
    if shown > 0 && used + added > limit {
      let remaining = items.length() - shown
      out.write_string(", … (+\{remaining} more)")
      return out.to_string()
    }
    out.write_string(sep)
    out.write_string(item)
    used += added
    shown += 1
  }
  out.to_string()
}

///|
fn brief_name(text : String, limit~ : Int32) -> String {
  let sanitized = StringBuilder()
  for ch in text {
    match ch {
      '\n' | '\r' | '\t' => sanitized.write_char(' ')
      '\u{00}'..<='\u{1F}' | '\u{7F}' => ()
      _ => sanitized.write_char(ch)
    }
  }
  let one = sanitized.to_string().trim()
  if one.length() <= limit {
    "\{one}"
  } else {
    "\{String::from_iter(one.iter().take(limit))}…"
  }
}

///|
fn error_result(message : String) -> Json {
  { "version": 1, "content": message, "is_error": true }
}

///|
async fn send_text(conn : @http.ServerConnection, body : String) -> Unit {
  @async.with_timeout(SendTimeoutMs, () => {
    conn.send_response(200, "OK", extra_headers={
      "Content-Type": "application/json",
    })
    conn.text.write(body)
    conn.end_response()
  })
}
