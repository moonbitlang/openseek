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
