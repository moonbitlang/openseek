import { test, expect } from './support/test.js';
import { CloudHarness, authOrigin, sessionA } from './support/cloud_harness.js';
import { drawerDomains, expectShellSnapshot, installShell, perform, performSample, shellFixtures, snapshot } from './support/mobile_shell.js';

test.use({viewport: {width: 393, height: 851}, isMobile: true, hasTouch: true});

async function openChat(page, cloud = new CloudHarness(page), capabilities = []) {
  const lines = Array.from({length: 80}, (_, i) => 'Transcript line ' + i);
  const content = [...lines, '**End of transcript**'].join('  \n');
  cloud.histories.set(sessionA, {generating: false, messages: [
    {kind: 'assistant_message', task_id: 'long', data: {content}, created_at: 1},
  ]});
  await cloud.install();
  await installShell(page, [...drawerDomains,
    'settingsNavigation', 'skills', 'chatHeader', 'transcript', ...capabilities]);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => snapshot(page, 'sidebar')).toMatchObject({account: '123'});
  return cloud;
}

test('Page alone owns sign-in from the first render on Cloud and device links', {tag: '@webkit-layout'}, async ({page}) => {
  await new CloudHarness(page, {cached: false}).install();
  await installShell(page, ['page']);
  await page.addInitScript(() => {
    // Observe even a sign-in control that is mounted and removed within one frame.
    const login = '[data-console-action="sign-in"], a[href^="/v2/auth/login"]';
    window.webLoginMounted = false;
    new MutationObserver(records => {
      for (const {addedNodes} of records) {
        for (const node of addedNodes) {
          if (node instanceof Element && (node.matches(login) || node.querySelector(login))) {
            window.webLoginMounted = true;
          }
        }
      }
    }).observe(document, {childList: true, subtree: true});
  });
  for (const path of ['/cloud', '/device/device-a/chat']) {
    const checking = Promise.withResolvers();
    await page.route('**/v2/auth/me', async route => {
      await checking.promise;
      await route.fulfill({status: 401, body: ''});
    }, {times: 1});
    const href = authOrigin + path;
    try {
      await page.goto(href);
      await expect.poll(() => snapshot(page, 'page')).toEqual({...shellFixtures.page.data, href});
    } finally { checking.resolve(); }
    await expect.poll(() => snapshot(page, 'page')).toEqual({href, state: 'signIn'});
    expect(await page.evaluate(() => window.webLoginMounted)).toBe(false);
  }
});

test('a partial shell without Page keeps Web sign-in and returns to the requested chat', {tag: '@webkit-layout'}, async ({page}) => {
  await new CloudHarness(page, {cached: false}).install();
  // Without presentation the native editor and tools cannot own the chat.
  await installShell(page, ['account', 'account', 'future', 'sidebar', 'workspaces',
    'composer', 'skills', 'chatHeader', 'transcript', 'settingsNavigation', 'settingsDevices', 'settingsMCP']);
  const href = authOrigin + '/cloud/session/' + sessionA;
  await page.goto(href);
  await page.getByRole('main').getByRole('button', {name: 'Sign in', exact: true}).click();
  await expect(page.locator('#task')).toBeEnabled();
  const {hello, documentId} = await page.evaluate(() => ({
    hello: window.shellHello, documentId: window.consoleMobileShellV2.documentId,
  }));
  expect(hello).toMatchObject({version: 2, documentId, capabilities: ['account'], href});
  await expect(page).toHaveURL(href);
});

const iosDomains = [...new Set(Object.values(shellFixtures).filter(x => x.type === 'state').map(x => x.domain))];
const androidDomains = [...drawerDomains, 'appearance', 'skills', 'chatHeader', 'transcript',
  'settingsNavigation', 'settingsDevices', 'settingsMCP'];

for (const [host, offered] of [['iOS', iosDomains], ['Android', androidDomains]]) {
  test(`${host} negotiates its full V2 profile and only one editor`, {tag: '@webkit-layout'}, async ({page}) => {
    await new CloudHarness(page).install();
    await installShell(page, offered);
    await page.goto(authOrigin + '/cloud/session/' + sessionA);
    await expect.poll(() => snapshot(page, 'page')).toMatchObject({state: 'chat'});
    expect(await page.evaluate(() => window.shellHello.capabilities.slice().sort())).toEqual([...offered].sort());
    if (host === 'iOS') {
      await expect.poll(() => snapshot(page, 'composer')).toMatchObject({disabled: false});
      await expect(page.locator('#task')).not.toBeVisible();
    } else {
      await expect(page.locator('#task')).toBeEditable();
    }
  });
}

test('presentation alone cannot take over settings forms or the transfer dialog', {tag: '@webkit-layout'}, async ({page}) => {
  await new CloudHarness(page).install();
  await installShell(page, [
    'presentation', 'composerControls', 'settingsAppearance', 'settingsDevices', 'settingsMCP', 'settingsGeneral', 'settingsData',
    'settingsEngine', 'skillsContent', 'deviceDialogs', 'recovery', 'hostedSurfaces',
  ]);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect(page.locator('#task')).toBeEditable();
  expect(await page.evaluate(() => window.shellHello.capabilities)).toEqual(['presentation']);
  await expect.poll(() => snapshot(page, 'presentation')).toMatchObject({kind: 'none'});
});

test('a failed chat keeps Web retry without exposing desktop conversation actions', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  await installShell(page, [...drawerDomains, 'chatHeader']);
  const history = '**/v1/sessions/' + sessionA + '/messages*';
  const fail = route => route.abort('failed');
  await page.route(history, fail);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const main = page.getByRole('main');
  const retry = main.getByRole('button', {name: 'Retry', exact: true});
  await expect(retry).toBeVisible();
  await expect.poll(() => snapshot(page, 'page')).toMatchObject({state: 'ready'});
  await expect(main.getByRole('button', {name: 'Export', exact: true})).toHaveCount(0);
  await page.unroute(history, fail);
  await retry.tap();
  await expect.poll(() => snapshot(page, 'page')).toMatchObject({state: 'chat'});
  await expectShellSnapshot(page, shellFixtures.chatHeader);
  await expect(page.locator('#task')).toBeEditable();
});

test('Back closes export and restores the focused Web draft', {tag: '@webkit-layout'}, async ({page}) => {
  await openChat(page);
  const editor = page.locator('#task');
  await editor.fill('Keep this draft');
  const {token} = await expectShellSnapshot(page, shellFixtures.chatHeader);
  expect(await performSample(page, shellFixtures.export, {token})).toBe(true);
  const dialog = page.getByRole('dialog', {name: 'Export conversation', exact: true});
  await expect(dialog.getByRole('button', {name: 'Share', exact: true})).toBeEnabled();
  await expect.poll(() => snapshot(page, 'presentation')).toMatchObject({kind: 'web'});
  expect(await page.evaluate(() => !document.dispatchEvent(new Event('openseek-back', {cancelable: true})))).toBe(true);
  await expect(dialog).toBeHidden();
  await expect(editor).toBeFocused();
  await expect(editor).toHaveValue('Keep this draft');
  await expect.poll(() => snapshot(page, 'presentation')).toMatchObject({kind: 'none'});
});

test('a phone can answer a question and tap the editor with a hosted header', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page);
  const control = cloud.controlState(sessionA);
  const question = {
    id: 'plan', session: sessionA,
    questions: [{id: 'scope', title: 'Which scope?', options: ['Just this chat']}],
  };
  cloud.controlSnapshots.set(sessionA, {
    ...control, data: {...control.data, status: 'running', active_task_id: 'asking',
      questions: {generation: 1, requests: [question]}},
  });
  await openChat(page, cloud);
  const choice = page.getByRole('button', {name: 'Just this chat', exact: true});
  const editor = page.locator('#task');
  await choice.tap();
  await page.locator('.user-question-card').getByRole('button', {name: 'Send', exact: true}).tap();
  await expect(choice).toBeHidden();
  const answers = cloud.requests.filter(r => r.path.endsWith('/questions/answer'));
  expect(answers.map(r => JSON.parse(r.body).answers)).toEqual([{scope: 'Just this chat'}]);
  await editor.tap();
  await expect(editor).toBeFocused();
});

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

test('a failed shell post can recover the result without sending the chat twice', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = await openChat(page, new CloudHarness(page), ['composer']);
  await expect.poll(() => snapshot(page, 'composer')).toMatchObject({covered: false, disabled: false});
  const {token} = await snapshot(page, 'composer');
  expect(await performSample(page, shellFixtures.edit, {token})).toBe(true);
  const editor = await expectShellSnapshot(page, shellFixtures.composer);
  expect(editor.text).toBe(shellFixtures.send.data.text);
  expect(editor.token).toBe(token);

  await page.evaluate(() => {
    const host = window.webkit?.messageHandlers?.consoleMobileShellV2 ?? window.openseekAndroidMobileShellV2;
    const post = host.postMessage;
    let failedRequest;
    host.postMessage = raw => {
      const message = typeof raw === 'string' ? JSON.parse(raw) : raw;
      if (message.domain === 'composer' && message.status === 'completed') {
        if (!failedRequest) {
          failedRequest = message.requestId;
          throw new Error('Simulated post failure');
        }
        window.recoveredResult = message.requestId === failedRequest;
      }
      post(raw);
    };
  });
  expect(await performSample(page, shellFixtures.send, {token})).toBe(true);
  await expect.poll(() => page.evaluate(() => window.recoveredResult)).toBe(true);
  await expect(page.locator('#transcript')).toContainText('calculation complete.');
  expect(cloud.postCount).toBe(1);
});

test('only the owning editor can invalidate a partial file selection', {tag: '@webkit-layout'}, async ({page}) => {
  await openChat(page, new CloudHarness(page), ['composer']);
  await expect.poll(() => snapshot(page, 'composer')).toMatchObject({covered: false, attachments: expect.any(Object)});
  const {token} = await snapshot(page, 'composer');
  const batch = 'selection';
  const file = {name: 'note.txt', type: 'text/plain', base64: 'SGk='};
  const pick = data => perform(page, 'composer', 'pickFile', {token, batch, file, last: false, ...data});
  const discard = () => perform(page, 'composer', 'discardFiles', {token, batch});

  expect(await pick()).toBe(true);
  expect(await pick({token: 'retired', file: null, last: true})).toBe(false);
  expect(await discard()).toBe(true);
  expect(await pick()).toBe(true);
  expect(await pick({file: null, last: true})).toBe(false);
  expect(await discard()).toBe(false);
});

test('an editor and transfer acknowledgements expire when their presentation closes', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = await openChat(page, new CloudHarness(page), ['composer', 'hostedSurfaces']);
  await expect.poll(() => snapshot(page, 'composer')).toMatchObject({covered: false, disabled: false});
  const {token} = await snapshot(page, 'composer');
  const text = '保留草稿';
  expect(await perform(page, 'composer', 'edit', {token, text, revision: 1})).toBe(true);
  await expect.poll(() => snapshot(page, 'composer')).toMatchObject({text, revision: 1});
  const {account, scope} = await snapshot(page, 'sidebar');
  expect(await perform(page, 'sidebar', 'importCloud', {account, scope})).toBe(true);
  const form = page.getByRole('dialog', {name: 'Import conversation', exact: true});
  await expect(form).toBeVisible();
  const {transfer} = await expectShellSnapshot(page, shellFixtures.hostedSurfaces);
  expect(await page.evaluate(() => window.shellEvents.hostedSurfaces?.token)).toBe(transfer.token);
  expect(await perform(page, 'hostedSurfaces', 'keyboard', {token: transfer.token, moving: true})).toBe(false);
  const keyboard = {token: transfer.token, moving: true, visible: true};
  expect(await perform(page, 'hostedSurfaces', 'keyboard', keyboard)).toBe(true);
  await expect.poll(() => snapshot(page, 'hostedSurfaces')).toMatchObject({transfer: null});
  expect(await performSample(page, shellFixtures.keyboard, {token: transfer.token})).toBe(true);
  await expect.poll(() => snapshot(page, 'hostedSurfaces')).toMatchObject({transfer: {token: transfer.token}});
  await form.getByRole('button', {name: 'Close', exact: true}).first().tap();
  await expect(form).toBeHidden();
  await expect.poll(() => snapshot(page, 'composer')).toMatchObject({covered: false, text});
  expect(await perform(page, 'composer', 'send', {token, text, revision: 1, intent: 'send'})).toBe(false);
  expect(cloud.postCount).toBe(0);
  expect(await perform(page, 'sidebar', 'importCloud', {account, scope})).toBe(true);
  await expect(form).toBeVisible();
  await expect.poll(() => snapshot(page, 'hostedSurfaces')).toMatchObject({transfer: {token: expect.not.stringMatching(transfer.token)}});
  expect(await perform(page, 'hostedSurfaces', 'prepared', {token: transfer.token, available: false})).toBe(false);
  await expect(form.getByRole('button', {name: 'Import JSON file', exact: true})).toBeEnabled();
});

for (const [surface, action, dismiss] of [
  ['export dialog', 'export', page => page.getByRole('dialog', {name: 'Export conversation', exact: true})
    .getByRole('button', {name: /close/i}).first()],
  ['full-screen file panel', 'panel', page => page.getByRole('button', {name: 'Hide panel', exact: true})],
]) {
  test(`closing the ${surface} restores the transcript jump with a fresh token`, {tag: '@webkit-layout'}, async ({page}) => {
    await openChat(page, new CloudHarness(page), ['hostedSurfaces']);
    const transcript = page.locator('#transcript');
    const gap = () => transcript.evaluate(el => el.scrollHeight - el.clientHeight - el.scrollTop);
    await expect(transcript.getByText('End of transcript', {exact: true})).toBeInViewport();
    await expect.poll(gap).toBeLessThanOrEqual(4);
    await transcript.evaluate(el => { el.scrollTop = 0; });
    await expect.poll(() => snapshot(page, 'transcript')).toMatchObject({label: 'Jump to latest'});
    const jump = await expectShellSnapshot(page, shellFixtures.jump);
    const header = await expectShellSnapshot(page, shellFixtures.chatHeader);
    expect(await perform(page, 'chatHeader', action, {token: header.token})).toBe(true);
    const close = dismiss(page);
    await expect(close).toBeVisible();
    const region = action === 'panel' ? 'file' : 'transfer';
    await expect.poll(async () => (await snapshot(page, 'hostedSurfaces'))?.[region]).toBeTruthy();
    await expect.poll(() => snapshot(page, 'transcript')).toBeNull();
    expect(await perform(page, 'transcript', 'jumpToLatest', {token: jump.token})).toBe(false);
    await close.tap();
    await expect.poll(async () => (await snapshot(page, 'hostedSurfaces'))?.[region]).toBeNull();
    await expect.poll(() => snapshot(page, 'transcript')).toMatchObject({label: 'Jump to latest'});
    const restored = await snapshot(page, 'transcript');
    expect(restored.token).not.toBe(jump.token);
    expect(await perform(page, 'transcript', 'jumpToLatest', {token: jump.token})).toBe(false);
    expect(await performSample(page, shellFixtures.jumpToLatest, {token: restored.token})).toBe(true);
    await expect.poll(gap).toBeLessThanOrEqual(4);
  });
}
