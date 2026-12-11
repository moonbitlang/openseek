import { test, expect } from './support/test.js';
import { CloudHarness, authOrigin, sessionA } from './support/cloud_harness.js';

test.use({viewport: {width: 393, height: 851}, isMobile: true, hasTouch: true});

async function openChat(page) {
  const cloud = new CloudHarness(page);
  const content = Array.from({length: 80}, (_, i) => 'Transcript line ' + i).join('  \n');
  cloud.histories.set(sessionA, {generating: false, messages: [
    {kind: 'assistant_message', task_id: 'long', data: {content}, created_at: 1},
  ]});
  await cloud.install();
  await page.addInitScript(() => {
    window.seekMoonMobileShellHost = {version: 2, capabilities:
      ['page', 'account', 'cloudHistory', 'sidebar', 'workspaces', 'presentation', 'settingsNavigation', 'skills', 'chatHeader', 'transcript']};
    window.snapshots = {};
    window.openseekAndroidMobileShellV2 = {postMessage(raw) {
      const message = JSON.parse(raw);
      if (message.type === 'state') window.snapshots[message.domain] = message.data;
    }};
  });
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => snapshot(page, 'sidebar')).toMatchObject({account: '123'});
  return cloud;
}

function snapshot(page, domain) {
  return page.evaluate(name => window.snapshots[name], domain);
}

function perform(page, domain, action, data) {
  return page.evaluate(({domain, action, data}) => {
    const shell = window.consoleMobileShellV2;
    return shell.dispatch({version: 2, type: 'command', domain, action, data,
      documentId: shell.documentId, requestId: crypto.randomUUID()});
  }, {domain, action, data});
}

test('removing a covering Web dialog restores Settings and preserves the draft', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = await openChat(page);
  const editor = page.locator('#task');
  await editor.fill('Draft underneath Settings');
  const {account, scope} = await snapshot(page, 'sidebar');
  expect(await perform(page, 'sidebar', 'settings', {account, scope})).toBe(true);
  await expect.poll(() => snapshot(page, 'settingsNavigation')).toMatchObject({page: 'overview'});
  const original = await snapshot(page, 'settingsNavigation');
  await page.keyboard.press('Enter');
  await page.evaluate(() => {
    const dialog = document.createElement('dialog');
    dialog.id = 'covering-dialog';
    document.body.append(dialog);
    dialog.showModal();
  });
  await expect.poll(() => snapshot(page, 'presentation')).toMatchObject({kind: 'web'});
  expect(await perform(page, 'settingsNavigation', 'close', {token: original.token})).toBe(false);
  await page.locator('#covering-dialog').evaluate(dialog => dialog.remove());
  await expect.poll(() => snapshot(page, 'settingsNavigation')).toMatchObject({
    page: 'overview', token: expect.not.stringMatching(original.token),
  });
  const restored = await snapshot(page, 'settingsNavigation');
  expect(restored.presentationId).not.toBe(original.presentationId);
  expect(await perform(page, 'settingsNavigation', 'close', {token: original.token})).toBe(false);
  expect(await perform(page, 'settingsNavigation', 'close', {token: restored.token})).toBe(true);
  await expect.poll(() => snapshot(page, 'presentation')).toMatchObject({kind: 'none'});
  await expect(editor).toHaveValue('Draft underneath Settings');
  expect(cloud.postCount).toBe(0);
});

test('only the exposed transcript can jump to the latest message', {tag: '@webkit-layout'}, async ({page}) => {
  await openChat(page);
  const transcript = page.locator('#transcript');
  await expect(transcript.getByText('Transcript line 79', {exact: false}).first()).toBeAttached();
  await transcript.evaluate(el => { el.scrollTop = 0; });
  await expect.poll(() => snapshot(page, 'transcript')).toMatchObject({label: 'Jump to latest'});
  const jump = await snapshot(page, 'transcript');
  const header = await snapshot(page, 'chatHeader');
  expect(await perform(page, 'chatHeader', 'export', {token: header.token})).toBe(true);
  const dialog = page.getByRole('dialog', {name: 'Export conversation', exact: true});
  await expect(dialog).toBeVisible();
  expect(await perform(page, 'transcript', 'jumpToLatest', {token: jump.token})).toBe(false);
  await dialog.getByRole('button', {name: /close/i}).first().click();
  await expect.poll(() => snapshot(page, 'transcript')).toMatchObject({token: expect.not.stringMatching(jump.token)});
  const restored = await snapshot(page, 'transcript');
  expect(await perform(page, 'transcript', 'jumpToLatest', {token: jump.token})).toBe(false);
  expect(await perform(page, 'transcript', 'jumpToLatest', {token: restored.token})).toBe(true);
  await expect.poll(() => transcript.evaluate(el => el.scrollHeight - el.clientHeight - el.scrollTop)).toBeLessThanOrEqual(4);
});
