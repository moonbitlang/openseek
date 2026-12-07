import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('switching Settings tabs preserves the unfinished engine API key', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  const dialog = page.getByRole('dialog', { name: 'Settings', exact: true });
  const engine = dialog.getByRole('tab', { name: 'Engine', exact: true });
  await engine.click();
  const key = dialog.getByRole('tabpanel', { name: 'Engine', exact: true }).getByLabel('API key', { exact: true });
  await key.fill('unfinished-settings-key');
  await dialog.getByRole('tab', { name: 'General', exact: true }).click();
  await engine.click();
  await expect(key).toHaveValue('unfinished-settings-key');
});
