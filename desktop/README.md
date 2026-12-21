# MoonBit 365

Desktop runs the OpenSeek agent on a host machine. The same Rabbita frontend
can drive that host from a native window or an authenticated browser. Connecting
through the relay changes how commands reach the host, not where they run.

## Run the development app

Install the [MoonBit toolchain](https://www.moonbitlang.com/download), Node.js,
and the [build prerequisites](BUILD.md). From the repository root:

```sh
moonx cli/just desktop-package
```

Launch the resulting development package from `desktop/dist/`. On macOS:

```sh
open desktop/dist/MoonBit365Dev.app
```

Use this packaged `.dev` app to reproduce host and packaging issues. It uses
the release resource layout with a separate application identity. The build
compiles the engine from this checkout; no system `openseek` is required.
Proton may download CEF on the first build.

For release routing, signing, and recovery, see [regional desktop updates](BUILD.md#regional-desktop-updates).

## Where code belongs

- [app](app/) is the thin Proton host. It initializes the window, connects
  native IPC, and passes runtime and resource locations into the backend.
  Keep Proton here: the app has its own `moon.work` outside the root workspace.
- [backend](backend/) is a window-independent library. It owns engine
  processes, session storage, host operations, and remote connections. Start
  services needed by every host in `ApiState::start_services`, not in the
  window entry point.
- [frontend](frontend/) is the Rabbita model, update loop, and view compiled
  to JavaScript. The window embeds the bundle; the relay serves it to browsers.

The frontend and backend depend on the target-neutral `desktop` module, not
on each other. Put shared command and wire types in that module. Expose only
host-facing backend packages at the top level; `backend/internal` is private
to the backend module.

## Local and relay connections

The native window uses Proton IPC. A hosted browser opens a WebSocket on the
same origin that served the console. The relay authenticates the client and
routes commands to the selected device. Cloud conversations are a separate
service and do not require a connected Desktop host.

Ship compatible frontend and host changes together. The relay serves one
current frontend, so a browser can encounter an older host. On an incompatible
wire change, bump `HostProtocolRevision` and the browser harness revision.
Keep `agent.connected` readable across revisions: the browser checks it before
automatic resync and treats a mismatch as an unavailable host.

See the [remote protocol](../docs/protocols/remote-protocol.md) for transport,
command, and event contracts.

### Trust boundary

An authenticated console can run shell commands with the local user's
permissions. Keep that authority on the console origin. Workspace checks
limit what an operation targets; they do not sandbox a connected client.

The `.dev` loopback console grants local access without browser credentials.
Bind only to loopback, validate `Host` against the bound address, and require
any supplied `Origin` to match the console origin. Never expose it as a
substitute for authenticated relay access.

Treat file previews, Markdown, diffs, model responses, and tool output as
data. Displaying content from a checkout must not give it the console's
command authority, even when the user could deliberately run that code.

## Conversation lifetime

The host starts a persistent `openseek serve` process on a conversation's
first prompt. Conversations can run concurrently. Route events by run ID,
not by the selected conversation: switching views must not interrupt a turn
or redirect its output.

Cancelling a turn does not kill the engine. An `mbtx` command that outlasts
its foreground grace period becomes a session background job. Later turns
can read it with `job_output` or stop it with `job_stop`. Idle cleanup must
not retire an engine with a running job.

The session log, not the process, owns conversation history. If an engine
dies, the run fails and the next prompt resumes the durable session in a new
process. Streaming previews are provisional: a retry clears them without
changing committed rows. The host drains pending session events before the
next model step and before reporting success so completion cannot overtake
the final transcript entry.

## Settings and identity

The host stores provider settings and API keys in `engine-settings.json` in
its per-user runtime directory. The native window and remote clients share
that configuration. Settings replies report whether a key is present, never
its value. Omitted or null fields leave a setting unchanged; an empty string
clears a URL or key.

Presentation preferences belong to the browser profile. Release builds reuse
the profile through a single application instance; development builds use
temporary profiles. Resetting browser storage does not reset host settings.

## Validation

Follow [Desktop contributor guidance](AGENTS.md) to select checks. Root Moon
commands do not cover the Proton host. From the repository root, run
`moonx cli/just desktop-app-check` and `moonx cli/just desktop-app-test` for host changes, then
exercise the affected flow in the packaged development app.

[Browser tests](e2e/README.md) exercise the real UI with fixture transports,
not native services. For installed lookup, signing, and distribution, see
[building Desktop](BUILD.md) and [package verification](package/README.md).
