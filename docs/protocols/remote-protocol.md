# OpenSeek Remote Protocol (v2)

Desktop and browser clients control the same native host. The host owns the
engine, durable session followers, language servers and access to the machine.
Changing transports changes how a client earns that access, not how a run
executes or where its transcript lives.

Use the MoonBit definitions as the source of truth for the wire contract:

- [Command catalog](../../desktop/commands/commands.mbt): method names and typed request/reply pairs.
- [Desktop messages](../../desktop/protocol/desktop_messages.mbt): payloads, notifications and `HostProtocolRevision`.
- [Host dispatcher](../../desktop/backend/api/api.mbt): endpoint bindings, connection context and access restrictions.

## Transports and ownership

- **Desktop window:** Proton's in-process `__MoonBit__` bridge invokes the
  shared endpoints directly. The native window needs no HTTP listener.
- **Development console:** a Dev build serves the browser bundle over loopback
  HTTP and upgrades `/v1/devices/host/ws` to WebSocket. Release builds do not
  open this console port.
- **Remote browser:** the public relay serves the bundle and pairs a browser
  WebSocket with an outbound host socket. See [Relay tunnel](#relay-tunnel).
- **SSH working host:** the native bridge routes host-qualified operations over
  an SSH loopback forward to `openseek-app-server`. The server rejects browser
  origins and checks the instance at initialization. Never fall back to local
  files if the [SSH host](../../desktop/backend/ssh/README.md) is unavailable.

All paths converge on the same JSON-RPC dispatcher in `desktop/backend/api/`.
The host process owns long-lived work independently of the request that
started it. Each client gets its own `HostConnection`: its filesystem watches
and terminal PTYs belong to that connection, and only it receives their
notifications. Closing a page releases those resources, not the host's runs.

The notification hub fans out shared events, including session commits, to
connected clients without waiting for any one reader. A full remote queue
closes that socket; the desktop bridge drains its accepted prefix and signals
resync. Neither path replays the missing notifications. Other subscribers
continue receiving events.

## Authentication and trust boundaries

The [development console](../../desktop/backend/remote/local.mbt) trusts local
access, not an account, launch token or session cookie. It binds only to
`127.0.0.1`, requires `Host` to match the bound address and port, and checks
any supplied `Origin` against its own origin. This applies even to the page:
otherwise an external site could rebind its hostname to loopback and load a
privileged client under its own origin. These checks do not isolate the host
from other local processes.

Desktop account sign-in uses a one-shot loopback callback, matching `state`
and an S256 PKCE exchange. The browser returns a code; the native client
retains the verifier. Signing in does **not** register a device. Enabling
remote access separately obtains a device token for the tunnel. Revoking
that registration leaves the account intact; signing out of a browser does
not disable the computer it was viewing.

A browser uses its own account, never the host's native account credential.
`account.session` is window-only. For example, remote sharing passes a scoped
upload grant to the owning host, not the browser's account token. Retire
outstanding requests and device connections when switching accounts.

Device IDs are public identifiers, not capabilities. The relay checks account
ownership. For **each** connection, including reconnects, the browser sends
its account Bearer to `POST /v2/devices/<device>/connect-ticket` and uses the
short-lived, single-use ticket at `/v2/devices/<device>/ws?ticket=…`. Never
put a long-lived token in the URL, fall back to cookie identity on an invalid
explicit credential, or use a late ticket from a retired connection.

## Relay tunnel

The host needs no inbound public port. The relay handles account and device
access, but does not dispatch host commands. The browser bundle stays at the
relay; only protocol frames cross the paired data sockets.

1. The host opens a long-lived outbound WebSocket to `/v1/tunnel` and sends
   `register` with its device token. `registered` confirms the public device ID.
2. For each authorized browser upgrade, the relay sends `open` on the control
   socket. The host dials `/v1/tunnel/<stream>` for that client alone.
3. The relay copies frames unchanged in both directions. Closing either data
   socket closes its twin. Losing the control socket closes all device streams.

Transient network failures reconnect. A registration `fail` stops retries
with that credential and surfaces the rejection without retiring the account.
Malformed control messages terminate the connection.

While registered, the host can send `notify` on the control socket for a new
approval request or a run ending other than cancellation. The relay can send
that preview as Web Push to the account's installed consoles, even when closed.
Unlike spliced data, this is content the relay processes. Notifications are
not replayed and are never proof of transcript contents or pending approval.
See the [control frames](../../desktop/backend/tunnel/frame.mbt) and
[host connector](../../desktop/backend/remote/connect.mbt).

## Requests and compatibility

WebSockets carry JSON-RPC 2.0 text frames, not batches. Match each result or
error by the client-assigned request `id` **within that connection**. Replies
can arrive out of order, interleaved with notifications, which have no ID and
need no reply. A lost reply does not imply the operation was rolled back.

The relay serves one current frontend to hosts of different ages. Bump
`HostProtocolRevision` for an incompatible command, reply or event change.
Keep `agent.connected` itself backward-decodable: tolerate extra fields and
recognize a missing revision so even an old host can be rejected cleanly.
The revision is not the HTTP route version or a feature negotiation.

`agent.connected` is the first host notification and also signals a new
serving generation. Start automatic resync only on an exact revision match.
On a missing or different revision, close the socket and mark the host
unavailable rather than retrying automatically. This is a client readiness
rule, not a transport barrier: an early manual request can still reach the host.

## Reconnect means resync

There is no connection cursor. On a matching `agent.connected` or a new
Proton `BridgeReady`, subscribe before reading state. Discard replies from
retired connection generations, including late replies to earlier resyncs.

1. Refresh `session.list`, reload the open conversation and query `agent.runs`.
   Name each known owner by session and run ID, or by session and submission
   ID if the start is still unconfirmed.
2. Reconcile the complete active set and the requested settlements together.
   A finished predecessor and its active successor can share one snapshot.
   Close a previously active run missing from the active set; its missed
   finish event will not arrive later.
3. Apply both presence and absence only to the state captured when issuing
   the query. A new send, start or finish wins over a stale reply. Do not
   clear steers submitted while that reply was in flight.

Settlements last only for the host process. After restart, inspect the durable
record to determine whether an uncertain prompt landed. **Do not replay
side effects on reconnect.** Submission IDs correlate work; resending the
same ID does not prevent a second prompt.

## Choosing a conversation directory

`agent.start` and `agent.command` require a `workspace` from the selected
host. Use a registered project path for project conversations. For an
independent conversation, use the host's `conversation_workspace` field
from `workspace.list`. Hosts include it outside the registered `workspaces`
array, even when the user has no projects. The same value identifies the
group in `session.list`, search results and the `workspace` field returned
by `conversation.workspace`. It grants no access to the parent folder.
A missing or null `workspace` fails decoding. The host never infers a
launch directory from a session ID.

In host protocol 39, `workspace.list` and `workspace.changed` carry an ordered
`workspaces` array of projects. Each project has an `id` (the canonical resource
path) and a `name` (the folder name or the GitHub repository's `owner/repo`).
`workspace.add` returns that project directly, including when the requested
path is a symlink or the project was already registered. Use the broadcast
for list ordering. The optional `missing` array in `workspace.list` contains
the IDs of projects whose directories have disappeared. These projects
remain in the list so they can still be detached.

Call `conversation.workspace` with the `session` ID to obtain the current
`directory`, `missing` and `shared` status. A new draft has a null
directory and `missing: false`. The first run or attachment
import allocates the folder on the host. If `missing` is true, history
remains readable. Ask the user before repeating the query with
`recreate: true` to create an empty folder. This cannot recover lost files.

Forks and edits keep the same files. Side chats and subruns use their
parent's directory. `shared` indicates that another top-level conversation
still references the directory, including archived conversations. Archiving
retains files. Permanent deletion removes them with the last reference.

## Run lifecycle and streaming

A request ID matches a reply. A client `submission_id` matches a particular
prompt or steer, even when texts are identical. An opaque host `run_id`
identifies the accepted turn. Never infer ownership from text or arrival order.

`agent.started` can precede the write to the engine. An accepted start proves
only that the command was written. Settle a draft on the durable `User` item
with its submission ID, not on the start, reply or steer receipt.

Target cancellation at the intended run. No open turn is a valid outcome if
Stop races completion. Failure to deliver cancellation does not stop the run;
even successful delivery is not completion. `agent.finished` settles the run,
not the transcript. Recover a missed outcome through `agent.runs`.

Treat `agent.event` deltas as temporary display state. On `stream_retry`,
discard only the failed attempt's live reasoning and answer, without advancing
the step or removing committed items. Remote delivery can omit or trim full
messages that the bridge receives. Neither stream is a transcript source.

## Durable transcript

The host chooses the store. The append-only `openseek_session-<id>.jsonl`
record survives the process; live deltas, retries and connection state do not.
Use **`(session_root, session)`** within the owning host: the same session ID
can occur in independent stores. Never merge their events or watermarks.

Build the transcript from `session.load` plus `session.event` commits. Buffer
commits during a load, then reconcile against the snapshot watermark `W`,
the highest included sequence (zero for an empty record):

- `sequence <= W`: ignore a duplicate or a commit already in the snapshot.
- `sequence == W + 1`: append once and advance `W`.
- `sequence > W + 1`: reload and reconcile buffered commits; never skip a gap.

Compaction appends a summary without renumbering history. The host follows
live writers, not every external append: a CLI write between engines can
surface as a later gap. The host drains its follower before a new step or
successful terminal boundary. A failed final sweep need not prevent run
settlement. Refresh the snapshot after finish to learn what actually persisted;
a run with no commits can legitimately load as an empty transcript.

## Session artifacts

Artifact associations live beside the transcript in `artifacts.json` and move
with the session on archive and restore. [Host MCP tools](../../desktop/backend/mcp/README.md#session-artifacts)
can list and attach only for the session bound to their bearer grant, never a
session chosen by tool arguments. Frontends can list and remove associations.

Writers lock and edit the latest list, rechecking the live record before
saving. They deduplicate by type and normalized URL rather than replacing the
whole list. `session.artifacts_changed` tells clients of the writing host to
re-read `session.artifacts_list`; it carries no remote metadata. Removal does
not close a PR, delete a branch or change the checkout.

## Questions and approvals

A session question (`ask_user` over MCP, `user_questions.*` on the client)
asks for input, **not permission**. The bearer grant selects the conversation;
the asking turn owns the request. Reconnecting recovers pending questions.
Stopping or finishing the turn expires unanswered ones without creating input.
An accepted answer or explicit skip remains deliverable to that conversation.

Match the request ID and session. The first submission wins; an identical
retry succeeds, but conflicting or expired submissions fail. For both questions
and approvals, recover the current snapshot and reject older generations
within the connection. Reset that comparison on connection replacement.

Use the approval snapshot from `agent.runs` and `agent.approvals`, not raw
engine events. An approval answer must match both the question and current
run. Accepted for delivery is not engine resolution; a refused write leaves
the question answerable.

## Method families

- `auth.*`, `account.*`, `remote.*` — account identity and separate device access.
- `agent.*` — run control, live progress and approval recovery.
- `conversation.workspace` — independent conversation directories and recovery.
- `session.*` — durable conversations, placement, artifacts and sharing.
- `user_questions.*` — pending session input and answers.
- `workspace.*`, `worktree.*` — registered projects and checkout ownership.
  `worktree.remove` refuses removal while a bound conversation is busy. If the
  registration or membership changes while engines close, refresh the list
  before retrying. `force` only permits discarding uncommitted changes. Committed
  work remains reachable through the recovery ref or legacy branch.
- `fs.*` — host file operations and connection-local watches.
- `git.*`, `github.*` — repository state and remote collaboration metadata.
- `settings.*`, `openai_auth.*` — host configuration and provider sign-in.
- `schedules.*` — host-managed recurring work.
- `connectors.*` — external service integrations.
- `terminal.*` — connection-owned interactive shells.
- `moon.*`, `lsp.*`, `moonide.*` — project views and language tooling.
- `skills.*` — skill discovery and installation.
- `app.*`, `host.*`, `update.*` — native integration and application lifecycle.

Absolute resource paths use the slash-rooted URI path component, not a full
URI or native Windows spelling (`C:\work` becomes `/C:/work`). The channel
identifies the device, so UNC authorities cannot be represented. Relative
paths use the operation's explicit root. `fs.browse` accepts native user input
but returns normalized paths.
