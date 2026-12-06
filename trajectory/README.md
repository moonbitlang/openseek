# trajectory — Run Execution Timeline & Waterfall Layout

Pure MoonBit package that folds append-only `.jsonl` session transcripts and
optional lightweight job records into a single-axis execution timeline
(`Trajectory`), dependency-aware critical path, and percent-positioned
waterfall rows (`WaterfallRow`).

For the end-to-end architecture across Desktop, `inspect`, and `cmd/viz_app`,
see [docs/trajectory-view.md](../docs/trajectory-view.md).

## Package Map

- `types.mbt` — Core types (`Trajectory`, `TrajectorySession`, `TrajectorySpan`,
  `SpanKind`, `SpanStatus`, `TimeAxis`, `AxisTick`, `ActivityBucket`,
  `WaterfallRow`, `JobMetadata`).
- `parse.mbt` — Reads `.jsonl` logs into `ParsedSessionLog` events and extracts
  child session references.
- `session.mbt` — Projects one session into ordered spans, computes TTFB
  (`first_token_at_ms - started_at_ms`), classifies `StreamRetry` and failure
  reasons, and pairs tool/`.mbtx`/PTC calls.
- `tools.mbt` — Handles tool/PTC span lifecycle, background job extraction, and
  delegation `role`/`task` extraction from spawning tool arguments.
- `tree.mbt` & `build.mbt` — Discovers descendant sessions via BFS, mounts child
  lanes (`tool_result` → `time_window` → `run_span`), resolves child task titles
  (skipping permission boilerplate), and computes stats & critical path.
- `layout.mbt` — Computes linear or idle-folded `TimeAxis` (`time_axis`,
  `time_axis_window`), trailing window filtering (`spans_in_window`),
  non-overlapping busy duration (`busy_duration_ms`), activity buckets
  (`activity_on`), and collision-culled ticks (`axis_ticks`).
- `json.mbt` — Full JSON serialization (`to_json`, `schema_version: 1`) plus
  compact viewer & lazy subtree serializers (`to_viewer_json`,
  `to_lazy_viewer_json`, `turn_subtree_viewer_json`).

## Functional Design

1. **Non-linear idle folding & zooming**: `time_axis(..., compress=true)`
   collapses idle stretches into bounded slots (`TimeAxis.gaps`) so multi-day
   sessions stay legible; `time_axis_window` clips the axis to a trailing window
   (e.g. `3h`, `1h`, `15m`) for local inspection.
2. **Accurate busy time & provenance**: `busy_duration_ms` merges overlapping
   leaf intervals so parallel work is counted once. Background jobs track
   provenance (`JobMetadata` vs. `wait_estimated`), `unwaited` flags, and
   `slack_ms`.
3. **Readable sub-agent attribution**: Child sessions inherit delegated `role`
   and `task` from their spawning call (or first meaningful prompt / parent
   script description), falling back to `sub-run N` only when no context exists.

## Performance Optimizations

1. **Lazy skeleton payloads**: `to_lazy_viewer_json` sends only the run
   skeleton, the latest turn's subtree, and a precomputed `lazy_summary` so
   initial load stays small; `turn_subtree_viewer_json` slices individual folded
   turns on demand.
2. **Viewer metadata whitelisting**: `viewer_span_metadata` retains only
   viewer-rendered metadata keys (`brief`, `prompt`, `role`, `task`, `timing`,
   `ttfb_ms`, retry/failure/slack/unwaited) and trims long strings to 200 chars,
   dropping multi-MiB tool argument blobs.
3. **Fast gap lookup**: `in_folded_gap` uses binary search over sorted gaps
   during axis mapping and tick generation.
