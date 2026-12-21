# Installable console and Web Push

Serve the hosted console over HTTPS. The manifest and icons ship under
`/assets/`, but the app identity and scope are `/`. Launch at `/cloud` so
opening the installed app does not require a connected device.

## Worker boundary

Serve [sw.js](sw.js) at `/sw.js` on the console origin. Its default scope
then covers both `/cloud/` and `/device/`. Only the browser frontend registers
it, never the Proton window. The worker handles push and notification clicks;
it has **no fetch handler and caches nothing**. Installation does not provide
an offline copy of the console or its conversations.

## Subscription lifecycle

The [browser client](../frontend/web_push/) checks for push support and the
relay's VAPID public key. Without either, push is unavailable. Browser
permission alone does not register the device with an account.

- Request permission directly from the user's enable action, before awaiting
  other work. Subscribe with the relay key, then send the endpoint, keys,
  and locale to `/v2/push/subscription` as the signed-in account.
- Resync an existing subscription without prompting again. When disabling
  push, remove the relay registration before unsubscribing in the browser.
- On sign-out, drop the browser subscription. The relay removes its record
  with the session; do not carry it into the next account.

## Delivery and navigation

Keep the worker's payload decoder aligned with the relay sender. Host events
reach the relay through the [remote protocol](../../docs/protocols/remote-protocol.md)
`notify` frame. The worker must show a notification even for malformed input:
iOS can revoke subscriptions for silent pushes.

The root-relative conversation URL doubles as the notification tag, so newer
updates replace older ones for that conversation. On click, focus an existing
console and send `seekmoon.open`. Navigate only if the page does not acknowledge
the request; open a new window if none exists.

Run `node --test sw.test.mjs` from `desktop/pwa/` to exercise the worker.
