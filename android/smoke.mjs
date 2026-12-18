#!/usr/bin/env node
// Run only against the Connect debug app on a test emulator. Preserves app
// data and credentials; all conversation traffic uses the in-memory fixture.
import { execFileSync } from 'node:child_process';
import { mkdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { _android } from '../desktop/e2e/node_modules/playwright/index.mjs';
import { androidControls } from './smoke_controls.mjs';
import { DesktopBrowserHarness } from '../desktop/e2e/tests/support/desktop_browser_harness.js';

const serial = process.env.ANDROID_SERIAL;
if (!serial) throw new Error('Set ANDROID_SERIAL to the test emulator');
const adb = `${process.env.ANDROID_HOME}/platform-tools/adb`;
const run = (...args) => execFileSync(adb, ['-s', serial, ...args], { encoding: 'utf8' }).trim();
const pkg = 'com.moonbit.openseek.connect.debug';
const home = 'https://moonbit365.com/console/android/index.html';
const device = (await _android.devices()).find(candidate => candidate.serial() === serial);
if (!device) throw new Error('Test emulator is not connected');
const page = await (await device.webView({ pkg })).page();
page.setDefaultTimeout(15000);
const { nativeControls, tap: tapControl } = androidControls(page, run);
const back = () => run('shell', 'input', 'keyevent', '4');
const output = fileURLToPath(new URL('./app/build/smoke/', import.meta.url));
mkdirSync(output, { recursive: true });
const check = (ok, label) => { if (!ok) throw new Error(label); };
const resumed = () => run('shell', 'dumpsys', 'activity', 'activities')
  .match(/(?:topResumedActivity|mResumedActivity)[^\n]*/)?.[0] ?? '';
const until = async (ok, label) => {
  for (let attempt = 0; attempt < 50; attempt += 1) {
    if (await ok()) return;
    await new Promise(resolve => setTimeout(resolve, 200));
  }
  throw new Error(label);
};
const visible = label => until(async () => (await nativeControls(label)).length > 0, `Missing native ${label}`);

async function openGitMenu() {
  // The Git chip follows the model, reasoning and approval pickers in a
  // horizontally scrollable row. Locate that row in the UIAutomator snapshot.
  await visible('Ask MoonBit 365');
  const xml = run('shell', 'cat', '/data/local/tmp/openseek-shell.xml');
  const [left, top, right, bottom] = await page.evaluate(xml => {
    const tree = new DOMParser().parseFromString(xml, 'application/xml');
    const model = tree.querySelector('node[content-desc^="Model, "]');
    return model.closest('node[scrollable="true"]').getAttribute('bounds').match(/\d+/g).map(Number);
  }, xml);
  const y = String(Math.round((top + bottom) / 2));
  run('shell', 'input', 'swipe', String(right - 20), y, String(left + 20), y, '350');
  await tapControl('android/smoke, On branch android/smoke');
  await visible('Create pull request');
}

try {
  // Keep unmocked requests off the network; the harness below owns every API
  // reply.
  const assets = new URL('.', home);
  await page.route('**/*', route => {
    const url = new URL(route.request().url());
    return url.origin === assets.origin &&
      (url.pathname.startsWith(assets.pathname) || url.pathname.startsWith('/assets/'))
      ? route.continue() : route.abort();
  });
  const app = new DesktopBrowserHarness(page);
  // The native Git chip opens a menu only when the checkout has a link.
  app.gitBranch = { branch: 'android/smoke' };
  app.gitPullRequest = { branch: 'android/smoke', compare_url: 'https://github.com/fixture/repo/compare/android/smoke' };
  // The export the Download step saves.
  const reply = app.replyFor.bind(app);
  app.replyFor = request => request.method === 'session.snapshot'
    ? { html: '<html>Android smoke export</html>', json: '{}' }
    : reply(request);
  await app.install();
  // The APK answers the frontend's document paths with its bundled document.
  // Let those navigations through to it instead of the desktop harness's
  // /dist/browser document, which only the desktop test server has.
  await page.route(url => url.origin === assets.origin &&
    (url.pathname === '/cloud' || url.pathname.startsWith('/cloud/') || url.pathname.startsWith('/device/')),
  route => route.continue());
  await page.goto(home);
  await page.waitForURL(url => url.pathname === '/cloud');
  await tapControl('Navigation');
  await visible('Workspaces');
  await device.screenshot({ path: `${output}drawer.png` });
  back();
  await tapControl('Navigation');
  await tapControl('Workspaces');
  await tapControl(app.liveSessions[0].title);
  await page.waitForURL(url => url.pathname === '/device/device-a/chat/session/session-1');
  const deviceUrl = page.url();
  await openGitMenu();
  back();
  await visible('Ask MoonBit 365');
  check(!(await nativeControls('Create pull request')).length, 'Back left the Git menu open');
  check(page.url() === deviceUrl, 'Back left the page under the Git menu');

  await tapControl('Ask MoonBit 365');
  run('shell', 'input', 'text', 'Android%skeyboard%sfixture');
  await visible('Android keyboard fixture');
  check(run('shell', 'dumpsys', 'input_method').includes('mInputShown=true'), 'composer did not open the IME');
  await device.screenshot({ path: `${output}device-keyboard.png` });
  back();
  await tapControl('Send');
  await tapControl('Stop');
  await until(() => app.requests.some(r => r.method === 'agent.cancel' && r.params.run_id === 'run-e2e'), 'stop request');
  const starts = app.requests.filter(r => r.method === 'agent.start');
  check(starts.length === 1 && starts[0].params.task === 'Android keyboard fixture', 'device prompt');

  check(await page.evaluate(() => window.consoleMobileShellV2.capabilities.includes('exportSave')),
    'The system save smoke requires exportSave');
  await tapControl('Conversation actions');
  await tapControl('Export');
  await visible('Export conversation');
  await tapControl('Download');
  await until(() => resumed().includes('documentsui'), 'Download did not open the save dialog');
  await device.screenshot({ path: `${output}device-download.png` });
  back();
  await until(() => resumed().includes(pkg), 'cancelling the save dialog left the app');
  // The sheet offers Download again only after the cancelled save settles.
  await visible('Download');
  back();
  await visible('Conversation actions');
  check(!(await nativeControls('Export conversation')).length, 'Back left the export sheet open');
  check(page.url() === deviceUrl, 'Back left the page under the export sheet');
  check(app.pageErrors.length === 0, `page errors: ${app.pageErrors.join('; ')}`);
  console.log('PASS: bundled entry and device page, native Workspaces and composer, send/stop, Back on menu, modal and drawer, export download');
} finally {
  await page.unrouteAll({ behavior: 'wait' });
  // Reload disposes every fixture socket and restores the real application entry.
  await page.goto(home);
  await device.close();
}
