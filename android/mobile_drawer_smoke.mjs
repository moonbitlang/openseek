// Install and launch the normal debug APK on a test emulator before running this file.
// The APK supplies the frontend bundle, the WebMessageListener and the Compose controls.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { _android } from '../desktop/e2e/node_modules/playwright/index.mjs';
import { androidControls } from './smoke_controls.mjs';
import { CloudHarness, authOrigin, sessionA, sessionB } from '../desktop/e2e/tests/support/cloud_harness.js';

const serial = process.env.ANDROID_SERIAL;
assert.match(serial ?? '', /^emulator-\d+$/, 'Set ANDROID_SERIAL to the test emulator');
const adb = (...args) =>
  execFileSync(process.env.ANDROID_HOME + '/platform-tools/adb', ['-s', serial, ...args], {
    encoding: 'utf8',
  }).trim();
const pkg = 'com.moonbit.openseek.connect.debug';
const device = (await _android.devices()).find((candidate) => candidate.serial() === serial);
assert.ok(device);
const page = await (await device.webView({ pkg })).page();
const origin = authOrigin;
const bundled = (url) =>
  url.origin === origin &&
  (url.pathname === '/cloud' ||
    url.pathname.startsWith('/cloud/') ||
    url.pathname.startsWith('/device/') ||
    url.pathname.startsWith('/console/') ||
    url.pathname.startsWith('/assets/'));
const route = (id) => origin + '/cloud/session/' + id;

const { nativeControls, tap, longPress } = androidControls(page, adb);

async function run() {
  const fixtureOnly = await page.evaluate((origin) => {
    if (location.origin !== origin) return true;
    const saved = localStorage.getItem('seekmoon.account.v1');
    return !saved || JSON.parse(saved).token.startsWith('ts_fixture-');
  }, origin);
  assert.ok(fixtureOnly, 'Use a test emulator without a signed-in personal account');
  // Drop network destinations the in-memory services do not handle.
  await page.route('**/*', (r) => (bundled(new URL(r.request().url())) ? r.continue() : r.abort()));
  const cloud = new CloudHarness(page, { cached: false });
  cloud.device.liveSessions = Array.from({ length: 9 }, (_, index) => ({
    id: 'session-' + (index + 1),
    title: 'Workspace chat ' + (index + 1),
    updated_at_ms: 10 - index,
  }));
  cloud.accountSignedIn = true;
  cloud.titles.set(sessionA, 'Identical fixture title');
  cloud.titles.set(sessionB, 'Identical fixture title');
  cloud.sessionSettings.set(sessionA, { updated_at: 2000 });
  cloud.sessionSettings.set(sessionB, { updated_at: 1000 });
  await cloud.install();
  await page.route(bundled, r => r.continue());
  await page.addInitScript(() => {
    localStorage.removeItem('seekmoon.account.v1');
    // Playwright's WebSocket mock calls URL.parse, which WebView 124 lacks.
    if (!URL.parse) URL.parse = (input, base) => {
      try { return new URL(input, base); } catch { return null; }
    };
  });
  await page.goto(route(sessionA));
  await page.locator('#task').waitFor();
  const expectedDigest = process.env.SHELL_WEB_SHA256;
  if (expectedDigest) {
    const digest = await page.evaluate(async () => {
      const script = document.querySelector('script[src*="frontend.js"]');
      const bytes = await (await fetch(script.src)).arrayBuffer();
      const digest = await crypto.subtle.digest('SHA-256', bytes);
      return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, '0')).join('');
    });
    assert.equal(digest, expectedDigest, 'served frontend.js release');
    console.log('Verified served frontend.js ' + digest);
  }
  const capabilities = await page.evaluate(() => window.consoleMobileShellV2?.capabilities ?? []);
  for (const domain of ['sidebar', 'workspaces', 'account', 'cloudHistory']) {
    assert.ok(capabilities.includes(domain), domain);
  }
  // Open both same-labelled rows through the system accessibility tree.
  for (const [index, id] of [
    [1, sessionB],
    [0, sessionA],
  ]) {
    await tap('Navigation');
    await tap('Identical fixture title', (rows) => rows.length === 2 && rows[index]);
    try {
      await page.waitForFunction(
        (id) => document.querySelector('[data-transcript-session]')?.dataset.transcriptSession === id,
        id,
      );
      await page.waitForURL(route(id), { timeout: 6000 });
    } catch (err) {
      const active = await page
        .locator('[data-transcript-session]')
        .first()
        .getAttribute('data-transcript-session');
      throw Error(
        'Native drawer selected transcript ' + active + ', URL ' + page.url() + ', expected ' + id,
        { cause: err },
      );
    }
  }
  console.log('PASS: both same-title conversations open by ID from the native drawer');
  await longPress('Navigation');
  await tap('Export');
  const exportDialog = page.getByRole('dialog', {name: 'Export conversation', exact: true});
  await exportDialog.waitFor();
  assert.equal((await nativeControls('Navigation')).length, 0, 'a modal covers the drawer button');
  adb('shell', 'input', 'keyevent', '4');
  await exportDialog.waitFor({state: 'hidden'});

  await page.route('**/v1/me/github/repos?*', (r) =>
    r.fulfill({
      json: {repos: [], has_more: false, connected: true, login: 'fixture', authorize_url: 'https://github.invalid/fixture'},
    }),
  );
  for (const title of ['Import from GitHub repository', 'Import conversation']) {
    await tap('Navigation');
    await tap(title);
    const dialog = page.getByRole('dialog', { name: title, exact: true });
    await dialog.waitFor();
    adb('shell', 'input', 'keyevent', '4');
    await dialog.waitFor({ state: 'hidden' });
    assert.equal(page.url(), route(sessionA), 'Back dismisses only the import form');
  }
  console.log('PASS: distinct GitHub and conversation import dialogs close with system Back');
  await tap('Navigation');
  await tap('Workspaces');
  await tap('Show more');
  const [, width, height] = [...adb('shell', 'wm', 'size').matchAll(/(\d+)x(\d+)/g)].at(-1);
  const x = String(Math.round(Number(width) / 2));
  adb(
    'shell',
    'input',
    'swipe',
    x,
    String(Math.round(Number(height) * 0.76)),
    x,
    String(Math.round(Number(height) * 0.32)),
    '350',
  );
  await tap('Workspace chat 9');
  await page.waitForURL(/\/device\/device-a\/chat\/session\/session-9/);
  await tap('Navigation');
  await tap('New chat in workspace');
  await page.waitForURL((url) => url.pathname === '/device/device-a/chat/new');
  await page.goto(route(sessionA));
  await page.locator('#task').waitFor();
  let requests = 0;
  await page.route('**/v2/devices', (route) => {
    requests++;
    return route.fulfill({ json: { devices: [] } });
  });
  await tap('Navigation');
  await tap('Workspaces');
  for (let expectedRequests = 1; expectedRequests <= 2; expectedRequests++) {
    await Promise.all([
      page.waitForResponse((response) => response.url().endsWith('/v2/devices')),
      tap('Refresh'),
    ]);
    assert.equal(requests, expectedRequests, 'one device request per refresh, including an empty roster');
  }
  adb('shell', 'input', 'keyevent', '4');
  console.log('PASS: workspace disclosure, session selection, new conversation and empty roster refresh');
}

try {
  await run();
} finally {
  await device.close();
}
