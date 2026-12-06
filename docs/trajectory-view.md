# Trajectory View — Design Overview

> **TL;DR:** Trajectory View folds a multi-agent run's scattered `.jsonl` session logs and background job metadata into a single causal waterfall timeline. It reveals **where wall-clock time went, who spawned whom, and what blocked what**—with minimal write-path overhead and strict read-only safety.

---

## 1. The Problem: Transcripts Flatten Concurrency

A single-agent session is a conversation; a multi-agent run is a **distributed execution tree**.

Reading `.jsonl` transcripts sequentially breaks down in three ways:
1. **Lost causality:** A parent spawns three sub-agents in parallel, each writing to its own file. Linear logs cannot show concurrency or which step triggered which child.
2. **Opaque orchestration:** Workflow scripts (`.mbtx`) invoke host tools and nested sub-agents inside a single script call. Without unfolding those nested calls, a 40-second bottleneck looks like a single black box.
3. **Distorted time:** Discrete log events record timestamps, not durations. Worse, overlapping background jobs and blocking `job_wait` calls make it impossible to separate active model/tool work from idle waiting.

### Three Design Invariants

1. **Fold at read time; write only what cannot be reconstructed.**
   If a relationship or duration already exists in durable logs, compute it when rendering. The write path adds only minimal telemetry—LLM request start and first-token timestamps (`started_at_ms`, `first_token_at_ms`), nested PTC call bounds, and pre-delta `StreamRetry` summaries (recorded only when retries occur)—so legacy logs render cleanly with zero migration.
2. **One pure core, three delivery forms.**
   A single pure folding-and-layout engine (`trajectory`) powers the live HTTP service (hosted by CLI `inspect` or OpenSeek Desktop's loopback bridge), self-contained HTML offline exports, and headless structured JSON exports (`inspect --export <path> --export-format json`, `schema_version: 1`). All three agree on every span and metric.
3. **Read in the browser, mutate in the host.**
   Observation tools never write locks or state into active session directories. Viewing trajectories and tailing `.out` job logs stay strictly read-only in the browser; stopping or managing jobs remains in OpenSeek Desktop.

---

## 2. System Architecture

```mermaid
flowchart TB
    subgraph S1["1. Durable Storage (Single Source of Truth)"]
        Jobs["Background Jobs (jobs/*.json & *.out)<br/>Lightweight job metadata + read-only .out logs"]
        Logs["Session Logs (.jsonl)<br/>Append-only events + request & nested-call timestamps"]
    end

    subgraph S2["2. Pure Folding & Layout Core (trajectory)"]
        Fold["Event-to-Span Folder<br/>Points → Intervals · BFS discovery · 3-tier mounting · Role/task attribution"]
        Layout["Timeline & Metrics Engine<br/>Idle folding · Window zoom · Busy union · Critical path · Lazy slicing"]
        Fold --> Layout
    end

    subgraph S3["3. Delivery Channels"]
        Live["Live HTTP Service<br/>Hosts: CLI inspect & Desktop loopback<br/>Stat polling · Lazy turns · Job logs / Jobs ↗"]
        Export["HTML Offline Export<br/>Self-contained HTML (window.__OPENSEEK_DATA__)"]
        JsonExport["Headless JSON Export<br/>Versioned Trajectory JSON (schema_version: 1)"]
    end

    subgraph S4["4. Browser UI (cmd/viz_app + web/index.html)"]
        Waterfall["Trajectory Waterfall<br/>Activity strip · Filters · BUSY alignment · Lazy turns · Inline .out logs"]
        LogView["Session Transcript<br/>Message details & tool payloads · Unified local timezone"]
        Waterfall <-->|"Jump to event (↗) / Return to run timeline"| LogView
    end

    Logs -->|"Read / LRU cache"| Fold
    Jobs -.->|"Optional job timing/status"| Fold
    Jobs -.->|"On-demand 64 KiB byte range"| Live
    Layout --> Live & Export & JsonExport
    Live & Export --> Waterfall
```

---

## 3. Design Principles & Key Decisions

Trajectory View is guided by four core principles that keep timelines truthful, write paths fast, and live viewers self-healing.

### 3.1 Honest Intervals Without Fabricated Precision

Logs record discrete *instants* (when a message was written); debugging requires *intervals* (how long work took and what waited). Two rules prevent the timeline from inventing misleading precision:

- **Never fabricate missing bounds:** Legacy session logs lack start timestamps for older LLM calls or nested PTC steps inside `.mbtx` scripts. Rather than dividing a parent script's duration evenly across child steps—which invents artificial bottlenecks—untimed nested calls render as honest zero-width markers (`timing: "unknown"`), while spans missing request start render as `timing: "missing_start"`. Estimates, retries, yields, and unwaited background jobs surface explicit provenance badges (`est`, `retried ×N`, `yielded`, `unwaited`) so uncertainty is never mistaken for exact measurement.
- **Transport latency & error classification at read time:** Recording only `started_at_ms` and `first_token_at_ms` (reset on stream retry) plus pre-delta retry summaries on `AssistantMessage` enables exact read-time **TTFB** (`first_token_at_ms - started_at_ms`) and normalized retry/failure categorization without migrating older logs.
- **Authoritative job bounds with graceful fallback:** When durable `JobMetadata` (`jobs/<gen>/*.json`) exists on disk, its `started_at_ms`, `finished_at_ms`, and terminal status supply `timing: "exact"` intervals even if `job_wait` ran much later or never ran. When no job store is attached, folding falls back to `job_wait` observations (`timing: "wait_estimated"`). Only valid job IDs (`@wire.valid_job_component`) from structured fields or unquoted handoff lines emit `BackgroundJob` spans, preventing tool stdout that happens to quote logs or JSON fixtures from fabricating phantom running jobs.

### 3.2 Causal Reconstruction Without Write-Path Coupling

Reconstructing *"who spawned whom"* happens purely at read time inside the same store root:

- **BFS discovery across separate session files:** Starting from the root session, `collect_run_inputs` follows child session IDs recorded in tool results (and nested PTC call data) plus legacy `<root>-sr-N` names within the same store directory so identically named sessions from other workspaces never leak in.
- **Three-tier attachment:** Hanging every sub-agent directly under a root `Turn` hides which concurrent script or tool spawned it. `mount_child` attaches each child at the tightest available tier: exact `tool_result`, heuristic `time_window` (preferring delegation/script/wait spans over unrelated leaf reads), or root `run_span` fallback (for orphaned workers predating active turns).

### 3.3 Honest Concurrency Accounting & Scannability

- **Interval unions (`busy_duration_ms` & `waiting_duration_ms`):** Overlapping leaf work and overlapping `BackgroundJob` / `JobWait` intervals are merged before summing, so parallel calls never double-count durations or exceed wall-clock runtime.
- **Dependency-aware critical path & slack:** Critical path traces the widest leaf step (`widest_step_in`) and its ancestor chain alongside zero-slack blocking background jobs awaited via `JobWait -> BackgroundJob` edges (`slack_ms`), highlighting what actually slowed the run down.
- **Readable long-running scales & progressive depth:** Idle gaps collapse by default into bounded slots (with true linear scale one click away in `Idle at scale`), both timeline ticks and session transcripts render in the browser's local timezone (preserving local midnight markers), each main `Turn` row displays its own prompt (`metadata["prompt"]`) rather than repeating the session title, and large runs keep earlier turns and `depth >= 2` nested containers folded so each expanded `Turn` starts with only its immediate child tier open.

### 3.4 Stateless Fingerprint Polling & Safe Desktop Boundaries

- **Fingerprint cursor polling over stateful SSE:** Live servers (`inspect` and Desktop's loopback `TrajectoryServer`) compute a lightweight cursor from participating files' paths, `mtime`, and byte sizes, paired with a bounded LRU parse cache and incremental `.jsonl` tailing (`trajectory_service/cache.mbt`). Unchanged polls return `unchanged` with zero file reads; read failures mark the cursor `-partial` so the next tick self-heals cleanly without maintaining client-side delta reducers.
- **Read in the browser, mutate in the host:** Trajectory views and 64 KiB UTF-8-safe `.out` tailing remain strictly read-only. In Desktop, `Jobs ↗` jumps focus the target job inside the current window dock (`jobs_scope_override` across active, unbegun, archived, and sub-agent sessions) while keeping the Trajectory tab in place so `View timeline` returns without reloading.

### 3.5 Why a Dedicated Core Rather Than Extending `inspect viz`

Existing `inspect viz` (`viz/view.mbt`) is a single-session linear transcript renderer that reads one `.jsonl` file top-to-bottom into standalone HTML. Reusing that pipeline by grafting on extra tabs or DOM widgets could not cover four structural requirements of Trajectory View, which instead motivated splitting a pure modeling core (`trajectory`), a shared HTTP service (`trajectory_service`), a virtualized SPA (`cmd/viz_app`), and thin Desktop integration (`trajectory_bridge.mbt` / `trajectory_server.mbt`):

- **Multi-file execution trees vs. single-file transcripts:** Runs fan out across `.mbtx` workflows, sub-agent `.jsonl` files, and durable `JobMetadata` files (`jobs/<gen>/*.json`). Stitching them requires cross-file BFS discovery, three-tier parent attribution, and strict job ID matching rather than linear message formatting.
- **Interval & critical-path math vs. raw timestamps:** Answering *"what blocked the run?"* requires read-time unioned concurrency intervals (`busy_duration_ms`, `waiting_duration_ms`), `JobWait -> BackgroundJob` dependency edges and `slack_ms`, `widest_step_in` tracing, TTFB/retry diagnostics, and non-linear idle folding—none of which belong in a markdown/HTML transcript formatter.
- **Multi-day scale & live polling:** Long-running agents generate tens of MiB of `.jsonl` logs and massive `.out` job files. Serving them interactively without main-thread freezes or memory blowups requires incremental byte-offset log readers (`agent_session/log/incremental.mbt`), `stat`-fingerprint LRU caching, `?lazy=1` / `?turn=` turn slicing, UTF-8-aligned 64 KiB `.out` paging, and fixed-height virtual scrolling.
- **Shared CLI + Desktop serving without browser workarounds:** Keeping typed `/api/*` routes in `trajectory_service` lets CLI `inspect` and Desktop share one frontend bundle and data contract while Desktop overlays engine lock safety, loopback token auth, dock tab reuse, and bidirectional `Jobs ↗` ↔ `View timeline` jumps. Keeping `viz/view.mbt` focused on full-text transcript inspection avoids destabilizing existing session exports while isolating interactive timeline complexity cleanly.

### 3.6 Key Architectural Trade-offs

| Decision | Rejected Alternative | Chosen Approach | Rationale |
| --- | --- | --- | --- |
| Child ownership | Write parent back-pointers into child headers | Read-time BFS over tool results + `<root>-sr-N` fallback | Zero write-path duplication; compatible with historical logs |
| Step start & retries | Emit transient `TurnStarted` / `StepStarted` / `StreamRetry` events | Store minimal request start, TTFB, retry summary & PTC bounds on existing messages | Keeps append-only `.jsonl` logs compact and replay-safe |
| Live updates | Stateful SSE stream + client delta reducer | `stat`-fingerprint cursor polling + shared incremental LRU cache (`trajectory_service`) | Stateless, self-healing on partial reads, zero reads when idle |
| Host integration | Spawn `inspect` per Desktop tab or write per-click temp HTML files | In-process loopback `TrajectoryServer` sharing `/api/*` with CLI `inspect` | Instant tab reuse, cacheable `/viz_app.js`, live lock-safe `.out` & `Jobs ↗` handoff |

---

## 4. Functional Design

### 4.1 Timeline & Tree Model (`trajectory`)

- **Typed spans**: Every run is projected into `Run`, `Turn`, `LlmCall`, `ToolExec`, `WorkflowScript` (`.mbtx`), `PtcToolCall`, `BackgroundJob`, `JobWait`, and `Milestone` (`Compaction`, `Steer`, `RuntimeNotice`, `ContextYield`, `TurnStart`).
- **Multi-agent tree assembly**: Descendant sessions (`<root>-sr-N` and tool-result `data.session` references) are discovered via BFS and mounted onto their spawning parent using three-tier attribution:
  1. `tool_result` — exact tool or nested PTC call whose result named the child session,
  2. `time_window` — delegation or script span overlapping the child's start,
  3. `run_span` — fallback to the root run span.
- **Sub-agent task attribution**: Instead of leaving child lanes labeled only as `sub-run N`, `mount_child` resolves each child session's `role` and `task` in priority order:
  1. Parent delegation call arguments (`role` / `type_name`, `prompt` / `task` / `description` / `label`),
  2. The child's first non-boilerplate user prompt (skipping permission prompts such as `"A tool asked for permission."`),
  3. The mounting parent step's description (e.g., `mbtx: <description>`),
  4. Generic `sub-run N` fallback.
- **Timing & failure diagnostics**:
  - **TTFB**: `first_token_at_ms - started_at_ms` when exact request start and first-token timestamps exist on `AssistantMessage`.
  - **Retry & failure classification**: Pre-delta `StreamRetry` counts/reasons and terminal errors are classified into structured categories.
  - **Background job provenance**: Optional `JobMetadata` (`jobs/<gen>/*.json`) supplies exact job bounds and status; when absent, bounds fall back to `job_wait` observations (`timing: "wait_estimated"`), alongside `unwaited` and `slack_ms` markers.
  - **Busy duration & critical path**: `busy_duration_ms` merges overlapping leaf-work intervals so parallel calls are not double-counted; `critical_path_ms` traces the dependency-aware longest path.

### 4.2 Waterfall UI & Interactions (`cmd/viz_app` + `web/index.html`)

The browser UI progresses top-to-bottom from macro overview to row-level diagnosis:

1. **Header stat cards**: `DURATION` (wall clock + start/end clock), `AGENTS · TURNS` (with median turn duration), `MODEL` and `TOOLS` (`% of busy`), `WAITING`, `TOKENS`, and `ERRORS`.
2. **Two-column `ACTIVITY` strip** (aligned to the waterfall grid):
   - **Left column**: `ACTIVITY` header, slice/folding/timezone note, and legend (`LLM call`, `Tool call`, `Error`).
   - **Right column**: Stacked call-count histogram with day markers above, start/end clock bounds below, red error diamonds (`◆`) placed directly above each failing bar's peak, and rounded idle-duration pills (`7h`, `18m`) when a folded gap is legible (`>= 2.2%` and `>= 1m`).
3. **Filter & zoom toolbar**:
   - `Turns folded` / `Turns unfolded`: Defaults to keeping only the latest turn (and its ancestors) expanded so long runs stay readable on open.
   - `Key steps` / `All steps`: Enabled by default; hides routine model calls, fast (`<1s`) succeeded tools, and runtime notices while keeping turns, scripts, failures, waits, jobs, and steers visible.
   - `Idle folded` / `Idle at scale`: Switches between non-linear idle folding and linear wall-clock scale.
   - `Failures`: Filters down to failed steps and their ancestor chain (including steps inside collapsed turns).
   - **Clickable kind legend**: Toggles individual span kinds (`turn`, `model`, `tool`, `mbtx`, `ptc`, `job`, `wait`, `milestone`) directly.
   - **Time-window zoom (`Fit | 3h | 1h | 15m`)**: Clips the axis to a trailing window via `time_axis_window` and `spans_in_window`.
4. **Two-column `BUSY` waterfall**:
   - **Left column** (`minmax(320px, 42%)`): Tree indent, fold toggle, lane role glyph (`◆` main / `◇` sub-agent), span dot, name, task caption, status chips (`retried`, `yielded`, `unwaited`, `est`), job action, and right-aligned row duration under `BUSY`.
     - Root turns always preserve full `Turn N` labels (`flex: none`).
     - Child-session turns render a compact `S1` badge inline so horizontal space goes to the task summary, while their hover card shows full `Sub-turn 1`, `role`, `task`, and `prompt` (deduplicated against `task`).
     - Hovering a row reveals `↗` to jump to the exact event in the session log.
   - **Right column** (`1fr`): Full-width timeline track with dated hairline grid (`axis_ticks` collision culling preserving day boundaries), end hairline, envelope ticks, and failure diamonds (`◆`) on `Run` / `Turn` envelopes.

### 4.3 Delivery Modes

All trajectory outputs converge on three orthogonal forms:

| Delivery Form | Host / Transport | Live Refresh | Job Outputs | Primary Use Case |
| --- | --- | --- | --- | --- |
| **Live HTTP Service** | Shared `/api/*` protocol hosted by CLI `inspect` or Desktop loopback (`TrajectoryServer`) | Yes (`watch` / stat polling) | CLI: inline `▸ .out` 64 KiB paging; Desktop: `Jobs ↗` native dock jump | Interactive real-time debugging in Desktop or terminal |
| **Offline HTML Export** | Single self-contained HTML (`window.__OPENSEEK_DATA__`) via `Export → Download` / `inspect --export` | No (static snapshot) | Not embedded (hides `.out` button) | Sharing, PR attachments, and self-contained archival |
| **Headless JSON** | Versioned `Trajectory` JSON (`inspect --export <path> --export-format json`, `schema_version: 1`) | No (point-in-time) | Optional `JobMetadata` bounds | CI metrics, scripting, and automated analysis |

#### Why Two Live HTTP Hosts (`CLI inspect` and `Desktop TrajectoryServer`) Coexist

Both live entry points speak the same `/api/*` protocol and delegate server logic—bounded LRU `.jsonl` caching (`trajectory_service/cache.mbt`), incremental log tailing (`agent_session/log/incremental.mbt`), file-stamp fingerprinting, lazy `?turn=` slicing (`trajectory_service/run.mbt`), and UTF-8-aligned 64 KiB `.out` paging (`trajectory_service/jobs.mbt`)—to the shared `trajectory_service` package. Keeping both thin hosts avoids duplicating backend logic while serving distinct runtime environments:

- **Why keep CLI `inspect`:**
  - **Headless / no-GUI environments:** Supports terminal `--watch`, remote SSH debugging, and CI/scripted `--export` (`--export-format json` / standalone HTML) without depending on the Desktop GUI binary.
  - **Standalone frontend host:** Serves `cmd/viz_app` directly for local frontend development and Playwright E2E testing (`cmd/viz_app/e2e`).
- **Why keep Desktop `TrajectoryServer`:**
  - **Direct `EngineManager` integration:** Reads live sessions in-process under `session_record` shared locks (`begin_record_read`), reads active `jobs_engine` state, and enforces the `TrajectoryTarget` target allowlist and request checks (`TrajectoryServer::request_allowed`) without spawning or supervising an external `inspect` subprocess.
  - **Native Desktop UX:** Reuses built-in browser tabs via loopback HTTP (`/viz_app.js`, `#t=<session>`) and handles native `Jobs ↗` dock navigation through `/api/desktop/open_job`.

---

## 5. Performance Optimizations

Multi-day sessions can exceed 50 MiB of raw `.jsonl` logs and 10,000+ spans. Performance work stays strictly separated from timeline semantics and spans four layers:

### 5.1 On-Demand Subtree Loading (`?lazy=1` & `?turn=`)
- **Problem**: Sending every historical turn's thousands of leaf spans on first load bloats payload size and parse time even though historical turns start folded.
- **Solution**: On large multi-turn runs, `to_lazy_viewer_json` returns only the run skeleton (all turns), the latest turn's full subtree, and a precomputed `lazy_summary` (busy segments, activity buckets, failure/wait totals, and per-turn tooltip breakdowns). Clicking a folded historical turn fetches just its subtree via `?turn=<turn_id>` (`turn_subtree_viewer_json`) and merges it in place.

### 5.2 Payload Trimming & Metadata Whitelisting
- **Problem**: Raw tool `arguments` and verbose notices can multiply JSON size by 10× while never being rendered by the waterfall.
- **Solution**:
  - `viewer_span_metadata` (`trajectory/json.mbt`) keeps only viewer-rendered keys (`brief`, `prompt`, `role`, `task`, `timing`, `ttfb_ms`, retry/failure fields, `slack_ms`, `unwaited`) and caps long text fields at 200 chars.
  - Background job `.out` files are completely excluded from trajectory builds and exports; CLI `inspect` reads them lazily in 64 KiB UTF-8-safe tail pages by byte offset.

### 5.3 Server-Side Incremental Caching & Loopback Reuse
- **Problem**: Re-parsing unchanged `.jsonl` files on every poll or rewriting multi-MiB temporary HTML files on every Desktop click stalls the UI.
- **Solution**:
  - Live endpoints delegate log caching, incremental parsing, cursor fingerprinting, and 64 KiB `.out` paging to the shared `trajectory_service` library package:
    - `trajectory_service/cache.mbt` caches parsed session files in a bounded LRU keyed by `stat` fingerprints and reads appended tails via `agent_session/log/incremental.mbt` (lock-free in CLI `inspect`; under `session_record` shared locks in Desktop).
    - Desktop's `TrajectoryServer` serves live trajectories over loopback HTTP so the built-in browser caches `/viz_app.js` and reuses existing `#t=<session>` tabs.

### 5.4 Client-Side Decoding, Caching & Virtualization
- **Direct JS decoding**: `cmd/viz_app/trajectory_decode_js.mbt` decodes `JSON.parse` objects straight into MoonBit structs via FFI instead of building an intermediate MoonBit `Json` AST.
- **Zero-wait standalone hydration**: `cmd/viz_app/main.mbt` synchronously hydrates embedded `window.__OPENSEEK_DATA__` before the first render frame so background tabs never stall on a loading placeholder.
- **Layout memoization**: `TrajectoryLayoutCache` (`cmd/viz_app/trajectory_view.mbt`) caches filtered rows, time axes, ticks, activity buckets, and turn summaries across scroll and hover events.
- **DOM & algorithm bounds**:
  - Runs above `WaterfallVirtualThreshold` (120 rows) render only the visible viewport slice with top/bottom spacers.
  - Collapsed envelope ticks and failure diamonds are quantized and deduplicated at `0.1%` resolution to avoid stacking hundreds of identical DOM nodes on one pixel.
  - `in_folded_gap` (`trajectory/layout.mbt`) uses binary search over sorted idle gaps instead of linear scans.

---

## 6. Glossary

| Term | Meaning |
| --- | --- |
| **Run** | One top-level execution tree: a root session plus every descendant session it spawned. |
| **Session (Lane)** | One agent's append-only `.jsonl` transcript, rendered as a labeled lane (`◆` root, `◇` child). |
| **Turn / Sub-turn** | One user prompt through its terminal event. Root turns display as `Turn N`; child-session turns render inline as compact `S1` badges (`Sub-turn N` in hover cards). |
| **Folding** | A single-pass scan over a flat `.jsonl` event stream that pairs start/end events into timed execution intervals (`Span`s). |
| **Tree Building** | Reconstructing a single causal execution tree across separate session files via BFS discovery and child mounting. |
| **Span** | A timed execution interval on the waterfall (`LlmCall`, `ToolExec`, `WorkflowScript`, `PtcToolCall`, `BackgroundJob`, `JobWait`). |
| **PTC (Programmatic Tool Calling)** | Host tool or sub-agent calls invoked from inside a `.mbtx` workflow script, unfolded as child spans beneath the script. |
| **Mount** | How a child session attaches to its parent: exact `tool_result`, heuristic `time_window`, or root `run_span`. |
| **Idle Folded** | Default axis mode compressing long inactive gaps into bounded slots; toggleable to linear `Idle at scale`. |
| **Busy Duration** | Total active leaf-work time computed over merged intervals (`busy_duration_ms`) so concurrent calls are never double-counted. |
| **Waiting Union** | Total wait time computed over merged intervals so overlapping background waits are never double-counted. |
| **Critical Path** | The single longest non-container step and its ancestor chain, plus any zero-slack blocking background job awaited along it. |
| **Lazy Summary** | Precomputed run metrics and per-turn breakdowns shipped with `?lazy=1` so the overview renders before folded turns are fetched. |
| **Fingerprint Cursor** | A compact hash of participating files' timestamps and sizes enabling zero-read `unchanged` poll responses. |
| **Generation Disambiguation** | Using a job's start timestamp to distinguish reused short IDs (such as `bg-1`) across engine restarts. |
| **Write Path** | The live runtime path that appends `.jsonl` events to disk while an agent runs (kept minimal; contrasted with the read-only folding path). |
