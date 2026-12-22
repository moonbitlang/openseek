import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { openAccountSettings, openArchivedChats } from './support/settings.js';

function fixture(page) {
  const app = new DesktopBrowserHarness(page);
  app.workspaces = ['/workspace', '/notes'];
  app.liveSessions = [
    { id: 'session-1', title: 'Rabbita browser fixture', workspace: '/workspace', updated_at_ms: 3 },
  ];
  app.archivedSessions = [
    { id: 'work-archive', title: 'Parser notes', workspace: '/workspace', updated_at_ms: 2 },
    { id: 'notes-archive', title: 'Trip plan', workspace: '/notes', updated_at_ms: 1 },
  ];
  app.sessionGroups = sessions => ({ groups: app.workspaces.map(workspace => ({
    workspace, name: workspace.split('/').at(-1), session_root: `${workspace}/.openseek`,
    sessions: sessions.filter(session => session.workspace === workspace), error: '',
  })) });
  return app;
}

test('archived chats live in Settings with filter, read-only open, restore and delete', async ({ page }) => {
  const app = fixture(page);
  await app.install();
  await app.goto();
  const workUrl = page.url();
  const archived = await openArchivedChats(page);
  const archivedRow = title => archived.locator('.archived-chat-row').filter({ hasText: title });
  await expect(page).toHaveURL(workUrl);
  const main = page.locator('#settings-dialog');
  const filter = archived.getByRole('searchbox');
  await filter.fill('TRIP');
  await expect(main.getByRole('button', { name: 'Trip plan', exact: true })).toBeVisible();
  await expect(main.getByRole('button', { name: 'Parser notes', exact: true })).toHaveCount(0);
  await filter.fill('parser');
  await openAccountSettings(page);
  await openArchivedChats(page);
  await expect(filter).toHaveValue('');
  await filter.fill('parser');

  await main.getByRole('button', { name: 'Parser notes', exact: true }).click();
  await expect(page.locator('#task')).toHaveCount(0);
  await expect.poll(() => app.requests.some(r => r.method === 'session.load_archived' && r.params.session === 'work-archive')).toBe(true);
  await expect(main).not.toBeVisible();
  await openArchivedChats(page);
  // Each visit starts unfiltered.
  await expect(filter).toHaveValue('');
  await expect(main.getByRole('button', { name: 'Trip plan', exact: true })).toBeVisible();

  await archivedRow('Parser notes').getByRole('button', { name: 'Restore', exact: true }).click();
  await expect(archivedRow('Parser notes')).toHaveCount(0);
  await expect.poll(() => app.requests.filter(r => r.method === 'session.unarchive').map(r => r.params.session)).toEqual(['work-archive']);

  await archivedRow('Trip plan').getByRole('button', { name: 'Delete', exact: true }).click();
  const confirmation = page.locator('#delete-chat-dialog');
  await expect(confirmation).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(confirmation).toBeHidden();
  await expect(main).toBeVisible();
  await archivedRow('Trip plan').getByRole('button', { name: 'Delete', exact: true }).click();
  await confirmation.getByRole('button', { name: 'Delete permanently', exact: true }).click();
  await expect.poll(() => app.requests.filter(r => r.method === 'session.delete_archived').map(r => r.params.session)).toEqual(['notes-archive']);
  await main.getByRole('button', { name: 'Dismiss', exact: true }).click();
  await expect(main).not.toBeVisible();
});
