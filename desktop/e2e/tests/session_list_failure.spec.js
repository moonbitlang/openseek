import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('a workspace list failure on startup displays the cause', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  const message = 'the workspace list is malformed: expected a JSON object';
  app.onRpc('workspace.list', () => ({ error: message }));
  await app.install();
  await app.goto();
  await expect(page.getByText(`Workspace error: ${message}`, { exact: true }).first()).toBeVisible();
});

test('a failed project listing reports its cause and keeps previously loaded conversations', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  const conversation = page.locator('.conversation-row[title="session-1"]');
  await expect(conversation).toBeVisible();

  let failed = true;
  app.onRpc('session.list', (_request, next) => failed
    ? { groups: [{ workspace: '/workspace', name: 'workspace', session_root: '/workspace/.openseek', sessions: [], error: 'failed to run engine: file not found' }] }
    : next());
  app.notify('session.changed', { change: 'created', session: 'session-1', workspace: '/workspace' });
  await expect(page.getByText('Session list unavailable: /workspace: failed to run engine: file not found', { exact: true }).first()).toBeVisible();
  await expect(conversation).toBeVisible();

  // A later successful, empty reply really does remove the old inventory.
  failed = false;
  app.liveSessions = [];
  app.notify('session.changed', { change: 'created', session: 'session-1', workspace: '/workspace' });
  await expect(conversation).toHaveCount(0);
});

test('a failed workspace on startup still loads and opens conversations from healthy workspaces', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.workspaces = ['/blocked', '/healthy'];
  app.onRpc('session.list', () => ({
    groups: [
      {
        workspace: '/blocked',
        name: 'blocked',
        session_root: '/blocked/.openseek',
        sessions: [],
        error: 'session list failed: Operation not permitted',
      },
      {
        workspace: '/healthy',
        name: 'healthy',
        session_root: '/healthy/.openseek',
        sessions: [{ id: 'healthy-1', title: 'Healthy trip', updated_at_ms: 1700000000000 }],
        error: '',
      },
    ],
  }));
  await app.install();
  await app.goto();
  await expect(page.getByText('Session list unavailable: /blocked: session list failed: Operation not permitted', { exact: true }).first()).toBeVisible();
  const row = page.getByRole('button', { name: 'Healthy trip', exact: true });
  await expect(row).toBeVisible();
  await row.click();
  await expect.poll(() => app.requests.some(r => r.method === 'session.load' && r.params?.session === 'healthy-1')).toBe(true);
});
