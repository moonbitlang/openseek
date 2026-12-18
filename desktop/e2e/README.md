# Desktop browser tests

Playwright mounts the release Rabbita bundle in a real browser. A native static
server serves the build; fixtures replace the HTTP and WebSocket data sources.
This exercises rendering, focus, events, and client protocol handling, not the
real backend, Proton window, or Android shell. Use the [Desktop validation
guide](../AGENTS.md) for changes that cross those boundaries.

## Install and run

From `desktop/e2e/`:

```sh
npm ci
npx playwright install chromium webkit
```

From the repository root:

```sh
moonx cli/just desktop-test-browser
moonx cli/just desktop-test-artifacts
```

The browser command builds the release console and IndexedDB tests before
running Playwright. From `desktop/e2e/`, `moonx cli/just test-browser` does the same;
`npm test` reruns Playwright against the existing build. To focus a rerun:

```sh
npm test -- --grep 'test title' --debug
```

The [offline artifact runner](run-artifact-offline.mjs) also runs via
`npm run test:artifact-offline` in this directory. It builds the starter and
release bundle, then checks standalone interactions, selection transfer, and
HTML previews with fixture transport. Set `OPENSEEK_UI_CAPTURE_DIR` for local
screenshots. [Live-model acceptance](../../tests/integration/README.md) is
separate from offline CI.

## Harness and debugging

- Keep the release build for browser tests. Base64-encoded debug resources
  can exceed Chromium's 100 MiB DevTools pipe limit for mocked responses.
- IndexedDB contracts need a browser and are skipped in Node. If running
  Playwright directly after changing them, rebuild from the repository root:
  `moon test indexeddb --target js --build-only --include-skipped`.
- Import `test` and `expect` from [the shared fixture](tests/support/test.js).
  It disables motion and fails on uncaught page errors. Use `@motion` for
  tests that need animation and `@allow-pageerror` only for expected errors.
- Override host replies with `app.onRpc(...)` or `app.mockRpc(...)`. Use
  `await app.installNative()` to simulate Proton rather than replacing the
  bridge by hand.
- Keep the CI Playwright image version aligned with `@playwright/test` in
  the manifest and lockfile. A reduced viewport simulates layout, not a
  phone's virtual keyboard or browser toolbar.

Reserve browser cases for integration failures a model test would miss.
Exercise controls by role or label and use retrying assertions on the result
of the action. Keep state permutations in model tests and review styling in
a preview rather than pinning presentation in assertions.
