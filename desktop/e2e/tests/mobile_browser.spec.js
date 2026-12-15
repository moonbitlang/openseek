import { devices } from '@playwright/test';
import { test, expect } from './support/test.js';
import {
  drawerDomains, expectShellSnapshot, installShell, perform as command,
  performSample, shellFixtures, snapshot as shellState,
} from './support/mobile_shell.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { CloudHarness, authOrigin, importedSession, sessionA, sessionB, sessionC, settledResponse } from './support/cloud_harness.js';

// Exercise the browser packager's normal HTML, CSS and frontend bundle.
// Only the remote account and host responses contain fixture data.
async function installConsole(page) {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  return app;
}

test.use({ viewport: { width: 393, height: 851 }, isMobile: true, hasTouch: true });

async function installIPhoneConsole(page, { settingsNavigation = true, cached = true, transfers = false, composerControls = false, panels = false } = {}) {
  const cloud = new CloudHarness(page, { cached });
  await cloud.install();
  const capabilities = [...drawerDomains, 'appearance', 'composer', 'transcript', 'chatHeader', 'skills'];
  if (panels) capabilities.push('questions', 'notifications', 'contextMenu');
  if (composerControls) capabilities.push('composerControls');
  if (transfers) capabilities.push('transfers');
  if (settingsNavigation) capabilities.push('settingsNavigation', 'settingsAppearance', 'settingsDevices', 'settingsMCP');
  await installShell(page, capabilities, {ios: true});
  await page.addInitScript(() => {
    Object.defineProperty(navigator, 'userAgent', { value: navigator.userAgent + ' SeekMoonIOS/0.1.0' });
  });
  return cloud;
}

const editCommand = (page, token, action, data) =>
  page.evaluate(args => window.finishShellCommand('composer', ...args), [action, {token, ...data}]);

const openChat = (page, session) => command(page, 'cloudHistory', 'open', {account: '123', session});

async function workspaceCommand(page, action, project, session) {
  const {account, scope} = await shellState(page, 'workspaces');
  return page.evaluate(args => window.finishShellCommand('workspaces', ...args),
    [action, {account, scope, ...project, session}]);
}

test('iPhone keeps account checks covered, shows retry on failure and welcomes a signed-out user', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page, {cached: false});
  const checking = Promise.withResolvers();
  let status = 503;
  await page.route('**/v2/auth/me', async route => {
    await checking.promise;
    await route.fulfill({status, json: {error: 'Account check failed'}});
  });
  const href = authOrigin + '/cloud';
  const snapshot = () => shellState(page, 'page');
  try {
    await page.goto(href);
    await expect.poll(snapshot).toEqual({href, state: 'loading', inline: false});
  } finally { checking.resolve(); }
  const retry = page.getByRole('button', {name: 'Try again'});
  await expect(retry).toBeVisible();
  await expect.poll(snapshot).toEqual({href, state: 'ready'});
  status = 401;
  await retry.click();
  await expect.poll(snapshot).toEqual({href, state: 'signIn'});
});

test('iPhone switches chats inline and receives the reason for a missing destination', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  const href = id => authOrigin + '/cloud/session/' + id;
  const snapshot = () => shellState(page, 'page');
  await page.goto(href(sessionA));
  await expect.poll(snapshot).toEqual({href: href(sessionA), state: 'chat'});
  const pending = Promise.withResolvers();
  cloud.pauseHistory = pending.promise;
  try {
    expect(await openChat(page, sessionB)).toBe(true);
    await expect.poll(snapshot).toEqual({href: href(sessionB), state: 'loading', inline: true});
    await expect(page.getByRole('main').locator('[aria-busy="true"]')).toBeVisible();
  } finally { pending.resolve(); }
  await expect.poll(snapshot).toEqual({href: href(sessionB), state: 'chat'});
  const missing = authOrigin + '/device/device-a/chat/session/does-not-exist';
  await page.goto(missing);
  const reason = 'This destination no longer exists or is no longer attached.';
  await expect.poll(snapshot).toEqual({href: missing, state: 'unavailable', reason});
});

test('opening another chat before the first paint keeps the cold-start cover', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page);
  const pending = Promise.withResolvers();
  await page.route('**/v1/sessions/' + sessionB + '/messages*', async route => {
    await pending.promise;
    await route.fallback();
  });
  await page.addInitScript(id => {
    const switchChat = new MutationObserver(() => {
      if (document.getElementById('transcript') && window.shellCommand('cloudHistory', 'open', {account: '123', session: id})) switchChat.disconnect();
    });
    switchChat.observe(document, {subtree: true, childList: true});
  }, sessionB);
  try {
    await page.goto(authOrigin + '/cloud/session/' + sessionA);
    const href = authOrigin + '/cloud/session/' + sessionB;
    await expect.poll(() => shellState(page, 'page')).toEqual({href, state: 'loading', inline: false});
  } finally { pending.resolve(); }
});

test('Page alone distinguishes a cold load from switching a painted chat', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  await installShell(page, ['page']);
  const href = id => authOrigin + '/cloud/session/' + id;
  const snapshot = () => shellState(page, 'page');
  const cold = Promise.withResolvers();
  cloud.pauseHistory = cold.promise;
  try {
    await page.goto(href(sessionA));
    await expect.poll(snapshot).toEqual({href: href(sessionA), state: 'loading', inline: false});
  } finally { cold.resolve(); }
  await expect.poll(snapshot).toEqual({href: href(sessionA), state: 'chat'});

  const warm = Promise.withResolvers();
  cloud.pauseHistory = warm.promise;
  try {
    await page.getByRole('button', {name: 'Show sidebar', exact: true}).click();
    await page.getByRole('button', {name: 'Cloud fixture B', exact: true}).click();
    await expect.poll(snapshot).toEqual({href: href(sessionB), state: 'loading', inline: true});
  } finally { warm.resolve(); }
  await expect.poll(snapshot).toEqual({href: href(sessionB), state: 'chat'});
});

test('a frontend crash reveals recovery while the phone is waiting for the account', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page, {cached: false});
  const pending = Promise.withResolvers();
  await page.route('**/v2/auth/me', async route => {
    await pending.promise;
    await route.fulfill({status: 401});
  });
  const href = authOrigin + '/cloud';
  const snapshot = () => shellState(page, 'page');
  try {
    await page.goto(href);
    await expect.poll(snapshot).toEqual({href, state: 'loading', inline: false});
    await page.evaluate(() => window.dispatchEvent(new ErrorEvent('error', {error: new Error('Fixture render failure')})));
    await expect(page.getByRole('button', {name: 'Reload'})).toBeVisible();
    await expect.poll(snapshot).toEqual({href, state: 'crashed'});
    const checked = settledResponse(page, response => new URL(response.url()).pathname === '/v2/auth/me');
    pending.resolve();
    await checked;
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    expect(await snapshot()).toEqual({href, state: 'crashed'});
  } finally { pending.resolve(); }
});

test('recovery revokes the mounted composer and history commands until Reload', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  const href = authOrigin + '/cloud/session/' + sessionA;
  await page.goto(href);
  const editor = () => shellState(page, 'composer');
  await expect.poll(editor).toMatchObject({disabled: false});
  const {token} = await editor();
  const text = 'Draft before recovery';
  await editCommand(page, token, 'edit', {revision: 1, text});
  await expect.poll(editor).toMatchObject({text, revision: 1});
  const result = await page.evaluate(async ([token, text, other]) => {
    const pending = window.finishShellCommand('composer', 'send', {token, revision: 2, text: text + ' pending edit', intent: 'send'});
    window.dispatchEvent(new ErrorEvent('error', {error: new Error('Fixture render failure')}));
    return {
      pending: await pending,
      sent: window.shellCommand('composer', 'send', {token, revision: 1, text, intent: 'send'}),
      switched: window.shellCommand('cloudHistory', 'open', {account: '123', session: other}),
    };
  }, [token, text, sessionB]);
  expect(result).toEqual({pending: false, sent: false, switched: false});
  const reload = page.getByRole('button', {name: 'Reload'});
  await expect(reload).toBeVisible();
  await expect.poll(() => shellState(page, 'page')).toEqual({href, state: 'crashed'});
  await expect.poll(editor).toBeNull();
  expect(cloud.postCount).toBe(0);
  await reload.click();
  await expect.poll(() => shellState(page, 'page')).toEqual({href, state: 'chat'});
  await expect.poll(editor).toMatchObject({disabled: false});
  const fresh = (await editor()).token;
  expect(fresh).not.toBe(token);
  const next = {revision: 1, text: 'After Reload'};
  expect(await editCommand(page, fresh, 'edit', next)).toBe(true);
  expect(await editCommand(page, fresh, 'send', {...next, intent: 'send'})).toBe(true);
  await expect.poll(() => cloud.postCount).toBe(1);
  expect(cloud.histories.get(sessionA).messages.find(msg => msg.kind === 'user').data.content).toBe('After Reload');
  await expect.poll(() => cloud.completedPromptStreams).toBe(1);
});

const chatHeader = page => shellState(page, 'chatHeader');
const performHeader = (page, token, id) => command(page, 'chatHeader', id, {token});

async function openHeaderPanel(page) {
  await expect.poll(() => chatHeader(page)).toMatchObject({actions: expect.arrayContaining([{id: 'panel', title: 'Show panel'}])});
  expect(await performHeader(page, (await chatHeader(page)).token, 'panel')).toBe(true);
}

async function performSidebar(page, action) {
  const {account, scope} = await shellState(page, 'sidebar');
  return command(page, 'sidebar', action, {account, scope});
}

const settingsNavigation = page => shellState(page, 'settingsNavigation');
const navigateSettings = async (page, action, token) =>
  command(page, 'settingsNavigation', action, {token: token ?? (await settingsNavigation(page))?.token});

test('iPhone offers a way back to Cloud from an offline device', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page);
  await page.route('**/v2/devices', route => route.fulfill({json: {devices: [
    {id: 'device-a', name: 'Test Mac', hostname: 'test.local', online: false},
  ]}}));
  const href = authOrigin + '/device/device-a/chat';
  await page.goto(href);
  await expect(page.getByText('Test Mac is offline')).toBeVisible();
  await expect.poll(() => shellState(page, 'page')).toEqual({href, state: 'ready'});
  await page.getByRole('link', {name: 'Back to cloud chats'}).click();
  await expect(page).toHaveURL(authOrigin + '/cloud');
});

test.describe('Mobile Web editor', () => {
  test.use({
    userAgent: async ({browserName}, use) => {
      await use(devices[browserName === 'webkit' ? 'iPhone 13' : 'Pixel 7'].userAgent);
    },
  });

  test('previews a Cloud send while the session is being created', {tag: '@webkit-layout'}, async ({page}) => {
    const cloud = new CloudHarness(page);
    await cloud.install();
    const creation = Promise.withResolvers();
    cloud.pauseCreate = creation.promise;
    await page.goto(authOrigin + '/cloud');
    const text = 'Sent from the Web editor';
    await page.locator('#task').fill(text);
    const message = page.locator('#transcript').getByText(text, {exact: true});
    try {
      await page.getByRole('button', {name: 'Send', exact: true}).click();
      await expect(message).toBeVisible();
      expect(cloud.postCount).toBe(0);
    } finally { creation.resolve(); }
    await expect.poll(() => cloud.completedPromptStreams).toBe(1);
    expect(cloud.postCount).toBe(1);
    await expect(message).toBeVisible();
  });
});

function seedLongChat(cloud, session) {
  const lines = Array.from({length: 50}, (_, i) => `Reading line ${i + 1}`);
  const content = [`**Start of ${session}**`, ...lines, `**End of ${session}**`].join('  \n');
  cloud.histories.set(session, {generating: false, messages: [
    {id: 1, task_id: 'long-reply', kind: 'assistant_message', data: {content}, created_at: 1000},
  ]});
}

test('iPhone jumps within the current transcript without clicking a web button', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = await installIPhoneConsole(page);
  for (const session of [sessionA, sessionB]) seedLongChat(cloud, session);
  const transcript = page.locator('#transcript');
  const gap = () => transcript.evaluate(el => el.scrollHeight - el.clientHeight - el.scrollTop);
  const snapshot = () => shellState(page, 'transcript');
  async function scrollUp(session) {
    await expect(transcript.getByText(`End of ${session}`, {exact: true})).toBeInViewport();
    await expect(transcript.getByText(`Start of ${session}`, {exact: true})).not.toBeInViewport();
    await expect.poll(gap).toBeLessThanOrEqual(4);
    await transcript.evaluate(el => { el.scrollTop = 0; });
    await expect.poll(snapshot).toMatchObject({label: 'Jump to latest', token: expect.any(String)});
    const action = await snapshot();
    return action.token;
  }
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const first = await scrollUp(sessionA);
  await openChat(page, sessionB);
  const previous = await scrollUp(sessionB);
  // A tap already in the queue for B must preserve A's saved reading position.
  await page.evaluate(([session, token]) => {
    window.shellCommand('cloudHistory', 'open', {account: '123', session});
    window.shellCommand('transcript', 'jumpToLatest', {token});
  }, [sessionA, previous]);
  await expect(transcript.getByText(`Start of ${sessionA}`, {exact: true})).toBeInViewport();
  await expect.poll(snapshot).toMatchObject({label: 'Jump to latest'});
  const current = (await snapshot()).token;
  const result = await page.evaluate(([first, previous, current]) => {
    const jumpToLatest = token => window.shellCommand('transcript', 'jumpToLatest', {token});
    const dialog = document.body.appendChild(document.createElement('dialog'));
    dialog.showModal();
    const covered = jumpToLatest(current);
    dialog.close();
    dialog.remove();
    return [covered, jumpToLatest(first), jumpToLatest(previous), jumpToLatest(current), jumpToLatest(current)];
  }, [first, previous, current]);
  expect(result).toEqual([false, false, false, true, false]);
  await expect.poll(gap).toBeLessThanOrEqual(4);
  await expect.poll(snapshot).toBeNull();
});

test('the browser jumps using the web control', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  seedLongChat(cloud, sessionA);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const transcript = page.locator('#transcript');
  await expect(transcript.getByText(`End of ${sessionA}`, {exact: true})).toBeInViewport();
  await transcript.evaluate(el => { el.scrollTop = 0; });
  await page.getByRole('button', {name: 'Jump to latest'}).click();
  await expect(transcript.getByText(`End of ${sessionA}`, {exact: true})).toBeInViewport();
});

test('iPhone conversation menu rejects actions from a previous chat', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  await page.route('**/v1/sessions/*/review/{changes,history}', route => {
    if (route.request().method() === 'OPTIONS') return route.fallback();
    const operation = new URL(route.request().url()).pathname.split('/').pop();
    const reply = cloud.device.replyFor({method: 'git.' + operation, params: {workspace: '/workspace'}});
    return route.fulfill({headers: {'Access-Control-Allow-Origin': authOrigin}, json: reply});
  });
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => chatHeader(page)).toMatchObject({
    actions: expect.arrayContaining([{id: 'overview', title: 'Show overview'}]),
  });
  const first = await chatHeader(page);
  expect(await performHeader(page, first.token, 'terminal')).toBe(false);
  expect(await performHeader(page, first.token, 'overview')).toBe(true);
  await expect.poll(() => chatHeader(page)).toMatchObject({
    actions: expect.arrayContaining([{id: 'overview', title: 'Hide overview'}]),
  });
  await expect(page.getByRole('complementary', {name: 'Overview'})).toBeVisible();
  expect(await performHeader(page, first.token, 'overview')).toBe(false);
  const previous = await chatHeader(page);
  expect(await page.evaluate(([next, token]) => {
    const opened = window.shellCommand('cloudHistory', 'open', {account: '123', session: next});
    window.shellCommand('chatHeader', 'export', {token});
    return opened;
  }, [sessionB, previous.token])).toBe(true);
  await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionB);
  const dialog = page.getByRole('dialog', {name: 'Export conversation', exact: true});
  await expect(dialog).toBeHidden();
  await expect.poll(() => chatHeader(page)).toMatchObject({
    token: expect.not.stringMatching(previous.token),
    actions: expect.arrayContaining([{id: 'export', title: expect.any(String)}]),
  });
  expect(await performHeader(page, previous.token, 'export')).toBe(false);
  const current = await chatHeader(page);
  expect(await performHeader(page, current.token, 'export')).toBe(true);
  await expect(dialog).toBeVisible();
  await expect.poll(() => chatHeader(page)).toBeNull();
  expect(await performHeader(page, current.token, 'overview')).toBe(false);
  await page.keyboard.press('Escape');
  await expect(dialog).toBeHidden();
  await expect.poll(() => chatHeader(page)).toMatchObject({token: expect.any(String)});
  expect(await performHeader(page, current.token, 'overview')).toBe(false);
});

test('iPhone navigation starts a Cloud draft and opens the Skills and Settings panels', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page);
  await page.goto(authOrigin + '/cloud');
  const act = action => performSidebar(page, action);
  await expect.poll(() => shellState(page, 'sidebar')).toMatchObject({
    account: '123', identity: {login: 'octocat', avatar: null},
    actions: expect.arrayContaining([{id: 'skills', title: expect.any(String)},
      {id: 'settings', title: expect.any(String)}]),
  });
  const {scope} = await shellState(page, 'sidebar');
  expect(await command(page, 'sidebar', 'newCloud', {account: 'previous-account', scope})).toBe(false);
  expect(await act('scheduled')).toBe(false);
  expect(await act('newCloud')).toBe(true);
  await expect.poll(() => page.evaluate(() => window.snapshots.composer?.disabled)).toBe(false);
  expect(await act('skills')).toBe(true);
  await expect.poll(() => shellState(page, 'skills')).toMatchObject({title: 'Skills'});
  const {token} = await shellState(page, 'skills');
  expect(await command(page, 'skills', 'close', {token})).toBe(true);
  await expect.poll(() => shellState(page, 'skills')).toBeNull();
  expect(await act('settings')).toBe(true);
  await expect.poll(() => settingsNavigation(page)).toMatchObject({page: 'overview'});
});

test('native Settings can select a section, go back and close', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => page.evaluate(() => window.snapshots.sidebar?.account)).toBe('123');
  expect(await performSidebar(page, 'settings')).toBe(true);
  const navigation = () => settingsNavigation(page);
  await expect.poll(navigation).toMatchObject({page: 'overview', sections: expect.arrayContaining([{id: 'data', label: expect.any(String)}])});
  const home = await navigation();
  expect(home.sections.map(section => section.id)).not.toContain('engine');
  expect(await navigateSettings(page, 'engine', home.token)).toBe(false);
  const dialog = page.getByRole('dialog', {name: 'Settings', exact: true});
  expect(await navigateSettings(page, 'data', home.token)).toBe(true);
  await expect(dialog.getByRole('switch', {name: 'Help improve MoonBit 365'})).toBeVisible();
  await expect.poll(navigation).toMatchObject({page: 'data'});
  expect(await navigateSettings(page, 'close', home.token)).toBe(false);
  const data = await navigation();
  expect(await navigateSettings(page, 'back', data.token)).toBe(true);
  await expect.poll(navigation).toMatchObject({page: 'overview'});
  expect(await navigateSettings(page, 'close')).toBe(true);
  await expect(dialog).toBeHidden();
  await expect.poll(navigation).toBeNull();
  expect(await performSidebar(page, 'settings')).toBe(true);
  await expect.poll(navigation).toMatchObject({page: 'overview'});
  expect(await navigateSettings(page, 'close', data.token)).toBe(false);
  await expect.poll(navigation).toMatchObject({page: 'overview'});
  expect(await navigateSettings(page, 'close')).toBe(true);
  await expect.poll(navigation).toBeNull();
});

test('Settings keeps its web navigation when the host does not request native navigation', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page, {settingsNavigation: false});
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => page.evaluate(() => window.snapshots.sidebar?.account)).toBe('123');
  expect(await performSidebar(page, 'settings')).toBe(true);
  const dialog = page.getByRole('dialog', {name: 'Settings', exact: true});
  await dialog.getByRole('tab', {name: 'Data', exact: true}).click();
  await expect(dialog.locator('#settings-panel-data')).toBeVisible();
  await dialog.locator('[data-slot=dialog-close]').click();
  await expect(dialog).toBeHidden();
  expect(await performSidebar(page, 'settings')).toBe(true);
  await expect(dialog).toBeVisible();
});

test('iPhone device settings use roster IDs and yield to the active dialog', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page);
  let devices = [{id: 'device-a', name: 'Office Mac', online: true}];
  await page.route('**/v2/devices', route => route.fulfill({json: {devices}}));
  const removed = [];
  await page.route('**/v2/devices/standby', route => {
    if (route.request().method() !== 'DELETE') return route.fallback();
    removed.push('standby');
    devices = devices.filter(device => device.id !== 'standby');
    return route.fulfill({status: 204});
  });
  await page.route('**/desktop/releases/latest.json', route => route.fulfill({status: 404}));
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => page.evaluate(() => window.snapshots.sidebar?.account)).toBe('123');
  expect(await performSidebar(page, 'settings')).toBe(true);
  const snapshot = () => shellState(page, 'settingsDevices');
  const perform = (token, id) => command(page, 'settingsDevices', id, {token});
  const section = name => navigateSettings(page, name);
  await expect.poll(() => settingsNavigation(page)).toMatchObject({page: 'overview'});
  expect(await section('remote')).toBe(true);
  await expect.poll(snapshot).toMatchObject({refresh: {enabled: true}, devices: [{id: 'device-a', status: 'Connected'}]});
  const first = await snapshot();
  devices.push({id: 'standby', name: 'Office Mac', online: false});
  expect(await perform(first.token, first.refresh.id)).toBe(true);
  await expect.poll(snapshot).toMatchObject({devices: [{id: 'device-a'}, {id: 'standby', status: 'Offline'}]});
  expect(await perform(first.token, first.devices[0].remove.id)).toBe(false);
  const both = await snapshot();
  expect(await page.evaluate(form => {
    const opened = window.shellCommand('settingsDevices', form.add.id, {token: form.token});
    window.shellCommand('settingsNavigation', 'back', {token: window.snapshots.settingsNavigation.token});
    window.shellCommand('settingsDevices', form.devices[1].remove.id, {token: form.token});
    return opened;
  }, both)).toBe(true);
  const add = page.getByRole('dialog', {name: 'Add a device'});
  await expect(add).toBeVisible();
  await expect.poll(snapshot).toBeNull();
  await expect.poll(() => settingsNavigation(page)).toBeNull();
  expect(await navigateSettings(page, 'close')).toBe(false);
  expect(await perform(both.token, both.devices[1].remove.id)).toBe(false);
  await page.keyboard.press('Escape');
  await expect(add).toBeHidden();
  await expect.poll(snapshot).toMatchObject({devices: [{id: 'device-a'}, {id: 'standby'}]});
  expect(removed).toEqual([]);
  const current = await snapshot();
  expect(await perform(current.token, current.devices[0].remove.id)).toBe(true);
  const confirmation = page.getByRole('dialog', {name: 'Remove', exact: true});
  await expect(confirmation).toContainText('Office Mac');
  await expect.poll(snapshot).toBeNull();
  await confirmation.getByRole('button', {name: 'Cancel', exact: true}).click();
  await expect.poll(snapshot).toMatchObject({devices: [{id: 'device-a'}, {id: 'standby'}]});
  expect(removed).toEqual([]);
  const resumed = await snapshot();
  await expect.poll(() => settingsNavigation(page)).toMatchObject({page: 'remote'});
  expect(await page.evaluate(form => {
    const switched = window.shellCommand('settingsNavigation', 'general', {token: window.snapshots.settingsNavigation.token});
    window.shellCommand('settingsDevices', form.devices[1].remove.id, {token: form.token});
    return switched;
  }, resumed)).toBe(true);
  await expect.poll(snapshot).toBeNull();
  expect(await perform(resumed.token, resumed.refresh.id)).toBe(false);
  await expect.poll(() => settingsNavigation(page)).toMatchObject({page: 'general'});
  expect(await section('remote')).toBe(true);
  await expect.poll(snapshot).toMatchObject({devices: [{id: 'device-a'}, {id: 'standby'}]});
  const returned = await snapshot();
  expect(await perform(returned.token, returned.devices[1].remove.id)).toBe(true);
  await expect.poll(() => removed).toEqual(['standby']);
  await expect.poll(snapshot).toMatchObject({devices: [{id: 'device-a'}]});
});

async function installMCPFixture(page) {
  const server = {id: 'notes', name: 'Notes', skill: 'notes', source: 'notes', auth: 'oauth', connected: true, error: null};
  const other = {...server, id: 'second:notes', connected: false};
  const requests = [];
  let authorization = null;
  await page.route('**/v1/me/connectors/*', async route => {
    const op = new URL(route.request().url()).pathname.split('/').pop();
    const {id, attempt} = route.request().postDataJSON();
    requests.push({op, id, attempt});
    if (op === 'connect') authorization = {attempt: 'grant-1', url: 'https://provider.invalid/activate', code: 'NOTES-42'};
    if (op === 'cancel') authorization = null;
    if (op === 'disconnect' && id === server.id) server.connected = false;
    await route.fulfill({json: {connectors: [server, other], authorization, error: null}});
  });
  return requests;
}

async function openShellSettings(page, section, domain) {
  await installShell(page, [...drawerDomains, 'settingsNavigation', domain]);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const {account, scope} = await expectShellSnapshot(page, shellFixtures.sidebar);
  expect(account).toBe('123');
  expect(await shellState(page, 'account')).toMatchObject({id: account, scope});
  expect(await performSample(page, shellFixtures.openSettings, {account, scope})).toBe(true);
  const overview = await expectShellSnapshot(page, shellFixtures.settingsOverview);
  expect(overview.accountScope).toBe(scope);
  const {token} = await expectShellSnapshot(page, shellFixtures.settingsNavigation);
  expect(await command(page, 'settingsNavigation', section, {token})).toBe(true);
  await expect.poll(() => shellState(page, 'settingsNavigation')).toMatchObject({page: section});
}

test('an empty device can add a host folder through the native picker', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page);
  cloud.device.workspaces = [];
  cloud.device.liveSessions = [];
  await cloud.install();
  await installShell(page, [...drawerDomains, 'recovery', 'projectPicker']);
  await page.goto(authOrigin + '/device/device-a/chat');
  const recovery = () => shellState(page, 'recovery');
  await expect.poll(async () => (await recovery())?.items.map(row => row.id)).toContain('add');
  expect(await command(page, 'recovery', 'add', {token: (await recovery()).token})).toBe(true);
  const {token} = await expectShellSnapshot(page, shellFixtures.projectPicker);
  expect(await command(page, 'projectPicker', 'confirm', {token})).toBe(true);
  await expect.poll(() => cloud.device.workspaces).toContain('/Users/test');
  await expect.poll(() => shellState(page, 'projectPicker')).toBeNull();
});

test('native engine discards orphaned keys and reports rejected saves on the form', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page);
  const device = cloud.device;
  device.hostSettings.provider = 'custom';
  device.hostSettings.providers.custom = {api_url: 'https://old.invalid', has_api_key: true};
  device.hostSettings.models = [{id: 'mock', label: 'Model', context_window: 10000}];
  const reply = device.replyFor.bind(device);
  const writes = [];
  device.replyFor = request => {
    if (request.method === 'settings.set') {
      const edit = request.params.providers.custom;
      writes.push(edit);
      if (edit.api_key === 'rejected') throw new Error('fixture refused write');
    }
    return reply(request);
  };
  await cloud.install();
  await installShell(page, [...drawerDomains, 'settingsNavigation', 'settingsEngine'], {ios: true});
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  await expect.poll(() => shellState(page, 'sidebar')).toMatchObject({account: '123'});
  expect(await performSidebar(page, 'settings')).toBe(true);
  await expect.poll(() => settingsNavigation(page)).toMatchObject({page: 'overview'});
  const form = () => shellState(page, 'settingsEngine');
  const field = async id => (await form())?.items.find(item => item.id === id);
  const act = async (id, value) => {
    const {token} = await form();
    return page.evaluate(args => window.finishShellCommand('settingsEngine', ...args), [id, {token, value}]);
  };
  expect(await navigateSettings(page, 'engine')).toBe(true);
  await expect.poll(() => field('key:custom')).toMatchObject({enabled: true});
  expect(await act('key:custom', 'abandoned')).toBe(true);
  expect(await navigateSettings(page, 'back')).toBe(true);
  await expect.poll(form).toBeNull();
  expect(await navigateSettings(page, 'engine')).toBe(true);
  await expect.poll(() => field('saveKey')).toMatchObject({enabled: false});
  expect(await act('key:custom', 'for-old-host')).toBe(true);
  expect(await act('url', 'https://new.invalid')).toBe(true);
  expect(await act('saveKey')).toBe(false);
  await expect.poll(() => writes).toEqual([{api_url: 'https://new.invalid'}]);
  expect(await act('key:custom', 'rejected')).toBe(true);
  expect(await act('saveKey')).toBe(true);
  const errors = async () => (await form()).items.filter(item => item.error).map(item => item.title);
  await expect.poll(errors).toContainEqual(expect.stringContaining('fixture refused write'));
  expect(await field('key:custom')).toMatchObject({hasValue: true});
  expect(await field('key:custom')).not.toHaveProperty('value');
  expect(await act('key:custom', 'replacement')).toBe(true);
  expect(await act('saveKey')).toBe(true);
  await expect.poll(errors).toEqual([]);
  await expect.poll(() => writes.at(-1)).toEqual({api_url: 'https://new.invalid', api_key: 'replacement'});
});

test('native device settings and scheduled tasks edit the connected host', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = new CloudHarness(page);
  const reply = cloud.device.replyFor.bind(cloud.device);
  let saved;
  cloud.device.replyFor = request => {
    if (request.method === 'schedules.list') return {entries: [], runs: []};
    if (request.method === 'schedules.save') {
      saved = request.params;
      return {status: 'changed', state: {entries: [], runs: []}};
    }
    return reply(request);
  };
  await cloud.install();
  await installShell(page, [...drawerDomains, 'settingsNavigation', 'settingsEngine', 'schedules']);
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  await expect(page.locator('#transcript')).toHaveAttribute('data-transcript-session', 'session-1');
  await expect.poll(() => shellState(page, 'sidebar')).toMatchObject({account: '123'});
  expect(await performSidebar(page, 'settings')).toBe(true);
  await expect.poll(() => settingsNavigation(page)).toMatchObject({page: 'overview'});
  expect(await navigateSettings(page, 'engine')).toBe(true);
  const item = async (domain, id) => (await shellState(page, domain))?.items.find(row => row.id === id);
  const act = async (domain, id, args = {}) => {
    const {token} = await shellState(page, domain);
    return command(page, domain, id, {token, ...args});
  };
  await expect.poll(() => item('settingsEngine', 'provider')).toMatchObject({enabled: true});
  expect(await act('settingsEngine', 'provider:unknown')).toBe(false);
  expect(await act('settingsEngine', 'maxSteps', {value: '312'})).toBe(true);
  await expect.poll(() => item('settingsEngine', 'maxSteps')).toMatchObject({value: '312'});
  expect(await navigateSettings(page, 'close')).toBe(true);
  await expect.poll(() => shellState(page, 'settingsEngine')).toBeNull();
  expect(await performSidebar(page, 'scheduled')).toBe(true);
  const schedules = () => shellState(page, 'schedules');
  await expect.poll(() => item('schedules', 'new')).toMatchObject({enabled: true});
  expect(await act('schedules', 'new')).toBe(true);
  await expect.poll(() => item('schedules', 'name')).toMatchObject({value: ''});
  const old = await schedules();
  for (const [id, value] of [['name', 'Daily summary'], ['task', 'Summarize changes.']]) {
    expect(await act('schedules', id, {value})).toBe(true);
    await expect.poll(() => item('schedules', id)).toMatchObject({value});
  }
  expect(await command(page, 'schedules', 'save', {token: old.token})).toBe(false);
  expect(await act('schedules', 'save')).toBe(true);
  await expect.poll(() => saved).toMatchObject({spec: {name: 'Daily summary', task: 'Summarize changes.'}, run_now: false});
  await expect.poll(() => item('schedules', 'new')).toMatchObject({enabled: true});
  expect(await act('schedules', 'close')).toBe(true);
  await expect.poll(schedules).toBeNull();
});

test('native appearance choices update the console and expire with the form', {tag: '@webkit-layout'}, async ({page}) => {
  await new CloudHarness(page).install();
  await openShellSettings(page, 'appearance', 'settingsAppearance');
  const state = () => shellState(page, 'settingsAppearance');
  const {token} = await expectShellSnapshot(page, shellFixtures.settingsAppearance);
  expect(await performSample(page, shellFixtures.chooseDark, {token})).toBe(true);
  await expect.poll(async () => (await state())?.token).not.toBe(token);
  expect(await command(page, 'settingsAppearance', 'theme:light', {token})).toBe(false);
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
  const form = await state();
  const font = form.groups.flatMap(group => group.rows).find(row => row.id === 'fontSize');
  const size = font.options.find(option => !option.selected);
  expect(await command(page, 'settingsAppearance', size.id, {token: form.token})).toBe(true);
  await expect.poll(async () => (await state()).groups.flatMap(group => group.rows)
    .find(row => row.id === font.id).options.find(option => option.selected).id).toBe(size.id);
  expect(await navigateSettings(page, 'back')).toBe(true);
  await expect.poll(state).toBeNull();
});

test('appearance sync alone keeps the Web settings form usable', {tag: '@webkit-layout'}, async ({page}) => {
  await new CloudHarness(page).install();
  await openShellSettings(page, 'appearance', 'appearance');
  const theme = page.getByRole('group', {name: 'Theme', exact: true});
  await theme.getByRole('button', {name: 'Dark', exact: true}).click();
  await expect.poll(() => shellState(page, 'appearance')).toMatchObject({mode: 'dark'});
});

test('native device removal opens a Web confirmation and retires the covered form', {tag: '@webkit-layout'}, async ({page}) => {
  await new CloudHarness(page).install();
  await openShellSettings(page, 'remote', 'settingsDevices');
  const {token, devices} = await expectShellSnapshot(page, shellFixtures.settingsDevices);
  expect(devices[0].name).toBe('Test Mac');
  expect(devices[0].remove.id).toBe(shellFixtures.removeDevice.action);
  expect(await performSample(page, shellFixtures.removeDevice, {token})).toBe(true);
  await expect(page.getByRole('dialog', {name: 'Remove', exact: true})).toContainText('Test Mac');
  await expect.poll(() => shellState(page, 'settingsDevices')).toBeNull();
  expect(await command(page, 'settingsDevices', devices[0].remove.id, {token})).toBe(false);
});

test('shared MCP actions use the displayed server and authorization attempt', { tag: '@webkit-layout' }, async ({ page }) => {
  await new CloudHarness(page).install();
  const requests = await installMCPFixture(page);
  await openShellSettings(page, 'connectors', 'settingsMCP');
  const snapshot = () => shellState(page, 'settingsMCP');
  const perform = ({token}, id) => command(page, 'settingsMCP', id, {token});
  await expect.poll(snapshot).toMatchObject({form: {rows: [{id: 'server:notes'}, {id: 'server:second:notes'}]}});
  const initial = await snapshot();
  const connect = initial.form.rows[1].controls[0].id;
  expect(await perform(initial, connect)).toBe(true);
  const waiting = await expectShellSnapshot(page, shellFixtures.settingsMCP);
  expect(waiting.form.rows.at(-1).statuses).toContainEqual({kind: 'code', text: 'NOTES-42'});
  expect(requests.filter(r => r.op === 'connect').map(r => r.id)).toEqual(['second:notes']);
  const [link, cancel] = waiting.form.rows.at(-1).controls;
  expect(await perform(initial, connect)).toBe(false);
  expect(await perform(waiting, waiting.form.refresh.id)).toBe(false);
  await expect.poll(() => requests.find(r => r.op === 'poll')).toEqual({op: 'poll', id: 'second:notes', attempt: 'grant-1'});
  expect(link.id).toBe(shellFixtures.authorize.action);
  expect(await performSample(page, shellFixtures.authorize, {token: waiting.token})).toBe(true);
  await expect.poll(() => page.evaluate(() => window.shellEvents.settingsMCP)).toEqual({
    event: 'openAuthorization', token: waiting.token, url: 'https://provider.invalid/activate',
  });
  expect(await perform(waiting, cancel.id)).toBe(true);
  await expect.poll(() => requests.filter(r => r.op === 'cancel')).toEqual([{op: 'cancel', id: 'second:notes', attempt: 'grant-1'}]);
  await expect.poll(snapshot).toMatchObject({form: {refresh: {enabled: true}}});
  const idle = await snapshot();
  expect(await perform(waiting, link.id)).toBe(false);
  expect(await perform(idle, idle.form.rows[0].controls.find(button => button.label === 'Disconnect').id)).toBe(true);
  await expect.poll(async () => (await snapshot()).form.rows[0].controls.map(button => button.label)).toEqual(['Connect']);
  const beforeRefresh = await snapshot();
  const lists = requests.filter(r => r.op === 'list').length;
  expect(await perform(beforeRefresh, beforeRefresh.form.refresh.id)).toBe(true);
  await expect.poll(() => requests.filter(r => r.op === 'list').length).toBe(lists + 1);
  expect(requests.find(r => r.op === 'list').attempt).toBeNull();
  const {token} = await shellState(page, 'settingsNavigation');
  expect(await command(page, 'settingsNavigation', 'close', {token})).toBe(true);
  await expect.poll(snapshot).toBeNull();
  expect(await perform(beforeRefresh, connect)).toBe(false);
});

test('native Skills actions operate only on the current list or detail', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  const snapshot = () => shellState(page, 'skills');
  const act = (token, id) => command(page, 'skills', id, {token});
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => page.evaluate(() => window.snapshots.sidebar?.account)).toBe('123');
  expect(await performSidebar(page, 'skills')).toBe(true);
  await expect.poll(snapshot).toMatchObject({ list: { canRefresh: true, tabs: [
    { id: 'discover', selected: true, count: null }, { id: 'installed', selected: false, count: 1 },
  ] } });
  const list = (await snapshot()).token;
  const results = page.getByRole('tabpanel');
  expect(await act(list, 'installed')).toBe(true);
  await expect(results.getByRole('button', { name: 'typst', exact: true })).toBeVisible();
  await expect.poll(snapshot).toMatchObject({ list: { tabs: [
    { id: 'discover', selected: false }, { id: 'installed', selected: true },
  ] } });
  // Both actions enter the same render turn. Closing the old list must leave
  // the newly selected detail open even before the next toolbar reaches UIKit.
  await results.getByRole('button', { name: 'typst', exact: true }).evaluate((button, token) => {
    button.click();
    window.shellCommand('skills', 'close', {token});
  }, list);
  await expect.poll(snapshot).toMatchObject({list: null});
  const detail = (await snapshot()).token;
  expect(await act(list, 'close')).toBe(false);
  expect(await act(detail, 'refresh')).toBe(false);
  await expect(page.getByRole('dialog', {name: 'Skills', exact: true})).toContainText('typst');
  expect(await act(detail, 'back')).toBe(true);
  await expect(results.getByRole('button', { name: 'typst', exact: true })).toBeVisible();
  await expect.poll(snapshot).toMatchObject({list: {canRefresh: true}});
  const returned = (await snapshot()).token;
  expect(await act(detail, 'back')).toBe(false);
  expect(await act(returned, 'discover')).toBe(true);
  cloud.skillCatalog = [{name: 'alpha', module_name: 'acme/alpha', version: '1.0.0',
    description: 'Plan alpha work.', author: 'acme', repository: ''}];
  let release;
  const paused = new Promise(resolve => { release = resolve; });
  await page.route('**/v1/skills/catalog', async route => {
    if (route.request().method() === 'GET') await paused;
    await route.fallback();
  });
  try {
    expect(await act(returned, 'refresh')).toBe(true);
    await expect.poll(snapshot).toMatchObject({list: {canRefresh: false}});
    expect(await act(returned, 'refresh')).toBe(false);
  } finally { release(); }
  await expect(results.getByRole('button', { name: 'alpha', exact: true })).toBeVisible();
  expect(await act(returned, 'close')).toBe(true);
  await expect.poll(snapshot).toBeNull();
  expect(await performSidebar(page, 'skills')).toBe(true);
  await expect.poll(snapshot).toMatchObject({list: {canRefresh: true}});
  expect(await act(returned, 'close')).toBe(false);
  expect(await act((await snapshot()).token, 'close')).toBe(true);
  await expect.poll(snapshot).toBeNull();
});

test('iPhone Skills toolbar yields to the checkout confirmation and resumes after Cancel', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  const checkout = Promise.withResolvers();
  const repo = 'https://github.com/acme/repo';
  const pr = {number: 42, title: 'Example change', url: repo + '/pull/42', draft: false};
  cloud.device.mockRpc({
    'github.list': ({params}) => ({
      repository: 'acme/repo', repository_url: repo, has_more: false, items: params.kind === 'all_open' ? [pr] : [],
    }),
    'github.checkout': () => checkout.promise,
  });
  const toolbar = () => shellState(page, 'skills');
  const act = (token, id) => command(page, 'skills', id, {token});
  const installed = page.getByRole('tabpanel', {name: 'Installed', exact: true});
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  await openHeaderPanel(page);
  await page.locator('.dock-launcher').getByRole('button', {name: /GitHub/}).click();
  let originalToken;
  try {
    await page.getByRole('button', {name: 'Check out PR #42 locally'}).click();
    await page.getByRole('button', {name: 'Hide panel', exact: true}).click();
    await expect.poll(() => chatHeader(page)).toMatchObject({actions: expect.arrayContaining([{id: 'panel', title: 'Show panel'}])});
    expect(await performSidebar(page, 'skills')).toBe(true);
    await expect.poll(toolbar).toMatchObject({title: 'Skills'});
    originalToken = (await toolbar()).token;
    expect(await act(originalToken, 'installed')).toBe(true);
    await expect(installed).toBeVisible();
  } finally {
    checkout.resolve({status: 'uncommitted_changes'});
  }

  const confirmation = page.getByRole('dialog', {name: 'Uncommitted changes before checking out PR #42'});
  await expect(confirmation).toBeVisible();
  await expect.poll(toolbar).toBeNull();
  expect(await act(originalToken, 'close')).toBe(false);
  await confirmation.getByRole('button', {name: 'Cancel', exact: true}).click();
  await expect(installed).toBeVisible();
  await expect.poll(toolbar).toMatchObject({title: 'Skills'});
  expect(await act(originalToken, 'close')).toBe(false);
  expect(await act((await toolbar()).token, 'close')).toBe(true);
  await expect(page.getByRole('dialog', {name: 'Skills', exact: true})).toBeHidden();
});

test('the native Skills toolbar can act only on the selected library', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  await installShell(page, [...drawerDomains, 'skills']);
  cloud.device.installedSkills = [{
    id: 'local-notes', name: 'local-notes', description: 'Device notes.', source: '', builtin: false, enabled: true,
  }];
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  await expect(page.locator('#transcript')).toHaveAttribute('data-transcript-session', 'session-1');
  await expect.poll(() => shellState(page, 'sidebar')).toMatchObject({account: '123'});
  const {account, scope} = await shellState(page, 'sidebar');
  expect(await command(page, 'sidebar', 'skills', {account, scope})).toBe(true);
  const snapshot = () => shellState(page, 'skills');
  const device = (await expectShellSnapshot(page, shellFixtures.skills)).token;
  const act = (token, id) => command(page, 'skills', id, {token});
  expect(await performSample(page, shellFixtures.selectTab, {token: device})).toBe(true);
  await expect(page.getByRole('tabpanel').getByRole('button', {name: 'local-notes'})).toBeVisible();
  await page.getByRole('combobox', {name: 'Library', exact: true}).click();
  await page.getByRole('option', {name: 'Cloud', exact: true}).click();
  await expect(page.getByRole('tabpanel').getByRole('button', {name: 'typst'})).toBeVisible();
  expect(await act(device, 'close')).toBe(false);
  expect(await act((await snapshot()).token, 'close')).toBe(true);
  await expect.poll(() => shellState(page, 'presentation')).toMatchObject({kind: 'none'});
});

test('iPhone composer picks a permission mode and completes a command only for the active draft', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page, {composerControls: true});
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  const editor = () => shellState(page, 'composer');
  const controls = () => shellState(page, 'composerControls');
  await expect.poll(editor).toMatchObject({disabled: false, text: ''});
  const {token} = await editor();
  const initial = await expectShellSnapshot(page, shellFixtures.composerControls);
  expect(initial.editorToken).toBe(token);
  const approval = initial.items.find(item => item.id === 'approval');
  const ask = approval.options.find(option => option.action.id === 'approval:ask');
  const press = (panel, id, revision, text) =>
    editCommand(page, token, 'control', {snapshot: panel.token, id, revision, text});
  expect(await press(initial, ask.action.id, 1, '你好')).toBe(true);
  await expect.poll(async () => (await controls()).items.find(item => item.id === 'approval')
    .options.find(option => option.selected).action.id).toBe(ask.action.id);
  await expect.poll(editor).toMatchObject({text: '你好', revision: 1});
  expect(await editCommand(page, token, 'edit', {revision: 2, text: '/fee'})).toBe(true);
  const menu = await controls();
  const option = menu.items.find(item => item.kind === 'completion').options[0];
  expect(option.action.label).toBe('/feedback');
  expect(await press(menu, option.action.id, 2, '/fee')).toBe(true);
  await expect.poll(editor).toMatchObject({text: '/feedback ', completion: false});
  expect(await press(menu, option.action.id, 3, 'stale')).toBe(false);
  expect(await performSidebar(page, 'settings')).toBe(true);
  await expect.poll(controls).toBeNull();
  expect(await navigateSettings(page, 'close')).toBe(true);
  await expect.poll(editor).toMatchObject({covered: false, text: '/feedback ', token: expect.not.stringMatching(token)});
  expect(await press(initial, ask.action.id, 4, 'stale')).toBe(false);
});

test('composer controls recover after both posts fail without another edit', {tag: '@webkit-layout'}, async ({page}) => {
  await installIPhoneConsole(page, {composerControls: true});
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  await expect.poll(() => shellState(page, 'composer')).toMatchObject({disabled: false, text: ''});
  const {token} = await shellState(page, 'composer');
  const panel = () => shellState(page, 'composerControls');
  const initial = await expectShellSnapshot(page, shellFixtures.composerControls);
  await page.evaluate(() => {
    const handler = window.webkit.messageHandlers.consoleMobileShellV2;
    const post = handler.postMessage;
    let failures = 2;
    handler.postMessage = message => {
      if (message.type === 'state' && message.domain === 'composerControls' && failures-- > 0) {
        throw new Error('lost controls');
      }
      post(message);
    };
  });
  const press = (snapshot, id) => editCommand(page, token, 'control', {snapshot, id, revision: 0, text: ''});
  const selected = state => state.items.find(item => item.id === 'approval').options.find(o => o.selected).action.id;
  expect(await press(initial.token, 'approval:ask')).toBe(true);
  await expect.poll(async () => selected(await panel())).toBe('approval:ask');
  expect(await press(initial.token, selected(initial))).toBe(false);
  expect(await press((await panel()).token, selected(initial))).toBe(true);
  await expect.poll(async () => selected(await panel())).toBe(selected(initial));
});

test('iPhone composer updates image previews and removes only the tapped attachment', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page, {composerControls: true});
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  const editor = () => shellState(page, 'composer');
  const controls = () => shellState(page, 'composerControls');
  await expect.poll(editor).toMatchObject({disabled: false, attachments: expect.any(Object)});
  const {token} = await editor();
  const base64 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aCfoAAAAASUVORK5CYII=';
  for (const name of ['one.png', 'two.png']) {
    const file = {name, type: 'image/png', base64};
    expect(await editCommand(page, token, 'pickFile', {batch: 'images', last: name === 'two.png', file})).toBe(true);
  }
  const src = 'data:image/png;base64,' + base64;
  await expect.poll(controls).toMatchObject({images: [src, src]});
  const panel = await controls();
  expect(panel.items.filter(item => item.kind === 'chip')).toMatchObject([{image: 0}, {image: 1}]);
  const first = panel.items.find(item => item.image === 0);
  expect(first.title).toBe('one.png');
  const remove = {id: first.remove.id, snapshot: panel.token, revision: 1, text: 'Keep this draft'};
  expect(await editCommand(page, token, 'control', remove)).toBe(true);
  await expect.poll(controls).toMatchObject({images: [src]});
  expect((await controls()).items.find(item => item.image === 0).title).toBe('two.png');
  expect(await editCommand(page, token, 'control', remove)).toBe(false);
  expect((await editor()).text).toBe('Keep this draft');
});

test('native questions retain a draft across navigation and submit once to the active Cloud task', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = await installIPhoneConsole(page, {panels: true});
  const initial = cloud.controlState(sessionA);
  const question = {id: 'plan', session: sessionA, questions: [
    {id: 'scope', title: 'Which scope?', options: ['Just this chat']},
    {id: 'notes', title: 'Any notes?'},
  ]};
  cloud.controlSnapshots.set(sessionA, {...initial, data: {...initial.data, status: 'running', active_task_id: 'asking',
    questions: {generation: 1, requests: [question]}}});
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const panel = () => shellState(page, 'questions');
  const first = await expectShellSnapshot(page, shellFixtures.questions);
  await expect(page.locator('.user-question-card')).toHaveCount(0);
  const perform = async (id, data = {}) => command(page, 'questions', id, {token: (await panel()).token, ...data});
  expect(await perform('primary')).toBe(false);
  expect(await perform(first.items[0].choices[0].action.id)).toBe(true);
  await expect.poll(panel).toMatchObject({request: first.request, items: [{title: 'Any notes?'}]});
  expect(await command(page, 'questions', 'skip', {token: first.token})).toBe(false);
  expect(await perform('answer', {value: '保留这条'})).toBe(true);
  await expect.poll(panel).toMatchObject({items: [{answer: '保留这条', primary: {enabled: true}}]});
  expect(await perform('back')).toBe(true);
  await expect.poll(panel).toMatchObject({items: [{choices: [{selected: true}]}]});
  expect(await perform('primary')).toBe(true);
  await expect.poll(panel).toMatchObject({items: [{answer: '保留这条'}]});
  const last = await panel();
  expect(await perform('primary')).toBe(true);
  await expect.poll(panel).toBeNull();
  expect(await command(page, 'questions', 'primary', {token: last.token})).toBe(false);
  expect(cloud.requests.filter(r => r.path.endsWith('/questions/answer')).map(r => JSON.parse(r.body)))
    .toEqual([{session:sessionA, id:'plan', answers:{scope:'Just this chat', notes:'保留这条'}}]);
});

test('workspace questions and message approvals stay independent when the host replaces a request', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = await installIPhoneConsole(page, {panels: true, composerControls: true});
  const session = 'session-1';
  const editor = () => shellState(page, 'composer');
  const question = () => shellState(page, 'questions');
  const controls = () => shellState(page, 'composerControls');
  const request = {session, id:'question', questions:[{id:'scope', title:'Which scope?'}]};
  cloud.device.onRpc('user_questions.answer', () => ({generation:4, requests:[]}));
  await page.goto(authOrigin + '/device/device-a/chat/session/' + session);
  await expect.poll(editor).toMatchObject({disabled:false});
  cloud.device.notify('user_questions.changed', {generation:2, requests:[request]});
  await expect.poll(question).toMatchObject({items:[{title:'Which scope?'}]});
  const first = await question();
  expect(await command(page, 'questions', 'answer', {token:first.token, value:'Original draft'})).toBe(true);
  await expect.poll(question).toMatchObject({items:[{answer:'Original draft'}]});
  const before = await question();
  expect(before.request).toBe(first.request);
  const body = 'The exact message.\n<literal>';
  cloud.device.notify('agent.approvals', {generation:2, approvals:[{
    session, id:'message', run_id:null, tool_name:'session.send', detail:'Other chat', body, answered:false,
  }]});
  const message = async () => (await controls())?.items.find(item => item.id === 'request:message');
  await expect.poll(message).toMatchObject({detail:body, approval:{message:true, summary:'Other chat'}});
  cloud.device.notify('user_questions.changed', {generation:3, requests:[
    {...request, questions:[{id:'scope', title:'New request?'}]},
  ]});
  await expect.poll(question).toMatchObject({items:[{title:'New request?', answer:''}]});
  const current = await question();
  expect(current.request).not.toBe(first.request);
  expect(await command(page, 'questions', 'primary', {token:before.token})).toBe(false);
  expect(await command(page, 'questions', 'skip', {token:current.token})).toBe(true);
  await expect.poll(question).toBeNull();
  expect(cloud.device.requests.filter(r => r.method === 'user_questions.answer').map(r => r.params))
    .toEqual([{id:request.id, session, answers:null}]);
  expect((await message()).detail).toBe(body);
  expect(cloud.device.requests.some(r => r.method === 'agent.approval')).toBe(false);
});

test('native context menu retires link actions on cancel and conversation change', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = await installIPhoneConsole(page, {panels: true});
  cloud.histories.set(sessionA, {messages: [
    {kind:'assistant_message', task_id:'link', data:{content:'[Reference](https://example.org/) [Source](src/index.html)'}, created_at:1},
  ], generating:false});
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const link = page.getByRole('link', {name:'Reference'});
  await link.click({button:'right'});
  const menu = await expectShellSnapshot(page, shellFixtures.contextMenu);
  expect(menu.title).toBe('https://example.org/');
  await expect(page.getByRole('menu')).toHaveCount(0);
  expect(await command(page, 'contextMenu', 'cancel', {token:menu.token})).toBe(true);
  await expect.poll(() => shellState(page, 'contextMenu')).toBeNull();
  await page.getByRole('button', {name:'Source', exact:true}).click({button:'right'});
  const current = await expectShellSnapshot(page, shellFixtures.contextMenu);
  expect(current.title).toBe('src/index.html');
  expect(current.copy.label).toBe('Copy Path');
  expect(await command(page, 'contextMenu', menu.copy.id, {token:menu.token})).toBe(false);
  expect(await openChat(page, sessionB)).toBe(true);
  await expect.poll(() => shellState(page, 'contextMenu')).toBeNull();
  expect(await command(page, 'contextMenu', current.items[0].id, {token:current.token})).toBe(false);
});

test('without contextMenu a hosted transcript keeps its Web actions', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = await installIPhoneConsole(page);
  cloud.histories.set(sessionA, {messages: [
    {kind:'assistant_message', task_id:'link', data:{content:'[Reference](https://example.org/)'}, created_at:1},
  ], generating:false});
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await page.getByRole('link', {name:'Reference'}).click({button:'right'});
  const menu = page.getByRole('menu', {name:'Context menu'});
  await expect(menu.getByText('Copy Link', {exact:true})).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(menu).toBeHidden();
});

test('native notifications dismiss the matching failure without losing the retry draft', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = await installIPhoneConsole(page, {panels: true});
  cloud.device.rpcErrors.set('agent.start', 'Engine failed to start');
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  const editor = () => shellState(page, 'composer');
  await expect.poll(editor).toMatchObject({disabled:false});
  const {token} = await editor();
  const draft = {text: 'Retryable draft', revision: 1};
  expect(await editCommand(page, token, 'edit', draft)).toBe(true);
  expect(await editCommand(page, token, 'key', {...draft, key: 'Enter'})).toBe(true);
  const state = await expectShellSnapshot(page, shellFixtures.notifications);
  expect(state.items[0].message).toContain('Engine failed to start');
  await expect(page.locator('.notification')).toHaveCount(0);
  expect(await command(page, 'notifications', state.items[0].dismiss.id, {token:state.token})).toBe(true);
  await expect.poll(() => shellState(page, 'notifications')).toBeNull();
  await expect.poll(editor).toMatchObject({text: draft.text, sending: false});
});

test('iPhone composer cannot answer a replacement question or edit a different queued message', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page, {composerControls: true});
  cloud.manualTasks = true;
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const editor = () => shellState(page, 'composer');
  const controls = () => shellState(page, 'composerControls');
  await expect.poll(editor).toMatchObject({disabled: false, text: ''});
  const {token} = await editor();
  expect(await editCommand(page, token, 'edit', {revision: 1, text: 'Start'})).toBe(true);
  expect(await editCommand(page, token, 'send', {revision: 1, text: 'Start', intent: 'send'})).toBe(true);
  await expect.poll(editor).toMatchObject({text: '', actions: expect.arrayContaining([expect.objectContaining({id: 'stop'})])});
  const publish = async id => {
    await cloud.publishControl(sessionA, {
      approval: {id, tool_name: 'shell', detail: 'run make check'},
      queue: [{id, content: 'Queued draft'}],
    });
    await expect.poll(controls).toMatchObject({items: expect.arrayContaining([expect.objectContaining({id: 'request:' + id})])});
    return controls();
  };
  const press = (panel, id) => editCommand(page, token, 'control', {snapshot: panel.token, id, revision: 1, text: ''});
  const answers = [];
  await page.route('**/v1/sessions/*/commands', route => {
    const {command} = route.request().postDataJSON();
    if (command.command !== 'approval') return route.fallback();
    answers.push(command);
    return route.fulfill({status: 202, json: {accepted: true}});
  });
  const previous = await publish('one');
  const current = await publish('two');
  expect(current.items.find(item => item.id === 'request:two').approval)
    .toMatchObject({message: false, summary: 'run make check', sending: false});
  expect(await press(previous, 'allow')).toBe(false);
  expect(await press(previous, 'queue:one:edit')).toBe(false);
  expect(await press(current, 'queue:one:edit')).toBe(false);
  expect(await press(current, 'queue:two:edit')).toBe(true);
  await expect.poll(editor).toMatchObject({text: 'Queued draft'});
  const active = await controls();
  expect(await editCommand(page, token, 'control', {
    snapshot: active.token, id: 'deny', revision: 1, text: 'Queued draft',
  })).toBe(true);
  await expect.poll(() => answers).toEqual([{command: 'approval', id: 'two', allow: false}]);
  expect((await editor()).text).toBe('Queued draft');
});

test('iPhone native edits and actions reach only the mounted Cloud draft', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  cloud.manualTasks = true;
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const state = () => shellState(page, 'composer');
  const act = (token, action, payload) => editCommand(page, token, action, {revision: 1, ...payload});
  await expect.poll(state).toMatchObject({disabled: false, text: ''});
  const {token} = await state();
  const text = '第一行 🌙\nSecond line';
  const edit = {revision: 1, text};
  expect(await act(token, 'edit', edit)).toBe(true);
  expect(await performSidebar(page, 'settings')).toBe(true);
  await expect.poll(() => settingsNavigation(page)).toMatchObject({page: 'overview'});
  expect(await act(token, 'edit', {...edit, revision: 2})).toBe(false);
  expect(await act(token, 'send', {intent: 'send', text})).toBe(false);
  expect(await navigateSettings(page, 'close')).toBe(true);
  await expect.poll(state).toMatchObject({text, covered: false, token: expect.not.stringMatching(token),
    actions: expect.arrayContaining([{id: 'send', intent: 'send', label: 'Send', enabled: true}])});
  const active = (await state()).token;
  expect(await act(token, 'edit', {...edit, text: 'late UIKit echo'})).toBe(false);
  expect(await act(active, 'edit', edit)).toBe(true);
  expect(await act(active, 'send', {intent: 'send', revision: 0, text})).toBe(false);
  expect(await act(active, 'send', {intent: 'queue', text})).toBe(false);
  expect(await act(active, 'send', {intent: 'send', text})).toBe(true);
  await expect.poll(() => cloud.postCount).toBe(1);
  expect(cloud.histories.get(sessionA).messages.find(message => message.kind === 'user').data.content).toBe(text);
  await expect.poll(state).toMatchObject({text: '', actions: expect.arrayContaining([{id: 'stop', intent: 'stop', label: 'Stop', enabled: true}])});
  expect(await act(active, 'stop', {intent: 'stop', text: ''})).toBe(true);
  await expect.poll(() => cloud.controlState(sessionA).data.status).toBe('stopping');
  expect(await performSidebar(page, 'newCloud')).toBe(true);
  await expect.poll(state).toMatchObject({token: expect.not.stringMatching(active), text: ''});
  expect(await act(active, 'edit', {...edit, revision: 2})).toBe(false);
  expect(await act(active, 'send', {intent: 'send', text})).toBe(false);
  await expect.poll(state).toMatchObject({text: '', revision: 0});
  expect(cloud.postCount).toBe(1);
});

test('iPhone commits the last IME text to A once when switching immediately back to B', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  cloud.manualTasks = true;
  await page.goto(authOrigin + '/cloud/session/' + sessionB);
  const state = () => shellState(page, 'composer');
  await expect.poll(state).toMatchObject({ disabled: false, text: '' });
  const draftB = 'B 自己的草稿';
  const tokenB = (await state()).token;
  await editCommand(page, tokenB, 'edit', {revision: 1, text: draftB});
  await expect.poll(state).toMatchObject({ text: draftB, revision: 1 });
  expect(await openChat(page, sessionA)).toBe(true);
  await expect.poll(state).toMatchObject({ token: expect.not.stringMatching(tokenB), disabled: false, text: '' });
  const tokenA = (await state()).token;
  const finalText = '明天一起看月亮 🌙';
  await editCommand(page, tokenA, 'edit', {revision: 1, text: '明天一起看 yue'});
  // UIKit can commit its marked range before the final edit callback is delivered.
  expect(await editCommand(page, tokenA, 'send', {revision: 2, text: finalText, intent: 'send'})).toBe(true);
  expect(await openChat(page, sessionB)).toBe(true);
  await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionB);
  await expect.poll(state).toMatchObject({ text: draftB, revision: 0 });
  expect(await editCommand(page, tokenA, 'edit', {revision: 3, text: finalText})).toBe(false);
  expect(await editCommand(page, tokenA, 'send', {revision: 2, text: finalText, intent: 'send'})).toBe(false);
  const prompts = id => (cloud.histories.get(id)?.messages || []).filter(row => row.kind === 'user').map(row => row.data.content);
  await expect.poll(() => prompts(sessionA)).toEqual([finalText]);
  expect(prompts(sessionB)).toEqual([]);
  expect(cloud.postCount).toBe(1);
  expect((await state()).text).toBe(draftB);
});

test('iPhone previews a workspace send and can retry the rejected text and image', {tag: '@webkit-layout'}, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  cloud.device.sessionEvents = [];
  const first = Promise.withResolvers();
  const remove = cloud.device.onRpc('agent.start', () => first.promise);
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  const current = () => shellState(page, 'composer');
  await expect.poll(current).toMatchObject({disabled: false, actions: expect.arrayContaining([expect.objectContaining({id: 'attach'})])});
  const {token} = await current();
  const image = {name: 'sample.png', type: 'image/png', base64: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aCfoAAAAASUVORK5CYII='};
  expect(await editCommand(page, token, 'paste', image)).toBe(true);
  await expect(page.locator('.composer-image img')).toBeVisible();
  const text = '检查这张图';
  expect(await editCommand(page, token, 'edit', {text, revision: 1})).toBe(true);
  expect(await editCommand(page, token, 'key', {text, revision: 1, key: 'Enter'})).toBe(true);
  const requests = () => cloud.device.requests.filter(r => r.method === 'agent.start').map(r => r.params);
  const sent = expect.objectContaining({task: text, images: ['data:image/png;base64,' + image.base64]});
  const bubbles = page.locator('#transcript .msg.user').filter({hasText: text});
  try {
    await expect.poll(requests).toEqual([sent]);
    await expect.poll(current).toMatchObject({sending: true});
    await expect(bubbles).toHaveCount(1);
  } finally {
    first.reject(new Error('Workspace is busy'));
    remove();
  }
  await expect.poll(current).toMatchObject({text, sending: false});
  await expect(page.locator('.composer-image img')).toBeVisible();
  await expect(bubbles).toHaveCount(0);
  const editor = await current();
  expect(await editCommand(page, editor.token, 'send', {
    text: editor.text, revision: editor.revision, intent: 'send',
  })).toBe(true);
  await expect.poll(requests).toEqual([sent, sent]);
  await expect.poll(current).toMatchObject({sending: false, text: ''});
  await expect(bubbles).toHaveCount(1);
  const commit = (submission_id, sequence) => {
    const event = {sequence, item: {kind: 'user', payload: {content: text, submission_id}}};
    cloud.device.sessionEvents.push(event);
    cloud.device.notify('session.event', {session: 'session-1', session_root: '/workspace/.openseek', sequence, event});
  };
  commit('another-client', 1);
  await expect(bubbles).toHaveCount(2);
  commit(requests()[1].submission_id, 2);
  const reply = {sequence: 3, item: {kind: 'assistant', payload: {content: 'Workspace recorded the retry'}}};
  cloud.device.sessionEvents.push(reply);
  cloud.device.notify('session.event', {session: 'session-1', session_root: '/workspace/.openseek', sequence: 3, event: reply});
  await expect(page.getByText('Workspace recorded the retry', {exact: true})).toBeVisible();
  await expect(bubbles).toHaveCount(2);
});

test('iPhone Return accepts a completion and only the goal editor can set the goal', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  const state = () => shellState(page, 'composer');
  const perform = (token, action, args) => editCommand(page, token, action, args);
  await expect.poll(state).toMatchObject({disabled: false, goal: false});
  const message = await state();
  const command = {revision: 1, text: '/goal'};
  expect(await perform(message.token, 'edit', command)).toBe(true);
  await expect.poll(state).toMatchObject({completion: true});
  expect(await perform(message.token, 'key', {...command, key: 'Enter'})).toBe(true);
  await expect.poll(state).toMatchObject({goal: true, revision: 0});
  const goal = await state();
  expect(goal.token).not.toBe(message.token);
  expect(await perform(message.token, 'edit', {revision: 2, text: 'late message'})).toBe(false);
  const edit = {revision: 1, text: '把第二批交给 review'};
  expect(await perform(goal.token, 'edit', edit)).toBe(true);
  expect(await perform(goal.token, 'goal', {...edit, intent: 'setGoal'})).toBe(true);
  await expect.poll(() => cloud.device.requests.filter(r => r.method === 'agent.command').map(r => r.params.command))
    .toEqual([{command: 'goal', action: 'set', text: edit.text}]);
  expect(cloud.device.requests.some(r => r.method === 'agent.start')).toBe(false);
});

test('iPhone hands a provisional Cloud message over to history exactly once', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  cloud.manualTasks = true;
  let release;
  cloud.pauseCreate = new Promise(done => { release = done; });
  await page.goto(authOrigin + '/cloud');
  await expect.poll(() => page.evaluate(() => window.snapshots.sidebar?.actions.some(a => a.id === 'newCloud'))).toBe(true);
  await performSidebar(page, 'newCloud');
  const state = () => shellState(page, 'composer');
  await expect.poll(state).toMatchObject({disabled: false, text: ''});
  const {token} = await state();
  const text = 'Keep one copy of this turn';
  const command = (action, args) => editCommand(page, token, action, {text, revision: 1, ...args});
  const bubbles = page.locator('#transcript .msg.user').filter({hasText: text});
  try {
    expect(await command('edit')).toBe(true);
    await expect.poll(state).toMatchObject({text, revision: 1});
    expect(await command('send', {intent: 'send'})).toBe(true);
    await expect.poll(state).toMatchObject({sending: true});
    await expect(bubbles).toHaveCount(1);
    expect(await command('send', {intent: 'send'})).toBe(false);
  } finally { release(); }
  await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionC);
  await expect.poll(() => cloud.postCount).toBe(1);
  await expect.poll(state).toMatchObject({text: '', sending: false});
  await expect(bubbles).toHaveCount(1);
  expect(cloud.histories.get(sessionC).messages.filter(message => message.kind === 'user')).toHaveLength(1);
});

test('an admitted Cloud send survives switching sessions until its own history arrives', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = await installIPhoneConsole(page);
  cloud.manualTasks = true;
  const text = '再发一次相同的文字';
  cloud.histories.set(sessionA, {messages: [{kind: 'user', task_id: 'older-task', data: {content: text}, created_at: 1}], generating: false});
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const state = () => shellState(page, 'composer');
  const open = id => openChat(page, id);
  const bubbles = page.locator('#transcript .msg.user').filter({hasText: text});
  await expect(bubbles).toHaveCount(1);
  await expect.poll(state).toMatchObject({disabled: false, token: expect.any(String)});
  const history = Promise.withResolvers();
  cloud.pauseHistory = history.promise;
  try {
    const {token} = await state();
    await editCommand(page, token, 'edit', {revision: 1, text});
    expect(await editCommand(page, token, 'send', {intent: 'send', revision: 1, text})).toBe(true);
    await expect.poll(() => cloud.postCount).toBe(1);
    await expect.poll(state).toMatchObject({text: '', sending: false});
    await expect(bubbles).toHaveCount(2);
    expect(await open(sessionB)).toBe(true);
    await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionB);
    await expect(bubbles).toHaveCount(0);
    expect(await open(sessionA)).toBe(true);
    await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionA);
    await expect(bubbles).toHaveCount(2);
  } finally {
    cloud.pauseHistory = null;
    history.resolve();
  }
  // The reply is only in history. Seeing it confirms that the read landed.
  cloud.histories.get(sessionA).messages.push({
    task_id: cloud.controlState(sessionA).task_id,
    kind: 'assistant_message', data: {content: 'Cloud recorded the second send'}, created_at: 1001,
  });
  await cloud.finishTask(sessionA);
  await expect(page.getByText('Cloud recorded the second send', {exact: true})).toBeVisible();
  await expect(bubbles).toHaveCount(2);
  expect(cloud.postCount).toBe(1);
});

test('iPhone opens remote project history and starts a chat through the workspace component', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  await page.addInitScript(() => localStorage.setItem('openseek.work_sidebar_layout', 'recent'));
  cloud.device.liveSessions = Array.from({ length: 9 }, (_, index) => ({
    id: 'session-' + (index + 1), title: 'First Mac chat ' + (index + 1), updated_at_ms: 10 - index,
  }));
  const other = new DesktopBrowserHarness(page);
  other.liveSessions = [{ id: 'session-1', title: 'Other Mac chat', updated_at_ms: 1 }];
  await page.routeWebSocket('**/v2/devices/device-b/ws?*', socket => {
    socket.onMessage(async raw => {
      const request = JSON.parse(raw.toString());
      if (request.id !== undefined) socket.send(JSON.stringify({
        jsonrpc: '2.0', id: request.id, result: await other.replyFor(request),
      }));
    });
    socket.send(JSON.stringify({ jsonrpc: '2.0', method: 'agent.connected', params: { protocol: other.hostProtocol } }));
  });
  await page.route('**/v2/devices', route => route.fulfill({ json: { devices: [
    { id: 'device-a', name: 'Lab Mac', hostname: 'east.local', online: true },
    { id: 'device-b', name: 'Lab Mac', hostname: 'west.local', online: true },
    { id: 'offline', name: 'Office Mac', online: false },
  ] } }));
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const remote = () => shellState(page, 'workspaces');
  const act = (action, id, session) => workspaceCommand(page, action, id, session);
  await expect.poll(remote).toMatchObject({
    devices: [
      { id: 'remote.device-a', name: 'Lab Mac', hostname: 'east.local', online: true },
      { id: 'remote.device-b', name: 'Lab Mac', hostname: 'west.local', online: true },
      { id: 'remote.offline', online: false },
    ],
    inWorkspace: false,
    projects: expect.arrayContaining([
      expect.objectContaining({ id: { account: '123', channel: 'remote.device-a', root: '/workspace' }, actions: expect.arrayContaining(['showMore']) }),
      expect.objectContaining({ id: { account: '123', channel: 'remote.device-b', root: '/workspace' }, chats: [expect.objectContaining({ title: 'Other Mac chat' })] }),
    ]),
    loading: false,
  });
  const catalog = await remote();
  const first = catalog.projects.find(p => p.id.channel === 'remote.device-a');
  const second = catalog.projects.find(p => p.id.channel === 'remote.device-b');
  expect(first.title).toBe(second.title);
  expect(first.id).not.toEqual(second.id);
  expect(await act('newConversation', { ...first.id, account: 'previous-account' })).toBe(false);
  expect(await act('openConversation', second.id, 'unknown')).toBe(false);
  expect(await act('openConversation', first.id, 'session-9')).toBe(false);
  expect(catalog.projects).toHaveLength(2);
  expect(JSON.stringify(catalog)).not.toContain('Cloud fixture');
  expect(await act('showMore', first.id)).toBe(true);
  await expect.poll(async () => (await remote()).projects.find(p => p.id.channel === first.id.channel)?.chats.length).toBe(9);
  expect(await act('openConversation', second.id, second.chats[0].session)).toBe(true);
  await expect(page).toHaveURL(/\/device\/device-b\/chat\/session\/session-1/);
  expect(await act('newConversation', first.id)).toBe(true);
  await expect(page).toHaveURL(/\/device\/device-a\/chat(?!\/session)/);
  await expect.poll(remote).toMatchObject({ inWorkspace: true, projects: expect.arrayContaining([expect.objectContaining({id: first.id, current: true})]) });

  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(async () => (await remote())?.projects.length).toBe(2);
  cloud.device.notify('agent.connected', { protocol: cloud.device.hostProtocol - 1 });
  await expect.poll(remote).toMatchObject({
    devices: [
      { id: 'remote.device-a', online: true, projectNotice: {kind: 'incompatible', text: 'Incompatible version'} },
      { id: 'remote.device-b', projectNotice: null },
      { id: 'remote.offline', projectNotice: null },
    ],
    projects: [{ id: {channel: 'remote.device-b'} }],
  });
  expect(await act('newConversation', first.id)).toBe(false);
  expect(await act('openConversation', first.id, 'session-1')).toBe(false);
});

test('iPhone workspaces distinguish a pending or failed project read from an empty result', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  const list = Promise.withResolvers();
  cloud.device.onRpc('workspace.list', () => list.promise);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const remote = () => shellState(page, 'workspaces');
  await expect.poll(() => cloud.device.requests.some(request => request.method === 'workspace.list')).toBe(true);
  await expect.poll(remote).toMatchObject({devices: [{projectNotice: {kind: 'loading'}}], projects: []});
  list.resolve({workspaces: [], chat_root: cloud.device.chatRoot});
  await expect.poll(remote).toMatchObject({devices: [{projectNotice: null}], projects: []});

  cloud.device.rpcErrors.set('workspace.list', 'Cannot read workspace registry');
  cloud.device.notify('agent.connected', {protocol: cloud.device.hostProtocol});
  await expect.poll(remote).toMatchObject({
    devices: [{projectNotice: {kind: 'failed', text: expect.stringContaining('Cannot read workspace registry')}}],
    projects: [],
  });
  cloud.device.rpcErrors.delete('workspace.list');
  await workspaceCommand(page, 'refreshDevices');
  await expect.poll(remote).toMatchObject({devices: [{projectNotice: null}], projects: []});
});

test('iPhone workspaces can open chats after a reconnect while the device roster still reports offline', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  cloud.device.liveSessions = [{id: 'session-1', title: 'Design notes', updated_at_ms: 1000}];
  let online = true;
  await page.route('**/v2/devices', route => route.fulfill({
    json: {devices: [{id: 'device-a', name: 'Test Mac', online}]},
  }));
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const remote = () => shellState(page, 'workspaces');
  await expect.poll(remote).toMatchObject({projects: [{chats: [{session: 'session-1'}]}]});
  const [original] = (await remote()).projects;

  cloud.device.connectionAvailable = false;
  await cloud.device.socket.close({code: 1001, reason: 'fixture offline'});
  online = false;
  await workspaceCommand(page, 'refreshDevices');
  await expect.poll(remote).toMatchObject({devices: [{online: false}], projects: []});

  // Only the host comes back. Its next project list includes a new workspace.
  cloud.device.workspaces.push('/after-reconnect');
  cloud.device.connectionAvailable = true;
  const returned = {...original.id, root: '/after-reconnect'};
  await expect.poll(remote).toMatchObject({
    devices: [{online: true, projectNotice: null}],
    projects: expect.arrayContaining([expect.objectContaining({id: returned, actions: expect.arrayContaining(['newConversation'])})]),
  });
  expect(await workspaceCommand(page, 'openConversation', original.id, original.chats[0].session)).toBe(true);
  await expect(page).toHaveURL(/\/device\/device-a\/chat\/session\/session-1/);
  expect(await workspaceCommand(page, 'newConversation', returned)).toBe(true);
  await expect.poll(remote).toMatchObject({
    projects: expect.arrayContaining([expect.objectContaining({id: returned, current: true})]),
  });
});

test('iPhone workspace refresh picks up a restarted computer and rechecks a rejected handshake', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  const supported = cloud.device.hostProtocol;
  let online = false;
  let rosterStatus = 200;
  let requests = 0;
  let pending;
  await page.route('**/v2/devices', async route => {
    requests++;
    if (pending) await pending.promise;
    await route.fulfill({status: rosterStatus, json: {devices: [{id: 'device-a', name: 'Test Mac', online}]}});
  });
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const remote = () => shellState(page, 'workspaces');
  const refresh = () => workspaceCommand(page, 'refreshDevices');
  await expect.poll(remote).toMatchObject({devices: [{online: false}], projects: [], loading: false});
  const before = requests;
  expect(await workspaceCommand(page, 'refreshDevices', {account: 'old-account'})).toBe(false);
  online = true;
  cloud.device.hostProtocol = supported - 1;
  pending = Promise.withResolvers();
  const first = refresh();
  await expect.poll(() => requests).toBe(before + 1);
  await expect.poll(remote).toMatchObject({loading: true, devices: [{id: 'remote.device-a'}]});
  expect(await refresh()).toBe(false);
  expect(requests).toBe(before + 1);
  pending.resolve();
  pending = null;
  expect(await first).toBe(true);
  await expect.poll(remote).toMatchObject({devices: [{online: true, projectNotice: {kind: 'incompatible'}}]});
  expect(cloud.device.requests.some(request => request.method === 'workspace.list')).toBe(false);

  online = false;
  await refresh();
  await expect.poll(remote).toMatchObject({devices: [{online: false, projectNotice: null}]});
  online = true;
  cloud.device.hostProtocol = supported;
  await refresh();
  await expect.poll(remote).toMatchObject({devices: [{projectNotice: null}], projects: [{id: {channel: 'remote.device-a'}}]});
  const connections = cloud.device.socketTickets.length;
  rosterStatus = 503;
  expect(await refresh()).toBe(false);
  await expect.poll(remote).toMatchObject({loading: false, error: expect.stringContaining('503'), projects: [{id: {channel: 'remote.device-a'}}]});
  rosterStatus = 200;
  await refresh();
  await expect.poll(remote).toMatchObject({error: null, devices: [{projectNotice: null}]});
  expect(cloud.device.socketTickets).toHaveLength(connections);
  await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionA);

  const {projects, scope} = await remote();
  rosterStatus = 401;
  expect(await refresh()).toBe(false);
  await expect.poll(remote).toBeNull();
  expect(await command(page, 'workspaces', 'newConversation', {...projects[0].id, scope})).toBe(false);
});

for (const transfers of [false, true]) {
  test(`iPhone imports JSON and shares a workspace file with ${transfers ? 'native' : 'Web'} controls`, { tag: '@webkit-layout' }, async ({ page }) => {
    const cloud = await installIPhoneConsole(page, {transfers});
    await page.goto(authOrigin + '/cloud/session/' + sessionA);
    await expect.poll(() => page.evaluate(() => window.snapshots.sidebar?.actions.some(a => a.id === 'importCloud'))).toBe(true);
    expect(await performSidebar(page, 'importCloud')).toBe(true);
    const text = '{"example":"chat"}';
    const form = () => shellState(page, 'transfers');
    if (transfers) {
      await expect.poll(async () => (await form())?.items.find(item => item.kind === 'file')).toMatchObject({enabled: true});
      const {token, items} = await form();
      const file = items.find(item => item.kind === 'file');
      expect(await command(page, 'transfers', file.id, {token, value: text})).toBe(true);
      await expect.poll(form).toBeNull();
      expect(await command(page, 'transfers', file.id, {token, value: text})).toBe(false);
    } else {
      const dialog = page.locator('#session-import-dialog:modal');
      const chooser = page.waitForEvent('filechooser');
      await dialog.getByRole('button', {name: 'Import JSON file'}).click();
      await (await chooser).setFiles({name:'conversation.json', mimeType:'application/json', buffer:Buffer.from(text)});
      await expect(dialog).toBeHidden();
    }
    await expect.poll(() => page.evaluate(id => window.cloudSessionStreams.has(id), importedSession)).toBe(true);
    const imports = cloud.requests.filter(request => request.path === '/v1/sessions/import');
    expect(imports.map(request => JSON.parse(request.body).source)).toEqual([{kind: 'json', text}]);

    const shareUrl = authOrigin + '/v1/shares/sh_note';
    cloud.device.directoryEntries['/workspace'] = [{ name: 'note.txt', is_dir: false }];
    cloud.device.workingFiles['note.txt'] = 'Shared note';
    await page.route(authOrigin + '/v2/shares/upload-grants', route => route.fulfill({
      status: 201, json: { upload_token: 'sug_fixture', expires_in: 600 },
    }));
    cloud.device.mockRpc({ 'fs.share_file': { status: 'shared', url: shareUrl } });
    await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
    await openHeaderPanel(page);
    await page.locator('.dock-launcher').getByRole('button', {name:/^Files /}).click();
    await page.getByRole('treeitem', {name: 'note.txt', exact: true}).click();
    await page.locator('.viewer-breadcrumb').getByRole('button', {name: 'Share', exact: true}).click();
    if (transfers) {
      await expect.poll(async () => (await form())?.items.find(item => item.kind === 'share')?.value).toBe(shareUrl);
      expect(await command(page, 'transfers', 'close', {token: (await form()).token})).toBe(true);
      await expect.poll(form).toBeNull();
      return;
    }
    const share = page.getByRole('dialog', {name: 'Share file', exact: true});
    await expect(share).toBeVisible();
    const shareLink = share.getByRole('textbox', {name: 'Share link'});
    await expect(shareLink).toHaveValue(shareUrl);
    await expect(shareLink).toHaveJSProperty('readOnly', true);
  });
}

test('phone conversation sends and stops once without resubmitting after reconnect', async ({ page }) => {
  const app = await installConsole(page);
  await app.goto();
  await expect(page.locator('#transcript')).toHaveAttribute('data-transcript-session', /.+/);
  await page.locator('.sidebar-toggle').click();
  await app.openSession();
  await page.locator('#task').fill('Continue from my phone');
  await page.locator('#send').click();
  await expect.poll(() => app.requests.filter(r => r.method === 'agent.start').length).toBe(1);
  await page.locator('#stop').click();
  await expect.poll(() => app.requests.filter(r => r.method === 'agent.cancel').length).toBe(1);
  const oldSocket = app.socket;
  oldSocket.close({ code: 1001, reason: 'fixture network transition' });
  await expect.poll(() => app.socket !== oldSocket, { timeout: 15000 }).toBe(true);
  await expect(page.locator('#task')).toBeEnabled();
  expect(app.requests.filter(r => r.method === 'agent.start')).toHaveLength(1);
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
  await expect(page.locator('.sidebar-backdrop')).toHaveClass(/open/);
  await page.locator('.workspace-row').first().click({ button: 'right', position: { x: 24, y: 16 } });
  const menu = page.getByRole('menu', { name: 'Workspace actions' });
  await expect(menu).toBeVisible();
  // The menu opened over the drawer, so it closes first.
  expect(await back()).toBe(true);
  await expect(menu).toBeHidden();
  await expect(page.locator('.sidebar-backdrop')).toHaveClass(/open/);
  expect(await back()).toBe(true);
  await expect(page.locator('.app')).toHaveClass(/sidebar-collapsed/);
  expect(await back()).toBe(false);
  // Escape reaches the same layers from a keyboard, including the Git menu,
  // which has no Escape handling of its own.
  await page.locator('.sidebar-toggle').click();
  await app.openSession();
  await expect(page.locator('.app')).toHaveClass(/sidebar-collapsed/);
  await page.locator('.composer-git-button').click();
  await expect(page.locator('.composer-git-menu')).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(page.locator('.composer-git-menu')).toHaveCount(0);
});

test('a phone reports an engine start failure and restores the unsent draft', { tag: '@webkit-layout' }, async ({ page }) => {
  const app = await installConsole(page);
  const failure = 'Engine failed to start: invalid option\nUsage: openseek serve [OPTIONS]\n' +
    '--session-root <directory> Directory containing durable sessions.\n'.repeat(65);
  app.rpcErrors.set('agent.start', failure);
  await app.goto();
  await expect(page.locator('#transcript')).toHaveAttribute('data-transcript-session', /.+/);
  await page.locator('.sidebar-toggle').click();
  await app.openSession();
  await page.locator('#task').fill('Retryable draft');
  await page.locator('#send').click();
  const notice = page.locator('.notification').filter({ hasText: 'Engine failed to start' });
  await expect(notice).toBeVisible();
  await expect(page.locator('#task')).toHaveValue('Retryable draft');
  await notice.click();
  await expect(notice).toHaveCount(0);
});

test('a phone sends a Cloud message without a device and retains its follow-up draft across resize', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = new CloudHarness(page);
  // Cloud must work with none of the account's devices reachable.
  cloud.device.connectionAvailable = false;
  await cloud.install();
  await page.goto(`${authOrigin}/cloud`);
  await expect(page.locator('#task')).toBeEnabled();
  await page.locator('#task').fill('A mobile browser Cloud message');
  await page.getByRole('button', { name: 'Send', exact: true }).click();
  await expect(page.locator('#transcript').getByText('您好 🌙 — calculation complete.', { exact: true })).toHaveCount(1);
  await expect(page.locator('#task')).toHaveValue('');
  await page.locator('#task').fill('An unsent follow-up\nwith a second line\nand a third line');
  await page.setViewportSize({ width: 393, height: 480 });
  await expect(page.locator('#task')).toHaveValue('An unsent follow-up\nwith a second line\nand a third line');
  await expect(page.getByRole('button', { name: 'Send', exact: true })).toBeEnabled();
  expect(cloud.postCount).toBe(1);
  expect(cloud.device.socket).toBeNull();
});

test.describe('Cloud on a phone', () => {
  // The bundled apps run the shared frontend without a desktop bridge.
  test.use({ userAgent: 'Mozilla/5.0 (iPhone) Mobile SeekMoonIOS/0.1.0' });

  test('Cloud reconciles a send skipped by the latest history page on reconnect', { tag: '@webkit-layout' }, async ({ page }) => {
    const app = new CloudHarness(page);
    app.manualTasks = true;
    const turn = (task_id, content) => ({
      messages: [{ task_id, kind: 'user', data: { content }, created_at: 1000 }],
      events: [],
    });
    const turns = [turn('before', 'Previous turn')];
    app.historyTurns.set(sessionA, turns);
    await app.install();
    await page.goto(`${authOrigin}/cloud/session/${sessionA}`);
    const users = page.locator('#transcript .msg.user .msg-content');
    await expect(users).toHaveText(['Previous turn']);
    await page.locator('#task').fill('My submitted turn');
    await page.locator('#send').click();
    await expect(page.locator('#stop')).toBeEnabled();
    await expect(users).toHaveText(['Previous turn', 'My submitted turn']);

    const next = Promise.withResolvers();
    app.pauseSessionEvents = next.promise;
    try {
      await app.disconnectSession(sessionA);
      await expect(page.locator('.composer-banner')).toContainText('reconnecting');
      const mine = app.controlState(sessionA).task_id;
      turns.push(turn(mine, 'My submitted turn'), turn('later', 'From another client'));
      await app.emitSessionEvent(sessionA, 'task_finished', { status: 'completed' }, { task: mine, silent: true });
      await app.emitSessionEvent(sessionA, 'task_started', {}, { task: 'later', silent: true });
    } finally {
      app.pauseSessionEvents = null;
      next.resolve();
    }
    await expect(users).toHaveText(['From another client']);
    expect(app.postCount).toBe(1);
  });

  test('a phone reopens a pending question and sends its answer to the session', async ({ page }) => {
    const app = new CloudHarness(page);
    app.device.connectionAvailable = false;
    const question = { id: 'same-question', session: sessionA, questions: [{ id: 'plan', title: 'Which plan?', options: ['Small change'] }] };
    app.controlSnapshots.set(sessionA, { ...app.controlState(sessionA), data: { ...app.controlState(sessionA).data, status: 'running', active_task_id: 'asking-run', questions: {generation: 1, requests: [question]} } });
    await app.install();
    await page.goto(`${authOrigin}/cloud/session/${sessionA}`);
    const card = page.locator('.user-question-card');
    await expect(card).toContainText('Which plan?');
    await page.reload();
    await expect(card).toContainText('Which plan?');
    await card.getByRole('button', { name: 'Small change', exact: true }).click();
    await card.getByRole('button', { name: 'Send', exact: true }).click();
    await expect(card).toHaveCount(0);
    expect(app.requests.filter(r => r.path.endsWith('/questions/answer')).map(r=>JSON.parse(r.body))).toEqual([{session:sessionA,id:question.id,answers:{plan:'Small change'}}]);
    expect(app.mcpFrames).toHaveLength(0);
    expect(app.device.socket).toBeNull();
  });
});
