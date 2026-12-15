// Install and launch the normal debug APK on a test emulator before running this file.
// The APK supplies the frontend bundle, the WebMessageListener and the Compose controls.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { setTimeout as delay } from 'node:timers/promises';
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

const { nativeControls, tap } = androidControls(page, adb);

async function returnFromBrowser() {
  let resumed;
  for (let i = 0; i < 30; i++) {
    resumed = adb('shell', 'dumpsys', 'activity', 'activities').match(/topResumedActivity[^\n]+/)?.[0] ?? '';
    if (/webview_shell|chrome|browser/i.test(resumed)) break;
    await delay(100);
  }
  assert.match(resumed, /webview_shell|chrome|browser/i);
  adb('shell', 'input', 'keyevent', '4');
}

async function panels(cloud) {
  const requests = [];
  let authorization = null;
  await page.route('**/v1/me/connectors/*', async (route) => {
    const op = new URL(route.request().url()).pathname.split('/').pop();
    requests.push(op);
    if (op === 'connect')
      authorization = { attempt: 'test-grant', url: 'https://provider.invalid/activate', code: 'LOCAL-42' };
    if (op === 'cancel') authorization = null;
    return route.fulfill({
      json: {
        connectors: [
          {
            id: 'notes',
            name: 'Notes',
            skill: 'notes',
            source: 'fixture',
            auth: 'oauth',
            connected: false,
            error: null,
          },
        ],
        authorization,
        error: null,
      },
    });
  });
  const draft = 'Return to this unsent draft';
  const editor = page.locator('#task');
  await editor.fill(draft);
  assert.equal(cloud.postCount, 0);
  await tap('Navigation');
  await tap('Settings');
  adb('shell', 'input', 'keyevent', '66');
  assert.equal((await nativeControls('Remote')).length, 1, 'native Settings is visible');
  assert.equal(cloud.postCount, 0);
  await page.keyboard.press('Enter');
  await tap('Close');
  assert.equal(await editor.inputValue(), draft);
  assert.equal(cloud.postCount, 0, 'Enter over Settings must leave the underlying draft unsent');
  console.log('PASS: Enter over native Settings preserves the draft without a submission');
  await editor.fill('');
  await tap('Navigation');
  await tap('Settings');
  await tap('Appearance');
  const theme = page.getByRole('group', { name: 'Theme', exact: true });
  for (const mode of ['Dark', 'Light', 'System']) {
    await theme.getByRole('button', { name: mode, exact: true }).click();
    if (mode === 'System') break;
    // Native insets are controlled by Compose, independent of the WebView's palette.
    let applied = false;
    for (let attempt = 0; attempt < 30; attempt++) {
      const window = adb('shell', 'dumpsys', 'window', 'windows').split(/Window #\d+ Window\{/)
        .find(entry => entry.split('\n')[0].includes(pkg + '/'));
      if (window && window.includes('LIGHT_STATUS_BAR') === (mode === 'Light')) {
        applied = true;
        break;
      }
      await delay(100);
    }
    assert.ok(applied, 'system bar appearance follows ' + mode);
  }
  console.log('PASS: Android system bars follow the hosted appearance setting');
  await tap('Back');
  await tap('Remote');
  await tap('Add a device');
  const dialog = page.getByRole('dialog', { name: 'Add a device', exact: true });
  await dialog.waitFor();
  assert.equal((await nativeControls('Navigation')).length, 0);
  adb('shell', 'input', 'keyevent', '4');
  await dialog.waitFor({ state: 'hidden' });
  await tap('Back');
  await tap('MCP');
  await tap('Connect');
  await tap('Open authorization page');
  await returnFromBrowser();
  await Promise.all([
    page.waitForResponse((response) => response.url().endsWith('/connectors/cancel')),
    tap('Cancel'),
  ]);
  assert.equal(requests.filter((op) => op === 'connect').length, 1);
  assert.equal(requests.filter((op) => op === 'cancel').length, 1);
  await tap('Back');
  await tap('Close');
  await tap('Navigation');
  await tap('Skills');
  await tap('Installed (1)');
  const skill = page.getByRole('button', { name: cloud.cloudSkills[0].name, exact: true });
  await skill.click();
  adb('shell', 'input', 'keyevent', '4');
  await skill.waitFor();
  adb('shell', 'input', 'keyevent', '4');
  console.log('PASS: native devices form and Back, MCP authorization round trip, Skills details and Back');
}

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
  cloud.titles.set(sessionA, 'Identical fixture title');
  cloud.titles.set(sessionB, 'Identical fixture title');
  const content = Array.from({ length: 80 }, (_, i) => 'Transcript line ' + i).join('  \n');
  cloud.histories.set(sessionA, {
    generating: false,
    messages: [{ id: 1, task_id: 'long', kind: 'assistant_message', data: { content }, created_at: 1000 }],
  });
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
  await page.route('**/v2/auth/me', request => request.fulfill({status: 503}), {times: 1});
  await page.goto(origin + '/cloud');
  await Promise.all([
    page.waitForResponse(response => response.url().endsWith('/v2/auth/me') && response.status() === 401),
    page.getByRole('button', {name: 'Try again', exact: true}).click(),
  ]);
  assert.ok(await page.evaluate(() =>
    window.consoleMobileShellV2?.capabilities.includes('page')
  ), 'the app negotiated Page');
  await tap('Continue with GitHub');
  await returnFromBrowser();
  assert.equal((await nativeControls('Continue with GitHub')).length, 1);
  console.log('PASS: the Web account retry opens native Welcome and its sign-in button launches the browser');

  cloud.accountSignedIn = true;
  // Only this document leaves page rendering to the WebView.
  await page.addInitScript(url => {
    if (location.href !== url) return;
    document.addEventListener('readystatechange', () => {
      const host = window.seekMoonMobileShellHost;
      host.capabilities = host.capabilities.filter(name => name !== 'page');
    }, {once: true});
  }, route(sessionB));
  await page.goto(route(sessionB));
  await page.locator('#task').waitFor();
  const partial = await page.evaluate(() => window.consoleMobileShellV2.capabilities);
  assert.ok(partial.includes('sidebar') && !partial.includes('page'));
  await tap('Navigation');
  await tap('Close sidebar');
  console.log('PASS: the native drawer is reachable after Welcome without the Page capability');

  const unavailable = origin + '/device/device-a/not-a-page';
  await page.goto(unavailable);
  const documentId = await page.evaluate(() => window.consoleMobileShellV2.documentId);
  await tap('Retry');
  await page.waitForFunction(id => {
    const current = window.consoleMobileShellV2?.documentId;
    return current && current !== id;
  }, documentId);
  assert.equal(page.url(), unavailable);
  await tap('Open Cloud');
  await page.waitForURL(origin + '/cloud');
  console.log('PASS: native recovery retries the same device link and opens Cloud');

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
  assert.ok(!capabilities.includes('composer'), 'Android keeps the Web editor');
  for (const domain of ['appearance', 'sidebar', 'workspaces', 'account', 'cloudHistory', 'presentation', 'skills', 'settingsNavigation', 'settingsDevices', 'settingsMCP', 'chatHeader', 'transcript']) {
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
  const transcript = page.locator('#transcript');
  await transcript.getByText('Transcript line 79', { exact: false }).first().waitFor({ state: 'attached' });
  await transcript.evaluate((el) => {
    el.scrollTop = 0;
  });
  await tap('Conversation actions');
  await tap('Show panel');
  const hidePanel = page.getByRole('button', {name: 'Hide panel', exact: true});
  await hidePanel.waitFor();
  assert.equal((await nativeControls('Jump to latest')).length, 0, 'the file panel covers the transcript');
  await hidePanel.click();
  await tap('Jump to latest');
  await page.waitForFunction(() => {
    const el = document.querySelector('#transcript');
    return el.scrollHeight - el.clientHeight - el.scrollTop <= 4;
  });
  await tap('Conversation actions');
  await tap('Export');
  const exportDialog = page.getByRole('dialog', {name: 'Export conversation', exact: true});
  await exportDialog.waitFor();
  assert.equal((await nativeControls('Navigation')).length, 0, 'a modal covers the drawer button');
  adb('shell', 'input', 'keyevent', '4');
  await exportDialog.waitFor({state: 'hidden'});
  console.log('PASS: file panel dismissal restores native transcript jump, chat menu and modal Back');
  await panels(cloud);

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
