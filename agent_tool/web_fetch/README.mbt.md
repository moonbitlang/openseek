# Web Fetch Tool

`web_fetch` fetches a public web page and returns its bounded Markdown content.
The model passes one public `http://` or `https://` `url`; the result carries an
untrusted-content notice, the URL (and optional page title), the Markdown body,
a truncation notice when the character cap dropped trailing content, and a
standing instruction to cite the URL with a numbered Markdown footnote when
using its content.

## Design Rationale

The backend is **DeepSeek's standalone Fetch API**
(`POST https://api.deepseek.com/v1/tools/fetch`, or a compatible proxy
configured via `OPENSEEK_WEB_FETCH_URL`). Each call hits the fetch endpoint
directly without running an auxiliary model turn, returning JSON with page
Markdown `content` (and optional `title`).

Output is cut to a consumer-owned Unicode character cap (default 20,000) so both
direct tool calls and PTC program replies stay well below their respective
transcript and wire size limits. Structured `data` carries
`{ url, content, truncated, title? }`.

Failure is graceful by contract: provider errors, timeouts, and invalid URLs
come back as `is_error` tool results the model can react to — a failed fetch
never breaks the turn.

## Registration

The tool is registered through the `extra_tools` seam in `internal/openseek`
using the same credential and endpoint gate as `web_search`:

- When an explicit `OPENSEEK_WEB_FETCH_URL` is configured, DeepSeek runs reuse
  the turn's own credential against that endpoint (and non-DeepSeek runs fall
  back to `--deepseek-api-key`/`$DEEPSEEK`).
- Without an explicit fetch URL, a custom `--api-url` disables `web_fetch` so
  a third-party gateway credential is never sent to `api.deepseek.com`.
- On official endpoints (`--api-url` unset), a DeepSeek-model run reuses the
  turn's own key, any other provider needs the dedicated
  `--deepseek-api-key`/`$DEEPSEEK` credential, and a run with neither simply
  does not expose the tool.
