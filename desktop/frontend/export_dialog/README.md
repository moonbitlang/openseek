# Conversation export, share, and import

Capture the conversation, workspace, and archive placement when opening the
dialog. Switching conversations must not redirect an outstanding operation.
Work exports include recorded tool activity and direct subruns. Cloud exports
use committed visible messages. Neither restores workspace files.

## Download

Download saves standalone HTML without publishing it. The native window uses
`session.export` for local Work and `session.snapshot_save` for client-rendered
snapshots. Cancellation leaves the dialog open. If opening a saved file fails,
report the successful save and its path.

Browsers normally download the HTML directly. On Android, wait for native
completion only when [the shell](../mobile_shell/README.md) negotiated
`exportSave` with `presentation` and `transfers`. Do not infer it from
`transcriptOnly`. Starting the download is not confirmation: `saveResult`
settles the originating document's pending `requestId` exactly once as
`saved` (optional `displayName`), `cancelled`, or `failed` (nonblank `reason`).

## Publication and authority

Only an explicit Share action publishes a snapshot. Anyone with the link can
read it for seven days. Closing the dialog does not revoke it, and a late
reply must not reopen the dialog. On domestic web, `allow_share=false` removes
Share from both web and native forms and blocks the action in the update
logic. Download remains available.

- Local native Work captures and uploads on the host with its own account.
- Remote Work obtains a single upload grant with the client's account. Send
  `session.share` the grant, source metadata, and idempotency key, never the
  account token. The host captures once and uploads HTML and JSON itself.
- Cloud captures and publishes server-side through `/share`. The frontend
  does not relay snapshots or receive storage credentials.

Retry a failed internal upload once with identical content and the same key.
Never automatically replay a disconnected outer RPC or Cloud request. Another
explicit Share starts a new capture with a new key. An account 401 requires
sign-in; a grant 403 permits retry without signing out. A stale reply must
not invalidate a replacement account.

## Import

A JSON export or public share URL creates a new conversation, preserving its
records and system prompt. Local share imports fetch public JSON without
credentials or redirects. Continuing uses the destination workspace's files.
On domestic web, `allow_share=false` hides share-link import from both web and
native forms and blocks link actions in the update logic, while JSON file import
remains available.

Cloud accepts only Cloud exports. Send JSON text or the share URL to
`POST /v1/sessions/import`; the service fetches links from its account origin,
not the browser. Open the new chat only if the initiating account is still
active when the response arrives.
