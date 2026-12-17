import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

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
  const failure = page.getByText('session list failed: Operation not permitted').first();
  await expect(failure).toBeVisible();
  await expect(failure).toContainText('/blocked');
  const row = page.getByRole('button', { name: 'Healthy trip', exact: true });
  await expect(row).toBeVisible();
  await row.click();
  await expect.poll(() => app.requests.some(r => r.method === 'session.load' && r.params?.session === 'healthy-1')).toBe(true);
});
