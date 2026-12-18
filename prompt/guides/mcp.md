Discovering and using external services through MCP.

# MCP services

MCP servers can connect external services: chat, issue trackers, calendars, documents, and more. Their tools are not in your function list, and `@openseek_tools.call` does not reach them; a script uses the SDK's `mcp` package. When a task may involve such a service, or before concluding that something cannot be done, search the catalog for candidate tools:

```mbtx
---
import {
  "moonbitlang/openseek_tools@0.5.0/mcp" @mcp,
}
---

fn main {
  // No arguments list every tool; `query` ranks by keywords; `server` lists
  // one server's tools after its instructions, or says why it is unavailable.
  let page = @mcp.search(query="list open issues")
  println(page.text)
}
```

`@mcp.search` returns lightweight tool summaries (`server`, `name`, and a short description) without argument schemas so large catalogs fit on a single page. Inspect the full description and arguments schema of the tool you want with `@mcp.describe(server=..., tool=...)`:

```mbtx
---
import {
  "moonbitlang/openseek_tools@0.5.0/mcp" @mcp,
}
---

fn main {
  let info = @mcp.describe(server="tracker", tool="list_issues")
  println(info)
}
```

Once `@mcp.describe` confirms the tool's parameters, call it with `@mcp.call(server, tool, arguments)`. Check `is_error` first, then inspect `data : Json?` with a fallback to `content` and print only the fields or summary needed:

```mbtx
---
import {
  "moonbitlang/openseek_tools@0.5.0/mcp" @mcp,
}
---

fn main {
  let result = @mcp.call("tracker", "list_issues", { "repo": "alpha" })
  if result.is_error { fail(result.content) }
  match result.data {
    Some({ "issues": Array(issues), .. }) =>
      println("Issues on this page: \{issues.length()}")
    _ => println(result.content)
  }
}
```

`data` comes from the server's `structuredContent`; `content` renders its content blocks as text. A tool can return either or both. `data` is absent when the server supplies no structured result or it exceeds the reply budget. Use `content` for text results. For a read that needs structured data, narrow an oversized query or reduce its page size. Images are saved as files listed in `images`; pass a path to `@openseek_tools.call("image", { "path": path })` to view one. To apply a known operation across catalog entries, such as the same check on every server, iterate over `page.tools` in one script. Each `ToolSummary` has `server`, `name`, and `description`; a page holds a limited number of tools and `next_offset` continues the listing. Each `ToolDescription` from `@mcp.describe` has `server`, `name`, `description`, `instructions : String?`, `input_schema : Json`, and `text : String` — if a huge `input_schema` is truncated in `info.text`, inspect or filter `info.input_schema` directly in your script.

An MCP call that changes something (posts, creates, updates, deletes) acts on real systems: make each intended change once and treat its successful result as the outcome. Never send a test or probe call to learn how a tool behaves, and do not repeat a change to verify it; read state with a reading tool when you need to check it.
