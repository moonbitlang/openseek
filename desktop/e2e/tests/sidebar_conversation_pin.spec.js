import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function conversationOrder(page) {
  return page.locator('.conversation-row:visible .conversation-open').allTextContents();
}

async function openRowMenu(row) {
  await row.hover();
  await row.getByRole('button', { name: 'Conversation actions', exact: true }).click();
}

test('pinning a work conversation moves it to the top and persists across reload', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.liveSessions = [
    { id: 'session-old', title: 'Old discussion', updated_at_ms: 100 },
    { id: 'session-mid', title: 'Middle discussion', updated_at_ms: 200 },
    { id: 'session-new', title: 'Newest discussion', updated_at_ms: 300 },
  ];
  await app.install();
  await app.goto();

  await expect.poll(() => conversationOrder(page)).toEqual([
    'Newest discussion',
    'Middle discussion',
    'Old discussion',
  ]);

  const oldRow = page.locator('.conversation-row[title="session-old"]');
  await openRowMenu(oldRow);
  const menu = page.getByRole('menu', { name: 'Conversation actions' });
  await menu.getByRole('menuitem', { name: 'Pin', exact: true }).click();

  await expect.poll(() => conversationOrder(page)).toEqual([
    'Old discussion',
    'Newest discussion',
    'Middle discussion',
  ]);
  await page.locator('main').click({ position: { x: 40, y: 40 } });
  await expect(oldRow.getByLabel('Pinned', { exact: true })).toBeVisible();

  // Reload and verify the pinned order and menu action persist from localStorage.
  await app.goto();
  await expect.poll(() => conversationOrder(page)).toEqual([
    'Old discussion',
    'Newest discussion',
    'Middle discussion',
  ]);

  const reloadedOldRow = page.locator('.conversation-row[title="session-old"]');
  await expect(reloadedOldRow.getByLabel('Pinned', { exact: true })).toBeVisible();
  await reloadedOldRow.locator('.conversation-open').click({ button: 'right' });
  await page.getByRole('menu', { name: 'Conversation actions' })
    .getByRole('menuitem', { name: 'Unpin', exact: true }).click();

  await expect.poll(() => conversationOrder(page)).toEqual([
    'Newest discussion',
    'Middle discussion',
    'Old discussion',
  ]);
  await expect(reloadedOldRow.getByLabel('Pinned', { exact: true })).toHaveCount(0);

  await app.goto();
  await expect.poll(() => conversationOrder(page)).toEqual([
    'Newest discussion',
    'Middle discussion',
    'Old discussion',
  ]);
});
