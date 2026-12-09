import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('the sidebar project menu opens workspace settings from the keyboard', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  const row = page.locator('.workspace-row').filter({
    has: page.getByRole('button', { name: 'workspace', exact: true }),
  });
  const disclosure = row.getByRole('button', { name: 'workspace', exact: true });
  const menu = row.locator('.workspace-menu-button');
  await expect(row).toHaveAttribute('data-slot', 'context-menu-trigger');
  await expect(row.locator('.workspace-host')).toHaveText('Test Mac');
  await disclosure.click();
  await disclosure.focus();
  await page.keyboard.press('Tab');
  await expect(menu).toBeFocused();
  await page.keyboard.press('Enter');
  await page.getByRole('menuitem', { name: 'Workspace settings' }).click();
  await expect(page.getByRole('dialog', { name: 'Workspace settings' })).toBeVisible();
});
