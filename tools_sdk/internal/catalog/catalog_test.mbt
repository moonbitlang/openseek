///|
fn tool(
  name : String,
  description : String,
  schema : Json,
  output? : Json,
) -> @catalog.Tool {
  Tool(name~, description~, input_schema=schema, output_schema?=output)
}

///|
fn catalog() -> @catalog.Catalog {
  Catalog([
    Source(
      name="calendar",
      instructions="Manage the user's calendar.\nTimes are UTC.",
      tools=[
        tool("list_events", "List events in a date range.", {
          "type": "object",
          "properties": {
            "start": { "type": "string", "description": "ISO date" },
          },
        }),
        tool("create_event", "Create an event.", {
          "type": "object",
          "properties": { "title": { "type": "string" } },
          "required": ["title"],
        }),
      ],
    ),
    Source(name="github", tools=[
      tool("list_issues", "List repository issues.", {
        "type": "object",
        "properties": { "repository": { "type": "string" } },
      }),
    ]),
    @catalog.Source::unavailable(
      name="billing",
      error="connection refused\nretrying",
    ),
  ])
}

///|
/// The tools of a page's records, as `server/name`.
fn listed(page : @catalog.Page) -> Array[String] {
  page.tools.map(entry => "\{entry.server}/\{entry.tool.name}")
}

///|
fn search_one(
  catalog : @catalog.Catalog,
  query : String,
) -> @catalog.Page raise {
  catalog.search(query~)
}

///|
test "a query ranks tools across servers without dumping schemas into search text" {
  let page = catalog().search(query="create calendar event")
  assert_eq(listed(page), ["calendar/create_event", "calendar/list_events"])
  let create = page.text.find("create_event")
  let list = page.text.find("list_events")
  guard (create, list) is (Some(create), Some(list)) else {
    fail("expected both calendar tools: \{page.text}")
  }
  assert_true(create < list)
  assert_false(page.text.contains("\"properties\""))
  assert_true(page.text.contains("@mcp.describe(server=..., tool=...)"))
  // Only a search that names a server shows its instructions.
  assert_false(page.text.contains("Manage the user's calendar"))
  assert_eq(page.total, 2)
  assert_true(page.next_offset is None)
  assert_true(page.instructions is None)
}

///|
test "a tool's record carries its raw schemas" {
  let page = @catalog.Catalog([
    Source(name="tracker", tools=[
      tool(
        "count_open",
        "Count open issues.",
        { "type": "object", "properties": { "repo": { "type": "string" } } },
        output={
          "type": "object",
          "properties": { "backlog": { "type": "integer" } },
        },
      ),
    ]),
  ]).search()
  guard page.tools is [{ server: "tracker", tool, }] else {
    fail("expected one tracker tool: \{listed(page).join(", ")}")
  }
  assert_eq(tool.name, "count_open")
  assert_eq(tool.description, "Count open issues.")
  assert_true(tool.input_schema is { "properties": { "repo": _, .. }, .. })
  assert_true(
    tool.output_schema is Some({ "properties": { "backlog": _, .. }, .. }),
  )
  assert_eq(page.total, 1)
}

///|
test "argument names in a schema and server names are searchable" {
  assert_eq(listed(search_one(catalog(), "repository")), ["github/list_issues"])
  assert_eq(listed(search_one(catalog(), "github")), ["github/list_issues"])
}

///|
test "a server alone lists its tools in order up to the limit, after its instructions" {
  let all = catalog().search(server="calendar")
  assert_eq(listed(all), ["calendar/list_events", "calendar/create_event"])
  let intro = all.text.find("Manage the user's calendar.\nTimes are UTC.")
  let first_tool = all.text.find("list_events")
  guard (intro, first_tool) is (Some(intro), Some(first_tool)) else {
    fail("expected instructions before tools: \{all.text}")
  }
  assert_true(intro < first_tool)
  assert_eq(
    all.instructions,
    Some("Manage the user's calendar.\nTimes are UTC."),
  )
  assert_eq(all.total, 2)
  assert_true(all.next_offset is None)
  let huge = catalog().search(server="calendar", limit=1_000_000)
  assert_eq(huge.text, all.text)
  let cut = catalog().search(server="calendar", limit=1)
  assert_eq(listed(cut), ["calendar/list_events"])
  assert_eq(cut.next_offset, Some(1))
  assert_eq(cut.total, 2)
}

///|
test "offset pages through the rest of a listing without the instructions" {
  let next = catalog().search(server="calendar", limit=1, offset=1)
  assert_eq(listed(next), ["calendar/create_event"])
  assert_false(next.text.contains("Manage the user's calendar"))
  assert_true(next.instructions is None)
  assert_true(next.next_offset is None)
}

///|
test "a query within a server ignores other servers" {
  let page = catalog().search(query="list", server="github")
  assert_eq(listed(page), ["github/list_issues"])
  assert_true(page.instructions is None)
}

///|
test "no arguments list every tool and the servers that did not connect" {
  let page = catalog().search()
  assert_eq(listed(page), [
    "calendar/list_events", "calendar/create_event", "github/list_issues",
  ])
  assert_eq(page.total, 3)
  assert_true(page.text.contains("billing"))
  assert_true(page.text.contains("connection refused"))
  assert_false(page.text.contains("retrying"))
}

///|
test "an unavailable server is an ordinary page with its error" {
  let page = catalog().search(server="billing")
  assert_true(page.text.contains("billing"))
  assert_true(page.text.contains("connection refused\nretrying"))
  assert_eq(listed(page), [])
  assert_eq(page.total, 0)
}

///|
test "no match is an ordinary page without tools" {
  let page = search_one(catalog(), "weather forecast")
  assert_eq(listed(page), [])
  assert_eq(page.total, 0)
  assert_false(page.text.is_blank())
  let empty = @catalog.Catalog([Source(name="empty", tools=[])]).search(
    server="empty",
  )
  assert_eq(listed(empty), [])
  assert_eq(empty.total, 0)
  assert_false(empty.text.is_blank())
  let none = @catalog.Catalog([]).search()
  assert_eq(listed(none), [])
  assert_eq(none.total, 0)
  assert_false(none.text.is_blank())
}

///|
test "invalid arguments and unknown servers are errors" {
  let cases : Array[(String, () -> @catalog.Page raise @catalog.SearchError)] = [
    ("limit 0", () => catalog().search(query="event", limit=0)),
    ("negative offset", () => catalog().search(query="event", offset=-1)),
    ("offset past the end", () => catalog().search(server="calendar", offset=2)),
    ("offset past no match", () => catalog().search(query="zzz", offset=1)),
    ("offset past no servers", () => @catalog.Catalog([]).search(offset=1)),
    ("unknown server", () => catalog().search(server="jira")),
  ]
  for (label, run) in cases {
    let result = try run() |> Ok catch {
      error => Err(error)
    }
    assert_true(result is Err(SearchError(_)), msg=label)
  }
  let unknown = try catalog().search(server="jira") |> Ok catch {
    error => Err(error)
  }
  guard unknown is Err(SearchError(message)) else { fail("expected an error") }
  for name in ["calendar", "github", "billing"] {
    assert_true(message.contains(name), msg=name)
  }
  // Blank strings mean absent.
  assert_eq(listed(catalog().search(query="  ", server="")).length(), 3)
}

///|
test "lightweight search fits many tools with large schemas in one compact page" {
  // Eight tools whose schemas are each large: all eight fit effortlessly
  // because search renders concise summaries, not raw JSON Schemas.
  let padding = "x".repeat(12000)
  let tools = []
  for index in 0..<8 {
    tools.push(
      tool("tool_\{index}", "Big tool \{index}.", {
        "type": "object",
        "properties": { "value": { "enum": [padding] } },
      }),
    )
  }
  let page = @catalog.Catalog([Source(name="big", tools~)]).search(server="big")
  assert_true(@utf8.encode(page.text).length() < 2000)
  assert_eq(listed(page).length(), 8)
  assert_true(page.next_offset is None)
  assert_false(page.text.contains(padding))
  for index in 0..<8 {
    assert_true(page.text.contains("tool_\{index}"), msg="tool_\{index}")
  }
}

///|
test "search pagination enforces the 36000 UTF-8 byte cap for multibyte descriptions" {
  let cjk_desc = "中".repeat(240)
  let tools = []
  for index in 0..<100 {
    tools.push(tool("cjk_\{index}", cjk_desc, { "type": "object" }))
  }
  let page = @catalog.Catalog([Source(name="cjk", tools~)]).search(
    server="cjk",
    limit=100,
  )
  assert_true(@utf8.encode(page.text).length() + 1 <= 36_000)
  assert_true(page.tools.length() < 100)
  assert_true(page.next_offset is Some(_))
}

///|
test "arguments defined under $defs are searchable" {
  let catalog = @catalog.Catalog([
    Source(name="ref", tools=[
      tool("open_request", "Open a request.", {
        "type": "object",
        "properties": { "request": { "$ref": "#/$defs/Request" } },
        "$defs": {
          "Request": {
            "type": "object",
            "properties": {
              "repository": { "type": "string", "description": "Target repo" },
            },
          },
        },
      }),
    ]),
  ])
  assert_eq(listed(search_one(catalog, "repository")), ["ref/open_request"])
}

///|
test "a declared result schema remains searchable even though omitted from search text" {
  let catalog = @catalog.Catalog([
    Source(name="tracker", tools=[
      tool(
        "count_open_issues",
        "Count open issues.",
        { "type": "object", "properties": { "repo": { "type": "string" } } },
        output={
          "type": "object",
          "properties": { "backlog": { "type": "integer" } },
        },
      ),
      tool("close_issue", "Close an issue.", {
        "type": "object",
        "properties": { "id": { "type": "integer" } },
      }),
    ]),
  ])
  let listing = catalog.search(server="tracker")
  assert_false(listing.text.contains("backlog"))
  assert_true(
    listing.tools
    is [
      { tool: { name: "count_open_issues", output_schema: Some(_), .. }, .. },
      { tool: { name: "close_issue", output_schema: None, .. }, .. },
    ],
  )
  assert_eq(listed(search_one(catalog, "backlog")), [
    "tracker/count_open_issues",
  ])
}

///|
test "fields of a map's values are searchable" {
  let catalog = @catalog.Catalog([
    Source(name="ci", tools=[
      tool("dispatch", "Start jobs.", {
        "type": "object",
        "properties": {
          "jobs": {
            "type": "object",
            "additionalProperties": {
              "type": "object",
              "properties": { "repository": { "type": "string" } },
            },
          },
        },
      }),
    ]),
  ])
  assert_eq(listed(search_one(catalog, "repository")), ["ci/dispatch"])
}

///|
test "fields in tuple items and conditional branches are searchable" {
  let catalog = @catalog.Catalog([
    Source(name="t", tools=[
      tool("pair", "A pair.", {
        "type": "array",
        "prefixItems": [
          {
            "type": "object",
            "properties": { "repository": { "type": "string" } },
          },
        ],
      }),
      tool("legacy", "Old tuple.", {
        "type": "array",
        "items": [
          { "type": "object", "properties": { "branch": { "type": "string" } } },
        ],
      }),
      tool("cond", "Conditional.", {
        "type": "object",
        "if": { "properties": { "kind": { "const": "a" } } },
        "then": { "properties": { "timezone": { "type": "string" } } },
      }),
      tool("deps", "Dependent.", {
        "type": "object",
        "dependencies": {
          "a": ["b"],
          "c": { "properties": { "workspace": { "type": "string" } } },
        },
      }),
      tool("blob", "Encoded.", {
        "type": "string",
        "contentSchema": { "properties": { "checksum": { "type": "string" } } },
      }),
      tool("plain", "Plain.", {
        "type": "object",
        "default": { "repository": "ignored" },
      }),
    ]),
  ])
  for
    (query, name) in [
      ("repository", "t/pair"),
      ("branch", "t/legacy"),
      ("timezone", "t/cond"),
      ("workspace", "t/deps"),
      ("checksum", "t/blob"),
    ] {
    // Instance values are not indexed, so `plain` never matches.
    assert_eq(listed(search_one(catalog, query)), [name], msg=query)
  }
}

///|
test "a long query is echoed short and leaves the page its room" {
  let page = search_one(catalog(), "calendar ".repeat(3500))
  assert_true(page.text.length() < 2000)
  assert_true(page.text.contains("list_events"))
}

///|
test "describe renders full schema and server instructions when fitting" {
  let schema : Json = {
    "type": "object",
    "properties": { "repo": { "type": "string" } },
    "required": ["repo"],
  }
  let text = @catalog.render_describe(
    server="github",
    name="list_issues",
    description="List repository issues.",
    instructions="Prefer minimal_output=true.",
    input_schema=schema,
  )
  assert_true(text.has_prefix("## github / list_issues"))
  assert_true(text.contains("Instructions from `github`"))
  assert_true(text.contains("Prefer minimal_output=true."))
  assert_true(text.contains("List repository issues."))
  assert_true(text.contains(schema.stringify()))
  assert_true(@utf8.encode(text).length() + 1 <= 36_000)
}

///|
test "describe falls back to a byte-budgeted outline on the 135-property wide schema" {
  let properties : Map[String, Json] = Map([])
  for index in 0..<135 {
    properties["p_\{index}_" + "x".repeat(300)] = {
      "type": "string",
      "description": "Field \{index}",
    }
  }
  let schema : Json = {
    "type": "object",
    "properties": Json::object(properties),
  }
  let text = @catalog.render_describe(
    server="wide",
    name="call",
    description="A wide tool.",
    input_schema=schema,
  )
  assert_true(@utf8.encode(text).length() + 1 <= 36_000)
  assert_true(text.contains("Arguments schema (outline):\n"))
  assert_true(text.contains("\"p_0_"))
  assert_true(text.contains("\"...\":\"+"))
  assert_true(text.contains("inspect or filter `info.input_schema`"))
  // The BFS preview itself must remain valid JSON.
  guard text.split("Arguments schema (outline):\n").collect() is [_, rest, ..] &&
    rest.split("\n[full input_schema").collect() is [preview, ..] else {
    fail("missing outline preview delimiters")
  }
  ignore(@json.parse(preview))
}

///|
test "describe respects UTF-8 byte budget for CJK, emoji, combinators, and huge descriptions" {
  // 17,000 CJK chars = 51,000 UTF-8 bytes (> 36,000 byte budget despite 17k UTF-16 units).
  let cjk_schema : Json = {
    "type": "object",
    "properties": {
      "note": { "type": "string", "description": "汉".repeat(17_000) },
      "emoji": { "type": "string", "description": "😀".repeat(500) },
    },
    "oneOf": [
      { "$ref": "#/$defs/Alpha" },
      { "type": "object", "title": "Beta" },
    ],
    "$defs": { "Alpha": { "type": "string" } },
  }
  let text = @catalog.render_describe(
    server="intl",
    name="submit",
    description="测".repeat(20_000),
    instructions="指".repeat(5_000),
    input_schema=cjk_schema,
  )
  assert_true(@utf8.encode(text).length() + 1 <= 36_000)
  assert_true(text.contains("[description truncated"))
  assert_true(text.contains("Arguments schema (outline):\n"))
  assert_true(
    text.contains(
      "\"oneOf\":[{\"$ref\":\"#/$defs/Alpha\"},{\"type\":\"object\",\"title\":\"Beta\"}]",
    ),
  )
  assert_true(text.contains("\"$defs\":{\"Alpha\":{\"type\":\"string\"}}"))
}

///|
test "search bounds unavailable servers and huge identifiers within 36000 UTF-8 bytes" {
  let sources : Array[@catalog.Source] = [
    Source(name="ok", tools=[tool("t", "Works.", { "type": "object" })]),
  ]
  let cjk_err = "错".repeat(160)
  for index in 0..<100 {
    sources.push(
      @catalog.Source::unavailable(name="down_\{index}", error=cjk_err),
    )
  }
  let page = @catalog.Catalog(sources).search()
  assert_true(@utf8.encode(page.text).length() + 1 <= 36_000)
  assert_true(page.text.contains("more unavailable servers"))
  // Empty page (all unavailable) also obeys the UTF-8 byte budget.
  let empty_sources : Array[@catalog.Source] = []
  for index in 0..<100 {
    empty_sources.push(
      @catalog.Source::unavailable(name="down_\{index}", error=cjk_err),
    )
  }
  let empty_page = @catalog.Catalog(empty_sources).search()
  assert_true(@utf8.encode(empty_page.text).length() + 1 <= 36_000)
  assert_true(empty_page.text.contains("more unavailable servers"))
}

///|
test "describe bounds huge identifiers and preserves exact schema property names" {
  let huge_name = "a".repeat(24_000)
  let rendered_huge = @catalog.render_describe(
    server="srv",
    name=huge_name,
    description="ok",
    input_schema={ "type": "object" },
  )
  assert_true(@utf8.encode(rendered_huge).length() + 1 <= 36_000)
  assert_true(
    rendered_huge.contains("@mcp.call(info.server, info.name, arguments)"),
  )
  // Exact key preservation: `" id"` and `"id"` remain distinct in outline & required.
  let tricky : Json = {
    "type": "object",
    "required": [" id"],
    "properties": {
      " id": { "type": "string", "description": "x".repeat(40_000) },
      "id": { "type": "integer" },
    },
  }
  let rendered_tricky = @catalog.render_describe(
    server="s",
    name="t",
    description="tricky keys",
    input_schema=tricky,
  )
  assert_true(@utf8.encode(rendered_tricky).length() + 1 <= 36_000)
  assert_true(rendered_tricky.contains("\"required\":[\" id\"]"))
  assert_true(rendered_tricky.contains("\" id\":{\"type\":\"string\""))
  assert_true(rendered_tricky.contains("\"id\":{\"type\":\"integer\"}"))
}

///|
test "describe BFS expands nested oneOf branches and collapses placeholder-only arrays" {
  // Build a nested `oneOf` schema exceeding 36 KB where an early branch fills
  // most of the budget and a trailing `anyOf` array of large objects would
  // otherwise expand into placeholder-only shells.
  let big_props : Map[String, Json] = Map([])
  for index in 0..<240 {
    big_props["field_\{index}_" + "k".repeat(140)] = {
      "type": "string",
      "description": "Value \{index}",
    }
  }
  let trailing_branches : Array[Json] = []
  for branch in 0..<4 {
    let branch_props : Map[String, Json] = Map([])
    branch_props["item_\{branch}_" + "z".repeat(220)] = {
      "type": "string",
      "description": "d".repeat(60),
    }
    trailing_branches.push(Json::object(branch_props))
  }
  let schema : Json = {
    "oneOf": [
      { "type": "null" },
      {
        "type": "object",
        "required": ["id"],
        "properties": Json::object(big_props),
      },
      { "type": "array", "anyOf": Json::array(trailing_branches) },
    ],
  }
  let text = @catalog.render_describe(
    server="github",
    name="pull_request_read",
    description="Read a pull request.",
    input_schema=schema,
  )
  assert_true(@utf8.encode(text).length() + 1 <= 36_000)
  assert_true(text.contains("Arguments schema (outline):\n"))
  assert_true(text.contains("\"required\":[\"id\"]"))
  // Small containers stay inline; placeholder-only `anyOf` collapses cleanly.
  assert_true(text.contains("\"anyOf\":\"...(4 items)\""))
  guard text.split("Arguments schema (outline):\n").collect() is [_, rest, ..] &&
    rest.split("\n[full input_schema").collect() is [preview, ..] else {
    fail("missing outline preview delimiters")
  }
  ignore(@json.parse(preview))
}
