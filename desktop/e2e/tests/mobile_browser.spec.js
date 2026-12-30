import { test, expect } from './support/test.js';
import { drawerDomains, installShell, openCloudChat, snapshot } from './support/mobile_shell.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { CloudHarness, authOrigin, sessionA, sessionB } from './support/cloud_harness.js';

// Exercise the browser packager's normal HTML, CSS and frontend bundle.
// Only the remote account and host responses contain fixture data.
test.use({ viewport: { width: 393, height: 851 }, isMobile: true, hasTouch: true });

function seedLongChat(cloud, session) {
  const lines = Array.from({ length: 50 }, (_, i) => `Reading line ${i + 1}`);
  const content = [`**Start of ${session}**`, ...lines, `**End of ${session}**`].join('  \n');
  cloud.histories.set(session, {
    generating: false,
    messages: [
      { id: 1, task_id: 'long-reply', kind: 'assistant_message', data: { content }, created_at: 1000 },
    ],
  });
}

async function openChat(page, cloud = new CloudHarness(page), capabilities = []) {
  const lines = Array.from({ length: 80 }, (_, i) => 'Transcript line ' + i);
  const content = [...lines, '**End of transcript**'].join('  \n');
  cloud.histories.set(sessionA, {
    generating: false,
    messages: [
      { kind: 'assistant_message', task_id: 'long', data: { content }, created_at: 1 },
    ],
  });
  await cloud.install();
  await installShell(page, [...drawerDomains,
    'settingsNavigation', 'skills', 'chatHeader', 'transcript', ...capabilities]);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => snapshot(page, 'sidebar')).toMatchObject({ account: '123' });
  return cloud;
}

test('the browser jumps using the web control', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  seedLongChat(cloud, sessionA);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const transcript = page.locator('#transcript');
  await expect(transcript.getByText(`End of ${sessionA}`, { exact: true })).toBeInViewport();
  await transcript.evaluate(el => { el.scrollTop = 0; });
  await page.locator('button.jump-latest').click();
  await expect(transcript.getByText(`End of ${sessionA}`, { exact: true })).toBeInViewport();
});

test('Back closes the topmost layer first and reports when none is open', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.gitBranch = { branch: 'phone/back', diffstat: { added: 1, removed: 0, files: 1, partial: false } };
  await app.install();
  await app.goto();
  await expect(page.locator('#transcript')).toHaveAttribute('data-transcript-session', /.+/);
  // The Android shell's Back: true exactly when a layer took it.
  const back = () => page.evaluate(() => !document.dispatchEvent(new Event('openseek-back', { cancelable: true })));
  expect(await back()).toBe(false);
  await page.locator('.sidebar-toggle').click();
  const workspace = page.locator('.workspace-row').first();
  await expect(workspace).toBeInViewport();
  await workspace.click({ button: 'right' });
  const menu = page.getByRole('menu');
  await expect(menu).toBeVisible();
  // The menu opened over the drawer, so it closes first.
  expect(await back()).toBe(true);
  await expect(menu).toBeHidden();
  await expect(workspace).toBeInViewport();
  expect(await back()).toBe(true);
  await expect(workspace).not.toBeInViewport();
  expect(await back()).toBe(false);
  // Escape reaches the same layers from a keyboard, including the Git menu,
  // which has no Escape handling of its own.
  await page.locator('.sidebar-toggle').click();
  await app.openSession();
  await expect(workspace).not.toBeInViewport();
  await page.locator('.composer-git-button').click();
  await expect(page.locator('.composer-git-menu')).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(page.locator('.composer-git-menu')).toHaveCount(0);
});

test('a phone sends a Cloud message without a device and retains its follow-up draft across resize', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = new CloudHarness(page);
  // Cloud must work with none of the account's devices reachable.
  cloud.device.connectionAvailable = false;
  await cloud.install();
  await page.goto(`${authOrigin}/cloud`);
  await expect(page.locator('#task')).toBeEnabled();
  await page.locator('#task').fill('A mobile browser Cloud message');
  await page.locator('#send').click();
  await expect(page.locator('#transcript').getByText('您好 🌙 — calculation complete.', { exact: true })).toHaveCount(1);
  await expect(page.locator('#task')).toHaveValue('');
  await page.locator('#task').fill('An unsent follow-up\nwith a second line\nand a third line');
  await page.setViewportSize({ width: 393, height: 480 });
  await expect(page.locator('#task')).toHaveValue('An unsent follow-up\nwith a second line\nand a third line');
  await expect(page.locator('#send')).toBeEnabled();
  expect(cloud.postCount).toBe(1);
  expect(cloud.device.socket).toBeNull();
});

test('the shared Cloud command switches between same-title chats by ID', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = new CloudHarness(page, { cached: false });
  cloud.accountSignedIn = true;
  cloud.userId = 'account-a';
  cloud.titles = new Map([[sessionA, 'Review'], [sessionB, 'Review']]);
  await cloud.install();
  await installShell(page, drawerDomains);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const chats = async () => (await snapshot(page, 'cloudHistory'))?.chats ?? [];
  const target = { account: cloud.userId, session: sessionB };
  await expect.poll(chats).toEqual(expect.arrayContaining([
    expect.objectContaining({ id: expect.objectContaining({ session: sessionA }), title: 'Review', current: true }),
    expect.objectContaining({ id: expect.objectContaining(target), title: 'Review', current: false }),
  ]));
  expect(await openCloudChat(page, target)).toBe(true);
  await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionB);
  await expect.poll(async () => (await chats()).filter(row => row.current).map(row => row.id))
    .toMatchObject([target]);
});

test('a chat stays readable and accepts a reply after rotating with a native drawer', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = new CloudHarness(page);
  const message = 'The first draft is ready for review.';
  cloud.histories.set(sessionA, {
    generating: false,
    messages: [
      { kind: 'assistant_message', task_id: 'draft', data: { content: message }, created_at: 1 },
    ],
  });
  await cloud.install();
  await installShell(page, drawerDomains);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => snapshot(page, 'sidebar')).toMatchObject({ account: '123' });
  await page.setViewportSize({ width: 932, height: 430 });
  const transcript = page.locator('#transcript');
  await expect(transcript.getByText(message, { exact: true })).toBeInViewport();
  await page.locator('#task').click();
  const reply = 'I will review the draft.';
  await page.keyboard.insertText(reply);
  await page.locator('#send').click();
  await expect(transcript.getByText(reply, { exact: true })).toBeInViewport();
  await expect.poll(() => cloud.postCount).toBe(1);
});

test('a phone can answer a question and tap the editor with a hosted header', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = new CloudHarness(page);
  const control = cloud.controlState(sessionA);
  const question = {
    id: 'plan',
    session: sessionA,
    questions: [{ id: 'scope', title: 'Which scope?', options: ['Just this chat'] }],
  };
  cloud.controlSnapshots.set(sessionA, {
    ...control,
    data: {
      ...control.data,
      status: 'running',
      active_task_id: 'asking',
      questions: { generation: 1, requests: [question] },
    },
  });
  await openChat(page, cloud);
  const choice = page.getByRole('button', { name: 'Just this chat', exact: true });
  const editor = page.locator('#task');
  await choice.tap();
  await page.locator('.user-question-actions').getByRole('button').tap();
  await expect(choice).toBeHidden();
  const answers = cloud.requests.filter(r => r.path.endsWith('/questions/answer'));
  expect(answers.map(r => JSON.parse(r.body).answers)).toEqual([{ scope: 'Just this chat' }]);
  await editor.tap();
  await expect(editor).toBeFocused();
});

test('native push binds the device to the signed-in session and opens the notified conversation', async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  await installShell(page, [...drawerDomains, 'nativePush', 'settingsNavigation', 'settingsGeneral']);
  const calls = [];
  await page.route(authOrigin + '/v2/push/**', async route => {
    const request = route.request();
    calls.push({ path: new URL(request.url()).pathname, method: request.method(),
      authorization: (await request.allHeaders()).authorization, body: request.postDataJSON() });
    await route.fulfill({ status: request.method() === 'POST' ? 202 : 204 });
  });
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => snapshot(page, 'nativePush')).toMatchObject({ account: cloud.userId });
  const owner = await snapshot(page, 'nativePush');
  const send = (domain, action, data) => page.evaluate(({ domain, action, data }) => {
    const shell = window.consoleMobileShellV2;
    return shell.dispatch({ version: 2, type: 'command', documentId: shell.documentId,
      requestId: crypto.randomUUID(), domain, action, data });
  }, { domain, action, data });
  const device = { environment: 'sandbox', device_token: '01ab' };
  expect(await send('nativePush', 'device', { ...owner, status: 'ready', environment: device.environment,
    deviceToken: device.device_token })).toBe(true);
  await expect.poll(() => calls[0]).toEqual({ method: 'PUT', path: '/v2/push/apns/device',
    authorization: 'Bearer ' + cloud.account().token, body: { ...device, locale: 'en' } });
  const general = async () => {
    await expect.poll(() => snapshot(page, 'sidebar')).toMatchObject({ account: owner.account });
    expect(await send('sidebar', 'settings', owner)).toBe(true);
    await expect.poll(() => snapshot(page, 'settingsNavigation')).toMatchObject({ page: 'overview' });
    expect(await send('settingsNavigation', 'general', { token: (await snapshot(page, 'settingsNavigation')).token })).toBe(true);
  };
  const enabled = async id => (await snapshot(page, 'settingsGeneral'))?.items.some(item => item.id === id && item.enabled);
  await general();
  await expect.poll(() => enabled('test')).toBe(true);
  expect(await send('settingsGeneral', 'test', { token: (await snapshot(page, 'settingsGeneral')).token })).toBe(true);
  await expect.poll(() => calls[1]).toMatchObject({ method: 'POST', path: '/v2/push/apns/test', body: device });
  const path = '/cloud/session/' + sessionB;
  expect(await send('nativePush', 'open', { ...owner, path })).toBe(true);
  await expect(page).toHaveURL(authOrigin + path);
  await expect.poll(() => snapshot(page, 'presentation')).toMatchObject({ kind: 'none' });
  await general();
  await expect.poll(() => enabled('push')).toBe(true);
  expect(await send('settingsGeneral', 'push', { token: (await snapshot(page, 'settingsGeneral')).token })).toBe(true);
  await expect.poll(() => calls[2]).toMatchObject({ method: 'DELETE', path: '/v2/push/apns/device', body: device });
  await expect.poll(() => enabled('test')).toBe(false);
});

test('native Cloud schedules omit the device workspace picker', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  await installShell(page, [...drawerDomains, 'schedules']);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => snapshot(page, 'sidebar')).toMatchObject({ account: '123' });
  const dispatch = (domain, action) => page.evaluate(({ domain, action }) => {
    const shell = window.consoleMobileShellV2;
    const state = window.snapshots[domain];
    if (!state) return false;
    const data = domain === 'sidebar' ? { account: state.account, scope: state.scope } : { token: state.token };
    return shell.dispatch({
      version: 2, type: 'command', documentId: shell.documentId, requestId: crypto.randomUUID(),
      domain, action, data,
    });
  }, { domain, action });
  expect(await dispatch('sidebar', 'scheduled')).toBe(true);
  await expect.poll(() => dispatch('schedules', 'new')).toBe(true);
  const fields = async () => (await snapshot(page, 'schedules')).items.map(row => row.id);
  await expect.poll(fields).toContain('task');
  expect(await fields()).not.toContain('workspace');
});
