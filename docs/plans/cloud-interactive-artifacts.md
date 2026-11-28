# Cloud Interactive Artifacts

## Goal

Bring interactive HTML/SVG artifacts (`openseek-file artifact`), bidirectional
artifact interactions (`setState` context chips and `sendFollowUpMessage`),
session artifact file-card actions (Open, Download, Preview, Share), and inline
transcript images to Cloud Chat (`cloud.moonbitlang.com`), while preserving the
existing `srcdoc` security boundary and Rabbita/MoonPlot workflow used by Host
sessions.

## Accepted Design

### 1. Isolated `srcdoc` Rendering (Decision 1A)

- Reuse the existing `artifact_srcdoc` pipeline in
  `desktop/frontend/transcript/component/artifact_frame.mbt`: fetch HTML/SVG
  source over authenticated Cloud APIs, inject the `window.openseekArtifact`
  bridge, theme/locale host context, and strict CSP
  (`default-src 'none'; connect-src 'none'`), and render inside
  `<iframe sandbox="allow-scripts" srcdoc=...>`.
- Do not switch inline transcript artifacts to `create_preview` hosted URLs.
  `srcdoc` preserves an opaque origin (zero access to Cloud cookies/tokens, no
  outbound exfiltration), avoids preview-URL expiry and cross-origin handshake
  complexity, and keeps live theme/locale sync and offline `viz_export`
  identical across Host and Cloud.

### 2. Dedicated Session-Artifact Cloud API Contract (Decision 2A)

- Do not hardcode `.openseek/sessions/<id>/scratch/artifact/...` or
  `.openseek/archived/sessions/...` on the frontend for Cloud conversations.
- Expose a dedicated session-artifact surface on the Cloud API
  (`https://cloud.moonbitlang.com`), symmetric with the existing `/files/*`
  endpoints:
  - `GET /v1/sessions/:id/artifacts/content?path=<relative>` (and `HEAD` with
    `If-None-Match` for ETag validation): `<relative>` is the normalized path
    inside `scratch/artifact/` (without the `scratch/artifact/` prefix). The
    server resolves active or archived session artifact storage, rejects path
    traversal (`..`, backslashes, empty segments, NUL), enforces an **8 MiB**
    inline read limit, and returns the existing `@protocol.ReadFileReply` JSON
    shape (`Content` / `BinaryContent` / `Oversized`) plus an `ETag` response
    header.
  - `GET /v1/sessions/:id/artifacts/download?path=<relative>`: streams raw
    artifact bytes under `Authorization: Bearer ...` with
    `X-Content-Type-Options: nosniff` and `Content-Disposition: attachment`
    (symmetric with `/files/download`).
  - `POST /v1/sessions/:id/artifacts/preview` (or `POST /v1/sessions/:id/previews`
    with an explicit artifact scope): creates a standalone browser preview URL
    when a user triggers Preview on an HTML session artifact card.
  - `POST /v1/sessions/:id/artifacts/share` (or `POST /v1/sessions/:id/files/share`
    with an explicit artifact scope): publishes a share link for a session
    artifact without downloading bytes through the browser.
- Workspace-relative `openseek-file artifact` files outside `scratch/artifact/`
  (for example `demo.html`) continue to use
  `GET /v1/sessions/:id/files/content?path=<path>&allow_large=true`, assuming
  the backend's `allow_large=true` ceiling allows at least **8 MiB**.

### 3. Phase 1 Sandbox-Backed Storage & Retry Semantics (Decision 3B)

- In Phase 1, Cloud artifacts remain on the session sandbox volume and are read
  through the sandbox.
- Because the frontend speaks only to `/v1/sessions/:id/artifacts/*`, migrating
  backend storage later to durable object storage (readable without waking
  sleeping sandboxes) requires no frontend changes.
- Because sleeping or cold-starting sandboxes can fail transiently in Phase 1:
  - Backend status codes must distinguish retryable sandbox unavailability
    (for example `503` or `409`/busy) from permanent failures (`404` missing
    artifact, `413` / `Oversized`, `401` unauthorized).
  - `ArtifactFileCache` distinguishes permanent failures (`FailedArtifact`) from
    retryable failures (`RetryableArtifact` or a retry flag on failure), offers
    a manual retry action on the fallback card, and clears/retries transient
    failures when the Cloud session stream reconnects or becomes active.
  - Archived Cloud sessions still permit read-only artifact fetches while their
    backing storage exists; interactive rendering works inside the iframe while
    composer attachment and follow-up sending remain disabled.

### 4. Full Phase 1 Functional Scope (Decision 4 — All Items)

1. **Inline Interactive HTML/SVG Rendering**:
   - Pass live Cloud read access (`CloudFiles { epoch, token }` + `account` +
     `session`) into `transcript/component.Input`, keeping credentials strictly
     in live context and never in URIs, DOM attributes, or persistent caches.
   - Support both `scratch/artifact/<rel>` (via `/artifacts/content`) and
     workspace-relative HTML/SVG paths (via `/files/content?allow_large=true`).
   - Clear in-memory artifact and image caches when `cloud.epoch` changes (sign
     out, account switch, `401`) or when a session is retired/deleted.
2. **Bidirectional Interaction (`setState` + `sendFollowUpMessage`)**:
   - Add `@mention_context.InteractiveAnswer(_)` to the Cloud submission mention
     whitelist in `desktop/frontend/cloud/update.mbt` (`State::submit`). Verify
     `prepare_submission`, `prompt_content`, and running-turn `FollowupSubmitted`
     preserve `InteractiveAnswer` envelopes in `<user_mentions>`.
   - Lift the `identity.owner is @interop.Host(_)` restriction in
     `desktop/frontend/artifact_followup.mbt` (`Model::artifact_followup_target`).
     Allow Cloud sessions when `can_compose`, non-archived, not creating a draft
     session, and either idle (`can_send`) or running in a steerable/queueable
     state.
   - Route `confirm_artifact_followup` for Cloud owners to `@cloud.Submit` when
     idle, or `@cloud.ControlAction(owner, @composer.FollowupSubmitted(...))`
     using `model.followup_behavior()` when running, without overwriting the
     user's unsent composer draft.
3. **`scratch/artifact/...` File-Card Parity (Open, Download, Preview, Share)**:
   - Add a dedicated Cloud artifact URI namespace
     `@resource.cloud_artifact_root(origin, account, session)` using scheme
     `openseek-cloud-artifact` in `desktop/frontend/resource/resource.mbt`,
     mirroring `cloud_root` and `cloud_stdlib_root`.
   - Resolve `scratch/artifact/<rel>` references for Cloud conversations to
     `cloud_artifact_root` + `<rel>` in `open_path.mbt` and `file_share.mbt`,
     preserving path validation through `@workspace_file_ref.parse` +
     `file.artifact_path()`.
   - Extend `fileeditor` (`source.mbt`, `cloud_documents.mbt`, `download.mbt`) so
     `openseek-cloud-artifact://` tabs open read-only via `/artifacts/content`,
     clear cleanly in `forget_cloud_files`, and download via
     `/artifacts/download` (browser) or `cloud_file_download` with explicit
     artifact scope (Desktop native streaming download).
   - Extend `file_preview.mbt` and `export_dialog` (`FileSource::CloudArtifact`
     or scoped `CloudFile`) so HTML Preview and Share work on `scratch/artifact/`
     cards.
4. **Inline Transcript Images (`images.mbt`)**:
   - Wire the same live `CloudFiles` context into
     `desktop/frontend/transcript/component/images.mbt`.
   - Resolve workspace-relative Markdown image paths via
     `@cloud_client.read_file` and `scratch/artifact/<rel>` image paths via
     `@cloud_client.read_artifact`, rendering returned `BinaryContent` as
     `data:<media_type>;base64,<data>` URLs and rejecting absolute/external or
     traversal paths on Cloud.

### 5. Sandbox Build Environment (Decision 5 — Verified, Non-Blocking)

- Cloud sandboxes already include `moon` and bundled `share/artifact/` resources
  (packaged via `scripts/package-cli.mbtx`, resolved via
  `resources/resources.mbt`) and have outbound access to `mooncakes.io`.
- Note: root `moon.mod` depends on `moonbit-community/rabbita@0.17.0` but not
  `Lampese/mathplotlib@0.18.0`, and `share/artifact/build.mbtx` compiles inside
  a fresh temporary snapshot without `.mooncakes/`, so `Lampese/mathplotlib` is
  downloaded into `~/.moon/registry/cache` on a sandbox's first chart build.
- Optional follow-up optimization (not blocking Phase 1): pre-warm
  `~/.moon/registry/cache` during sandbox image build by running
  `moon -C share/artifact/rabbita check --target js`.

## Security And Invariant Checklist

- **Credential isolation**: Bearer tokens live only in ephemeral `CloudFiles`
  inputs (`epoch`, `token`), never in `openseek-cloud-artifact://` URIs, DOM
  `data-*` attributes, or caches. Every async reply validates `(owner, epoch)`
  before mutating state; `401` triggers `expire_account` and drops cached Cloud
  artifacts and images.
- **Path confinement**: Only `@workspace_file_ref.parse` + `artifact_path()`
  may construct artifact requests. Absolute paths, `..`, backslashes, NUL bytes,
  and foreign URI schemes are rejected before issuing HTTP requests.
- **Untrusted rendering**: Cloud HTML/SVG artifacts use the exact same
  `sandbox="allow-scripts"` iframe and `default-src 'none'; connect-src 'none'`
  CSP as Host artifacts.
- **Pure Rabbita updates**: All new state transitions remain pure and
  idempotent; cache mutations and retry clears happen through messages only.

## Target Files And Surfaces

### Cloud API Backend (external `cloud.moonbitlang.com` service)

- Add `/v1/sessions/:id/artifacts/content` (`GET` + `HEAD`),
  `/v1/sessions/:id/artifacts/download` (`GET`), and artifact support for
  preview and share endpoints.
- Confirm `GET /v1/sessions/:id/files/content?allow_large=true` supports at
  least 8 MiB and returns `BinaryContent` for raster/SVG images.

### Desktop Protocol And Native Extension (for Desktop Cloud downloads)

- `desktop/protocol/cloud_file_download.mbt` and
  `desktop/protocol/cloud_file_download_test.mbt`: add optional `scope`
  (`workspace` default / `artifact`) to `CloudFileDownloadPayload` in a
  backwards-compatible way.
- `desktop/app/internal/extension/cloud_file_download.mbt` and
  `cloud_file_download_wbtest.mbt`: route `scope = Artifact` requests to
  `/v1/sessions/:id/artifacts/{content,download}`.

### Frontend Cloud Client, Resource URIs, And Cloud State

- `desktop/frontend/resource/resource.mbt` and `resource_test.mbt`: add
  `cloud_artifact_root` (`openseek-cloud-artifact`) and include it in
  `contains` / `relative_to`.
- `desktop/frontend/cloud_client/files.mbt` and `files_wbtest.mbt`: add
  `read_artifact`, `artifact_unchanged`, `download_artifact`, and
  `create_artifact_preview` (or scoped `create_preview`).
- `desktop/frontend/cloud/files.mbt` and `http.mbt`: re-export artifact file
  helpers and support artifact sharing in `share`.
- `desktop/frontend/cloud/update.mbt`: allow `@mention_context.InteractiveAnswer`
  in `State::submit`.
- `desktop/frontend/cloud/controls.mbt`: ensure `FollowupSubmitted` accepts
  drafts carrying `InteractiveAnswer` mentions without mutating the active
  composer draft when invoked from an artifact follow-up.

### Transcript Artifacts And Inline Images

- `desktop/frontend/transcript/component/moon.pkg`: add leaf dependency
  `openseek_desktop/frontend/cloud_client` (no circular dependency).
- `desktop/frontend/transcript/component/component.mbt`: add live `cloud_files`
  context to `Input`, plumb auth epoch & session identity into artifact/image
  owners, and surface retry/unauthorized outcomes cleanly.
- `desktop/frontend/transcript/component/artifact_files.mbt` and
  `artifact_files_wbtest.mbt`: generalize `ArtifactOwner` for `Host` and
  `Cloud`, add Cloud reads (`/artifacts/content` for `scratch/artifact/`,
  `/files/content?allow_large=true` for workspace HTML/SVG), and add retryable
  failure state + retry action for sleeping/cold-starting sandboxes.
- `desktop/frontend/transcript/component/images.mbt`: generalize `ImageOwner`
  for `Host` and `Cloud`, fetching `BinaryContent` via `read_file` or
  `read_artifact`.
- `desktop/frontend/component_transcript.mbt`: pass Cloud `cloud_files` (matching
  `file_ctx(model).cloud_files`) into `transcript_input` for Cloud sessions.

### Follow-Up Sending And File-Card Parity

- `desktop/frontend/artifact_followup.mbt`: allow Cloud targets in
  `Model::artifact_followup_target`, and dispatch Cloud idle submit vs running
  steer/queue in `confirm_artifact_followup`.
- `desktop/frontend/open_path.mbt`, `file_share.mbt`, `file_preview.mbt`, and
  `update.mbt`: resolve `scratch/artifact/<rel>` on Cloud to
  `openseek-cloud-artifact://` for Open, Download, Preview, and Share; keep
  `cloud_chat.mbt` clearing artifact tabs and previews on epoch/session
  retirement.
- `desktop/frontend/fileeditor/source.mbt`, `cloud_documents.mbt`, and
  `download.mbt`: read/check/download `cloud_artifact_root` documents as
  read-only Cloud tabs and forget their view states in `forget_cloud_files`.
- `desktop/frontend/export_dialog/model.mbt`, `commands.mbt`, and `view.mbt`:
  support sharing Cloud session artifacts (`CloudArtifact` or scoped
  `CloudFile`).
- Regenerate `pkg.generated.mbti` for every package whose public signature
  changes.

## Delivery Sequence

1. **Backend Contract Sign-Off**: confirm the 4 items under Open Questions with
   the Cloud API backend team.
2. **PR 1 — Rendering & Inline Images**: `cloud_client` artifact helpers +
   `transcript/component` Cloud artifact rendering (with retryable 3B failure
   handling) + Cloud inline images (`images.mbt`).
3. **PR 2 — Bidirectional Interaction**: `cloud/update.mbt` `InteractiveAnswer`
   whitelist + `artifact_followup.mbt` Cloud idle/steer/queue follow-up
   submission.
4. **PR 3 — File-Card Parity**: `resource.cloud_artifact_root` + Cloud
   `scratch/artifact/` Open (read-only in `fileeditor`), Download (browser +
   Desktop native `cloud_file_download`), Preview, and Share.

## Open Questions For Cloud Backend Sign-Off

1. Exact URL paths: confirm `/v1/sessions/:id/artifacts/content` (`GET`/`HEAD`)
   and `/v1/sessions/:id/artifacts/download` (`GET`), plus whether preview and
   share use `/artifacts/{preview,share}` or a `scope: "artifact"` parameter on
   existing `/previews` and `/files/share`.
2. Response encoding for `/artifacts/content`: confirm reusing
   `@protocol.ReadFileReply` JSON + `ETag` (8 MiB limit) vs raw bytes +
   `Content-Type` + `ETag`.
3. Retryable status code for sleeping/starting sandboxes: confirm exact HTTP
   status (for example `503` vs `409`) so frontend retry UI distinguishes
   transient sandbox wake-up from `404` / `Oversized` / `401`.
4. Existing `/files/content`: confirm `allow_large=true` permits at least 8 MiB
   for workspace HTML artifacts and returns `BinaryContent` for Markdown images.

## Validation Plan

- Confirm whether new or updated Desktop tests are explicitly requested before
  editing Desktop test suites (per `desktop/README.md` policy).
- Package checks on pinned MoonBit toolchain (`desktop/.moonbit-version`, CI
  `0.10.22`):
  - `moon -C desktop/protocol check --deny-warn` and focused download codec
    tests.
  - `moon -C desktop/frontend check --target js --deny-warn` and focused unit
    tests across `resource`, `cloud_client`, `cloud`, `transcript/component`,
    `fileeditor`, and `export_dialog`.
  - `moon -C desktop/app check --target native --deny-warn` for native Cloud
    artifact download routing.
- End-to-end verification (with mocked Cloud API responses and live Cloud
  staging):
  - Render `scratch/artifact/*.html` and workspace `*.html` in Cloud Chat under
    light/dark themes, verify live theme switching without iframe reload.
  - Trigger `setState` chip attachment and `sendFollowUpMessage` (both idle and
    running turn) in Cloud Chat and verify `<user_mentions>` reaches the agent.
  - Simulate `503` / `409` sandbox wake-up, `404`, `Oversized`, and `401`
    (account expiry) to confirm retry state and zero cross-account cache leaks.
  - Open, Download (web + Desktop), Preview, and Share a `scratch/artifact/`
    file card, and render both workspace and `scratch/artifact/` Markdown images.
- Finish each implementation PR with `moon info` and `moon fmt` on affected
  packages and review `.mbti` diffs.
