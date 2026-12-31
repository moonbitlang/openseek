# Mobile Shell V2 Protocol Contract

`SeekMoonMobileShell/2` bridges the shared MoonBit frontend (`desktop/frontend/mobile_shell/`) with native mobile hosts (Android & iOS). Design and visual constraints live in [docs/design/mobile-app.md](../../../docs/design/mobile-app.md).

Source of truth for wire names, dependencies, and schemas:
- Domain registry & negotiation: [protocol.mbt](protocol.mbt)
- Command endpoints & codecs: [commands.mbt](commands.mbt), [composer.mbt](composer.mbt)
- Generic ordered form schema: [form.mbt](form.mbt)
- Presentation scoping & visibility: [presentation.mbt](presentation.mbt), [state_delivery.mbt](state_delivery.mbt)
- Representative wire fixtures: [fixtures/protocol.json](fixtures/protocol.json)

## 1. Handshake & Negotiation

- Before the frontend mounts on `https://moonbit365.com` (top frame only), the host injects `window.seekMoonMobileShellHost = { version: 2, capabilities: [...] }`.
- Negotiation is capability-based, never platform-name-based. A domain is granted only when both the domain and every transitive dependency in [protocol.mbt](protocol.mbt) are offered. Unknown or duplicate offers are ignored.
- Each document mints a unique `documentId` and replies with `hello`. Hosts must verify the committed document's `window.consoleMobileShellV2.documentId` before applying snapshots or sending commands.
- Unclaimed capabilities retain their existing Web path; Web, Desktop, and iOS remain unaffected when newer domains are unoffered.
- **`transcriptOnly`**: Negotiated only when the host offers the complete required native UI set in [protocol.mbt](protocol.mbt). `exportSave` is negotiated independently.
- **`documentToolbar`** is optional, including for `transcriptOnly` hosts. Keep the shared file viewer mounted across Office, PDF, text/code, Markdown, diagrams, images, and diffs. It owns rendering, selection, sheet tabs, annotations and password prompts. The host owns navigation, zoom/wrap, and optional search only while it has a valid toolbar snapshot. A snapshot with `loading: true` carries just the file identity, title and close action until the viewer can supply its tools.
- **`composerPickers`** requires `composerControls`, `composer`, and `presentation`. Its one-shot `open` event carries `editorToken` and an existing picker `id`. Open only an enabled picker in the current visible editor; selections still use the current `composerControls` snapshot.
- **No `terminal` domain**: Mobile hosts do not support Terminal.

## 2. Scoping & Lifetime Invariants

- **Document scope (`documentId`)**: Reload, navigation, or `page: crashed` retires the document and rejects all pending commands.
- **Account scope (`account` / `accountScope`)**: Account switches cancel in-flight requests and retire old snapshots and history.
- **Presentation scope (`presentationId`)**: All `Conversation`, `Overlay`, `Preferences`, `Tool`, and `RecoveryPanel` snapshots carry `presentationId`. A new `presentationId` retires prior controls and queued edits. Replacing a `token` within the same `presentationId` updates content in place without dismissing the sheet.
- **Independent lifetimes**:
  - `notifications` remain visible and actionable even over dialogs/tools; expiration is owned by MoonBit.
  - `nativePush` is optional and document-scoped. Its state is `null` until a signed-in relay account can receive commands. The host echoes the current `account` and `scope` on every command. Retire pending notification taps on sign-out or account change.
  - `questions` are keyed by `request` UUID: token rotation for the same `request` preserves open sheet state and local answers; a new `request` resets them.
  - `composer` and `composerControls` are scoped by `editorToken` (not `presentationId`). When `composerControls.images` is `null` for the same `editorToken`, the host retains the previously delivered image array; a new array replaces it and a `null` snapshot or editor change clears it.

## 3. Command & Form Execution Rules

- **Strict decoding**: Unknown optional fields on known items may be ignored; unknown required item kinds, control kinds, or malformed payloads must fail decoding rather than render a blank success screen.
- **Opaque action IDs**: Hosts send the snapshot's opaque control/option `id` with the current `token` (and optional string `value` for editable controls). Disabled or absent controls have no handler.
- **Serialized form edits**: Field edits execute FIFO per presentation, coalescing consecutive edits to the same field `id` and attaching the latest valid `token` for that presentation. Action submissions (`Save`, `Confirm`, etc.) wait behind pending edits. On failure or presentation replacement, stop and clear the queue without auto-replaying side-effect commands.
- **Passwords**: Password fields emit `hasValue: Bool` (never `value`). Clearing sends `""`.
- **Document controls** use the regular form queue. Reset pending edits when `file` or `version` changes. After mounting the single-row native toolbar, set `data-document-toolbar="compact"` on the committed document root so the page hides its Web tab strip and breadcrumb chrome. Remove the attribute on a null or undecodable snapshot or when retiring the toolbar. A host that leaves the attribute unset retains the shared controls.
- **Single-shot terminal semantics**:
  - `contextMenu`: executes at most one action; write to clipboard only after the `copy` command completes; send `cancel` on dismissal.
  - `exportSave`: `saveResult` settles a pending export `requestId` exactly once (`saved` with optional `displayName`, `cancelled`, or `failed` with nonblank `reason`) on the originating document.
  - `inlineSurfaces`: `openMedia` is a one-shot event (`{ src, alt }`); `quote` is a tokenless command carrying nonblank `data.text`.
- **Native push**: MoonBit emits `offer` after a local submission succeeds and `enable` or `settings` on explicit user actions. The host owns permission and the per-account choice. Its `device` command reports `off`, `registering`, `blocked`, `failed` or `ready` with `environment` and the hex `deviceToken`. MoonBit reports relay registration with `enabled` or `registrationFailed` and confirms removal with `disabled`. Persist a new opt-in only on `enabled`. The host sends `open` once for a validated notification path, including over a settings panel.

## 4. Adding a Capability

1. Add the `Domain` and transitive `requires` entry in [protocol.mbt](protocol.mbt) and visibility rules in [presentation.mbt](presentation.mbt).
2. Bind a typed `Endpoint` in [commands.mbt](commands.mbt) and keep Web fallback intact when `!owns(domain)`.
3. Add state/command examples to [fixtures/protocol.json](fixtures/protocol.json) and unit tests covering both owned and unowned paths.
4. Implement native decode, UI, error/recovery, and Back handling before adding the domain to the host offer.
