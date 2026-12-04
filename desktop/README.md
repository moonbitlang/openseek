# SeekMoon

A [Proton](https://github.com/moonbit-community/proton) + [Rabbita](https://mooncakes.io/docs/moonbit-community/rabbita) desktop client for the OpenSeek agent, written in MoonBit.

The native side is two modules. `backend` is a library and `app` is the
executable that hosts it:

- `backend/` — the backend itself, with no window toolkit: the engine host,
  the host operations, and the remote transports. Packages the window host
  imports sit at its top level; the rest stay under `backend/internal/`.
- `app/main.mbt` — the Proton window host: wires the window manifest, IPC
  extensions, per-user runtime directory, and launch log.

Inside them:

- `backend/engine/` — the native process owner: manages persistent
  engines, streaming, conversation storage, and workspace directories.
- `app/internal/extension/` — IPC command registration and bundled frontend asset lookup.
- `backend/internal/skillmarket/` — the mooncakes.io skill registry client and local skills-library manager.
- `backend/internal/env/` — process-environment reads (blank means unset).
- `backend/internal/home/` — the user's home directory and `~` expansion.
- `backend/internal/userdirs/` — platform-specific Documents directory lookup.
- `backend/broadcast/` — native event fan-out to connected windows.
- `frontend/` — the standalone JS (Rabbita) UI module: the Elm-style model/update/view. It is itself the executable, shipped as `frontend.js` both inside the app and as the console bundle openseek-api serves.
- `protocol/`, `commands/`, `uri/`, and `file_search_*` — target-neutral
  packages owned directly by the root `desktop` module.
- `frontend/transcript/` — pure decoders from the engine's wire data to display items: engine events, session-list and session-replay replies, runtime updates.
- `frontend/markdown/` — markdown rendering for transcript content (cmark to Rabbita nodes, panic-guarded).
- `frontend/interop/` — the typed `@js` helpers shared by the frontend; no frontend package embeds raw JavaScript.

The native `backend` and JS `frontend` modules both depend on the root
`desktop` module. They do not depend on each other; backend packaging builds
the frontend workspace member separately and consumes its generated bundle.

## Rabbita UI

- Prefer reusing existing `rui` components when building Rabbita UI. When a
  matching component covers the required interaction, use it and its public
  customization APIs for product-specific presentation.
- Keep each `rui` component's internal interaction state owned by the component.
  External application state updates must not overwrite or reset that internal
  state. Pass application data and handle events through the component's public
  API.
- For shared app-owned UI primitives that `rui` does not cover (or where
  OpenSeek carries a custom presentation contract), use `frontend/ui`
  (`@ui.button`, `@ui.button_link`, `@ui.ghost_control`, `@ui.icon_button`,
  `@ui.close_button`, `@ui.switch_control`, `@ui.switch_track`,
  `@ui.menu_surface`, `@ui.segmented_control`, `@ui.segmented_option`,
  `@ui.form_row`, `@ui.form_section`, `@ui.dialog_page`) and
  `frontend/ui/select` (`@select.Control`). Do not hand-write raw
  `class="button"`, `class="icon-button"`, duplicate switch tracks, or
  one-off popover/segmented base styles in feature packages.
- Shared primitive stylesheets live in `desktop/styles/` (`rui.css`,
  `buttons.css`, `menu.css`, `select.css`, `forms.css`, `dialog.css`) and load
  before feature stylesheets in `desktop/app.css`. Feature stylesheets should
  only add layout or feature-specific overrides on top of those primitives.

## Importing conversations

The **⋯** button at the left of the top-right controls opens an **Export and import** menu. **Export** opens
the existing sharing/download dialog; **Import** accepts an OpenSeek conversation
export `.json` file or an OpenSeek share URL. The imported conversation opens in
the normal chat view and appears in the sidebar under the current project or
worktree. From an unplaced chat, Desktop creates a chat workspace. Imports persist
across restarts, including exported subruns, and repeated imports get new ids.

Imported conversations are ordinary writable sessions under `.openseek/sessions`.
They support continuing, editing, forking, renaming and archiving through the
existing session APIs. The imported system prompt and historical messages are
preserved; original workspace files, processes and filesystem attachments are not
restored. Continuing uses the target checkout's files.

Files and downloaded JSON are limited to 16 MiB. Share imports fetch the public
JSON resource without account credentials or redirects; expired/revoked shares
report an error and retain the link for retry.

## Sessions and streaming

Each conversation is served by one persistent `openseek serve` engine
process: the host spawns it on the conversation's first prompt and then talks
to it over stdio (`{"command": "prompt"|"cancel", ...}` JSONL in, the usual
event stream out). Because the process spans turns, stateful tools survive
turn boundaries — a `moon_check` watcher started in turn 1 keeps reporting in
turn 5 — and cancelling interrupts the turn without killing the engine.

Conversations run concurrently: the host keeps an engine per session id, so
starting a prompt in one conversation never waits on (or disturbs) another.
The frontend keeps per-conversation state — transcript, streaming buffers,
pending steers, composer draft — and routes every engine event by run id, so
you can switch away mid-turn, work elsewhere, and switch back to find the
stream where you left it. A running conversation shows a pulsing dot in the
sidebar. Changing the model, reasoning effort, API key, or endpoint replaces
an idle process before its next start, compaction, or goal; an engine that
dies mid-turn fails that run with
its stderr as diagnostics, and the next prompt respawns on the same durable
session. An engine left idle for twelve hours, with no background job
running, is stopped; the next prompt in that conversation starts a new one.

Each conversation is also backed by a durable engine session: the frontend
generates a `desktop-YYYYMMDD-HHMMSS-mmm` session id at launch and sends it
with every `start`, so the conversation survives the engine process and the
app. The sidebar's **New chat** button rotates to a fresh id — usable at any
time; a conversation that is still running keeps going in the background.
Sessions are stored under the `session_root` start-payload field, falling back
to `~/.openseek` (absolute, so a packaged app whose working directory is `/`
still works). They are interoperable with the CLI/TUI stores: resume one with
`openseek_tui --session-root ~/.openseek --session <id>`.

Each conversation also gets its own workspace directory, used as the engine's
working directory: `Documents/OpenSeek/<session-id>` (Documents as the
platform defines it — the Windows known folder, which OneDrive may relocate,
or the XDG documents folder on Linux; `~/OpenSeek/…` when no Documents folder
exists). The path is
derived from the session id alone — and desktop ids embed their creation
date, so a name-sorted listing reads chronologically — so resuming a
conversation returns to the same directory without recording it anywhere. The
directory is created on the conversation's first prompt, and the topbar
tooltip shows it next to the session id. Session event logs are app data and
stay under `~/.openseek`; the workspace holds only what the agent writes.

The sidebar lists every durable session in the store, newest first, titled by
the first user message (the host shells out to the bundled engine's
`sessions list --format=json`). Clicking one replays its event log into the
transcript — reasoning, tool cards, runtime notices, and error bubbles for
turns that were cancelled or failed — and points the conversation at that
session id, so the next prompt continues it with full context. The list
refreshes when the bridge connects and after each run. Switching while runs
are active is fine — a conversation already open in this app run switches
back instantly with its live state intact, without replaying the store.

While a turn runs, the Desktop renders `reasoning_delta` fragments as plain text
in one open activity card; no partial
Markdown is parsed on every token. `reasoning_message` seals that preview and
renders its complete text as Markdown. When the matching durable assistant
session event arrives, the same keyed card visually de-duplicates the sealed
preview without letting an untagged commit mutate run-scoped streaming state.
The host drains the session follower before each new model step and successful
terminal boundary, so an older commit cannot be mistaken for the next step and
a finish cannot outrun the canonical row. The UI likewise renders
`assistant_delta` as a live answer bubble, while durable `session.event`
commits remain the only permanent transcript source.
If the provider request fails and the engine decides to retry, `stream_retry`
clears both live previews and the heartbeat reads "Retrying · attempt 2/5 ·
reason" until the engine next reports progress on that request (a delta, the
response's usage, a tool result, or the next step). It leaves the
current model step and all durable rows untouched; the retry notice is live
state and is not written to `session.jsonl`.

After a successful OpenSeek turn leaves the engine idle, it generates and saves
one next-message prediction. The host broadcasts the completed result as
`agent.prediction` to all local and relay clients. Frontends do not request or
cancel predictions: an empty composer displays the matching suggestion, Tab
copies it into the draft without sending, and typing hides it only locally.
Clearing the draft restores it; reopening the conversation loads the saved
result. These auxiliary results never enter the transcript.

While a turn runs, the composer exposes a **Steer now / Queue next** selector
beside Send. It starts from Settings → Interface → Follow-up messages, applies
only to this message, and resets to that default after submission. Enter and
the send button use the same selection. Queue keeps the follow-up editable
and deletable above the composer until its turn starts; its Steer button can
apply it to the current turn instead. Editing a queued message exposes Save
and hides the selector. Codex mode currently retains its steer-only action.

Steer adds input to the current turn instead of starting a new prompt: the
text rides the serve engine's lossless steering queue and is folded into the
running turn at its next step boundary. The composer's action group grows
while a turn runs — the interrupt (■) stays available throughout, and typed
text adds the steer submit (↑) beside it, so steering never costs the ability
to stop. Each steer waits in a panel docked above the composer until the
engine settles it — `steer_applied` commits it into the transcript as a real
user message, while `steer_dropped` (the steer raced the turn's end through
the pipes) surfaces a notice asking to resubmit, so the text never vanishes
silently. A turn that is being cancelled cannot be steered; the text stays in
the composer.

## Conversation overview

The titlebar's overview control shows or hides a column of cards about the
OpenSeek conversation on screen. **Changes** lists the current checkout and
attached pull requests and branches. **Background tasks** shows the
conversation's background jobs and subagents.
Showing it is a window preference kept across conversations and launches.
When neither card has content, the overview takes no space. Cards appear
automatically as content becomes available while the overview is enabled.
Where the main pane has room for a 600px conversation beside it, the
overview is a rail to the right of the transcript and the composer; where it
does not — a narrow window, a wide sidebar, an open file panel — the same
overview is a panel over the transcript's right edge that stops above the
composer. The stylesheet decides between the two from the main pane's width.

## Local HTML previews

In the Desktop window, use **Preview** in an HTML/HTM file's context menu or
editor toolbar to open its saved contents in a Browser tab. This is available
only for Local files. Each preview retains its workspace root; a file opened
without a workspace uses its parent directory. Relative CSS, scripts, modules,
images, fonts and static fetches load directly from disk through an ephemeral
loopback HTTP listener. Refresh reads the current files.

Each tab owns a process running `moonx cli/serve@0.1.1` through the app's
MoonBit toolchain on an OS-assigned loopback port. The first use requires
network access when the package is not cached. Files under the preview root
are available to clients that can reach that local port. The server confines reads to the root, including symlink
targets. Closing the tab stops its process. The app stops all preview processes
on normal exit. Preview documents have no native bridge or command access.
Pages requiring a backend service are outside this static preview feature.
Chat's embedded artifact previews keep their existing behavior.

## Cloud HTML previews

Cloud Chat exposes the same **Preview** action for HTML/HTM files in the file
tree and editor toolbar. It creates a preview using the signed-in account and
opens the returned URL in the Desktop Browser tab or a new web browser tab.
Relative resources load from that URL. Click **Preview** again to create a
fresh URL when a preview expires.

## Skills

The sidebar's **Skills** button opens a browser over the
[mooncakes.io](https://mooncakes.io) standalone skill registry through
[`moonbit-community/skills`](https://github.com/moonbit-community/skills).
Skills are identified by `owner/name@version`; previews come from the detail
API's `readme`. This client requires the standalone skills API and must ship
with that server update; the old module/package catalog is not supported.
Installing a skill downloads its documentation archive, verifies the registry-provided sha256 digest, and
writes `SKILL.md`, companion files, and a `.mooncakes.json` provenance marker to
`<slug>/` in the engine's global skills library (`OPENSEEK_GLOBAL_SKILLS_DIR`,
defaulting to `~/.openseek/skills`). Installation uses documentation only; tools
mentioned in a playbook are resolved separately when the agent uses them. The engine
advertises the library in the system prompt of every **new** session — so
installed skills apply to new chats, and to the CLI/TUI as well, since the
library is shared.

Installed skills can be disabled without uninstalling them. Disabling moves
the complete entry to `skills/.disabled/`; enabling moves it back. Disabled
entries remain visible in the Skills page, but are omitted from the engine's
skill discovery and the composer's skill completion. Updates replace the
entry in its current location, preserving its enabled state. Existing chats
keep their saved system prompt; toggling does not refresh that prompt.

The desktop backend automatically installs and updates its built-in skills:
`moonbitlang/typst`, `moonbitlang/office-cli`, and `moonbit-community/proton`.
At each local or remote host startup, a background task reads the registry
catalog and installs missing or changed versions in each skill's standard
directory, derived from its registry name. Sync leaves entries in other
directories untouched, even if their installation record has the same registry
identity. Matching versions keep their existing files. Built-in entries carry
a badge, support manual updates and enablement, and stay installed while listed
in [`skill_library/builtin.mbt`](../skill_library/builtin.mbt).
Disabled entries continue receiving updates and remain disabled. A skill removed
from that list becomes an ordinary installed skill with its files and enabled
state preserved.

Startup sync failures appear on the Skills page and preserve any installed
version. After connectivity returns, refresh the market and install or update
manually, or let the next startup retry. Automatic and manual installs have the
same built-in status. First-time availability depends on downloading the docs;
sessions created earlier keep their original skill listing. Updates replace
managed files in place, so existing sessions can read newer contents later.
Use workspace skills for customizations that should survive automatic updates.
Standalone CLI/TUI processes consume the shared library; the desktop backend
owns automatic synchronization.

The panel also lists what is already in the library. Hand-written skills are
shown and can be enabled or disabled, including flat `.md` files. Installs
refuse to overwrite a same-named entry that has no provenance marker, and
only entries the app itself installed can be updated or uninstalled.

## MCP servers

In the desktop app, **Settings → Connectors** manages OAuth authorization
for connectors provided by installed skills.

The agent can use tools from [MCP](https://modelcontextprotocol.io) servers
listed in `~/.openseek/mcp.json`, the `{"mcpServers": {...}}` shape described
in the repository README. The user file is created and edited by hand. When no
user file exists, `OPENSEEK_MCP_CONFIG` from the launching environment applies.
The host also bundles a `seekmoon` skill under `seekmoon/skills/seekmoon/` in
its application resources. The bundled `seekmoon/skills` directory is handed
to each engine through `--skills-dir` and read directly without a runtime copy. Its
`SKILL.md` describes the host tools, and its `mcp.json` reaches the host through
the conversation's grant using environment-variable placeholders. The user
MCP configuration overrides a same-named server supplied by the skill.

An engine connects each server at most once, when a script first reaches it —
one set of server processes per conversation. The host therefore reads the file before each
prompt and keeps a digest of its content among the things that pin an engine
to its configuration, like the model and the endpoint: an edit starts a new
engine, and with it every server, on that conversation's next prompt, with no
desktop restart. A prompt already queued behind a running turn runs on the
engine it was queued for. Scheduled runs are pointed at the same file.

The engine reads the file itself, a moment after the host does. An edit that
lands in between leaves the engine on newer content than the host recorded,
which costs one more engine start than was needed on the next prompt; only an
edit that is also undone in that moment goes unnoticed until the file changes
again.

A configuration the engine cannot load, and a server that fails to start, to
list its tools, or to fit under the tool limit, raise an error toast naming
the cause; the conversation continues without those tools. A broken file is
reported once, however many conversations start engines on it. MCP tool calls
are not gated by the approval prompt, which only covers the built-in tools'
sandbox escalations. Codex conversations do not
read this file — Codex takes its MCP servers from its own `config.toml`.

### The app's own tools

The app offers browser tools and session artifacts to the OpenSeek agents
it runs. An agent works with the Browser tabs of its own conversation:
`browser_tabs` lists them, `browser_open` opens a new one on an address, and
`browser_navigate` loads an address in one, steps back or forward in its
history, or reloads it, and `browser_snapshot` reads what one shows as the
page's accessibility tree, with a `ref` on each element that can be clicked
or typed into. `browser_click` and `browser_type` act on such an element
through the browser's own mouse and keyboard input and answer with a new
snapshot once the page has settled, and `browser_screenshot` takes a JPEG of
what a tab shows. The engine connects directly to the host over MCP
Streamable HTTP and registers these tools automatically, including for scheduled
runs. No user configuration is required. To customize the host entry, put an
override like this in `~/.openseek/mcp.json`:

```json
{
  "mcpServers": {
    "seekmoon": {
      "url": "${OPENSEEK_DESKTOP_TOOLS_URL}",
      "headers": {
        "Authorization": "Bearer ${OPENSEEK_DESKTOP_TOOLS_TOKEN}"
      }
    }
  }
}
```

The agent's scripts reach the tools as `@mcp.call("seekmoon", tool, arguments)`
and find them with `@mcp.search(server="seekmoon")`. The host supplies the
address and conversation token in the engine's environment; no relay process
or credentials on disk are needed. The generated configuration stores only the
placeholders shown above. Outside a desktop-launched engine the variables are
absent, so this entry cannot load. To offer only browser
tools, add
`"X-SeekMoon-Tool-Groups": "browser"` to `headers`; multiple groups are comma
separated. Replace older `"command": "seekmoon", "args": ["mcp"]` entries
with the HTTP entry above; the relay executable is no longer packaged.
To include session artifacts with browser tools, use
`"X-SeekMoon-Tool-Groups": "browser,artifacts"`; omitting the header exposes all
available groups. See the [host MCP reference](backend/mcp/README.md).

### Attach pull requests and remote branches

With the host MCP entry configured, an OpenSeek agent can attach PR and
remote branch URLs to its current conversation:

- `artifacts_list({})` reads the saved `{ "artifacts": [{ "type": "pull_request", "url": "…" }] }` list.
- `artifacts_attach({ "type": "pull_request", "url": "https://github.com/example/project/pull/42" })`
  appends one artifact and returns the saved list. Use `"type": "branch"` for
  remote branch URLs. Both fields are required.

Scripts call them as `@mcp.call("seekmoon", "artifacts_list", {})` and
`@mcp.call("seekmoon", "artifacts_attach", …)`. The host's token selects the
conversation.
Attach checks basic HTTPS syntax and deduplicates by type and normalized URL,
without checking remote existence or changing the checkout. Concurrent
attachments append to the latest saved list under a shared lock. A conversation
must already have a durable record to attach artifacts. Agents cannot detach,
clear, or replace the list. Unpublished local branches cannot be attached by name.

Artifacts are stored in `artifacts.json` beside the transcript, survive
restart, and follow the conversation through archive and restore. This
feature applies to OpenSeek conversations; the Codex MCP configuration is
unchanged. Authenticated frontend clients can list and remove artifacts
through the separate
[session protocol commands](../docs/remote-protocol.md#session-artifacts).

## API endpoint

SeekMoon is bring-your-own-key: there is no hosted chat proxy, so requests
go straight from the machine running the host to the configured provider,
billed to that account. The default, **DeepSeek official**, sends requests
to `api.deepseek.com` with your own key; the engine also falls back to the
`DEEPSEEK` environment variable when no key is stored. **Z.AI GLM** sends
requests to `api.z.ai` with its own key (env fallback `GLM`) and offers the
GLM 5.3 models on the composer's model chip. **OpenRouter** uses its
canonical chat-completions endpoint and independent credentials; its
setup form only asks for an API key. Choose Flash or Pro in the composer, just
as with DeepSeek official. The shared request encoder maps each tier to its
OpenRouter id (`deepseek/deepseek-v4.1-flash`, `deepseek/deepseek-v4-pro`) and
translates the reasoning fields; Desktop keeps the same model preference for
both endpoints. **Custom URL**
accepts an OpenAI-compatible base URL or full chat-completions endpoint, with the key
optional — whether one is needed is the endpoint's business. The provider
choice, the custom URL, and the keys live in the host's settings store
(`engine-settings.json` in the runtime dir), shared by the desktop window
and every remote page; a key is never echoed back to a client, only its
presence. The current selection remains in `provider`; each provider's
configuration is stored independently under `providers[name]`. Switching
providers preserves every other provider's URL and key. Version 3 migrates
older flat settings on read and writes the new structure on the next save;
an old OpenRouter preset becomes an independent OpenRouter entry.

The settings protocol uses the same `providers` map. A `settings.set` request
merges only the named entries and supplied fields: omitted or null fields
remain unchanged, while an empty string clears a URL or key. For example,
`{"providers":{"custom":{"api_url":"https://host/v1"}}}` edits Custom
without changing the selected `provider`. Replies and broadcasts return
`providers[name]` with `api_url` and `has_api_key`; credentials are never
returned. `has_api_key` includes the official provider's environment fallback.

**Test connection** sends one short text prompt through the selected provider's
saved API settings and reports whether it received streamed text. Built-in
providers test their default model; for Custom URL, each saved model row tests
that model ID against the Custom endpoint.

`settings.set` also accepts `models`, the complete replacement list of custom
models saved for the Custom URL provider slot. Each entry names its wire `id`,
optional display `label`, and `context_window` (default 1,000,000, allowed
range 1,024 to 10,000,000). `settings.status` returns the saved entries in
order, and the host exports a saved model's window as `OPENSEEK_CONTEXT_WINDOW`
when running under the Custom provider (built-in providers keep the engine's
built-in table).

Custom URL edits are committed on blur or Enter. HTTP(S) root paths and paths
ending in `/v<number>` (with an optional trailing slash) receive
`/chat/completions`; other paths remain complete endpoints. Query parameters
are preserved, fragments are rejected, and invalid URLs fail at save time.
Existing base URLs are also normalized when resolving a run's endpoint.

While no usable endpoint is configured, an API-setup modal opens
over the chat (the Settings page's API section lifted out of the page) and
the composer keeps Send disabled, with a notice saying why. The host passes
a custom endpoint to the engine as `OPENSEEK_API_URL`, substituting a
placeholder key when it is configured without one (the engine insists on a
non-empty key). Changing the endpoint mid-conversation retires that
conversation's engine process on the next prompt.

## Updates

Windows users moving from a version without in-app updates install the latest
`MoonBit365-windows-x64-setup.exe` manually once. Close the running desktop
before starting setup. The installer keeps the desktop data at its existing
path so threads and linked Git worktrees retain their absolute paths. When
the old installation shares that path, setup installs the program under
`%LOCALAPPDATA%\Programs\MoonBit365`. For an existing custom installation,
setup puts the program in a dedicated `MoonBit365` subdirectory. Files the
user saved beside the old executable stay in place through future updates.

The installed Windows app checks the signed `windows-update.json` and
`windows-update.json.sig` assets on the latest GitHub release. Proton verifies
the manifest and the installer during the background download. Choosing
**Restart to install** hands shutdown and relaunch to Proton. The portable
ZIP directs users to the download page for manual updates.

For a Windows release, configure the repository variable
`OPENSEEK_WINDOWS_UPDATE_PUBLIC_KEY` with an RSA public key in PEM format and
the Actions secret `OPENSEEK_WINDOWS_UPDATE_PRIVATE_KEY` with the matching
private key. The Windows installer acceptance workflow generates a separate
key for its two test packages.

On macOS, after the webview connects, the host fetches the hosted release manifest
(`/desktop/releases/latest.json` on the SeekMoon relay origin, see
`internal/version` for the version it compares against) in the background.
When the manifest lists a `macos-arm64` package and the running
bundle is Developer ID signed, the host downloads the zip, checks its
sha256 against the manifest, extracts it, and verifies that the new bundle is
notarized and has a valid code signature from the same team — only then does a
sticky toast offer "restart and update". The updater never removes the
`com.apple.quarantine` attribute to bypass Gatekeeper. Clicking the toast swaps
the bundle on disk (macOS allows renaming a running .app; the old one is parked
as `<name>.app.old` and removed on the next launch), the window closes through
the normal path, and `main` relaunches the new bundle via `open -n` after the
run loop exits. If the current installation cannot be replaced, the Update
button is not shown; a check or installation failure is reported in the
bottom-right notification area. Development builds and ad-hoc macOS bundles
direct users to the release page.

## Prerequisites

- The [`moon`](https://www.moonbitlang.com/download) toolchain.

No separate `openseek` engine is needed on your `PATH`: both packaging and the
development launcher build it from the monorepo's root CLI package.
Packaged apps run the bundled engine and MoonBit toolchain seed. The unbundled
development host runs that checkout's `_build` engine and resolves a local
MoonBit toolchain through the normal fallback chain.

## Setup

```sh
git clone <this-repo>
```

Proton is an ordinary registry dependency (`moonbit-community/proton` in
`app/moon.mod`), so a plain clone is complete — `moon` resolves it like
any other package. Only the window host depends on it, and that module builds
in its own `app/moon.work` instead of the root workspace, so the root gates
never run Proton's prebuild. Check and test the host with
`just desktop-app-check` and `just desktop-app-test`.

The desktop frontend imports the `moonbitlang/editor` workspace member from
`../editor`. Packaging reads its reusable CSS and codicon font from that same
checkout. The shared build program downloads fixed Mermaid and xterm browser
distributions plus a standalone esbuild executable and verifies their
checked-in SHA-256 digests; every desktop and browser package copies the local
outputs beside the frontend bundle, so end users never fetch Mermaid from a
CDN.
`viewer_theme.css` supplies the desktop-owned theme variables; the editor's
reference-shell theme remains development-only.

The file panel imports the pinned `Lampese/office-viewer` Mooncakes package.
Existing `.docx`, `.xlsx`, and `.pdf` paths open in the file panel and are read
as bounded binary payloads (up to 20 MiB). DOCX/XLSX use the standalone viewer's
`office.mbt` reader/layout pipeline. PDFs use its asynchronous PDF.js surface,
with page navigation, zoom, fit to width, rotation, search, and password prompts.
In Word and PDF previews, the **Page thumbnails** toolbar button opens a
collapsible page navigator, initially closed. Click a thumbnail to jump to its
page; the highlight follows document scrolling. Office Viewer provides preview
generation, page synchronization, navigation, caching, and cleanup. OpenSeek owns its
container and open/closed state. The navigator floats over narrow previews, and
supports arrow keys, Home, and End for page navigation.
The Office/PDF controls and password prompts follow the application's language
setting. Preview and selection failures show a short message with retry guidance.
DOCX, XLSX, and PDF previews support trackpad pinch zoom and Ctrl+wheel, with
the toolbar percentage following the document's zoom. Ordinary two-finger
scrolling remains available. DOCX/XLSX use a 10–200% range and PDFs
use 25–400%; zooming keeps the document position under the pointer when the
scroll range permits it. Selecting content continues to work after zooming.

Large Excel workbooks retain their complete used row/column bounds. The shared
Office Viewer mounts only visible cells in the active worksheet, and scrolling
and search can reach cells beyond row 1000 and column 256. Formula inspection,
merged ranges, Notes navigation and feedback selections keep source addresses
as the grid recycles cells. XLSX parsing still uses the reader's resource limits.

Selecting text in DOCX/PDF or a cell range in XLSX opens a preview showing its
content and page or sheet/range. **Add to context** keeps the quotation in the
active conversation; **Cancel** leaves the draft unchanged. Further selections
update the pending preview, while separately confirmed quotations accumulate.
Excel range selections also expose **Copy table** (TSV) and **Markdown** in
the document toolbar. They copy the complete displayed values independently of
the Agent preview's excerpt limit. Blank and merged-cell positions are retained;
merged values occupy one cell and the covered positions remain empty. TSV quotes
embedded tabs, line breaks, and quotes. Markdown uses the first selected row as
its header, escapes literal markup, and represents line breaks with `<br>`.
Copying does not add context or change the workbook. Ranges over one million
cells must be reduced before copying.
Each quotation chip shows its file, location, and content excerpt, with the
selected text in its tooltip. PDF quotations retain a complete
file/hash/parser-bound PDF text-range reference. Image-only pages display
without OCR or selectable text.
The composer's **Attach files** action also accepts PDF, DOCX, and XLSX files
(up to 20 MiB), including clipboard and drop input. A native file already in
the conversation's workspace becomes a file reference immediately. Otherwise,
the composer asks before copying the original into
`.openseek/attachments/<id>/<filename>`; cancelling writes nothing, and the
source file is retained. Browser and remote attachments upload their bytes
after the same confirmation. Imported files are present before sending and
carried into a new task worktree when necessary. Click a file reference to
preview it and select the content to quote; attaching a document creates no
extracted-text or JSON sidecar.
Browser and desktop packages copy the metric-compatible Office fonts and the
accompanying copyright, license and modification notices from the pinned
`Lampese/office-viewer@0.2.3` package into the final web resource tree. The
browser-ready fonts retain the layout engine's glyphs and metrics and use
distinct internal names for the modified font programs. No separate font
checkout or duplicated font assets are needed.

Moon resolves the viewer from the module declared in `moon.mod`;
packaging reads its PDF runtime and font assets from the resolved package.
The runtime and pinned PDF.js engine, worker, stylesheet, CMaps,
standard fonts, codecs, ICC profiles, and license are packaged in both hosts;
PDF previews do not fetch runtime resources from a CDN or require a sibling
Office Viewer checkout.

Answer citation links can navigate to a verified Office location and highlight
it without creating a composer annotation. Both inline citation numbers and
Sources cards use the same local-file route. Supported fragments are PDF
`#page=2` (one-based physical page), DOCX `#heading=Revenue` (unique complete
paragraph text) or `#paragraph=%2Fdocx%2Fbody%2Fp%5B3%5D` (canonical source
selector), and XLSX `#sheet=Revenue&range=B2:D8`. Encode each fragment value
separately; filenames retain the usual Markdown path encoding. Saved citations
using explicit `— p. 2` or `— 第 2 页` metadata also navigate to that PDF page.
Navigation waits for file/PDF loading, including password prompts. Missing or
ambiguous locations and cells outside the rendered preview show a notice while
keeping the file open. PDF page citations outline the page; Word highlights
the matched paragraph's rendered text; Excel switches sheets and highlights
the cited cells. These are navigation highlights rather than Office edits or
persisted annotations.

What still needs preparing, beyond the MoonBit packages:

- The native host links `libproton`, which in turn needs CEF. The Proton
  package ships `libproton` for each platform but not CEF, so the first native
  build assembles a runtime from the two — see "Run during development" below.
- The shared build program stages web files, the engine, licenses, and the
  MoonBit seed below `seekmoon/`. Packaged code asks Proton for its resource
  directory and resolves only this fixed relative tree.

## Build

Moon compiles programs, one sequential Node program assembles browser assets
and stages `seekmoon/`, and Proton owns the final package. Check the shared
program and all Moon compatibility entries with:

```sh
just desktop-build-scripts-check
```

Build the current host's debug package with `just desktop-package`. The
`just` recipe selects the existing platform-specific Moon entry, and that
entry forwards its arguments unchanged to `package/build.mjs`. See
[BUILD.md](BUILD.md) for file ownership, execution order, caching, and
validation limits.

Release builds use a single instance per application identity so Proton can
persist the browser profile, including localStorage preferences such as theme
and font size. A second launch activates the existing window. Pass
`--no-single-instance` (or `OPENSEEK_DESKTOP_SINGLE_INSTANCE=0`) to use a
temporary profile instead. Development builds keep temporary profiles by
design, including when `--single-instance` is passed. Account and engine
settings remain host-owned files.

## Run during development

From the monorepo root, run:

```sh
just desktop-dev
```

The shared program builds the frontend, viz application, and engine, then runs
`proton_cli dev --no-frontend`. Proton prepares the CEF environment,
builds and launches the bare host. The CLI runs through `moonx`,
which fetches the published CLI into the registry cache rather than installing
anything, and installs the matching CEF runtime and subprocess helper into
Proton's user-level immutable store. That first setup may download a large
archive; later development and platform-package runs reuse the validated store
entries.

The executable in `package/dev` is only a compatibility entry. It accepts no
path or build-mode arguments and contains no build or launch implementation.

Development does not use Moon's `data_dir` and does not assemble a package
asset directory. `desktop-dev.html` is served with the repository as its asset
root: it loads the frontend straight from `_build`, the application's source
CSS, and the generated xterm files under `desktop/target/web/`. Mermaid loads
from the verified distribution staged under that same directory. Production
copies those outputs into the fixed package resource tree.

Desktop's shared design tokens are defined in [`styles/tokens.css`](styles/tokens.css).

The launcher declares `desktop/` as Proton's development resource directory.
The host derives the checkout HTML and the fixed native/debug engine from that
directory without passing its executable through those APIs. The executable
location is still used for the worktree-local `desktop/target/dev-state` and
self-update, whose meaning genuinely depends on the running process. The
engine then finds the local MoonBit toolchain through the same deterministic
resolver as production: a bundled seed when one exists, otherwise `moon` on
`PATH`, then `~/.moon/bin`. The development launcher accepts no path arguments.

The shared build program remains the release-layout test. The `just` recipe
builds debug artifacts; release automation passes `--release` through the same
platform command. Package commands cache verified upstream archives below
`desktop/target/vendor-web/cache`; they do not require npm or `node_modules`.

## Test policy

Only add or change Desktop tests when the user explicitly asks. First warn that
agent-written tests can be useless or freeze the current implementation, and
ask which user-visible behavior, external contract, safety property, or prior
regression must be protected; stop if none is specified.

Assert actions against observable UI or host-boundary outcomes, not private
DOM/CSS, `data-*` attributes, timing or ordering constants, or copied fixture
text unless the user names it as part of the contract.

`just test-browser` from `desktop/` builds the browser-console bundle and
mounts the Desktop Rabbita application in Playwright Chromium. It checks
rendered DOM, keyboard and focus behavior, composer send/stop, conversation
creation/archive/restore, settings persistence, skill installation, Codex
login controls and first-turn start/stop, approval decisions, and
narrow-viewport layout without requiring a packaged Desktop host. The
repository root also exposes `just desktop-test-browser` as an alias.

When adding another command-line binary to the Desktop bundle, follow
[`package/README.md`](package/README.md). Copying a file into the package is
only one part of the contract: runtime lookup, child-process and integrated
terminal `PATH`, licensing, signing, platform dependencies, and installed
package smoke tests must move together.

Codex conversations appear beside OpenSeek conversations in the Desktop's
global left sidebar; selecting one uses the same main transcript/composer area,
backed by Codex's `app-server` mode and an isolated `CODEX_HOME` under the
app's per-user runtime directory (`~/Library/Application Support/SeekMoon/codex`
on macOS, `%LOCALAPPDATA%\SeekMoon\codex` on Windows,
`$XDG_DATA_HOME/SeekMoon/codex` on Linux). The Desktop never touches the
CLI's `~/.codex`: Codex account, config, threads, and worktrees in the Desktop
are separate from the CLI, and the first run requires a Desktop-side sign-in.
OpenSeek does not bundle the Codex CLI or store its credentials.
Both packaged and unbundled hosts resolve `codex` from the login-shell `PATH`;
when it is unavailable, the Codex section reports that status without affecting
OpenSeek conversations. See
[`docs/codex-app-server.md`](../docs/codex-app-server.md) for the process,
protocol, approval, and packaging contract.

## Package (Windows)

Build the Windows package on Windows with:

```powershell
cd desktop
moon run package/windows
```

The shared build program builds and verifies the application inputs under
`desktop/seekmoon/`, then calls Proton once to create the portable application,
ZIP, and NSIS outputs under `desktop/dist/`. Proton owns the CEF/runtime files,
package metadata, portable layout, compression, installer layout, and Windows
signing targets. Pass `--release` for optimized MoonBit artifacts. `--target`
is repeatable; for example, build only the portable application and ZIP with:

```powershell
moon run package/windows -- --release --target app --target zip
```

This does not require NSIS. Installer builds require Proton's NSIS dependency,
including `makensis.exe`, on `PATH`.

The Windows package also stages a read-only MoonBit toolchain seed under the
app bundle. At runtime the host copies that seed into the app's per-user
runtime directory, runs `moon bundle --all` and `moon bundle --target wasm-gc`
there, and passes the writable copy as `MOON_HOME` to the engine.

On Windows, the platform native stub embeds the MSVC linker directives that
select the GUI subsystem while retaining MoonBit's generated C `main` entry.
The Windows host requires an MSVC-compatible toolchain; MinGW and GCC-style
Clang are not supported. The shared program patches only the
packaged engine copy to the GUI subsystem; Proton performs the final package
work.

Inside every Windows output, application-owned resources have one fixed path:
`Resources/seekmoon/`, independent of machine and package format.

## Package (macOS)

The shared build program builds the `openseek` engine from the monorepo's
root CLI package and prepares the frontend and MoonBit toolchain inputs.
It delegates the App layout, CEF runtime, helper bundles, package metadata,
signing, ZIP, and DMG to `proton_cli package`. Build a debug app with:

```sh
just desktop-package
# Equivalent macOS entry from the repository root:
moon run ./desktop/package/macos
```

The app-only output is ad-hoc signed by Proton for local use. Codex is not part
of the application bundle.

To build a distribution artifact, select `dmg` or `zip`:

```sh
cd desktop
moon run package/macos -- --release --no-open --target dmg
moon run package/macos -- --release --no-open --target zip
```

- `dist/MoonBit365.dmg` is for first-time installation. It
  contains the app and an `/Applications` shortcut so users can install by
  dragging the app into Applications.
- `dist/MoonBit365.app.zip` carries the same app for in-app
  updates.

`--target` is the compatible repeatable package option. The `dmg` and `zip`
targets always include the app bundle they package.

The bundled engine is built from the same checkout, so the desktop app and its
engine never drift out of version with each other.

The app also contains a read-only MoonBit toolchain seed under
`Contents/Resources`. The signed bundle is not modified on first launch; the
host initializes a writable copy under the per-user runtime directory before
setting `MOON_HOME` for the engine.

The `dmg` or `zip` targets fully ad-hoc sign the app bundle when no identity is
supplied. Such output runs on the build machine, but it is not a distributable
build that Gatekeeper will trust on another machine. For distribution, sign
with a Developer ID Application identity (hardened runtime and a secure
timestamp are applied automatically) and notarize:

```sh
# one-time: xcrun notarytool store-credentials openseek \
#   --apple-id you@example.com --team-id TEAMID --password <app-specific-pw>
moon run package/macos -- \
  --release --no-open --target dmg --target zip \
  --sign "Developer ID Application: Your Name (TEAMID)" \
  --notarize openseek
```

`--notarize` passes the configured keychain profile to Proton, which submits the
signed artifact, waits for approval, and staples the resulting ticket. Without
`--notarize`, the artifacts are not notarized; without `--sign`, the app is only
ad-hoc signed. Such outputs are not intended for distribution.

## Package (Linux)

The shared build program builds and verifies the same `seekmoon/` input tree,
then asks Proton to create the AppDir, CEF/runtime layout, launcher, RPATH, metadata, and
final AppImage under `desktop/dist/`. Build debug artifacts with:

```sh
just desktop-package
```

For an optimized AppImage, invoke the Linux entry from `desktop/`:

```sh
moon run package/linux -- --release
```

Build requirements: `pkg-config` plus the GTK3 and WebKitGTK dev packages
(`libgtk-3-dev` and `libwebkit2gtk-4.1-dev` on Debian/Ubuntu; `gtk3` and
`webkit2gtk-4.1` on Arch), and `curl` (used to fetch `appimagetool` on first
run if it is not already on `PATH`).

The AppImage bundles the desktop host, the engine, and the frontend assets,
plus a read-only MoonBit toolchain seed. The first engine run initializes a
writable toolchain copy under the per-user runtime directory and uses that as
`MOON_HOME`. The AppImage still links against the system WebKitGTK: running it
requires GTK3 and
`libwebkit2gtk-4.1` installed on the host system, which is the standard
arrangement for webview-based AppImages. If your system lacks FUSE2, run it
with `APPIMAGE_EXTRACT_AND_RUN=1`.

### Office width fitting

The fit-width integration requires the `Lampese/office-viewer@0.2.3`
package for width measurement, observation, document rendering, selections,
fonts, and PDF.js. A local Office Viewer checkout is not required.

DOCX opens in Fit width. Explicit zoom and fit choices are retained per file;
Excel opens at 100% and keeps horizontal scrolling unless Fit width is chosen.
