import { test, expect } from './support/test.js';
import { selectAccountMenuItem } from './support/account_menu.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function expectHeader(page, title) {
  await expect(page.locator('main > .topbar').getByRole('heading', { level: 1 })).toHaveText(title);
}

test('loading and failure retain the selected conversation title', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.liveSessions.push({ id: 'session-2', title: 'Second conversation', updated_at_ms: 2 });
  await app.install();
  await app.goto();
  await page.locator('.conversation-row[title="session-1"]').click();
  await expect(page.getByText('Browser result', { exact: true })).toBeVisible();
  app.rpcDelays.set('session.load', 700);
  app.rpcErrors.set('session.load', 'fixture unavailable');
  await page.locator('.conversation-row[title="session-2"]').click();
  await expect(page.getByText('Loading conversation…', { exact: true })).toBeVisible();
  await expectHeader(page, 'Second conversation');
  await expect(page.getByText('Could not load conversation', { exact: true })).toBeVisible();
  await expectHeader(page, 'Second conversation');
  app.rpcErrors.delete('session.load');
  await page.getByRole('button', { name: 'Retry', exact: true }).click();
  await expect(page.getByText('Browser result', { exact: true })).toBeVisible();
  await expect(page.locator('main > .topbar h1')).not.toHaveText('MoonBit 365');
  const title = await page.locator('main > .topbar h1').textContent();
  const composer = page.getByRole('textbox', { name: 'Ask MoonBit 365 to inspect, edit, or explain this workspace.' });
  await composer.fill('Keep my unfinished draft');
  for (const entry of ['Settings', 'Skills', 'Scheduled']) {
    await selectAccountMenuItem(page, entry);
    await expect(page.getByRole('dialog')).toBeVisible();
    await page.getByRole('dialog').getByRole('button', { name: 'Dismiss', exact: true }).click();
  }
  await expectHeader(page, title);
  await expect(composer).toHaveValue('Keep my unfinished draft');
});
