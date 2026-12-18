import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function conversationOrder(page) {
  return page.locator('.conversation-row:visible .conversation-open').allTextContents();
}

async function openRowMenu(row) {
  await row.hover();
  await row.locator('[id$=":actions-trigger"]').click();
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
  const menu = page.getByRole('menu');
  await menu.getByRole('menuitem', { name: 'Pin', exact: true }).click();

  await expect.poll(() => conversationOrder(page)).toEqual([
    'Old discussion',
    'Newest discussion',
    'Middle discussion',
  ]);
  await page.locator('#task').hover();
  const pin = oldRow.getByRole('img');
  await expect(pin).toBeVisible();

  // Reload and verify the pinned order and menu action persist from localStorage.
  await app.goto();
  await expect.poll(() => conversationOrder(page)).toEqual([
    'Old discussion',
    'Newest discussion',
    'Middle discussion',
  ]);

  await expect(pin).toBeVisible();
  await oldRow.locator('.conversation-open').click({ button: 'right' });
  await menu.getByRole('menuitem', { name: 'Unpin', exact: true }).click();

  await expect.poll(() => conversationOrder(page)).toEqual([
    'Newest discussion',
    'Middle discussion',
    'Old discussion',
  ]);
  await expect(pin).toHaveCount(0);

  await app.goto();
  await expect.poll(() => conversationOrder(page)).toEqual([
    'Newest discussion',
    'Middle discussion',
    'Old discussion',
  ]);
});
