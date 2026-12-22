import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test.use({ viewport: { width: 393, height: 851 }, isMobile: true, hasTouch: true });

test('one connection notice replaces pending inventory failures and preserves the draft', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  // Wait for the workspace composer before opening the narrow-layout drawer.
  await expect(page.locator('#task')).toBeEditable();
  await page.locator('.sidebar-toggle').click();
  await app.openSession();
  await page.locator('#task').fill('Keep this unsent draft');
  await page.locator('#task').focus();
  const draft = await page.locator('#task').elementHandle();
  const pending = [];
  const restorePending = app.onRpc(
    method => method === 'session.list' || method === 'worktree.list',
    request => {
      pending.push(request.method);
      return new Promise(() => {});
    },
  );
  app.notify('workspace.changed', { workspaces: ['/workspace', ...Array.from({ length: 8 }, (_, i) => `/project-${i}`)] });
  app.notify('session.changed', { change: 'created', session: 'new-session', workspace: '/workspace' });
  await expect.poll(() => pending.filter(m => m === 'worktree.list').length).toBeGreaterThanOrEqual(8);
  await expect.poll(() => pending.includes('session.list')).toBe(true);
  const connections = app.socketURLs.length;
  const status = page.locator('.run-status');
  const connected = await status.innerText();
  app.connectionAvailable = false;
  app.socket.close({ code: 1001, reason: 'fixture offline' });
  const banner = page.locator('.composer-banner[role="status"]:visible');
  await expect(banner).toHaveCount(1);
  await expect(banner).not.toBeEmpty();
  await expect(status).not.toHaveText(connected);
  await expect(page.locator('.notification')).toHaveCount(0);
  await expect(page.locator('#task')).toHaveValue('Keep this unsent draft');
  await expect(page.locator('#send')).toBeDisabled();
  expect(await draft.evaluate(el => el === document.querySelector('#task'))).toBe(true);
  await expect(page.locator('#task')).toBeFocused();
  // A longer outage still shows just one notice; reconnect restores readiness without a send.
  await expect.poll(() => app.socketURLs.length, { timeout: 15000 }).toBeGreaterThan(connections);
  await expect(banner).toHaveCount(1);
  await expect(page.locator('.notification')).toHaveCount(0);
  restorePending();
  app.connectionAvailable = true;
  await expect(banner).toHaveCount(0, { timeout: 15000 });
  await expect(status).toHaveText(connected);
  await expect(page.locator('#send')).toBeEnabled();
  await expect(page.locator('#task')).toHaveValue('Keep this unsent draft');
  expect(app.requests.filter(r => r.method === 'agent.start')).toHaveLength(0);

  // A host rejection with connection-like wording is still reported once connected.
  app.rpcErrors.set('worktree.list', 'MoonBit 365 connection lost');
  app.notify('workspace.changed', { workspaces: ['/workspace', '/rejected-project'] });
  await expect(page.locator('.notification').filter({ hasText: '/rejected-project' })).toContainText('MoonBit 365 connection lost');
});
