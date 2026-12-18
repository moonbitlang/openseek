///|
/// Loopback service reached only through the desktop-owned SSH -L forward.
/// The bootstrap channel reports the port; it never carries application RPC.
pub async fn serve_app_server(
  state : @api.ApiState,
  lifetime : &@io.BinaryReader,
  announce : &@io.BinaryWriter,
) -> Unit {
  run_app_server(
    state,
    lifetime,
    announce,
    startup_timeout_ms=1_200_000,
    heartbeat_ms=30_000,
  )
}

///|
async fn run_app_server(
  state : @api.ApiState,
  lifetime : &@io.BinaryReader,
  announce : &@io.BinaryWriter,
  startup_timeout_ms~ : Int32,
  heartbeat_ms~ : Int32,
) -> Unit {
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let instance = @uuid.mint()
  let mut owned = false
  @async.with_task_group(group => {
    state.start_services(group)
    let announcement = AppServerAnnouncement::{
      port: server.local_addr().port.to_int(),
      instance,
    }
    announce.write(@utf8.encode(@json.to_json(announcement).stringify() + "\n"))
    group.spawn_bg(() => {
      ignore(
        @async.with_timeout_opt(startup_timeout_ms, () => {
          lifetime.drop_all() |> ignore
        }),
      )
      if !owned {
        group.return_immediately()
      }
    })
    for ;; {
      let conn = server.accept()
      group.spawn_bg(allow_failure=true, () => {
        defer conn.close()
        let request = @async.with_timeout(10_000, () => conn.read_request())
        // A browser origin must never obtain the authenticated host catalog.
        guard request.meth is Get &&
          request.path == "/host" &&
          request.headers.get("origin") is None else {
          respond_status(conn, 403, "Forbidden")
          return
        }
        let ws = @websocket.from_http_server(request, conn)
        defer ws.close()
        let request = @async.with_timeout(10_000, () => {
          let message = ws.recv()
          guard message.kind is Text else {
            raise @host.HostError("Expected initialize")
          }
          let body = Buffer()
          let chunk = FixedArray::make(4096, b'\x00')
          for read = message.read_into(chunk.mut_view())
              read > 0
              read = message.read_into(chunk.mut_view()) {
            guard body.length() + read <= 65536 else {
              raise @host.HostError("Initialize too large")
            }
            body.write_bytesview(Bytes::from_array(chunk[:read]))
          }
          let request : AppServerInitializeRequest = @json.from_json(
            @json.parse(@utf8.decode(body.to_bytes())),
          )
          guard request.instance == instance else {
            raise @host.HostError("App-server identity or protocol changed")
          }
          request
        })
        // Only one successfully initialized connection owns this process.
        // Claim before replying: the client may close bootstrap stdin as soon
        // as it receives the response. Rejected peers must not end the owner.
        guard !owned else { return }
        owned = true
        try {
          let response = AppServerInitializeResponse::{
            id: request.id,
            instance,
          }
          @async.with_timeout(heartbeat_ms, () => {
            ws.send_text(@json.to_json(response).stringify())
          })
          WsClientActor(state).serve(ws, heartbeat_ms~)
        } catch {
          _ => ()
        }
        group.return_immediately()
      })
    }
  })
}

///|
async test "app-server startup expires when no WebSocket takes ownership" {
  let root = @fs.tmpdir(prefix="app-server-lifetime-")
  defer @fs.remove(root, recursive=true)
  let state = @api.ApiState(
    engine="unused-lifetime-test-engine",
    runtime_dir=Path(root),
  )
  // Keep stdin open so only the server's startup deadline can end the wait.
  let (lifetime, writer) = @io.memory_pipe()
  defer lifetime.close()
  defer writer.close()
  let (announcement, output) = @io.memory_pipe()
  defer announcement.close()
  defer output.close()
  @async.with_timeout(10_000, () => {
    @async.with_task_group(group => {
      let server = group.spawn(() => {
        run_app_server(
          state,
          lifetime,
          output,
          startup_timeout_ms=100,
          heartbeat_ms=5000,
        )
      })
      // The server starts its timer after writing the announcement.
      assert_true(@io.Utf8Reader(announcement).read_until("\n") is Some(_))
      server.wait()
    })
  })
}

///|
async test "app-server keeps an idle responsive WebSocket and reclaims a silent one" {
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
  @async.with_timeout(10_000, () => {
    @async.with_task_group(group => {
      let server = group.spawn(() => {
        run_app_server(
          state,
          lifetime,
          output,
          startup_timeout_ms=5000,
          heartbeat_ms=1000,
        )
      })
      guard @io.Utf8Reader(announcement).read_until("\n") is Some(line) &&
        @json.parse(line)
        is { "port": Number(port, ..), "instance": String(instance), .. } else {
        fail("missing app-server endpoint")
      }
      let ws = @websocket.connect("ws://127.0.0.1:\{port.to_int()}/host")
      defer ws.close()
      let initialize : Json = {
        "jsonrpc": "2.0",
        "id": 1,
        "method": "initialize",
        "params": { "protocol": 1, "instance": instance },
      }
      ws.send_text(initialize.stringify())
      assert_true(
        @json.parse(ws.recv().text.read_all()) is { "id": 1, "result": _, .. },
      )
      writer.close()
      // No business RPCs: recv alone answers native WebSocket Pings.
      let receiver : @async.Task[Unit] = group.spawn(() => {
        for ;; {
          ignore(ws.recv().read_all())
        }
      })
      // Stay responsive for longer than one ping period plus deadline.
      @async.sleep(2500)
      assert_true(server.try_wait() is None)
      receiver.cancel()
      // Keep TCP open but stop processing frames. Missing Pong must stop
      // the service, without an explicit WebSocket close or stdin change.
      server.wait()
    })
  })
}
