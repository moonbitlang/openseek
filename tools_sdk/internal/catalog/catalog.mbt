///|
/// Tools a page lists when a search does not pass `limit`.
const DefaultLimit : Int32 = 8

///|
/// UTF-8 byte budget for a single printed search page (including trailing
/// newline), keeping output comfortably under `mbtx`'s 48,000-byte / char caps.
const MaxSearchTextBytes : Int32 = 36_000

///|
/// Maximum UTF-8 bytes allocated to server instructions on a search page.
const MaxSearchInstructionsBytes : Int32 = 4_000

///|
/// Maximum UTF-8 bytes allocated to the unavailable-servers note on a search
/// page.
const MaxSearchUnavailableBytes : Int32 = 4_000

///|
/// Maximum UTF-8 bytes shown for one server or tool identifier in search text.
const MaxSearchIdBytes : Int32 = 256

///|
/// Cap on one tool's collapsed description summary in a search listing; the
/// full description is returned by `@mcp.describe`.
const MaxSearchDescriptionChars : Int32 = 240

///|
/// Cap on the line a listing gives an unavailable server's error.
const MaxErrorLineChars : Int32 = 160

///|
/// Cap on the query a page's heading echoes, so a long query cannot crowd out
/// the page it heads.
const MaxQueryEchoChars : Int32 = 80

///|
/// One MCP tool under its server's own name: what it does, the JSON Schema of
/// its arguments and, when the server declares one, of its result. The host
/// bounds every server-supplied part before the catalog reaches the script.
pub struct Tool {
  name : String
  description : String
  input_schema : Json
  output_schema : Json?
}

///|
/// Describe one tool for the catalog.
pub fn Tool::Tool(
  name~ : String,
  description~ : String,
  input_schema~ : Json,
  output_schema? : Json,
) -> Tool {
  { name, description, input_schema, output_schema, }
}

///|
/// What connecting a server came to.
priv enum Availability {
  /// Connected, with its tools in registration order (possibly none).
  Available(Array[Tool])
  /// Not connected, with the error.
  Unavailable(String)
}

///|
/// One configured MCP server as the catalog shows it.
struct Source {
  name : String
  instructions : String?
  availability : Availability
}

///|
/// A server that connected, with the instructions it sent and its tools in
/// registration order.
pub fn Source::Source(
  name~ : String,
  instructions? : String,
  tools~ : Array[Tool],
) -> Source {
  { name, instructions, availability: Available(tools), }
}

///|
/// A configured server that did not connect, and why.
pub fn Source::unavailable(name~ : String, error~ : String) -> Source {
  { name, instructions: None, availability: Unavailable(error), }
}

///|
/// One searchable tool with the server that contributed it. Its ranking text
/// holds the server, name, description, and the schemas' property names and
/// descriptions.
pub struct Entry {
  server : String
  tool : Tool
  priv text : String
}

///|
/// The MCP tools of every configured server, which scripts search through
/// `@mcp.search`. Built once from the downloaded catalog; searching reads it
/// only.
struct Catalog {
  sources : Array[Source]
  entries : Array[Entry]
}

///|
/// The catalog of `sources`, in their order.
pub fn Catalog::Catalog(sources : Array[Source]) -> Catalog {
  let entries : Array[Entry] = []
  for source in sources {
    if source.availability is Available(tools) {
      for tool in tools {
        entries.push(entry(source.name, tool))
      }
    }
  }
  { sources, entries, }
}

///|
/// One answered search: `text` for the model once a script prints it, and the
/// same tools as records for the script.
pub struct Page {
  /// The page rendered for the model.
  text : String
  /// The named server's instructions, on a first page.
  instructions : String?
  /// The tools the page shows, in its order.
  tools : Array[Entry]
  /// How many tools matched across every page.
  total : Int32
  /// Where the next page starts, while matches remain.
  next_offset : Int32?
}

///|
/// A search the catalog refuses: invalid arguments or an unknown server.
pub suberror SearchError {
  SearchError(String)
}

///|
/// Keywords whose value is one subschema.
let single_subschema_keywords : Array[String] = [
  "items", "additionalProperties", "additionalItems", "contains", "not", "if", "then",
  "else", "propertyNames", "unevaluatedItems", "unevaluatedProperties", "contentSchema",
]

///|
/// Keywords whose value is an array of subschemas (`items` in its tuple form).
let array_subschema_keywords : Array[String] = [
  "allOf", "anyOf", "oneOf", "prefixItems", "items",
]

///|
/// Keywords whose value maps names to subschemas. The names of `properties`
/// are arguments, and those of `$defs`/`definitions` name the definitions
/// arguments refer to; pattern and dependency names are not searchable text.
let named_subschema_keywords : Array[String] = [
  "properties", "$defs", "definitions",
]

///|
/// `dependencies` mixes schemas with arrays of names; only its schemas count.
let keyed_subschema_keywords : Array[String] = [
  "patternProperties", "dependentSchemas", "dependencies",
]

///|
/// Property names and descriptions anywhere in `schema`, so a query naming an
/// argument (`repository`, `timezone`) finds the tool that takes it. Every
/// subschema container is walked; instance values (`default`, `examples`,
/// `enum`) are not schemas and are left out.
fn schema_text(schema : Json, parts : Array[String]) -> Unit {
  guard schema is Object(fields) else { return }
  if fields.get("description") is Some(String(description)) {
    parts.push(description)
  }
  for key in single_subschema_keywords {
    if fields.get(key) is Some(Object(_) as subschema) {
      schema_text(subschema, parts)
    }
  }
  for key in array_subschema_keywords {
    if fields.get(key) is Some(Array(subschemas)) {
      for subschema in subschemas {
        schema_text(subschema, parts)
      }
    }
  }
  for key in named_subschema_keywords {
    if fields.get(key) is Some(Object(subschemas)) {
      for name, subschema in subschemas {
        parts.push(name)
        schema_text(subschema, parts)
      }
    }
  }
  for key in keyed_subschema_keywords {
    if fields.get(key) is Some(Object(subschemas)) {
      for _, subschema in subschemas {
        schema_text(subschema, parts)
      }
    }
  }
}

///|
fn entry(server : String, tool : Tool) -> Entry {
  let parts = [server, tool.name, tool.description]
  schema_text(tool.input_schema, parts)
  if tool.output_schema is Some(output) {
    schema_text(output, parts)
  }
  { server, tool, text: parts.join(" "), }
}

///|
/// `count` and `noun`, plural unless the count is one.
fn count_of(count : Int32, noun : String) -> String {
  if count == 1 {
    "1 \{noun}"
  } else {
    "\{count} \{noun}s"
  }
}

///|
/// How a search came out.
priv enum Selection {
  /// Every matching tool in order, under a heading that says what they are.
  Found(heading~ : String, matches~ : Array[Entry])
  /// Nothing to list; the text says why and what to try.
  Empty(String)
}

///|
/// Pick the tools a search asks for: ranked by `query`, within `server` when
/// both are given, `server`'s tools in order, or every tool in order.
fn Catalog::select(
  self : Catalog,
  query : String?,
  server : Source?,
) -> Selection {
  let pool = match server {
    Some(source) => self.entries.filter(entry => entry.server == source.name)
    None => self.entries
  }
  let scope = server.map(source => " in `\{source.name}`").unwrap_or("")
  match (query, server) {
    (_, Some({ availability: Unavailable(error), name, .. })) =>
      Empty("`\{name}` is unavailable: \{error}")
    (Some(query), _) => {
      let ranked = @bm25.rank(
        query~,
        documents=pool.map(entry => entry.text),
        limit=pool.length(),
      )
      // Ranking reads the whole query; messages echo a bounded line of it.
      let shown = one_line(query, MaxQueryEchoChars)
      if ranked.is_empty() {
        Empty(
          "No MCP tools\{scope} match `\{shown}`. Try other keywords, or run `@mcp.search()` with no arguments to list every tool.",
        )
      } else {
        Found(
          heading="\{count_of(ranked.length(), "MCP tool")}\{scope} match `\{shown}`, best first.",
          matches=ranked.map(index => pool[index]),
        )
      }
    }
    (None, Some(source)) if pool.is_empty() =>
      Empty("`\{source.name}` offers no tools.")
    (None, Some(source)) =>
      Found(
        heading="`\{source.name}` offers \{count_of(pool.length(), "tool")}.",
        matches=pool,
      )
    (None, None) if self.sources.is_empty() =>
      Empty("No MCP servers are configured.")
    (None, None) if pool.is_empty() => Empty("No MCP tools are available.")
    (None, None) => {
      let servers = self.sources.filter(source => {
        source.availability is Available(tools) && !tools.is_empty()
      })
      Found(
        heading="\{count_of(pool.length(), "MCP tool")} across \{count_of(servers.length(), "server")}.",
        matches=pool,
      )
    }
  }
}

///|
/// `text` on one line, at most `limit` characters, marked when cut: line breaks
/// and tabs become spaces and other control characters are dropped, so echoed
/// input cannot break the page's layout.
fn one_line(text : String, limit : Int32) -> String {
  let line = StringBuilder()
  for ch in text {
    match ch {
      '\n' | '\r' | '\t' => line.write_char(' ')
      '\u{00}'..<='\u{1F}' | '\u{7F}' => ()
      _ => line.write_char(ch)
    }
  }
  let line = line.to_string().trim()
  if line.char_length() <= limit {
    line.to_owned()
  } else {
    "\{String::from_iter(line.iter().take(limit))}…"
  }
}

///|
/// The first line of `text`, at most `limit` characters, marked when cut.
fn first_line(text : String, limit : Int32) -> String {
  let line = text.trim().split("\n").next().unwrap_or("").trim()
  if line.char_length() <= limit {
    line.to_owned()
  } else {
    let cut = line.offset_of_nth_char(limit).unwrap_or(line.length())
    "\{line[:cut]}…"
  }
}

///|
/// The servers that did not connect, one line each, bounded to
/// `MaxSearchUnavailableBytes` UTF-8 bytes with an omission count when more
/// servers failed than fit.
fn Catalog::unavailable_note(self : Catalog) -> String {
  let unavailable : Array[(String, String)] = []
  for source in self.sources {
    if source.availability is Unavailable(error) {
      unavailable.push((source.name, error))
    }
  }
  if unavailable.is_empty() {
    return ""
  }
  let heading = "\n\nThese servers are configured but unavailable:"
  let total = unavailable.length()
  let out = StringBuilder()
  out <+ "\{heading}"
  let mut left = MaxSearchUnavailableBytes - utf8_bytes(heading)
  let mut shown = 0
  for index, pair in unavailable {
    let (name, error) = pair
    let shown_name = cap_utf8(name, MaxSearchIdBytes).0
    let line = "\n- `\{shown_name}`: \{first_line(error, MaxErrorLineChars)}"
    let remaining_after = total - index - 1
    let reserve = if remaining_after > 0 {
      utf8_bytes("\n- ... (+\{total} more unavailable servers)")
    } else {
      0
    }
    let line_bytes = utf8_bytes(line)
    if line_bytes + reserve <= left {
      out <+ "\{line}"
      left -= line_bytes
      shown += 1
    } else {
      let omitted = total - shown
      out <+ "\n- ... (+\{omitted} more unavailable servers)"
      break
    }
  }
  out.to_string()
}

///|
/// `source`'s instructions as a page opens with them, or `None` when it sent
/// none.
fn instructions_of(source : Source) -> String? {
  guard source.instructions is Some(text) && !text.is_blank() else {
    return None
  }
  Some(text.trim().to_owned())
}

///|
/// One tool as a lightweight search page shows it: server, name, and a single-
/// line description summary. Schemas are omitted here and inspected on demand
/// via `@mcp.describe`.
fn render_summary_entry(entry : Entry) -> String {
  let server = cap_utf8(entry.server, MaxSearchIdBytes).0
  let name = cap_utf8(entry.tool.name, MaxSearchIdBytes).0
  let summary = one_line(entry.tool.description, MaxSearchDescriptionChars)
  if summary.is_empty() {
    "\n- \{server} / \{name}"
  } else {
    "\n- \{server} / \{name} — \{summary}"
  }
}

///|
/// Bare fallback entry when even a single summary exceeds the remaining budget.
fn bare_summary_entry(entry : Entry, max_bytes~ : Int32) -> String {
  let server = cap_utf8(entry.server, MaxSearchIdBytes).0
  let name = cap_utf8(entry.tool.name, MaxSearchIdBytes).0
  let line = "\n- \{server} / \{name}"
  if utf8_bytes(line) <= max_bytes {
    line
  } else {
    cap_utf8(line, max_bytes).0
  }
}

///|
/// How a page with tools closes: guide the model to inspect schemas on demand
/// before calling a tool.
const FooterNote : String = "\n\nInspect a tool's full description and arguments schema with `@mcp.describe(server=..., tool=...)` before calling `@mcp.call(server, tool, arguments)`."

///|
/// The page of `matches` starting at `offset`: at most `limit` whole entries
/// whose rendered text fits `MaxSearchTextBytes` (in UTF-8 bytes, including a
/// trailing newline), and where the next page starts. A page always shows at
/// least one entry. `opening` comes before the heading and `closing` after the
/// entries.
fn render(
  opening~ : String,
  heading~ : String,
  matches~ : Array[Entry],
  offset~ : Int32,
  limit~ : Int32,
  closing~ : String,
) -> (String, Array[Entry], Int32?) {
  let out = StringBuilder()
  let max_paging = "\n\nShowing \{matches.length()}–\{matches.length()} of \{matches.length()}. Pass `offset=\{matches.length()}` for the next ones."
  let shown_heading = cap_utf8(heading, 512).0
  out <+ "\{opening}\{shown_heading}"
  // Exact reservation for heading, opening, closing, paging line, footer, and
  // the trailing newline from `println`.
  let fixed_bytes = utf8_bytes(opening) +
    utf8_bytes(shown_heading) +
    utf8_bytes(closing) +
    utf8_bytes(FooterNote) +
    utf8_bytes(max_paging) +
    1
  let budget = if MaxSearchTextBytes > fixed_bytes {
    MaxSearchTextBytes - fixed_bytes
  } else {
    0
  }
  let listed : Array[Entry] = []
  let mut used = 0
  let mut wrote_list_gap = false
  for entry in matches[offset:] {
    if listed.length() == limit {
      break
    }
    let summary = render_summary_entry(entry)
    let gap = if wrote_list_gap { 0 } else { 1 }
    let summary_bytes = utf8_bytes(summary) + gap
    let (chosen, chosen_bytes) = if used + summary_bytes <= budget {
      (summary, summary_bytes)
    } else if listed.is_empty() {
      let bare_budget = if budget > gap { budget - gap } else { 0 }
      let bare = bare_summary_entry(entry, max_bytes=bare_budget)
      (bare, utf8_bytes(bare) + gap)
    } else {
      break
    }
    if !wrote_list_gap {
      out <+ "\n"
      wrote_list_gap = true
    }
    out <+ "\{chosen}"
    listed.push(entry)
    used += chosen_bytes
  }
  let next = offset + listed.length()
  if offset > 0 || next < matches.length() {
    out <+ "\n\nShowing \{offset + 1}–\{next} of \{matches.length()}."
    if next < matches.length() {
      out <+ " Pass `offset=\{next}` for the next ones."
    }
  }
  out <+ "\{closing}\{FooterNote}"
  let next_offset = if next < matches.length() { Some(next) } else { None }
  (out.to_string(), listed, next_offset)
}

///|
/// Answer one search. `query` ranks tools with BM25, `server` lists one
/// server's tools in order, both rank within one server, and neither lists
/// every tool; a blank string is the same as leaving it out. Pages hold at
/// most `limit` tools (default 8, at least 1) from `offset` (default 0), and
/// stay under the text cap.
///
/// A search that names a server opens its first page with that server's
/// instructions; one that names an unavailable server says why it is. No
/// match is an ordinary page without tools. An unknown server, a `limit`
/// below 1, a negative `offset`, and an `offset` past the last result raise
/// `SearchError`.
pub fn Catalog::search(
  self : Catalog,
  query? : String,
  server? : String,
  limit~ : Int32 = DefaultLimit,
  offset~ : Int32 = 0,
) -> Page raise SearchError {
  let query = query.filter(query => !query.is_blank())
  let server = match server.filter(name => !name.is_blank()) {
    None => None
    Some(name) =>
      match self.sources.search_by(source => source.name == name) {
        Some(index) => Some(self.sources[index])
        None if self.sources.is_empty() =>
          raise SearchError("no MCP server `\{name}`: none are configured")
        None => {
          let known = self.sources.map(source => "`\{source.name}`").join(", ")
          raise SearchError("no MCP server `\{name}`; servers: \{known}")
        }
      }
  }
  guard limit >= 1 else {
    raise SearchError("`limit` must be a positive integer")
  }
  guard offset >= 0 else {
    raise SearchError("`offset` must be a non-negative integer")
  }
  let instructions = match server {
    Some(source) if offset == 0 => instructions_of(source)
    _ => None
  }
  let opening = match (server, instructions) {
    (Some(source), Some(text)) => {
      let shown_server = cap_utf8(source.name, MaxSearchIdBytes).0
      let shown_text = cap_utf8(text, MaxSearchInstructionsBytes).0
      "Instructions from `\{shown_server}`:\n\{shown_text}\n\n"
    }
    _ => ""
  }
  let closing = if offset == 0 && query is None && server is None {
    self.unavailable_note()
  } else {
    ""
  }
  match self.select(query, server) {
    Found(heading~, matches~) if offset >= matches.length() =>
      raise SearchError(
        "`offset` \{offset} is past the last result; \{heading}",
      )
    Found(heading~, matches~) => {
      let (text, tools, next_offset) = render(
        opening~,
        heading~,
        matches~,
        offset~,
        limit~,
        closing~,
      )
      { text, instructions, tools, total: matches.length(), next_offset, }
    }
    // No match has no pages after the first either.
    Empty(message) if offset > 0 =>
      raise SearchError(
        "`offset` \{offset} is past the last result; \{message}",
      )
    Empty(message) => {
      let msg_budget = MaxSearchTextBytes -
        1 -
        utf8_bytes(opening) -
        utf8_bytes(closing)
      let shown_message = if msg_budget > 0 {
        cap_utf8(message, msg_budget).0
      } else {
        ""
      }
      {
        text: opening + shown_message + closing,
        instructions,
        tools: [],
        total: 0,
        next_offset: None,
      }
    }
  }
}
