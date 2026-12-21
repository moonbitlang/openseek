import { test, expect } from './support/test.js';
import { openAccountMenu } from './support/account_menu.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const path = suffix => `/device/device-a/${suffix}`;
const dialog = page => page.getByRole('dialog');

test('management dialogs preserve the work surface, draft and browser entry', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install(); await app.goto(); await app.openSession();
  await expect(page).toHaveURL(new RegExp(path('chat/session/session-1') + '$'));
  const composer = page.locator('#task');
  await composer.fill('Unsent input survives dialogs');
  const url = page.url();
  const entries = await page.evaluate(() => history.length);
  const originalComposer = await composer.elementHandle();
  for (const [entry, selector] of [
    ['settings', '#settings-dialog'],
    ['skills', '#skills-dialog'],
    ['scheduled', '#schedules-dialog'],
  ]) {
    if (entry === 'settings') {
      await page.getByRole('button', { name: 'Settings', exact: true }).click();
    } else {
      await openAccountMenu(page);
      await page.locator(`#sidebar-menu-${entry}`).click();
    }
    await expect(page.locator(selector)).toBeVisible();
    await expect(page).toHaveURL(url);
    expect(await page.evaluate(() => history.length)).toBe(entries);
    expect(await originalComposer.evaluate(node => node.isConnected)).toBe(true);
    await dialog(page).getByRole('button', { name: 'Dismiss', exact: true }).click();
    await expect(dialog(page)).toHaveCount(0);
    await expect(composer).toHaveValue('Unsent input survives dialogs');
  }
});

test('local console opens a session without a device query', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  let signInChecks = 0;
  await page.route('**/v2/auth/**', route => route.fulfill({ status: 404 }));
  await page.route('**/v1/auth/me', route => {
    signInChecks += 1;
    return route.fulfill({ contentType: 'application/json', body: JSON.stringify({ login: 'local' }) });
  });
  await page.route('**/v1/devices', route => route.fulfill({ contentType: 'application/json', body: JSON.stringify({ devices: [{ id: 'host', name: 'Local test host', online: true }] }) }));
  await page.routeWebSocket('**/v1/devices/host/ws', socket => {
    app.socketURLs.push(socket.url());
    socket.onMessage(async message => {
      const request = JSON.parse(message.toString()); app.requests.push(request);
      if (request.id !== undefined) socket.send(JSON.stringify({ jsonrpc: '2.0', id: request.id, result: await app.replyFor(request) }));
    });
    socket.send(JSON.stringify({ jsonrpc: '2.0', method: 'agent.connected', params: { protocol: app.hostProtocol } }));
  });
  await page.goto('/device/host/chat/session/session-1');
  await expect.poll(() => signInChecks).toBe(1);
  await expect(page.getByText('Browser result', { exact: true })).toBeVisible();
  await page.reload();
  await expect.poll(() => signInChecks).toBe(2);
  await expect(page.locator('#task')).toBeVisible();
  expect(new URL(page.url()).search).toBe('');
  await expect.poll(() => app.socketURLs.length).toBe(2);
  expect(app.ticketRequests).toEqual([]);
});

test('first send promotes an OpenSeek draft in place without adding a history entry', async ({ page }) => {
  const app = new DesktopBrowserHarness(page); await app.install(); await app.goto();
  await page.locator('#task').fill('Promote this draft'); await expect(page).toHaveURL(/\/chat\/draft\//);
  const draft = new URL(page.url()).pathname;
  const entries = await page.evaluate(() => history.length);
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  await expect(dialog(page)).toBeVisible();
  await page.keyboard.press('Escape'); await expect(dialog(page)).not.toBeVisible();
  await expect(page.locator('#task')).toHaveValue('Promote this draft');
  await page.locator('#send').click(); await expect(page).toHaveURL(new RegExp(draft.replace('/draft/', '/session/') + '$'));
  expect(await page.evaluate(() => history.length)).toBe(entries);
});

test('per-workspace drafts avoid sidebar rows and are preserved across workspace switches', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.workspaces = ['/project-a', '/project-b'];
  app.liveSessions = [];
  app.sessionGroups = () => ({ groups: app.workspaces.map(workspace => ({ workspace, name: workspace, session_root: workspace + '/.openseek', sessions: [], error: '' })) });
  await app.install();
  await app.goto();
  const projectAHeader = page.locator('[data-project-root="/project-a"] .workspace-row');
  const projectBHeader = page.locator('[data-project-root="/project-b"] .workspace-row');
  const newChatIn = header => header.getByRole('button', { name: 'New conversation in this project', exact: true });
  await page.locator('#task').fill('Draft in project A');
  await expect(page.locator('.conversation-row')).toHaveCount(0);
  await expect(page.locator('aside')).not.toContainText('Draft in project A');
  await projectBHeader.hover();
  await newChatIn(projectBHeader).click();
  await expect(page.locator('#task')).toHaveValue('');
  await page.locator('#task').fill('Draft in project B');
  await expect(page.locator('.conversation-row')).toHaveCount(0);
  await projectAHeader.hover();
  await newChatIn(projectAHeader).click();
  await expect(page.locator('#task')).toHaveValue('Draft in project A');
  // Switching via the Session Tray project menu keeps each workspace's draft independent.
  await page.locator('#session-tray-project-trigger').click();
  await page.locator('.session-tray-popover').getByRole('button', { name: /project-b/ }).click();
  await expect(page.locator('#task')).toHaveValue('Draft in project B');
  await page.locator('#session-tray-project-trigger').click();
  await page.locator('.session-tray-popover').getByRole('button', { name: /project-a/ }).click();
  await expect(page.locator('#task')).toHaveValue('Draft in project A');
});
test('history restores the project before creating the next conversation', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.workspaces = ['/project-a', '/project-b'];
  app.liveSessions = [{ id: 'session-a', title: 'A', updated_at_ms: 1 }, { id: 'session-b', title: 'B', updated_at_ms: 2 }];
  app.sessionGroups = sessions => ({ groups: app.workspaces.map((workspace, i) => ({ workspace, name: workspace, session_root: workspace + '/.openseek', sessions: sessions.filter(s => s.id === (i === 0 ? 'session-a' : 'session-b')), error: '' })) });
  app.onRpc('session.load', (request, next) => { const result = next(); result.session.id = request.params.session; return result; });
  await app.install(); await app.goto();
  for (const id of ['session-a', 'session-b']) {
    await page.locator(`.conversation-row[title="${id}"]`).click(); await expect(page.getByText('Browser result', { exact: true })).toBeVisible();
  }
  await page.goBack(); await expect(page).toHaveURL(/session\/session-a$/);
  await expect(page.locator('.topbar-workspace')).toContainText('project-a');
  const shortcut = await page.evaluate(() => navigator.platform.includes('Mac') ? 'Meta+N' : 'Control+N');
  await page.keyboard.press(shortcut); await expect(page).toHaveURL(/\/chat\/new$/);
  await expect(page.locator('#session-tray-project-trigger')).toContainText('project-a');
});

test('opening a Host subagent from a tool card adds a browser history entry', async ({ page }) => {
  await page.addInitScript(() => localStorage.setItem('openseek.minimal_transcript', 'false'));
  const app = new DesktopBrowserHarness(page);
  const child = 'session-1-sr-2';
  app.onRpc('session.load', (request, next) => request.params.session === child
    ? { session: { version: 1, id: child, events: [] }, watermark: 0, prediction: null }
    : next());
  await app.install(); await app.goto(); await app.openSession();
  const chip = page.locator('#transcript .subrun-chip');
  await chip.locator('xpath=ancestor::details[1]/summary').click();
  await chip.click();
  await expect(page).toHaveURL(new RegExp(path('chat/session/' + child) + '$'));
  await page.goBack();
  await expect(page).toHaveURL(new RegExp(path('chat/session/session-1') + '$'));
  await expect(page.getByText('Browser result', { exact: true })).toBeVisible();
});
