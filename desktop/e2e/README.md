# Desktop end-to-end tests

This Playwright suite builds and mounts the real Desktop browser-console bundle
in Chromium. It replaces only its HTTP and WebSocket data sources; Rabbita
rendering, DOM patching, focus, keyboard, layout, and event handling run in the
browser. The stateful transport fixture also exercises composer send/stop,
conversation creation/archive/restore, host settings, skill installation, and
OpenAI (ChatGPT OAuth) sign-in plus live dynamic model selection through their real JSON-RPC
client paths. Its repository snapshot also covers changed-file review,
review progress and navigation, Git Graph keyboard interaction, commit
expansion, and immutable historical diffs.

Two question-card layout flows also run in WebKit to cover Safari's grid
sizing, clipping, and narrow-viewport interaction. Shared question state and
protocol cases run in Chromium and model tests.

`mobile_browser.spec.js` covers the phone layout that browsers and the Android
client share; it needs no Android build. Its `@webkit-layout` cases also run in
WebKit.
Its reduced viewport heights simulate layout only, not a real phone's soft
keyboard or browser toolbar.

## Setup

From this directory:

```sh
npm ci
npx playwright install chromium webkit
```

## Run

From `desktop/` or this directory (Just finds the parent `justfile`):

```sh
just test-browser
```

The repository root keeps `just desktop-test-browser` as an alias. After the
bundle has been built, `npm test` in this directory runs Playwright alone.

CI and local `just test-browser` build with
`node package/build.mjs browser --release` from `desktop/`. The smaller bundle
keeps mocked resource responses below Chromium's 100 MiB DevTools pipe limit;
large debug bundles can exceed it after base64 encoding. Both use the same
static-server script compiled for native release to avoid Wasm transfer overhead.

CI runs the browser tests in the official Playwright image, which includes
Chromium, WebKit, and their system dependencies. Keep `PLAYWRIGHT_IMAGE` in
`.github/workflows/desktop.yml` at the same version as `@playwright/test` in
`package.json` and `package-lock.json`. The frontend build and native static
server stay on the Ubuntu runner; the container reuses that server through
the host network, so it needs no MoonBit or C toolchain installation.

Prefer accessible roles, labels, and visible text. Use classes only for
product DOM whose presentation contract is itself under test. Mock network
traffic with Playwright routes and use retrying assertions instead of fixed
sleeps.

Import `test` and `expect` from `tests/support/test.js`. Its pages run with CSS
transitions and animations disabled, so clicks do not wait for moving targets,
and automatically fail on uncaught `pageerror` events. Tag a test
`{ tag: '@motion' }` when it checks motion itself (such as a running spinner,
reduced-motion handling, or geometry during or after a transition), or
`{ tag: '@allow-pageerror' }` when an uncaught error is expected.

Customize host RPCs on `DesktopBrowserHarness` with `app.onRpc(methodOrMatcher, handler)`
or `app.mockRpc({ ... })`, and simulate the native Proton bridge with
`await app.installNative()` (backed by `tests/support/native_bridge.js`) rather
than monkey-patching `replyFor` or hand-rolling `window.__MoonBit__`.

## IndexedDB module contracts

`indexeddb.spec.js` runs the public-interface MoonBit tests from `indexeddb/`
in Chromium and WebKit. The tests require real IndexedDB and are marked skipped
in the Node test gate. `just test-browser` and CI compile them automatically.
When running Playwright directly, first run this from the repository root:

```sh
moon test indexeddb --target js --build-only --include-skipped
```

## Suite scope

Keep E2E cases for browser integration: event wiring, focus, selection, real
rendering, transport ownership, and complete user workflows. Exercise state
transition permutations in the existing model tests. Before adding a browser
case, identify the integration failure that existing model and E2E tests miss.

Use representative combinations when theme, viewport, renderer, or error
variants share the same implementation. Keep extra variants when they exercise
a distinct integration path or reproduce a browser-specific regression.

Avoid checks that only memorialize a removed control or feature, or pin icon
paths, decorative pixel dimensions, alignment, and theme colors. Keep layout
checks tied to observable behavior such as clipping, reachability, or scrolling.

## Offline interactive answers

The artifact runner compiles the Rabbita starter and runs four standalone
component cases plus five state/composer flows. Six file-preview cases use a
self-contained HTML fixture. Run `npm run test:artifact-offline` or
`just desktop-test-artifacts`.

For explicit live-model acceptance, see `tests/integration/README.md`. Given its generated page, `OPENSEEK_LIVE_COMPONENT_HTML=... node --test desktop/e2e/artifact-generation-live.test.mjs` independently tests the retained source and browser behavior. Set `OPENSEEK_LIVE_SELECTION_OUT` to capture a selected state for the live follow-up check. Live calls stay outside offline CI.

## Offline file artifacts

Run `npm run test:artifact-offline` to build the production frontend and exercise
self-contained HTML previews with fixture transport in a headless browser.
Set `OPENSEEK_UI_CAPTURE_DIR` for local captures. From the repository root, run
`node desktop/e2e/run-artifact-offline.mjs`.
