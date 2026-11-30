# Context Compaction & Auto-Continuation — Design Overview

> **TL;DR:** Long MoonBit 365 tasks stall at the 70%/80% context ceiling because `serve` treats `ContextYield` as a manual pause, while whole-history compaction flattens working context or overflows on huge tool outputs. Adding **guarded auto-continuation in `serve`** alongside **fast-path pruning, tail-preserving summarization, and goal anchoring** lets multi-turn tasks finish end-to-end inside MoonBit 365—with zero engine coupling to external memory tools.

Baseline: `~/openseek` `0.8.2` / `v0.2.70` (`a90088171`) · `HostProtocolRevision = 18` · [`evermoon`](https://github.com/chaijie2018/evermoon) `0.2.0` (external MCP).

***

## 1. The Problem: Why Long Tasks Stall or Drift

When a MoonBit 365 turn hits the 70% soft or 80% hard share of `Client::context_window()`, `AgentLoop` salvages control calls (`finish`/`goal`), appends a single `Summary` (`from_sequence = 1`), emits `Terminal(ContextYield)`, and stops. That creates three structural friction points for long tasks:

1. **Manual pauses at the ceiling:** Although Desktop Cloud conversations offer a manual UI prompt to continue after a yield, local Desktop, TUI, and headless `serve` runs still stall until a human intervenes.
2. **Whole-history compaction erosion & overflow:** Rewriting from `sequence = 1` every time flattens recent working context along with old history. Early user goals and corrections dilute across compactions, while oversized `tool_result` logs risk overflowing the `Summary` request itself.
3. **Blind retry traps:** When compaction fails (`fail-open`) or leaves `< 20%` headroom, clicking "Continue" replays the exact same oversized projection and immediately hits the ceiling again.

### Four Design Invariants

1. **Self-contained in MoonBit 365; zero external memory coupling.**
   `Session` `.jsonl`, checkpoints (`Summary` / pruning metadata), and `plan`/`goal` state are self-sufficient. MoonBit 365 never calls external memory backends during compaction or continuation; `/dream` (`MEMORY.md`) and `evermoon` (MCP) remain orthogonal.
2. **Engine `serve` owns continuation; frontends stay display-only.**
   Only the engine holds authoritative compaction results, runtime `Client::context_window()`, and exact next-turn projection sizes. Desktop, TUI, and remote clients share one policy.
3. **"Do-not-continue" is a clean pause, never a rollback.**
   Halting auto-continuation preserves all completed work and `.jsonl` history—never cancelling or rolling back. User deferrals hand back control cleanly without an error notice, while safety stops (`Compaction failed`, `Headroom < 20%`, `Stalled`) surface an explicit cause and recovery action.
4. **Never break `ContextYield` or prefix caching.**
   `ContextYield` stays a valid `Terminal` variant in `openseek_protocol`; pruning never touches history below pressure, and neither compaction nor continuation rewrites the frozen session header or system prompt.

***

## 2. System Architecture

```mermaid
flowchart TB
    subgraph FE["1. Host & Frontends (HostProtocolRevision = 18)"]
        UI["Desktop Host / TUI / Browser\nOpen/close run_id on CeilingContinue · Sync host queue"]
    end

    subgraph ENG["2. Engine serve & AgentLoop (Sole Continuation Owner)"]
        direction TB
        GUARD["TurnDone Continuation Policy\n4 guardrails · CeilingContinuePrompt"]
        LOOP["AgentLoop (agent/auto_compact.mbt)\n70/80% Client::context_window · salvage_control_calls"]
        PRUNE["Tool-Result Pruner\nFast-path trim (skip Summary) · Overflow safety net"]
        COMP["Checkpoint Builder\nRetain tail · Older-span Summary · 3-tier fallback"]
        GUARD -->|"Auto-start next turn"| LOOP
        LOOP -->|"Fast-path prune enough"| PRUNE
        LOOP -->|"Need Summary"| COMP
        PRUNE & COMP -->|"TurnDone"| GUARD
    end

    subgraph LOG["3. Durable Session Storage"]
        JSONL["Session .jsonl (Append-only)\nUser · Assistant · Tool · Prune/Summary · Terminal"]
    end

    subgraph EXT["4. Orthogonal Memory (Zero Engine Coupling)"]
        direction TB
        DREAM["Local /dream (MEMORY.md)\nStartup <project_memory> · Frozen at create"]
        MCP["evermoon (External MCP + CLI)\nOn-demand search_memory · Offline .jsonl import"]
    end

    UI <-->|"serve JSONL / remote RPC"| GUARD
    ENG <-->|"Append events (write) · chat_messages() (read-only)"| JSONL
    EXT -.->|"Startup / on-demand / offline"| JSONL
```

***

## 3. How It Works

Section 3 walks through the four blocks in **Section 2** in numbered order (`1 → 2 → 3 → 4`), separating UI presentation, engine control & compaction, durable projection, and orthogonal memory.

### 3.1 Host & Frontends (Module 1): Presentation & `run_id` Synchronization

Frontends stay display-only (`HostProtocolRevision = 18`); they never implement their own continuation policy, while stateful hosts (Desktop `EngineActor` and TUI) synchronize `run_id` lifecycle and client-side queues with `serve`:

- **Silent auto-continue vs. cause-grouped stops:** Healthy runs auto-continue silently with no status or compaction notice. Only when continuation cannot safely proceed does `ceiling_continue_paused(reason)` surface the exact cause and next action: **Compaction failed** (retry / new session), **Headroom < 20%** (split task / new session), or **Stalled** (inspect trailing calls / steer). *(User interruptions, `steer`, or queued host follow-ups yield control via host deferral without an error notice; unsent composer drafts do not block background continuation.)*
- **Run lifecycle synchronization:** Previously, `ContextYield` ended the turn (`Finished(ContextYield)`) and left the host idle until the user or frontend initiated a new run. Because `serve` now auto-continues internally without a client-initiated request, `ContextYield` still closes the yielding turn cleanly (`Finished(ContextYield)`), and when `serve` immediately auto-continues and emits `ceiling_continue`, Desktop Host (`EngineActor`) re-opens an active `Running` turn (`open_run`) and TUI stays in active turn state—bridging the closed `run_id` and the continued turn so streaming deltas, idle reaper guards, and final `Finished` routing stay intact without popping a manual "Continue" dialog.

### 3.2 Engine `serve` & `AgentLoop` (Module 2): Compaction & Continuation

Engine `serve` owns both building reliable checkpoints (via `Tool-Result Pruner` fast-path or `Checkpoint Builder` summarization) and deciding when to continue (`TurnDone Continuation Policy` → `AgentLoop`).

#### Reliable Checkpoints (`Tool-Result Pruner` / `Checkpoint Builder`)

Drawing from DeepSeek Harness (`dsh-compaction`), **multiple zero-LLM fast-path prunes handle routine pressure**, while **older-span `Summary` runs periodically** once growing dialogue and pruned head/tail excerpts can no longer be trimmed below the ceiling:

```mermaid
flowchart LR
    TRIG["70/80% Trigger"] --> CHK{"In-memory trim\nbelow ceiling?"}
    CHK -->|"Yes (fast path)"| P["Tool-Result Pruner\nWrite Prune metadata"]
    CHK -->|"No (need summary)"| S["Checkpoint Builder\nRetain tail · Older-span Summary\n(trim only if span overflows)"]
    S -->|"On error"| FB["3-Tier Fallback\nRetry / Prune / Local digest"]
    P --> V{"Headroom ≥ 20%?\n(via chat_messages)"}
    S --> V
    FB -->|"Recovered"| V
    FB -->|"All fail (fail-open)"| G["To TurnDone Continuation Policy"]
    V -->|"No (1st time)"| S
    V -->|"Yes / Retry exhausted"| G
```

Before compacting, the engine partitions the active history at `cutoff` into two spans: the **older span `[start .. cutoff]`** (from the active history start—`1` or the latest `Summary` boundary—up to `cutoff`) and the **retained tail `(cutoff .. end]`** (the newest `~15–20%` of `context_window` tokens, aligned on balanced `tool_call`/`tool_result` pairs). **Tail Retention** keeps that recent working tail completely verbatim and untouched by both pruning and summarization, while `Tool-Result Pruner` and `Checkpoint Builder` operate exclusively on `[start .. cutoff]`:

1. **Tool-Result Pruner (zero-LLM fast path & overflow safety net):** Normal turns below the 70%/80% pressure line never modify any `tool_result`, keeping LLM provider prefix caches warm. Only mid-turn ceiling yields (`yield_at_context_ceiling`) attempt the fast path; end-of-turn compaction (`finish_turn` / `compact_at_finish`) skips fast-path pruning so finished turns still write a handoff `Summary`. When fast-path pruning runs, it trial-trims oversized outputs in `[start .. cutoff]` (`> 8,192` chars → `4,096` head + `"[truncated N chars from <source>; re-read needed lines/pages before relying on omitted parts]"` + `1,024` tail) and checks in memory whether `>= 20%` headroom is restored:
   - **Terms:** `estimate_messages_tokens` estimates tokens with mixed ASCII/non-ASCII weights (`~3` ASCII chars or `~1.5` tokens per non-ASCII char); `projected tokens` is that estimate on the pruned `chat_messages()` list (excluding tool schemas); `usage.total_tokens` is the last API response's measured total usage (including tool schemas); and `pruned savings` is the token reduction (`before - projected`).
   - **Calculation:** Compute `saved = before - projected`, subtract it from `observed` (`usage.total_tokens` plus trailing unmeasured events) to get `adjusted = observed - saved`, and check `max(projected, adjusted) <= 80%` of `Client::context_window()`.
   - **If yes (fast path):** Append lightweight `Prune` metadata to `.jsonl` and skip model summarization completely. Full `tool_result` payloads already recorded in `.jsonl` remain intact; `Session::chat_messages()` applies the `head + marker + tail` trim at projection time while leaving the retained tail and smaller outputs untouched.
   - **If no (summary needed):** Discard the trial trim and pass the **full unpruned `raw span`** `[start .. cutoff]` to `Checkpoint Builder` so important middle details survive into `Summary`. Only when the `raw span` tokens (plus summary prompt/output budget `min(16,384, context_window / 4)`) push `raw span` past the model's context window does `Tool-Result Pruner` trim it temporarily in memory as a one-off overflow safety net—never persisting that temporary trim as `Prune` metadata.
2. **Checkpoint Builder (Recent Tail Retention + Older-Span Summary):**
   - **Reattach the retained tail verbatim:** Leave `(cutoff .. end]` out of the summarization call and reattach it verbatim after the new `Summary` so immediate working state stays sharp. *Example:* on a `1M`-token window with `18%` tail retention (`~180K` tokens), if events `1..20` split at `cutoff = 14`, only `1..14` are summarized while `15..20` (with balanced `tool_call`/`tool_result` pairs) are reattached verbatim after the `Summary`.
   - **Summarize `[start .. cutoff]` via LLM:** Replace only the leading system message with a read-only summarization prompt (`CompactionSystemPrompt`, so the summarizer never tries to execute tools), keep `[start .. cutoff]` verbatim, and append the summary instruction at the end. *Example:* the request sends `[CompactionSystemPrompt, ...events 1..14, "Summarize the span above..."]`, leaving `(cutoff .. end]` out of the call.
   - **Consolidate & bound `Summary` output:** Fold any prior `Summary` into the new one (the summarization input built via `chat_messages()` also carries any existing `[goal anchor]`) and pass `max_tokens = min(8,192, context_window / 10)` to cap the generated `Summary` itself so it never crowds out the context window. .
3. **Pre-Persist Verification & 3-Tier Fallback:**
   - **Pre-persist check & bounded re-compaction:** Before persisting a `Summary`, measure the resulting `chat_messages()` token headroom (keeping trailing `steer`s uncovered after `Summary` and avoiding duplicate `Summary` items). If headroom is still `< 20%` (`> 80%` used) while `cutoff < pre_steer_last_sequence`, run one bounded re-compaction (`from_sequence = 1`) covering `[1 .. pre_steer_last_sequence]` (folding any prior `Summary` into the new one).
   - **3-tier fallback on `Summary` failure:** When the LLM `Summary` request fails, step through: Tier 1 same-endpoint retry (`Client::chat` retries) → Tier 2 aggressive prune-and-retry → Tier 3 local digest (`goal/request header + last N key event digests`). Tier 3 is eligible only when real multi-turn history exists (`>= 2` assistant steps) and the resulting digest + tail leaves `>= 20%` headroom; otherwise every tier is treated as exhausted so compaction **can still `fail-open`** cleanly and halt continuation (`Compaction failed`).

#### Guarded Auto-Continuation (`TurnDone Continuation Policy` → `AgentLoop`)

When a turn ends (`TurnDone`) in `internal/openseek/serve/`, the engine checks whether to auto-continue (at the same decision point used by the existing `goal_standing` hook). It starts the next turn with a dedicated `CeilingContinuePrompt` only if the turn ended with `ContextYield`, the session is active, and **all four guardrails pass**:

1. **Fresh checkpoint:** This turn actually freed context (via a new `Summary` or `Prune` metadata); `fail-open` or a stale `Summary` never continues.
2. **Next-turn headroom ≥ 20%:** Verified against runtime `Client::context_window()` using Module 3's token-estimated `chat_messages()` projection (consistent with fast-path & pre-persist checks).
3. **Substantive progress:** At least one task-advancing tool call succeeded (`edit`, `multi_edit`, `write`, `remove`, `subagent`, non-readonly `mbtx`, MCP writes) OR a new read-only inspection (`mbtx` `@builtin/read.mbtx`/`rg.mbtx`/`ls.mbtx`/`ide.mbtx`, `web_search`, `image`, `job_output`) not identical to the prior turn's calls; control-only calls (`finish`, `goal`, `plan`, `tool_search`, `job_wait`, `ask_user`) do not count, and 2 consecutive auto-continued zero-progress yields stop with `Stalled` (resetting on any substantive progress or user `steer`).
4. **User & host priority:** Engine `serve` defers immediately on unconsumed `steer`, `PendingPrompt`, pending `Approval`, `Cancel`, `Shutdown`, or an explicit host deferral signal (`defer_continuation` when the host holds queued `queued_runs`/`queued_inputs`; unsent composer drafts do not defer continuation). Because compaction has already freed space before `TurnDone`, the user's follow-up (including delivered asynchronous `ask_user` answers) runs cleanly on the freshly compacted checkpoint without an error notice.

### 3.3 Durable Session Storage (Module 3): `.jsonl` & `chat_messages()` Projection

Module 3 owns both append-only `.jsonl` storage and `Session::chat_messages()`—the read-only projection that converts a durable `Session` (`.jsonl` events + `system_prompt`) into the `Array[ChatMessage]` sent to the LLM (separate from user-facing UI transcripts)—remaining self-sufficient with no separate sidecar database:

- **Checkpoint events (`Summary` / `Prune`):** Tool outputs are recorded in full in `.jsonl` during normal execution; compaction appends a `Summary` or `Prune` metadata event so `Session::chat_messages()` applies summarization or `head + marker + tail` pruning at projection time, keeping full history available for replay and offline import while model projections stay bounded.
- **Goal Anchor (no LLM extraction):** `Summary` compresses process history under `max_tokens` limits, whereas `Goal Anchor` deterministically pins active objectives so summarization can never drop them. Whenever a surviving `Summary` covers early events and a covered `goal` or `plan` exists, `Session::chat_messages()` emits a bounded `[goal anchor]` right after the leading `System` prompt message—reading covered `Standing goal` and `Latest plan` directly from durable `.jsonl` events without duplicating uncovered tail items (and omitting raw `User` messages, which may be exploratory or superseded). *Example:* if turn 1 set a `goal` (`"ship patch"`) and a `plan`, and turn 6 compacts `1..5` into a `Summary` that omits the plan text, `chat_messages()` emits `[System prompt, [goal anchor] (Standing goal + Latest plan), [conversation summary], ...tail]` to the LLM. Index-parallel consumers (e.g., `viz`) align explicitly with this slot via `Session::has_goal_anchor()`.
- **Synthetic continuation prompts:** Downstream consumers (`approval_review`, `viz`) treat `CeilingContinuePrompt` identically to `GoalContinuePrompt` so auto-continued turns are not mistaken for new user requests.

### 3.4 Orthogonal Memory (Module 4): `/dream` & `evermoon`

- **Startup `/dream` compatibility:** MoonBit 365's `/dream` injects `MEMORY.md` (`<project_memory>`) into the frozen `system_prompt` (`messages[0]`) once at session creation. Because `Prune`, `Summary`, and `Goal Anchor` (inserted at `messages[1]` after `messages[0]`) only operate on `sequence >= 1` events, `<project_memory>` stays intact across any number of compactions and auto-continuations (and mid-session edits to `MEMORY.md` are not hot-reloaded, preserving `/dream`'s frozen-at-create contract).

- **External `evermoon` (`0.2.0`) & EverOS:** [`evermoon`](https://github.com/chaijie2018/evermoon) bridges MoonBit 365 to [EverOS](https://docs.evermind.ai/cloud/overview) as an **external MCP + CLI** with zero code changes in `~/openseek`:
  - **Why EverOS:** EverOS provides persistent, portable, self-evolving long-term agent memory across both managed **EverOS Cloud** and self-hosted **open-source** deployments behind a unified v2 API. Its hybrid retrieval (BM25 + vector search + scalar filters, sub-500ms p95 latency) and automatic distillation of profiles and reusable agent experience (`search_memory`, `add_memory`, `get_profile`, `recall_agent_experience`) complement MoonBit 365's in-session compaction without bloating the context window.
  - **On-demand recall:** MoonBit 365 invokes `evermoon` on demand via `SKILL.md` + `mbtx` (e.g., querying prior cross-session context or past experience after a `[context ceiling]` resume).
  - **Offline lossless archive:** Instead of uploading turns mid-flight inside the engine, `evermoon import sessions` reads `.openseek/sessions/*.jsonl` offline, drops `summary` / `context_yield` / metadata records (including `prune`), respects `terminal` boundaries, and syncs completed turns to EverOS v2.

***

## 4. Key Trade-offs

| Decision               | Rejected Alternative                       | Chosen Approach                                       | Why                                                                                      |
| :--------------------- | :----------------------------------------- | :---------------------------------------------------- | :--------------------------------------------------------------------------------------- |
| Continuation owner     | Frontend auto-submits on snapshots         | Engine `serve` `TurnDone` state machine               | Desktop, TUI, and headless `serve` share one policy with exact token math                |
| Erosion & overflow fix | LLM-extracted `PinnedEssentials` block     | Tool-result pruner + tail retention + raw goal anchor | Zero extraction hallucinations, no new schema/update state machine, warm KV cache        |
| Memory integration     | Built-in `internal/everos` inside MoonBit 365 | External `evermoon` MCP + `import sessions`           | Avoids coupling engine releases/reviews to external memory; offline-safe by construction |
| Compaction fallback    | Immediate `fail-open` on first error       | Prune-and-retry → local digest fallback               | Prevents blind retry loops when model compaction hits transient or size errors           |

***

## 5. Acceptance Criteria & Glossary

### Acceptance Criteria

1. **End-to-end continuity:** A local multi-turn task spanning `≥ 3` `ContextYield`s completes unattended with `Finished` (including across Desktop tab switches) silently, without surfacing status or compaction notices.
2. **Prune-first & cache safety:** Below pressure, tool-result pruning leaves history untouched (prefix cache warm); at ceiling, pruning skips `Summary` when trimming older logs suffices, acts only as an in-memory overflow guard if the raw span exceeds the window, includes re-read hints in `marker`s, and never alters prior `.jsonl` events.
3. **Goal & tail preservation:** Across repeated compactions, `Session::chat_messages()` anchors covered `goal`/`plan` state and retains uncovered `steer`s and the newest balanced `~15–20%` working tail verbatim.
4. **Resilient fallback & bounded stops:** `Summary` request failures step through the 3-tier fallback cleanly; `fail-open`, `< 20%` headroom after one bounded re-compaction, or 2 consecutive zero-progress yields (`Stalled`) never auto-continue and always render a cause-specific recovery notice.
5. **User priority:** Any unconsumed `steer`, `queued_runs`/`queued_inputs`, `Approval`, or `Cancel` defers control immediately without an error notice, and the user's follow-up (including asynchronous `ask_user` replies) runs on the freshly compacted checkpoint.

### Glossary

| Term                   | Meaning                                                                                                                                       |
| :--------------------- | :-------------------------------------------------------------------------------------------------------------------------------------------- |
| **ContextYield**       | Normal `Terminal` event emitted when a turn stops at the 70%/80% share of `Client::context_window()`.                                         |
| **Tool-Result Pruner** | Model-free pass replacing oversized `tool_result` bodies with bounded head + marker + tail at compaction time.                                |
| **Pruning Metadata**   | Lightweight `Prune` event appended to `.jsonl` marking which oversized `tool_result`s project as head + marker + tail in `chat_messages()`. |
| **Tail Retention**     | Keeping the newest balanced conversation turns verbatim across compaction so immediate working state is never flattened.                      |
| **Goal Anchor**              | Read-only anchoring of covered `goal` and latest `plan` state—requiring no LLM extraction.                                                   |
| **Session::chat_messages()** | Read-only projection converting a `Session` (`.jsonl` events + `system_prompt`) into the `Array[ChatMessage]` sent to the LLM, applying `Summary`, `Prune`, and `[goal anchor]`. |
| **Do-not-continue**          | Halting auto-continuation cleanly with an actionable explanation—never an error or rollback.                                                  |
