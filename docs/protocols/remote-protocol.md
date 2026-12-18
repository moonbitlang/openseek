# OpenSeek Remote Protocol (v2)

The wire protocol between a browser client and an OpenSeek **host process**
— the desktop app's native process, which owns the engine and the host ops.
The host runs no server: at startup it dials out to a **relay** and
registers; browsers reach it through the relay, which serves the frontend
bundle and splices WebSockets without understanding a byte of the protocol.

The desktop window itself does not use this protocol. It talks to the host
over proton's in-process `__MoonBit__` bridge — same method catalog, same
payloads, no wire. The frontend picks its transport by origin: a `proton://`
page uses the bridge, anything else opens the WebSocket below.

This document is the contract. The implementation follows it, not the other
way around.

## Host process ownership

The native process owns every engine process, language server, relay socket,
and filesystem watcher. Long-lived work is attached to an app- or
connection-lifetime actor rather than to the request that happened to create
it:

- `EngineActor` owns serve processes and durable-session followers.
- `LspPoolActor` owns the language-server actors shared by the host.
- `RelayActor` owns the control connection and creates one `WsClientActor`
  for each relayed client.
- Every Proton or WebSocket client owns a separate `HostConnection`, whose
  `FsWatchActor` serves only that client's `fs.watch` state and whose
  terminal state owns only that client's PTYs; filesystem and terminal
  notifications return only to the owning client.
- `DesktopBridgeActor` owns the current Proton page attachment and forwards
  the shared catalog notifications to it.

Closing the Proton application cancels these owners together. A request may
post work to them, but cancelling or reloading that request cannot orphan a
socket, subprocess, or watcher.

The host's notification hub publishes directly into each transport's bounded
inbox. Registration supplies the destination and its notification mapping;
the owner unregisters on exit, including cancellation. Desktop control,
browser, filesystem, and terminal producers use the same window inbox, while
remote responses and notifications share their connection's outbound queue.
No notification-reader task races these sources or forwards hub events.

Publication never waits for a client. A full inbox pauses that subscription
and signals overflow once, while other subscriptions continue receiving.
Desktop retains a 4,096-message inbox and queues one recovery marker after
the accepted prefix. Consuming that marker resumes hub delivery before
emitting `agent.connected`, so snapshot requests cannot race a paused
subscription. A remote client's 64-frame outbound queue closes its socket on
overflow, including when the writer is blocked in a send; reconnect starts a
new subscription and resync. Paused subscriptions do not replay missed events.

## Transport

All HTTP lives at the relay, which serves one current Browser bundle to every
host. Public account, device, and share management APIs use `/v2`.
The host control tunnel and the private local Dev console retain `/v1`:

| Route | What |
|---|---|
| `GET /device/<device>/…`, `GET /cloud…` | Client page routes; each serves the current Browser document without redirecting the requested location. Packaged Desktop links a device to `/device/<device>/chat` |
| `GET /assets/…` | The current Browser bundle's resources, at the same path as in the packaged Desktop host and local console |
| `GET /console/` | Redirects to the current release's `/console/releases/v<version>/index.html`, preserving the query |
| `GET /console/releases/v<version>/…` | One published release's own files, kept so links from older Desktop builds keep opening their release |
| `GET /d/<device>/…` | Retired: `302` to `/console/?device=<device>` with the original query appended, so old deep links keep their device target |
| `GET /healthz` | Relay liveness probe, `200 ok` |
| `/v2/auth/account/*`, `/v2/auth/session`, `/v2/auth/login` | Account sign-in and browser session recovery (see Authentication) |
| `/v2/auth/me`, `/v2/auth/logout`, `DELETE /v2/auth/account`, `/v2/devices…` | Account and device APIs, including account deletion and `POST /v2/devices` registration |

Everything else — commands, queries, and host-pushed events — travels over
`GET /v2/devices/<device>/ws`, upgraded from the same origin the bundle was
served from and spliced through to the host. A browser page takes its one
`<device>` from the page route (or the legacy `?device=` entry query) and verifies it against
`GET /v2/devices`; other roster devices need their own page/tab. The host's
first notification, `agent.connected`, carries its `protocol` revision. A page
starts its automatic resync only once that revision matches its own; a host
built for another revision (or one that predates the field) has its socket
closed, and every page except Cloud shows it as unavailable. An explicit
device refresh retries the handshake for online hosts. A rejected handshake
does not start an automatic retry loop.
Requests are not gated at the transport, so a manual read made in the moment
before `agent.connected` arrives can still reach such a host. There is no
compatibility layer for older hosts. Frames are
JSON text, shaped as **JSON-RPC 2.0**:

```jsonc
// client → host: request
{"jsonrpc": "2.0", "id": 1, "method": "agent.start", "params": {…}}

// host → client: response (exactly one per request, either form)
{"jsonrpc": "2.0", "id": 1, "result": {…}}
{"jsonrpc": "2.0", "id": 1, "error": {"code": -32000, "message": "…"}}

// host → client: notification (no id, no reply expected)
{"jsonrpc": "2.0", "method": "agent.event", "params": {…}}
```

Request `id`s are client-assigned and client-scoped (a monotonic counter is
fine). Responses may arrive out of order relative to other requests — the
`id` is the correlation. Batch requests are not supported. A request frame
larger than 128 MiB is closed with WebSocket code 1009. This accommodates four
20 MiB image attachments after base64 encoding plus the prompt and JSON
envelope. The reader grows incrementally and stops at the first excess byte;
small requests do not allocate the full image allowance.

Remote delivery trims high-volume transcript objects whose canonical form is
delivered by `session.event`. Every Desktop API run names a durable session, so
the pushed `agent.started` carries lifecycle identity only;
`reasoning_message` and `assistant_message` remain as stream-settlement signals
with `content: ""`; `tool_result`, `auto_compaction_finished`, `agent_finished`,
and `context_yield` are omitted. The separate `agent.finished` lifecycle
notification remains, including its optional `answer`;
`compaction_finished` remains with an empty `summary` so it still closes the
lifecycle state. Deltas — including the `reasoning_delta` progress stream —
usage, step progress, `stream_retry` boundaries, tool-decode errors, runtime
status, steer receipts, and all other run/compaction lifecycle and error events
are unchanged.
`stream_retry` means the provider request for the current model step failed
and the engine is waiting out its backoff before attempt `attempt` of
`max_attempts`: clients must discard that attempt's live reasoning and answer
deltas and should show the retry (Desktop replaces the step heartbeat with
"Retrying · attempt 2/5 · reason"), but must not remove durable transcript rows
or advance the step. It is never a `session.event` and never appears in
`openseek_session-<id>.jsonl`.
Before publishing a new `agent_step` or a successful terminal lifecycle event,
the Desktop host drains that session's serialized follower. Consequently every
durable commit preceding the boundary reaches both local and remote clients
first; live reasoning can hand off without a follower race.
The desktop's in-process bridge continues to receive the hub's complete stream;
this trimming is specific to remote WebSocket delivery.

### Filesystem path encoding

Every field below described as an **absolute path** carries the slash-rooted
path component of an OpenSeek resource URI, not a host-native spelling and not
the complete URI. A POSIX path is unchanged (`/home/u/work`); a Windows drive
path gains the URI root slash and uses forward slashes (`C:\work` becomes
`/C:/work`). The WebSocket or in-process channel already identifies the owning
device, so these fields carry no URI scheme, authority, query, or fragment.
The frontend combines the channel identity and path as an `openseek:` URI.

UNC paths are unsupported: the resource URI authority belongs to the owning
device and cannot also encode a UNC server. The host rejects them at the
protocol boundary. Fields described as **relative paths** remain
slash-separated strings relative to their operation's explicit root.
`fs.browse` request input is the
one user-entry exception: its editable value may use the target host's native
syntax, start with `~`, or repeat a URI path from the preceding browse reply;
an absent value selects the host home directory. Its absolute reply fields
always use the encoding above.

## Authentication

Auth terminates **at the relay**; the JSON-RPC wire above carries no
credentials and is unchanged by it. Device ids are stable database ids,
not secrets — the barrier is ownership:

- **Accounts** use one `ts_` session for Cloud, shares, and account-level
  device operations, issued by `https://moonbit365.com`.
  `GET /v2/auth/me` and `POST /v2/auth/logout` select an explicit Bearer
  before cookies; an invalid Bearer never falls back to a cookie. Existing
  v1 endpoints retain their legacy contract for older clients. The configured
  GitHub callback stays at `/v1/auth/callback`; it is not a client management
  API. Explicit sign-in always allows GitHub account selection. Restoring an
  existing credential does not open a browser. Network and service failures
  preserve the credential; an authenticated request's 401 retires it.
- **Desktop sign-in** uses a one-shot `127.0.0.1:<port>` listener and S256
  PKCE. `GET /v2/auth/account/start?state&code_challenge&code_challenge_method=S256&port`
  returns an independent `ac_` code to `/cb?code&state`.
  `POST /v2/auth/account/exchange` with `{code,code_verifier}` returns
  `{token,user:{user_id,login,avatar_url}}`. It does not register a device.
  The host saves version-2 `auth.json` atomically with mode 0600. A packaged
  Dev build deliberately does not persist auth because it shares the runtime
  directory with the shipped app. Old device-only files and independent
  Cloud credentials require explicit sign-in instead of being merged.
- **Browsers** log in through `/v2/auth/login?prompt=select_account&return_to=…`.
  Same-origin `POST /v2/auth/session` obtains the existing browser account
  credential for Bearer requests; it does not mint a separate Cloud token.
  The frontend restores that credential from browser storage.
  Each connection or reconnection requests a fresh ticket with
  `POST /v2/devices/<device>/connect-ticket` and the current account Bearer.
  The result `{ticket,expires_in:60}` authorizes exactly one
  `/v2/devices/<device>/ws?ticket=<encoded ticket>` upgrade. Explicit ticket
  failure never falls back to cookie identity; long-lived tokens never enter
  the WebSocket URL. Retired subscriptions discard late ticket responses.
- **Remote access** is independently enabled with account-authenticated
  `POST /v2/devices` (`{name,hostname?}`), returning
  `{device_token,device:{id,name}}`. Only the `odt_` device token registers
  the host control tunnel. Disabling remote access revokes that device and
  preserves the account (`DELETE /v2/devices/<id>`). Device lists use
  `GET /v2/devices`. Desktop logout also retires its account session;
  browser logout never disables the computer it was viewing.
  `OPENSEEK_DEVICE_TOKEN` plus `OPENSEEK_RELAY_URL` retain their explicit
  debug override: this connection is environment-managed, has no ordinary
  switch, and survives account logout. It never authenticates Cloud or shares.
- **Development console** (`.dev` builds only): the host also serves its
  own frontend bundle on `http://127.0.0.1:27183/` (an ephemeral port when
  that one is taken) and answers
  the console's account routes for itself — `/v1/auth/me`, a `/v1/devices`
  roster naming this host as device `host`, and `/v1/devices/host/ws`
  carrying the protocol above. The entry URL (Settings → Remote access →
  Local console) is `/?device=host&token=<per-launch token>`; the document
  response to it sets an HttpOnly `SameSite=Strict` session cookie named
  after the port (browsers key cookies by host, so two development hosts
  must not share one), and the URL stays complete rather than redirecting
  the token away, so it can be reloaded or pasted into another browser
  while the launch lasts. The session is the launch, not an account: the
  gate's `GET /v1/auth/login` returns the page to the console and
  `POST /v1/auth/logout` returns it to the gate, and neither moves the
  token or the cookie. Every account route and the socket require that
  cookie and, when a browser sends one, an `Origin` equal to the console's
  own. Loopback cookies reach every port on the host, which is inherent to
  local tools and not defended against. The window never uses this origin,
  and a release build never opens the port.

The relay's server implementation and HTTP surface (OAuth routes, the devices
API, and schema) live in the openseek-api repository, which also documents
that account layer. This repository keeps
only the desktop-side connection code in `desktop/backend/remote` and the four
control-frame definitions in `desktop/backend/tunnel`.

## Errors

| code | meaning | v1 equivalent |
|---|---|---|
| `-32700` | unparsable frame | — |
| `-32600` | not a valid JSON-RPC request | — |
| `-32601` | unknown method | 404 unknown op |
| `-32602` | params failed to decode, or a `PayloadError` | 400 `PayloadError` |
| `-32000` | the method ran and failed (a busy conversation, a refused path, a git refusal, an unexpected failure, …) | 409 / 500 |

`error.message` is the user-facing text: the failing error's own message.
Clients show it and do not branch on the code, so failures of every kind
share `-32000`; an error type a method raises needs only a message written
for the person reading it. `error.data` is unused for now.

## Connection lifecycle: reconnect = resync

There is no stream-resume machinery: no connection cursor and no replay of
transient notifications. (The one sequence that exists is per durable record
— a store-qualified session — and durable, not per-connection:
`session.event` carries the store's own event sequence — see *The durable
transcript* below — and a reconnect recovers missed commits by re-reading,
never by replay.) The sole lifecycle exception is `agent.runs`'s targeted,
process-lifetime settlement state for owners the reconnecting client names;
it is a state query, not an event log. A connection delivers events from the
moment it exists; whatever a client missed while disconnected it recovers by
re-reading state:

1. Connect the WebSocket. The host sends `agent.connected` as the connection's
   first notification — `{protocol}`, its `HostProtocolRevision` — and again
   when its engine pump enters a serving generation. Each means the same thing
   to a client whose revision matches: re-read your state. Any other field is
   ignored, so every host's `agent.connected` decodes.
   Every conversation belongs to a registered workspace, so a broadcast store
   root names its own project (`<project>/.openseek`) and needs no anchor
   value here. The host then starts forwarding the remote delivery stream.
2. Resync: `session.list` + `agent.runs` (and reload whatever conversation
   is open via `session.load`). The client gives `agent.runs` the exact owners
   from its request-time frontier: `{session, run_id}` after Started, or
   `{session, submission_id}` while a start is in flight or delivery became
   unconfirmed before its run id arrived. The reply contains the **complete**
   in-flight set plus matching completed settlements retained by this host
   process. The in-flight set introduces runs the client has
   never seen, and any run the client still shows that the reply lacks
   ended while it was away (its terminal notification will never be
   replayed) and must be closed client-side. That negative-set decision is
   limited to the exact per-session lifecycle state the client captured before
   issuing this `agent.runs` request (idle/last run, starting `submission_id`,
   or open run id). Any local steer reconciliation caused by that negative row
   is likewise limited to the exact submission ids present at the request's
   frontier; a steer submitted while the reply is in flight keeps its own
   receipt path. Positive rows use the same frontier: a row is replayed only if
   that session still has its captured state. A new `agent.started`,
   `agent.finished`, or Send while the request is in flight therefore wins over
   both stale presence and stale absence in the older reply. A settlement is
   accepted under the same owner gate, whatever its status. One
   atomic reply may contain a predecessor settlement and that session's active
   successor, and clients apply both. The whole reply is also tagged with the
   connection generation, so no row from a pre-reconnect request crosses a
   later readiness boundary.
3. Race note: notifications may arrive before the resync replies. This is
   harmless by construction — streaming deltas are ephemeral display state,
   and every completed step is delivered durably by `session.event` (legacy
   clients also receive the full `agent.event` message). A client buffers
   commits while loading and reconciles them against the snapshot watermark.

What this costs, deliberately: transient events that occurred while
disconnected (`usage` ticks, steer receipts, background notices) are gone —
none of them carry state a resync cannot rebuild or safely ignore. A run
that *finished* while the client was away is visible through `session.load`;
its targeted `agent.runs` settlement supplies the lifecycle outcome. A run
that recorded nothing loads as an empty transcript rather than a failure, so
"nothing was committed" needs no separate proof. Settlements live only for the
host process lifetime, so after a restart a pre-restart submission has no
lifecycle settlement to look up. It is not therefore unresolvable: the record
outlives the host, so `session.load` shows whether the prompt landed. The
host does not deduplicate a resent prompt, so a client that resends one it
could not confirm risks a second copy of the text; read the record first.

Slow clients are disconnected, not throttled and not silently dropped
frame-by-frame: when a connection's outbound queue overflows, the host
closes it, and the client reconnects into the resync path above.

The in-process bridge does not use WebSocket reconnect or capability
negotiation. It can still be recreated across a host restart: each
`BridgeReady` transition makes the desktop rebuild host-derived state, so that
readiness resync follows the same idempotent, race-tolerant rules.

## Method catalog

`params` is always a JSON object; `{}` when a method takes nothing.
Optional fields (`?`) are absent when unset — the protocol never encodes
absence as `""`, `0`, or another in-band sentinel, on either side.

### agent.* — runs

Run ids are opaque strings minted by the host, one per accepted prompt.
They use 128 bits of OS randomness and are not intentionally reused across
host restarts, so a client may safely retain a pre-restart run id. Clients
compare them for equality only.

`submission_id` is a separate, optional opaque string minted by the client.
It must contain non-whitespace content and be at most 128 UTF-8 bytes; the host
treats a blank or overlong value as absent rather than retaining or echoing it.
On `agent.start` the host echoes it unchanged in the corresponding
`agent.started`; on `agent.steer` it is echoed in that submission's eventual
`steer_applied` or `steer_dropped` event. This identifies the exact live
submission that owns the returned run or receipt, even when two steers have
identical text. The host passes the steer ID through the engine command and
runtime queue; an applied steer records it on its durable `User` item. Receipt
routing uses that ID only, never message text. Untagged receipts cannot settle
a tagged pending steer. The `agent.started` echo establishes run ownership but not
durability—it is emitted before the host writes the prompt. An `agent.start`
result of `accepted` proves the complete stdin command was written, not that
the User item reached the store; the durable proof is the `session.event`
commit carrying that `submission_id` on its `User` item, which is what a
client should settle its draft on.

This is lifecycle correlation only; durable transcript items still come from
`session.event`. Old clients omit it, and old hosts omit the echoes.

| method | params | result |
|---|---|---|
| `agent.start` | `{task, session, submission_id?, model?, thinking?, approval?, max_steps?, workspace?}` — `session` is a required non-blank durable conversation id. `thinking`, when present, is `no`, `high`, or `max`; `approval`, when present, is `ask`, `review`, or `always`. No credentials or store path are accepted: the host resolves settings and durable placement; `workspace` is honored only when registered. A session bound to one of the workspace's worktrees (`worktree.create` binds at creation) runs in that checkout — the start never names or mutates worktrees | `{run_id, status, …}` — `accepted` after the complete prompt command is written; a post-`started` write failure returns `failed`, while pre-`started` failures use the error response. Every reply that returns names the run it opened; the host does not deduplicate a resent `submission_id` |
| `agent.cancel` | `{run_id?}` (absent = the latest run) | `{run_id?}` — the run the cancellation reached, absent when no turn was open. Absence is an answer, not a failure: a Stop racing a turn that just ended wanted the run over, and it is. The call fails only when the cancellation could not be delivered, which means the turn is still running and nobody asked it to stop. Delivery is not the end of the turn — the run ends through its own `agent.finished` |
| `agent.steer` | `{text, run_id?, submission_id?}` | steer outcome |
| `agent.command` | `{session, command, run_id?, model?, thinking?, approval?, max_steps?, workspace?}` — `command` uses native OpenSeek JSON. Settings restore an idle session when needed. Run-bound commands require an exact run ID belonging to this session; autonomous goal continuation remains unsupported | `{accepted}` acknowledges host admission only. Native events and durable session records confirm the command result; acceptance does not finish a turn or confirm persistence |
| `agent.runs` | `{known?: [{session, run_id?, submission_id?}]}` — each selector must carry a run or submission id; `{}` remains valid | `{runs: […], settled: […]}` — every in-flight run's `agent.started` params plus selector-matched `{run_id, session, submission_id?, status, exit_code?}` lifecycle settlements. Every settlement a selector names is replayed, whatever its status: how much the run committed is a question the transcript read answers. Active and settled state are captured atomically |

All three engine-spawning requests use the same `thinking` setting. A present
value overrides `OPENSEEK_THINKING`; an older client that omits it inherits
that environment value and then the `max` default. The setting is part of the
host's process identity, so changing it replaces an idle process rather than
silently continuing with the previous reasoning mode.

`approval` works the same way and becomes the engine's `--approval`: `ask`
sends each permission question to the client as `approval_requested`, and
`review` lets a reviewer subagent decide first, so only the questions it
cannot settle reach the client. `always` (formerly `yolo`) grants each request
immediately, emitting `approval_requested` followed by `approval_resolved`.
An absent value defaults to `ask`; older hosts ignore the field.

Notifications:

| method | params |
|---|---|
| `agent.started` | `{run_id, submission_id?, session, engine, model, max_steps, session_root?}` — `session_root` is a host-derived durable-store fact, never a client-selected path; the prompt bubble comes from its own `session.event` commit |
| `agent.event` | `{run_id?, session, event: {…}}` — the engine's event object (`assistant_delta`, `stream_retry`, `tool_result`, `agent_finished`, …); steer receipts carry the engine-echoed optional `submission_id`. `stream_retry` carries `{attempt, max_attempts, reason}`: it clears only the failed attempt's transient deltas and announces the retry the engine is waiting to make. `run_id` is absent for events emitted before any run of the engine process's lifetime (a compaction on a freshly spawned engine), which route by `session` |
| `agent.error` | `{message, run_id?, exit_code?, diagnostics?}` |
| `agent.finished` | `{run_id, status, answer?, exit_code?}` — the run's outcome, published when the engine's stdout event that ends the turn arrives, or at the engine's death for a turn whose event never came (`failed`). The durable record renders the conversation and never settles a run: the two travel independently, so a client may see this before, after, or without the matching `session.event` commit |

### session.*

| method | params | result |
|---|---|---|
| `session.list` | `{}` | the session index |
| `session.search` | `{query, include_archived, generation?, limit?, include_titles?}` | `{hits: [{session, workspace, title, archived, updated_at_ms?, title_matched, excerpt?: {text, role, match_start, match_end}}], errors: [string], has_more, generation, cancelled, body_error?: {code, message}}` — literal title and persisted user/assistant message-body search across registered project workspaces on this host (excluding retired standalone chat storage). When `include_titles` is `false` (default `true`), skips scanning all workspace session directories for titles, runs only the `cli/rg` body search, and reads title/mtime on demand for matched conversations. Trims query whitespace, ignores case, and excludes session IDs, headers, tool calls/results, hidden reasoning, runtime notices, summaries, and terminal metadata. Body search runs the host's pinned `cli/rg` runner through `moonx` with a JSON-escape-aware pattern and verifies decoded visible message text, returning the first verified excerpt per conversation and deduplicating conversations whose title and body both match. Empty queries return no hits. Includes archived records only when requested, orders newest first, bounds results by `limit` (up to 100), cancels older generations on the same connection, reports store failures in `errors`, and reports `cli/rg`/toolchain failures in `body_error` alongside any title hits. |
| `session.cancel_search` | `{generation}` | `{}` — cancels any active `session.search` on this connection up to `generation` |
| `session.load` | `{session, workspace?}` — a non-blank workspace must still be registered; omitted/blank locates the session across registered stores, then the global store | `{session: <the durable session JSON>, watermark?}` — current hosts include `watermark`, the highest event `sequence` the snapshot contains (0 for an empty record); older hosts may omit it, in which case clients derive it from the stored events' own sequences. |
| `session.load_archived` | `{session, workspace?}` — the same store selection rules as `session.load`, but reads only from that store's archived twin | `{session: <the durable session JSON>, watermark?}` without restoring or otherwise changing the archived record |
| `session.list_archived` | `{}` | the archived index |
| `session.artifacts_list` | `{session}` | `{artifacts: [{type, url}]}` — the saved PR and remote branch associations for the live OpenSeek session; no metadata lookup. An absent sidecar or a session with no live durable record returns an empty list; read/parse failures are errors |
| `session.artifacts_remove` | `{session, artifact: {type, url}}` | `{artifacts: [{type, url}]}` — removes this exact type and URL from the latest saved list and returns the remainder. Requires a live durable record; does not close the PR, delete the branch, or change the checkout |
| `session.rename` | `{session, workspace, title}` — all fields are required; `workspace` must name the registered store that owns the live record, and `title` must be non-blank | `{}` — atomically writes display metadata beside the append-only transcript, so a running conversation can be renamed without rewriting its history |
| `session.edit` | `{session, workspace, through?, model, source_title, source_sequence, task, images, attachment_paths, thinking?, approval?, max_steps?}` | `{session, title}` — edits in a fork/new conversation, submits the message, then deletes the unchanged source after the message is saved |
| `session.fork` | `{session, workspace, through, model, source_title, side_chat?}` — `workspace` must name the registered store that owns the live record; `through` is the `sequence` of the turn-ending event to copy up to; `model` is the model the fork's system prompt is written for; `source_title` is the title the client shows for the original; `side_chat: true` makes the fork a side chat of `session` | `{session, title}` — the new conversation's id, minted by the host, and its title. A side chat is named `<session>-sc-<token>`, `<token>` being 8 random lowercase hex digits, shares the source's checkout, and belongs to the source's family: it is archived, restored, and deleted with it, and clients show it beside the source rather than as a conversation of its own. A side chat cannot open side chats of its own, and is refused once the source has been archived or deleted — also by another host attached to the same project, which takes the store's archive lock for the whole fork. Runs the engine's `sessions fork`, which copies the conversation's own record up to `through` and gives the fork the system prompt a new conversation started in that directory would get. A fork of a workspace-root conversation works in the workspace root. A fork of a worktree conversation gets a worktree of its own (a `worktree.changed` broadcast lists the new row, whose `sessions` is the fork alone): a detached checkout at the original checkout's HEAD, with the original's `base`. The original's uncommitted changes are not carried. The engine's `[session forked]` notice, which follows the copied history, tells the fork's model that its files were not copied; for a fork in a new worktree the host adds (through `sessions fork --notice`) how that checkout was made and up to 20 paths the original had uncommitted. A fork whose record was written is a fork that was made: the reply reports it even when the engine failed afterwards, and a request cancelled after that point still leaves the fork with its worktree, titled, and announced by `session.changed`. Subagent descendant transcripts, job logs, and scratch files are not copied. Refused for a `through` that is not the end of a turn, a subagent transcript, a worktree conversation whose checkout is gone, and a conversation that is archived or moving |
| `session.archive` | `{session, force?}` | success returns the archived session index (the legacy `{groups}` shape) and moves the conversation plus every sibling `<session>-sr-N` descendant transcript and `<session>-sc-<token>` side chat as one family. If another host attached to the project opened a side chat of the conversation after this archive found the family, the archive is refused with a message asking to try again, and nothing moves. A dirty checkout returns `{kind:"needs_force", worktree, dirty_paths, dirty_path_count}` without changing durable state; `dirty_paths` previews up to 8 paths and `dirty_path_count` counts all status rows. Clients show a discard-confirmation dialog and retry with `force` only after explicit confirmation. On success the conversation's checkout goes with it, but its name/branch/session placement remains registered (the branch survives; a `worktree.changed` broadcast reports `present: false`). A checkout another bound conversation still works in is left untouched — no dirty check, no broadcast — and goes with the last conversation holding it; the archived conversation keeps its placement there. "Dirty" means tracked modifications or non-ignored untracked files; ignored files count as disposable and are removed with the checkout, matching `git worktree remove`'s own semantics |
| `session.unarchive` | `{session}` | outcome — restores the conversation and every archived subagent descendant record together. A retained worktree placement whose checkout was removed returns as missing, so clients offer Repair before any agent, terminal, or file operation can continue |
| `session.delete_check` | `{session, workspace}` | `{checkout?}` — read-only: what `session.delete` would remove besides the conversation's records. `checkout` is `{worktree, dirty_paths, dirty_path_count}` when the conversation is the last holder of a worktree whose checkout is on disk in that project, and absent otherwise; `dirty_paths` previews the checkout's uncommitted and untracked paths and is empty for a clean one, whose ignored files are removed all the same. A client asks before it shows its confirmation, so the dialog states what the host will do |
| `session.delete` | `{session, workspace, worktree?, force?}` | permanently deletes the live conversation record from the exact host-listed project store, with every live subagent descendant and side chat record in that store (refused with a message asking to try again if another host opened a side chat of it after the delete found the family), without a stop in the archive (a descendant archived on its own earlier stays archived as its own row). Success returns `{kind:"deleted"}` and carries no index: each removed identity is announced as `session.changed` with `change:"deleted"`. The conversation's checkout in that project is removed only when no other live conversation holds it; its own worktree placement is dropped and broadcast; project files and committed work remain. The request agrees to exactly what the caller's confirmation showed: `worktree` names the checkout it said would be removed, and `force:true` agrees to discard that checkout's uncommitted changes. If more would go — a checkout the request did not name, or changes it did not agree to discard — nothing changes and the reply is `{kind:"unconfirmed", checkout}` for the caller to confirm again. The operation refuses unknown stores and running/compacting family members |
| `session.delete_archived` | `{session, workspace}` | permanently deletes the archived conversation record from the exact host-listed project store and every archived subagent descendant record in that store, then returns the archived index. Its retained worktree placement is removed and broadcast — the registry row itself only with its last bound conversation — but project files and the Git branch remain. The operation refuses unknown stores, live records, and running/compacting family members |

- `session.edit` uses the existing completed-answer fork when `through` is present, except that the edit is bound to the source's worktree instead of getting one of its own: it replaces the source, and takes over the checkout once the source is deleted. Editing the first message creates a new identity in the source checkout. Its title makes the identity discoverable before the first send, with no reservation marker or changes to the session log format. The host stages attachments and submits the revised prompt through the normal start path, then waits for that prompt's durable User receipt before deleting the source. The existing deletion claim excludes this host’s source activity, and source sequence validation runs before and after moving the source record into `deleting` (rolling the move back if another host appended in between) without holding an open lock inside the moved directory. Deletion reuses `session.delete`, including its existing family behavior, busy checks, follower drain, and checkout protection. Errors propagate normally; there is no automatic resubmission, idempotency cache, or cleanup retry protocol. The frontend disables editing while work is running and keeps the original transcript visible until the request completes. Ordinary `session.fork` remains unchanged and preserves its source.


Notifications:

| method | params |
|---|---|
| `session.event` | `{session, sequence, session_root, event: {sequence, ts, item}}` — one durably **committed** store event, `event` verbatim as `session.load` carries it in `events`. `session_root` is the durable store root the commit was read from: session ids are not globally unique across stores, so the durable identity is `(session_root, session)` and a client must never merge same-id records from different stores; see *The durable transcript* below |
| `session.artifacts_changed` | `{session}` — broadcast to connected clients of the writing host after an artifact attachment or removal is saved. Re-read `session.artifacts_list`; this notification carries neither the new list nor PR metadata |
| `session.changed` | `{change: "archived" \| "unarchived" \| "deleted" \| "renamed" \| "created", session, workspace}` — broadcast to every client (the requester included) when a record moves between stores, is permanently deleted, changes display title, or is created by `session.fork` (`session` is then the new fork); `workspace` is the owning project path, so same-ID records in other project stores remain untouched. A family operation emits one fact for the parent and each descendant subagent record. Recipients apply each store-qualified fact immediately, keep placement facts authoritative over already-in-flight unversioned list replies, and re-read both lists. A new connection starts a fresh list round. |

#### Session artifacts

The `session.artifacts_*` commands above serve authenticated Desktop frontends.
The agent-facing [host MCP tools](../../desktop/backend/mcp/README.md#session-artifacts)
are `artifacts_list({})` and `artifacts_attach({type, url})`; their session
identity comes from the bearer grant, never from tool arguments. MCP exposes
only listing and attachment. Frontends can list and remove artifacts. Each
attach or UI removal edits the latest saved list under a shared lock, so
concurrent callers preserve unrelated additions. Neither interface exposes
whole-list replacement.

Entries in `artifacts.json` beside the transcript contain a required `type`
(`pull_request` or `branch`) and `url`, under an `artifacts` array. Saving
normalizes surrounding whitespace and trailing slashes, preserves insertion
order, and deduplicates by `(type, normalized URL)`. The host validates basic
HTTPS syntax without remote lookup or checkout changes. Invalid arguments
leave the list unchanged. Archive/restore moves the sidecar with the session;
writes share the archive lock and revalidate the live record before committing.

Clients can re-read `session.artifacts_list` after `session.artifacts_changed`.
The notification carries no metadata; a client that wants an attached pull
request's title and state asks `github.pull_request_summary` for its URL. Removing an
artifact changes only the association: it does not close a PR, delete a
branch, or change a checkout.

#### The durable transcript: snapshots + commits

A conversation's durable transcript has exactly two sources: the
`session.load` snapshot and the `session.event` commits that follow it. A
commit exists **if and only if** its item is in the session's durable
record, and `sequence` is the item's one-based position there — contiguous
per store-qualified session. Everything else on the wire is transient stream
or lifecycle
state: commit-aware clients may show deltas live, but full semantic messages,
transient lifecycle notifications, and steer receipts never append transcript
items — their durable form arrives as a commit. A remote WebSocket receives
the lightweight forms described above instead of duplicate full semantic
payloads.

Client algorithm, per store-qualified session — the `(session_root, session)`
pair, since one id may hold independent records in two project stores at
once: keep a watermark `W`, starting at the
snapshot's. For each `session.event`: `sequence ≤ W` → drop (re-broadcasts
and load/commit races are harmless by construction); `sequence == W + 1` →
apply and advance; `sequence > W + 1` → a gap (missed broadcasts — a slow
client kicked, a host restart, an external CLI writer): re-read via
`session.load`, buffering commits that arrive meanwhile, and reconcile them
against the new snapshot's watermark.

The host broadcasts commits while it manages a live writer for the session
(an engine process, spawn to exit — the exit is preceded by a final sweep of
whatever the engine persisted last). Between engines nothing writes on the
host's behalf, so there is nothing to broadcast; anything an *external*
writer (the CLI sharing the session) appends meanwhile surfaces as a gap on
the next commit, which the reload answers. Compaction appends its durable
summary to the log; existing sequences never renumber, so the summary's
commit still applies contiguously.

If the final sweep itself fails, the follower stays installed and a later
lifecycle drain — a replacement spawn, an archive, a detach — retries it. The
run is still reported as finished; what the conversation holds is learned by
reading it, and a record that was never created reads as an empty one.

Old clients ignore `session.event` and keep building the transcript from
`agent.event` as before. Old hosts never send `session.event`, ignore the
capability notification, and omit the top-level `session.load.watermark`.
A separate generation of hosts predates the store-qualified contract: such
a host omits `session_root` from both `agent.connected` and `session.event`.
The bundled client does not interoperate with them (the desktop frontend and
host ship in lockstep — a rootless `agent.connected` never reaches readiness
and a rootless commit is dropped as malformed); a third-party client that
chooses to accept them falls back to id-only identity, knowing same-id
records from different stores become indistinguishable.
A new client derives the watermark from the snapshot events' own `sequence`
fields and performs one generation-tagged background `session.load` when a
named run reaches `agent.finished`. That post-terminal snapshot is the
compatibility/final-consistency path for the full semantic items the new
client deliberately does not append from `agent.event`. If an older snapshot
is already in flight, the client keeps reads single-flight and schedules one
fresh generation after it settles; commits received from a new host remain
buffered and are filtered against the resulting watermark as usual.
Only completion, context-yield, and max-step statuses prove that the semantic
log followed a successful Terminal append; failure and abort statuses are
written from a catch block whose append may itself have failed. A client
infers nothing from that: the host attributes a recorded Terminal to the run
that was open when it read it, and the snapshot read reports what the record
actually holds.

Likewise, an old host's `agent.started` has no `submission_id`. The exact
`agent.start` response still carries the request's run id, so a client may use
that response to settle its local submission after the id-less Started push
has opened the same run.

### schedules.*

| method | params | result |
|---|---|---|
| `schedules.list` | `{}` | `{entries, runs}` |
| `schedules.save` | `{id?, spec, run_now}` | `{status: "changed", state}` or `{status: "refused", reason}` |
| `schedules.action` | `{id, action}` | same as `schedules.save` |

`state` has the `schedules.list` shape. Actions are `pause`, `resume`, `run`,
`stop`, and `delete`. See [schedule types](../../schedules/types.mbt) for the
specification and refusal reasons.

### connectors.*

| method | params | result |
|---|---|---|
| `connectors.list` | `{}` | `{connectors, authorization, error}` |
| `connectors.connect` | `{id, attempt}` | same as `connectors.list` |
| `connectors.poll` | `{id, attempt}` | same as `connectors.list` |
| `connectors.cancel` | `{id, attempt}` | same as `connectors.list` |
| `connectors.disconnect` | `{id, attempt}` | same as `connectors.list` |

The [connector messages](../../connectors/types/connectors.mbt) require the
`attempt` field even when it is `null`. Replies likewise include `authorization`
and `error`, each `null` when absent.

### settings.* — host-owned engine settings

The **host** stores engine settings and API keys in `engine-settings.json`
in its runtime directory. Clients can submit keys with `settings.set`, but
status replies and notifications never return keys or OAuth tokens. Runs read
the store at config time, so a change replaces the conversation's engine
process on its next start.

`provider` selects the chat endpoint:

- `deepseek`, `glm` (Z.AI), and `openrouter` use provider-specific API keys.
- `custom` uses an OpenAI-compatible chat-completions URL with an optional key.
- `moonbit365` uses the signed-in MoonBit 365 account for the hosted DeepSeek proxy.
- `openai_oauth` uses the host's ChatGPT Plus/Pro OAuth sign-in directly through
  the OpenSeek engine. Credentials are not forwarded over SSH.

`openseek` and `openseek-staging` are legacy aliases for `deepseek`, not
`moonbit365`. The update channel is always `production` and remote
access always targets the SeekMoon relay origin: both live on the
SeekMoon origin independently of the chat provider. A settings commit
still signs out a session whose issuer no longer matches the origin.

| method | params | result |
|---|---|---|
| `app.info` | `{}` | `{version, console_url?}` — the installed package version and a development build's loopback console URL |
| `settings.get` | `{}` | the status shape below |
| `settings.set` | `{expected_revision?, provider?, providers?: {[name]: {api_url?, api_key?}}, followup_behavior?, prompt_source?, custom_prompt?, models?}` | the status shape below, post-write |
| `settings.test` | `{revision, model?}` | `{}` or `{error}` — short streamed text probe of the selected provider at the given settings revision |
| `settings.balance` | `{}` | [balance or quota reply](../../desktop/protocol/api_balance.mbt) with `status` `reported`, `quota`, `unsupported`, or `failed` |

`settings.set` rejects a stale `expected_revision` or an unknown provider.
Omitted or null fields stay unchanged. Provider entries merge independently;
blank `api_key` or `api_url` strings clear the corresponding stored value.
Only `custom` accepts `api_url`. Neither account-based provider accepts `api_key`.

`followup_behavior` is `steer` or `queue`. `prompt_source` selects
`builtin_moonbit_guide` or `custom`; `custom_prompt` holds the user's text.
`models` replaces the ordered list of `{id, label?, context_window}` entries.
Send `[]` to clear it; status omits `models` when empty.

Example status, also the params of a `settings.changed` notification:

```json
{
  "revision": 7,
  "provider": "deepseek",
  "providers": {
    "deepseek": { "has_api_key": false },
    "glm": { "has_api_key": false },
    "openrouter": { "has_api_key": false },
    "openai_oauth": { "has_api_key": false },
    "moonbit365": { "has_api_key": false },
    "custom": { "has_api_key": false }
  },
  "followup_behavior": "steer",
  "prompt_source": "builtin_moonbit_guide",
  "custom_prompt": ""
}
```

For `moonbit365` and `openai_oauth`, `has_api_key` indicates sign-in, not a
stored API key. `api_url` is omitted when unset; a signed-in `moonbit365`
entry includes the account's proxy URL.

Successful writes are serialized and increment `revision` before the status
is returned and broadcast. Clients ignore a lower revision within one host
connection generation. `BridgeReady` starts a new generation and resets that
comparison because the host process may have restarted its counter.

Notification:

| method | params |
|---|---|
| `settings.changed` | the status shape — broadcast to every client (the requester included) after each successful `settings.set`, so every page renders the same configuration |

### workspace.*

| method | params | result |
|---|---|---|
| `workspace.list` | `{}` | `{workspaces: […]}` |
| `workspace.add` | `{path}` | the updated list |
| `workspace.remove` | `{path}` | the updated list — refused while any conversation operation is still being prepared, or while a run/compaction in that workspace is active; idle engines and their final follower scan are drained before the registry entry is committed |
| `workspace.reorder` | `{paths}` | the updated list — persists the requested display order across registered workspaces (omitted or newly added entries keep their relative order at the tail) and broadcasts `workspace.changed` under the registry lock |
| `workspace.settings_get` | `{workspace}` | `{workspace, worktree_mode}` — the workspace's desktop-owned settings (`<workspace>/.openseek/settings.json`); `worktree_mode` says whether a NEW conversation starts in a fresh bound git worktree instead of the workspace root, and a missing file or field reads as the Local default (`false`). Only a registered workspace may be read |
| `workspace.settings_set` | `{workspace, worktree_mode}` | the committed `{workspace, worktree_mode}` — the write and its broadcast are one serialized commit; unknown fields a newer build stored in the file survive the rewrite |

Notifications:

| method | params |
|---|---|
| `workspace.changed` | `{workspaces: […]}` — the canonical post-commit registry list, broadcast to every client while the host still holds its registry serialization lock; recipients invalidate older `workspace.list` replies before adopting it |
| `workspace.settings_changed` | `{workspace, worktree_mode}` — one workspace's committed settings, broadcast to every client (the requester included) after each successful `workspace.settings_set`; recipients invalidate older `workspace.settings_get` replies for that workspace before adopting it |

Removing a workspace only hides its registry entry; it does not delete the
directory or sessions. Clients keep the workspace attached to already-open
conversation state, so a stale attempt names that now-unregistered path and
is rejected instead of silently relocating the session into the global store.

That workspace hint is part of a client's resume state. A protocol client
that persists a workspace session across a host restart must persist and send
its `workspace` too: once the workspace is no longer registered, an omitted
hint leaves a missing id indistinguishable from a brand-new session.
The current wire has no persistent detached-session tombstone; the bundled
client retains the hint and therefore gets the intended rejection.

### worktree.*

Worktrees of a registered workspace: isolated checkouts at
`<workspace>/.worktrees/<name>` on a fresh branch
`openseek/<name>` — a conversation's execution environment. A worktree is
created for one conversation and a conversation runs in at most one worktree;
further conversations can be bound to the same worktree and then work in the
same checkout. Durable history stays in the workspace's own store.

| method | params | result |
|---|---|---|
| `worktree.list` | `{workspace}` | `{worktrees: [{name, branch?, base, sessions, path, present}]}` — read-only; `sessions` lists every bound OpenSeek conversation; a checkout deleted outside the app reports `present: false` |
| `worktree.create` | `{workspace, session}` | `{name, worktrees: […]}` — creation IS the binding: the worktree belongs to `session` from birth, and the session doubles as the idempotency key, so retrying a lost reply returns the existing binding instead of a second checkout. The session must be genuinely NEW — durable history in any store, a binding in any workspace's registry, or an in-flight first turn all refuse. The workspace must be the repository's toplevel — a repository-subdirectory workspace refuses worktrees. The host generates the name (`wt-N`, the smallest free across the registry, the `.worktrees` directory, and `openseek/*` branches); clients never name worktrees. Serialized with workspace detachment |
| `worktree.remove` | `{workspace, name, force?}` | Returns the updated list. The host refuses removal while a bound conversation is busy. If the worktree registration or its members change while engines close, refresh the list before retrying. `force` only permits discarding uncommitted changes. Committed work remains reachable through the recovery ref or legacy branch. A registry entry whose checkout is already gone is pruned. Protocol clients can use this operation for orphan cleanup. The bundled UI uses conversation archival instead. |

Notifications:

| method | params |
|---|---|
| `worktree.changed` | `{workspace, worktrees: […]}` — the authoritative list for that workspace, broadcast to every client after create/remove registry commits and after Archive removes a retained placement's checkout |

### git.*

| method | params | result |
|---|---|---|
| `git.branch` | `{session, cwd?, base_hint?}` | `{branch?, diffstat?}` — the checked-out branch of the conversation's working directory (detached HEAD reads as its short hash), and the branch's whole line delta. `base_hint` is the branch this work merges into: the host measures from `origin/<base_hint>` when that ref exists, otherwise from `origin/HEAD`, and clients that know a pull request's base send it because nothing local can derive one. `diffstat` is `{added, removed, files, base?, partial}`, measured from where the branch left that ref all the way to the working tree — committed and uncommitted alike, untracked files included. `base` names the ref actually measured from and is absent when the repository offered none, leaving the count to cover uncommitted work alone; `partial` marks a count that stopped short of every untracked file, so it reads as a floor rather than a total. Both fields are absent when the directory is not a git repository or git is unavailable, and `diffstat` alone is absent when the diff itself failed |
| `git.pull_request` | `{session, cwd?}` | `{pull_request?, compare_url?, branch?}` — what GitHub says about the branch that working directory has checked out, read through the user's own `gh` CLI. No `gh`, no authentication, no GitHub remote, and a detached HEAD all answer with nothing rather than an error. `branch` is the branch the host read from `HEAD`, so a checkout that moved mid-request is detectable. `pull_request` is `{number, title, state, draft, url, base, additions, deletions, changed_files, checks?}`, where `base` is the branch it merges into (the exact value for `git.branch`'s `base_hint`) and `checks` is `{passed, failed, pending}` over the head commit's rollup. `compare_url` is offered instead, for a branch with no pull request that the resolved repository already has |

### github.*

| method | params | result |
|---|---|---|
| `github.pull_request_summary` | `{url}` | `{pull_request?}` — what GitHub says about the pull request at `url`, read through the user's own `gh` CLI against the repository the URL names, with no checkout or session involved. `pull_request` has the shape `git.pull_request` answers with, without `checks`. The URL is untrusted data (an agent may have attached it), so the lookup drops `GH_ENTERPRISE_TOKEN`/`GITHUB_ENTERPRISE_TOKEN` unless the URL's host is `GH_HOST`. A URL that is not a pull request's answers `{}`; a missing `gh`, a failed or timed-out lookup, and unreadable output are errors |

### fs.* — host file access

Filesystem requests normally name their concrete absolute resource paths
directly. `fs.read_file` also accepts an explicit absolute `root` paired with a
relative `path`; it carries no conversation id. `fs.browse` keeps its
picker-specific starting-point behavior.

| method | params | result |
|---|---|---|
| `fs.read_file` | `{path, root?}` (`path` is absolute without `root`; otherwise `root` is absolute and `path` is relative to it) | `{kind: "content", content, absolute, sig}` \| `{kind: "binary_content", data_base64, media_type}` \| `{kind: "binary"}` \| `{kind: "oversized"}` |
| `fs.read_directory` | `{path}` (absolute directory) | `{entries: [{name, is_dir}]}`, directories first |
| `fs.search_files` | `{path, cache_key, query, max_results, generation}` (`path` absolute root) | `{files: […], from_cache, limit_hit, cancelled}` — VS Code-style cache-session query returning root-relative paths; `max_results: 0` populates without returning rows, Quick Open requests at most 512 |
| `fs.cancel_search_files` | `{cache_key, generation}` | `{}` — cancels one query while allowing cache population to finish |
| `fs.clear_file_search_cache` | `{cache_key}` | `{}` — retires one search cache session and its outstanding work |
| `fs.search_text` | `{root, query, regex, case_sensitive, whole_word, include_glob, exclude_glob, session_key, generation, max_results}` (`root` absolute; include/exclude are comma-separated VS Code-style globs) | `{root, generation, matches: [{path, line_number, preview, preview_start_column, ranges: [{start_column, end_column}]}], match_count, file_count, limit_hit, cancelled, error_code?, error_message?}` — bounded workspace grep using bundled ripgrep; paths are root-relative, line/preview columns and exclusive range ends are one-based UTF-16. Success omits both error fields; failures include both, and `error_code` distinguishes `invalid_regex`, `invalid_glob`, `permission_denied`, `rg_unavailable`, `invalid_request`, and `search_failed` |
| `fs.cancel_search_text` | `{session_key, generation}` | `{}` — cancels that generation and records a bounded recent monotonic cancellation frontier; a newer generation in the same session automatically cancels its predecessor |
| `fs.stat_files` | `{paths}` (absolute) | `{stats: [{path, signature}]}` — each `path` echoes its absolute input; `signature` is `{kind: "present", sig}` with the opaque mtime signature `"{seconds}:{nanos}"`, `{kind: "missing"}` when the path no longer resolves to a file, or `{kind: "failed", message}` for any other stat error |
| `fs.watch` | `{path, files, directories, recursive?, generation}` (`path` absolute; `generation` string) | `{}` — replaces the connection's single watcher; success means the native watcher has scanned its initial tree and emitted its baseline, while setup failure rejects this request; `files` and `directories` are relative to `path`, each directory keeps its immediate children observable, `recursive=true` additionally watches every non-pruned descendant, and clients use a page-unique namespace plus a monotonically increasing counter for `generation` |
| `fs.unwatch` | `{}` | `{}` — stops watching when the panel is closed and it has no open tabs |
| `fs.browse` | `{path?}` (absent = home; leading `~` expands) | `{path, parent?, entries}` — subdirectory names, sorted, dotfiles skipped |

Notification:

| method | params |
|---|---|
| `fs.changed` | `{root, baseline, events: [{kind, path, old_path?}], generation}` — `root` is absolute; `baseline=true` follows watcher attachment; later batches use `modify` / `create` / `remove` / `rename` events with root-relative paths; the string `generation` echoes the owning `fs.watch` request |
| `fs.watch_failed` | `{root, message, generation}` — a watcher stopped after its `fs.watch` request had successfully activated it; setup failures reject `fs.watch` directly, and the string `generation` keeps a delayed runtime failure from attaching to a replacement or reloaded page |

The path arrays are always present, including when empty. A watcher replacement
emits a baseline after it has scanned the selected paths and before its request
returns, so the client can reconcile changes that raced the replacement.

Text search mirrors VS Code's default ripgrep contract: it follows local
`.gitignore`, `.ignore`, and `.rgignore` files without inheriting parent or
global ignore files, includes hidden source files, follows symlinks, ignores
`RIPGREP_CONFIG_PATH`, matches globs and ignore files case-insensitively outside
Linux, and skips binary or files larger than 16 GiB. Directory
exclusions start with VS Code's default `files.exclude` and `search.exclude`
globs. Like the Search view, comma-separated patterns are split outside `{...}`
and `[...]`; an ordinary `src` entry expands to both `**/src` and `**/src/**`,
`.mbt` expands as `*.mbt`, and `./src` stays relative to the selected root.
The protocol is intentionally single-root: `../`, `~/`, and absolute search
locations are rejected instead of escaping `root`. Includes are emitted first
and every default or request exclusion follows, so an exclusion wins when both
match. The Host accepts at most 20,000 occurrences and sets `limit_hit` when the
cap is reached. A connection teardown cancels every process it owns. The Host runs the
pinned `cli/rg` package (ripgrep ported to MoonBit) through the selected
MoonBit toolchain's `moonx`; installed builds do not bundle a native ripgrep.

### terminal.* — connection-scoped PTYs

Each client connection owns an independent set of PTYs. Terminal ids are
unique only within that connection, output returns only to that connection,
and closing the desktop page or browser WebSocket tears down all of its PTYs.
A reconnect therefore starts with no terminal sessions; clients must discard
their old ids and open replacements after `BridgeReady`.

PTY bytes stay byte-transparent over JSON. Output is always base64. Text input
uses `data`; byte-oriented xterm input uses `data_base64`, and exactly one of
the two fields must be present. Each output chunk occupies the host's bounded
flow-control window until the client acknowledges it. An acknowledgement for
`sequence` also acknowledges every earlier outstanding sequence for that
terminal, so a later acknowledgement covers an earlier request that did not
reach the host. Duplicate acknowledgements and sequences older than the
already-applied frontier are safe no-ops. An acknowledgement from a dead
connection must not be replayed after reconnect because the new connection
has an independent terminal-id namespace.

| method | params | result |
|---|---|---|
| `terminal.open` | `{session, workspace?, cols, rows, command?}` — resolves the conversation's workspace on the host — a session no attached workspace owns is refused rather than given a directory. With `command` (one shell command line: a composer `!` command) the session runs that instead of the interactive login shell — `$SHELL -c` on POSIX, PowerShell on Windows, with the packaged tools first on the path — and ends when it does; `terminal.exit` then carries the command's exit code, negative when a signal ended it | `{id}` |
| `terminal.input` | `{id, data}` \| `{id, data_base64}` | `{}` |
| `terminal.resize` | `{id, cols, rows}` | `{}` |
| `terminal.ack` | `{id, sequence}` | `{}` |
| `terminal.close` | `{id}` | `{}` |

Notifications:

| method | params |
|---|---|
| `terminal.output` | `{id, sequence, data}` — `data` is base64 of the raw PTY bytes |
| `terminal.exit` | `{id, code}` |

### moon.* — MoonBit project views

`moon.package_graph` is an explicit Host operation because its input cannot be
derived from the open manifest text alone. The Host verifies that `root` is the
checkout owned by `session`, resolves the root-relative `path` with physical
symlink containment, requires it to name `moon.mod`, and runs the selected
toolchain's `moon` with argv exactly `tree --package --json` in that manifest's
parent directory.

The reply is tagged on both paths. A nonzero process exit first extracts the
message from Moon's JSON `status`/`error` stdout when available, then falls back
to stderr, stdout, and finally the exit code. Malformed output and JSON with a
failure status also return `kind: "error"`; they are never passed to the UML
renderer as package-graph source.

| method | params | result |
|---|---|---|
| `moon.package_graph` | `{session, root, path}` (`root` absolute, `path` root-relative and naming `moon.mod`) | `{kind: "source", source}` where `source` is successful `moon tree` JSON, or `{kind: "error", message}` |

### lsp.*

| method | params | result |
|---|---|---|
| `lsp.open` | `{root, path}` (`root` absolute, `path` root-relative) | `{diagnostics}` — the file's diagnostics from a fresh `moon check` of its deepest containing module beneath `root`; other files' changes push as `lsp.diagnostics`. `diagnostics` absent = the check could not run; keep current markers |
| `lsp.hover` | `{root, path, line, character}` (`root` absolute, `path` root-relative, position 0-based) | `{value, markdown, has_range, start_line, start_character, end_line, end_character}` — empty `value` = no hover; served by `moon ide hover` |
| `lsp.workspace_symbols` | `{root, query}` (`root` absolute) | `{symbols: [{name, kind?, container?, path, range}]}` — served by `moon ide workspace-symbols`; result paths are root-relative |

Notification:

| method | params |
|---|---|
| `lsp.diagnostics` | `{root, path, diagnostics}` — `root` is absolute and `path` is root-relative; the diagnostics use the same array shape as `lsp.open`'s reply, and an empty array clears the file's markers |

### moonide.* — workspace navigation

All three methods accept the owning `session`, an absolute editor `root`, and a
source `path` relative to that root. Definition and References additionally
accept positive, one-based `line` and `column` numbers. The root is the actual
main checkout or linked worktree displayed by the editor; it need
not be an attached OpenSeek workspace. The host runs the bundled `moon` from
that root (`moon` on `PATH` only for a bare development host without a packaged
toolchain seed). Result paths are canonicalized for physical containment, then
mapped back under the supplied root's lexical spelling so they match existing
file/model identities. Navigation result lines and columns remain one-based;
CodeLens source ranges and action positions remain zero-based LSP coordinates.
Malformed, unknown, or root-escaping rows are omitted.

| method | params | result |
|---|---|---|
| `moonide.definition` | `{session, root, path, line, column}` (`root` absolute, `path` relative; positive 1-based position) | `{kind:"locations", locations: [{path, start_line, start_column, end_line, end_column}]}` or `{kind:"error", message}` — operational failures preserve their diagnostic text; absolute paths under the supplied lexical root, with Moon IDE's numeric ranges |
| `moonide.references` | `{session, root, path, line, column}` (`root` absolute, `path` relative; positive 1-based position) | `{kind:"locations", locations: [{path, start_line, start_column, end_line, end_column}]}` or `{kind:"error", message}` — operational failures preserve their diagnostic text; absolute paths under the supplied lexical root, with Moon IDE's numeric ranges |
| `moonide.codelens` | `{session, root, path}` (`root` absolute, `path` relative) | `{lenses: [{range, title, action}]}` — `range` and `action.position` use zero-based LSP coordinates. `action` is either `{kind:"local", position, locations}` with canonical one-based locations, or `{kind:"outside", position}` |

### skills.*

Every `skills.*` operation returns failures as `{error: string}` replies,
preserving the detailed reason across both the local Proton bridge and remote
JSON-RPC. Each operation's concrete reply type owns its success/error variants;
these are ordinary command replies, with no transport-level wrapper.

| method | params | result |
|---|---|---|
| `skills.catalog` | `{}` | `{skills: […]}` — the registry's installable skills |
| `skills.installed` | `{}` | `{skills: […], builtin_errors: []}` — bundled read-only built-ins merged with the user global library (`builtin_errors` is retained as an empty array for wire compatibility) |
| `skills.content` | `{module_name, version}` | `{content}` — the published SKILL.md |
| `skills.installed_content` | `{id}` | `{content}` — the installed SKILL.md |
| `skills.install` | `{module_name, version}` | `{installed}` |
| `skills.uninstall` | `{id}` | `{removed}` |
| `skills.set_enabled` | `{id, enabled: boolean}` | `{ok: true}` — move a user-installed entry into or out of `skills/.disabled/` |

`module_name` is the standalone skill's `owner/name` in the registry. Installed
entries with a standalone installation record include `registry: {module_name}`;
other entries omit `registry`. Every installed entry includes a required
`enabled: boolean` and `builtin: boolean`. Built-in entries are served from the
host's bundled `share/skills/` tree (`OPENSEEK_RESOURCES_DIR/skills` →
`~/.openseek/share/skills`), are always enabled (`enabled: true, builtin: true`),
and take precedence over any same-`id` directory in the user library.
`skills.set_enabled`, `skills.install`, and `skills.uninstall` refuse mutations
targeting built-in skills; clients hide toggle, update, and uninstall controls
for built-in entries across both Host and Cloud (protected by bumping
`HostProtocolRevision` to `25`). User-installed and hand-written entries remain
toggleable and previewable in both enabled and disabled states. The
installed-library reply retains the required `builtin_errors` array as `[]` for
wire compatibility.

The Installed update action reuses `skills.install` with the catalog's module,
package, and displayed version. The trusted registry guarantees that published
versions do not move backwards. After matching module and package, clients compare
the installed `source` with the catalog entry's source label: equal means no
update; different means an update is available. No version parsing is needed.
The existing install operation replaces the complete directory and provenance
through its recoverable transaction in the entry's current enabled or disabled
directory. The location is resolved after downloading, so toggling while an
update is in flight preserves the latest enablement state. New installations
default to enabled. These operations do not refresh saved session prompts.

Notification:

| method | params |
|---|---|
| `skills.changed` | `{}` — broadcast after a library mutation commits; every client re-reads `skills.installed`, including clients that did not make the request |

### auth.* — account and independent remote access

Chat and Work keep their existing shared list, transcript, and composer.
Cloud requests use the current client's account Bearer directly against
`https://cloud.moonbit365.com`; there is no Cloud login, exchange, credential
store, or `cloud.authorize` bridge command. Normal messages send only `content`,
using the server's default model credential. Client reader disposal closes SSE
without cancelling an already-running server task.

The account and remote controls share one Settings panel. The desktop uses
its local native account; a browser uses its own saved account, never a remote
computer's credential. Account changes retire the previous account's requests,
Cloud history, drafts, and browser host connections before loading replacements.

| method | params | result |
|---|---|---|
| `account.session` | `{}` | `{session?:{token,user:{user_id,login,avatar_url}}}`; native-window-only, never broadcast or served over a device channel |
| `auth.status` | `{}` | the presentation-only status shape below |
| `auth.connect` | `{}` | account sign-in through the fixed issuer; returns status without registering a device or enabling a tunnel. An existing account is reused |
| `auth.disconnect` | `{}` | retires this desktop client's account and ordinary remote registration; the environment-managed debug connector is unaffected |
| `auth.cancel` | `{}` | aborts this window's pending account sign-in; no-op otherwise |
| `auth.delete_account` | `{expected_user_id}` | local-window-only; sends `DELETE /v2/auth/account` for the confirmed user, clearing local credentials and Cloud cache on `202` or `401` and preserving the session on `reauthentication_required`, `busy`, `unavailable`, or errors |
| `openai_auth.status` | `{}` | public ChatGPT Plus/Pro OAuth status, active authorize URL, and cached live models (tokens never cross this boundary) |
| `openai_auth.login_start` | `{}` | starts an OpenAI OAuth PKCE sign-in flow (`localhost:1455/auth/callback` + manual paste fallback), broadcasts `openai_auth.changed` |
| `openai_auth.login_submit_callback` | `{input}` | completes an in-flight OpenAI OAuth login from a pasted redirect URL or authorization code, broadcasts `openai_auth.changed` and `settings.changed`, and schedules live model sync |
| `openai_auth.login_cancel` | `{}` | cancels an in-flight OpenAI OAuth login; no-op otherwise |
| `openai_auth.logout` | `{}` | removes stored OpenAI OAuth credentials and cached models; broadcasts `openai_auth.changed` and `settings.changed` |
| `openai_auth.models_refresh` | `{}` | fetches the live visible OpenAI models catalog for the signed-in account and broadcasts `openai_auth.changed` |
| `remote.access_set` | `{enabled}` | enables or revokes this host's device permission while keeping its account; ordinary UI is desktop-only, environment override refuses this operation |
| `session.share` | `{generation,source:{session,workspace,title,archived},idempotency_key,authorization}` | native publication of the owning host's capture; window-only `{kind:"local_account",user_id}` or remote `{kind:"upload_grant",upload_token}` authority, with progress returned only to this connection |
| `session.snapshot` | `{session,workspace,title,archived}` | `{html,json}` captured together by the owning host, with the existing workspace validation and record lock; usable over a device channel |
| `session.export` | same source fields | existing native-window save-dialog operation for local Work downloads |
| `session.snapshot_save` | `{session,html}` | window-only save of a client-rendered Cloud snapshot, using the same native dialog and `{path?,opened}` result; unavailable over a device channel |

Work sharing captures and uploads HTML+JSON in the owning host. The native
window selects its own account; a remote client first requests
`POST /v2/shares/upload-grants` with its own account Bearer and
`{device_id,idempotency_key}`, then passes only the returned `sug_` token and
key to that host. An invalid upload grant is a share failure, not an expired
account. The local launch-token debug console is not a registered device and
reports sharing as unsupported; connection, chat and downloads remain available.

Cloud sharing calls `POST /v1/sessions/{id}/share` with the current account
Bearer and `{idempotency_key}`. Cloud captures visible history and returns a
link; the frontend does not fetch files to upload. Downloads retain the
existing snapshot and native-save operations above.

Conversation publication allows a 100 MiB multipart body including the title,
HTML, JSON and framing. Public-content confirmation, seven-day expiry and the
immutable files and key used for internal HTTP retries are unchanged. Public
pages, previews and downloads keep `/v1/shares/<id>…` URLs. Signing in never
automatically publishes. A disconnected outer operation is not resubmitted;
an explicit new Share click captures anew with a new key. Channel/generation
checks and captured credentials fence late results.

The status shape, also the params of every `auth.changed` notification:

```jsonc
{
  "server_url": "https://moonbit365.com",
                                 // signed in: the token's issuer; signed out: the
                                 // SeekMoon relay origin — always present now that
                                 // the relay no longer depends on the chat provider
                                 // (absent only in a supervisor push)
  "connected": false,            // control WS currently registered
  "managed_by_env": true,        // present only under the OPENSEEK_RELAY_URL override
  "user":   {"login": "…", "avatar_url": "…"},   // absent when signed out
  "device": {"id": "d_…", "name": "…", "url": "…/device/d_…/chat"}  // absent when ordinary remote access is disabled
}
```

Notification:

| method | params |
|---|---|
| `auth.changed` | the status shape — pushed whenever registration state moves (connector registered, dropped, token revoked, signed out) |
| `openai_auth.changed` | the `OpenAIOAuthStatusPayload` shape below — pushed whenever ChatGPT OAuth login, logout, or background model catalog state changes |

`openai_auth.changed` and `openai_auth.*` status shape (OAuth tokens never cross this boundary):

```jsonc
{
  "signed_in": true,
  "account_id": "acct_…",                // optional
  "email": "user@example.com",           // optional
  "plan_type": "pro",                    // optional
  "login_in_progress": false,
  "authorize_url": "https://auth.openai.com/…", // present while login_in_progress
  "loopback_listening": false,
  "models": [
    {
      "slug": "…",
      "display_name": "…",
      "description": "…",                // optional
      "context_window": 400000,          // optional
      "default_reasoning_level": "high", // optional
      "supported_reasoning_levels": ["low", "medium", "high"],
      "supports_images": true
    }
  ],
  "models_error": null,                  // optional string
  "last_error": null                     // optional string
}
```

### update.*

Desktop-window-only by client convention: applying an update swaps the
bundle under the running process and relaunches through the window's close
path, which only exists on the in-process bridge. The host serves these on
both transports (it cannot tell clients apart), but the browser frontend
never calls them and shows no update UI.

| method | params | result |
|---|---|---|
| `update.check` | `{channel?}` (anything but `"staging"` reads as production; the desktop client always asks production — the channel no longer derives from the chat provider) | `{kind: "up_to_date" \| "available" \| "unreachable" \| "malformed" \| "broken", …}` |
| `update.download` | `{channel?}` | `{accepted: true}` — starts app-lifetime download/verification work and returns without waiting for it |
| `update.apply` | `{}` | `{applied}` — the bundle swap succeeded and the window may close |

Notification:

| method | params |
|---|---|
| `update.download_progress` | `{downloaded_bytes, total_bytes}` — bytes received for the active package; `total_bytes` is a positive byte count when the response supplies a usable `Content-Length`, otherwise `null` |
| `update.downloaded` | `{version}` — the package is verified and staged; the desktop may call `update.apply` |
| `update.download_failed` | `{message}` — the background download, verification, or staging step failed |

### app.* / host.*

| method | params | result |
|---|---|---|
| `host.open_path` | `{session, cwd?, path}` | `{opened, editor_target?, directory_target?, error?}` — return any viewer-sized UTF-8 text file as `{opened:false, editor_target:{path,line?,column?}}` for the built-in editor, with `path` an absolute URI path on the responding device; checkout directories return a relative `directory_target`; hand other existing paths to the system opener as `{opened:true}`; missing paths and opener failures return a refusal as `{opened:false, error:"<reason>"}`; an existing literal filename wins before `path:line[:column]` or `path#Lline` suffix parsing; relative input resolves against the conversation's working directory (`cwd` when present, otherwise derived from `session`) |
| `host.reveal_path` | `{session, cwd?, path}` | `{revealed, error?}` — resolve the reference exactly like `host.open_path`, including cwd fallback and position suffixes, then show the underlying file or directory in the host file manager; a refusal returns `{revealed:false, error:"<reason>"}` instead of raising |

Reserved notification (not yet emitted over the wire):
`host.notification_clicked` `{session}` — a system notification was clicked.
On the desktop this arrives through the proton bridge; it appears here once
remote clients need it.

## Relay tunnel

The host reaches its clients by dialing out — it can live behind NAT with
nothing exposed. The relay is a **WebSocket splicer**: it pairs sockets and
forwards frames verbatim, with zero knowledge of the protocol above.

```
browser                    relay (public)                  host (desktop app)
  │                           │                                │
  │                           │◄─── ① control WS: /v1/tunnel ──┤ outbound, long-lived
  │                           │   register{device_token,name}  │
  │                           ├── registered{device:"d_…"} ───►│
  │                           │                                │
  ├─② wss://relay/v2/devices─►│                                │
  │        /d_…/ws            ├──── ③ open{stream:"s1"} ──────►│
  │   (one-use ticket)        │                                │
  │                           │◄── ④ data WS: /v1/tunnel/s1 ───┤ one per browser client
  │                           │                                │
  │◄════ ⑤ relay splices ② and ④ frame-for-frame ════════════►│
```

Control-channel frames (JSON text over the `/v1/tunnel` WebSocket):

| frame | direction | fields |
|---|---|---|
| `register` | host → relay | `{device_token, name}` — sent once after connecting |
| `registered` | relay → host | `{device}` — the stable public id; reconnects with the same token reuse it |
| `fail` | relay → host | `{message}` — registration rejected. A bad or revoked device token is terminal for that remote registration: the host stops retrying and surfaces it (`auth.changed`), preserving the account |
| `open` | relay → host | `{stream}` — a client connected to `/v2/devices/<device>/ws`; the host dials `GET /v1/tunnel/<stream>` (upgrade) back |
| `notify` | host → relay | `{event}` — something the account's installed consoles should hear about while closed; the relay sends it as Web Push to each of the account's subscriptions. `event` is `{kind:"finished", session, status, answer?}` when a run settles with any status but `cancelled`, or `{kind:"approval", session, tool, detail}` when a run newly asks permission. `answer` and `detail` are cut to 180 characters. The host sends it only while registered and never replays one; a relay that does not know the frame drops it like any other host message |

The data WebSocket (④) carries client protocol frames untouched. On the
host side each data connection is served by the same JSON-RPC dispatch the
bridge feeds — the host has no tunnel-specific protocol handling beyond the
control frames. Either side closing a spliced socket closes its twin;
a dropped control connection closes every stream of that device.

The relay serves the frontend bundle itself, at `/` (sign-in + the
multi-device console; the bundle never crosses the tunnel). Nothing else
is tunneled: the client protocol has exactly one entry point, the
WebSocket.

## Changes from v1

The retired v1 design embedded an HTTP + SSE gateway in the desktop. What
changed and why:

- **The host process runs no server.** v1 embedded an HTTP gateway in the
  desktop and pointed the window at `http://127.0.0.1:<port>/`. v2 keeps
  the original desktop architecture — local asset window (`https://proton.localhost/`
  in the current Proton runtime), in-process
  bridge — and adds remote access as a pure outbound feature: dial the
  relay, register, serve each spliced WebSocket. No port, no static file
  server for host commands, and the window retains native bridge capabilities
  (notification-click focus).
- **One transport for the wire instead of three.** v1 ran fetch for
  commands, SSE for events, and a bespoke HTTP-over-WebSocket frame
  protocol (`req`/`resp`/`chunk`/`end`/`abort`) inside the tunnel. v2 is
  one JSON-RPC WebSocket, and the tunnel forwards it blind.
- **No connection seq / replay ring / sticky starts.** v1 resumed event streams by
  cursor (`?since=`) against a 4096-frame ring, with in-flight runs'
  `started` frames pinned. v2 reconnects by resyncing state: the serve
  engine appends every completed item to the session store as it runs, so
  `session.load` rebuilds the durable transcript, while `agent.runs` returns
  current starts plus selector-targeted process-lifetime settlements needed
  to close exact reconnect ownership (including a zero-commit abnormal exit).
  Full-message events overwrite partial deltas within one step.
- **Route/op names unified** under dotted namespaces (`agent.*`,
  `session.*`, `workspace.*`, `git.*`, `fs.*`, `lsp.*`, `moonide.*`, `skills.*`,
  `update.*`, `app.*`, `host.*`), shared verbatim by the bridge and the
  WebSocket.
- **Most in-band sentinels were removed from the wire**: request `cwd` and
  reply `branch` are optional fields instead of `""`; the missing-file
  `sig: ""` reply remains for client compatibility. Stopping the watcher is `fs.unwatch`
  instead of a sentinel `fs.watch`; `host.meta` carries no
  `capabilities` list (the method catalog is the capability surface).
- **Device ids stopped being capabilities** (v2.1): originally the
  unguessable device id was the only barrier, minted per token by the
  relay. With the user system (see Authentication) the id is a stable
  public identifier, ownership is enforced at the relay, APIs moved under
  `/v1`, and the browser WS left the page namespace
  (`/d/<device>/api/v1/ws` → `/v1/devices/<device>/ws`).

### OpenSeek approval recovery

`agent.runs` carries `approvals` and `approval_generation` from one synchronous
host snapshot. Every row includes `answered`: true means the host accepted an
answer for delivery, while the engine has not yet resolved the question. The
`agent.approvals` notification carries `{generation, approvals}` from the same
state owner. Clients subscribe before requesting the snapshot, cache notifications
until conversations exist, and reject lower generations. Connection replacement
starts a fresh client generation scope; retired replies cannot update it.

The versioned snapshot is authoritative for approval UI; raw approval events in
`agent.event` are retained for engine diagnostics. `agent.approval` is accepted
once only when both `id` and `run_id` name a current, unanswered question. Missing
run identity, stale identity, or an already accepted answer returns
`delivered: false`. A refused writer submission leaves the question answerable.

### User questions

The host MCP tool `ask_user` requests information in the calling conversation,
resolved from its bearer token. Its only argument is `questions`, a nonempty
array of `{id, title, options?}`. Question IDs must be unique within a request;
IDs, titles and suggested options must not be blank. Every question supports a
free-text answer, with or without suggested options. This tool does not grant
permission and never enters the approval policy or `agent.approval` path.

The tool immediately returns `{id, status: "pending", answers: null}`. The
question stays open across frontend reconnects while the asking turn runs.
Finishing or stopping the turn expires its unanswered questions. Expiry removes
the cards and produces no user input. An answer already accepted remains deliverable. A user's answer or skip arrives as a new input in the
original conversation, including the request ID and original questions.
Independent work can continue as soon as the question is posted. Work that
depends on the answer can end its message with plain text. The engine then
waits for user input while a question is outstanding. Explicit `finish` closes the turn.

Frontend commands and notifications are independent of approvals:

- `user_questions.list` takes `{}` and returns `{generation, requests}`. Each
  request contains `{id, session, questions}`.
- `user_questions.answer` takes `{id, session, answers}`. All questions must have
  nonblank answers, or `answers` must explicitly be `null` to skip the request.
  The first submission wins. An identical retry succeeds; a conflicting or
  unknown submission fails. The reply is the latest question snapshot.
- `user_questions.changed` broadcasts the same snapshot after creation or
  resolution. Resolved requests disappear from the snapshot.

Clients fetch on connection, reject older snapshot generations, and scope replies
by connection generation. Question cards display one question at a time with
previous/next navigation.
They retain drafts and the current page across snapshot replays, reconnects,
and conversation switches, and queue separately from permission cards. Selecting
a suggestion leaves the custom-reply field empty; typing a reply replaces the
selection. The final send submits all answers together. The close button skips
the entire request. The current run owns each local card. Reconnecting clients recover its pending
requests. Late submissions to an expired request fail. The host retries a
definitely dropped steer once and reports unconfirmed delivery as a session error.

## Native SSH working hosts

Desktop SSH uses the same command catalog over WebSocket on a local loopback
port forwarded with `ssh -L` to `openseek-app-server` on remote loopback TCP.
The native bridge forwards host-qualified requests and notifications; the
renderer never connects a remote resource to its local host by fallback.
See [SSH working hosts](../../desktop/backend/ssh/README.md) for bootstrap,
initialization, process lifetime, installation and validation details.
