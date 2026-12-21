///|
/// Async tests in this package run concurrently, and every one of them sets
/// the process-wide `OPENSEEK_MCP`; each holds this lock while it does.
let environment : @async.Mutex = @async.Mutex()

///|
let next_token : Ref[Int32] = Ref(0)

///|
/// Runs `body` with `OPENSEEK_MCP` pointing at a fresh loopback host that
/// answers each request with `reply(input)` as `(status, envelope)`, and
/// returns the request bodies the host received. Each invocation mints a
/// distinct token so the SDK's per-handoff catalog cache starts empty.
async fn with_host(
  reply : (Json) -> (Int32, Json),
  body : async () -> Unit,
  features~ : Array[String] = ["describe"],
) -> Array[Json] {
  environment.acquire()
  defer environment.release()
  let previous = @env.get_env_var("OPENSEEK_MCP")
  defer (match previous {
    Some(value) => @env.set_env_var("OPENSEEK_MCP", value)
    None => @env.unset_env_var("OPENSEEK_MCP")
  })
  next_token.val += 1
  let token = "mcp-test-\{next_token.val}"
  let received : Array[Json] = []
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
      defer server.close()
      let worker = group.spawn(no_wait=true, () => {
        server.run_forever((req, conn) => {
          defer conn.close()
          assert_true(req.meth is Post)
          assert_eq(req.headers.get("Content-Type"), Some("application/json"))
          assert_eq(req.path, "/call")
          assert_eq(req.headers.get("Authorization"), Some("Bearer \{token}"))
          let input = @json.parse(conn.text.read_all())
          received.push(input)
          let (status, envelope) = reply(input)
          conn.send_response(status, if status == 200 { "OK" } else { "Error" })
          conn.text.write_json(envelope)
          conn.end_response()
        })
      })
      defer {
        worker.cancel()
        @async.protect_from_cancel(() => worker.wait() catch { _ => () })
      }
      let handoff : Map[String, Json] = {
        "version": 1,
        "url": Json("http://127.0.0.1:\{server.local_addr().port}/call"),
        "token": Json(token),
      }
      if !features.is_empty() {
        handoff["features"] = Json(features.map(f => Json(f)))
      }
      @env.set_env_var("OPENSEEK_MCP", Json::object(handoff).stringify())
      body()
    })
  })
  received
}

///|
fn ok(content : String, data? : Json) -> (Int32, Json) {
  let envelope : Map[String, Json] = Map([
    ("version", 1),
    ("content", Json(content)),
    ("is_error", false),
  ])
  if data is Some(data) {
    envelope["data"] = data
  }
  (200, Json::object(envelope))
}

///|
fn refused(content : String) -> (Int32, Json) {
  (200, { "version": 1, "content": content, "is_error": true })
}

///|
async test "MCP calls send the server, tool, and arguments unchanged" {
  let arguments : Json = {
    "repo": "moonbitlang/openseek",
    "labels": ["bug", "mcp"],
    "nested": { "page": 2, "done": false, "cursor": null },
  }
  let results = []
  let received = with_host(input => ok("issue list", data=input), () => {
    results.push(@mcp.call("github", "search_issues", arguments))
    results.push(@mcp.call("files", "remove", {}))
  })
  let expected : Array[Json] = [
    {
      "version": 1,
      "call": {
        "server": "github",
        "tool": "search_issues",
        "arguments": arguments,
      },
    },
    {
      "version": 1,
      "call": { "server": "files", "tool": "remove", "arguments": {} },
    },
  ]
  // Exact equality catches rewritten arguments or SDK-injected fields.
  assert_eq(received, expected)
  for i, result in results {
    assert_eq(result.content, "issue list")
    assert_false(result.is_error)
    assert_eq(result.data, Some(expected[i]))
    assert_eq(result.images, [])
  }
}

///|
async test "MCP calls return the files the host saved images in" {
  let mut result = None
  ignore(
    with_host(
      _ => {
        (
          200,
          {
            "version": 1,
            "content": "took it",
            "is_error": false,
            "images": ["/scratch/mcp-images/a.png"],
          },
        )
      },
      () => result = Some(@mcp.call("browser", "screenshot", {})),
    ),
  )
  guard result is Some(result) else { fail("no result") }
  assert_eq(result.images, ["/scratch/mcp-images/a.png"])
}

///|
async test "MCP tool failures are results, transport failures raise" {
  let mut result = None
  ignore(
    with_host(_ => refused("rate limited"), () => {
      result = Some(@mcp.call("github", "search_issues", {}))
    }),
  )
  guard result is Some(result) else { fail("no result") }
  assert_true(result.is_error)
  assert_eq(result.content, "rate limited")
  assert_true(result.data is None)
  let mut failed = false
  let received = with_host(_ => (503, "Unavailable"), () => {
    failed = try {
      ignore(@mcp.call("github", "create_issue", { "title": "t" }))
      false
    } catch {
      @mcp.TransportError(_) => true
      error => raise error
    }
  })
  assert_true(failed)
  // Never retried: a lost response does not prove the call did not run.
  assert_eq(received.length(), 1)
}

///|
/// A host whose catalog is `pages`, one `list` reply each, as snapshot 7.
/// Cursors count items, as the host's do.
fn catalog_host(pages : Array[Array[Json]]) -> (Json) -> (Int32, Json) {
  fn(input) {
    let cursor = match input {
      { "list": { "cursor": Number(cursor, ..), .. }, .. } => cursor.to_int()
      { "list": _, .. } => 0
      _ => return refused("not a list request")
    }
    let mut start = 0
    for index, page in pages {
      if start == cursor {
        let data : Map[String, Json] = {
          "items": Json::array(page),
          "snapshot": 7,
        }
        if index + 1 < pages.length() {
          data["next_cursor"] = Json(start + page.length())
        }
        return ok("MCP catalog items", data=Json::object(data))
      }
      start += page.length()
    }
    refused("MCP host list cursor \{cursor} is past the catalog")
  }
}

///|
fn server_item(name : String, instructions? : String, error? : String) -> Json {
  let fields : Map[String, Json] = { "server": Json(name) }
  if instructions is Some(text) {
    fields["instructions"] = Json(text)
  }
  if error is Some(text) {
    fields["error"] = Json(text)
  }
  Json::object(fields)
}

///|
fn tool_item(server : String, name : String, output_schema? : Json) -> Json {
  let tool : Map[String, Json] = {
    "name": Json(name),
    "description": Json("Does \{name}."),
    "input_schema": {
      "type": "object",
      "properties": { "q": { "type": "string" } },
      "required": ["q"],
    },
  }
  if output_schema is Some(schema) {
    tool["output_schema"] = schema
  }
  { "server": Json(server), "tool": Json::object(tool) }
}

///|
/// A catalog over three replies: `github` with instructions and two tools,
/// `calendar` with one, and an unavailable `billing`.
let paged : Array[Array[Json]] = [
  [
    server_item("github", instructions="Prefer search_issues."),
    tool_item("github", "search_issues", output_schema={
      "type": "object",
      "properties": { "items": { "type": "array" } },
    }),
  ],
  [tool_item("github", "create_issue"), server_item("calendar")],
  [
    tool_item("calendar", "list_events"),
    server_item("billing", error="connection refused"),
  ],
]

///|
async test "the first search downloads every page of the catalog" {
  let pages = []
  let received = with_host(catalog_host(paged), () => pages.push(@mcp.search()))
  assert_eq(received, [
    { "version": 1, "list": {} },
    { "version": 1, "list": { "cursor": 2, "snapshot": 7 } },
    { "version": 1, "list": { "cursor": 4, "snapshot": 7 } },
  ])
  let page = pages[0]
  assert_eq(page.tools.map(tool => "\{tool.server}/\{tool.name}"), [
    "github/search_issues", "github/create_issue", "calendar/list_events",
  ])
  assert_eq(page.total, 3)
  assert_true(page.next_offset is None)
  assert_true(page.instructions is None)
  assert_eq("\{page}", page.text)
  inspect(
    page,
    content=(
      #|3 MCP tools across 2 servers.
      #|
      #|- github / search_issues — Does search_issues.
      #|- github / create_issue — Does create_issue.
      #|- calendar / list_events — Does list_events.
      #|
      #|These servers are configured but unavailable:
      #|- `billing`: connection refused
      #|
      #|Inspect a tool's full description and arguments schema with `@mcp.describe(server=..., tool=...)` before calling `@mcp.call(server, tool, arguments)`.
    ),
  )
  let tool = page.tools[0]
  assert_eq(tool.server, "github")
  assert_eq(tool.name, "search_issues")
  assert_eq(tool.description, "Does search_issues.")
}

///|
async test "later searches reuse a download that waited for their servers" {
  let pages = []
  let received = with_host(catalog_host(paged), () => {
    pages.push(@mcp.search(server="github", limit=1))
    pages.push(@mcp.search(server="github", offset=1))
    pages.push(@mcp.search(query="events"))
    pages.push(@mcp.search(server="calendar"))
  })
  // The first download waited for `github` alone and serves only `github`;
  // the second waited for every server and serves every later search.
  assert_eq(
    received.filter(request => {
      !(request is { "list": { "snapshot": _, .. }, .. })
    }),
    [
      { "version": 1, "list": { "server": "github" } },
      { "version": 1, "list": {} },
    ],
  )
  assert_eq(received.length(), 6)
  assert_eq(pages[0].instructions, Some("Prefer search_issues."))
  assert_true(pages[0].text.has_prefix("Instructions from `github`:"))
  assert_eq(pages[0].next_offset, Some(1))
  assert_eq(pages[1].tools.map(tool => tool.name), ["create_issue"])
  assert_true(pages[1].instructions is None)
  assert_eq(pages[2].tools.map(tool => tool.name), ["list_events"])
  assert_eq(pages[3].tools.map(tool => tool.name), ["list_events"])
}

///|
async test "an empty catalog and an unavailable server are ordinary pages" {
  let pages = []
  ignore(with_host(catalog_host([[]]), () => pages.push(@mcp.search())))
  assert_eq(pages[0].text, "No MCP servers are configured.")
  inspect(pages[0], content="No MCP servers are configured.")
  assert_true(pages[0].tools.is_empty())
  assert_eq(pages[0].total, 0)
  ignore(
    with_host(catalog_host(paged), () => {
      pages.push(@mcp.search(server="billing"))
    }),
  )
  assert_eq(pages[1].text, "`billing` is unavailable: connection refused")
  inspect(pages[1], content="`billing` is unavailable: connection refused")
  assert_true(pages[1].tools.is_empty())
}

///|
/// Runs `run` against `reply` and returns the `SearchError` it raised.
async fn search_error(
  reply : (Json) -> (Int32, Json),
  run : async () -> Unit,
) -> String {
  let mut message = None
  ignore(
    with_host(reply, () => {
      try run() catch {
        @mcp.SearchError(reason) => message = Some(reason)
        error => raise error
      } noraise {
        _ => ()
      }
    }),
  )
  guard message is Some(message) else { fail("search did not raise") }
  message
}

///|
async test "searches the catalog refuses raise SearchError" {
  assert_eq(
    search_error(catalog_host(paged), () => ignore(@mcp.search(server="nope"))),
    "no MCP server `nope`; servers: `github`, `calendar`, `billing`",
  )
  assert_eq(
    search_error(catalog_host(paged), () => ignore(@mcp.search(limit=0))),
    "`limit` must be a positive integer",
  )
}

///|
async test "every download failure is a SearchError" {
  // A listing the host refuses, with its reason.
  assert_eq(
    search_error(_ => refused("listing refused"), () => ignore(@mcp.search())),
    "listing refused",
  )
  // Transport failure.
  ignore(search_error(_ => (503, "Unavailable"), () => ignore(@mcp.search())))
  // A successful envelope without items, and a tool before its server.
  assert_eq(
    search_error(_ => ok("no items"), () => ignore(@mcp.search())),
    "Invalid MCP catalog from the MCP host",
  )
  assert_eq(
    search_error(catalog_host([[tool_item("s", "t")]]), () => {
      ignore(@mcp.search())
    }),
    "Invalid MCP catalog from the MCP host",
  )
}

///|
async test "a failed download is not kept" {
  let attempts = Ref(0)
  let pages = []
  let received = with_host(
    input => {
      attempts.val += 1
      if attempts.val == 1 {
        (503, "Unavailable")
      } else {
        catalog_host(paged)(input)
      }
    },
    () => {
      let failed = try {
        ignore(@mcp.search())
        false
      } catch {
        @mcp.SearchError(_) => true
      }
      assert_true(failed)
      pages.push(@mcp.search())
    },
  )
  assert_eq(received.length(), 4)
  assert_eq(pages[0].total, 3)
}

///|
async test "without an MCP host, a call raises and search/describe raise SearchError" {
  environment.acquire()
  defer environment.release()
  let previous = @env.get_env_var("OPENSEEK_MCP")
  defer (match previous {
    Some(value) => @env.set_env_var("OPENSEEK_MCP", value)
    None => @env.unset_env_var("OPENSEEK_MCP")
  })
  // What an older host and a run without MCP servers both hand a script.
  @env.unset_env_var("OPENSEEK_MCP")
  let missing = "No MCP host: this run has no MCP servers configured."
  // Each error shows its reason, which is what a script that lets it escape
  // prints.
  let raised = try {
    ignore(@mcp.call("github", "search_issues", {}))
    None
  } catch {
    @mcp.TransportError(message) as error => Some((message, "\{error}"))
    error => raise error
  }
  assert_eq(raised, Some((missing, "TransportError: \{missing}")))
  let searched = try {
    ignore(@mcp.search())
    None
  } catch {
    @mcp.SearchError(message) as error => Some((message, "\{error}"))
  }
  assert_eq(searched, Some((missing, "SearchError: \{missing}")))
  let described = try {
    ignore(@mcp.describe(server="github", tool="list_issues"))
    None
  } catch {
    @mcp.SearchError(message) as error => Some((message, "\{error}"))
  }
  assert_eq(described, Some((missing, "SearchError: \{missing}")))
}

///|
async test "describe fetches full input_schema and server instructions" {
  let large_schema : Json = {
    "type": "object",
    "properties": {
      "body": { "type": "string", "description": "x".repeat(20_000) },
    },
    "required": ["body"],
  }
  let mut result : @mcp.ToolDescription? = None
  let received = with_host(
    _ => {
      ok("github / create_issue", data={
        "server": "github",
        "instructions": "Prefer minimal output.",
        "tool": {
          "name": "create_issue",
          "description": "Create an issue.",
          "input_schema": large_schema,
        },
      })
    },
    () => result = Some(@mcp.describe(server="github", tool="create_issue")),
  )
  assert_eq(received, [
    { "version": 1, "describe": { "server": "github", "tool": "create_issue" } },
  ])
  guard result is Some(info) else { fail("expected ToolDescription") }
  assert_eq(info.server, "github")
  assert_eq(info.name, "create_issue")
  assert_eq(info.description, "Create an issue.")
  assert_eq(info.instructions, Some("Prefer minimal output."))
  assert_eq(info.input_schema, large_schema)
  assert_eq("\{info}", info.text)
  assert_true(info.text.contains("Prefer minimal output."))
  assert_true(info.text.contains("Create an issue."))
  assert_true(@utf8.encode(info.text).length() + 1 <= 36_000)
}

///|
async test "describe fails fast on older hosts without the describe feature" {
  let mut reason : String? = None
  let received = with_host(
    _ => refused("must not be called"),
    () => {
      ignore(@mcp.describe(server="github", tool="list_issues")) catch {
        @mcp.SearchError(msg) => reason = Some(msg)
      }
    },
    features=[],
  )
  assert_eq(received.length(), 0)
  guard reason is Some(msg) else { fail("expected SearchError") }
  assert_true(msg.contains("does not support `@mcp.describe`"), msg~)
}

///|
async test "describe validates blanks, host errors, and echoed tool identity" {
  assert_eq(
    search_error(_ => ok("unused"), () => {
      ignore(@mcp.describe(server=" ", tool="t"))
    }),
    "`server` must not be blank",
  )
  assert_eq(
    search_error(_ => ok("unused"), () => {
      ignore(@mcp.describe(server="s", tool=""))
    }),
    "`tool` must not be blank",
  )
  assert_eq(
    search_error(_ => refused("MCP server `s` has no tool `t`"), () => {
      ignore(@mcp.describe(server="s", tool="t"))
    }),
    "MCP server `s` has no tool `t`",
  )
  // Mismatched echoed tool name is rejected.
  assert_eq(
    search_error(
      _ => {
        ok("s / other", data={
          "server": "s",
          "tool": {
            "name": "other",
            "description": "Wrong tool",
            "input_schema": { "type": "object" },
          },
        })
      },
      () => ignore(@mcp.describe(server="s", tool="t")),
    ),
    "Invalid MCP tool description from the MCP host",
  )
}

///|
async test "download rejects non-progressing cursors and snapshot switches" {
  // Repeating cursor=0 must not loop forever.
  assert_eq(
    search_error(
      _ => ok("page", data={ "items": [], "snapshot": 1, "next_cursor": 0 }),
      () => ignore(@mcp.search()),
    ),
    "Invalid MCP catalog from the MCP host",
  )
  // Snapshot id changing mid-download is rejected.
  let page_no = Ref(0)
  assert_eq(
    search_error(
      _ => {
        page_no.val += 1
        if page_no.val == 1 {
          ok("p1", data={
            "items": [server_item("s")],
            "snapshot": 1,
            "next_cursor": 1,
          })
        } else {
          ok("p2", data={ "items": [], "snapshot": 2 })
        }
      },
      () => ignore(@mcp.search()),
    ),
    "Invalid MCP catalog from the MCP host",
  )
}
