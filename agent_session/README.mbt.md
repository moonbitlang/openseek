# OpenSeek Agent Session

`moonbitlang/openseek/agent_session` is the typed, provider-aware conversation
state for resumable OpenSeek agents. It owns the durable event log and the
projection from that log into model history before provider-specific request encoding.

It is intentionally separate from the TUI transcript model. A `Session` is the
canonical process-independent record of what happened; the TUI transcript is a
rendering concern optimized for terminal display.

## Data Model

The root value is an immutable `Session`:

- `SessionId`: stable id for a persisted conversation.
- `system_prompt`: fixed prompt captured when the session is created.
- `events`: append-only `SessionEvent` values in log order.
- `last_sequence`: highest event sequence, or `0` for an empty session.

Each event has a one-based monotonic sequence number, a unix-millisecond
timestamp, and one `SessionItem` payload:

- `User`: user-authored prompt or steering text.
- `Assistant`: model output, including native DeepSeek tool calls and optional
  reasoning content.
- `Tool`: local tool result for one assistant tool call.
- `Runtime`: runtime notice injected into model context, such as a plan reminder.
- `Summary`: durable compaction record for a covered event range.
- `Terminal`: how a turn ended: finished, yielded at the context ceiling,
  aborted, interrupted, out of steps, or failed.

An assistant message's optional `usage` describes only its successful
response. Its event can also carry `failed_attempts`, one entry per preceding
failed request in order; when a request ends the turn, these entries are on
the terminal event instead. A `null` entry means no usage report, not zero.
This metadata adds no model messages, tool calls or agent steps.

Appending never mutates the receiver. It returns a new session that shares the
old log structure.

User and tool message content uses
`Content(Array[ContentPart])`, with ordered `Text(text)` and `Image(image)`
parts. Constructors accept arrays; `.content().text()` concatenates text parts
when a caller needs plain text. Projection preserves the full ordered content.
Assistant content, runtime notices, summaries, reasoning, and terminal status
text remain strings.

JSON encoding writes a single `Text` part as a string, preserving compatibility
with older readers for those records. Empty content, multiple text parts, and
content containing images use arrays. Readers accept both forms; strings decode
as one `Text` part. An image part has the shape
`{"type":"image","media_type":"image/png","data":"<canonical padded base64>"}`.
Image constructors retain original bytes, check PNG/JPEG/GIF/WebP signatures and
limit decoded size to 20 MiB. They do not decode pixels, resize, or re-encode.
Malformed base64 and mismatched MIME types fail decoding; unknown parts are not
silently dropped. Provider-only `file` parts are not durable content: an expired
provider ID cannot recover the original bytes. Legacy string records remain
readable.

`Content`, `ContentPart`, and `Image` are re-exported from the shared protocol
module; `SteerApplied` receipts preserve the same ordered content.

`Session::chat_messages()` returns `@deepseek.ChatMessage` values, projecting
images into `image_url` parts containing base64 data URLs while preserving part
order and stored history. `deepseek/client` checks image support when encoding
each request; the DeepSeek encoder restricts images to user/tool roles.
Both normal turns and resumed sessions send the image bytes directly; no Files
API upload, provider ID, expiry handling, or upload cache is involved. Images
never require their original filesystem path or a separate attachment directory.

The agent loop and compaction call the provider client directly. Desktop
accepts selected, pasted, or dropped images, carries them through initial prompts,
steering and queued follow-ups, and renders thumbnails from durable history.
Rejected submissions restore their images to the owning conversation draft.

## Architecture Diagrams

The package split keeps the pure session model separate from native persistence
and agent runtime concerns:

```mermaid
flowchart LR
  agent["agent\nAgentLoop"] -->|"append callback"| store["agent_session/store\nSessionStore"]
  agent -->|"in-memory append"| session["agent_session\nSession"]

  store -->|"loads and appends"| session
  store -->|"header parsing"| log["agent_session/log"]
  compact["agent_session/compact"] -->|"chat_messages()"| session
  compact -->|"optional durable summary"| store

  session -->|"projects to"| deepseek["deepseek.ChatMessage[]"]
```

The core data model is an immutable session with an append-only event log.
`SessionItem` and `TurnTerminal` are MoonBit enums with payloads, so the diagram
shows them as tagged unions instead of plain UML enumerations:

```mermaid
classDiagram
  direction LR

  class Session {
    -SessionId id
    -String system_prompt
    -Vector~SessionEvent~ events
    -Int last_sequence
    +append(SessionItem, unix_ms) Session
    +append_event(SessionItem, unix_ms)
    +compact(content, from_sequence, to_sequence) Session
    +chat_messages() ChatMessage[]
  }

  class SessionId {
    -String value
    +value() String
    +generated(prefix, now_ms, salt) SessionId
  }

  class SessionEvent {
    -Int sequence
    -Double ts
    -SessionItem item
    +sequence() Int
    +item() SessionItem
    +unix_ms() Int64
  }

  class SessionItem {
    <<tagged union>>
    User(UserMessage)
    Assistant(AssistantMessage)
    Tool(ToolResult)
    Runtime(RuntimeNotice)
    Summary(SessionSummary)
    Terminal(TurnTerminal)
  }

  class UserMessage {
    -Content content
    +content() Content
  }

  class AssistantMessage {
    -Content content
    -SessionToolCall[] tool_calls
    -String? reasoning_content
    +tool_calls() ToolCall[]
  }

  class ToolResult {
    -String tool_call_id
    -String tool_name
    -Content content
    -Bool is_error
    -String? brief
  }

  class RuntimeNotice {
    -Content content
  }

  class SessionSummary {
    -String content
    -Int from_sequence
    -Int to_sequence
  }

  class TurnTerminal {
    <<tagged union>>
    Finished(String)
    ContextYield(String)
    Aborted(String)
    Interrupted(String)
    MaxStepsExhausted
    Failed(String)
  }

  Session *-- SessionId
  Session *-- "many" SessionEvent
  SessionEvent *-- SessionItem
  SessionItem --> UserMessage
  SessionItem --> AssistantMessage
  SessionItem --> ToolResult
  SessionItem --> RuntimeNotice
  SessionItem --> SessionSummary
  SessionItem --> TurnTerminal
```

```mbt check
///|
test "append leaves the original session unchanged" {
  let session = @agent_session.Session(
    SessionId("example"),
    system_prompt="system",
  ).append(User(UserMessage(Content([Text("hello")]))))
  debug_inspect(
    session,
    content=(
      #|{
      #|  id: { value: "example" },
      #|  system_prompt: "system",
      #|  events: <Vector:
      #|    [
      #|      {
      #|        sequence: 1,
      #|        ts: 0,
      #|        failed_attempts: None,
      #|        item: User({ content: Content([Text("hello")]), submission_id: None }),
      #|      },
      #|    ]>,
      #|  last_sequence: 1,
      #|  pending_failures: None,
      #|}
    ),
  )
}
```

Call `append_event` when the caller also needs the assigned `SessionEvent`, for
example before appending it to an on-disk JSONL log:

```mbt check
///|
test "append_event returns the durable event" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
  let (next, event) = session.append_event(
    User(UserMessage(Content([Text("hello")]))),
  )
  debug_inspect(next.last_sequence(), content="1")
  debug_inspect(
    event,
    content=(
      #|{
      #|  sequence: 1,
      #|  ts: 0,
      #|  failed_attempts: None,
      #|  item: User({ content: Content([Text("hello")]), submission_id: None }),
      #|}
    ),
  )
}
```

## Model Projection

`Session::chat_messages` converts the durable session into the exact DeepSeek
messages sent to the model. Projection is where session-specific repair and
compaction rules are applied:

- The first message is always the stored system prompt.
- `User` and `Runtime` events become user messages.
- `Assistant` events preserve visible content, reasoning content, and native
  tool calls.
- `Tool` events are emitted only when they answer a pending assistant tool call.
- `Terminal(Finished(...))` becomes a final assistant message when non-empty,
  unless it repeats the immediately preceding Assistant message.
  `Terminal(ContextYield(...))` is run status and never reaches the model.
  Failed, out-of-steps, aborted, and interrupted terminals become
  assistant-status messages.
- A dangling assistant tool call is closed with a synthetic tool error before
  the next non-tool event, keeping the protocol-valid replay shape.

```mermaid
flowchart TD
  start["Session::chat_messages()"] --> system["emit System(system_prompt)"]
  system --> loop["iterate events in order"]

  loop --> covered{"covered by later Summary?"}
  covered -->|yes| loop
  covered -->|no| kind{"SessionItem kind"}

  kind -->|Assistant| flush1["flush pending tool calls"]
  flush1 --> emitAssistant["emit Assistant message"]
  emitAssistant --> rememberCalls["remember tool_call ids"]
  rememberCalls --> loop

  kind -->|Tool| matchTool{"tool_call_id is pending?"}
  matchTool -->|yes| emitTool["emit Tool(call_id) message"]
  emitTool --> removePending["remove pending call"]
  removePending --> loop
  matchTool -->|no| ignoreTool["ignore unmatched result"]
  ignoreTool --> loop

  kind -->|User / Runtime / Summary / Terminal| flush2["flush pending tool calls"]
  flush2 --> emitOther["emit projected message if non-empty"]
  emitOther --> loop

  loop --> done["end"]
  done --> finalFlush["flush remaining pending tool calls"]
  finalFlush --> messages["DeepSeek ChatMessage[]"]
```

```mbt check
///|
test "project a session into DeepSeek messages" {
  let call = @deepseek.ToolCall(
    id="call_1",
    name="read",
    arguments="{\"path\":\"README.md\"}",
  )
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("inspect")]))))
    .append(Assistant(AssistantMessage("", tool_calls=[call])))
    .append(
      Tool(
        ToolResult(tool_call_id="call_1", tool_name="read", content=[
          Text("README"),
        ]),
      ),
    )
    .append(Terminal(Finished("done")))

  let messages = session.chat_messages()
  debug_inspect(
    messages,
    content=(
      #|[
      #|  {
      #|    role: System,
      #|    content: Content([Text("system")]),
      #|    tool_calls: [],
      #|    reasoning_content: None,
      #|  },
      #|  {
      #|    role: User,
      #|    content: Content([Text("inspect")]),
      #|    tool_calls: [],
      #|    reasoning_content: None,
      #|  },
      #|  {
      #|    role: Assistant,
      #|    content: Content([Text("")]),
      #|    tool_calls: [{ id: "call_1", name: "read", arguments: "{\"path\":\"README.md\"}" }],
      #|    reasoning_content: None,
      #|  },
      #|  {
      #|    role: Tool("call_1"),
      #|    content: Content([Text("README")]),
      #|    tool_calls: [],
      #|    reasoning_content: None,
      #|  },
      #|  {
      #|    role: Assistant,
      #|    content: Content([Text("done")]),
      #|    tool_calls: [],
      #|    reasoning_content: None,
      #|  },
      #|]
    ),
  )
}
```

## Compaction

Compaction is append-only. `Session::compact` validates a source event range and
appends a `Summary` event; it does not delete or rewrite the raw event log.

Later, `Session::chat_messages` skips older events covered by a later summary
and emits the summary as a user message:

```text
[conversation summary]
source_events=<from>..<to>
<summary text>
```

```mbt check
///|
test "summary replaces covered events in model projection only" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("old user")]))))
    .append(Assistant(AssistantMessage("old assistant")))
    .compact(
      content="old user and assistant discussed README",
      from_sequence=1,
      to_sequence=2,
    )
  debug_inspect(
    session,
    content=(
      #|{
      #|  id: { value: "s1" },
      #|  system_prompt: "system",
      #|  events: <Vector:
      #|    [
      #|      {
      #|        sequence: 1,
      #|        ts: 0,
      #|        failed_attempts: None,
      #|        item: User({ content: Content([Text("old user")]), submission_id: None }),
      #|      },
      #|      {
      #|        sequence: 2,
      #|        ts: 0,
      #|        failed_attempts: None,
      #|        item: Assistant(
      #|          {
      #|            content: "old assistant",
      #|            tool_calls: [],
      #|            reasoning_content: None,
      #|            is_replay: None,
      #|            usage: None,
      #|          },
      #|        ),
      #|      },
      #|      {
      #|        sequence: 3,
      #|        ts: 0,
      #|        failed_attempts: None,
      #|        item: Summary(
      #|          {
      #|            content: "old user and assistant discussed README",
      #|            from_sequence: 1,
      #|            to_sequence: 2,
      #|          },
      #|        ),
      #|      },
      #|    ]>,
      #|  last_sequence: 3,
      #|  pending_failures: None,
      #|}
    ),
  )
  let messages = session.chat_messages()
  debug_inspect(
    messages,
    content=(
      #|[
      #|  {
      #|    role: System,
      #|    content: Content([Text("system")]),
      #|    tool_calls: [],
      #|    reasoning_content: None,
      #|  },
      #|  {
      #|    role: User,
      #|    content: Content([Text("[conversation summary]\nsource_events=1..2\nold user and assistant discussed README")]),
      #|    tool_calls: [],
      #|    reasoning_content: None,
      #|  },
      #|]
    ),
  )
}
```

## JSON And Storage

This package provides JSON round-tripping for `Session`, `SessionId`,
`SessionEvent`, and all session item variants. The nested native package
`moonbitlang/openseek/agent_session/store` owns filesystem persistence.

The store layout is:

```text
<root>/sessions/<session-id>/
  openseek_session-<session-id>.jsonl
  session.lock
```

`openseek_session-<session-id>.jsonl` holds the whole session: a header record
(`{"version":1,"id":...,"system_prompt":...}`) on the first line, then one
append-only event per line. Loading replays the event lines into a `Session`.

Every build must load the logs earlier builds wrote; the frozen
`store/testdata/session-v1.jsonl` pins that. Older builds are not expected to
read newer logs. Adding a kind, such as the `context_yield` and
`max_steps_exhausted` terminals, does not bump `version`: each line names its
own kind, and the decoder keeps reading the older encodings. A current
`finished` or `failed` message that reads like one of those encodings is saved
with `"verbatim": true` so it is not reinterpreted. `version` changes only when
the same bytes would mean something different.

```mermaid
flowchart TB
  dir["root/sessions/session-id/"]
  file["openseek_session-session-id.jsonl"]
  lock["session.lock"]
  header["line 1: SessionFileHeader JSON<br/>version = 1<br/>id<br/>system_prompt"]
  events["line 2..n: SessionEvent JSONL<br/>sequence<br/>ts<br/>tagged SessionItem"]

  dir --> file
  dir --> lock
  file --> header
  file --> events
```

Use the store for durable callers:

- `SessionStore::create`: write a complete session, replacing prior contents.
- `SessionStore::append`: append one item with a current timestamp.
- `SessionStore::compact`: append a validated summary event.
- `SessionStore::load`: replay a persisted session.
- `SessionStore::listings`: list ids with last-activity and first-prompt
  metadata.

## Runtime Flow

The `agent` package appends session events as the loop progresses:

1. The user task is appended as `User`.
2. Runtime notices may be appended as `Runtime`.
3. Model responses are appended as `Assistant`.
4. Tool executions are appended as `Tool`.
5. The turn closes with one `Terminal`.

The CLI and TUI decide whether those appends are in memory or durable. For
durable sessions, they pass an append callback backed by `SessionStore::append`
into the agent loop.

```mermaid
sequenceDiagram
  participant Caller
  participant Store as SessionStore
  participant Lock as session.lock
  participant File as openseek_session-id.jsonl
  participant Session

  Caller->>Store: append(session, item)
  Store->>Store: validate session id
  Store->>Store: ensure root/sessions/id exists
  Store->>Lock: acquire exclusive lock
  Store->>File: read and parse current durable session
  Store->>Store: compare durable session with caller snapshot

  alt stale snapshot
    Store-->>Caller: raise stale session snapshot
  else current snapshot
    Store->>Session: append_event(item, now_ms)
    Session-->>Store: next session + event
    alt normal existing file
      Store->>File: append one JSON event line
    else missing file or torn tail
      Store->>File: rewrite header + events atomically
    end
    Store->>Store: record fast-path fingerprint mark
    Store->>Lock: release lock
    Store-->>Caller: next Session
  end
```

## Public API Surface

The package exposes:

- `SessionId` and immutable `Session`.
- `SessionEvent` sequence numbers backed by an immutable vector.
- Typed `SessionItem` variants for users, assistants, tool results, runtime
  notices, summaries, and turn terminal states.
- JSON round-tripping for durable storage.
- `Session::append_event` for callers that need the new session and appended
  event without scanning the whole log.
- `Session::chat_messages` for model projection.
- `Session::compact` for validated summary append.
- `Session::fork` for a new session, with a system prompt of its own, that
  starts from a state this one stood in: every finished turn, or the turns up
  to a chosen one.

```mbt check
///|
test "session JSON round-trips events" {
  let session = @agent_session.Session(SessionId("s1"), system_prompt="system")
    .append(User(UserMessage(Content([Text("hello")]))))
    .append(Terminal(Finished("done")))

  let decoded : @agent_session.Session = @json.from_json(Json(session))
  debug_inspect(
    decoded,
    content=(
      #|{
      #|  id: { value: "s1" },
      #|  system_prompt: "system",
      #|  events: <Vector:
      #|    [
      #|      {
      #|        sequence: 1,
      #|        ts: 0,
      #|        failed_attempts: None,
      #|        item: User({ content: Content([Text("hello")]), submission_id: None }),
      #|      },
      #|      {
      #|        sequence: 2,
      #|        ts: 0,
      #|        failed_attempts: None,
      #|        item: Terminal(Finished("done")),
      #|      },
      #|    ]>,
      #|  last_sequence: 2,
      #|  pending_failures: None,
      #|}
    ),
  )
}
```
