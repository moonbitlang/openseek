# viz_app — the session visualizer frontend

The browser half of the OpenSeek session visualizer: a
[rabbita](https://github.com/moonbit-community/rabbita) (Elm-architecture)
single-page app, compiled to JavaScript and served by the `inspect` server at
`GET /viz_app.js`. `web/index.html` is the shell that loads the bundle and
provides the `#app` mount point. See `viz/README.mbt.md` for the whole-picture
tour of the three viz pieces and the full run recipe.

## A separate module on purpose

This directory is its own module (`moonbitlang/openseek-viz-app`, a `moon.work`
member), not a package of `moonbitlang/openseek`:

- it keeps the `moonbit-community/rabbita` DOM framework out of the main
  module's dependency set;
- it is js-only (`supported_targets = "js"`), unlike the rest of the
  workspace;
- nothing imports it — the only contract with the rest of the repo is the
  compiled bundle.

The consequence: a plain `moon build` does **not** produce the bundle. Build it
explicitly:

```bash
moon build cmd/viz_app --target js
```

The `inspect` server auto-locates the output under
`_build/js/{release,debug}/build/cmd/viz_app/viz_app.js` (or takes an explicit
`--bundle` path); if the bundle is missing it serves a 404 telling you to run
the command above.

## Structure

For the full end-to-end Trajectory View design (including Desktop loopback
serving and `trajectory` internals), see
[docs/trajectory-view.md](../../docs/trajectory-view.md).

The app's files:

- `main.mbt` — mounts the app, hydrates embedded `#t=` traces, fetches session
  listings/trajectories, and installs keyboard, hash, and scroll listeners.
- `app.mbt` — the TEA loop (`Model` / `Msg` / `update` / `view`), filter/zoom
  state, and `extern "js"` DOM glue.
- `trajectory_view.mbt` — the run waterfall UI: stat cards, two-column
  `ACTIVITY` strip, filter/zoom toolbar, two-column `BUSY` waterfall rows,
  structured hover cards, and layout cache.
- `trajectory_decode_js.mbt` — direct JS-to-MoonBit decoder for trajectory and
  lazy-turn payloads.
- `job_log.mbt` — inline paged reader for `/api/sessions/<key>/jobs/<job>` in
  CLI `inspect` mode.

## Trajectory View: Functional Design

- **Header & `ACTIVITY` strip**: Top stat cards summarize wall duration, agents
  & median turn time, `% of busy` for model/tools, waiting time, tokens, and
  errors. Directly below, a two-column `ACTIVITY` band places metadata and the
  `LLM call` / `Tool call` / `Error` legend on the left and a stacked histogram
  on the right, with error diamonds sitting directly above each failing bar's
  peak and rounded pills marking legible folded idle stretches.
- **Filtering & zooming**: Supports `Turns folded` / `Turns unfolded` (latest
  turn open by default), `Key steps` / `All steps`, `Idle folded` / `Idle at
  scale`, `Failures`, clickable kind legend filters, and trailing window zooms
  (`Fit | 3h | 1h | 15m`).
- **Two-column `BUSY` waterfall**: Row durations align right under `BUSY` on the
  left column while the timeline fills the right column. Root turns keep full
  `Turn N` labels; child-session turns use a compact `S1` badge inline so row
  width goes to the task summary, and show full `Sub-turn 1`, `role`, and `task`
  on hover. Background job rows offer `▸ .out` under CLI `inspect` or `Jobs ↗`
  under OpenSeek Desktop. Opening directly on `#t=` hides the session sidebar by
  default (`Show sessions` reveals it).

## Trajectory View: Performance Optimizations

- **On-demand historical turns**: In live mode on large runs, initial fetch uses
  `?lazy=1` (skeleton + latest turn + precomputed `lazy_summary`) and expands
  older turns lazily via `?turn=<id>`.
- **Direct JS decoding**: `trajectory_decode_js.mbt` reads `JSON.parse` output
  directly into MoonBit structs without allocating an intermediate `Json` AST.
- **Synchronous standalone hydration**: `main.mbt` hydrates embedded
  `window.__OPENSEEK_DATA__` before the first frame so background tabs never
  stall on a loading paint.
- **Layout memoization & virtualization**: `TrajectoryLayoutCache` caches
  filtered rows, axes, ticks, activity buckets, and turn summaries across scroll
  and hover events; runs exceeding `WaterfallVirtualThreshold` (120 rows)
  virtualize the row list and deduplicate collapsed envelope ticks/diamonds at
  `0.1%` resolution.

Everything is private. The parse + render logic (session text → typed events →
`@html.Html`) lives in the `viz` package. Its parsing and projection rules are
tested headlessly; this package is the browser shell that mounts the resulting
HTML and owns state, fetching, and DOM wiring. Run `just test-browser` from
this directory to build the bundle and use Playwright to verify the mounted
cards, mode and argument toggles, filters, dropped files, URL/scroll restore,
keyboard shortcuts, standalone embedded data, and theme behavior in Chromium.
The repository root exposes the same command as `just viz-test-browser`.

## Data sources

The same `Model` is fed from three places:

1. **Live server** — the read-only JSON API (`/api/sessions` listing,
   `/api/sessions/<key>` envelope, `/api/trajectory/<root>` waterfall—with
   optional `?lazy=1&expand=...` initial skeleton pruning and `?turn=<id>`
   on-demand turn expansion—and `/api/sessions/<key>/jobs/<job>` for one job's
   output), served by both CLI `inspect` and the desktop app's loopback
   trajectory bridge (`session.trajectory`). Fetch results carry the session id
   they were issued for, so a slow response for a session the user already left
   is discarded instead of clobbering the pane.
2. **Standalone export** — Desktop **Export conversation → Download** and CLI
   `inspect --export` bake API responses into `window.__OPENSEEK_DATA__`;
   `fetch_text` consults that embedded map first, so an exported page answers its
   own requests with no server behind it. An export carries session logs and run
   waterfalls, not job outputs, so the waterfall of an archive offers no `.out`
   button rather than one that would fail on click.
3. **Drag and drop** — a session `.jsonl` dropped anywhere in the window is
   read and rendered entirely client-side; nothing is uploaded.

## URL hash as restorable state

- `s=` — the selected session. Subrun chips are plain `#s=<child id>` anchors;
  a `hashchange` listener turns them into selections. App-initiated hash
  writes use `replaceState`, which never fires `hashchange`, so navigation
  cannot loop.
- `t=` — the run whose waterfall is open (a session id, usually the run's
  root). The page replaces the session pane rather than nesting in it, so it
  survives a selection change; selecting a session in the sidebar leaves it.
- `v=` — the view mode (`raw` | `model`). An explicit value wins over the
  defaults: a standalone export opens on the raw log, the live viewer on the
  model view.
- `seq=` — the scroll position, maintained by a rAF-throttled scrollspy and
  restored on refresh; scrubber segments jump to their step.

## Keyboard shortcuts

`n` / `p` jump to the next / previous failure, `u` unfolds the current card.
Text-entry targets and modified keys are left alone.

## Theme

Light / Dark / System, applied by setting `data-theme` on `<html>`. `System`
defers to the OS through the stylesheet's `prefers-color-scheme` query, so it
tracks live OS changes without a listener.
