import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { CloudHarness, sessionA, sessionB } from './support/cloud_harness.js';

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

test('a pinned conversation stays visible above Show more after reload', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.liveSessions = [
    { id: 's-1', title: 'Chat 1', updated_at_ms: 100 },
    { id: 's-2', title: 'Chat 2', updated_at_ms: 200 },
    { id: 's-3', title: 'Chat 3', updated_at_ms: 300 },
    { id: 's-4', title: 'Chat 4', updated_at_ms: 400 },
    { id: 's-5', title: 'Chat 5', updated_at_ms: 500 },
    { id: 's-6', title: 'Chat 6', updated_at_ms: 600 },
    { id: 's-7', title: 'Chat 7', updated_at_ms: 700 },
  ];
  await app.install();
  await app.goto();

  // Compact preview hides the oldest chats behind Show more.
  const showMore = page.getByRole('button', { name: 'Show more', exact: true });
  await expect(showMore).toBeVisible();
  await expect(page.locator('.conversation-row[title="s-1"]')).toHaveCount(0);

  await showMore.click();
  const oldest = page.locator('.conversation-row[title="s-1"]');
  await expect(oldest).toBeVisible();
  await openRowMenu(oldest);
  await page.getByRole('menu', { name: 'Conversation actions' })
    .getByRole('menuitem', { name: 'Pin', exact: true }).click();

  // Reload resets the compact preview limit to 5, yet the pinned chat remains visible at the top.
  await app.goto();
  await expect(page.locator('.conversation-row[title="s-1"]')).toBeVisible();
  await expect.poll(async () => (await conversationOrder(page))[0]).toBe('Chat 1');
});

test('pinning a Cloud conversation floats it to the top and persists across reload', async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  await cloud.goto();
  await cloud.open();

  await expect.poll(() => conversationOrder(page)).toEqual([
    'Cloud fixture A',
    'Cloud fixture B',
  ]);

  const rowB = cloud.rowContainer(sessionB);
  await openRowMenu(rowB);
  await page.getByRole('menu', { name: 'Conversation actions' })
    .getByRole('menuitem', { name: 'Pin', exact: true }).click();

  await expect.poll(() => conversationOrder(page)).toEqual([
    'Cloud fixture B',
    'Cloud fixture A',
  ]);
  await page.locator('main').click({ position: { x: 40, y: 40 } });
  await expect(rowB.getByLabel('Pinned', { exact: true })).toBeVisible();

  await page.reload();
  await page.getByRole('button', { name: 'Cloud', exact: true }).click();
  await expect.poll(() => conversationOrder(page)).toEqual([
    'Cloud fixture B',
    'Cloud fixture A',
  ]);

  await openRowMenu(cloud.rowContainer(sessionB));
  await expect(
    page.getByRole('menu', { name: 'Conversation actions' })
      .getByRole('menuitem', { name: 'Unpin', exact: true }),
  ).toBeVisible();
  await expect(cloud.row(sessionA)).toBeVisible();
});
