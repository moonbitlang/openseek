# Web Search Tool

`web_search` searches the web for current information and returns a bounded,
citeable source list. The model passes one concise `query` string (1–128
Unicode characters; supports `site:`, `-site:`, and quoted phrases); the result
is a markdown list of sources (`- [title](url) — summary (published)`), a
refine-the-query note when the result cap dropped sources, and a standing
instruction to cite relevant URLs with numbered Markdown footnotes. The answer
places `[^1]` beside a supported claim and defines `[^1]: [Source title](URL)`
at the end, reusing the number for repeated references to the same source.

## Design Rationale

The backend is **DeepSeek's standalone Search API**
(`POST https://api.deepseek.com/v1/tools/search`, or a compatible proxy
configured via `OPENSEEK_WEB_SEARCH_URL` / `--web-search-url`, such as the
MoonBit 365 proxy `/v1/deepseek/tools/search`). Each call hits the search
endpoint directly without running an auxiliary model turn, returning structured
`results[]` items with `title`, `url`, `date`, LLM-oriented `summary`, and
short `snippet`.

Each item populates `snippet` from `summary` when non-blank, falling back to
`snippet`, preserving the structured `data` shape (`{ sources, truncated }`).
Sources are deduped by URL and cut to a consumer-owned result cap (default 8)
— the model just asks a question; the product controls how much context comes
back.

Failure is graceful by contract: provider errors, timeouts, and malformed
arguments come back as `is_error` tool results the model can react to — a
failed search never breaks the turn.

## Registration

The tool is registered through the `extra_tools` seam in `internal/openseek`
rather than the standard registry:

- When an explicit `--web-search-url` / `OPENSEEK_WEB_SEARCH_URL` is configured
  (e.g. by the MoonBit 365 provider), DeepSeek runs reuse the turn's own
  credential against that endpoint.
- Without an explicit search URL, a custom `--api-url` disables `web_search` so
  a third-party gateway credential is never sent to `api.deepseek.com`.
- On official endpoints (`--api-url` unset), a DeepSeek-model run reuses the
  turn's own key, any other provider needs the dedicated
  `--deepseek-api-key`/`$DEEPSEEK` credential, and a run with neither simply
  does not expose the tool.
