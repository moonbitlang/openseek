///|
async fn lifetime_request(
  ws : @websocket.Conn,
  method_ : String,
  params : Json,
) -> Json {
  ws.send_text(
    ({ "jsonrpc": "2.0", "id": 1, "method": method_, "params": params } : Json).stringify(),
  )
  for ;; {
    let message = ws.recv()
    let reply = @json.parse(message.text.read_all())
    if reply is { "id": 1, "result": result, .. } {
      return result
    }
  }
}

///|
async fn with_lifetime_server(
  body : async (@async.Task[Unit], @io.MemoryPipeWrite, String, String) -> Unit,
) -> Unit {
  let root = @fs.tmpdir(prefix="app-server-lifetime-")
  defer @fs.remove(root, recursive=true)
  let state = @api.ApiState(
    engine="unused-lifetime-test-engine",
    runtime_dir=Path(root),
  )
  let (lifetime, writer) = @io.memory_pipe()
  defer lifetime.close()
  defer writer.close()
  let (announcement, output) = @io.memory_pipe()
  defer announcement.close()
  defer output.close()
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      let server = group.spawn(() => {
        @remote.serve_app_server(state, lifetime, output)
      })
      guard @io.Utf8Reader(announcement).read_until("\n") is Some(line) &&
        @json.parse(line)
        is { "port": Number(port, ..), "instance": String(instance), .. } else {
        fail("missing app-server endpoint")
      }
      body(server, writer, "ws://127.0.0.1:\{port.to_int()}/host", instance)
    })
  })
}

///|
async test "app-server startup ends on stdin EOF even after a rejected handshake" {
  with_lifetime_server((server, writer, url, _) => {
    let ws = @websocket.connect(url)
    defer ws.close()
    let rejected = try {
      ignore(
        lifetime_request(ws, "initialize", {
          "protocol": 1,
          "instance": "wrong",
        }),
      )
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
    assert_true(server.try_wait() is None)
    writer.close()
    server.wait()
  })
}

///|
async test "initialized WebSocket owns the server across stdin EOF and rejects a second owner" {
  with_lifetime_server((server, writer, url, instance) => {
    let ws = @websocket.connect(url)
    defer ws.close()
    let initialize : Json = { "protocol": 1, "instance": instance }
    assert_eq(lifetime_request(ws, "initialize", initialize), initialize)
    writer.close()
    assert_true(
      lifetime_request(ws, "fs.browse", {}) is { "entries": Array(_), .. },
    )
    let other = @websocket.connect(url)
    defer other.close()
    let rejected = try {
      ignore(lifetime_request(other, "initialize", initialize))
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
    assert_true(
      lifetime_request(ws, "fs.browse", {}) is { "entries": Array(_), .. },
    )
    ws.close()
    server.wait()
  })
}
