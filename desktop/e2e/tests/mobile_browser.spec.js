import { test, expect } from './support/test.js';
import { readFile } from 'node:fs/promises';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { CloudHarness, authOrigin, importedSession, sessionA } from './support/cloud_harness.js';

// Exercise the browser packager's normal HTML, CSS and frontend bundle.
// Only the remote account and host responses contain fixture data.
async function installConsole(page) {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  return app;
}

async function assertFits(page) {
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
}

test.use({ viewport: { width: 393, height: 851 }, isMobile: true, hasTouch: true });

async function installIPhoneConsole(page) {
  const shell = new URL('../../../ios/MoonBit365/', import.meta.url);
  const [composer, surfaces, navigation, style] = await Promise.all(
    ['ConsoleComposer.js', 'ConsoleSurfaces.js', 'ConsoleNavigation.js', 'ConsoleMobile.css'].map(name => readFile(new URL(name, shell), 'utf8')),
  );
  const cloud = new CloudHarness(page);
  await cloud.install();
  // Supply the same app marker and WebKit message destination as the iPhone.
  await page.addInitScript({ content: `
    Object.defineProperty(navigator, 'userAgent', { value: navigator.userAgent + ' SeekMoonIOS/0.1.0' });
    window.iphone = {};
    window.webkit = { messageHandlers: { consoleNavigation: { postMessage(message) {
      window.iphone[message.event] = message;
      if (message.event === 'glass' && message.data.transfer)
        queueMicrotask(() => window.consoleGlassPrepared(message.data.transfer.token, true));
    } } } };
    document.addEventListener('DOMContentLoaded', () => {
      const mobile = {style: ${JSON.stringify(style)}, nativeMenu: true, nativeComposer: true, hostedGlass: true};
      ${composer}
      ${surfaces}
      ${navigation}
    }, { once: true });
  ` });
  return cloud;
}

test('bundled iPhone drawer and composer follow the shared console in both orientations', { tag: '@webkit-layout' }, async ({ page }) => {
  await installIPhoneConsole(page);
  await page.goto(authOrigin + '/cloud');
  const act = (action, id = '') => page.evaluate(([a, i]) => window.consoleNavigationAction(a, i), [action, id]);
  for (const viewport of [{ width: 393, height: 851 }, { width: 851, height: 393 }]) {
    await page.setViewportSize(viewport);
    await expect(page.locator('[data-ios-native-menu]')).toBeAttached();
    await expect.poll(() => page.evaluate(() => window.iphone.update?.data)).toMatchObject({
      account: 'octocat', canCreate: true, canImport: true,
      tools: expect.arrayContaining([{id: 'skills', title: expect.any(String), enabled: true},
        {id: 'settings', title: expect.any(String), enabled: true}]),
    });
    expect(await act('newCloud')).toBe(true);
    await expect.poll(() => page.evaluate(() => window.iphone.composer?.data?.disabled)).toBe(false);
    await expect(page.locator('#task')).toBeHidden();
    await assertFits(page);
  }
  expect(await act('tool', 'skills')).toBe(true);
  await expect(page.locator('html')).toHaveAttribute('data-ios-skills-bar', 'list');
  const panel = () => page.evaluate(() => window.iphone.panel);
  await expect.poll(panel).toMatchObject({mode: 'list'});
  expect(await page.evaluate(() => window.consoleSkillsAction(window.iphone.panel.data.close.id))).toBe(true);
  await expect(page.locator('#management-dialog')).toBeHidden();
  await expect.poll(panel).toMatchObject({mode: null, data: null});
  await expect(page.locator('[data-ios-native-menu]')).toBeAttached();
  expect(await act('tool', 'settings')).toBe(true);
  await expect.poll(panel).toMatchObject({
    mode: 'settings',
    data: {overview: true, hosted: false, section: 'settings-panel-account', identity: {name: 'octocat'}},
  });
});

test('iPhone native edits and actions reach only the mounted Cloud draft', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  cloud.manualTasks = true;
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const state = () => page.evaluate(() => window.iphone.composer?.data);
  const act = (token, action, payload) => page.evaluate(([t, a, p]) => window.consoleComposerAction(t, a, p), [token, action, payload]);
  await expect.poll(state).toMatchObject({disabled: false, text: ''});
  const {token} = await state();
  const text = '第一行 🌙\nSecond line';
  const edit = {revision: 1, text, start: text.length, end: text.length, composing: false};
  const dialog = page.getByRole('dialog');
  expect(await page.evaluate(() => window.consoleNavigationAction('tool', 'settings'))).toBe(true);
  await expect(dialog).toBeVisible();
  expect(await act(token, 'edit', edit)).toBe(true);
  expect(await act(token, 'send', {label: 'Send', text})).toBe(false);
  await expect.poll(() => page.evaluate(() => window.iphone.panel?.mode)).toBe('settings');
  expect(await page.evaluate(() => window.consoleSettingsAction(window.iphone.panel.data.close))).toBe(true);
  await expect(dialog).toBeHidden();
  await expect.poll(state).toMatchObject({text, actions: expect.arrayContaining([{id: 'send', label: 'Send', enabled: true}])});
  expect(await act(token, 'send', {label: 'Send', text})).toBe(true);
  await expect.poll(() => cloud.postCount).toBe(1);
  expect(cloud.histories.get(sessionA).messages.find(message => message.kind === 'user').data.content).toBe(text);
  await expect.poll(state).toMatchObject({text: '', actions: expect.arrayContaining([{id: 'stop', label: 'Stop', enabled: true}])});
  expect(await act(token, 'stop', {label: 'Stop', text: ''})).toBe(true);
  await expect.poll(() => cloud.controlState(sessionA).data.status).toBe('stopping');
  expect(await page.evaluate(() => window.consoleNavigationAction('newCloud', ''))).toBe(true);
  await expect.poll(state).toMatchObject({token: expect.not.stringMatching(token), text: ''});
  expect(await act(token, 'edit', {...edit, revision: 2})).toBe(false);
  expect(await act(token, 'send', {label: 'Send', text})).toBe(false);
  await expect(page.locator('#task')).toHaveValue('');
  expect(cloud.postCount).toBe(1);
});

test('iPhone passes pasted images and Return to the active workspace composer', {tag: '@webkit-layout'}, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  await page.goto(authOrigin + '/device/device-a/chat/session/session-1');
  const current = () => page.evaluate(() => window.iphone.composer?.data);
  await expect.poll(current).toMatchObject({disabled: false, actions: expect.arrayContaining([expect.objectContaining({id: 'attach'})])});
  const {token} = await current();
  const image = {name: 'sample.png', type: 'image/png', base64: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aCfoAAAAASUVORK5CYII='};
  expect(await page.evaluate(([t, file]) => window.consoleComposerAction(t, 'paste', file), [token, image])).toBe(true);
  await expect(page.locator('.composer-image img')).toBeVisible();
  const text = '检查这张图';
  const caret = {text, start: text.length, end: text.length};
  expect(await page.evaluate(([t, edit]) => window.consoleComposerAction(t, 'edit', edit), [token, {...caret, revision: 1}])).toBe(true);
  expect(await page.evaluate(([t, key]) => window.consoleComposerAction(t, 'key', key), [token, {...caret, key: 'Enter'}])).toBe(true);
  await expect.poll(() => cloud.device.requests.filter(r => r.method === 'agent.start').map(r => r.params)).toEqual([
    expect.objectContaining({task: text, images: ['data:image/png;base64,' + image.base64]}),
  ]);
});

test('iPhone remote projects keep device identities, project history and actions together', async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  // Native Workspaces still needs the project tree with Project focus saved.
  await page.addInitScript(() => localStorage.setItem('openseek.work_sidebar_layout', 'recent'));
  cloud.device.liveSessions = Array.from({ length: 9 }, (_, index) => ({
    id: 'session-' + (index + 1), title: 'First Mac chat ' + (index + 1), updated_at_ms: 10 - index,
  }));
  const thread = { id: 'project-codex-thread', cwd: '/workspace', projectRoot: '/workspace',
    preview: 'Codex project chat', updatedAt: 2, turns: [] };
  cloud.device.mockRpc({
    'codex.thread.list': request => ({ data: request.params?.archived ? [] : [thread] }),
    'codex.thread.history.read': () => ({ thread }),
  });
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
  const remote = () => page.evaluate(() => window.iphone.update?.data?.remote);
  const act = (action, id) => page.evaluate(([action, id]) => window.consoleNavigationAction(action, id), [action, id]);
  await expect.poll(remote).toMatchObject({
    devices: [
      { id: 'remote.device-a', name: 'Lab Mac', hostname: 'east.local', online: true },
      { id: 'remote.device-b', name: 'Lab Mac', hostname: 'west.local', online: true },
      { id: 'remote.offline', online: false },
    ],
    projects: expect.arrayContaining([
      expect.objectContaining({ channel: 'remote.device-a', hasMore: true }),
      expect.objectContaining({ channel: 'remote.device-b', chats: [expect.objectContaining({ title: 'Other Mac chat' })] }),
    ]),
    loading: false,
  });
  const catalog = await remote();
  const first = catalog.projects.find(p => p.channel === 'remote.device-a');
  const second = catalog.projects.find(p => p.channel === 'remote.device-b');
  expect(first.title).toBe(second.title);
  expect(first.id).not.toBe(second.id);
  expect(catalog.projects).toHaveLength(2);
  expect(JSON.stringify(catalog)).not.toContain('Cloud fixture');
  expect(await act('more', first.id)).toBe(true);
  await expect.poll(async () => (await remote()).projects.find(p => p.id === first.id)?.chats.length).toBe(9);
  expect(await act('chat', second.chats[0].id)).toBe(true);
  await expect(page).toHaveURL(/\/device\/device-b\/chat\/session\/session-1/);
  expect(await act('newWork', first.id)).toBe(true);
  await expect(page).toHaveURL(/\/device\/device-a\/chat(?!\/session)/);
  await expect(page.locator('#task')).toBeEditable();
  await page.goto(authOrigin + '/device/device-a/codex/new');
  const projectThread = async () => (await remote())?.projects
    .find(project => project.channel === 'remote.device-a')?.chats
    .find(chat => chat.title === thread.preview);
  await expect.poll(projectThread).toMatchObject({ channel: 'remote.device-a' });
  expect(await act('chat', (await projectThread()).id)).toBe(true);
  await expect(page).toHaveURL(/project-codex-thread/);

  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect.poll(async () => (await remote())?.projects.length).toBe(2);
  cloud.device.notify('agent.connected', { protocol: cloud.device.hostProtocol - 1 });
  await expect.poll(remote).toMatchObject({
    devices: [
      { id: 'remote.device-a', online: true, projectNotice: {kind: 'incompatible', text: 'Incompatible version'} },
      { id: 'remote.device-b', projectNotice: null },
      { id: 'remote.offline', projectNotice: null },
    ],
    projects: [{ channel: 'remote.device-b' }],
  });
});

test('iPhone publishes workspaces while the menu is covered and restores navigation after layout changes', { tag: ['@webkit-layout', '@motion'] }, async ({ page }) => {
  await installIPhoneConsole(page);
  await page.addInitScript(() => {
    document.addEventListener('DOMContentLoaded', () => {
      const cover = document.createElement('div');
      cover.id = 'navigation-cover';
      cover.style.cssText = 'position:fixed;inset:0;z-index:2147483647;transition:transform 200ms linear';
      document.body.append(cover);
    }, { once: true });
  });
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const update = () => page.evaluate(() => window.iphone.update);
  const cover = page.locator('#navigation-cover');
  await expect.poll(update).toMatchObject({
    data: {remote: {devices: [{id: 'remote.device-a'}], projects: [{channel: 'remote.device-a'}]}},
    menu: null, canSwipe: false,
  });

  await expect(page.locator('.sidebar-toggle')).toHaveCSS('visibility', 'visible');
  // Native bridge state must advance even when WebKit defers animation frames.
  await page.evaluate(() => {
    window.__restoreAnimationFrame = window.requestAnimationFrame;
    window.requestAnimationFrame = () => 0;
  });
  try {
    await cover.evaluate(e => { e.style.pointerEvents = 'none'; });
    await expect.poll(update).toMatchObject({menu: {covered: false}, canSwipe: true});
  } finally {
    await page.evaluate(() => {
      window.requestAnimationFrame = window.__restoreAnimationFrame;
      delete window.__restoreAnimationFrame;
    });
  }
  await cover.evaluate(e => { e.style.pointerEvents = 'auto'; });
  await expect.poll(update).toMatchObject({menu: null, canSwipe: false});
  await cover.evaluate(e => { e.style.transform = 'translateX(-100%)'; });
  await expect.poll(update).toMatchObject({menu: {covered: false}, canSwipe: true});
});

test('iPhone workspaces distinguish a pending or failed project read from an empty result', async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  const list = Promise.withResolvers();
  cloud.device.onRpc('workspace.list', () => list.promise);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  const remote = () => page.evaluate(() => window.iphone.update?.data?.remote);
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
  await page.evaluate(() => window.consoleRefreshWorkspaces());
  await expect.poll(remote).toMatchObject({devices: [{projectNotice: null}], projects: []});
});

test('iPhone workspace refresh picks up a restarted computer and rechecks a rejected handshake', async ({ page }) => {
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
  const remote = () => page.evaluate(() => window.iphone.update?.data?.remote);
  const refresh = () => page.evaluate(() => window.consoleRefreshWorkspaces());
  await expect.poll(remote).toMatchObject({devices: [{online: false}], projects: [], loading: false});
  const before = requests;
  online = true;
  cloud.device.hostProtocol = supported - 1;
  pending = Promise.withResolvers();
  expect(await page.evaluate(() => {
    const first = window.consoleRefreshWorkspaces();
    window.refreshFinished = false;
    first.then(() => { window.refreshFinished = true; });
    return first === window.consoleRefreshWorkspaces();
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
  await expect.poll(remote).toMatchObject({devices: [{projectNotice: null}], projects: [{channel: 'remote.device-a'}]});
  const connections = cloud.device.socketTickets.length;
  rosterStatus = 503;
  await refresh();
  await expect.poll(remote).toMatchObject({loading: false, error: expect.stringContaining('503'), projects: [{channel: 'remote.device-a'}]});
  rosterStatus = 200;
  await refresh();
  await expect.poll(remote).toMatchObject({error: null, devices: [{projectNotice: null}]});
  expect(cloud.device.socketTickets).toHaveLength(connections);
  await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionA);
});

test('iPhone Codex chats keep the navigation button without a title or connection bar', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  const thread = {
    id: 'phone-thread', name: 'Hello', cwd: '/workspace', projectRoot: '/workspace', updatedAt: 2,
    turns: [{ id: 'turn-1', status: 'completed', items: [
      { id: 'user-1', type: 'userMessage', content: [{ type: 'text', text: 'Hello' }] },
      { id: 'reply-1', type: 'agentMessage', text: 'Hi! What can I help you with?' },
    ] }],
  };
  cloud.device.mockRpc({
    'codex.thread.list': request => ({ data: request.params?.archived ? [] : [thread] }),
    'codex.thread.history.read': () => ({ thread }),
  });
  const topbar = page.locator('main > .codex-topbar');
  for (const path of ['new', 'thread/phone-thread']) {
    await page.goto(authOrigin + '/device/device-a/codex/' + path);
    await expect(page.locator('#task')).toBeEditable();
    await expect(topbar).toBeAttached();
    await expect(topbar).toBeHidden();
    await page.locator('.sidebar-toggle[data-ios-native-menu]').click();
    await expect.poll(() => page.evaluate(() => window.iphone.open?.data?.inWorkspace)).toBe(true);
  }
  await expect(topbar.locator('.topbar-title')).toHaveText('Hello');
  const transcript = page.locator('#transcript');
  await expect(transcript.getByText('Hello', { exact: true })).toBeVisible();
  await expect(transcript.getByText('Hi! What can I help you with?', { exact: true })).toBeVisible();
  await page.setViewportSize({ width: 851, height: 393 });
  await page.evaluate(() => document.documentElement.setAttribute('data-ios-opaque', ''));
  await expect(topbar).toBeHidden();
  await expect.poll(() => page.evaluate(() => window.iphone.update?.commands)).toContain('Show files');
  expect(await page.evaluate(() => window.consoleNavigationAction('header', 'Show files'))).toBe(true);
  await expect(page.locator('.content.panel-open .editor')).toBeVisible();
  await page.getByRole('button', { name: 'Hide panel', exact: true }).click();
  await expect(topbar).toBeHidden();
  await expect(page.locator('#task')).toBeEditable();
});

test('iPhone system pickers keep model groups and commit choices to the active composer', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  cloud.device.codexModels = [{ id: 'gpt-test', displayName: 'Codex fixture', isDefault: true }];
  await page.goto(authOrigin + '/device/device-a/chat');
  const model = page.getByRole('combobox', {name: 'Model', exact: true});
  await expect(model).toBeVisible();
  await expect(model.locator('optgroup[label="Codex"] option')).toHaveText('Codex fixture');
  await model.selectOption({label: 'Codex fixture'});
  await expect(page.locator('#task')).toHaveAttribute('placeholder', /Ask Codex/);
  const approval = page.getByRole('combobox', {name: 'Approval mode'});
  const choice = await approval.locator('option').filter({hasText: /Request approval/}).getAttribute('value');
  await approval.selectOption(choice);
  await expect(approval.locator('option:checked')).toHaveText(/Request approval/);
  await expect(approval.locator('..').locator('.composer-model-label')).toHaveText('Request approval');
  const full = await approval.locator('option').filter({hasText: /Full access/}).getAttribute('value');
  await approval.selectOption(full);
  const confirm = page.getByRole('dialog', {name: 'Enable full Codex access'});
  await expect(confirm).toBeVisible();
  await expect(approval).toHaveValue(choice);
  await confirm.getByRole('button', {name: 'Enable full access'}).click();
  await expect(approval).toHaveValue(full);
  await expect(page.locator('.composer [popover]:popover-open')).toHaveCount(0);
});

test('iPhone glass leaves the real import form and file toolbar interactive', { tag: '@webkit-layout' }, async ({ page }) => {
  const cloud = await installIPhoneConsole(page);
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect(page.locator('[data-ios-native-menu]')).toBeAttached();
  await page.evaluate(() => window.consoleNavigationAction('importCloud', ''));
  const dialog = page.locator('#session-import-dialog:modal');
  const root = page.locator('html');
  await expect(root).toHaveAttribute('data-ios-transfer-glass', 'shown');
  await expect(dialog).toHaveCSS('background-color', 'rgba(0, 0, 0, 0)');
  const link = dialog.getByRole('textbox');
  await link.fill(authOrigin + '/v1/shares/sh_fixture');
  await expect(root).not.toHaveAttribute('data-ios-transfer-glass', /.+/);
  await page.evaluate(() => window.consoleTransferKeyboard(false, true));
  await expect(root).toHaveAttribute('data-ios-transfer-glass', 'shown');
  expect(await link.evaluate(e => parseFloat(getComputedStyle(e).fontSize))).toBeGreaterThanOrEqual(16);
  await expect(dialog.getByRole('button', {name: 'Import link'})).toBeEnabled();
  const chooser = page.waitForEvent('filechooser');
  await dialog.getByRole('button', {name: 'Import JSON file'}).click();
  await (await chooser).setFiles({name:'conversation.json', mimeType:'application/json', buffer:Buffer.from('{"example":"chat"}')});
  await expect(dialog).toHaveCount(0);
  await expect(root).not.toHaveAttribute('data-ios-transfer-glass', /.+/);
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
  expect(await page.evaluate(() => window.consoleNavigationAction('header', 'Show panel'))).toBe(true);
  await expect(root).toHaveAttribute('data-ios-file-glass', '');
  await page.locator('.dock-launcher').getByRole('button', {name:/^Files /}).click();
  await expect(page.locator('.editor-tabsbar')).toHaveCSS('background-color', 'rgba(0, 0, 0, 0)');
  await page.getByRole('treeitem', {name: 'note.txt', exact: true}).click();
  await page.locator('.viewer-breadcrumb').getByRole('button', {name: 'Share', exact: true}).click();
  const share = page.getByRole('dialog', {name: 'Share file', exact: true});
  await expect(share).toBeVisible();
  const shareLink = share.getByRole('textbox', {name: 'Share link'});
  await expect(shareLink).toHaveValue(shareUrl);
  await expect(shareLink).toHaveJSProperty('readOnly', true);
  await shareLink.focus();
  await expect(root).toHaveAttribute('data-ios-transfer-glass', 'shown');
  await share.locator('[data-slot="dialog-close"]').click();
  await expect(root).toHaveAttribute('data-ios-file-glass', '');
  await page.evaluate(() => document.documentElement.toggleAttribute('data-ios-opaque', true));
  await expect(root).not.toHaveAttribute('data-ios-file-glass', '');
  await expect(page.locator('.editor-tabsbar')).toHaveCSS('backdrop-filter', 'none');
});

test('phone conversation sends once, stops, reconnects and keeps the composer visible when the available viewport height shrinks', async ({ page }) => {
  const app = await installConsole(page);
  await app.goto();
  // Layout checks begin after the initial conversation has finished activating.
  await expect(page.locator('#transcript')).toHaveAttribute('data-transcript-session', /.+/);
  await page.locator('.sidebar-toggle').click();
  await app.openSession();
  await expect(page.locator('.app')).toHaveClass(/sidebar-collapsed/);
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
  await page.setViewportSize({ width: 393, height: 480 });
  await page.locator('#task').fill('Unsent draft after reconnection');
  await assertFits(page);
  const box = await page.locator('#task').boundingBox();
  expect(box.y + box.height).toBeLessThanOrEqual(480);
});

test('hidden resizes leave the sidebar alone until the visible viewport is known', async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 800 });
  const app = await installConsole(page);
  await app.goto();
  await expect(page.locator('#transcript')).toHaveAttribute('data-transcript-session', /.+/);
  const shell = page.locator('.app');
  const setHidden = hidden => page.evaluate(hidden => {
    Object.defineProperty(document, 'hidden', { configurable: true, value: hidden });
    document.dispatchEvent(new Event('visibilitychange'));
  }, hidden);
  await setHidden(true);
  await page.setViewportSize({ width: 390, height: 800 });
  // Let the resize listener and its render finish before checking the hidden state.
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  await expect(shell).not.toHaveClass(/sidebar-collapsed/);
  // No second resize: becoming visible must sample the real narrow viewport.
  await setHidden(false);
  await expect(shell).toHaveClass(/sidebar-collapsed/);
  await page.setViewportSize({ width: 1280, height: 800 });
  await expect(shell).not.toHaveClass(/sidebar-collapsed/);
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

test('long engine-start failures remain readable within the phone viewport and restore the draft', { tag: '@webkit-layout' }, async ({ page }) => {
  const app = await installConsole(page);
  const failure = 'Engine failed to start: invalid option\nUsage: openseek serve [OPTIONS]\n' +
    '--session-root <directory> Directory containing durable sessions.\n'.repeat(65);
  app.rpcErrors.set('agent.start', failure);
  await app.goto();
  // Layout checks begin after the initial conversation has finished activating.
  await expect(page.locator('#transcript')).toHaveAttribute('data-transcript-session', /.+/);
  await page.locator('.sidebar-toggle').click();
  await app.openSession();
  await expect(page.locator('.app')).toHaveClass(/sidebar-collapsed/);
  await page.locator('#task').fill('Retryable draft');
  await page.locator('#send').click();
  const notice = page.locator('.notification').filter({ hasText: 'Engine failed to start' });
  await expect(notice).toBeVisible();
  await expect(page.locator('#task')).toHaveValue('Retryable draft');
  const bounds = await notice.boundingBox();
  expect(bounds.y).toBeGreaterThanOrEqual(0);
  expect(bounds.height).toBeLessThanOrEqual(851 * 0.4);
  const task = await page.locator('#task').boundingBox();
  expect(bounds.y + bounds.height).toBeLessThanOrEqual(task.y);
  const header = await page.locator('.topbar').boundingBox();
  expect(bounds.y).toBeGreaterThanOrEqual(header.y + header.height);
  await expect(notice).toHaveCSS('overflow-y', 'auto');
  await expect(notice).toHaveCSS('white-space', 'pre-wrap');
  await page.setViewportSize({ width: 393, height: 480 });
  const reduced = await notice.boundingBox();
  const reducedTask = await page.locator('#task').boundingBox();
  expect(reduced.y + reduced.height).toBeLessThanOrEqual(reducedTask.y);
  await notice.click();
  await expect(notice).toHaveCount(0);
});

test('conversation and drawer fit portrait and landscape phone viewports', { tag: '@webkit-layout' }, async ({ page }) => {
  const portrait = { width: 393, height: 851 };
  const landscape = { width: 851, height: 393 };
  await page.setViewportSize(portrait);
  const app = await installConsole(page);
  await app.goto();
  // Initial host activation is navigation and closes a phone drawer.
  await expect(page.locator('#transcript')).toHaveAttribute('data-transcript-session', /.+/);
  await page.locator('.sidebar-toggle').click();
  await app.openSession();
  await page.locator('#task').fill('An unsent mobile browser draft');
  const expectControlsFit = async viewport => {
    await assertFits(page);
    for (const selector of ['.topbar', '#task', '#send']) {
      const box = await page.locator(selector).boundingBox();
      expect(box.x).toBeGreaterThanOrEqual(0);
      expect(box.y).toBeGreaterThanOrEqual(0);
      expect(box.x + box.width).toBeLessThanOrEqual(viewport.width + 1);
      expect(box.y + box.height).toBeLessThanOrEqual(viewport.height + 1);
    }
  };
  await expectControlsFit(portrait);
  await page.locator('.sidebar-toggle').click();
  await expect(page.locator('.sidebar-backdrop')).toHaveClass(/open/);
  const mode = await page.locator('.sidebar-mode').boundingBox();
  const option = await page.locator('.sidebar-mode-option').first().boundingBox();
  expect(option.y).toBeGreaterThanOrEqual(mode.y);
  expect(option.y + option.height).toBeLessThanOrEqual(mode.y + mode.height);
  await page.locator('.sidebar-backdrop').click({ position: { x: portrait.width - 5, y: 100 } });
  await expect(page.locator('.app')).toHaveClass(/sidebar-collapsed/);
  await page.setViewportSize(landscape);
  await expectControlsFit(landscape);
  await expect(page.locator('#task')).toHaveValue('An unsent mobile browser draft');
});

test('signed-out entry fits a phone viewport', { tag: '@webkit-layout' }, async ({ page }) => {
  await page.setViewportSize({ width: 393, height: 851 });
  await installConsole(page);
  await page.route('**/v2/auth/me', route => route.fulfill({ status: 401 }));
  await page.goto('/device/device-a/chat');
  const login = page.getByRole('link', { name: 'Sign in', exact: true });
  await expect(login).toBeVisible();
  await assertFits(page);
  const box = await login.boundingBox();
  expect(box.height).toBeGreaterThanOrEqual(44);
  expect(box.x + box.width).toBeLessThanOrEqual(393);
});

test('Cloud conversation fits a small phone and a multiline draft survives a height change', { tag: '@webkit-layout' }, async ({ page }) => {
  await page.setViewportSize({ width: 393, height: 851 });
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
  await assertFits(page);
  for (const selector of ['#task', '#send']) {
    const box = await page.locator(selector).boundingBox();
    expect(box.y).toBeGreaterThanOrEqual(0);
    expect(box.y + box.height).toBeLessThanOrEqual(480);
    expect(box.x + box.width).toBeLessThanOrEqual(393);
  }
  await expect(page.locator('#task')).toHaveValue('An unsent follow-up\nwith a second line\nand a third line');
  await expect(page.getByRole('button', { name: 'Send', exact: true })).toBeEnabled();
  expect(cloud.postCount).toBe(1);
  expect(cloud.device.socket).toBeNull();
});

test.describe('Cloud ask_user on a phone', () => {
  // The bundled apps run the shared frontend without a desktop bridge.
  test.use({ userAgent: 'Mozilla/5.0 (iPhone) Mobile SeekMoonIOS/0.1.0' });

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
