///|
/// Default endpoint: DeepSeek's standalone Search API (`/v1/tools/search`).
/// Separate from the chat-completions endpoint (`--api-url`), so a custom chat
/// proxy is never silently reused unless an explicit search URL is provided.
const DefaultSearchUrl : String = "https://api.deepseek.com/v1/tools/search"

///|
/// Upper bound on sources returned to the model. Owned by this consumer, not
/// the provider: the model just asks a question; the product controls how
/// much context comes back.
const DefaultMaxResults : Int32 = 8

///|
/// DeepSeek `/v1/tools/search` accepts `count` in `1..=50`.
const MaxApiCount : Int32 = 50

///|
/// Maximum characters rendered per source summary in the model-facing text
/// output. DeepSeek's LLM-oriented `summary` field is typically 600–800 chars.
const MaxRenderedSummaryChars : Int32 = 800

///|
/// Wall bound on one search call.
const DefaultTimeoutMs : Int32 = 60_000

///|
/// Input cap matching DeepSeek `/v1/tools/search` (1..=128 Unicode characters).
const MaxQueryChars : Int32 = 128

///|
/// One citeable source parsed out of a `/v1/tools/search` result item.
/// `snippet` prefers DeepSeek's LLM-oriented `summary` and falls back to the
/// shorter `snippet` when `summary` is absent or blank.
priv struct WebSource {
  url : String
  title : String?
  snippet : String?
  published_at : String?
}

///|
/// Normalized search outcome: sources already deduped and cut to the result
/// cap, plus whether that cut dropped anything.
priv struct SearchOutcome {
  sources : Array[WebSource]
  truncated : Bool
}

///|
/// A search failure with a clean model-facing message (no source-location
/// prefix), surfaced through the tool-error path.
priv suberror SearchFailure {
  SearchFailure(String)
}

///|
impl Show for SearchFailure with fn output(
  self : SearchFailure,
  logger : &Logger,
) -> Unit {
  let SearchFailure(message) = self
  logger.write_string(message)
}

///|
/// Tool definition for `web_search`: search the web through DeepSeek's
/// `/v1/tools/search` API (or a compatible proxy endpoint) and return a
/// bounded, citeable source list.
///
/// ## Arguments
/// - `query` (string, required): concise search query; non-blank, at most
///   `MaxQueryChars` Unicode characters. Supports `site:`, `-site:`, and quoted
///   phrases.
///
/// ## Result
/// - `Respond` with a markdown source list (`- [title](url) — summary
///   (published)`), a refine-the-query note when the result cap dropped
///   sources, and a standing cite-your-sources instruction.
/// - Malformed arguments, provider errors, and timeouts produce
///   `Respond(is_error=true)` so the model can rephrase or move on — a failed
///   search never breaks the turn.
pub fn definition(
  api_key~ : String,
  search_url~ : String = DefaultSearchUrl,
  max_results~ : Int32 = DefaultMaxResults,
  timeout_ms~ : Int32 = DefaultTimeoutMs,
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    program_callable=true,
    name="web_search",
    concurrent_safe=true,
    description=(
      #|Search the web for current information. Returns a list of source URLs with titles and summaries. Use it when the answer may have changed since your training data or lives outside this workspace — current releases, external documentation, error messages you do not recognize. Keep each `query` concise (at most 128 characters; supports `site:`, `-site:`, and quoted phrases). Independent questions? Issue SEVERAL web_search calls in the same step — they run concurrently. Cite relevant sources using numbered Markdown footnotes: put [^1] after the supported claim and [^1]: [Source title](URL) at the end. Reuse a number for the same source and location. Cite only sources that support the claim.
    ),
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "query": {
          "type": "string",
          "description": "Concise search query (1–128 characters; supports site:, -site:, and quotes).",
        },
      },
      "required": ["query"],
      "additionalProperties": false,
    }),
    execute=Async(arguments => {
      execute(api_key, search_url, max_results, timeout_ms, arguments)
    }),
  )
}

///|
fn unicode_char_count(text : String) -> Int32 {
  let mut count = 0
  for _ in text {
    count += 1
  }
  count
}

///|
async fn execute(
  api_key : String,
  search_url : String,
  max_results : Int32,
  timeout_ms : Int32,
  arguments : Json,
) -> @agent_tool.ToolAction {
  guard arguments is { "query": String(raw_query), .. } && !raw_query.is_blank() else {
    return @agent_tool.respond(
      "error: web_search requires a non-empty string `query`",
      is_error=true,
    )
  }
  let query = raw_query.trim().to_owned()
  guard unicode_char_count(query) <= MaxQueryChars else {
    return @agent_tool.respond(
      "error: web_search query exceeds \{MaxQueryChars} chars — use concise search keywords",
      is_error=true,
    )
  }
  let outcome = perform_search(
    api_key~,
    search_url~,
    max_results~,
    timeout_ms~,
    query,
  ) catch {
    error =>
      return @agent_tool.respond(
        "error: web_search failed: \{error}",
        is_error=true,
        brief=failure_brief(query),
      )
  }
  @agent_tool.respond(
    format_output(outcome),
    data=outcome.to_data(),
    brief=success_brief(query, outcome.sources.length()),
  )
}

///|
/// Briefs cap the query segment FIRST (well under `brief_line`'s overall
/// 72-char cap), so the discriminating suffix — `· N source(s)` vs `(failed)`
/// — survives for long queries instead of both briefs truncating identically.
fn success_brief(query : String, count : Int32) -> String {
  let capped = @agent_tool.brief_line(query, limit=40)
  @agent_tool.brief_line("web_search \{capped} · \{count} source(s)")
}

///|
fn failure_brief(query : String) -> String {
  let capped = @agent_tool.brief_line(query, limit=40)
  @agent_tool.brief_line("web_search \{capped} (failed)")
}

///|
/// Escape the square brackets markdown link labels delimit, so a
/// provider-controlled title cannot break the `[label](url)` shape.
fn markdown_label(text : String) -> String {
  text.replace_all(old="[", new="\\[").replace_all(old="]", new="\\]")
}

///|
/// One search: POST to DeepSeek's `/v1/tools/search` (or a compatible proxy),
/// bounded by `timeout_ms`, and map the response to a normalized outcome.
async fn perform_search(
  api_key~ : String,
  search_url~ : String,
  max_results~ : Int32,
  timeout_ms~ : Int32,
  query : String,
) -> SearchOutcome {
  // Request one extra item when below the API ceiling so we can tell whether
  // more results existed beyond `max_results` and set `truncated` accurately.
  let capped_max = Int32::max(1, max_results)
  let request_count = Int32::min(capped_max + 1, MaxApiCount)
  let body : Json = { "query": Json(query), "count": Json(request_count) }
  let attempt = () => {
    @http.post_text(search_url, body.stringify(), headers={
      "Content-Type": "application/json",
      "Authorization": "Bearer \{api_key}",
    })
  }
  guard @async.with_timeout_opt(timeout_ms, attempt)
    is Some((resp, response_body)) else {
    raise SearchFailure("web search timed out after \{timeout_ms}ms")
  }
  let text = response_body.text()
  guard resp.code >= 200 && resp.code < 300 else {
    raise SearchFailure(
      "DeepSeek search API error \{resp.code}: \{error_detail(text)}",
    )
  }
  let payload = @json.parse(text) catch {
    _ => raise SearchFailure("DeepSeek search response is not JSON")
  }
  parse_search_response(payload, max_results=capped_max)
}

///|
/// Best-effort human message from an error body: the nested `error.message`
/// (or flat `error`/`message` string) when present, else the raw body capped
/// to one short line — gateways return HTML pages that must not flood the
/// transcript.
fn error_detail(text : String) -> String {
  let parsed = @json.parse(text) catch {
    _ => return @agent_tool.brief_line(text, limit=200)
  }
  match parsed {
    { "error": { "message": String(message), .. }, .. } => message
    { "error": String(message), .. } => message
    { "message": String(message), .. } => message
    _ => @agent_tool.brief_line(text, limit=200)
  }
}

///|
/// Trim an RFC 3339 timestamp (`YYYY-MM-DDTHH:MM:SS...`) down to its calendar
/// date for concise display; leave non-ISO date strings untouched.
fn normalize_published_at(raw : String) -> String {
  let trimmed = raw.trim().to_owned()
  if trimmed.length() >= 10 &&
    trimmed =~ (re"^[0-9]{4}-[0-9]{2}-[0-9]{2}T", before~) &&
    before.is_empty() {
    trimmed[:10].to_owned()
  } else {
    trimmed
  }
}

///|
/// Map a DeepSeek `/v1/tools/search` JSON response (`{ "results": [...] }`) to
/// a normalized outcome. Prefers each item's LLM-oriented `summary` and falls
/// back to `snippet`, dedupes by URL, and cuts to `max_results`.
fn parse_search_response(
  payload : Json,
  max_results~ : Int32,
) -> SearchOutcome raise {
  guard payload is { "results": Array(items), .. } else {
    raise SearchFailure("DeepSeek search response has no results array")
  }
  let sources : Array[WebSource] = []
  let mut dropped = false
  for item in items {
    guard item is { "url": String(raw_url), .. } && !raw_url.is_blank() else {
      continue
    }
    let url = raw_url.trim().to_owned()
    if sources.any(source => source.url == url) {
      continue
    }
    if sources.length() >= max_results {
      dropped = true
      continue
    }
    let title = match item {
      { "title": String(title), .. } if !title.is_blank() => Some(title)
      _ => None
    }
    let summary = match item {
      { "summary": String(summary), .. } if !summary.is_blank() => Some(summary)
      _ => None
    }
    let snippet = match summary {
      Some(_) => summary
      None =>
        match item {
          { "snippet": String(snippet), .. } if !snippet.is_blank() =>
            Some(snippet)
          _ => None
        }
    }
    let published_at = match item {
      { "date": String(date), .. } if !date.is_blank() =>
        Some(normalize_published_at(date))
      _ => None
    }
    sources.push({ url, title, snippet, published_at, })
  }
  { sources, truncated: dropped, }
}

///|
/// Format a search outcome as one model-facing text block: a markdown source
/// list with summary and date metadata (or `No results found.`), a
/// refine-the-query note when truncated, and a standing cite-your-sources
/// instruction.
fn format_output(outcome : SearchOutcome) -> String {
  let parts : Array[String] = []
  if outcome.sources.length() > 0 {
    let lines = [
      for source in outcome.sources => {
        // Provider-controlled text: collapse to one line and cap each field
        // (only the source COUNT is bounded upstream), and escape the square
        // brackets markdown link labels delimit — otherwise a title or
        // excerpt can break the `- [label](url) — meta` line shape or flood
        // the transcript.
        let label = markdown_label(
          match source.title {
            Some(title) => @agent_tool.brief_line(title, limit=120)
            None => host_label(source.url)
          },
        )
        let meta : Array[String] = []
        if source.snippet is Some(snippet) {
          meta.push(
            @agent_tool.brief_line(snippet, limit=MaxRenderedSummaryChars),
          )
        }
        if source.published_at is Some(published) {
          let capped = @agent_tool.brief_line(published, limit=40)
          meta.push("(\{capped})")
        }
        let suffix = if meta.length() > 0 {
          " — \{meta.join(" ")}"
        } else {
          ""
        }
        "- [\{label}](\{source.url})\{suffix}"
      }
    ]
    parts.push("Sources:\n\{lines.join("\n")}")
  } else {
    parts.push("No results found.")
  }
  if outcome.truncated {
    parts.push(
      "(Showing the first \{outcome.sources.length()} sources. Refine the query for more.)",
    )
  }
  parts.push(
    "Cite the relevant URLs above with numbered footnotes: claim[^1], then [^1]: [Title](URL) at the end. Reuse numbers for repeated sources.",
  )
  parts.join("\n\n")
}

///|
/// Display label for a title-less source: the URL's hostname (scheme,
/// userinfo, port, and path stripped), or the raw URL when it does not parse
/// as one — never let a malformed provider URL throw out of pure formatting.
fn host_label(url : String) -> String {
  guard url =~ (re"^[A-Za-z][A-Za-z0-9+.\-]*://", after~) else { return url }
  let mut authority = after
  // Path/query/fragment start at the first delimiter; userinfo ends at the
  // first `@` (a host cannot contain one); the port starts at the first `:`
  // of what remains. Each step narrows the view, so the order matters.
  if authority =~ (re"[/?#]", before~) {
    authority = before
  }
  if authority =~ (re"@", after~) {
    authority = after
  }
  // A bracketed IPv6 literal is the whole host; the port (if any) follows the
  // closing bracket, so the first-`:` port strip below must not see it.
  if authority =~ (re"^\[", after~) {
    guard after =~ (re"\]", before~) else { return url }
    return "[\{before}]"
  }
  if authority =~ (re":", before~) {
    authority = before
  }
  if authority.is_empty() {
    url
  } else {
    authority.to_owned()
  }
}

///|
test "host_label extracts the hostname and falls back to the raw string" {
  assert_eq(host_label("https://example.com/a/b?q=1"), "example.com")
  assert_eq(host_label("https://user:pw@example.org:8443/x"), "example.org")
  assert_eq(host_label("http://localhost:8080"), "localhost")
  assert_eq(host_label("not a url"), "not a url")
  assert_eq(host_label("https:///path"), "https:///path")
}

///|
test "parse_search_response treats a missing results array as a provider error" {
  let _ = parse_search_response(
    { "content": [{ "type": "text", "text": "just prose" }] },
    max_results=8,
  ) catch {
    error => {
      assert_true("\{error}".contains("no results array"))
      return
    }
  }
  fail("expected the parse to raise")
}

///|
test "format_output renders the empty outcome as no results" {
  let rendered = format_output({ sources: [], truncated: false, })
  assert_true(rendered.contains("No results found."))
}

///|
test "error_detail extracts the provider message and caps raw bodies" {
  assert_eq(
    error_detail("{\"error\":{\"type\":\"auth\",\"message\":\"invalid key\"}}"),
    "invalid key",
  )
  assert_eq(error_detail("{\"error\":\"flat message\"}"), "flat message")
  let capped = error_detail("<html>" + "x".repeat(400) + "</html>")
  assert_true(capped.length() <= 201)
  assert_true(capped.has_suffix("…"))
}

///|
test "parse_search_response handles an empty results array cleanly" {
  let outcome = parse_search_response({ "results": [] }, max_results=8)
  assert_eq(outcome.sources.length(), 0)
  assert_false(outcome.truncated)
}

///|
test "parse_search_response prefers summary and falls back to snippet" {
  let outcome = parse_search_response(
    {
      "results": [
        {
          "url": "https://example.com/a",
          "title": "A",
          "summary": "Long summary for model",
          "snippet": "Short snippet",
          "date": "2026-11-25T16:00:00+00:00",
        },
        {
          "url": "https://example.com/b",
          "title": "B",
          "summary": "   ",
          "snippet": "Fallback snippet",
          "date": "November 2026",
        },
      ],
    },
    max_results=8,
  )
  assert_eq(outcome.sources.length(), 2)
  assert_eq(outcome.sources[0].snippet, Some("Long summary for model"))
  assert_eq(outcome.sources[0].published_at, Some("2026-11-25"))
  assert_eq(outcome.sources[1].snippet, Some("Fallback snippet"))
  assert_eq(outcome.sources[1].published_at, Some("November 2026"))
}

///|
test "host_label keeps bracketed IPv6 hosts whole" {
  assert_eq(host_label("https://[::1]:8080/x"), "[::1]")
  assert_eq(host_label("http://[2001:db8::1]/path"), "[2001:db8::1]")
  assert_eq(host_label("https://[broken"), "https://[broken")
}

///|
test "format_output collapses, caps, and escapes provider text" {
  let outcome : SearchOutcome = {
    sources: [
      {
        url: "https://example.com/a",
        title: Some("Release [v2.0] notes"),
        snippet: Some("line one\nline two"),
        published_at: None,
      },
    ],
    truncated: false,
  }
  let rendered = format_output(outcome)
  assert_true(
    rendered.contains(
      "- [Release \\[v2.0\\] notes](https://example.com/a) — line one line two",
    ),
  )
}

///|
test "format_output caps runaway summaries" {
  let outcome : SearchOutcome = {
    sources: [
      {
        url: "https://example.com/a",
        title: None,
        snippet: Some("s".repeat(1500)),
        published_at: None,
      },
    ],
    truncated: false,
  }
  let rendered = format_output(outcome)
  // The 800-char field cap (plus ellipsis) keeps the whole render bounded.
  assert_true(rendered.length() < 1100)
  assert_true(rendered.contains("…"))
}

///|
test "success and failure briefs stay distinguishable for long queries" {
  let long_query = "q".repeat(80)
  let ok = success_brief(long_query, 8)
  let bad = failure_brief(long_query)
  assert_true(ok != bad)
  assert_true(ok.contains("source(s)"))
  assert_true(bad.contains("(failed)"))
}
