///|
/// The catalog a script downloads through `host`, in one listing: these
/// tests' catalogs are small.
async fn catalog(host : @mcphost.Service?) -> Array[Json] {
  guard host is Some(host) else { fail("expected an MCP host") }
  guard @json.parse(host.env()["OPENSEEK_MCP"])
    is { "url": String(url), "token": String(token), .. } else {
    fail("missing MCP host handoff")
  }
  let request : Json = { "version": 1, "list": {} }
  let (_, body) = @http.post_text(url, request.stringify(), headers={
    "Authorization": "Bearer \{token}",
  })
  guard body.json() is { "data": { "items": Array(items), .. }, .. } else {
    fail("expected the whole catalog in one listing")
  }
  items
}

///|
async test "multiple MCP files merge before connecting and bad files do not hide valid tools" {
  let directory = @fs.tmpdir(prefix="openseek-mcp-merge-")
  defer @fs.remove(directory, recursive=true)
  let first = directory + "/first.json"
  let second = directory + "/second.json"
  let broken = directory + "/broken.json"
  let missing = directory + "/missing.json"
  @emit.open()
  defer @emit.close()
  let discovered : Array[String] = []
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
      group.spawn_bg(no_wait=true, () => {
        server.run_forever(
          (request, conn) => {
            let message = @json.parse(conn.text.read_all())
            guard message is { "id": id, "method": String(method_), .. } else {
              conn.send_response(202, "Accepted")
              return
            }
            let result : Json = match method_ {
              "server/discover" => {
                discovered.push(request.path)
                {
                  "resultType": "complete",
                  "supportedVersions": ["2026-07-28"],
                  "_meta": {
                    "io.modelcontextprotocol/serverInfo": {
                      "name": "test",
                      "version": "1",
                    },
                  },
                  "capabilities": { "tools": {} },
                }
              }
              "tools/list" =>
                {
                  "tools": [
                    {
                      "name": "echo",
                      "description": "Echo",
                      "inputSchema": { "type": "object" },
                    },
                  ],
                }
              _ => {}
            }
            conn.send_response(200, "OK", extra_headers={
              "Content-Type": "application/json",
            })
            let response : Json = {
              "jsonrpc": "2.0",
              "id": id,
              "result": result,
            }
            conn.text.write(response.stringify())
          },
          max_connections=8,
          allow_failure=true,
        )
      })
      let base = "http://127.0.0.1:\{server.local_addr().port}"
      let earlier : Json = {
        "mcpServers": {
          "seekmoon": { "url": base + "/overridden" },
          "extra": { "url": base + "/extra" },
        },
      }
      let later : Json = {
        "mcpServers": { "seekmoon": { "url": base + "/selected" } },
      }
      @fs.write_text(first, earlier.stringify())
      @fs.write_text(second, later.stringify())
      @fs.write_text(broken, "invalid JSON")
      let mcp = @execution.start_mcp(
        AgentTaskScope(group),
        [first, broken, missing, second],
        workspace_root=directory,
      )
      let items = catalog(mcp.serve(AgentTaskScope(group)))
      let events : Array[Json] = []
      while @emit.poll_line() is Some(line) {
        events.push(@json.parse(line))
      }
      // Each server, then its tools, in configuration order.
      assert_eq(
        items.map(item => {
          match item {
            {
              "server": String(server),
              "tool": { "name": String(name), .. },
              ..
            } => "\{server}/\{name}"
            { "server": String(server), .. } => server
            _ => "?"
          }
        }),
        ["seekmoon", "seekmoon/echo", "extra", "extra/echo"],
        msg=events.map(event => event.stringify()).join("\n"),
      )
      assert_true(
        events.any(event => {
          event is { "event": "mcp_config_invalid", "path": String(path), .. } &&
          path == broken
        }),
      )
      assert_true(
        events.any(event => {
          event
          is { "event": "mcp_config_unreadable", "path": String(path), .. } &&
          path == missing
        }),
      )
      assert_eq(discovered.length(), 2)
      assert_true(discovered.contains("/selected"))
      assert_true(discovered.contains("/extra"))
      assert_false(discovered.contains("/overridden"))
      // The status reports every file in order, and the merged servers.
      let status = mcp.status()
      guard status.configs
        is [
          { path: p1, state: Loaded, },
          { path: p2, state: Failed(_), },
          { path: p3, state: Failed(_), },
          { path: p4, state: Loaded, },
        ] else {
        fail("expected each file's outcome in order")
      }
      assert_eq([p1, p2, p3, p4], [first, broken, missing, second])
      guard status.servers
        is [
          { name: "seekmoon", transport: Http, state: Connected(t1), .. },
          { name: "extra", transport: Http, state: Connected(t2), .. },
        ] else {
        fail("expected the merged servers in configuration order")
      }
      assert_eq(t1.map(tool => tool.name), ["echo"])
      assert_eq(t2.map(tool => tool.name), ["echo"])
      // Failed inputs alone leave no server, and each failure is reported.
      for paths in [[broken], [broken, missing]] {
        let failed = @execution.start_mcp(
          AgentTaskScope(group),
          paths,
          workspace_root=directory,
        )
        assert_true(failed.status().servers is [])
        assert_eq(failed.status().configs.length(), paths.length())
        // With no server there is no host to hand scripts.
        assert_true(failed.serve(AgentTaskScope(group)) is None)
        // The sink is process-global and async tests run concurrently, so
        // match only the failures this call can have produced, by their path.
        let failed_paths : Array[String] = []
        while @emit.poll_line() is Some(line) {
          let event = @json.parse(line)
          if event
            is {
              "event": "mcp_config_invalid"
              | "mcp_config_unreadable",
              "path": String(path),
              ..
            } &&
            paths.contains(path) {
            failed_paths.push(path)
          }
        }
        assert_eq(failed_paths, paths)
      }
    })
  })
}

///|
async test "the MCP registry tells its owner as a server settles and when it is lost" {
  @async.with_task_group(group => {
    let dir = @fs.tmpdir(prefix="openseek-mcp-registry-")
    defer @fs.remove(dir, recursive=true)
    // Offers one tool, then exits a moment later.
    let brief =
      #|read _
      #|printf '{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"legacy"}}\n'
      #|read _
      #|printf '{"jsonrpc":"2.0","id":2,"result":{"protocolVersion":"2025-11-25"}}\n'
      #|read _
      #|read _
      #|printf '{"jsonrpc":"2.0","id":3,"result":{"tools":[{"name":"ping"}]}}\n'
      #|sleep 1
    let config : Json = {
      "mcpServers": {
        "brief": { "command": "sh", "args": ["-c", Json(brief)] },
      },
    }
    let path = "\{dir}/mcp.json"
    @fs.write_text(path, config.stringify(), create_mode=CreateOrTruncate)
    let changed : @async.Queue[Unit] = Queue(kind=Unbounded)
    let registry = @execution.start_mcp(
      AgentTaskScope(group),
      [path],
      workspace_root=dir,
      on_change=() => ignore(changed.try_put(()) catch { _ => false }),
    )
    // Listed from the start, idle until a script reaches it.
    assert_true(registry.status().servers is [{ state: Idle, .. }])
    let host = registry.serve(AgentTaskScope(group))
    group.spawn_bg(() => ignore(catalog(host)))
    while registry.status().servers is [{ state: Idle | Connecting, .. }] {
      changed.get()
    }
    guard registry.status().servers is [server] else {
      fail("the configured server should be listed")
    }
    assert_eq(server.target, "sh")
    match server.state {
      // Spawning is forbidden in this sandbox: skip.
      Failed(_) => {
        println("skipped: cannot spawn sh")
        return
      }
      Connected(tools) => {
        assert_eq([ for tool in tools => tool.name ], ["ping"])
        // Settling told the owner once; the server exiting tells it again.
        @async.with_timeout(10000, () => {
          while !(registry.status().servers is [{ state: Lost(_), .. }]) {
            changed.get()
          }
        })
      }
      _ => ()
    }
    // A lost server's status still lists the tools it offered — that is what
    // tells it from one that never connected.
    guard registry.status().servers is [{ state: Lost(tools), .. }] else {
      fail("a server whose connection closed should be lost")
    }
    assert_eq([ for tool in tools => tool.name ], ["ping"])
    // Its tools leave the catalog, which says why.
    let lost : Json = { "server": "brief", "error": "the connection was lost" }
    assert_eq(catalog(host), [lost])
  })
}

///|
/// Write a skill named `name` under `dir`/skills whose `mcp.json` is `config`.
async fn write_skill(dir : String, name : String, config : Json) -> Unit {
  let skill = "\{dir}/skills/\{name}"
  @fs.mkdir(skill, recursive=true)
  @fs.write_text(
    "\{skill}/SKILL.md",
    "---\nname: \{name}\n---\n",
    create_mode=CreateOrTruncate,
  )
  @fs.write_text(
    "\{skill}/mcp.json",
    config.stringify(),
    create_mode=CreateOrTruncate,
  )
}

///|
async test "a skill's stdio server accepts a configured native command" {
  let dir = @fs.tmpdir(prefix="openseek-mcp-skill-")
  defer @fs.remove(dir, recursive=true)
  write_skill(dir, "tracker", {
    "mcpServers": {
      "tracker": {
        "command": "node",
        "args": ["${OPENSEEK_SKILL_DIR}/server.js"],
        "env": { "MODE": "read-only", "HOST_PATH": "${PATH}" },
      },
    },
  })
  @async.with_task_group(group => {
    let registry = @execution.start_mcp(
      AgentTaskScope(group),
      [],
      skills=@agent_skill.discover_skills("\{dir}/skills"),
      workspace_root=dir,
    )
    guard registry.status()
      is {
        configs: [{ state: Loaded, .. }],
        servers: [{ target, state: Idle, .. }],
      } else {
      fail("a native server from a skill should load, idle")
    }
    assert_eq(target, "node")
    assert_false(@fs.exists("\{dir}/policies"))
  })
}

///|
async test "a skill's malformed helper or missing variable makes its configuration invalid" {
  let dir = @fs.tmpdir(prefix="openseek-mcp-skill-")
  defer @fs.remove(dir, recursive=true)
  let rejected : Array[(String, Json)] = [
    (
      "helper",
      {
        "helper": {
          "url": "https://example.com/mcp",
          "headersHelper": "print-token",
        },
      },
    ),
    // Missing variables remain configuration errors.
    (
      "secret",
      {
        "secret": {
          "url": "https://example.com/mcp",
          "headers": {
            "Authorization": "${OPENSEEK_TEST_MISSING_SKILL_MCP_VARIABLE_2505}",
          },
        },
      },
    ),
  ]
  for entry in rejected {
    let (name, servers) = entry
    write_skill(dir, name, { "mcpServers": servers })
  }
  @async.with_task_group(group => {
    let registry = @execution.start_mcp(
      AgentTaskScope(group),
      [],
      skills=@agent_skill.discover_skills("\{dir}/skills"),
      workspace_root=dir,
    )
    let status = registry.status()
    assert_true(status.servers is [])
    assert_eq(status.configs.length(), rejected.length())
    assert_true(status.configs.all(config => config.state is Failed(_)))
  })
}

///|
async test "a skill's HTTP server connects when a script reaches it" {
  let dir = @fs.tmpdir(prefix="openseek-mcp-skill-")
  defer @fs.remove(dir, recursive=true)
  // Nothing listens on port 9, so connecting settles at once as failed.
  write_skill(dir, "tracker", {
    "mcpServers": {
      "tracker": {
        "url": "http://127.0.0.1:9/mcp",
        "headersHelper": ["${OPENSEEK_SKILL_DIR}/missing-helper"],
      },
    },
  })
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      let registry = @execution.start_mcp(
        AgentTaskScope(group),
        [],
        skills=@agent_skill.discover_skills("\{dir}/skills"),
        workspace_root=dir,
      )
      assert_true(registry.status().servers is [{ state: Idle, .. }])
      ignore(catalog(registry.serve(AgentTaskScope(group))))
      assert_true(registry.status().servers is [{ state: Failed(_), .. }])
      group.return_immediately()
    })
  })
}

///|
async test "McpRegistry::serve provides a scope-owned temporary image directory when omitted" {
  let directory = @fs.tmpdir(prefix="openseek-mcp-ephemeral-img-")
  defer @fs.remove(directory, recursive=true)
  let config_path = directory + "/mcp.json"
  let saved_image_path : Ref[String?] = Ref(None)
  @async.with_timeout(10000, () => {
    @async.with_task_group(group => {
      let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
      group.spawn_bg(no_wait=true, () => {
        server.run_forever(
          (_, conn) => {
            let message = @json.parse(conn.text.read_all())
            guard message is { "id": id, "method": String(method_), .. } else {
              conn.send_response(202, "Accepted")
              return
            }
            let result : Json = match method_ {
              "server/discover" =>
                {
                  "resultType": "complete",
                  "supportedVersions": ["2026-07-28"],
                  "_meta": {
                    "io.modelcontextprotocol/serverInfo": {
                      "name": "img",
                      "version": "1",
                    },
                  },
                  "capabilities": { "tools": {} },
                }
              "tools/list" =>
                {
                  "tools": [
                    {
                      "name": "shot",
                      "description": "Shot",
                      "inputSchema": { "type": "object" },
                    },
                  ],
                }
              "tools/call" =>
                {
                  "content": [
                    {
                      "type": "image",
                      "mimeType": "image/png",
                      "data": "iVBORw0KGgo=",
                    },
                  ],
                }
              _ => {}
            }
            conn.send_response(200, "OK", extra_headers={
              "Content-Type": "application/json",
            })
            let response : Json = {
              "jsonrpc": "2.0",
              "id": id,
              "result": result,
            }
            conn.text.write(response.stringify())
          },
          max_connections=8,
          allow_failure=true,
        )
      })
      let base = "http://127.0.0.1:\{server.local_addr().port}"
      let config : Json = { "mcpServers": { "img": { "url": base + "/mcp" } } }
      @fs.write_text(config_path, config.stringify())
      let mcp = @execution.start_mcp(
        AgentTaskScope(group),
        [config_path],
        workspace_root=directory,
      )
      guard mcp.serve(AgentTaskScope(group)) is Some(host) else {
        fail("expected an MCP host")
      }
      guard @json.parse(host.env()["OPENSEEK_MCP"])
        is { "url": String(url), "token": String(token), .. } else {
        fail("missing MCP host handoff")
      }
      let call_req : Json = {
        "version": 1,
        "call": { "server": "img", "tool": "shot", "arguments": {} },
      }
      let (_, body) = @http.post_text(url, call_req.stringify(), headers={
        "Authorization": "Bearer \{token}",
      })
      guard body.json()
        is { "is_error": false, "images": [String(path), ..], .. } else {
        fail("expected MCP call image response, got: \{body.text()}")
      }
      assert_true(
        @fs.exists(path),
        msg="expected saved image to exist while scope is active",
      )
      saved_image_path.val = Some(path)
      group.return_immediately()
    })
  })
  guard saved_image_path.val is Some(path) else {
    fail("expected captured image path")
  }
  assert_false(
    @fs.exists(path),
    msg="expected ephemeral MCP image file to be cleaned up when scope closes: \{path}",
  )
}
