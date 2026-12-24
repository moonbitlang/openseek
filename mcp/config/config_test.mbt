///|
test "decode parses a stdio server with args and env" {
  let servers = @config.decode({
    "mcpServers": {
      "fs": {
        "command": "npx",
        "args": ["-y", "server-filesystem", "/tmp"],
        "env": { "TOKEN": "secret" },
      },
    },
  })
  assert_eq(servers.length(), 1)
  guard servers[0] is Stdio(name~, command~, args~, env~, ..) else {
    fail("expected a stdio server")
  }
  assert_eq(name, "fs")
  assert_eq(command, "npx")
  assert_eq(args, ["-y", "server-filesystem", "/tmp"])
  assert_eq(env.get("TOKEN"), Some("secret"))
}

///|
test "decode defaults missing args and env" {
  let servers = @config.decode({ "mcpServers": { "x": { "command": "run" } } })
  guard servers[0] is Stdio(args~, env~, ..) else {
    fail("expected a stdio server")
  }
  assert_eq(args.length(), 0)
  assert_eq(env.length(), 0)
}

///|
test "decode accepts an empty mcpServers object" {
  assert_eq(@config.decode({ "mcpServers": Json::empty_object() }).length(), 0)
}

///|
test "decode parses an http server with headers" {
  let servers = @config.decode({
    "mcpServers": {
      "remote": {
        "url": "https://example.com/mcp",
        "headers": { "Authorization": "Bearer tok" },
      },
    },
  })
  guard servers[0] is Http(name~, url~, headers~, ..) else {
    fail("expected an http server")
  }
  assert_eq(name, "remote")
  assert_eq(url, "https://example.com/mcp")
  assert_eq(headers.get("Authorization"), Some("Bearer tok"))
  assert_eq(servers[0].name(), "remote")
}

///|
test "decode defaults missing http headers" {
  let servers = @config.decode({
    "mcpServers": { "r": { "url": "http://127.0.0.1:9/mcp" } },
  })
  guard servers[0] is Http(headers~, ..) else {
    fail("expected an http server")
  }
  assert_eq(headers.length(), 0)
}

///|
test "configuration resolves environment references once" {
  let env = {
    "HOST": "127.0.0.1",
    "PORT": "3210",
    "TOKEN": "secret-${OTHER}",
    "COMMAND": "/opt/server",
    "ARG": "--fast",
  }
  let servers = @config.decode(
    {
      "mcpServers": {
        "host": {
          "url": "http://${HOST}:${PORT}/mcp",
          "headersHelper": ["${COMMAND}", "${ARG}", "${TOKEN}"],
          "headers": {
            "Authorization": "Bearer ${TOKEN}",
            "X-Literal": "原样 $TOKEN",
          },
        },
        "local": {
          "command": "${COMMAND}",
          "args": ["${ARG}"],
          "env": { "TOKEN": "${TOKEN}" },
        },
      },
    },
    env~,
  )
  guard servers[0] is Http(url~, headers~, headers_helper~, ..) else {
    fail("expected HTTP")
  }
  assert_true(
    headers_helper
    is Some(
      { command: "/opt/server", arguments: ["--fast", "secret-${OTHER}"], },
    ),
  )
  assert_eq(url, "http://127.0.0.1:3210/mcp")
  assert_eq(headers.get("Authorization"), Some("Bearer secret-${OTHER}"))
  assert_eq(headers.get("X-Literal"), Some("原样 $TOKEN"))
  guard servers[1] is Stdio(command~, args~, env~, ..) else {
    fail("expected stdio")
  }
  assert_eq(command, "/opt/server")
  assert_eq(args, ["--fast"])
  assert_eq(env.get("TOKEN"), Some("secret-${OTHER}"))
}

///|
test "environment references reject missing or malformed values" {
  for value in ["${MISSING}", "${}", "${UNCLOSED"] {
    for
      entry in [
        ({ "url": Json(value) } : Json),
        (
          {
            "url": "http://localhost/mcp",
            "headers": { "Authorization": Json(value) },
          } : Json),
        { "command": Json(value) },
        { "command": "server", "args": [Json(value)] },
        { "command": "server", "env": { "TOKEN": Json(value) } },
      ] {
      try @config.decode({ "mcpServers": { "host": entry } }) |> ignore catch {
        @config.Invalid(_) => ()
        error => raise error
      } noraise {
        _ => fail("an invalid environment reference was accepted")
      }
    }
  }
}

///|
test "later configurations replace whole servers before connection" {
  let first = @config.decode({
    "mcpServers": {
      "seekmoon": { "command": "must-not-start", "args": ["old"] },
    },
  })
  let second = @config.decode({
    "mcpServers": {
      "seekmoon": {
        "url": "http://localhost/mcp",
        "headers": { "X-SeekMoon-Tool-Groups": "browser" },
      },
      "extra": { "command": "extra" },
    },
  })
  let merged = @config.merge([first, [], second])
  assert_eq(merged.length(), 2)
  assert_true(
    merged[0] is Http(name="seekmoon", url="http://localhost/mcp", headers~, ..) &&
    headers.get("X-SeekMoon-Tool-Groups") == Some("browser"),
  )
  assert_true(merged[1] is Stdio(name="extra", ..))
  assert_eq(@config.merge([first, first]), first)
  assert_eq(@config.merge([]), [])
}

///|
test "a server's target identifies it without its secrets" {
  let stdio : @config.McpServer = Stdio(
    name="local",
    command="npx",
    args=["--token", "secret"],
    env={ "API_KEY": "secret" },
    catalog_cache=Workspace,
  )
  assert_eq(stdio.target(), "npx")
  fn http(url : String) -> String {
    @config.McpServer::Http(
      name="remote",
      url~,
      headers={},
      headers_helper=None,
      oauth=None,
      catalog_cache=Shared,
    ).target()
  }

  assert_eq(
    http("https://user:secret@example.com/mcp?token=abc#frag"),
    "https://example.com/mcp",
  )
  assert_eq(http("https://example.com/mcp"), "https://example.com/mcp")
  // An `@` in the path is not userinfo.
  assert_eq(http("https://example.com/a@b"), "https://example.com/a@b")
}

///|
/// Assert that `decode` rejects this configuration. Every test below differs
/// only in its fixture; the chain that turns the raise into a comparable
/// string — and the `_ => "other"` arm that keeps an unexpected error from
/// reading as a pass — was copied into each of them.
fn assert_invalid(json : Json) -> Unit raise {
  let outcome = try {
    @config.decode(json) |> ignore
    "no error"
  } catch {
    @config.Invalid(_) => "invalid"
    _ => "other"
  }
  assert_eq(outcome, "invalid")
}

///|
test "decode raises without an mcpServers object" {
  assert_invalid(Json::empty_object())
}

///|
test "decode raises for a server missing a command" {
  assert_invalid({ "mcpServers": { "x": { "args": ["a"] } } })
}

///|
test "decode raises for a non-string arg" {
  assert_invalid({ "mcpServers": { "x": { "command": "run", "args": [1] } } })
}

///|
test "decode raises for a present but mistyped args" {
  assert_invalid({
    "mcpServers": { "x": { "command": "run", "args": "--flag" } },
  })
}

///|
test "decode raises for a present but mistyped env" {
  assert_invalid({ "mcpServers": { "x": { "command": "run", "env": [] } } })
}

///|
test "decode rejects a server with both command and url" {
  assert_invalid({
    "mcpServers": { "x": { "command": "run", "url": "http://h/mcp" } },
  })
}

///|
test "decode rejects mistyped http fields" {
  assert_invalid({ "mcpServers": { "x": { "url": 7 } } })
  assert_invalid({
    "mcpServers": { "x": { "url": "http://h/mcp", "headers": [] } },
  })
}

///|
test "args preserve repeated values and reject errors before env validation" {
  let servers = @config.decode({
    "mcpServers": { "x": { "command": "run", "args": ["a", "b", "a"] } },
  })
  guard servers[0] is Stdio(args~, ..) else { fail("expected stdio") }
  assert_eq(args, ["a", "b", "a"])
  try
    @config.decode({
      "mcpServers": {
        "x": { "command": "run", "args": ["ok", 1, false], "env": [] },
      },
    })
    |> ignore
  catch {
    @config.Invalid(message) =>
      assert_eq(message, "server `x`: every `args` entry must be a string")
    error => raise error
  } noraise {
    _ => fail("expected invalid args")
  }
}

///|
test "decode sets catalogCache defaults and honors explicit overrides" {
  let servers = @config.decode({
    "mcpServers": {
      "stdio_default": { "command": "run" },
      "stdio_shared": { "command": "run", "catalogCache": "shared" },
      "http_default": { "url": "https://example.com/mcp" },
      "http_off": { "url": "https://example.com/mcp", "catalogCache": "off" },
      "helper_default": {
        "url": "https://example.com/mcp",
        "headersHelper": ["helper"],
      },
      "helper_shared": {
        "url": "https://example.com/mcp",
        "headersHelper": ["helper"],
        "catalogCache": "shared",
      },
      "helper_workspace": {
        "url": "https://example.com/mcp",
        "headersHelper": ["helper"],
        "catalogCache": "workspace",
      },
      "oauth_default": {
        "url": "https://example.com/mcp",
        "oauth": {
          "grantType": "authorization_code",
          "issuer": "https://auth.example.com",
        },
      },
    },
  })
  assert_eq(servers[0].catalog_cache(), Workspace)
  assert_eq(servers[1].catalog_cache(), Shared)
  assert_eq(servers[2].catalog_cache(), Shared)
  assert_eq(servers[3].catalog_cache(), Off)
  assert_eq(servers[4].catalog_cache(), Off)
  assert_eq(servers[5].catalog_cache(), Shared)
  assert_eq(servers[6].catalog_cache(), Workspace)
  assert_eq(servers[7].catalog_cache(), Shared)
}

///|
test "decode rejects invalid catalogCache values" {
  for value in [Json(true), Json(1), Json("global"), Json::empty_object()] {
    assert_invalid({
      "mcpServers": { "x": { "command": "run", "catalogCache": value } },
    })
    assert_invalid({
      "mcpServers": {
        "x": { "url": "https://example.com/mcp", "catalogCache": value },
      },
    })
  }
}
