import { test, expect } from './support/test.js';
import { readFile } from 'node:fs/promises';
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

async function installIPhoneConsole(page, { settingsNavigationV1 = true, cached = true } = {}) {
  const shell = new URL('../../../ios/MoonBit365/', import.meta.url);
  const [composer, surfaces, navigation, style] = await Promise.all(
    ['ConsoleComposer.js', 'ConsoleSurfaces.js', 'ConsoleNavigation.js', 'ConsoleMobile.css'].map(name => readFile(new URL(name, shell), 'utf8')),
  );
  const cloud = new CloudHarness(page, { cached });
  await cloud.install();
  // Supply the same app marker and WebKit message destination as the iPhone.
  await page.addInitScript({ content: `
    Object.defineProperty(navigator, 'userAgent', { value: navigator.userAgent + ' SeekMoonIOS/0.1.0' });
    window.iphone = {};
    window.webkit = { messageHandlers: {
      consolePageV1: { postMessage(snapshot) { window.iphone.page = snapshot; } },
      consoleComposerV1: {postMessage(message) { if (message.event === 'state') window.iphone.composer = message; }},
      consoleSidebarV1: { postMessage(message) {
        if (message.event === 'state') window.iphone.sidebar = message.data;
        if (message.event === 'open') window.iphone.openedSidebar = message.account;
      } },
      consoleWorkspacesV1: { postMessage(snapshot) { window.workspaceSnapshot = snapshot; } },
      consoleSkillsV1: { postMessage(snapshot) { window.iphone.skills = snapshot; } },
      consoleChatHeaderV1: { postMessage(snapshot) { window.iphone.header = snapshot; } },
      consoleTranscriptV1: { postMessage(snapshot) { window.transcriptJump = snapshot; } },
      consoleSettingsDevicesV1: { postMessage(snapshot) { window.iphone.devices = snapshot; } },
      consoleCloudHistoryV1: { postMessage(rows) { window.iphone.history = rows; } },
      consoleNavigation: { postMessage(message) {
      window.iphone[message.event] = message;
      if (message.event === 'glass' && message.data.transfer)
        queueMicrotask(() => window.consoleGlassPrepared(message.data.transfer.token, true));
    } } } };
    if (${settingsNavigationV1}) {
      window.webkit.messageHandlers.consoleSettingsNavigationV1 = {postMessage(snapshot) { window.iphone.settingsNavigation = snapshot; }};
    }
    ${composer}
    document.addEventListener('DOMContentLoaded', () => {
      const sheet = document.createElement('style');
      sheet.textContent = ${JSON.stringify(style)};
      document.head.append(sheet);
      const mobile = {nativeMenu: true, hostedGlass: true};
      ${surfaces}
      ${navigation}
    }, { once: true });
  ` });
  return cloud;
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
  const snapshot = () => page.evaluate(() => window.iphone.page);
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
  const snapshot = () => page.evaluate(() => window.iphone.page);
  await page.goto(href(sessionA));
  await expect.poll(snapshot).toEqual({href: href(sessionA), state: 'chat'});
  const pending = Promise.withResolvers();
  cloud.pauseHistory = pending.promise;
  try {
    expect(await page.evaluate(id => window.consoleCloudHistoryV1.open('123', id), sessionB)).toBe(true);
    await expect.poll(snapshot).toEqual({href: href(sessionB), state: 'loading', inline: true});
    await expect(page.getByRole('main').locator('[aria-busy="true"]')).toBeVisible();
  } finally { pending.resolve(); }
  await expect.poll(snapshot).toEqual({href: href(sessionB), state: 'chat'});
  const missing = authOrigin + '/device/device-a/chat/session/does-not-exist';
  await page.goto(missing);
  const reason = 'This destination no longer exists or is no longer attached.';
  await expect.poll(snapshot).toEqual({href: missing, state: 'unavailable', reason});
  await expect(page.getByRole('main', {includeHidden: true})).toContainText(reason);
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
      if (document.getElementById('transcript') && window.consoleCloudHistoryV1?.open('123', id)) switchChat.disconnect();
    });
    switchChat.observe(document, {subtree: true, childList: true});
  }, sessionB);
  try {
    await page.goto(authOrigin + '/cloud/session/' + sessionA);
    const href = authOrigin + '/cloud/session/' + sessionB;
    await expect.poll(() => page.evaluate(() => window.iphone.page)).toEqual({href, state: 'loading', inline: false});
  } finally { pending.resolve(); }
});

test('Page alone distinguishes a cold load from switching a painted chat', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  await page.addInitScript(() => {
    Object.defineProperty(navigator, 'userAgent', {value: navigator.userAgent + ' SeekMoonAndroid/1'});
    window.openseekAndroidPageV1 = {postMessage(raw) { window.androidPage = JSON.parse(raw); }};
  });
  const href = id => authOrigin + '/cloud/session/' + id;
  const snapshot = () => page.evaluate(() => window.androidPage);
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
  const snapshot = () => page.evaluate(() => window.iphone.page);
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
  const editor = () => page.evaluate(() => window.iphone.composer?.data);
  await expect.poll(editor).toMatchObject({disabled: false});
  const {token} = await editor();
  const text = 'Draft before recovery';
  await page.evaluate(([token, text]) => window.consoleComposerV1.perform(token, 'edit', {revision: 1, text}), [token, text]);
  await expect.poll(editor).toMatchObject({text, revision: 1});
  const result = await page.evaluate(async ([token, text, other]) => {
    const {perform} = window.consoleComposerV1;
    const {open} = window.consoleCloudHistoryV1;
    const pending = perform(token, 'send', {revision: 2, text: text + ' pending edit', intent: 'send'});
    window.dispatchEvent(new ErrorEvent('error', {error: new Error('Fixture render failure')}));
    return {
      pending: await pending,
      sent: await perform(token, 'send', {revision: 1, text, intent: 'send'}),
      switched: open('123', other),
    };
  }, [token, text, sessionB]);
  expect(result).toEqual({pending: false, sent: false, switched: false});
  const reload = page.getByRole('button', {name: 'Reload'});
  await expect(reload).toBeVisible();
  await expect.poll(() => page.evaluate(() => window.iphone.page)).toEqual({href, state: 'crashed'});
  await expect.poll(editor).toBeNull();
  expect(cloud.postCount).toBe(0);
  await reload.click();
  await expect.poll(() => page.evaluate(() => window.iphone.page)).toEqual({href, state: 'chat'});
  await expect.poll(editor).toMatchObject({disabled: false});
  const fresh = (await editor()).token;
  expect(fresh).not.toBe(token);
  expect(await page.evaluate(token => window.consoleComposerV1.perform(token, 'send',
    {revision: 1, text: 'After Reload', intent: 'send'}), fresh)).toBe(true);
  await expect.poll(() => cloud.postCount).toBe(1);
  expect(cloud.histories.get(sessionA).messages.find(msg => msg.kind === 'user').data.content).toBe('After Reload');
  await expect.poll(() => cloud.completedPromptStreams).toBe(1);
});

const chatHeader = page => page.evaluate(() => window.iphone.header);
const performHeader = (page, token, id) =>
  page.evaluate(([token, id]) => window.consoleChatHeaderV1?.perform(token, id) ?? false, [token, id]);

async function openHeaderPanel(page) {
  await expect.poll(() => chatHeader(page)).toMatchObject({actions: expect.arrayContaining([{id: 'panel', title: 'Show panel'}])});
  expect(await performHeader(page, (await chatHeader(page)).token, 'panel')).toBe(true);
}

const performSidebar = (page, action) =>
  page.evaluate(action => window.consoleSidebarV1.perform(window.iphone.sidebar.account, action), action);

const settingsNavigation = page => page.evaluate(() => window.iphone.settingsNavigation);
const navigateSettings = (page, action, token) => page.evaluate(([id, token]) =>
  window.consoleSettingsNavigationV1?.perform(token ?? window.iphone.settingsNavigation?.token, id) ?? false, [action, token]);

async function installAndroidConsole(page, { historyV1 = true, workspacesV1 = false, settingsDevicesV1 = false } = {}) {
  const cloud = new CloudHarness(page);
  await cloud.install();
  const bridge = await readFile(new URL('../../../android/app/src/main/res/raw/console_bridge.js', import.meta.url), 'utf8');
  await page.addInitScript({ content: `
    Object.defineProperty(navigator, 'userAgent', { value: navigator.userAgent + ' SeekMoonAndroid/0.1.0 SeekMoonNativeNav/1' });
    window.openseekAndroidNav = { postMessage(raw) {
      const message = JSON.parse(raw);
      if (message.event === 'update') {
        window.androidCatalog = message.data;
        window.androidHeader = message.commands;
      }
      if (message.event === 'panel') window.androidPanel = message;
    } };
    if (${workspacesV1}) {
      window.openseekAndroidWorkspacesV1 = { postMessage(raw) { window.workspaceSnapshot = JSON.parse(raw); } };
    }
    if (${settingsDevicesV1}) {
      window.openseekAndroidSettingsDevicesV1 = { postMessage(raw) { window.androidDevices = JSON.parse(raw); } };
    }
    if (${historyV1}) {
      window.openseekAndroidCloudHistoryV1 = { postMessage(raw) { window.androidHistory = JSON.parse(raw); } };
    }
    ${bridge}
  ` });
  return cloud;
}

for (const [platform, install, snapshot] of [
  ['iPhone', installIPhoneConsole, () => window.iphone.page],
  ['Android with the page channel', async page => {
    await installAndroidConsole(page);
    await page.addInitScript(() => {
      window.openseekAndroidPageV1 = { postMessage(raw) { window.androidPage = JSON.parse(raw); } };
    });
  }, () => window.androidPage],
]) {
  test(`${platform} offers a way back to Cloud from an offline device`, { tag: '@webkit-layout' }, async ({ page }) => {
    await install(page);
    await page.route('**/v2/devices', route => route.fulfill({json: {devices: [
      {id: 'device-a', name: 'Test Mac', hostname: 'test.local', online: false},
    ]}}));
    const href = authOrigin + '/device/device-a/chat';
    await page.goto(href);
    await expect(page.getByText('Test Mac is offline')).toBeVisible();
    await expect.poll(() => page.evaluate(snapshot)).toEqual({href, state: 'ready'});
    await page.getByRole('link', {name: 'Back to cloud chats'}).click();
    await expect(page).toHaveURL(authOrigin + '/cloud');
  });
}

for (const [platform, install, readHistory] of [
  ['iPhone', installIPhoneConsole, () => window.iphone.history],
  ['Android', installAndroidConsole, () => window.androidHistory],
]) {
  test(`${platform} opens Cloud history by account and session without web sidebar buttons`, { tag: '@webkit-layout' }, async ({ page }) => {
    const cloud = await install(page);
    cloud.sessionIds.push(sessionC);
    cloud.archived.add(sessionC);
    cloud.titles.set(sessionB, cloud.titles.get(sessionA));
    cloud.sessionSettings.set(sessionB, { updated_at: 2000 });
    await page.addInitScript(() => {
      // Model a web redesign before the first sidebar snapshot reaches the shell.
      new MutationObserver(() => {
        for (const button of document.querySelectorAll('aside button.conversation-open')) button.remove();
      }).observe(document, { childList: true, subtree: true });
    });
    await page.goto(authOrigin + '/cloud/session/' + sessionA);
    const rows = () => page.evaluate(readHistory);
    const first = { id: { account: '123', session: sessionA }, title: 'Cloud fixture A', current: true };
    const second = { id: { account: '123', session: sessionB }, title: first.title, current: false };
    await expect.poll(rows).toEqual([second, first]);
    const result = await page.evaluate(({id, archived}) => {
      const { open } = window.consoleCloudHistoryV1;
      return [open('another-account', id.session), open(id.account, archived), open(id.account, id.session)];
    }, { id: second.id, archived: sessionC });
    expect(result).toEqual([false, false, true]);
    await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionB);
    await expect.poll(rows).toEqual([{ ...second, current: true }, { ...first, current: false }]);
  });
}

test('Android with only the original navigation channel opens Cloud history', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installAndroidConsole(page, { historyV1: false });
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const chat = () => page.evaluate(() => window.androidCatalog?.chats.find(row => row.title === 'Cloud fixture B'));
  await expect.poll(chat).toMatchObject({ current: false });
  expect(await page.evaluate(() => typeof window.consoleCloudHistoryV1)).toBe('undefined');
  expect(await page.evaluate(() => typeof window.consoleSidebarV1)).toBe('undefined');
  const { id } = await chat();
  expect(await page.evaluate(id => window.__openseekNavAction('chat', id), id)).toBe(true);
  await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionB);
  await expect.poll(chat).toMatchObject({ current: true });
  await page.locator('#task').fill('From the Android editor');
  await page.locator('#send').click();
  await expect.poll(() => cloud.postCount).toBe(1);
  expect(cloud.histories.get(sessionB).messages.find(message => message.kind === 'user').data.content).toBe('From the Android editor');
  await expect(page.locator('#transcript')).toContainText('您好 🌙 — calculation complete.');
  await expect(page.locator('#stop')).toHaveCount(0);
});

function seedLongChat(cloud, session) {
  const lines = Array.from({length: 50}, (_, i) => `Reading line ${i + 1}`);
  const content = [`**Start of ${session}**`, ...lines, `**End of ${session}**`].join('  \n');
  cloud.histories.set(session, {generating: false, messages: [
    {id: 1, task_id: 'long-reply', kind: 'assistant_message', data: {content}, created_at: 1000},
  ]});
}

for (const [platform, install] of [
  ['iPhone', installIPhoneConsole],
  ['Android with the transcript channel', async page => {
    const cloud = await installAndroidConsole(page);
    await page.addInitScript(() => {
      window.openseekAndroidTranscriptV1 = {postMessage(raw) { window.transcriptJump = JSON.parse(raw); }};
    });
    return cloud;
  }],
]) {
  test(`${platform} jumps within the current transcript without clicking a web button`, {tag: '@webkit-layout'}, async ({page}) => {
    const cloud = await install(page);
    for (const session of [sessionA, sessionB]) seedLongChat(cloud, session);
    const transcript = page.locator('#transcript');
    const gap = () => transcript.evaluate(el => el.scrollHeight - el.clientHeight - el.scrollTop);
    const snapshot = () => page.evaluate(() => window.transcriptJump);
    async function scrollUp(session) {
      await expect(transcript.getByText(`End of ${session}`, {exact: true})).toBeInViewport();
      await expect(transcript.getByText(`Start of ${session}`, {exact: true})).not.toBeInViewport();
      await expect.poll(gap).toBeLessThanOrEqual(4);
      await transcript.evaluate(el => { el.scrollTop = 0; });
      const shown = await page.waitForFunction(usesGlass => {
        const action = window.transcriptJump;
        if (action && (!usesGlass || window.iphone.glass?.data.jump?.token === action.token)) return action;
      }, platform === 'iPhone');
      const action = await shown.jsonValue();
      expect(action).toMatchObject({label: 'Jump to latest', token: expect.any(String)});
      return action.token;
    }
    await page.goto(authOrigin + '/cloud/session/' + sessionA);
    const first = await scrollUp(sessionA);
    await page.evaluate(id => window.consoleCloudHistoryV1.open('123', id), sessionB);
    const previous = await scrollUp(sessionB);
    // A tap already in the queue for B must preserve A's saved reading position.
    await page.evaluate(([session, token]) => {
      window.consoleCloudHistoryV1.open('123', session);
      window.consoleTranscriptV1?.jumpToLatest(token);
    }, [sessionA, previous]);
    await expect(transcript.getByText(`Start of ${sessionA}`, {exact: true})).toBeInViewport();
    await expect.poll(snapshot).toMatchObject({label: 'Jump to latest'});
    const current = (await snapshot()).token;
    const result = await page.evaluate(([first, previous, current]) => {
      const {jumpToLatest} = window.consoleTranscriptV1;
      const dialog = document.body.appendChild(document.createElement('dialog'));
      dialog.showModal();
      const covered = jumpToLatest(current);
      dialog.close();
      dialog.remove();
      // Only the component command can scroll; the page has no jump button.
      document.querySelector('[data-native-transcript-jump]').remove();
      return [covered, jumpToLatest(first), jumpToLatest(previous), jumpToLatest(current), jumpToLatest(current)];
    }, [first, previous, current]);
    expect(result).toEqual([false, false, false, true, false]);
    await expect.poll(gap).toBeLessThanOrEqual(4);
    await expect.poll(snapshot).toBeNull();
  });
}

test('Android without the transcript channel still jumps using the web control', {tag: '@webkit-layout'}, async ({page}) => {
  const cloud = await installAndroidConsole(page);
  seedLongChat(cloud, sessionA);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const transcript = page.locator('#transcript');
  await expect(transcript.getByText(`End of ${sessionA}`, {exact: true})).toBeInViewport();
  await transcript.evaluate(el => { el.scrollTop = 0; });
  await page.getByRole('button', {name: 'Jump to latest'}).click();
  await expect(transcript.getByText(`End of ${sessionA}`, {exact: true})).toBeInViewport();
  expect(await page.evaluate(() => typeof window.consoleTranscriptV1)).toBe('undefined');
});

test('iPhone conversation menu executes actions without Web buttons and rejects a previous chat', { tag: '@webkit-layout' }, async ({ page }) => {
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
    const opened = window.consoleCloudHistoryV1.open('123', next);
    window.consoleChatHeaderV1.perform(token, 'export');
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
  // A redesigned Web toolbar can omit its buttons entirely.
  await page.locator('.topbar button').evaluateAll(buttons => buttons.forEach(button => button.remove()));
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

test('Android keeps its existing conversation menu without opting into the new channel', { tag: '@webkit-layout' }, async ({ page }) => {
  await installAndroidConsole(page);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => page.evaluate(() => window.androidHeader)).toContain('Show panel');
  expect(await page.evaluate(() => typeof window.consoleChatHeaderV1)).toBe('undefined');
  expect(await page.evaluate(() => window.__openseekNavAction('header', 'Show panel'))).toBe(true);
  await expect(page.getByRole('button', {name: 'Hide panel', exact: true})).toBeVisible();
});

test('iPhone navigation starts a Cloud draft and opens the Skills and Settings panels', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page);
  await page.goto(authOrigin + '/cloud');
  const act = action => performSidebar(page, action);
  await expect.poll(() => page.evaluate(() => window.iphone.sidebar)).toMatchObject({
    account: '123', identity: {login: 'octocat', avatar: null}, canCreate: true, canImport: true,
    tools: expect.arrayContaining([{id: 'skills', title: expect.any(String)},
      {id: 'settings', title: expect.any(String)}]),
  });
  await page.locator('aside').evaluate(sidebar => sidebar.remove());
  await page.locator('#native-sidebar-toggle').dispatchEvent('click');
  await expect.poll(() => page.evaluate(() => window.iphone.openedSidebar)).toBe('123');
  expect(await page.evaluate(() => window.consoleSidebarV1.perform('previous-account', 'newCloud'))).toBe(false);
  expect(await act('scheduled')).toBe(false);
  expect(await act('newCloud')).toBe(true);
  await expect.poll(() => page.evaluate(() => window.iphone.composer?.data?.disabled)).toBe(false);
  expect(await act('skills')).toBe(true);
  const panel = () => page.evaluate(() => window.iphone.panel);
  await expect.poll(() => page.evaluate(() => window.iphone.skills)).toMatchObject({title: 'Skills'});
  expect(await page.evaluate(() => window.consoleSkillsV1.perform(window.iphone.skills.token, 'close'))).toBe(true);
  await expect(page.locator('#skills-dialog')).toBeHidden();
  await expect.poll(() => page.evaluate(() => window.iphone.skills)).toBeNull();
  await expect(page.locator('[data-ios-native-menu]')).toBeAttached();
  expect(await act('settings')).toBe(true);
  await expect.poll(panel).toMatchObject({
    mode: 'settings',
    data: {hosted: true, section: 'overview'},
  });
  await expect(page.locator('aside')).toHaveCount(0);
});

test('native Settings can select, go back and close without web navigation controls', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => page.evaluate(() => window.iphone.sidebar?.account)).toBe('123');
  expect(await performSidebar(page, 'settings')).toBe(true);
  const navigation = () => settingsNavigation(page);
  await expect.poll(navigation).toMatchObject({page: 'overview', sections: expect.arrayContaining([{id: 'data', label: expect.any(String)}])});
  const home = await navigation();
  expect(home.sections.map(section => section.id)).not.toContain('engine');
  expect(await navigateSettings(page, 'engine', home.token)).toBe(false);
  const dialog = page.getByRole('dialog', {name: 'Settings', exact: true});
  await dialog.locator('[role=tablist], [data-slot=dialog-close]').evaluateAll(nodes => nodes.forEach(node => node.remove()));
  expect(await navigateSettings(page, 'data', home.token)).toBe(true);
  await expect(page.locator('#settings-panel-data')).toBeVisible();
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
  await expect(dialog).toBeVisible();
});

test('Settings reopened from the sidebar during browser close stays usable', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => page.evaluate(() => window.iphone.sidebar?.account)).toBe('123');
  expect(await performSidebar(page, 'settings')).toBe(true);
  await expect.poll(() => settingsNavigation(page)).toMatchObject({page: 'overview'});

  // Reopen when the browser delivers the previous dismissal, before the next render.
  await page.evaluate(() => {
    document.getElementById('settings-dialog').addEventListener('close', () => {
      window.iphone.reopened = window.consoleSidebarV1.perform(window.iphone.sidebar.account, 'settings');
    }, {once: true});
  });
  expect(await navigateSettings(page, 'close')).toBe(true);
  await expect.poll(() => page.evaluate(() => window.iphone.reopened)).toBe(true);
  await expect.poll(() => settingsNavigation(page)).toMatchObject({page: 'overview'});
  expect(await navigateSettings(page, 'data')).toBe(true);
  await expect(page.getByRole('tabpanel', {name: 'Data', exact: true})).toBeVisible();
});

test('Settings keeps its web navigation when the host does not request native navigation', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page, {settingsNavigationV1: false});
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => page.evaluate(() => window.iphone.sidebar?.account)).toBe('123');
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
  await expect.poll(() => page.evaluate(() => window.iphone.sidebar?.account)).toBe('123');
  expect(await performSidebar(page, 'settings')).toBe(true);
  const panel = () => page.evaluate(() => window.iphone.panel?.data);
  const snapshot = () => page.evaluate(() => window.iphone.devices);
  const perform = (token, id) => page.evaluate(([t, a]) => window.consoleSettingsDevicesV1?.perform(t, a) ?? false, [token, id]);
  const section = name => navigateSettings(page, name);
  await expect.poll(() => settingsNavigation(page)).toMatchObject({page: 'overview'});
  expect(await section('remote')).toBe(true);
  await expect.poll(snapshot).toMatchObject({refresh: {enabled: true}, devices: [{id: 'device-a'}]});
  // The legacy form reader and its simulated button clicks have no targets.
  await page.locator('#settings-panel-remote .form-section').evaluate(form => {
    form.classList.remove('form-section');
    form.addEventListener('click', event => event.stopImmediatePropagation(), true);
  });
  const first = await snapshot();
  devices.push({id: 'standby', name: 'Office Mac', online: false});
  expect(await perform(first.token, first.refresh.id)).toBe(true);
  await expect.poll(snapshot).toMatchObject({devices: [{id: 'device-a'}, {id: 'standby', status: 'Offline'}]});
  expect(await perform(first.token, first.devices[0].remove.id)).toBe(false);
  const both = await snapshot();
  expect(await page.evaluate(form => {
    const opened = window.consoleSettingsDevicesV1.perform(form.token, form.add.id);
    window.consoleSettingsNavigationV1.perform(window.iphone.settingsNavigation.token, 'back');
    window.consoleSettingsDevicesV1.perform(form.token, form.devices[1].remove.id);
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
  await expect.poll(panel).toMatchObject({nativeDevices: true, section: 'remote'});
  expect(await page.evaluate(form => {
    const switched = window.consoleSettingsNavigationV1.perform(window.iphone.settingsNavigation.token, 'general');
    window.consoleSettingsDevicesV1.perform(form.token, form.devices[1].remove.id);
    return switched;
  }, resumed)).toBe(true);
  await expect.poll(snapshot).toBeNull();
  expect(await perform(resumed.token, resumed.refresh.id)).toBe(false);
  await expect.poll(panel).toMatchObject({section: 'general'});
  expect(await section('remote')).toBe(true);
  await expect.poll(snapshot).toMatchObject({devices: [{id: 'device-a'}, {id: 'standby'}]});
  const returned = await snapshot();
  expect(await perform(returned.token, returned.devices[1].remove.id)).toBe(true);
  await expect.poll(() => removed).toEqual(['standby']);
  await expect.poll(snapshot).toMatchObject({devices: [{id: 'device-a'}]});
});

async function openAndroidSettings(page) {
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => page.evaluate(() => window.androidCatalog?.tools.some(tool => tool.id === 'settings'))).toBe(true);
  expect(await page.evaluate(() => window.__openseekNavAction('tool', 'settings'))).toBe(true);
  const panel = () => page.evaluate(() => window.androidPanel?.data);
  await expect.poll(panel).toMatchObject({sections: expect.any(Array)});
  return panel;
}

async function openAndroidSettingsSection(page, section) {
  const panel = await openAndroidSettings(page);
  const tab = (await panel()).sections.find(tab => tab.sourceID === 'settings-tab-' + section);
  expect(await page.evaluate(id => window.__openseekSettingsAction(id), tab.id)).toBe(true);
  return panel;
}

test('Android opens the device form with its existing Settings channel', { tag: '@webkit-layout' }, async ({ page }) => {
  await installAndroidConsole(page);
  const panel = await openAndroidSettingsSection(page, 'remote');
  expect(await page.evaluate(() => typeof window.consoleSettingsNavigationV1)).toBe('undefined');
  await expect.poll(panel).toMatchObject({rows: expect.arrayContaining([expect.objectContaining({title: 'Test Mac'})])});
  const row = (await panel()).rows.find(row => row.title === 'Test Mac');
  expect(await page.evaluate(() => typeof window.consoleSettingsDevicesV1)).toBe('undefined');
  expect(await page.evaluate(id => window.__openseekSettingsAction(id), row.controls[0].id)).toBe(true);
  await expect(page.getByRole('dialog', {name: 'Remove', exact: true})).toBeVisible();
});

test('Android can opt into Settings navigation from a direct section entry', { tag: '@webkit-layout' }, async ({ page }) => {
  await installAndroidConsole(page);
  await page.addInitScript(() => {
    window.openseekAndroidSettingsNavigationV1 = {postMessage(raw) { window.androidSettingsNavigation = JSON.parse(raw); }};
  });
  await openAndroidSettings(page);
  const navigation = () => page.evaluate(() => window.androidSettingsNavigation);
  await expect.poll(navigation).toMatchObject({page: 'general'});
  const direct = await navigation();
  expect(await page.evaluate(token => window.consoleSettingsNavigationV1.perform(token, 'back'), direct.token)).toBe(true);
  await expect.poll(navigation).toMatchObject({page: 'overview'});
  const home = await navigation();
  expect(await page.evaluate(token => window.consoleSettingsNavigationV1.perform(token, 'close'), home.token)).toBe(true);
  await expect(page.getByRole('dialog', {name: 'Settings', exact: true})).toBeHidden();
  await expect.poll(navigation).toBeNull();
});

test('Android can opt into the shared device settings actions', { tag: '@webkit-layout' }, async ({ page }) => {
  await installAndroidConsole(page, {settingsDevicesV1: true});
  await openAndroidSettingsSection(page, 'remote');
  const snapshot = () => page.evaluate(() => window.androidDevices);
  await expect.poll(snapshot).toMatchObject({devices: [expect.objectContaining({name: 'Test Mac'})]});
  const form = await snapshot();
  expect(await page.evaluate(({token, devices}) => window.consoleSettingsDevicesV1.perform(token, devices[0].remove.id), form)).toBe(true);
  await expect(page.getByRole('dialog', {name: 'Remove', exact: true})).toContainText('Test Mac');
  await expect.poll(snapshot).toBeNull();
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

test('Android can reconnect an MCP server through its current Settings channel', { tag: '@webkit-layout' }, async ({ page }) => {
  await installAndroidConsole(page);
  const requests = await installMCPFixture(page);
  const panel = await openAndroidSettingsSection(page, 'connectors');
  await expect.poll(panel).toMatchObject({hosted: false, rows: [
    expect.objectContaining({title: 'Notes'}), expect.objectContaining({title: 'Notes'}),
  ]});
  expect(await page.evaluate(() => typeof window.consoleSettingsMCPV1)).toBe('undefined');
  const button = (await panel()).rows[0].controls.find(control => control.label === 'Reconnect');
  expect(await page.evaluate(id => window.__openseekSettingsAction(id), button.id)).toBe(true);
  await expect.poll(() => requests.some(request => request.op === 'connect' && request.id === 'notes')).toBe(true);
  await expect.poll(async () => (await panel()).rows.flatMap(row => row.statuses))
    .toContainEqual({kind: 'code', text: 'NOTES-42'});
});

test('shared MCP actions use the displayed server and authorization attempt', { tag: '@webkit-layout' }, async ({ page }) => {
  await installAndroidConsole(page);
  await page.addInitScript(() => {
    window.openseekAndroidSettingsMCPV1 = {postMessage(raw) {
      const message = JSON.parse(raw);
      if (message?.event === 'openAuthorization') window.providerLink = message;
      else window.androidMCP = message;
    }};
  });
  const requests = await installMCPFixture(page);
  const panel = await openAndroidSettingsSection(page, 'connectors');
  const snapshot = () => page.evaluate(() => window.androidMCP);
  const perform = (owner, id) => page.evaluate(([token, id]) =>
    window.consoleSettingsMCPV1?.perform(token, id) ?? false, [owner.token, id]);
  await expect.poll(snapshot).toMatchObject({form: {rows: [{id: 'server:notes'}, {id: 'server:second:notes'}]}});
  const initial = await snapshot();
  const connect = initial.form.rows[1].controls[0].id;
  expect(await perform(initial, connect)).toBe(true);
  await expect.poll(async () => (await snapshot()).form.rows.at(-1).statuses).toContainEqual({kind: 'code', text: 'NOTES-42'});
  expect(requests.filter(r => r.op === 'connect').map(r => r.id)).toEqual(['second:notes']);
  const waiting = await snapshot();
  const [link, cancel] = waiting.form.rows.at(-1).controls;
  expect(await perform(initial, connect)).toBe(false);
  expect(await perform(waiting, waiting.form.refresh.id)).toBe(false);
  await expect.poll(() => requests.find(r => r.op === 'poll')).toEqual({op: 'poll', id: 'second:notes', attempt: 'grant-1'});
  expect(await perform(waiting, link.id)).toBe(true);
  await expect.poll(() => page.evaluate(() => window.providerLink)).toEqual({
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
  const close = (await panel()).close;
  expect(await page.evaluate(id => window.__openseekSettingsAction(id), close)).toBe(true);
  await expect.poll(snapshot).toBeNull();
  expect(await perform(beforeRefresh, connect)).toBe(false);
});

test('native Skills actions operate only on the current list or detail', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  const snapshot = () => page.evaluate(() => window.iphone.skills);
  const act = (token, id) => page.evaluate(([token, id]) => window.consoleSkillsV1.perform(token, id), [token, id]);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => page.evaluate(() => window.iphone.sidebar?.account)).toBe('123');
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
    window.consoleSkillsV1.perform(token, 'close');
  }, list);
  await expect.poll(snapshot).toMatchObject({list: null});
  const detail = (await snapshot()).token;
  expect(await act(list, 'close')).toBe(false);
  expect(await act(detail, 'refresh')).toBe(false);
  await expect(page.locator('#skill-detail-dialog')).toContainText('typst');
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
  // Reopen as soon as the browser releases the dialog. Its queued close
  // event still belongs to the previous presentation.
  expect(await page.evaluate(token => {
    const dialog = document.getElementById('skills-dialog');
    return new Promise(resolve => {
      const observer = new MutationObserver(() => {
        if (dialog.open) return;
        observer.disconnect();
        resolve(window.consoleSidebarV1.perform(window.iphone.sidebar.account, 'skills'));
      });
      observer.observe(dialog, {attributes: true, attributeFilter: ['open']});
      if (!window.consoleSkillsV1.perform(token, 'close')) {
        observer.disconnect();
        resolve(false);
      }
    });
  }, returned)).toBe(true);
  await expect.poll(snapshot).toMatchObject({list: {canRefresh: true}});
  expect(await act(returned, 'close')).toBe(false);
  await expect(page.getByRole('dialog', {name: 'Skills', exact: true})).toBeVisible();
  await page.keyboard.press('Escape');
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
  const toolbar = () => page.evaluate(() => window.iphone.skills);
  const act = (token, id) => page.evaluate(([token, id]) => window.consoleSkillsV1?.perform(token, id) ?? false, [token, id]);
  const installed = page.getByRole('tabpanel', {name: 'Installed', exact: true});
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  await expect(page.locator('[data-ios-native-menu]')).toBeAttached();
  await openHeaderPanel(page);
  await page.locator('.dock-launcher').getByRole('button', {name: /GitHub/}).click();
  let originalToken;
  try {
    await page.getByRole('button', {name: 'Check out PR #42 locally'}).click();
    await page.getByRole('button', {name: 'Hide panel', exact: true}).click();
    await expect(page.locator('[data-ios-native-menu]')).toBeAttached();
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

test('Android with its existing Skills toolbar can browse the installed library', { tag: '@webkit-layout' }, async ({ page }) => {
  await installAndroidConsole(page);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(() => page.evaluate(() => window.androidCatalog?.tools.some(tool => tool.id === 'skills'))).toBe(true);
  expect(await page.evaluate(() => window.__openseekNavAction('tool', 'skills'))).toBe(true);
  const panel = () => page.evaluate(() => window.androidPanel);
  await expect.poll(panel).toMatchObject({mode: 'list', data: {tabs: [{selected: true}, {selected: false}]}});
  expect(await page.evaluate(() => window.__openseekSkillsAction(window.androidPanel.data.tabs[1].id))).toBe(true);
  await expect(page.getByRole('tabpanel').getByRole('button', {name: 'typst'})).toBeVisible();
  expect(await page.evaluate(() => window.__openseekSkillsAction(window.androidPanel.data.close.id))).toBe(true);
  await expect(page.locator('#skills-dialog')).toBeHidden();
});

test('a host using the Android Skills channel can act only on the selected library', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installAndroidConsole(page);
  await page.addInitScript(() => {
    window.openseekAndroidSkillsV1 = {postMessage(json) { window.androidSkills = JSON.parse(json); }};
  });
  cloud.device.installedSkills = [{
    id: 'local-notes', name: 'local-notes', description: 'Device notes.', source: '', builtin: false, enabled: true,
  }];
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  await expect.poll(() => page.evaluate(() => window.androidCatalog?.tools.some(tool => tool.id === 'skills'))).toBe(true);
  expect(await page.evaluate(() => window.__openseekNavAction('tool', 'skills'))).toBe(true);
  const snapshot = () => page.evaluate(() => window.androidSkills);
  await expect.poll(snapshot).toMatchObject({list: {tabs: [{id: 'discover'}, {id: 'installed', count: 1}]}});
  const device = (await snapshot()).token;
  const act = (token, id) => page.evaluate(([token, id]) => window.consoleSkillsV1.perform(token, id), [token, id]);
  expect(await act(device, 'installed')).toBe(true);
  await expect(page.getByRole('tabpanel').getByRole('button', {name: 'local-notes'})).toBeVisible();
  await page.getByRole('combobox', {name: 'Library', exact: true}).click();
  await page.getByRole('option', {name: 'Cloud', exact: true}).click();
  await expect(page.getByRole('tabpanel').getByRole('button', {name: 'typst'})).toBeVisible();
  expect(await act(device, 'close')).toBe(false);
  expect(await act((await snapshot()).token, 'close')).toBe(true);
  await expect(page.locator('#skills-dialog')).toBeHidden();
});

test('Android sidebar V1 retries Cloud history and rejects shortcuts from a signed-out account', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.listOffline = true;
  await cloud.install();
  await page.addInitScript(() => {
    Object.defineProperty(navigator, 'userAgent', {value: navigator.userAgent + ' SeekMoonAndroid/0.1.0'});
    window.openseekAndroidSidebarV1 = {postMessage(raw) {
      const message = JSON.parse(raw);
      if (message.event === 'state') window.sidebarCatalog = message.data;
      if (message.event === 'open') window.openedSidebar = message.account;
    }};
  });
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  const catalog = () => page.evaluate(() => window.sidebarCatalog);
  const act = (account, action) =>
    page.evaluate(([owner, id]) => window.consoleSidebarV1.perform(owner, id), [account, action]);
  await expect.poll(catalog).toMatchObject({account: '123', canRetry: true, notice: expect.any(String)});
  await page.locator('aside').evaluate(sidebar => sidebar.remove());
  await page.locator('#native-sidebar-toggle').click();
  await expect.poll(() => page.evaluate(() => window.openedSidebar)).toBe('123');
  cloud.listOffline = false;
  const pending = Promise.withResolvers();
  cloud.pauseList = pending.promise;
  try {
    expect(await act('123', 'retry')).toBe(true);
    await expect.poll(catalog).toMatchObject({canRetry: false, notice: expect.any(String)});
    expect(await act('123', 'retry')).toBe(false);
  } finally { pending.resolve(); }
  await expect.poll(catalog).toMatchObject({canRetry: false, notice: null});
  expect(await act('123', 'scheduled')).toBe(true);
  await expect(page.getByRole('heading', {name: 'Scheduled tasks'})).toBeVisible();
  expect(await act('123', 'settings')).toBe(true);
  const account = page.getByRole('region', {name: 'MoonBit 365 account', exact: true});
  await account.getByRole('button', {name: 'Sign out', exact: true}).click();
  await expect.poll(catalog).toBeNull();
  expect(await act('123', 'settings')).toBe(false);
  cloud.userId = '789';
  await account.getByRole('button', {name: 'Sign in', exact: true}).click();
  // Sign-in replaces the document. Wait across the redirect for the new account's state.
  await page.waitForFunction(id => window.sidebarCatalog?.account === id, cloud.userId);
  expect(await act('123', 'newCloud')).toBe(false);
  expect(await act('789', 'newCloud')).toBe(true);
});

test('iPhone native edits and actions reach only the mounted Cloud draft', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  cloud.manualTasks = true;
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const state = () => page.evaluate(() => window.iphone.composer?.data);
  const act = (token, action, payload) => page.evaluate(([t, a, p]) => window.consoleComposerV1.perform(t, a, p),
    [token, action, {revision: 1, ...payload}]);
  await expect.poll(state).toMatchObject({disabled: false, text: ''});
  const {token} = await state();
  const text = '第一行 🌙\nSecond line';
  const edit = {revision: 1, text};
  const dialog = page.getByRole('dialog');
  expect(await performSidebar(page, 'settings')).toBe(true);
  await expect(dialog).toBeVisible();
  expect(await act(token, 'edit', edit)).toBe(true);
  expect(await act(token, 'send', {intent: 'send', text})).toBe(false);
  await expect.poll(() => page.evaluate(() => window.iphone.panel?.mode)).toBe('settings');
  expect(await navigateSettings(page, 'close')).toBe(true);
  await expect(dialog).toBeHidden();
  await expect.poll(state).toMatchObject({text, actions: expect.arrayContaining([{id: 'send', intent: 'send', label: 'Send', enabled: true}])});
  // The native renderer owns these controls. Opening, editing and sending a
  // draft must work when the web composer renders only its supplementary UI.
  await expect(page.locator('.composer textarea, .composer #send')).toHaveCount(0);
  expect(await act(token, 'edit', {...edit, text: 'late UIKit echo'})).toBe(false);
  expect(await act(token, 'send', {intent: 'send', revision: 0, text})).toBe(false);
  expect(await act(token, 'send', {intent: 'queue', text})).toBe(false);
  expect(await act(token, 'send', {intent: 'send', text})).toBe(true);
  await expect.poll(() => cloud.postCount).toBe(1);
  expect(cloud.histories.get(sessionA).messages.find(message => message.kind === 'user').data.content).toBe(text);
  await expect.poll(state).toMatchObject({text: '', actions: expect.arrayContaining([{id: 'stop', intent: 'stop', label: 'Stop', enabled: true}])});
  expect(await act(token, 'stop', {intent: 'stop', text: ''})).toBe(true);
  await expect.poll(() => cloud.controlState(sessionA).data.status).toBe('stopping');
  expect(await performSidebar(page, 'newCloud')).toBe(true);
  await expect.poll(state).toMatchObject({token: expect.not.stringMatching(token), text: ''});
  expect(await act(token, 'edit', {...edit, revision: 2})).toBe(false);
  expect(await act(token, 'send', {intent: 'send', text})).toBe(false);
  await expect.poll(state).toMatchObject({text: '', revision: 0});
  expect(cloud.postCount).toBe(1);
});

test('iPhone commits the last IME text to A once when switching immediately back to B', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  cloud.manualTasks = true;
  await page.goto(authOrigin + '/cloud/session/' + sessionB);
  const state = () => page.evaluate(() => window.iphone.composer?.data);
  await expect.poll(state).toMatchObject({ disabled: false, text: '' });
  const draftB = 'B 自己的草稿';
  const tokenB = (await state()).token;
  await page.evaluate(([token, text]) => window.consoleComposerV1.perform(token, 'edit', { revision: 1, text }), [tokenB, draftB]);
  await expect.poll(state).toMatchObject({ text: draftB, revision: 1 });
  expect(await page.evaluate(id => window.consoleCloudHistoryV1.open('123', id), sessionA)).toBe(true);
  await expect.poll(state).toMatchObject({ token: expect.not.stringMatching(tokenB), disabled: false, text: '' });
  const tokenA = (await state()).token;
  const finalText = '明天一起看月亮 🌙';
  const result = await page.evaluate(async ({ token, text, next }) => {
    const { perform } = window.consoleComposerV1;
    await perform(token, 'edit', { revision: 1, text: '明天一起看 yue' });
    // UIKit can commit its marked range before the final edit callback is delivered.
    const sent = await perform(token, 'send', { revision: 2, text, intent: 'send' });
    const switched = window.consoleCloudHistoryV1.open('123', next);
    return { sent, switched };
  }, { token: tokenA, text: finalText, next: sessionB });
  expect(result).toEqual({ sent: true, switched: true });
  await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionB);
  await expect.poll(state).toMatchObject({ text: draftB, revision: 0 });
  const late = await page.evaluate(async ({ token, text }) => {
    const { perform } = window.consoleComposerV1;
    return [await perform(token, 'edit', { revision: 3, text }),
      await perform(token, 'send', { revision: 2, text, intent: 'send' })];
  }, { token: tokenA, text: finalText });
  expect(late).toEqual([false, false]);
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
  const current = () => page.evaluate(() => window.iphone.composer?.data);
  await expect.poll(current).toMatchObject({disabled: false, actions: expect.arrayContaining([expect.objectContaining({id: 'attach'})])});
  const {token} = await current();
  const image = {name: 'sample.png', type: 'image/png', base64: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aCfoAAAAASUVORK5CYII='};
  expect(await page.evaluate(([t, file]) => window.consoleComposerV1.perform(t, 'paste', file), [token, image])).toBe(true);
  await expect(page.locator('.composer-image img')).toBeVisible();
  const text = '检查这张图';
  expect(await page.evaluate(([t, text]) => window.consoleComposerV1.perform(t, 'edit', {text, revision: 1}), [token, text])).toBe(true);
  expect(await page.evaluate(([t, text]) => window.consoleComposerV1.perform(t, 'key', {text, revision: 1, key: 'Enter'}), [token, text])).toBe(true);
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
  expect(await page.evaluate(({token, revision, text}) => window.consoleComposerV1.perform(token, 'send', {
    text, revision, intent: 'send',
  }), editor)).toBe(true);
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
  const state = () => page.evaluate(() => window.iphone.composer?.data);
  const perform = (token, action, args) => page.evaluate(([t, a, p]) => window.consoleComposerV1.perform(t, a, p), [token, action, args]);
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
  await expect.poll(() => page.evaluate(() => window.iphone.sidebar?.canCreate)).toBe(true);
  await performSidebar(page, 'newCloud');
  const state = () => page.evaluate(() => window.iphone.composer?.data);
  await expect.poll(state).toMatchObject({disabled: false, text: ''});
  const {token} = await state();
  const text = 'Keep one copy of this turn';
  const command = (action, args) => page.evaluate(([t, a, p]) => window.consoleComposerV1.perform(t, a, p), [token, action, {text, revision: 1, ...args}]);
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
  const state = () => page.evaluate(() => window.iphone.composer?.data);
  const open = id => page.evaluate(id => window.consoleCloudHistoryV1.open('123', id), id);
  const bubbles = page.locator('#transcript .msg.user').filter({hasText: text});
  await expect(bubbles).toHaveCount(1);
  await expect.poll(state).toMatchObject({disabled: false, token: expect.any(String)});
  const history = Promise.withResolvers();
  cloud.pauseHistory = history.promise;
  try {
    const {token} = await state();
    expect(await page.evaluate(async ({token, text}) => {
      const {perform} = window.consoleComposerV1;
      await perform(token, 'edit', {revision: 1, text});
      return perform(token, 'send', {intent: 'send', revision: 1, text});
    }, {token, text})).toBe(true);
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

for (const [platform, install] of [
  ['iPhone', installIPhoneConsole],
  ['Android with the V1 channel', page => installAndroidConsole(page, {workspacesV1: true})],
]) {
  test(`${platform} opens remote project history and starts a chat without web workspace controls`, { tag: '@webkit-layout' }, async ({ page }) => {
    const cloud = await install(page);
    await page.addInitScript(() => {
      localStorage.setItem('openseek.work_sidebar_layout', 'recent');
      new MutationObserver(() => {
        for (const node of document.querySelectorAll('aside .workspace-row, #ios-refresh-devices')) node.remove();
      }).observe(document, { childList: true, subtree: true });
    });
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
    const remote = () => page.evaluate(() => window.workspaceSnapshot);
    const act = (action, id, session) => page.evaluate(([action, id, session]) => window.consoleWorkspacesV1[action](id, session), [action, id, session]);
    await expect.poll(remote).toMatchObject({
      devices: [
        { id: 'remote.device-a', name: 'Lab Mac', hostname: 'east.local', online: true },
        { id: 'remote.device-b', name: 'Lab Mac', hostname: 'west.local', online: true },
        { id: 'remote.offline', online: false },
      ],
      inWorkspace: false,
      projects: expect.arrayContaining([
        expect.objectContaining({ id: { account: '123', channel: 'remote.device-a', root: '/workspace' }, hasMore: true }),
        expect.objectContaining({ id: { account: '123', channel: 'remote.device-b', root: '/workspace' }, chats: [expect.objectContaining({ title: 'Other Mac chat' })] }),
      ]),
      loading: false,
    });
    await expect(page.locator('aside .workspace-row')).toHaveCount(0);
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
}

test('Android without the workspace channel opens projects and refreshes devices', { tag: '@webkit-layout' }, async ({ page }) => {
  await installAndroidConsole(page);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const projects = () => page.evaluate(() => window.androidCatalog?.remote?.projects);
  await expect.poll(projects).toMatchObject([{channel: 'remote.device-a', canCreate: true}]);
  expect(await page.evaluate(() => typeof window.consoleWorkspacesV1)).toBe('undefined');
  const [project] = await projects();
  expect(await page.evaluate(id => window.__openseekNavAction('newWork', id), project.id)).toBe(true);
  await expect(page).toHaveURL(/\/device\/device-a\/chat/);
  const roster = page.waitForRequest(request => new URL(request.url()).pathname === '/v2/devices');
  expect(await page.evaluate(() => window.__openseekRefreshWorkspaces('refresh-from-drawer'))).toBe(true);
  await roster;
});

test('iPhone workspaces distinguish a pending or failed project read from an empty result', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  const list = Promise.withResolvers();
  cloud.device.onRpc('workspace.list', () => list.promise);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const remote = () => page.evaluate(() => window.workspaceSnapshot);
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
  await page.evaluate(() => window.consoleWorkspacesV1.refreshDevices(window.workspaceSnapshot.account));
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
  const remote = () => page.evaluate(() => window.workspaceSnapshot);
  await expect.poll(remote).toMatchObject({projects: [{chats: [{session: 'session-1'}]}]});
  const [original] = (await remote()).projects;

  cloud.device.connectionAvailable = false;
  await cloud.device.socket.close({code: 1001, reason: 'fixture offline'});
  online = false;
  await page.evaluate(() => window.consoleWorkspacesV1.refreshDevices(window.workspaceSnapshot.account));
  await expect.poll(remote).toMatchObject({devices: [{online: false}], projects: []});

  // Only the host comes back. Its next project list includes a new workspace.
  cloud.device.workspaces.push('/after-reconnect');
  cloud.device.connectionAvailable = true;
  const returned = {...original.id, root: '/after-reconnect'};
  await expect.poll(remote).toMatchObject({
    devices: [{online: true, projectNotice: null}],
    projects: expect.arrayContaining([expect.objectContaining({id: returned, canCreate: true})]),
  });
  expect(await page.evaluate(({id, chats}) =>
    window.consoleWorkspacesV1.openConversation(id, chats[0].session), original)).toBe(true);
  await expect(page).toHaveURL(/\/device\/device-a\/chat\/session\/session-1/);
  expect(await page.evaluate(id => window.consoleWorkspacesV1.newConversation(id), returned)).toBe(true);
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
  const remote = () => page.evaluate(() => window.workspaceSnapshot);
  const refresh = () => page.evaluate(() => window.consoleWorkspacesV1.refreshDevices(window.workspaceSnapshot.account));
  await expect.poll(remote).toMatchObject({devices: [{online: false}], projects: [], loading: false});
  const before = requests;
  expect(await page.evaluate(() => window.consoleWorkspacesV1.refreshDevices('old-account'))).toBe(false);
  online = true;
  cloud.device.hostProtocol = supported - 1;
  pending = Promise.withResolvers();
  expect(await page.evaluate(() => {
    const first = window.consoleWorkspacesV1.refreshDevices(window.workspaceSnapshot.account);
    window.refreshFinished = false;
    first.then(() => { window.refreshFinished = true; });
    return first === window.consoleWorkspacesV1.refreshDevices(window.workspaceSnapshot.account);
  })).toBe(true);
  await expect.poll(() => requests).toBe(before + 1);
  await expect.poll(remote).toMatchObject({loading: true, devices: [{id: 'remote.device-a'}]});
  expect(await page.evaluate(() => window.refreshFinished)).toBe(false);
  pending.resolve();
  pending = null;
  await expect.poll(() => page.evaluate(() => window.refreshFinished)).toBe(true);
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

  const project = (await remote()).projects[0].id;
  rosterStatus = 401;
  expect(await refresh()).toBe(false);
  await expect.poll(remote).toBeNull();
  expect(await page.evaluate(id => window.consoleWorkspacesV1.newConversation(id), project)).toBe(false);
});

test('iPhone imports a Cloud conversation from JSON and shares a workspace file', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect(page.locator('[data-ios-native-menu]')).toBeAttached();
  await page.locator('aside').evaluate(sidebar => sidebar.remove());
  expect(await performSidebar(page, 'importCloud')).toBe(true);
  const dialog = page.locator('#session-import-dialog:modal');
  const chooser = page.waitForEvent('filechooser');
  await dialog.getByRole('button', {name: 'Import JSON file'}).click();
  await (await chooser).setFiles({name:'conversation.json', mimeType:'application/json', buffer:Buffer.from('{"example":"chat"}')});
  await expect(dialog).toHaveCount(0);
  await expect.poll(() => page.evaluate(id => window.cloudSessionStreams.has(id), importedSession)).toBe(true);

  const shareUrl = authOrigin + '/v1/shares/sh_note';
  cloud.device.directoryEntries['/workspace'] = [{ name: 'note.txt', is_dir: false }];
  cloud.device.workingFiles['note.txt'] = 'Shared note';
  await page.route(authOrigin + '/v2/shares/upload-grants', route => route.fulfill({
    status: 201, json: { upload_token: 'sug_fixture', expires_in: 600 },
  }));
  cloud.device.mockRpc({ 'fs.share_file': { status: 'shared', url: shareUrl } });
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  await expect(page.locator('[data-ios-native-menu]')).toBeAttached();
  await openHeaderPanel(page);
  await page.locator('.dock-launcher').getByRole('button', {name:/^Files /}).click();
  await page.getByRole('treeitem', {name: 'note.txt', exact: true}).click();
  await page.locator('.viewer-breadcrumb').getByRole('button', {name: 'Share', exact: true}).click();
  const share = page.getByRole('dialog', {name: 'Share file', exact: true});
  await expect(share).toBeVisible();
  const shareLink = share.getByRole('textbox', {name: 'Share link'});
  await expect(shareLink).toHaveValue(shareUrl);
  await expect(shareLink).toHaveJSProperty('readOnly', true);
});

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
