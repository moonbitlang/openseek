import { test, expect } from './support/test.js';
import { CloudHarness, authOrigin, sessionA, sessionB } from './support/cloud_harness.js';
import { drawerDomains, expectShellSnapshot, installShell, perform, performSample, shellFixtures, snapshot } from './support/mobile_shell.js';

test.use({viewport: {width: 393, height: 851}, isMobile: true, hasTouch: true});

test('the shared Cloud command switches between same-title chats by ID', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page, {cached: false});
  cloud.accountSignedIn = true;
  cloud.userId = 'account-a';
  cloud.titles = new Map([[sessionA, 'Review'], [sessionB, 'Review']]);
  await cloud.install();
  await installShell(page, [...drawerDomains, 'appearance']);
  await page.addInitScript(() => localStorage.setItem('openseek.theme', 'dark'));
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expectShellSnapshot(page, shellFixtures.appearance);
  const account = await expectShellSnapshot(page, shellFixtures.account);
  const conversation = await expectShellSnapshot(page, shellFixtures.conversation);
  expect(conversation.accountScope).toBe(account.scope);
  const history = () => snapshot(page, 'cloudHistory');
  await expect.poll(history).toEqual(shellFixtures.history.data);
  await expect.poll(() => snapshot(page, 'sidebar')).toMatchObject({account: account.id, scope: account.scope});
  expect(await performSample(page, shellFixtures.open)).toBe(true);
  await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionB);
  await expect.poll(async () => (await history()).chats.filter(row => row.current).map(row => row.id))
    .toEqual([shellFixtures.open.data]);
});

test('the native drawer opens a Web form and system Back dismisses it once', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  await installShell(page, drawerDomains);
  await page.addInitScript(() => Object.defineProperty(HTMLDialogElement.prototype, 'requestClose', {value: undefined}));
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(async () => (await snapshot(page, 'sidebar'))?.actions.map(row => row.id)).toContain('importCloud');
  const {account, scope} = await snapshot(page, 'sidebar');
  expect(await perform(page, 'sidebar', 'importCloud', {account, scope: 'retired-account'})).toBe(false);
  expect(await perform(page, 'sidebar', 'importCloud', {account, scope})).toBe(true);
  const dialog = page.getByRole('dialog', {name: 'Import conversation', exact: true});
  await expect(dialog).toBeVisible();
  expect(await perform(page, 'cloudHistory', 'open', {account, session: sessionB})).toBe(false);
  await page.evaluate(() => document.activeElement.blur());
  expect(await page.evaluate(() => !document.dispatchEvent(new Event('openseek-back', {cancelable: true})))).toBe(true);
  await expect(dialog).toBeHidden();
  await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionA);
});

test('a chat stays readable and accepts a reply after rotating with a native drawer', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page);
  const message = 'The first draft is ready for review.';
  cloud.histories.set(sessionA, {generating: false, messages: [
    {kind: 'assistant_message', task_id: 'draft', data: {content: message}, created_at: 1},
  ]});
  await cloud.install();
  await installShell(page, drawerDomains);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => snapshot(page, 'sidebar')).toMatchObject({account: '123'});
  await page.setViewportSize({width: 932, height: 430});
  const transcript = page.locator('#transcript');
  await expect(transcript.getByText(message, {exact: true})).toBeInViewport();
  await page.locator('#task').click();
  const reply = 'I will review the draft.';
  await page.keyboard.insertText(reply);
  await page.getByRole('button', {name: 'Send', exact: true}).click();
  await expect(transcript.getByText(reply, {exact: true})).toBeInViewport();
  await expect.poll(() => cloud.postCount).toBe(1);
});

test('the drawer retries Cloud history once and retires a signed-out account', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page);
  cloud.listOffline = true;
  await cloud.install();
  await installShell(page, drawerDomains.filter(domain => domain !== 'page'));
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  const catalog = () => snapshot(page, 'sidebar');
  const act = ({account, scope}, action) => perform(page, 'sidebar', action, {account, scope});
  const canRetry = async () => (await catalog())?.actions.some(item => item.id === 'retry');
  await expect.poll(canRetry).toBe(true);
  const first = await catalog();
  cloud.listOffline = false;
  const pending = Promise.withResolvers();
  cloud.pauseList = pending.promise;
  try {
    expect(await act(first, 'retry')).toBe(true);
    await expect.poll(canRetry).toBe(false);
    expect(await act(first, 'retry')).toBe(false);
  } finally { pending.resolve(); }
  await expect.poll(catalog).toMatchObject({notice: null});
  expect(await act(first, 'scheduled')).toBe(true);
  await expect(page.getByRole('heading', {name: 'Scheduled tasks'})).toBeVisible();
  expect(await act(first, 'settings')).toBe(false);
  await page.getByRole('button', {name: 'Dismiss', exact: true}).click();
  await expect.poll(() => snapshot(page, 'presentation')).toMatchObject({kind: 'none'});
  expect(await act(first, 'settings')).toBe(true);
  const account = page.getByRole('region', {name: 'MoonBit 365 account', exact: true});
  await account.getByRole('button', {name: 'Sign out', exact: true}).click();
  await expect.poll(catalog).toBeNull();
  await expect.poll(() => snapshot(page, 'account')).toEqual(shellFixtures.signedOut.data);
  await expect.poll(() => snapshot(page, 'cloudHistory')).toEqual(shellFixtures.emptyHistory.data);
  expect(await performSample(page, shellFixtures.open, {account: first.account})).toBe(false);
  expect(await act(first, 'settings')).toBe(false);
  cloud.userId = '789';
  await account.getByRole('button', {name: 'Sign in', exact: true}).click();
  await page.waitForFunction(id => window.snapshots?.sidebar?.account === id, cloud.userId);
  expect(await act(first, 'newCloud')).toBe(false);
  expect(await act(await catalog(), 'newCloud')).toBe(true);
});

test('showMore makes the next workspace chat openable only in the current scope', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page);
  cloud.device.liveSessions = Array.from({length: 6}, (_, index) => ({
    id: 's' + (index + 1), title: 'Notes', updated_at_ms: 6 - index,
  }));
  await cloud.install();
  await installShell(page, drawerDomains);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const catalog = () => snapshot(page, 'workspaces');
  const sample = shellFixtures.workspaces.data;
  await expect.poll(async () => (await catalog())?.projects[0]?.chats).toMatchObject(sample.projects[0].chats);
  const {scope, projects: [project], devices, actions} = await catalog();
  expect(project.actions).toEqual(expect.arrayContaining(sample.projects[0].actions));
  expect(actions).toEqual(expect.arrayContaining(sample.actions));
  expect(devices.some(device => device.online && device.id === project.id.channel)).toBe(true);
  const owner = {...project.id, scope};
  const open = () => performSample(page, shellFixtures.openWorkspace, {...owner, session: 's6'});
  expect(await open()).toBe(false);
  expect(await performSample(page, shellFixtures.moreWorkspace, {...owner, scope: 'expired'})).toBe(false);
  expect(await performSample(page, shellFixtures.moreWorkspace, owner)).toBe(true);
  await expect.poll(async () => (await catalog()).projects[0].chats.at(-1)).toMatchObject({
    session: 's6', actions: [shellFixtures.openWorkspace.action],
  });
  expect((await catalog()).projects[0].actions).not.toContain(shellFixtures.moreWorkspace.action);
  expect(await performSample(page, shellFixtures.moreWorkspace, owner)).toBe(false);
  expect(await open()).toBe(true);
  await expect(page).toHaveURL(authOrigin + '/device/device-a/chat/session/s6');
});

test('the native drawer opens the last unpinned workspace chat when a pin precedes it', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page);
  cloud.device.liveSessions = Array.from({length: 6}, (_, index) => ({
    id: 'session-' + (index + 1), title: 'Workspace chat', updated_at_ms: 6 - index,
  }));
  await cloud.install();
  await installShell(page, drawerDomains);
  await page.addInitScript(() => localStorage.setItem('openseek.pinned_conversations', JSON.stringify([
    'conversation:openseek.live:remote.device-a:session-1:/workspace',
  ])));
  await page.goto(authOrigin + '/cloud/session/' + sessionA);

  const catalog = () => snapshot(page, 'workspaces');
  await expect.poll(async () => (await catalog())?.projects[0]?.chats.length).toBe(6);
  const {scope, projects: [project]} = await catalog();
  const last = project.chats.at(-1);
  expect(last.session).toBe('session-6');
  expect(last.actions).toContain('openConversation');
  expect(project.actions).not.toContain('showMore');
  expect(await perform(page, 'workspaces', 'openConversation', {...project.id, scope, session: last.session})).toBe(true);
  await expect(page).toHaveURL(authOrigin + '/device/device-a/chat/session/session-6');
});

for (const missing of [null, 'workspaces', 'presentation']) {
  const scenario = missing ? 'without ' + missing : 'with a detached host';
  test(`the Web drawer can open conversations ${scenario}`, {tag: '@webkit-layout'}, async ({page}) => {
    const cloud = new CloudHarness(page);
    await cloud.install();
    if (missing) {
      await installShell(page, drawerDomains.filter(domain => domain !== missing));
    } else {
      await page.addInitScript(capabilities => {
        window.seekMoonMobileShellHost = {version: 2, capabilities};
        window.openseekAndroidMobileShellV2 = {postMessage() { throw new Error('detached host'); }};
      }, drawerDomains);
    }
    await page.goto(authOrigin + '/cloud/session/' + sessionA);
    if (missing) {
      const selected = await page.evaluate(() => window.shellHello.capabilities);
      expect(selected).not.toContain('sidebar');
      expect(selected).not.toContain('workspaces');
    }
    await page.locator('.sidebar-toggle').click();
    await cloud.row(sessionB).click();
    await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionB);
    await expect(page.locator('#task')).toBeEditable();
  });
}
