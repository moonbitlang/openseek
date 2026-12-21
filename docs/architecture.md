# OpenSeek Architecture

OpenSeek runs the same agent loop for a one-shot CLI task and a long-lived
interactive session. Hosts choose how to launch the engine and present its
output. The engine decides when to call the model, execute tools, and end a turn.

## Engine and host boundaries

```mermaid
flowchart TD
  CLI[Headless CLI] --> Engine[internal/openseek]
  TUI[TUI] <-->|serve| Engine
  Apps[Desktop / Mobile] <--> Host[Working host]
  Host <-->|serve| Engine
  Engine --> Loop[agent turn loop]
  Loop --> Tools[agent_tool]
  Tools -->|script calls| MCP[mcp host]
  Loop <--> Session[agent_session]
  Loop <--> Clients[Model clients]
  Engine <-->|commands and events| Wire[protocol]
```

- [`internal/openseek`](../internal/openseek/) resolves the workspace, model,
  and session. `run` renders a single task's progress and answer. `serve` keeps
  a command reader alive while a turn runs.
- The [working host](protocols/remote-protocol.md) manages engine processes
  for graphical clients. The host API and the engine's stdin/stdout protocol
  are distinct: a mobile shell need not launch a local engine.
- [`agent`](../agent/) owns turn state and execution budgets. Model clients
  translate between the shared chat representation and provider requests and
  streams. Provider-specific events do not define the UI contract.
- [`protocol`](../protocol/README.mbt.md) defines typed commands and events.
  Keep decoding backend-neutral so JS clients can consume the same stream.
  The [event writer](../protocol/emit/moon.pkg) targets Wasm and native, the
  two engine targets. A native-only dependency in the shared execution path
  would break the published Wasm CLI.

## One turn, from prompt to terminal

1. **Accept input.** `serve` reads one JSON command per line on stdin. A prompt
   starts or queues a turn. The loop records the user message in the session.
2. **Build the request.** The loop projects session history into chat messages
   and sends them with the available tool schemas to the configured model.
3. **Stream progress.** The engine emits step events and assistant deltas as
   the response arrives. Clients can render partial text, but a completed
   assistant message may still request tools. It does not signal turn completion.
4. **Resolve tool calls.** Record the assistant message and its calls, then
   pair each call with its result. Ordinary tools return output; control actions
   hand decisions such as waiting or finishing back to the loop. Scripts reach
   [MCP servers](../mcp/README.md) through the MCP host rather than adding every
   remote tool to the model's built-in registry.
5. **Apply queued input.** Between steps, the loop consumes steering and runtime
   notices in order. Steering changes the active task without restarting it;
   a new prompt queues separate work. Cancellation interrupts the active turn.
6. **Close the turn.** The loop records a terminal outcome and signals it to
   the host. A plain final answer lives in the terminal record, not in a second
   assistant message. Clients should distinguish completion from interruption,
   failure, and a context yield.

A plain response can require another step when this turn started background
work. An explicit `finish` need not wait for a long-running service. `job_wait`
suspends the current turn without polling the model; late notices never restart
finished work. See [agent_tool/job_wait](../agent_tool/job_wait/README.mbt.md).

## Session history and checkpoints

The [session log](../agent_session/) is the source of conversational history.
The live event stream is for presentation, not a second transcript. A resumed
engine reconstructs model input from the log, not from a client's rendered text.

By default, a recorded session lives at
`.openseek/sessions/<id>/openseek_session-<id>.jsonl` in the workspace.
The store writes a header followed by one event per line with contiguous
sequence numbers. A torn final line is recoverable. The [viewer](../inspect/README.md)
and `sessions list` read recorded state without running the model.

**Compaction changes the projection, not the log.** It appends a summary
covering a range of events. `Session::chat_messages()` substitutes that summary
for the covered history, preserving uncovered events and surviving summaries.
Raw events remain available for inspection.

**A checkpoint is not a new turn.** As the context window fills, the loop can
checkpoint and continue from the compacted projection. This does not reset an
explicit step budget. When the context-cycle limit is reached, the loop yields
with `ContextYield` so a later turn can continue. A yield is not a claim that
the user's task succeeded.

## Settings and presentation

The working host owns engine configuration and credentials. On Desktop,
[engine settings](../desktop/backend/engine/settings.mbt) live in the host's
runtime directory. Workspace and archive metadata belong to the host, not to
the conversational log.

The frontend keeps presentation preferences such as theme in browser-local
storage. Changing a view preference should neither reconfigure the engine nor
append a session event. Reconnecting a client should restore session state
from the host without relying on that browser's previous rendering.
